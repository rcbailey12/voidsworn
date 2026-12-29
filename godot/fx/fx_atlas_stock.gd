extends RefCounted
# Issue 4106 (Wave 5B): session-persistent, bounded, faction-scoped FX atlas stock.
#
# Keeps shared ("common") FX atlases and the most recent factions' atlases resident across
# battle teardowns (fx.release() / dstate.clear()), eliminating ~399 MB of synchronous
# main-thread .ctex reloads and GPU re-uploads between battles while bounding VRAM via
# per-faction LRU and byte-budget eviction.
#
# Supports asynchronous ResourceLoader.load_threaded_request() prefetching on real renderers
# (falling back cleanly to main-thread loads on Godot's headless dummy renderer per issue 3212,
# where DummyTextureStorage RID_Owner is not thread-safe).
#
# Registered in godot/render/static_caches.gd so shutdown drains every pending threaded load
# and releases all Texture2D references before RenderingServer teardown (issue 1204).

const FactionIds := preload("res://rules/faction_ids.gd")

const COMMON_BUCKET := "common"
const MAX_FACTION_BUCKETS := 3
const MAX_FACTION_VRAM_BYTES := 384 * 1024 * 1024

static var _entries: Dictionary = {}        # normalized res:// path -> Texture2D
static var _entry_bytes: Dictionary = {}    # normalized res:// path -> estimated VRAM bytes
static var _buckets: Dictionary = {}        # bucket -> {path: true}
static var _path_buckets: Dictionary = {}   # path -> {bucket: true}
static var _faction_lru: Array = []         # oldest -> newest non-common faction buckets
static var _active_factions: Dictionary = {}  # currently active battle factions protected from eviction
static var _pending: Dictionary = {}        # normalized path -> {"buckets": Dictionary, "threaded": bool}
static var _stats: Dictionary = {}          # counters: hits, loads, threaded_requests, threaded_collects, evictions
# Issue 4174: fetches that held the main thread. phase says who was asking, so a fetch under the load cover and one in
# the middle of a fight are counted apart. Kept outside stats(), whose keys older checks compare.
const COVER_PHASES := ["boot", "cover", "stage_delta"]
const BLOCK_LOG_MAX := 128
static var phase := "boot"
static var _blocking: Dictionary = {}       # phase -> {"waits", "loads", "usec", "max_usec"}
static var blocking_log: Array[Dictionary] = []   # {"path", "kind", "usec", "phase"}, the first BLOCK_LOG_MAX
static var max_faction_buckets: int = MAX_FACTION_BUCKETS
static var max_faction_vram_bytes: int = MAX_FACTION_VRAM_BYTES
static var _stage_fxs: Array[WeakRef] = []  # not GPU: WeakRefs to kept FX stages pruned on eviction
static var _evicted_paths: Dictionary = {}  # not GPU: evicted res:// paths pending reset sweep
static var _evicted_ids: Dictionary = {}    # not GPU: evicted Texture2D instance ids (ints only)
static var _shader_tex_uniforms: Dictionary = {}  # not GPU: shader id -> PackedStringArray of object uniforms


static func normalize_path(path: String) -> String:
	var s := path.strip_edges().replace("\\", "/")
	if s.is_empty():
		return ""
	if s.begins_with("res://"):
		return "res://" + s.substr(6).simplify_path().trim_prefix("/")
	return s.simplify_path()


static func normalize_bucket(bucket: String) -> String:
	var raw := bucket.strip_edges().to_lower()
	if raw.is_empty() or raw == COMMON_BUCKET:
		return COMMON_BUCKET
	return FactionIds.canon(raw)


static func _threaded_allowed() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "dummy"
static func _format_bytes(w: int, h: int, fmt: int, has_mips: bool) -> int:
	var texels := maxi(w, 1) * maxi(h, 1); var base := texels * 4
	match fmt:
		Image.FORMAT_DXT1, Image.FORMAT_RGTC_R: base = maxi(texels >> 1, 1)
		Image.FORMAT_BPTC_RGBA, Image.FORMAT_RGTC_RG, Image.FORMAT_DXT5, Image.FORMAT_DXT3, Image.FORMAT_BPTC_RGBF, Image.FORMAT_BPTC_RGBFU, Image.FORMAT_L8, Image.FORMAT_R8: base = texels
		Image.FORMAT_RG8, Image.FORMAT_LA8: base = texels * 2
		Image.FORMAT_RGBH, Image.FORMAT_RGBAH: base = texels * 8
		Image.FORMAT_RGBF, Image.FORMAT_RGBAF: base = texels * 16
	return int((base * 4) / 3.0) if has_mips else base
