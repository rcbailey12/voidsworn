extends Node
# A shared queue survives title, map and battle changes. Each worker owns its
# local RenderingDevice, compilation, GPU waits, readback, mipmaps and disk I/O.
# Scene nodes and texture uploads stay on the main thread, behind loading.

const CACHE_MAX := 24
# Issue 3055: bound GPU-resident ImageTextures separately from CPU image cache so multi-battle sessions
# keep the active battle's sky/planet/moons hot without holding 24 full-res textures in VRAM.
const TEXTURE_CACHE_MAX := 10
const CACHE_DIR := "user://world_bakes/v3"
# R79: the sector map primes the same 4K surface the backdrop planet uses.
# Size and shader source are part of cache_key, so older bakes cannot be reused.
# Issue 3096 (PC run OPUS3096_BAKES r1, relay pc-out-3096r1 10f9d2c5, RTX 5080 at 4K): bakes are stored as RGBA8
# (bc7_enabled is off), so one 4096x2048 planet is 44,739,244 bytes (42.7 MB) with mips, and a baked board planet's three
# maps (RGBA8, RGBA8, R32F, BOARD_FORMATS) about 134 MB. Single backdrop bakes took 20 to 335 ms on the worker; peak graphics
# memory 4.2 to 5.5 GB per battle; GPU frame 3.9 to 4.2 ms median. An 8192x4096 trial added 384 MB of held bakes with no
# visible gain (sharpness 8K/4K 0.98 to 1.00). Run 2 (pc-out-3096r2 38314a24): a backdrop disc is smaller on screen than
# its map (a 175 px moon samples mip ~2, the grey ice backdrop mip ~0.8), so screen size, the sphere bump step and the
# recipe's own crater contrast set sharpness, not the bake size; board_job() cold bakes took 307 to 703 ms. Stays at 4K
# for that reason (R556); raise it only with a picture that shows a gain.
const PLANET_SIZE := Vector2i(4096, 2048)
# Issue 1765: moons bake at 2K so craters and rays stay crisp when a moon sits large in the frame.
# Issue 3096: one 2048x1024 moon is 11,184,812 bytes (10.7 MB) as RGBA8 with mips; the 4096x2048 trial showed no gain.
const MOON_SIZE := Vector2i(2048, 1024)
# Issue 1265 / 3539: the disk cache on C: is capped. With default RGBA16F sky bakes on Forward+ (~85.3 MiB per
# 4096x2048 .bake16 with mips) plus a backdrop planet (~35 MiB), board planet (.bake ~128 MiB) and moons (~20 MiB),
# one sector's working set is ~268 MiB; 768 MiB holds multiple recent sectors without thrashing while staying bounded.
# After a bake is saved, least recently used maps go first; maps the running battle holds never go; a stray .tmp older
# than a day goes. Only rebuildable bakes are removed.
const CACHE_CAP_BYTES := 768 * 1024 * 1024
const SOURCE_MAX := 256
const TMP_MAX_AGE := 86400
# Last use per key. Windows often leaves file access times frozen, so the game keeps its own stamps.
const USED_INDEX := "used.json"
static var _cache := {}
static var _textures := {}
static var _sources := {}
static var _evict_on_unpin := {}
static var _keep_after_bake := {}

# Issue 4107 (Wave 5C): persistent mutex-guarded compute RenderingDevice + compiled pipelines
# shared across bakes within a session, plus disk-cached SPIR-V / reflected binary blobs.
# Every GPU-holding static is freed cleanly inside clear_static() after worker threads join.
const SPIRV_CACHE_DIR := "user://world_cache/spirv"
const SPIRV_MAGIC := "VSPV"
const SPIRV_VERSION := 1
const SPIRV_HEADER_BYTES := 44
const SPIRV_CACHE_MAX_FILES := 64
static var _shared_rd: RenderingDevice = null
static var _shared_pipelines := {}
static var _spirv_mem := {}
static var _shared_rd_mutex := Mutex.new()
static var _spirv_disk_mutex := Mutex.new()
static var _shared_rd_closing: bool = false
static var _spirv_dir_override: String = ""
static var _shared_rd_creates: int = 0
static var _shared_rd_reuses: int = 0


static func cached_texture_count() -> int:
	return _textures.size()


static func cached_image_count() -> int:
	var count := 0
	for maps in _cache.values():
		count += _entry_images(maps).size()
	return count


static func unsaved_count(tree: SceneTree = null) -> int:
	var t := tree if tree != null else (Engine.get_main_loop() as SceneTree)
	var node := _find_service(t)
	if node == null and is_instance_valid(_pending):
		node = _pending
	if node == null:
		return 0
	node._mutex.lock()
	var n: int = node._unsaved.size()
	node._mutex.unlock()
	return n
# Tickets, pins and the image/texture cache belong to the main thread.
var _jobs := {}
var _worker_generation := 0
var _exiting := false
# Set before the first request. One worker also supports the low-memory comparison.
var worker_count := 1 if OS.get_environment("VS_WORLD_BAKE_WORKERS") == "1" else 2

class Worker extends RefCounted:
	var thread := Thread.new()
	var id: int
	# Mailbox and sleep state are protected by the service mutex.
	var wake := Semaphore.new()
	var sleeping := false
	var waiting_canvas := false
	var resume: Dictionary = {}
	# Only this thread touches its device and the RIDs compiled on it.
	var rd: RenderingDevice
	var pipelines := {}

var _workers: Array[Worker] = []
var _mutex := Mutex.new()
var _stopping := false
var _queue: Array[Dictionary] = []
var _finished: Array[Dictionary] = []
var _active_keys: Dictionary = {}
# A pipeline RID belongs to one local device. Keep panorama and paired
# backdrop variants on their first worker. Board maps already use one dispatch.
var _pipeline_owner := {}
var _pipeline_transfers: Array[Dictionary] = []
# At most one job can transfer from a failed second device to the healthy one.
var _retry_work: Dictionary = {}
var _unsaved: Array[Dictionary] = []
var _save_ready := false
var _held_keys := {}
# Main records warnings once. Workers suppress failed variants even before hand-back.
var _device_unavailable := false
var _failed_shaders := {}
var _worker_failed_shaders := {}
# Serialize only device creation. Never hold the queue lock across a driver call.
var _device_mutex := Mutex.new()
var _has_device := false
var _worker_no_device := false

# Issue 1434: the bench samples one active stage (0 idle, 1 read, 2 compute,
# 3 save, 4 prune, 5 mips). One completion must not mask the other worker.
static var _stage_mutex := Mutex.new()
static var _stages := {}   # not GPU: numeric thread IDs and stage codes only
static var work_stage: int:
	get:
		_stage_mutex.lock()
		var stage: int = 0 if _stages.is_empty() else _stages.values().back()
		_stage_mutex.unlock()
		return stage
	set(stage):
		var id := OS.get_thread_caller_id()
		_stage_mutex.lock()
		_stages.erase(id)
		if stage != 0: _stages[id] = stage
		_stage_mutex.unlock()
static var bc7_enabled := false   # sampled on main when queuing a request, never read by the worker
static var _bc7_encoder_available: Variant = null
var written := 0
var write_failed := 0
const SAVE_JOB := "#save"
const BOARD_SUFFIX := ".bake"
const BC7_SUFFIX := ".bc7"
const HALF_SUFFIX := ".bake16"
const BOARD_FORMATS := [Image.FORMAT_RGBA8, Image.FORMAT_RGBA8, Image.FORMAT_RF]

# Issue 1765: a battle opened as the main scene builds its world and board inside its own _ready, while the root is
# still adding children; add_child is refused there ("Parent node is busy") and every bake request then failed on a
# service that never joined the tree. The service now joins with a deferred add, and its calls wait on the tree it
# was made for until it is in.
static var _pending: Node = null
static var _pending_tree: SceneTree = null
# Neon (PR 1776 review, item 2): keys asked for with request_* and not yet collected with result(). The cache never
# evicts them, so a map that finished first can never push out a later map of the same set before its caller reads it.
static var _pins := {}

# The two R01 relief images are decoded and cached as one job. Neither half can be evicted on its own.
class RockyRelief extends RefCounted:
	var height: Image
	var masks: Image

static func service(tree: SceneTree) -> Node:
	var node := _find_service(tree)
	if node == null:
		node = load("res://world/world_bake.gd").new()
		node.name = "WorldBakes"
		_pending = node
		_pending_tree = tree
		# Neon (PR 1776 review, item 3): the add runs through _attach, which skips a service clear_static already freed;
		# a freed node handed straight to add_child corrupted the heap on Windows
		Callable(node.get_script(), "_attach").call_deferred(node)
	return node

static func _attach(node) -> void:
	if not is_instance_valid(node) or node.is_inside_tree() or node._exiting: return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root.get_node_or_null("WorldBakes") != null: return
	tree.root.add_child(node)

static func _find_service(tree: SceneTree) -> Node:
	if tree == null or tree.root == null: return null
	var node := tree.root.get_node_or_null("WorldBakes")
	if node == null and is_instance_valid(_pending) and _pending_tree == tree: return _pending
	return node

# Keep active jobs, including those waiting for canvas. Cancel only jobs
# the worker has not taken, and release their pins so callers can request them again.
static func drop_waiting(tree: SceneTree) -> int:
	var node := _find_service(tree)
	return node._drop_queue() if node != null else 0


func _drop_queue() -> int:
	_mutex.lock()
	var dropped := _queue
	_queue = []
	_mutex.unlock()
	_cancel_waiting(dropped)
	_refresh_worker()
	_trim(CACHE_MAX)
	return dropped.size()


func _cancel_waiting(dropped: Array[Dictionary]) -> void:
	for work in dropped:
		if _jobs.has(work.key):
			_jobs[work.key]["cancelled"] = true
			_jobs[work.key].done = true
			_jobs.erase(work.key)
		_pins.erase(work.key)
		_evict_on_unpin.erase(work.key)
		_keep_after_bake.erase(work.key)


func _tree() -> SceneTree:
	return get_tree() if is_inside_tree() else _pending_tree

func _owner() -> Node:
	var tree := _tree()
	return service(tree) if tree != null else self

static func cache_key(key: String, code: String, params: Dictionary, size: Vector2i) -> String:
	var ordered := {}
	var keys := params.keys()
	keys.sort()
	for name in keys: ordered[name] = params[name]
	return var_to_str([key, code, ordered, size]).sha256_text()

static func cached(key: String) -> Image:
	# Disk hits also use the worker, never PNG decode on the caller's thread.
	var entry: Variant = _cache.get(key)
	return entry.height if entry is RockyRelief else entry as Image

static func _entry_images(entry: Variant) -> Array:
	if entry is Array: return entry
	if entry is RockyRelief: return [entry.height, entry.masks]
	return [entry] if entry is Image else []

static func has_cached(key: String) -> bool:
	return _cache.has(key)