static func _ctex_header_bytes(load_path: String, fallback_w: int, fallback_h: int) -> int:
	if load_path.is_empty() or not FileAccess.file_exists(load_path): return -1
	var f := FileAccess.open(load_path, FileAccess.READ)
	if f == null: return -1
	var hdr := f.get_buffer(52); f.close()
	if hdr.size() < 52 or hdr.decode_u32(0) != 0x32545347: return -1
	var hw := hdr.decode_u32(8); var hh := hdr.decode_u32(12)
	return _format_bytes(hw if hw > 0 else fallback_w, hh if hh > 0 else fallback_h,
		Image.FORMAT_BPTC_RGBA if hdr.decode_u32(36) == 3 else hdr.decode_u32(48),
		hdr.decode_u32(44) > 0 or (hdr.decode_u32(16) & (1 << 23)) != 0)
static func _estimate_bytes(tex: Texture2D) -> int:
	if tex == null: return 0
	var w := maxi(tex.get_width(), 1); var h := maxi(tex.get_height(), 1)
	if tex is ImageTexture or not _threaded_allowed():
		var img := tex.get_image()
		if img != null: return _format_bytes(w, h, img.get_format(), img.has_mipmaps())
	if tex is CompressedTexture2D:
		var parsed := _ctex_header_bytes((tex as CompressedTexture2D).load_path, w, h)
		if parsed > 0: return parsed
	return _format_bytes(w, h, Image.FORMAT_RGBA8, false)


static func _inc_stat(key: String, delta := 1) -> void:
	_stats[key] = int(_stats.get(key, 0)) + delta


static func _touch_bucket_lru(bucket: String) -> void:
	if bucket == COMMON_BUCKET or bucket.is_empty():
		return
	var idx := _faction_lru.find(bucket)
	if idx >= 0:
		_faction_lru.remove_at(idx)
	_faction_lru.append(bucket)


static func _tag_path(path: String, bucket: String) -> void:
	var b := normalize_bucket(bucket)
	var bset: Dictionary = _buckets.get(b, {})
	bset[path] = true
	_buckets[b] = bset
	var pset: Dictionary = _path_buckets.get(path, {})
	pset[b] = true
	_path_buckets[path] = pset
	if b != COMMON_BUCKET:
		_touch_bucket_lru(b)


static func faction_vram_bytes() -> int:
	var total := 0
	for p in _entries:
		var pset: Dictionary = _path_buckets.get(p, {})
		if pset.has(COMMON_BUCKET):
			continue
		total += int(_entry_bytes.get(p, 0))
	return total
static func common_vram_bytes() -> int: return total_vram_bytes() - faction_vram_bytes()
static func bucket_vram_bytes(bucket: String) -> int:
	var paths: Dictionary = _buckets.get(normalize_bucket(bucket), {}); var total := 0
	for p in paths:
		if _entries.has(p): total += int(_entry_bytes.get(p, 0))
	return total
static func register_fx(fx: Node) -> void:
	if not is_instance_valid(fx): return
	var fid := fx.get_instance_id()
	for i in range(_stage_fxs.size() - 1, -1, -1):
		var r: Variant = _stage_fxs[i].get_ref()
		if not is_instance_valid(r) or not (r is Node): _stage_fxs.remove_at(i)
		elif (r as Object).get_instance_id() == fid: return
	_stage_fxs.append(weakref(fx))