static func texture(img: Image, cache := true) -> Texture2D:
	var id := img.get_instance_id()
	if _textures.has(id):
		var hit: Texture2D = _textures[id]
		_textures.erase(id)
		_textures[id] = hit
		return hit
	var made := ImageTexture.create_from_image(img)
	if cache:
		while _textures.size() >= TEXTURE_CACHE_MAX:
			_textures.erase(_textures.keys()[0])
		_textures[id] = made
	return made

static func remember(key: String, maps: Variant) -> void:
	if _cache.has(key): return
	_trim(CACHE_MAX - _entry_images(maps).size())
	_cache[key] = maps

# The limit counts images. A board entry occupies three slots and a RockyRelief
# occupies two, each evicted as a set. If every key is pinned, let the cache run
# over until a waiter collects.
static func _trim(cap: int) -> void:
	var count := 0
	for maps in _cache.values():
		count += _entry_images(maps).size()
	for oldest in _cache.keys():
		if count <= cap: return
		if _pins.has(oldest): continue
		for img in _entry_images(_cache[oldest]):
			_textures.erase(img.get_instance_id())
			count -= 1
		_cache.erase(oldest)
		_keep_after_bake.erase(oldest)

static func _pin(key: String) -> void:
	_pins[key] = int(_pins.get(key, 0)) + 1
	if _cache.has(key):
		# a hit counts as a fresh use: it moves to the young end of the eviction order
		var maps: Variant = _cache[key]
		_cache.erase(key)
		_cache[key] = maps

static func _unpin(key: String) -> void:
	var n := int(_pins.get(key, 0)) - 1
	if n > 0: _pins[key] = n
	else:
		_pins.erase(key)
		if _evict_on_unpin.has(key):
			_evict_on_unpin.erase(key)
			if not _keep_after_bake.has(key):
				evict_memory(key)
				return
		if not _cache.has(key) and _keep_after_bake.has(key):
			_keep_after_bake.erase(key)
		_trim(CACHE_MAX)

static func _record_source(key: String, source: String) -> void:
	if _sources.has(key):
		_sources.erase(key)
	elif _sources.size() >= SOURCE_MAX:
		_sources.erase(_sources.keys()[0])
	_sources[key] = source

static func last_source(key: String) -> String:
	return str(_sources.get(key, ""))

static func in_memory(key: String) -> bool:
	return _cache.has(key)

static func evict_memory(key: String) -> void:
	if _pins.has(key):
		if not _keep_after_bake.has(key):
			_evict_on_unpin[key] = true
		return
	_evict_on_unpin.erase(key)
	_keep_after_bake.erase(key)
	if _cache.has(key):
		for img in _entry_images(_cache[key]):
			_textures.erase(img.get_instance_id())
		_cache.erase(key)
	_sources.erase(key)
	var node := _find_service(Engine.get_main_loop() as SceneTree)
	if node == null and is_instance_valid(_pending):
		node = _pending
	if node != null:
		node._drop_unsaved(key)


static func evict_ephemeral(key: String) -> void:
	if _keep_after_bake.has(key):
		return
	evict_memory(key)


func _drop_unsaved(key: String) -> void:
	_mutex.lock()
	var kept: Array[Dictionary] = []
	for item in _unsaved:
		if str(item.get("key", "")) != key:
			kept.append(item)
	_unsaved = kept
	if _unsaved.is_empty():
		_save_ready = false
	_mutex.unlock()

static func clear_static() -> void:
	# Stop even if the service has not attached. Its deferred add will skip the freed node.
	_shared_rd_mutex.lock()
	_shared_rd_closing = true
	_shared_rd_mutex.unlock()
	_stop_worker()
	_shared_rd_mutex.lock()
	if _shared_rd != null:
		for compiled in _shared_pipelines.values():
			var p_rid: RID = compiled.get("pipeline", RID())
			if p_rid.is_valid():
				_shared_rd.free_rid(p_rid)
			var s_rid: RID = compiled.get("shader", RID())
			if s_rid.is_valid():
				_shared_rd.free_rid(s_rid)
		_shared_pipelines.clear()
		_shared_rd.free()
		_shared_rd = null
	else:
		_shared_pipelines.clear()
	_shared_rd_creates = 0
	_shared_rd_reuses = 0
	_shared_rd_closing = false
	_shared_rd_mutex.unlock()
	_spirv_disk_mutex.lock()
	_spirv_mem.clear()
	_spirv_disk_mutex.unlock()
	_old_swept = false
	_bc7_encoder_available = null
	_textures.clear()
	_cache.clear()
	_sources.clear()
	_pins.clear()
	_evict_on_unpin.clear()
	_keep_after_bake.clear()
	if is_instance_valid(_pending) and not _pending.is_inside_tree(): _pending.free()
	_pending = null
	_pending_tree = null


static func begin_shutdown(tree: SceneTree) -> void:
	var node := _find_service(tree)
	if node == null and is_instance_valid(_pending): node = _pending
	if node != null: node._begin_shutdown()


func _begin_shutdown() -> void:
	# Stop submitting work as soon as the window closes, before scene disposal and the join.
	# In particular, a cut-short battle must not start a deferred write during those frames.
	_exiting = true
	_mutex.lock()
	var dropped := _queue
	_queue = []
	_unsaved.clear()
	_save_ready = false
	_stopping = true
	_wake_locked()
	_mutex.unlock()
	_cancel_waiting(dropped)


# Locked snapshot of worker state for main-thread callers (quit logs, load bench).
func busy_status() -> Dictionary:
	_mutex.lock()
	var status := {
		"active": "" if _active_keys.is_empty() else _active_keys.keys().front(),
		"active_keys": _active_keys.keys(),
		"queued": _queue.size(),
		"unsaved": _unsaved.size(),
		"saving": _active_keys.has(SAVE_JOB),
		"busy": not _active_keys.is_empty() or not _queue.is_empty() or not _unsaved.is_empty() or not _finished.is_empty(),
	}
	_mutex.unlock()
	return status


static func _stop_worker() -> void:
	var node := _find_service(Engine.get_main_loop() as SceneTree)
	if node == null and is_instance_valid(_pending): node = _pending
	if node != null: node._join_worker()


func _join_worker() -> void:
	_worker_generation += 1
	_mutex.lock()
	_stopping = true
	_wake_locked()
	_mutex.unlock()
	for worker in _workers:
		worker.thread.wait_to_finish()
	_workers.clear()
	for key in _jobs:
		_jobs[key]["cancelled"] = true
		_jobs[key].done = true
		_pins.erase(key)
	_jobs.clear()
	# No worker is using these now. Reset them so an attached service can be used after clear_static.
	_queue.clear()
	_finished.clear()
	_unsaved.clear()
	_held_keys.clear()
	_active_keys.clear()
	_retry_work = {}
	_pipeline_owner.clear()
	_pipeline_transfers.clear()
	_stopping = false
	_save_ready = false
	_has_device = false
	_worker_no_device = false
	_worker_failed_shaders.clear()
	_device_unavailable = false
	_failed_shaders.clear()
	work_stage = 0

# Authored R01 maps use the same shared worker and texture cache as the GPU
# bakes. Decode and mip generation never block the battle's main thread.
func authored(path: String, size: Vector2i, split_relief := false, urgent := false) -> Image:
	return await result(request_authored(path, size, split_relief, urgent))

# Queues an authored map without waiting; returns its key for result(). A caller with several maps requests them all
# first, so nothing else can slip in between them (Artoo, PR 1776).
static func authored_key(path: String, size: Vector2i, split_relief := false, bc7 := false) -> String:
	var key := (path + "|" + str(FileAccess.get_modified_time(path)) + "|" + str(size) + "|" + str(split_relief)).sha256_text()
	return _format_key(key, bc7 and not split_relief)

# Issue 1434 (Artoo on 002e143f): whether an authored map's texture is still made and held, asked without starting a
# request or a pin (a trim drops the image and its texture together).
static func authored_texture_resident(path: String, size: Vector2i, split_relief := false) -> bool:
	var owner := _find_service(Engine.get_main_loop() as SceneTree)
	if owner == null: return false
	var bc7: bool = owner._use_bc7(not split_relief, size)
	var entry: Variant = _cache.get(authored_key(path, size, split_relief, bc7))
	if entry is RockyRelief:
		return entry.height != null and entry.masks != null and _textures.has(entry.height.get_instance_id()) and _textures.has(entry.masks.get_instance_id())
	return entry is Image and _textures.has((entry as Image).get_instance_id())

func request_authored(path: String, size: Vector2i, split_relief := false, urgent := false) -> String:
	var owner := _owner()
	var bc7: bool = owner._use_bc7(not split_relief, size)
	var key := authored_key(path, size, split_relief, bc7)
	owner._request(key, {"path": path, "size": size, "split_relief": split_relief, "bc7": bc7, "folder": _folder()}, urgent)
	return key


func result(key: String) -> Image:
	var entry: Variant = await _owner()._result(key)
	return entry.height if entry is RockyRelief else entry as Image


# Start both result waiters before yielding. Each captures its own job, even if
# the queue is dropped and a new battle requests the same key on the next frame.
# The waiters own the pins independently of the lifetime of the world node.
class PlanetPair extends RefCounted:
	signal complete
	var maps: Array[Image] = [null, null]
	var pending := 2

	func results(baker: Node, a: String, b: String, ephemeral: bool) -> Array[Image]:
		_take(baker, a, 0, ephemeral)
		_take(baker, b, 1, ephemeral)
		if pending > 0:
			await complete
		return maps

	func _take(baker: Node, key: String, index: int, ephemeral: bool) -> void:
		# Arrange eviction while still pinned. A persistent claimant overrides it.
		if ephemeral and not baker.has_cached(key):
			baker.evict_ephemeral(key)
		maps[index] = await baker.result(key)
		pending -= 1
		if pending == 0:
			complete.emit()


func relief_result(key: String) -> RockyRelief:
	return (await _owner()._result(key)) as RockyRelief


func request_board_maps(key: String, code: String, params: Dictionary, size: Vector2i, persist := true) -> String:
	var owner := _owner()
	var bc7: bool = owner._use_bc7(true, size)
	key = board_key(key, code, params, size, bc7)
	var work: Dictionary = owner._bake_job(code, params, size, true)
	work["bc7"] = bc7
	work["persist"] = persist
	owner._request(key, work, true)
	return key


func board_result(key: String) -> Array:
	var maps: Variant = await _owner()._result(key)
	return maps if maps is Array else []


func board_maps(key: String, code: String, params: Dictionary, size: Vector2i) -> Array:
	return await board_result(request_board_maps(key, code, params, size))


static func board_key(key: String, code: String, params: Dictionary, size: Vector2i, bc7 := false) -> String:
	return _format_key(cache_key(key + "|board_rf1", code + BOARD_OUTPUTS, params, size), bc7)