static func _mat_uses_evicted(mat: Variant, evicted_texs: Dictionary, evicted_paths: Dictionary = {}) -> bool:
	var sm := mat as ShaderMaterial
	if sm == null or sm.shader == null: return false
	var sid := sm.shader.get_instance_id()
	if not _shader_tex_uniforms.has(sid):
		var names := PackedStringArray()
		for u in sm.shader.get_shader_uniform_list():
			if (u as Dictionary).get("type") is int and int((u as Dictionary).get("type")) == TYPE_OBJECT: names.append(str((u as Dictionary).get("name", "")))
		_shader_tex_uniforms[sid] = names
	for uname in (_shader_tex_uniforms[sid] as PackedStringArray):
		var v: Variant = sm.get_shader_parameter(uname)
		if v is Texture2D and (evicted_texs.has((v as Object).get_instance_id()) or evicted_paths.has(normalize_path((v as Resource).resource_path))): return true
	return false
static func _drop_node_if_evicted(body: Node, evicted_texs: Dictionary, evicted_paths: Dictionary) -> bool:
	var nodes: Array[Node] = body.find_children("*", "GeometryInstance3D", true, false)
	if body is GeometryInstance3D: nodes.append(body)
	var hit := false
	for n in nodes:
		var gi := n as GeometryInstance3D; var mats: Array = [gi.material_override]
		if gi is MeshInstance3D:
			var mi := gi as MeshInstance3D
			for si in mi.get_surface_override_material_count(): mats.append(mi.get_surface_override_material(si))
			for si in (mi.mesh.get_surface_count() if mi.mesh != null else 0): mats.append(mi.mesh.surface_get_material(si))
		for m in mats:
			if _mat_uses_evicted(m, evicted_texs, evicted_paths): hit = true; break
		if hit: break
	if not hit: return false
	for n in nodes:
		(n as GeometryInstance3D).material_override = null
		if n is MeshInstance3D:
			for si in (n as MeshInstance3D).get_surface_override_material_count(): (n as MeshInstance3D).set_surface_override_material(si, null)
	body.queue_free(); return true
static func _prune_fx_refs(fx: Node, evicted_paths: Dictionary, evicted_texs: Dictionary, from_reset := false) -> void:
	var ds: Variant = fx.get("dstate") if "dstate" in fx else null
	if not (ds is Dictionary): return
	var dstate := ds as Dictionary; var ships: Variant = fx.get("ships")
	var wv: Variant = fx.get("warmed"); var pk: Variant = fx._parked() if fx.has_method("_parked") else false
	if not from_reset and not (wv is bool and wv) and (not (ships is Dictionary) or (ships as Dictionary).is_empty()) and not (pk is bool and pk): return
	var dicts: Array = [fx.get("_shield_textures"), dstate.get("death_vfx_atlases"), dstate.get("core_atlases"), dstate.get("combat_vfx_textures"), dstate.get("weapon_atlases"), dstate.get("death_atlases"), dstate.get("production_atlases"), dstate.get("route_atlases")]
	for dm in dicts:
		if not (dm is Dictionary): continue
		for k in (dm as Dictionary).keys():
			var v: Variant = (dm as Dictionary)[k]
			if evicted_paths.has(normalize_path(str(k))) or (v is Texture2D and evicted_texs.has((v as Object).get_instance_id())): (dm as Dictionary).erase(k)
	var pics: Variant = dstate.get("pics")
	for pp in [[pics.get("free_by_key") if pics is Object else null, false], [dstate.get("projectile_pool"), true]]:
		if not (pp[0] is Dictionary): continue
		var pdict := pp[0] as Dictionary; var need_hidden: bool = pp[1] is bool and pp[1]
		for bank in pdict.keys():
			if not (pdict[bank] is Array): continue
			var arr := pdict[bank] as Array
			for i in range(arr.size() - 1, -1, -1):
				var entry: Variant = arr[i]
				if is_instance_valid(entry) and entry is Node3D and (not need_hidden or not (entry as Node3D).visible) and _drop_node_if_evicted(entry as Node, evicted_texs, evicted_paths): arr.remove_at(i)
			if arr.is_empty(): pdict.erase(bank)
	var fb: Variant = fx.get("flip_batches")
	if fb is Dictionary:
		for bk in (fb as Dictionary).keys():
			var b: Variant = (fb as Dictionary)[bk]; var ok_b := b is Object or b is Dictionary
			var sl: Variant = b.get("slots") if ok_b else null; var bn: Variant = b.get("node") if ok_b else null
			var cnt: Variant = sl.get("count") if (sl is Object or sl is Dictionary) else 0
			if (cnt == null or (cnt is int and cnt == 0)) and is_instance_valid(bn) and bn is Node and _drop_node_if_evicted(bn as Node, evicted_texs, evicted_paths): (fb as Dictionary).erase(bk)
	for pair in [[dstate.get("pilot_warm_resources"), false], [fx.get("_pilot_stock"), true]]:
		if not (pair[0] is Array): continue
		var marr := pair[0] as Array; var hit := false
		for i in range(marr.size() - 1, -1, -1):
			if _mat_uses_evicted(marr[i], evicted_texs, evicted_paths): marr.remove_at(i); hit = true
		if hit and pair[1] is bool and pair[1] and "_pilot_stock_key" in fx: fx.set("_pilot_stock_key", "")