# Read the value before releasing the pin. A trim can evict the just-collected
# map when every other key is still pinned (Artoo, PR 1776).
func _result(key: String) -> Variant:
	if _cache.has(key):
		var hit: Variant = _cache[key]
		_unpin(key)
		return hit
	var tree := _tree()
	if tree == null or _exiting:
		_unpin(key)
		return null
	var job: Variant = _jobs.get(key)
	if job == null:
		_unpin(key)
		return null
	var generation := _worker_generation
	while not job.done:
		await tree.process_frame
		# clear_static can run after hand-back removed this job from _jobs, but
		# before this waiter wakes. Its old pin was cleared with the cache.
		if generation != _worker_generation: return null
		if _exiting:
			if not job.get("cancelled", false): _unpin(key)
			return null
	# A dropped ticket's pins were already released. Do not unpin a fresh request for that key.
	if not job.get("cancelled", false): _unpin(key)
	return job.maps


func _request(key: String, work: Dictionary, urgent: bool) -> void:
	if _exiting: return
	_pin(key)
	if bool(work.get("persist", true)):
		_keep_after_bake[key] = true
		_evict_on_unpin.erase(key)
	if _cache.has(key):
		_record_source(key, "memory")
		return
	work["key"] = key
	work["started"] = Time.get_ticks_msec()
	_enqueue(work, urgent)


# The first enqueue starts the worker even before the service's deferred add.
# Urgent requests keep their own order and jump only jobs that have not started.
func _enqueue(work: Dictionary, urgent: bool) -> void:
	var key: String = work.key
	var loading := _loading()
	_mutex.lock()
	if loading: _save_ready = false
	var at := _queue.find_custom(func(pending: Dictionary) -> bool: return pending.key == key)
	if not _jobs.has(key):
		_jobs[key] = {"done": false, "maps": null}
		_insert_work(work, urgent)
	elif at >= 0:
		if bool(work.get("persist", true)) and not bool(_queue[at].get("persist", true)):
			_queue[at]["persist"] = true
		if urgent and not _queue[at].urgent:
			_insert_work(_queue.pop_at(at), true)
	# A job in flight (or awaiting hand-back) is never queued again.
	_held_keys[key] = true
	if _workers.is_empty():
		for i in clampi(worker_count, 1, 2):
			var worker := Worker.new()
			worker.id = i
			var err := worker.thread.start(_worker_loop.bind(worker))
			if err != OK:
				push_warning("Could not start world bake worker %d: %s" % [i, err])
				break
			_workers.append(worker)
		if _workers.is_empty():
			_queue.clear()
			_jobs[key].done = true
			_jobs.erase(key)
	_wake_locked()
	_mutex.unlock()


func _insert_work(work: Dictionary, urgent: bool) -> void:
	work["urgent"] = urgent
	if not urgent:
		_queue.append(work)
		return
	var at := 0
	while at < _queue.size() and _queue[at].urgent: at += 1
	_queue.insert(at, work)


func _wake_locked() -> void:
	for worker in _workers:
		if worker.sleeping and (_stopping or not worker.waiting_canvas or not worker.resume.is_empty()):
			worker.sleeping = false
			worker.wake.post()


func bake(key: String, code: String, params: Dictionary, size: Vector2i, strips: int, half_mips := false, urgent := false, half_float := false) -> Image:
	return await result(request_bake(key, code, params, size, strips, half_mips, urgent, half_float))


func request_bake(key: String, code: String, params: Dictionary, size: Vector2i, _strips: int, half_mips := false, urgent := false, half_float := false, persist := true) -> String:
	var owner := _owner()
	# WorldPlanet.backdrop_maps names the backdrop albedo pass planet|...|a. Leave packed data and all sky keys alone.
	var bc7: bool = owner._use_bc7(not half_mips and not half_float and key.begins_with("planet|") and key.ends_with("|a"), size)
	# Issue 1502 / 2662: sky panoramas bake to RGBA16F (FORMAT_RGBAH) on Forward+/Mobile to eliminate 8-bit banding.
	var use_half: bool = half_float and not half_mips and not bc7 and owner._display_renderer() != "gl_compatibility"
	key = _half_key(_format_key(cache_key(key, code, params, size), bc7), use_half)
	var work: Dictionary = owner._bake_job(code, params, size, false, use_half)   # the owner holds the recovery state
	work["half_mips"] = half_mips
	work["bc7"] = bc7
	work["persist"] = persist
	owner._request(key, work, urgent)
	return key


func _bake_job(code: String, params: Dictionary, size: Vector2i, board: bool, half_float := false) -> Dictionary:
	var renderer := _display_renderer()
	var visible := renderer != ""
	var work := {"code": code, "params": params.duplicate(true), "size": size, "board": board,
		"half_float": half_float, "folder": _folder(), "canvas": visible}
	work["compute"] = visible and renderer != "gl_compatibility" and not _device_unavailable \
		and not _failed_shaders.has(_shader_variant(work))
	return work


func _display_renderer() -> String:
	return "" if DisplayServer.get_name() == "headless" else RenderingServer.get_current_rendering_method()


func warm_pipeline(code: String, params: Dictionary) -> bool:
	var work := _bake_job(code, params, Vector2i(8, 8), false)
	if _exiting or not work.compute: return false
	var source := _compute_source(code, params, work.size)
	if source.has("error"): return false
	var variant := str(source.code).sha256_text()
	var key := "#warm:" + variant
	if _jobs.has(key): return false
	_mutex.lock()
	var busy := _pipeline_owner.has(variant) or _queue.any(func(q): return q.get("code") == code and not q.board and not q.half_float)
	_mutex.unlock()
	if busy: return false
	work.merge({"key": key, "warm": true, "persist": false})
	_enqueue(work, false)
	return _jobs.has(key)


static func _format_key(key: String, bc7: bool) -> String:
	return (key + "|bc7").sha256_text() if bc7 else key


static func _half_key(key: String, half_float: bool) -> String:
	return (key + "|rgba16f").sha256_text() if half_float else key


func _use_bc7(colour: bool, size: Vector2i) -> bool:
	# The compressor can pad the base level to whole blocks. Keep the requested dimensions instead.
	return bc7_enabled and colour and size.x > 0 and size.y > 0 and size.x % 4 == 0 and size.y % 4 == 0 and _supports_bc7()


func _supports_bc7() -> bool:
	return bc7_available()


static func bc7_available() -> bool:
	var rd := RenderingServer.get_rendering_device()
	return rd != null and rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_BC7_UNORM_BLOCK, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT) \
		and rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_BC7_SRGB_BLOCK, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT) \
		and _has_bc7_encoder()


static func _has_bc7_encoder() -> bool:
	# Stock Windows export templates omit the BC7 encoder even on GPUs that can sample BC7.
	# Probe one block once so those builds keep the original keys and reuse the lossless disk cache.
	if _bc7_encoder_available == null:
		var probe := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
		# Image.compress logs an engine error if the optional encoder is absent.
		var print_errors := Engine.print_error_messages
		Engine.print_error_messages = false
		var error := probe.compress(Image.COMPRESS_BPTC)
		Engine.print_error_messages = print_errors
		_bc7_encoder_available = error == OK and probe.get_format() == Image.FORMAT_BPTC_RGBA
	return bool(_bc7_encoder_available)


# The worker calls this to make its one local device (a test replaces it).
func _create_local_device() -> RenderingDevice:
	return RenderingServer.create_local_rendering_device()


static func _shader_variant(work: Dictionary) -> String:
	# Seed and parameters change the uniform data, not which shader is compiled.
	return "%s:%s:%s" % [str(work.get("board", false)), str(work.get("half_float", false)), str(work.get("code", "")).sha256_text()]


# Main thread: remember a compute failure the worker reported, and warn once per device or shader variant.
func _compute_failure(value: Dictionary, work: Dictionary) -> void:
	match value.get("failure", ""):
		"device":
			if _device_unavailable: return
			_device_unavailable = true
		"shader":
			var variant := _shader_variant(work)
			if _failed_shaders.has(variant): return
			_failed_shaders[variant] = true
		_:
			return
	push_warning("World bake compute failed, trying raster: " + str(value.get("error", "")))

# issue 1434 (LOAD17): the bakes handed back to the main thread since main.gd last read it (12-character keys)
static var handed_back := ""


static func take_handed_back() -> String:
	var s := handed_back
	handed_back = ""
	return s


func _loading() -> bool:
	var t := _tree()   # issue 1765: a service still waiting on its deferred add has no get_tree()
	return t != null and t.has_group(&"battle_loading")

var _last_process_ms := Time.get_ticks_msec()

func _process(_dt: float) -> void:
	if _exiting: return
	_refresh_worker()
	_collect_finished()
	_last_process_ms = Time.get_ticks_msec()


# Coalesce a burst into a single main-thread callback. Deferred calls drain
# even when ordinary node processing is paused. Keep _process as a second
# collection point and for authorizing saves. A reset empties the mailbox.
func _collect_finished() -> void:
	if _exiting or not is_inside_tree(): return
	_mutex.lock()
	var finished := _finished
	_finished = []
	_mutex.unlock()
	for reply in finished:
		var work: Dictionary = reply.work
		var key: String = work.key
		var value: Dictionary = reply.value
		if key == SAVE_JOB:
			if value.ok: written += 1
			else: write_failed += 1
			print("[world] %s %s later (stages ms %s)" % ["saved" if value.ok else "could not save", work.save.key, value.stages])
			continue
		var job: Dictionary = _jobs[key]
		if work.get("warm", false):
			print("[world] warmed bake pipeline %s on worker %d in %d ms%s" % [key.substr(6, 12), int(work.get("worker_id", -1)), int(value.get("ms", 0)), "" if bool(value.get("warmed", false)) else " (skipped)"])
			job.done = true
			_jobs.erase(key)
			continue
		_compute_failure(value, work)
		if value.get("canvas", false):
			_raster(work, job)
			continue
		job.maps = value.get("maps")
		job.done = true
		if job.maps != null:
			if _evict_on_unpin.has(key) and not _keep_after_bake.has(key):
				_drop_unsaved(key)
				if _pins.has(key):
					# Keep the completed map reachable for any pinned caller that calls result()
					# after _jobs.erase(key); last _unpin() immediately drops it via evict_memory().
					_cache[key] = job.maps
					_record_source(key, str(value.get("source", "")))
				else:
					_evict_on_unpin.erase(key)
			else:
				remember(key, job.maps)
				_record_source(key, str(value.get("source", "")))
				handed_back = (handed_back + " " if handed_back != "" else "") + key.left(12)
			var now := Time.get_ticks_msec()
			var late := now - int(work.get("worker_until", now))
			var stall := ", main thread frame before the hand-back %d ms" % (now - _last_process_ms) if late > 250 else ""
			print("[world] %s %s %dx%d in %d ms (worker; stages ms %s; queued at %d, worker from %d, worker %d until %d, handed back at %d ms%s)" % [
				value.source, key, work.size.x, work.size.y, now - work.started, value.get("stages", {}), work.started, work.get("worker_from", work.started), work.get("worker_id", -1), work.get("worker_until", now), now, stall])
		elif value.get("error", "") != "":
			push_error("World bake: " + value.error)
		_jobs.erase(key)


func _refresh_worker() -> void:
	if _exiting: return
	var loading := _loading()
	_mutex.lock()
	# Main authorizes only one low-priority write at a time, based on the live loading group.
	_save_ready = not loading and not _unsaved.is_empty() and _active_keys.is_empty()
	if _save_ready:
		var keep := {}
		for key in _cache: keep[key] = true
		for key in _jobs: keep[key] = true
		_held_keys = keep
		_wake_locked()
	_mutex.unlock()


func _exit_tree() -> void:
	_exiting = true
	_join_worker()
	if name == &"WorldBakes":
		clear_static()


# Called with _mutex held. A raster continuation belongs to the worker that
# requested it. While main draws, that worker sleeps without holding any lock.
func _take_locked(worker: Worker) -> Dictionary:
	if worker.waiting_canvas:
		var resume := worker.resume
		worker.resume = {}
		if not resume.is_empty(): worker.waiting_canvas = false
		return resume
	var work: Dictionary
	if not _retry_work.is_empty():
		work = _retry_work
		_retry_work = {}
	else:
		# Active disk misses awaiting the other device stay protected from
		# drop_waiting, just like a ticket retrying a failed second device.
		for i in _pipeline_transfers.size():
			if _pipeline_owner[_pipeline_transfers[i].pipeline_variant] == worker.id:
				work = _pipeline_transfers.pop_at(i)
				break
	if work.is_empty() and not _queue.is_empty():
		work = _queue.pop_front()
	elif work.is_empty() and _save_ready and _active_keys.is_empty():
		work = {"key": SAVE_JOB, "save": _unsaved.pop_front(), "keep": _held_keys.duplicate()}
		_save_ready = false
	if work.is_empty():
		return {}
	work["worker_id"] = worker.id
	work["worker_from"] = Time.get_ticks_msec()
	_active_keys[work.key] = worker.id
	return work


func _worker_loop(worker: Worker) -> void:
	while true:
		_mutex.lock()
		if _stopping:
			_mutex.unlock()
			break
		var work := _take_locked(worker)
		if work.is_empty():
			worker.sleeping = true
			_mutex.unlock()
			worker.wake.wait()
			continue
		_mutex.unlock()

		var value: Dictionary
		if work.key == SAVE_JOB:
			var save: Dictionary = work.save
			var stages := {}
			value = {"ok": _save(save.key, save.maps, work.keep, stages, save.folder), "stages": stages}
		else:
			value = _work(work, worker)
		work_stage = 0
		work["worker_until"] = Time.get_ticks_msec()
		_mutex.lock()
		if value.has("pipeline_variant"):
			# Disk misses alone need a device. Hand this one straight to the
			# owning worker, leaving this slot free to read unrelated maps.
			if not _stopping:
				work["pipeline_variant"] = value.pipeline_variant
				_pipeline_transfers.append(work)
				_wake_locked()
			_mutex.unlock()
			continue
		if value.get("retry", false):
			# Another worker owns a working device. Retire this slot and let
			# that worker take the original ticket, including all its pins.
			# Keep it active so drop_waiting cannot cancel it during transfer.
			if not _stopping:
				_retry_work = work
				for variant in _pipeline_owner.keys():
					if _pipeline_owner[variant] == worker.id:
						_pipeline_owner[variant] = 1 - worker.id
				_wake_locked()
			_mutex.unlock()
			print("[world] worker %d could not create a second device, continuing with one worker" % worker.id)
			break
		if value.has("save") and not _stopping:
			_unsaved.append({"key": work.key, "maps": value.save, "folder": work.folder})
			value.erase("save")
			value.stages["save"] = "deferred"
		worker.waiting_canvas = value.get("canvas", false)
		if not worker.waiting_canvas: _active_keys.erase(work.key)
		var notify := _finished.is_empty()
		_finished.append({"work": work, "value": value, "thread_id": OS.get_thread_caller_id()})
		_mutex.unlock()
		if notify:
			_collect_finished.call_deferred()
	# Release local RIDs on their creating thread. Main joins every started
	# thread (including a retired slot) before dropping the worker objects.
	_free_device(worker)


func _should_stop() -> bool:
	_mutex.lock()
	var stopping := _stopping
	_mutex.unlock()
	return stopping


func _raster(work: Dictionary, job: Dictionary) -> void:
	var params: Dictionary = work.params.duplicate()
	job["half_float"] = work.get("half_float", false)
	var images: Array[Image] = []
	for pass_id in (3 if work.board else 1):
		if work.board: params["pass_id"] = pass_id
		var img := await _canvas(work.code, params, work.size, job)
		if job.done or _exiting: return
		if img == null: break
		images.append(img)
	if work.board:
		work["raster_maps"] = images if images.size() == 3 else null
	else:
		work["raster_maps"] = images.front() if not images.is_empty() else null
	_mutex.lock()
	var worker := _workers[work.worker_id]
	worker.resume = work
	_wake_locked()
	_mutex.unlock()


static func _folder() -> String:
	return OS.get_environment("VS_WORLD_CACHE") if OS.has_environment("VS_WORLD_CACHE") else CACHE_DIR

func _work(work: Dictionary, worker: Worker) -> Dictionary:
	if work.get("warm", false):
		var output := _compute(worker, work.code, work.params, work.size, false)
		if output.get("retry", false): return {"retry": true}
		return {"warmed": output.has("maps"), "ms": Time.get_ticks_msec() - work.worker_from}
	var bc7: bool = work.get("bc7", false)
	var board: bool = work.get("board", false)
	var half_mips: bool = work.get("half_mips", false)
	var half_float: bool = work.get("half_float", false) and not board
	var persist: bool = bool(work.get("persist", true))
	if not work.has("pipeline_variant") and not work.has("raster_maps") and (bc7 or not work.has("path")):
		work_stage = 1
		_disk_mutex.lock()
		var hit: Variant = _disk_hit(work, board, bc7, half_float)
		if hit != null: _touch_locked(work.folder, work.key)
		_disk_mutex.unlock()
		if hit != null:
			if bc7 or half_float: return {"maps": hit, "source": "loaded BC7" if bc7 else "loaded RGBA16F"}
			return _mip_result(hit, "loaded", {}, half_mips)
	if work.has("path"):
		work_stage = 1
		var img: Image
		if str(work.path).ends_with(".json"):
			img = _authored_tiles(work.path, work.size)
		else:
			img = Image.load_from_file(work.path)
		if img == null or img.get_size() != work.size:
			return {"error": "Missing or wrong-size R01 map: " + str(work.path)}
		if _should_stop(): return {}
		work_stage = 5
		if work.get("split_relief", false):
			return {"maps": split_rocky_relief(img), "source": "authored"}
		return _mip_result(img, "authored", {}, false, bc7)
	if work.has("raster_maps"):
		var maps: Variant = work.raster_maps
		if maps != null and board: maps[2] = height_float(maps[2])
		return _mip_result(maps, "baked", {}, half_mips, bc7, persist)
	if not work.get("compute", false): return {"canvas": work.get("canvas", false)}
	var variant := _shader_variant(work)
	_mutex.lock()
	var compute := not _worker_failed_shaders.has(variant)
	_mutex.unlock()
	if compute:
		work_stage = 2
		var output := _compute(worker, work.code, work.params, work.size, board, half_float)
		if output.has("maps"):
			return _mip_result(output.maps, "baked", output.stages, half_mips, bc7, persist)
		match output.get("failure", ""):
			"device": pass
			"shader":
				_mutex.lock()
				_worker_failed_shaders[variant] = true
				_mutex.unlock()
			_: return output
		# Raster once; main warns once per device or variant.
		output["canvas"] = work.get("canvas", false)
		return output
	return {"canvas": work.get("canvas", false)}


# Disk reads and their hit stamps share the save/prune lock. Never nest it
# with the queue lock. The folder was captured at enqueue, even for late saves.
static var _disk_mutex := Mutex.new()

static func _disk_hit(work: Dictionary, board: bool, bc7: bool, half_float: bool) -> Variant:
	if board:
		var b_path: String = work.folder.path_join(work.key + (BC7_SUFFIX if bc7 else BOARD_SUFFIX))
		return _load_board(b_path, work.size, bc7) if FileAccess.file_exists(b_path) else null
	if bc7:
		var c_path: String = work.folder.path_join(work.key + BC7_SUFFIX)
		return _load_bc7(c_path, work.size) if FileAccess.file_exists(c_path) else null
	if half_float:
		var h_path: String = work.folder.path_join(work.key + HALF_SUFFIX)
		return _load_half(h_path, work.size) if FileAccess.file_exists(h_path) else null
	# Issue 4107: backdrop planets, moons and RGBA8 skies serialize as binary .bake with mips.
	# Fall back cleanly to pre-Wave-5C .png cache entries if present on disk.
	var bake_path: String = work.folder.path_join(work.key + BOARD_SUFFIX)
	if FileAccess.file_exists(bake_path):
		var hit := _load_single(bake_path, work.size)
		if hit != null:
			return hit
	var png_path: String = work.folder.path_join(work.key + ".png")
	if FileAccess.file_exists(png_path):
		return _load_png(png_path, work.size)
	return null


static func _mip_result(maps: Variant, source: String, stages: Dictionary, half_mips: bool, bc7 := false, persist := true) -> Dictionary:
	if maps == null: return {}
	work_stage = 5
	var t := Time.get_ticks_usec()
	var result := {"maps": maps, "source": source, "stages": stages}
	var is_half := (not (maps is Array)) and maps is Image and (maps as Image).get_format() == Image.FORMAT_RGBAH
	var raw_height: Image = null
	if persist and source == "baked" and not bc7 and not is_half and half_mips and maps is Image:
		# Legacy packed-height map needs its unconverted RGBA8 copy (with mips for binary .bake).
		raw_height = (maps as Image).duplicate() as Image
		if raw_height.get_format() != Image.FORMAT_RGBA8:
			raw_height.convert(Image.FORMAT_RGBA8)
		if not raw_height.has_mipmaps():
			raw_height.generate_mipmaps()
	if half_mips:
		maps = height_float(maps)
		result.maps = maps
	for img in (maps if maps is Array else [maps]):
		if not img.has_mipmaps(): img.generate_mipmaps()
	stages["mips"] = (Time.get_ticks_usec() - t) / 1000
	if persist and source == "baked" and not bc7:
		# Save all non-BC7 maps (board, RGBA16F sky, RGBA8 planet/moon/sky) with generated mips as binary .bake/.bake16.
		result["save"] = raw_height if raw_height != null else result.maps
	if bc7:
		# Only board albedo + ocean alpha. Board B packs relief and masks, and H is float height.
		var colour := _compress_bc7(maps[0] if maps is Array else maps, stages)
		if colour != null:
			if maps is Array: maps[0] = colour
			else: result.maps = colour
			if persist:
				result["save"] = result.maps
	return result