static func prune_fx_evicted(fx: Variant) -> void:
	if not is_instance_valid(fx) or not (fx is Node) or (_evicted_paths.is_empty() and _evicted_ids.is_empty()): return
	_prune_fx_refs(fx as Node, _evicted_paths, _evicted_ids, true)
	for tid in _evicted_ids.keys():
		if not is_instance_id_valid(int(tid)): _evicted_ids.erase(tid)
static func _prune_stage_fxs(evicted_paths: Dictionary, evicted_texs: Dictionary) -> void:
	var seen := {}
	for i in range(_stage_fxs.size() - 1, -1, -1):
		var r: Variant = _stage_fxs[i].get_ref()
		if is_instance_valid(r) and r is Node: seen[(r as Object).get_instance_id()] = r
		else: _stage_fxs.remove_at(i)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		for h in [tree.root, tree.root.get_node_or_null("Main")]:
			if h == null: continue
			for c in (h as Node).get_children():
				if c.get("stage_mode") is bool and c.get("stage_mode") and c.get("gfx") is Node:
					var g := c.get("gfx") as Node; seen[g.get_instance_id()] = g
	for fx_n in seen.values(): _prune_fx_refs(fx_n as Node, evicted_paths, evicted_texs)
static func total_vram_bytes() -> int:
	var total := 0
	for p in _entries:
		total += int(_entry_bytes.get(p, 0))
	return total


static func _evict_bucket(bucket: String) -> int:
	var idx := _faction_lru.find(bucket)
	while idx >= 0:
		_faction_lru.remove_at(idx)
		idx = _faction_lru.find(bucket)
	if bucket == COMMON_BUCKET or not _buckets.has(bucket):
		return 0
	var paths: Dictionary = _buckets[bucket]
	_buckets.erase(bucket)
	var evicted := 0; var evicted_paths := {}; var evicted_texs := {}
	for p in paths.keys():
		var pset: Dictionary = _path_buckets.get(p, {})
		pset.erase(bucket)
		if pset.is_empty():
			var old_t: Variant = _entries.get(p)
			if old_t is Texture2D:
				var tid := (old_t as Object).get_instance_id(); evicted_texs[tid] = true; _evicted_ids[tid] = true
			old_t = null; evicted_paths[p] = true; _evicted_paths[p] = true
			_path_buckets.erase(p)
			_entries.erase(p)
			_entry_bytes.erase(p)
			evicted += 1
		else:
			_path_buckets[p] = pset
	if evicted > 0:
		_inc_stat("evictions", evicted); _prune_stage_fxs(evicted_paths, evicted_texs)
	return evicted


static func _evict_if_needed(protected: Dictionary = {}) -> int:
	var total_evicted := 0
	var cap := maxi(max_faction_buckets, 0)
	while true:
		var over_count := _faction_lru.size() > cap
		var over_bytes := max_faction_vram_bytes > 0 and faction_vram_bytes() > max_faction_vram_bytes and _faction_lru.size() > 1
		if not over_count and not over_bytes:
			break
		var victim := ""
		for candidate in _faction_lru:
			var cname := str(candidate)
			if not protected.has(cname):
				victim = cname
				break
		if victim.is_empty():
			break
		total_evicted += _evict_bucket(victim)
	return total_evicted