static func _compress_bc7(img: Image, stages: Dictionary) -> Image:
	if img.get_format() not in [Image.FORMAT_RGBA8, Image.FORMAT_RGB8]: return null
	var colour := img.duplicate() as Image
	var t := Time.get_ticks_usec()
	var error := colour.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC)
	stages["bc7_encode"] = (Time.get_ticks_usec() - t) / 1000
	if error != OK or colour.get_format() != Image.FORMAT_BPTC_RGBA or colour.get_size() != img.get_size(): return null
	if colour.get_mipmap_count() != img.get_mipmap_count() or colour.get_data_size() != _bc7_map_bytes(img.get_size()): return null
	return colour


static func _load_bc7(path: String, size: Vector2i) -> Image:
	var bytes := _bc7_map_bytes(size)
	if FileAccess.get_size(path) != bytes: return null
	var data := FileAccess.get_file_as_bytes(path)
	if data.size() != bytes: return null
	return Image.create_from_data(size.x, size.y, true, Image.FORMAT_BPTC_RGBA, data)


static func _bc7_map_bytes(size: Vector2i) -> int:
	var bytes := 16   # the final 1x1 mip still needs one 4x4 block
	while size != Vector2i.ONE:
		bytes += 16 * ((size.x + 3) >> 2) * ((size.y + 3) >> 2)
		size = (size / 2).max(Vector2i.ONE)
	return bytes


static func _load_png(path: String, size: Vector2i) -> Image:
	var img := Image.load_from_file(path)
	return img if img != null and not img.is_empty() and img.get_size() == size else null


# Single-image binary .bake entry (RGBA8 with full mip chain): warm loads skip PNG decode and mip rebuild.
static func _load_single(path: String, size: Vector2i) -> Image:
	if size.x <= 0 or size.y <= 0:
		return null
	var bytes := _board_map_bytes(size)
	if FileAccess.get_size(path) != bytes:
		return null
	var data := FileAccess.get_file_as_bytes(path)
	if data.size() != bytes:
		return null
	return Image.create_from_data(size.x, size.y, true, Image.FORMAT_RGBA8, data)


# One atomic board entry, with three native image buffers including their mips.
# A warm battle reads them directly: no PNG decode, pixel conversion or mip build.
static func _load_board(path: String, size: Vector2i, bc7 := false) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return null
	var bytes := _board_map_bytes(size)
	var colour_bytes := _bc7_map_bytes(size) if bc7 else bytes
	if f.get_length() != colour_bytes + bytes * (BOARD_FORMATS.size() - 1): return null
	var maps: Array[Image] = []
	for i in BOARD_FORMATS.size():
		var format: Image.Format = Image.FORMAT_BPTC_RGBA if bc7 and i == 0 else BOARD_FORMATS[i]
		var length := colour_bytes if i == 0 else bytes
		var data := f.get_buffer(length)
		if data.size() != length: return null
		maps.append(Image.create_from_data(size.x, size.y, true, format, data))
	return maps


static func _board_map_bytes(size: Vector2i) -> int:
	var bytes := 0
	while size != Vector2i.ONE:
		bytes += 4 * size.x * size.y
		size = (size / 2).max(Vector2i.ONE)
	return bytes + 4


static func _load_half(path: String, size: Vector2i) -> Image:
	var bytes := _half_map_bytes(size)
	if FileAccess.get_size(path) != bytes: return null
	var data := FileAccess.get_file_as_bytes(path)
	if data.size() != bytes: return null
	return Image.create_from_data(size.x, size.y, true, Image.FORMAT_RGBAH, data)


static func _half_map_bytes(size: Vector2i) -> int:
	var bytes := 0
	while size != Vector2i.ONE:
		bytes += 8 * size.x * size.y
		size = (size / 2).max(Vector2i.ONE)
	return bytes + 8


static func _save(key: String, maps: Variant, keep: Dictionary, stages: Dictionary, folder: String) -> bool:
	_disk_mutex.lock()
	var saved := _save_locked(key, maps, keep, stages, folder)
	_disk_mutex.unlock()
	return saved


static func _save_locked(key: String, maps: Variant, keep: Dictionary, stages: Dictionary, folder: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(folder) != OK: return false
	var first: Image = maps[0] if maps is Array else maps
	var bc7 := first.get_format() == Image.FORMAT_BPTC_RGBA
	var is_half := (not (maps is Array)) and first.get_format() == Image.FORMAT_RGBAH
	var suffix := BC7_SUFFIX if bc7 else (HALF_SUFFIX if is_half else BOARD_SUFFIX)
	var path := folder.path_join(key + suffix)
	work_stage = 3
	var t := Time.get_ticks_usec()
	stages["save_began"] = Time.get_ticks_msec()
	var tmp := path + ".tmp"
	var to_store: Array
	if maps is Array:
		to_store = maps
	elif bc7 or is_half:
		to_store = [maps]
	else:
		var save_img: Image = first
		if save_img.get_format() != Image.FORMAT_RGBA8 or not save_img.has_mipmaps():
			save_img = save_img.duplicate() as Image
			if save_img.get_format() != Image.FORMAT_RGBA8:
				save_img.convert(Image.FORMAT_RGBA8)
			if not save_img.has_mipmaps():
				save_img.generate_mipmaps()
		if save_img.get_data().size() != _board_map_bytes(save_img.get_size()):
			work_stage = 0
			return false
		to_store = [save_img]
	var stored: bool = _store_maps(tmp, to_store)
	var ok := stored and DirAccess.rename_absolute(tmp, path) == OK
	if not ok and FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	stages["save"] = (Time.get_ticks_usec() - t) / 1000
	if ok:
		if suffix == BOARD_SUFFIX:
			var legacy_png := folder.path_join(key + ".png")
			if FileAccess.file_exists(legacy_png):
				DirAccess.remove_absolute(legacy_png)
		work_stage = 4
		t = Time.get_ticks_usec()
		_prune_locked(folder, CACHE_CAP_BYTES, keep, key)
		stages["prune"] = (Time.get_ticks_usec() - t) / 1000
	work_stage = 0
	return ok


static func _store_maps(path: String, maps: Array) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null: return false
	for img: Image in maps:
		if not f.store_buffer(img.get_data()): return false
	f.close()
	return true


# Issue 1765: a 16-bit height packed big-endian in R and G, as one 32-bit float channel (0 to 1). Worker thread only.
# Neon (PR 1776 review, item 6): this runs on the worker for every cold and warm load of a baked look, about 1.6 s per
# 4K map on the PC. The image is cut to its two height bytes (RG8, in native code), each pixel is read as one 16-bit
# word and looked up in a 64K table of the exact heights: about half the time of the per-byte loop, same values.
static var _height_lut := PackedFloat32Array()
static var _height_mutex := Mutex.new()

static func _height_table() -> PackedFloat32Array:
	_height_mutex.lock()
	if _height_lut.is_empty():
		var lut := PackedFloat32Array()
		lut.resize(65536)
		for v in 65536: lut[v] = float((v & 255) * 256 + (v >> 8)) / 65535.0   # the word reads low byte first: R is v & 255
		_height_lut = lut
	_height_mutex.unlock()
	return _height_lut

static func height_float(img: Image) -> Image:
	if img.get_format() != Image.FORMAT_RG8: img.convert(Image.FORMAT_RG8)
	var src := img.get_data()
	var n := img.get_width() * img.get_height()
	var out := PackedFloat32Array()
	out.resize(n)
	var lut := _height_table()
	for i in n:
		out[i] = lut[src.decode_u16(i * 2)]
	return Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RF, out.to_byte_array())

# R01's source RGBA8 is height (R high, G low), roughness (B), and cloud coverage (A). Decode the height before
# filtering to avoid seams at byte carries. The other two channels are linear masks, not a stored normal.
static func split_rocky_relief(img: Image) -> RockyRelief:
	if img.get_format() != Image.FORMAT_RGBA8: img.convert(Image.FORMAT_RGBA8)
	var size := img.get_size()
	var count := size.x * size.y
	var heights := PackedFloat32Array()
	heights.resize(count)
	var masks := PackedByteArray()
	masks.resize(count * 2)
	var lut := _height_table()
	var src := img.get_data()
	for i in count:
		var rgba := src.decode_u32(i * 4)
		heights[i] = lut[rgba & 0xffff]
		masks.encode_u16(i * 2, rgba >> 16)
	var relief := RockyRelief.new()
	relief.height = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RF, heights.to_byte_array())
	relief.masks = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RG8, masks)
	relief.height.generate_mipmaps()
	relief.masks.generate_mipmaps()
	return relief


static func _authored_tiles(path: String, size: Vector2i) -> Image:
	var desc = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not desc is Dictionary: return null
	var stored_size: Array = desc.get("size", [])
	if stored_size.size() != 2 or Vector2i(int(stored_size[0]), int(stored_size[1])) != size: return null
	var tiles: Array = desc.get("tiles", [])
	if tiles.size() != 16: return null
	var image := Image.create(size.x, size.y, false, int(desc.get("format", -1)))
	var positions := {}
	for entry in tiles:
		var pos := Vector2i(int(entry.x), int(entry.y))
		var tile_size := size / 4
		if pos.x < 0 or pos.y < 0 or pos.x % tile_size.x or pos.y % tile_size.y or pos.x >= size.x or pos.y >= size.y or positions.has(pos): return null
		positions[pos] = true
		var resource := ResourceLoader.load(path.get_base_dir().path_join(str(entry.file)), "Resource", ResourceLoader.CACHE_MODE_IGNORE)
		if resource == null: return null
		var tile: Image = null
		if desc.get("encoding", "") == "webp_resource_v1":
			tile = Image.new()
			if tile.load_webp_from_buffer(resource.get_meta("webp", PackedByteArray())) != OK: return null
			tile.convert(image.get_format())
		else:
			tile = resource as Image
		if tile == null or tile.get_size() != tile_size or tile.get_format() != image.get_format(): return null
		image.blit_rect(tile, Rect2i(Vector2i.ZERO, tile_size), pos)
	return image

# Issue 1265. The index maps a cache key to the unix time a battle last loaded or saved it. A missing stamp (older
# bakes, a lost write) falls back to the newer of the file's modified and access times. Runs on the bake worker only.
static func _read_used(folder: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(folder.path_join(USED_INDEX))
	var parsed = JSON.parse_string(text) if text != "" else null
	return parsed if parsed is Dictionary else {}

static func _write_used(folder: String, used: Dictionary) -> void:
	var path := folder.path_join(USED_INDEX)
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null: return
	f.store_string(JSON.stringify(used))
	f.close()
	DirAccess.rename_absolute(path + ".tmp", path)

static func touch(folder: String, key: String, now: float = -1.0) -> void:
	_disk_mutex.lock()
	_touch_locked(folder, key, now)
	_disk_mutex.unlock()

static func _touch_locked(folder: String, key: String, now: float = -1.0) -> void:
	var used := _read_used(folder)
	used[key] = Time.get_unix_time_from_system() if now < 0.0 else now
	_write_used(folder, used)

# Removes stale .tmp files, then least recently used maps until the folder is under cap. Only names the game writes
# (64 hex digits with .png, .bake or .bc7, their .tmp files, used.json's .tmp) are removed. `keep` and `fresh` (the
# map just saved) are never removed. Returns what it did, for logs and the check.
static func prune(folder: String, cap: int, keep: Dictionary, fresh: String, now: float = -1.0) -> Dictionary:
	_disk_mutex.lock()
	var result := _prune_locked(folder, cap, keep, fresh, now)
	_disk_mutex.unlock()
	return result

static func _prune_locked(folder: String, cap: int, keep: Dictionary, fresh: String, now: float = -1.0) -> Dictionary:
	if now < 0.0: now = Time.get_unix_time_from_system()
	var used := _read_used(folder)
	if fresh != "": used[fresh] = now
	var maps: Array = []
	var total := 0
	var removed: Array = []
	for name in DirAccess.get_files_at(folder):
		if not _bake_name(name): continue   # only names the game writes, never a stranger's file
		var path := folder.path_join(name)
		if name.ends_with(".tmp"):
			if now - FileAccess.get_modified_time(path) > TMP_MAX_AGE and DirAccess.remove_absolute(path) == OK:
				removed.append(name)
			continue
		if name == USED_INDEX: continue
		var key := name.get_basename()
		var size := FileAccess.get_size(path)
		var stamp: float = float(used.get(key, maxi(FileAccess.get_modified_time(path), FileAccess.get_access_time(path))))
		maps.append({"key": key, "path": path, "size": size, "stamp": stamp})
		total += size
	var before := total
	if total > cap:
		maps.sort_custom(func(a, b): return a.stamp < b.stamp)
		for m in maps:
			if total <= cap: break
			if keep.has(m.key) or m.key == fresh: continue
			if DirAccess.remove_absolute(m.path) == OK:
				total -= int(m.size)
				removed.append(m.path.get_file())
	removed.append_array(_sweep_old_versions(folder, folder == CACHE_DIR))
	var live := {}
	for m in maps:
		if FileAccess.file_exists(m.path) and used.has(m.key): live[m.key] = used[m.key]
	_write_used(folder, live)
	if not removed.is_empty():
		print("[world] bake cache %d -> %d MB (cap %d MB), removed %d files" % [before >> 20, total >> 20, cap >> 20, removed.size()])
	return {"before": before, "after": total, "removed": removed}

# Issue 1265 (Board, Nov 20: the PC held 0.15 GB of v2 never read again): bake folders of older cache versions under
# the game's own cache root (user://world_bakes/v1 .. v<N-1>) are cleared once per run. Never for a VS_WORLD_CACHE
# override (Artoo on PR 1295: its neighbours are not the game's). Only cache names written by that version go, then
# the folder if it is empty. Anything else stays.
static var _old_swept := false

static func _bake_name(f: String) -> bool:
	if f == USED_INDEX or f == USED_INDEX + ".tmp": return true
	var name := f.trim_suffix(".tmp")
	if not (name.ends_with(".png") or name.ends_with(BOARD_SUFFIX) or name.ends_with(BC7_SUFFIX) or name.ends_with(HALF_SUFFIX)): return false
	var key := name.get_basename()
	if key.length() != 64: return false
	for c in key:
		if not c in "0123456789abcdef": return false
	return true

static func _sweep_old_versions(folder: String, owned: bool) -> Array:
	var removed: Array = []
	var name := folder.get_file()
	if not owned or _old_swept or not name.begins_with("v") or not name.substr(1).is_valid_int(): return removed
	_old_swept = true
	var parent := folder.get_base_dir()
	for n in range(1, int(name.substr(1))):
		var old := parent.path_join("v%d" % n)
		if not DirAccess.dir_exists_absolute(old): continue
		for f in DirAccess.get_files_at(old):
			var name_on_disk := f.trim_suffix(".tmp")
			if n < 3 and (name_on_disk.ends_with(BOARD_SUFFIX) or name_on_disk.ends_with(BC7_SUFFIX) or name_on_disk.ends_with(HALF_SUFFIX)): continue
			if _bake_name(f) and DirAccess.remove_absolute(old.path_join(f)) == OK: removed.append("v%d/%s" % [n, f])
		if DirAccess.get_files_at(old).is_empty() and DirAccess.get_directories_at(old).is_empty():
			DirAccess.remove_absolute(old)
	return removed

# Swap only the legacy pass selector, leaving the recipe and its raster shader
# unchanged. Keep the previous height quantization, but write the value directly.
const PASS_SELECTOR := "\n\tvec4 o;\n\tif (pass_id == 2)"
const BOARD_OUTPUTS := """
	float dither = (hh(vec3(px, seed)) - 0.5) / 255.0;
	vec4 a = vec4(clamp(alb, 0.0, 1.0), ocean);
	vec4 b = vec4(cloud, lights, clamp(relief, 0.0, 1.0), lava);
	a.rgb += dither;
	b.rgb += dither;
	float h = floor(clamp(relief, 0.0, 1.0) * 65535.0 + 0.5) / 65535.0;
	imageStore(out_a, pixel, a);
	imageStore(out_b, pixel, b);
	imageStore(out_h, pixel, vec4(h, 0.0, 0.0, 1.0));
}
"""

# Only native half-float targets skip sky quantization dither. The input string
# stays identical for default RGBA8/cache keys and the Compatibility raster.
static func _bake_target_code(code: String, half_float: bool) -> String:
	const SKY_DITHER := preload("res://world/world_sky.gd").SKY_BAKE_DITHER
	return code.replace(SKY_DITHER, "") if half_float else code


# Reuse the canvas shader's GLSL-compatible math with a storage buffer for its uniforms.
static func _compute_source(code: String, params: Dictionary, size: Vector2i, board := false, half_float := false) -> Dictionary:
	if board:
		var at := code.rfind(PASS_SELECTOR)
		if at == -1: return {"error": "Board bake: missing pass selector"}
		code = code.left(at) + BOARD_OUTPUTS
	code = _bake_target_code(code, half_float and not board)
	code = code.replace("shader_type canvas_item;", "").replace("render_mode unshaded, blend_disabled;", "")
	var rx := RegEx.new()
	rx.compile("(?m)^uniform (float|int|vec2|vec3|vec4) (\\w+)(?:\\[(\\d+)\\])?[^;]*;")
	var values := PackedFloat32Array()
	var defines := ""
	var arrays := {}
	var uniforms := params.duplicate(true)
	uniforms.merge({"full_size": Vector2(size), "strip_y0": 0.0, "strip_h": float(size.y)}, true)
	for match_ in rx.search_all(code):
		var type := match_.get_string(1)
		var name := match_.get_string(2)
		var count := maxi(1, int(match_.get_string(3)))
		var offset := values.size() / 4
		if not uniforms.has(name): return {"error": "Missing bake uniform " + name}
		var value = uniforms[name]
		if match_.get_string(3) != "":
			arrays[name] = offset
		else:
			var expr := "bake_data.values[%d]" % offset
			match type:
				"float": expr += ".x"
				"int": expr = "int(" + expr + ".x)"
				"vec2": expr += ".xy"
				"vec3": expr += ".xyz"
			defines += "#define %s (%s)\n" % [name, expr]
		for i in count:
			var v = value[i] if match_.get_string(3) != "" else value
			match type:
				"float", "int": values.append_array([float(v), 0.0, 0.0, 0.0])
				"vec2": values.append_array([v.x, v.y, 0.0, 0.0])
				"vec3": values.append_array([v.x, v.y, v.z, 0.0])
				"vec4": values.append_array([v.x, v.y, v.z, v.w])
	code = rx.sub(code, "", true)
	for name in arrays:
		rx.compile(name + "\\[([^\\]]+)\\]")
		code = rx.sub(code, "bake_data.values[%d + ($1)]" % arrays[name], true)
	code = code.replace("void fragment()", "void bake_pixel()")
	var header := "#version 450\nlayout(local_size_x=8, local_size_y=8, local_size_z=1) in;\n"
	if board:
		header += "layout(set=0,binding=0,rgba8) uniform writeonly image2D out_a;\n"
		header += "layout(set=0,binding=2,rgba8) uniform writeonly image2D out_b;\n"
		header += "layout(set=0,binding=3,r32f) uniform writeonly image2D out_h;\n"
	elif half_float:
		header += "layout(set=0,binding=0,rgba16f) uniform writeonly image2D output_image;\n"
	else:
		header += "layout(set=0,binding=0,rgba8) uniform writeonly image2D output_image;\n"
	header += "layout(set=0,binding=1,std430) readonly buffer BakeData { vec4 values[]; } bake_data;\n"
	header += "layout(push_constant,std430) uniform Tile { int y; } tile;\nvec2 UV; vec4 COLOR;\n"
	if board: header += "ivec2 pixel;\n"
	var entry := "\nvoid main() { ivec2 p=ivec2(gl_GlobalInvocationID.xy)+ivec2(0,tile.y); if(any(greaterThanEqual(p,ivec2(full_size)))) return; UV=(vec2(p)+0.5)/full_size; "
	entry += "pixel=p; bake_pixel(); }\n" if board else "bake_pixel(); imageStore(output_image,p,COLOR); }\n"
	return {"code": header + defines + code + entry, "data": values.to_byte_array()}


# Key by the actual generated program, excluding the uniforms. Local device
# resources stay on the creating thread, even for concurrent first requests.
func _claim_pipeline(worker: Worker, program: String) -> Dictionary:
	var variant := program.sha256_text()
	_mutex.lock()
	var owner: int = _pipeline_owner.get_or_add(variant, worker.id)
	_mutex.unlock()
	return {} if owner == worker.id else {"pipeline_variant": variant}


static func _spirv_dir() -> String:
	if _spirv_dir_override != "":
		return _spirv_dir_override
	var env_dir := OS.get_environment("VS_WORLD_SPIRV_CACHE")
	return env_dir if env_dir != "" else SPIRV_CACHE_DIR


static func _engine_version_string() -> String:
	var info := Engine.get_version_info()
	return "%s|%s" % [str(info.get("string", "")), str(info.get("hash", ""))]


static func spirv_cache_key(code: String, engine_version := "") -> String:
	var ver := engine_version if engine_version != "" else _engine_version_string()
	return ("v%d|%s|%s" % [SPIRV_VERSION, ver, code]).sha256_text()


static func _sha256_bytes(data: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish()


static func pack_spirv_blob(bytecode: PackedByteArray) -> PackedByteArray:
	if bytecode.is_empty():
		return PackedByteArray()
	var digest := _sha256_bytes(bytecode)
	if digest.size() != 32:
		return PackedByteArray()
	var header := PackedByteArray()
	header.resize(SPIRV_HEADER_BYTES)
	var magic := SPIRV_MAGIC.to_ascii_buffer()
	for i in 4:
		header[i] = magic[i]
	header.encode_u32(4, SPIRV_VERSION)
	header.encode_u32(8, bytecode.size())
	for i in 32:
		header[12 + i] = digest[i]
	header.append_array(bytecode)
	return header


static func unpack_spirv_blob(raw: PackedByteArray) -> PackedByteArray:
	if raw.size() <= SPIRV_HEADER_BYTES:
		return PackedByteArray()
	if raw.slice(0, 4).get_string_from_ascii() != SPIRV_MAGIC:
		return PackedByteArray()
	if raw.decode_u32(4) != SPIRV_VERSION:
		return PackedByteArray()
	var payload_len := raw.decode_u32(8)
	if payload_len == 0 or raw.size() != SPIRV_HEADER_BYTES + payload_len:
		return PackedByteArray()
	var expected := raw.slice(12, 44)
	var payload := raw.slice(SPIRV_HEADER_BYTES)
	if _sha256_bytes(payload) != expected:
		return PackedByteArray()
	return payload


static func _spirv_cache_name(fname: String) -> bool:
	var base := fname.trim_suffix(".tmp")
	if not (base.ends_with(".spv") or base.ends_with(".rdbin")):
		return false
	var stem := base.get_basename()
	if stem.length() != 64:
		return false
	for c in stem:
		if not c in "0123456789abcdef":
			return false
	return true


static func _prune_spirv_dir_locked(abs_dir: String, keep_file: String) -> void:
	var entries: Array[Dictionary] = []
	for fname in DirAccess.get_files_at(abs_dir):
		if fname.ends_with(".tmp") or not _spirv_cache_name(fname):
			continue
		var full := abs_dir.path_join(fname)
		entries.append({"name": fname, "path": full, "mtime": FileAccess.get_modified_time(full)})
	if entries.size() <= SPIRV_CACHE_MAX_FILES:
		return
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["mtime"]) < int(b["mtime"]))
	var excess := entries.size() - SPIRV_CACHE_MAX_FILES
	for entry in entries:
		if excess <= 0:
			break
		if str(entry["name"]) == keep_file:
			continue
		if DirAccess.remove_absolute(str(entry["path"])) == OK:
			excess -= 1