static func set_active_factions(factions: Array) -> void:
	_active_factions.clear()
	for raw_fac in factions:
		var b := normalize_bucket(str(raw_fac))
		if b == COMMON_BUCKET:
			continue
		_active_factions[b] = true
		if _buckets.has(b):
			_touch_bucket_lru(b)
	_evict_if_needed(_active_factions)


# Issue 4174: a faction that joins a fight under way is protected beside the ones already in it.
static func add_active_factions(factions: Array) -> void:
	set_active_factions(_active_factions.keys() + factions)


static func active_factions() -> Array:
	return _active_factions.keys()


static func touch_factions(factions: Array) -> void:
	var protected := _active_factions.duplicate()
	for raw_fac in factions:
		var b := normalize_bucket(str(raw_fac))
		if b == COMMON_BUCKET:
			continue
		protected[b] = true
		if _buckets.has(b):
			_touch_bucket_lru(b)
	_evict_if_needed(protected)


static func has_cached(path: String) -> bool:
	var p := normalize_path(path)
	return not p.is_empty() and _entries.has(p) and _entries[p] is Texture2D


static func is_pending(path: String) -> bool:
	var p := normalize_path(path)
	return not p.is_empty() and _pending.has(p)


static func pending_count() -> int:
	return _pending.size()


static func cached_count() -> int:
	return _entries.size()


static func resident_factions() -> Array:
	return _faction_lru.duplicate()


static func bucket_paths(bucket: String) -> Array:
	var b := normalize_bucket(bucket)
	return (_buckets.get(b, {}) as Dictionary).keys()


static func stats() -> Dictionary:
	return _stats.duplicate()


static func reset_stats() -> void:
	_stats.clear()
	_blocking.clear()
	blocking_log.clear()


static func _note_blocking(path: String, kind: String, t0: int) -> void:
	var usec := Time.get_ticks_usec() - t0
	var row: Dictionary = _blocking.get_or_add(phase, {"waits": 0, "loads": 0, "usec": 0, "max_usec": 0})
	row[kind + "s"] += 1
	row["usec"] += usec
	row["max_usec"] = maxi(int(row["max_usec"]), usec)
	if blocking_log.size() < BLOCK_LOG_MAX:
		blocking_log.append({"path": path, "kind": kind, "usec": usec, "phase": phase})


# Blocking fetches so far. live_only leaves out the ones the load cover hid.
static func blocking(live_only := false) -> Dictionary:
	var out := {"waits": 0, "loads": 0, "usec": 0, "max_usec": 0}
	for ph in _blocking:
		if live_only and ph in COVER_PHASES:
			continue
		var row: Dictionary = _blocking[ph]
		for k in ["waits", "loads", "usec"]:
			out[k] += int(row[k])
		out["max_usec"] = maxi(int(out["max_usec"]), int(row["max_usec"]))
	return out


# The required files that are not resident yet: what the cover still has to drain. A missing file is not required.
static func missing(paths: Array) -> Array[String]:
	var out: Array[String] = []
	for raw_path in paths:
		var p := normalize_path(str(raw_path))
		if not p.is_empty() and not has_cached(p) and not out.has(p) and ResourceLoader.exists(p, "Texture2D"):
			out.append(p)
	return out


static func _load_now(p: String) -> Texture2D:
	var t0 := Time.get_ticks_usec()
	var tex := ResourceLoader.load(p) as Texture2D
	_inc_stat("loads")
	_note_blocking(p, "load", t0)
	return tex


static func _store_tex(path: String, tex: Texture2D, buckets_map: Dictionary) -> void:
	if tex == null:
		return
	_entries[path] = tex
	_evicted_paths.erase(path); _evicted_ids.erase(tex.get_instance_id())
	_entry_bytes[path] = _estimate_bytes(tex)
	var protected := _active_factions.duplicate()
	for raw_b in buckets_map.keys():
		var b := normalize_bucket(str(raw_b))
		_tag_path(path, b)
		if b != COMMON_BUCKET:
			protected[b] = true
	_evict_if_needed(protected)


# Ask for one path under one bucket. Returns 1 when this call queued it, 0 when it was held, pending or missing.
static func _ask_path(raw_path: String, b: String, threaded: bool) -> int:
	var p := normalize_path(raw_path)
	if p.is_empty():
		return 0
	if _entries.has(p) and _entries[p] is Texture2D:
		_tag_path(p, b)
		return 0
	if _pending.has(p):
		var meta: Dictionary = _pending[p]
		var bmap: Dictionary = meta["buckets"]
		bmap[b] = true
		return 0
	if not ResourceLoader.exists(p):
		return 0
	if threaded:
		if ResourceLoader.load_threaded_request(p) != OK:
			return 0
		_inc_stat("threaded_requests")
	_pending[p] = {"buckets": {b: true}, "threaded": threaded}
	return 1


static func prefetch_paths(paths: Array, bucket := COMMON_BUCKET) -> int:
	var b := normalize_bucket(bucket)
	var threaded := _threaded_allowed()
	var asked := 0
	for raw_path in paths:
		asked += _ask_path(str(raw_path), b, threaded)
	return asked


static func prefetch_bucketed(path_to_bucket: Dictionary) -> int:
	var threaded := _threaded_allowed()
	var asked := 0
	for raw_path in path_to_bucket:
		asked += _ask_path(str(raw_path), normalize_bucket(str(path_to_bucket[raw_path])), threaded)
	return asked


static func fetch(path: String, bucket := COMMON_BUCKET) -> Texture2D:
	var p := normalize_path(path)
	if p.is_empty():
		return null
	var b := normalize_bucket(bucket)
	if _entries.has(p) and _entries[p] is Texture2D:
		_tag_path(p, b)
		_inc_stat("hits")
		return _entries[p] as Texture2D
	var buckets_map := {b: true}
	var tex: Texture2D = null
	if _pending.has(p):
		var meta: Dictionary = _pending[p]
		_pending.erase(p)
		for kb in (meta.get("buckets", {}) as Dictionary).keys():
			buckets_map[kb] = true
		if bool(meta.get("threaded", false)):
			var st := ResourceLoader.load_threaded_get_status(p)
			if st == ResourceLoader.THREAD_LOAD_LOADED or st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				var t0 := Time.get_ticks_usec()
				tex = ResourceLoader.load_threaded_get(p) as Texture2D
				_inc_stat("threaded_collects")
				if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					_note_blocking(p, "wait", t0)
			elif ResourceLoader.exists(p):
				tex = _load_now(p)
		elif ResourceLoader.exists(p):
			tex = _load_now(p)
	else:
		if not ResourceLoader.exists(p):
			return null
		tex = _load_now(p)
	if tex != null:
		_store_tex(p, tex, buckets_map)
	return tex


# Non-blocking settle of finished threaded requests. Safe on battle exit / park.
static func settle_ready(budget_usec := -1) -> int:
	if _pending.is_empty():
		return 0
	var t0 := Time.get_ticks_usec()
	var settled := 0
	for p in _pending.keys():
		var meta: Dictionary = _pending[p]
		if not bool(meta.get("threaded", false)):
			continue
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_pending.erase(p)
		var tex: Texture2D = null
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			tex = ResourceLoader.load_threaded_get(p) as Texture2D
			_inc_stat("threaded_collects")
		elif ResourceLoader.exists(p):
			tex = _load_now(p)
		if tex != null:
			_store_tex(p, tex, meta.get("buckets", {}) as Dictionary)
			settled += 1
		if budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec:
			break
	return settled


static func collect_paths(paths: Array, bucket := COMMON_BUCKET) -> int:
	var count := 0
	for raw_path in paths:
		if fetch(str(raw_path), bucket) != null:
			count += 1
	return count