static func save_spirv_cache(key: String, bytecode: PackedByteArray, dir_override := "", ext := ".spv") -> bool:
	var blob := pack_spirv_blob(bytecode)
	if blob.is_empty():
		return false
	var raw_dir := dir_override if dir_override != "" else _spirv_dir()
	var abs_dir := ProjectSettings.globalize_path(raw_dir)
	_spirv_disk_mutex.lock()
	if DirAccess.make_dir_recursive_absolute(abs_dir) != OK:
		_spirv_disk_mutex.unlock()
		return false
	var fname := key + ext
	var path := abs_dir.path_join(fname)
	var tmp := path + ".%d.tmp" % OS.get_thread_caller_id()
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		_spirv_disk_mutex.unlock()
		return false
	var stored := f.store_buffer(blob)
	f.flush()
	var err := f.get_error()
	f.close()
	var ok := stored and err == OK and DirAccess.rename_absolute(tmp, path) == OK
	if not ok and FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	if ok:
		_prune_spirv_dir_locked(abs_dir, fname)
	_spirv_disk_mutex.unlock()
	return ok


static func load_spirv_cache(key: String, dir_override := "", ext := ".spv") -> PackedByteArray:
	var raw_dir := dir_override if dir_override != "" else _spirv_dir()
	var abs_dir := ProjectSettings.globalize_path(raw_dir)
	var path := abs_dir.path_join(key + ext)
	_spirv_disk_mutex.lock()
	if not FileAccess.file_exists(path):
		_spirv_disk_mutex.unlock()
		return PackedByteArray()
	var raw := FileAccess.get_file_as_bytes(path)
	var payload := unpack_spirv_blob(raw)
	if payload.is_empty():
		DirAccess.remove_absolute(path)
	_spirv_disk_mutex.unlock()
	return payload


static func _invalidate_spirv_cache(key: String, dir_override := "", ext := ".spv") -> void:
	var raw_dir := dir_override if dir_override != "" else _spirv_dir()
	var abs_dir := ProjectSettings.globalize_path(raw_dir)
	var path := abs_dir.path_join(key + ext)
	_spirv_disk_mutex.lock()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	_spirv_disk_mutex.unlock()


func _compute(worker: Worker, code: String, params: Dictionary, size: Vector2i, board: bool, half_float := false) -> Dictionary:
	var use_half := half_float and not board
	var source := _compute_source(code, params, size, board, use_half)
	if source.has("error"): return {"error": source.error, "failure": "shader"}
	if not board:
		var transfer := _claim_pipeline(worker, source.code)
		if not transfer.is_empty(): return transfer
	var stages := {"began": Time.get_ticks_msec()}
	var t := Time.get_ticks_usec()
	_shared_rd_mutex.lock()
	if _shared_rd_closing:
		_shared_rd_mutex.unlock()
		return {}
	if _shared_rd != null:
		worker.rd = _shared_rd
		_shared_rd_reuses += 1
	elif not _worker_no_device:
		_device_mutex.lock()
		var created := _create_local_device()
		var retry := created == null and _has_device
		if created != null:
			_has_device = true
			_shared_rd = created
			_shared_rd_creates += 1
			worker.rd = _shared_rd
		elif not retry:
			_worker_no_device = true
		_device_mutex.unlock()
		stages["device"] = (Time.get_ticks_usec() - t) / 1000
		if retry:
			_shared_rd_mutex.unlock()
			return {"retry": true}
		if worker.rd == null:
			_shared_rd_mutex.unlock()
			return {"error": "Local RenderingDevice is unavailable", "failure": "device"}
	else:
		_shared_rd_mutex.unlock()
		return {"error": "Local RenderingDevice is unavailable", "failure": "device"}
	_shared_rd_mutex.unlock()
	var compiled := _pipeline(worker, source.code, stages)
	if compiled.has("error"): return {"error": compiled.error, "failure": "shader"}
	if compiled.is_empty() or _should_stop(): return {}

	var formats := [RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT if use_half else RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM]
	if board: formats.append_array([RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, RenderingDevice.DATA_FORMAT_R32_SFLOAT])
	var usage := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var outputs: Array[RID] = []
	var buffer := RID()
	var uniforms := RID()
	_shared_rd_mutex.lock()
	if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
		_shared_rd_mutex.unlock()
		return {}
	for format in formats:
		if not worker.rd.texture_is_format_supported_for_usage(format, usage):
			_shared_rd_mutex.unlock()
			return {"error": "Unsupported world bake texture format: %d" % format, "failure": "shader"}
	var bindings: Array[RDUniform] = []
	for i in formats.size():
		var format := RDTextureFormat.new()
		format.width = size.x
		format.height = size.y
		format.format = formats[i]
		format.usage_bits = usage
		var output := worker.rd.texture_create(format, RDTextureView.new())
		if not output.is_valid():
			_free_bake_rids_locked(worker, RID(), RID(), outputs)
			_shared_rd_mutex.unlock()
			return {"error": "Could not allocate world bake output"}
		outputs.append(output)
		bindings.append(_binding(RenderingDevice.UNIFORM_TYPE_IMAGE, [0, 2, 3][i], output))
	buffer = worker.rd.storage_buffer_create(source.data.size(), source.data)
	if not buffer.is_valid():
		_free_bake_rids_locked(worker, RID(), buffer, outputs)
		_shared_rd_mutex.unlock()
		return {"error": "Could not allocate world bake uniforms"}
	bindings.append(_binding(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, buffer))
	uniforms = worker.rd.uniform_set_create(bindings, compiled.shader, 0)
	if not uniforms.is_valid():
		_free_bake_rids_locked(worker, uniforms, buffer, outputs)
		_shared_rd_mutex.unlock()
		return {"error": "Could not bind world bake pipeline"}
	_shared_rd_mutex.unlock()

	var completed := _dispatch_strips(worker, compiled.pipeline, uniforms, size, stages)
	if not completed:
		_free_bake_rids(worker, uniforms, buffer, outputs)
		return {}

	t = Time.get_ticks_usec()
	var raw_maps: Array[PackedByteArray] = []
	var px_bytes := 8 if use_half else 4
	_shared_rd_mutex.lock()
	if not _shared_rd_closing and worker.rd != null and worker.rd == _shared_rd:
		for i in outputs.size():
			var bytes := worker.rd.texture_get_data(outputs[i], 0)
			if bytes.size() != size.x * size.y * px_bytes:
				break
			raw_maps.append(bytes)
		_free_bake_rids_locked(worker, uniforms, buffer, outputs)
	_shared_rd_mutex.unlock()
	var maps: Array[Image] = []
	for i in raw_maps.size():
		var img_fmt: Image.Format = Image.FORMAT_RGBAH if use_half else BOARD_FORMATS[i]
		maps.append(Image.create_from_data(size.x, size.y, false, img_fmt, raw_maps[i]))
	stages["readback"] = (Time.get_ticks_usec() - t) / 1000
	if maps.size() != formats.size(): return {"error": "Incomplete bake readback"}
	return {"maps": maps if board else maps.front(), "stages": stages}