# Collect a queue of [path, bucket] pairs within budget_usec. Returns true when queue is empty.
# Prefers already-cached and already-finished threaded loads before waiting on in-progress items,
# yielding between frames while threaded requests are still in progress unless allow_blocking is set
# after a generous overall timeout.
static func collect_queue_slice(queue: Array, budget_usec: int, allow_blocking := false) -> bool:
	var t0 := Time.get_ticks_usec()
	settle_ready(budget_usec)
	if budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec and not queue.is_empty():
		return false
	var still_loading: Array = []
	var progressed := false
	while not queue.is_empty():
		var item: Array = queue.pop_front()
		var p := normalize_path(str(item[0]))
		var b := normalize_bucket(str(item[1]))
		if p.is_empty():
			continue
		if _entries.has(p) and _entries[p] is Texture2D:
			_tag_path(p, b)
			_inc_stat("hits")
			continue
		if budget_usec > 0 and _pending.has(p) and bool(_pending[p].get("threaded", false)):
			if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				still_loading.append(item)
				continue
		fetch(p, b)
		progressed = true
		if budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec:
			break
	if not still_loading.is_empty():
		# Keep yielding across frames while threaded requests are still loading; only fall back
		# to blocking collection after the caller's overall safety timeout expires.
		if not progressed and allow_blocking:
			var first: Array = still_loading.pop_front()
			fetch(str(first[0]), str(first[1]))
		for rem in still_loading:
			queue.append(rem)
	return queue.is_empty()


# The only stock death atlases a live effect draws (issue 4602), for this list and fx.gd's warm-up: the small flash and cool
# bursts, the vent bake that every vent, wound and status fire plays, and the cruiser vent the metal hulls' thruster jets
# read (ship_view.gd _rcs_jet_mat, which has no use for its flow map). The capital band, the rest of the cruiser band and the
# rebaked death flashes stay on disk: only benches and checks ask for them.
static func live_death_paths() -> Array[String]:
	var out: Array[String] = []
	for ch in ["color", "flow", "thickness"]:
		for kind in ["flash", "cool"]:
			out.append("res://fx/atlases/death/small/%s_%s.png" % [kind, ch])
		out.append("res://fx/atlases/death_vfx/damage_vent/damage_vent_%s.png" % ch)
	for ch in ["color", "thickness"]:
		out.append("res://fx/atlases/death/cruiser/vent_%s.png" % ch)
	return out


static func common_fx_paths() -> Array[String]:
	var out: Array[String] = []
	var combat_dir := "res://fx/atlases/combat/"
	for cid in ["heavy_hit_breach_plume", "shield_break_shatter", "shield_impact_ripple",
			"wpn_impact_energy_core", "wpn_impact_kinetic_core", "wpn_muzzle_flash_heavy", "wpn_trail_exhaust_plume"]:
		for ch in ["color", "flow", "thickness", "normal"]:
			out.append(combat_dir + "%s/%s_%s.png" % [cid, cid, ch])
	out.append_array(live_death_paths())
	var rebake_dir := "res://fx/atlases/rebake/s0/"
	for rel in ["weapons/impact/impact_", "weapons/impact/flash_", "weapons/macro/impact_", "weapons/macro/flash_"]:
		for ch in ["color", "flow", "thickness"]:
			out.append(rebake_dir + "%s%s.png" % [rel, ch])
	var weapons_dir := "res://fx/atlases/weapons/"
	for wkind in ["muzzle", "impact", "lw_muzzle_pop"]:
		for ch in ["color", "flow", "thickness"]:
			out.append(weapons_dir + "%s/%s_%s.png" % [wkind, wkind, ch])
	return out


static func prefetch_common_fx() -> int:
	return prefetch_paths(common_fx_paths(), COMMON_BUCKET)


static func drain_pending() -> void:
	for p in _pending.keys():
		var meta: Dictionary = _pending[p]
		if bool(meta.get("threaded", false)):
			var st := ResourceLoader.load_threaded_get_status(str(p))
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or st == ResourceLoader.THREAD_LOAD_LOADED:
				ResourceLoader.load_threaded_get(str(p))
	_pending.clear()


# Quit: take back every threaded request still out so nothing stays pinned in ResourceLoader,
# and release every cached Texture2D before RenderingServer teardown.
static func clear_static() -> void:
	drain_pending()
	_pending.clear()
	_entries.clear()
	_entry_bytes.clear()
	_buckets.clear()
	_path_buckets.clear()
	_faction_lru.clear()
	_active_factions.clear()
	_stats.clear()
	_blocking.clear()
	blocking_log.clear()
	_stage_fxs.clear(); _evicted_paths.clear(); _evicted_ids.clear(); _shader_tex_uniforms.clear()
	phase = "boot"
	max_faction_buckets = MAX_FACTION_BUCKETS
	max_faction_vram_bytes = MAX_FACTION_VRAM_BYTES