func _pipeline(worker: Worker, code: String, stages: Dictionary) -> Dictionary:
	_shared_rd_mutex.lock()
	if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
		_shared_rd_mutex.unlock()
		return {}
	if _shared_pipelines.has(code):
		var existing: Dictionary = _shared_pipelines[code]
		worker.pipelines[code] = existing
		_shared_rd_mutex.unlock()
		return existing
	var device_uuid := worker.rd.get_device_pipeline_cache_uuid()
	_shared_rd_mutex.unlock()

	var spv_key := spirv_cache_key(code)
	var bin_key := spirv_cache_key(code + "|" + device_uuid) if device_uuid != "" else ""
	_spirv_disk_mutex.lock()
	var mem_spv: PackedByteArray = _spirv_mem.get(spv_key, PackedByteArray())
	_spirv_disk_mutex.unlock()
	var cached_bin := load_spirv_cache(bin_key, "", ".rdbin") if bin_key != "" else PackedByteArray()
	var cached_spv := mem_spv if not mem_spv.is_empty() else (load_spirv_cache(spv_key) if cached_bin.is_empty() else PackedByteArray())

	var compiled: Dictionary = {}
	var new_spv := PackedByteArray()
	var new_bin := PackedByteArray()
	var stale_bin := false
	var stale_spv := false

	_shared_rd_mutex.lock()
	if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
		_shared_rd_mutex.unlock()
		return {}
	if _shared_pipelines.has(code):
		var hit: Dictionary = _shared_pipelines[code]
		worker.pipelines[code] = hit
		_shared_rd_mutex.unlock()
		return hit

	# 1. Try pre-reflected binary cache (.rdbin) first: skips both GLSL->SPIR-V and reflection.
	if not cached_bin.is_empty():
		var t_bin := Time.get_ticks_usec()
		var shader_b := worker.rd.shader_create_from_bytecode(cached_bin)
		if shader_b.is_valid():
			var pipe_b := worker.rd.compute_pipeline_create(shader_b)
			if pipe_b.is_valid():
				stages["spirv_cache"] = "bin_hit"
				stages["pipeline"] = (Time.get_ticks_usec() - t_bin) / 1000
				compiled = {"shader": shader_b, "pipeline": pipe_b}
			else:
				worker.rd.free_rid(shader_b)
				stale_bin = true
		else:
			stale_bin = true

	# 2. Try cached SPIR-V stage bytecode (.spv): skips GLSL->SPIR-V compilation completely.
	if compiled.is_empty():
		if cached_spv.is_empty() and stale_bin:
			_shared_rd_mutex.unlock()
			cached_spv = load_spirv_cache(spv_key)
			_shared_rd_mutex.lock()
			if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
				_shared_rd_mutex.unlock()
				return {}
			if _shared_pipelines.has(code):
				var hit2: Dictionary = _shared_pipelines[code]
				worker.pipelines[code] = hit2
				_shared_rd_mutex.unlock()
				return hit2
		if not cached_spv.is_empty():
			var t_spv := Time.get_ticks_usec()
			var spirv_c := RDShaderSPIRV.new()
			spirv_c.set_stage_bytecode(RenderingDevice.SHADER_STAGE_COMPUTE, cached_spv)
			var shader_s := worker.rd.shader_create_from_spirv(spirv_c)
			if shader_s.is_valid():
				var pipe_s := worker.rd.compute_pipeline_create(shader_s)
				if pipe_s.is_valid():
					stages["spirv_cache"] = "hit"
					stages["pipeline"] = (Time.get_ticks_usec() - t_spv) / 1000
					compiled = {"shader": shader_s, "pipeline": pipe_s}
					if bin_key != "":
						new_bin = worker.rd.shader_compile_binary_from_spirv(spirv_c)
				else:
					worker.rd.free_rid(shader_s)
					stale_spv = true
			else:
				stale_spv = true

	# 3. Cold compile from GLSL source and persist SPIR-V + binary for future launches.
	if compiled.is_empty():
		var t := Time.get_ticks_usec()
		var src := RDShaderSource.new()
		src.source_compute = code
		var spirv := worker.rd.shader_compile_spirv_from_source(src)
		var error := spirv.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
		if error != "":
			_shared_rd_mutex.unlock()
			return {"error": error}
		stages["spirv"] = (Time.get_ticks_usec() - t) / 1000
		new_spv = spirv.get_stage_bytecode(RenderingDevice.SHADER_STAGE_COMPUTE)
		t = Time.get_ticks_usec()
		var shader := worker.rd.shader_create_from_spirv(spirv)
		if not shader.is_valid():
			_shared_rd_mutex.unlock()
			return {"error": "Could not create world bake shader"}
		var pipeline := worker.rd.compute_pipeline_create(shader)
		if not pipeline.is_valid():
			worker.rd.free_rid(shader)
			_shared_rd_mutex.unlock()
			return {"error": "Could not create world bake pipeline"}
		if bin_key != "":
			new_bin = worker.rd.shader_compile_binary_from_spirv(spirv)
		stages["pipeline"] = (Time.get_ticks_usec() - t) / 1000
		compiled = {"shader": shader, "pipeline": pipeline}

	_shared_pipelines[code] = compiled
	worker.pipelines[code] = compiled
	_shared_rd_mutex.unlock()

	if stale_bin and bin_key != "":
		_invalidate_spirv_cache(bin_key, "", ".rdbin")
	if stale_spv:
		_invalidate_spirv_cache(spv_key)
	if not new_spv.is_empty():
		_spirv_disk_mutex.lock()
		_spirv_mem[spv_key] = new_spv
		_spirv_disk_mutex.unlock()
		save_spirv_cache(spv_key, new_spv)
	elif not cached_spv.is_empty() and mem_spv.is_empty() and not stale_spv:
		_spirv_disk_mutex.lock()
		_spirv_mem[spv_key] = cached_spv
		_spirv_disk_mutex.unlock()
	if not new_bin.is_empty() and bin_key != "":
		save_spirv_cache(bin_key, new_bin, "", ".rdbin")
	return compiled


static func _binding(type: RenderingDevice.UniformType, at: int, rid: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = type
	uniform.binding = at
	uniform.add_id(rid)
	return uniform


func _dispatch_strips(worker: Worker, pipeline: RID, uniforms: RID, size: Vector2i, stages: Dictionary) -> bool:
	# A short first strip gauges the card for this shader. Cap subsequent strips
	# at 256 rows and aim well below the Windows GPU watchdog on slower cards.
	_shared_rd_mutex.lock()
	if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
		_shared_rd_mutex.unlock()
		return false
	var limit := mini(256, worker.rd.limit_get(RenderingDevice.LIMIT_MAX_COMPUTE_WORKGROUP_COUNT_Y) * 8)
	_shared_rd_mutex.unlock()
	var rows := mini(limit, 256 if size.x <= 256 else 32)
	var worst := 0
	var count := 0
	var y := 0
	var began := Time.get_ticks_usec()
	while y < size.y:
		if _should_stop(): return false
		var elapsed := _dispatch_strip(worker, pipeline, uniforms, y, Vector2i(size.x, mini(rows, size.y - y)))
		if elapsed < 0: return false
		worst = maxi(worst, elapsed)
		count += 1
		y += rows
		rows = clampi(floori(rows * 100000.0 / elapsed / 8.0) * 8, 8, limit)
	stages["strips"] = count
	stages["dispatch"] = (Time.get_ticks_usec() - began) / 1000
	stages["worst_strip"] = worst / 1000
	return not _should_stop()


func _dispatch_strip(worker: Worker, pipeline: RID, uniforms: RID, y: int, size: Vector2i) -> int:
	_shared_rd_mutex.lock()
	if _shared_rd_closing or worker.rd == null or worker.rd != _shared_rd:
		_shared_rd_mutex.unlock()
		return -1
	var start := Time.get_ticks_usec()
	var list := worker.rd.compute_list_begin()
	worker.rd.compute_list_bind_compute_pipeline(list, pipeline)
	worker.rd.compute_list_bind_uniform_set(list, uniforms, 0)
	var push := PackedInt32Array([y]).to_byte_array()
	worker.rd.compute_list_set_push_constant(list, push, push.size())
	worker.rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	worker.rd.compute_list_end()
	worker.rd.submit()
	worker.rd.sync()
	var elapsed := maxi(1, Time.get_ticks_usec() - start)
	_shared_rd_mutex.unlock()
	return elapsed


func _free_bake_rids_locked(worker: Worker, uniforms: RID, buffer: RID, outputs: Array[RID]) -> void:
	if worker.rd == null:
		return
	if uniforms.is_valid(): worker.rd.free_rid(uniforms)
	if buffer.is_valid(): worker.rd.free_rid(buffer)
	for output in outputs:
		if output.is_valid():
			worker.rd.free_rid(output)


func _free_bake_rids(worker: Worker, uniforms: RID, buffer: RID, outputs: Array[RID]) -> void:
	_shared_rd_mutex.lock()
	if not _shared_rd_closing and worker.rd != null and worker.rd == _shared_rd:
		_free_bake_rids_locked(worker, uniforms, buffer, outputs)
	_shared_rd_mutex.unlock()


func _free_device(worker: Worker) -> void:
	# The shared compute RenderingDevice and pipelines persist across the session and are freed
	# strictly inside clear_static() once all worker threads have joined.
	worker.pipelines.clear()
	worker.rd = null


# Compatibility and failed compute bakes (issue 1436) use raster under the loading cover; mipmaps and disk work still
# go through the worker.
func _canvas(code: String, params: Dictionary, size: Vector2i, job: Dictionary = {}) -> Image:
	var use_hdr: bool = bool(job.get("half_float", false)) and _display_renderer() != "gl_compatibility"
	var out_fmt: Image.Format = Image.FORMAT_RGBAH if use_hdr else Image.FORMAT_RGBA8
	code = _bake_target_code(code, use_hdr)
	var strips := maxi(2, ceili(size.y / 32.0))
	var sh := Shader.new()
	sh.code = code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	for k in params:
		mat.set_shader_parameter(k, params[k])
	var sh_h := int(ceil(float(size.y) / strips))
	var vp := SubViewport.new()
	vp.size = Vector2i(size.x, sh_h)
	vp.disable_3d = true
	vp.transparent_bg = true   # keeps the shader's alpha (the sky stores starlight transmittance there)
	vp.use_hdr_2d = use_hdr
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.size = Vector2(vp.size)
	rect.material = mat
	vp.add_child(rect)
	add_child(vp)
	mat.set_shader_parameter("full_size", Vector2(size))
	mat.set_shader_parameter("strip_h", float(sh_h))
	var full := Image.create_empty(size.x, size.y, false, out_fmt)
	for i in strips:
		mat.set_shader_parameter("strip_y0", float(i * sh_h))
		var img: Image = null
		for attempt in 3:
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			# r6: one more frame before reading back (a strip read straight after its draw came back with a dark block
			# missing from the gas on the PC)
			for frame in 2:
				await RenderingServer.frame_post_draw
				if not is_instance_valid(vp):
					return null
				if _exiting or job.get("done", false) or not is_inside_tree():
					vp.queue_free()
					return null
			img = vp.get_texture().get_image()
			if img == null or img.is_empty():
				vp.queue_free()
				return null
			if not _blank(img):
				break
		img.convert(out_fmt)
		var h := mini(sh_h, size.y - i * sh_h)
		full.blit_rect(img, Rect2i(0, 0, size.x, h), Vector2i(0, i * sh_h))
	vp.queue_free()
	return full

static func _blank(img: Image) -> bool:
	for k in 16:
		var c := img.get_pixel(int((k * 7919) % img.get_width()), int((k * 104729) % img.get_height()))
		if c.r + c.g + c.b + c.a > 0.0: return false
	return true
