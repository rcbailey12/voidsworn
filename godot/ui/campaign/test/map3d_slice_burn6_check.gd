extends SceneTree
# Issue 4615 (Burn 6, win 5) headless check: map3d.gd builds a sector in slices, so its cover never holds one long frame.
# Every sliced build here gives a frame back at every chance it gets (slice_us 0), so the result does not hang on PC speed.
# W  a plain _build call, and every headless load, still finishes before it returns;
# P  in all five regions a sliced sector is the same as one built in one go: every node, material, light, lane, stop and
#    the camera. The cover stays up, nothing is an orphan at any frame, and no model or light changes its render layer after
#    a frame could draw it (the engine cannot undo a light pairing made under another mask);
# H  the finished map answers the pointer: the same stops under the same pixels, and hovering a next jump lights it;
# R  a rebuild half way (a direct _build, another run, another detail level) leaves one sector, whole and right;
# L  a map on show, with a finished sector and its fleet, loads the next sector while its real frames and redraws run;
# J  a Jump confirmed under the cover outlives a rebuild of the same sector and flies once, and dies with its sector;
# C  a run that ends half way drops the half-built sector and its cover, and the same run then loads again;
# S  a model file whose worker read never lands holds up neither the cover nor the map: the build gives up on it, asks the
#    loader for it no more and uses a stand-in, and the next build has the real model. A slow disk that still delivers waits;
# T  the same read still held in the next sector, and through a sale there that needs its ship: the live map does not wait for
#    it either. A file the arrival itself has just asked for is not mistaken for a late one;
# E  an escort sold while the next one's file is still on its way: the fleet marker goes on without that ship and takes it in as
#    soon as the file lands, by itself or at the next sync, also when the build had given up on it;
# X  a model file whose worker read fails is never tried again on the main thread: not by the build, a sale, a stop made again
#    or a direct _build. The next build asks a worker once more;
# I  the title screen's ship, read past the cache by battle.gd and still under way when the map takes over: the map holds that
#    scene, but a load() would read the file again, so a worker does that first;
# K  the loose pieces of the wrecks and the frontier's rocks come in on workers too. A wreck without its pieces and a frontier
#    without its rocks stay plain until the next build. Every model read on the main thread counts, planted file or not;
# A  the build asks for no file that is not on the list it reads first;
# Z  anything in any order: the main thread reads no model, and the next build is whole;
# D  a map taken out of the tree in any wait of its covered load leaves no cover and no error, and loads again when it is back;
# F  freeing the map, or taking it out of the tree, at any depth of the build leaves no orphan and no error.
#   godot --headless --path godot --script res://ui/campaign/test/map3d_slice_burn6_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")
const Loading = preload("res://main/load_screen.gd")
const SV = preload("res://render/ship_view.gd")
const HT = preload("res://render/hull_table.gd")
const REGIONS := ["boneyard", "nebula", "world", "frontier", "deep"]
const SECTIONS := ["W", "P", "H", "R", "L", "J", "C", "S", "T", "E", "X", "I", "K", "A", "Z", "B", "D", "F"]
const LIVING := Map3D.System.LIVING
const WR := Map3D.Props.WR
const ROCKS := "res://render/held_rocks/"   # rocks under names of their own, so a read of one can fail


class Errors extends Logger:   # every engine or script error, not only SCRIPT ERROR (check_guard.gd stops on those)
	var lock := Mutex.new()
	var lines: Array[String] = []
	var broken := false   # section X: the engine names each planted file it cannot read
	var failed := 0

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING or (code + rationale).contains("placeholder hull"):
			return   # a checkout holds no built hulls, so ship_view.gd says so for every ship
		lock.lock()
		if broken and (code + rationale).contains("res://render/held_"):
			failed += 1
			lock.unlock()
			return
		lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])
		lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


class Windowed extends Map3D:   # workers read its files as for a map in a window; a headless one has none (issue 4485)
	func _has_workers() -> bool:
		return true


class Hasty extends Map3D:   # as Windowed, and a read it starts for one file alone is over before the call returns
	func _has_workers() -> bool:
		return true

	func _ask_workers(paths: Array, first := false) -> void:
		super._ask_workers(paths, first)
		var until := Time.get_ticks_msec() + 5000
		while paths.size() == 1 and SV.is_prefetch_pending(paths[0]) and Time.get_ticks_msec() < until:
			OS.delay_msec(1)


class Ledger extends Map3D:   # as Windowed, and it writes down each file its parts ask for and each file on its list
	var asked := {}
	var listed := {}

	func _has_workers() -> bool:
		return true

	func _without(path: String) -> bool:
		asked[path] = true
		return super._without(path)

	func _sector_files(from) -> Array[String]:
		var out := super._sector_files(from)
		for path in out:
			listed[path] = true
		return out


class Title extends "res://scenes/battle/battle.gd":   # the title screen's battle with only its ship loader: nothing is built
	func _ready() -> void:
		title_backdrop = true
		_ls = {"frames": 0, "worst_stretch": 0}
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)


class SkyWait extends Map3D:   # headless skies are ready at once: this one waits for its sky until the check lets it go
	var hold := false

	func _build(sig: String) -> void:
		await super._build(sig)
		if hold and sector_world != null:
			sector_world.pending_bakes += 1


# The chosen files stay on their worker until the check opens them. Every other read passes through here too, on to the engine's
# own loaders, so a model file that nobody planted is counted as well.
class HeldReads extends ResourceFormatLoader:
	const LIMIT_MS := 40000   # then a read lands by itself, so a build that waits for it fails the check and does not hang it
	const RETRY_MS := 200     # what a try of a broken file costs on the main thread
	var lock := Mutex.new()
	var scenes := {}   # path -> the scene its read ends with
	var open := {}     # path -> true: its read may land
	var broken := {}   # path -> true: its read fails
	var asked := {}    # path -> how often a worker began to read it
	var here := {}     # path -> how often the main thread read it: planted files, held or not, and every other model file
	var astray := {}   # model files read on a worker that nobody planted: headless, that would race the map build
	var on_main: Array[String] = []   # asked for on the main thread while held, or broken

	func _recognize_path(_path: String, _type: StringName) -> bool:
		return true

	func _handles_type(type: StringName) -> bool:
		return type == &"PackedScene"

	func _get_resource_type(path: String) -> String:
		return "PackedScene" if scenes.has(path) else ""

	func _exists(path: String) -> bool:
		return scenes.has(path)

	func _load(path: String, _original: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		var until := Time.get_ticks_msec() + LIMIT_MS
		var main := OS.get_thread_caller_id() == OS.get_main_thread_id()
		if not scenes.has(path):
			if path.get_extension() in ["glb", "scn", "tscn"]:
				lock.lock()
				(here if main else astray)[path] = true
				lock.unlock()
			return ERR_SKIP
		lock.lock()
		if main and (broken.has(path) or not open.has(path)):
			on_main.append(path)
		var count := here if main else asked
		count[path] = int(count.get(path, 0)) + 1
		lock.unlock()
		while not main and not is_open(path) and Time.get_ticks_msec() < until:
			OS.delay_msec(5)
		lock.lock()
		var bad := broken.has(path)
		lock.unlock()
		if bad:
			if main:
				OS.delay_msec(RETRY_MS)
			return ERR_FILE_CORRUPT
		var scene := PackedScene.new()   # a fresh one each time, as from a disk
		scene._bundled = scenes[path]._bundled
		return scene

	func is_open(path: String) -> bool:
		lock.lock()
		var yes := open.has(path)
		lock.unlock()
		return yes

	func release(paths: Array) -> void:
		lock.lock()
		for path in paths:
			open[path] = true
		lock.unlock()


var fails := 0
var done: Array[String] = []
var errors := Errors.new()
var c
var ui


func _initialize() -> void:
	GUARD.arm(self, "map3d_slice_burn6_check", 300.0)
	OS.add_logger(errors)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		fails += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, err)
		quit(1)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	_new_run(3)
	ui = UI.new()
	root.add_child(ui)
	ui.bind(c)
	ui.set_process(false)   # no page redraw: each section makes and loads its own map
	ui.map3d.queue_free()
	ui.map3d = null
	await _frames(3)
	await _whole()
	await _parity()
	await _pointer()
	await _rebuild()
	await _live()
	await _queued_jump()
	await _cancel()
	await _stalled()
	await _detached()
	await _free()
	ui.queue_free()
	await _frames(3)
	_check(done == Array(SECTIONS, TYPE_STRING, "", null), "every section ran to its end %s" % str(done))
	_check(errors.lines.is_empty(), "no engine or script error in the whole check %s" % str(errors.lines.slice(0, 3)))
	print("MAP3D_SLICE fails=%d" % fails)
	quit(1 if fails else 0)


# ---------------------------------------------------------------- set up
func _new_run(seed_value: int, sector := 1, region := "") -> void:
	c.rng.rnd_seed(seed_value)
	c.newRun("vex", "sunward")
	c.RUN["sector"] = sector
	if region != "":
		c.RUN["map"]["region"] = region
	c.mapScreen()


func _map(slice_us := -1, shown := false, script: GDScript = Map3D) -> Control:
	var map: Control = script.new()
	map.ui = ui
	map.reduce_motion = true   # the clock stands still, so two finished maps can be compared
	map.visible = shown
	ui.root.add_child(map)
	ui.map3d = map
	map.slice_us = slice_us
	return map


func _drop(map: Control) -> void:
	ui.map3d = null
	map.queue_free()
	await _frames(2)


func _frames(n := 1) -> void:
	for i in n:
		await process_frame


func _covers(map: Control) -> int:
	return map.get_children().filter(func(x): return x is Loading and not x.is_queued_for_deletion()).size()


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _loose() -> int:   # orphans nobody is freeing: a real hull's skeleton drops an engine helper node the frame it is made
	return Node.get_orphan_node_ids().filter(func(id): return is_instance_id_valid(id) and not instance_from_id(id).is_queued_for_deletion()).size()


# Runs a load to its end. Returns how many frames the build itself was open.
func _settle(map: Control) -> int:
	var open := 0
	var until := Time.get_ticks_msec() + 60000
	while map.loading and Time.get_ticks_msec() < until:
		await process_frame
		if map._building:
			open += 1
	return open


# Starts a sliced load and stops after `depth` frames inside its build. False when the build was over sooner.
func _into(map: Control, depth: int) -> bool:
	map.sync()
	var until := Time.get_ticks_msec() + 60000
	var seen := 0
	while map.loading and Time.get_ticks_msec() < until:
		await process_frame
		if map._building:
			seen += 1
			if seen >= depth:
				return true
	return false


# ---------------------------------------------------------------- the finished sector, as text lines in tree order
static func shot(map: Control) -> Array[String]:
	var out: Array[String] = []
	var seen := {}
	_walk(map.root3, "", out, seen)
	for id in map._nodes:
		var d: Dictionary = map._nodes[id]
		out.append("stop %s %s top %s ring %s tier %s sc %s layer %s fac %s rival %s hunter %s %s spin %d box %s" % [id, d["pos"], d["top"],
			d["ring_r"], d["tier"], d["sc"], d["layer"], d["fac"], d["rival"], d["hunter"], d["hunter_certain"], d["spinners"].size(), d["parts"]["aabb"]])
	for key in map._lanes:
		var lane: Dictionary = map._lanes[key]
		out.append("lane %s %s %s" % [key, lane["mi"].visible, _look(lane["mat"], seen)])
	for p in map._patrols:
		out.append("patrol %s" % str(p.slice(1)))
	for dr in map._drones:
		out.append("drone %s" % str(dr.slice(1)))
	for b in map.props.blinkers:
		out.append("blinker %s" % str(b.slice(1)))
	out.append("keys %s" % str(map._kb_order))
	out.append("gate %s wake %s mounts %s" % [map._exit_gate_boss_id, map._wake_node != null, map._engine_mounts])
	out.append("camera %s fit %s %s" % [map.cam.transform, map._fit_target, map._fit_dist])
	out.append("env %s %s fill %s sky %s" % [map.env.ambient_light_energy, map.env.background_mode, map._fill.light_energy, _look(map.env.sky.sky_material, seen)])
	return out


static func _walk(node: Node, at: String, out: Array[String], seen: Dictionary) -> void:
	var nm := str(node.name)
	var line := at + "/" + (node.get_class() if nm.begins_with("@") else nm)
	if node is Node3D:
		var xf: Transform3D = node.transform
		if nm == "hull" and str(node.get_parent().name) == "hull_pivot":
			xf.origin.y = 0.0   # ship_view.gd's idle bob: a random phase and its own clock, different in any two builds
		line += " %s %s" % [xf, node.visible]
	if node is Light3D:
		line += " light %s %s mask %d shadow %s" % [node.light_color, node.light_energy, node.light_cull_mask, node.shadow_enabled]
	elif node is VisualInstance3D:
		line += " layers %d" % node.layers
	if node is GeometryInstance3D:
		line += " over " + _look(node.material_override, seen)
	if node is MeshInstance3D and node.mesh != null:
		line += " mesh %s %d %s" % [node.mesh.get_class(), node.mesh.get_surface_count(), node.mesh.get_aabb()]
		for s in node.mesh.get_surface_count():
			line += " | " + _look(node.get_active_material(s), seen)
	elif node is MultiMeshInstance3D and node.multimesh != null:
		line += " multi %d %s" % [node.multimesh.instance_count, hash(node.multimesh.buffer)]
	out.append(line)
	var path := at + "/" + (node.get_class() if nm.begins_with("@") else nm)
	for child in node.get_children():
		_walk(child, path, out, seen)


static func _look(mat: Material, seen: Dictionary) -> String:
	if mat == null:
		return "-"
	if seen.has(mat):
		return seen[mat]
	var text := mat.get_class()
	if mat is ShaderMaterial and mat.shader != null:
		var key: Shader = mat.shader
		if not seen.has(key):
			seen[key] = key.get_shader_uniform_list().map(func(u): return str(u["name"]))
		text += " %d" % hash(key.code)
		for u in seen[key]:
			var v: Variant = mat.get_shader_parameter(u)
			text += " %s=%s" % [u, (v.resource_path if v.resource_path != "" else v.get_class()) if v is Resource else str(v)]
	elif mat is BaseMaterial3D:
		text += " %s %s %s %s %s" % [mat.albedo_color, mat.emission_enabled, mat.emission, mat.emission_energy_multiplier, mat.rim_enabled]
	seen[mat] = text
	return text


static func first_change(a: Array[String], b: Array[String]) -> String:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			var j := 0
			while j < mini(a[i].length(), b[i].length()) and a[i][j] == b[i][j]:
				j += 1
			return "line %d: %s ... %s <> %s" % [i, a[i].left(70), a[i].substr(maxi(0, j - 20), 80), b[i].substr(maxi(0, j - 20), 80)]
	return "" if a.size() == b.size() else "%d lines, not %d" % [b.size(), a.size()]


func _whole_shot(shown := false) -> Array[String]:
	var map := _map(-1, shown)
	map.sync()
	await _settle(map)
	await _frames(2)   # a shown map puts its patrols and drones in place on its first live frame
	var out := _shown_shot(map) if shown else shot(map)
	await _drop(map)
	return out


# A shown map aims its patrols anew each frame, and the last digit of that depends on how many frames there were. Where they
# fly is in the shot anyway.
func _shown_shot(map: Control) -> Array[String]:
	for p in map._patrols:
		p[0].transform = Transform3D.IDENTITY
	return shot(map)


# ---------------------------------------------------------------- W: one go
func _whole() -> void:
	var plain := Map3D.new()
	_check(plain.slice_us == -1, "W a headless map builds in one go")
	plain.free()
	var map := _map()
	map.sync()
	await _settle(map)
	var frame := Engine.get_process_frames()
	map.slice_us = 0
	map._build(map._sig)
	_check(Engine.get_process_frames() == frame and not map._building and map.token != null and map._wake_node != null
		and map._nodes.size() == _stops() and map._lanes.size() >= c.RUN["map"]["edges"].size(),
		"W a direct _build call is complete when it returns, even on a map that slices its loads")
	await _drop(map)
	done.append("W")


func _stops() -> int:
	var n := 0
	for col in c.RUN["map"]["cols"]:
		n += col.size()
	return n


# ---------------------------------------------------------------- P: the same sector, in slices
func _parity() -> void:
	var sector := 0
	for region in REGIONS:
		sector = sector % 3 + 1
		_new_run(10 + sector, sector, region)
		var want := await _whole_shot(true)
		var map := _map(0, true)
		var base := _loose()
		map.sync()
		var layers := {}      # instance id -> the layer or light mask a frame could first draw it with
		var moved: Array[String] = []
		var open := 0
		var grew := 0
		var most := 0
		var covered := true
		var loose := 0
		var live := false
		var unseen := {}
		var until := Time.get_ticks_msec() + 60000
		while map.loading and Time.get_ticks_msec() < until:
			await process_frame
			loose = maxi(loose, _loose() - base)
			if map.loading:
				covered = covered and _covers(map) == 1
			if map._building:
				open += 1
				live = live or map.map_live()
				map.overlay.queue_redraw()   # what an open page does to its map at any time
				map._sync_accessibility()
				map.sync()
				for id in map._nodes:
					if not map.cam.is_position_in_frustum(map._nodes[id]["pos"]):
						unseen[id] = true
				var count: int = map.root3.find_children("*", "", true, false).size()
				if count > most:
					grew += 1
				most = count
			if map.root3 != null:
				for v in map.root3.find_children("*", "VisualInstance3D", true, false):
					var now: int = v.light_cull_mask if v is Light3D else v.layers
					var id: int = v.get_instance_id()
					if not layers.has(id):
						layers[id] = now
					elif layers[id] != now:
						moved.append("%s %d to %d" % [map.root3.get_path_to(v), layers[id], now])
						layers[id] = now
		await _frames(2)
		var got := _shown_shot(map)
		_check(open > _stops() and grew > _stops(), "P %s: the sector grows over %d frames, %d of them with new parts" % [region, open, grew])
		_check(covered and not live, "P %s: one cover stays up and nothing animates the half-built map, shown on an open page" % region)
		_check(loose == 0, "P %s: no part is an orphan at any frame (%d)" % [region, loose])
		_check(moved.is_empty() and layers.size() > 100, "P %s: all %d models and lights have their final layer before a frame draws them %s" % [region, layers.size(), str(moved.slice(0, 2))])
		_check(unseen.is_empty(), "P %s: the waiting camera sees every stop, so each is drawn in the slice that made it %s" % [region, str(unseen.keys())])
		_check(want.size() > 200 and got == want, "P %s: the finished sector matches one built in one go, %d lines %s" % [region, want.size(), first_change(want, got)])
		await _drop(map)
	done.append("P")


# ---------------------------------------------------------------- H: pointer and stops on the finished map
func _hits(map: Control) -> Dictionary:
	map._settle_arrival()
	map._live_frame(0.5)
	map.overlay.queue_redraw()
	await _frames(3)
	var at := {}
	for spots in [map._icon_hits, map._body_hits, map._caption_hits]:
		for id in spots:
			at["%s %s" % [id, spots[id]]] = map._node_at((spots[id] as Rect2).get_center())
	return at


func _pointer() -> void:
	_new_run(5)
	var maps: Array[Dictionary] = []
	for slice_us in [-1, 0]:
		var map := _map(slice_us, true)
		map.sync()
		await _settle(map)
		maps.append(await _hits(map))
		if slice_us == 0:
			var next := str(map._avail()[0])
			var ev := InputEventMouseMotion.new()
			ev.position = (map._caption_hits[next] as Rect2).get_center() if map._caption_hits.has(next) else Vector2.ZERO
			map._gui_input(ev)
			_check(map._hot == next and map._routes.is_empty() and not map._look.is_empty(), "H pointing at next jump %s lights it (%s)" % [next, map._hot])
			map._set_hot("")
			map.fly_to(next)
			_check(map._flying and map._flight_id == next, "H the fleet flies to %s" % next)
		await _drop(map)
	_check(maps[0].size() >= _stops() and maps[0] == maps[1], "H the same stops sit under the same %d spots" % maps[0].size())
	done.append("H")


# ---------------------------------------------------------------- R: rebuilt half way
func _one_sector(map: Control, want: Array[String], what: String) -> void:
	var roots: int = map.vp.get_children().filter(func(x): return x.get_class() == "Node3D" and not x.is_queued_for_deletion()).size()
	var got := shot(map)
	_check(not map.loading and not map._building and _covers(map) == 0 and roots == 1, "%s: one finished sector, no cover left (%d)" % [what, roots])
	_check(got == want, "%s: it is the right sector %s" % [what, first_change(want, got)])


# The page redraws, and the old build must stop there: run on, it would mix the stops of one run with the ships of another.
func _dropped(map: Control, what: String) -> void:
	var half := weakref(map.root3)
	map.sync()
	await _frames(3)
	_check(half.get_ref() == null, "%s: the half-built sector goes at once, not after it is finished" % what)


func _rebuild() -> void:
	_new_run(7, 2, "boneyard")
	var want := await _whole_shot()
	for depth in [1, 12, 30]:
		var map := _map(0)
		if not await _into(map, depth):
			_check(false, "R the build is still open after %d frames" % depth)
		var half: Node3D = map.root3
		map._build(map._sig)
		_check(map.root3 != half and map._nodes.size() == _stops(), "R a direct rebuild at frame %d takes over at once" % depth)
		await _settle(map)
		await _frames(2)
		_one_sector(map, want, "R direct rebuild at frame %d" % depth)
		await _drop(map)

	# another run arrives under the cover, then the player's detail setting changes
	_new_run(8, 3, "frontier")
	var other := await _whole_shot()
	_new_run(7, 2, "boneyard")
	var swapped := _map(0)
	_check(await _into(swapped, 20), "R the first run is half built")
	_new_run(8, 3, "frontier")
	await _dropped(swapped, "R another run")
	await _settle(swapped)
	await _frames(2)
	_one_sector(swapped, other, "R another run")
	await _drop(swapped)

	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	var low := await _whole_shot()
	ui.map_quality = detail
	var tuned := _map(0)
	_check(await _into(tuned, 20), "R the first detail level is half built")
	ui.map_quality = "low" if detail != "low" else "high"
	await _dropped(tuned, "R another detail level")
	await _settle(tuned)
	await _frames(2)
	_one_sector(tuned, low, "R another detail level")
	_check(low != other, "R the two detail levels differ")
	ui.map_quality = detail
	await _drop(tuned)
	done.append("R")


# ---------------------------------------------------------------- L: a map on show moves to the next sector
func _live() -> void:
	_new_run(5)
	var map := _map(0, true)
	map.reduce_motion = false   # everything the map animates runs: drift, patrols, wake, the camera's arrival
	map.sync()
	await _settle(map)
	await _frames(5)
	var fleet: Node3D = map.token
	_check(map.map_live() and is_instance_valid(fleet) and map._wake_node != null, "L the first sector is live, with its fleet")
	map.fly_to(str(map._avail()[0]))
	await _frames(3)
	_check(map._flying and not map._wake_samples.is_empty(), "L its fleet is under way when the sector changes")
	var before := errors.lines.size()
	_new_run(6, 2, "world")
	map.sync()
	var held := 0
	var bad := 0
	var until := Time.get_ticks_msec() + 60000
	while map.loading and Time.get_ticks_msec() < until:
		await process_frame
		map.overlay.queue_redraw()
		if map._building:
			held += 1
			if map.map_live() or (map.token != null and not is_instance_valid(map.token)):
				bad += 1
	await _frames(5)
	_check(held > _stops() and bad == 0, "L none of %d real frames animates the half-built sector or sees the old fleet (%d)" % [held, bad])
	_check(map.map_live() and map.token != null and map.token != fleet and not is_instance_valid(fleet) and not map._flying
		and map._nodes.size() == _stops(), "L the next sector is live, with its own fleet")
	_check(errors.lines.size() == before, "L no error on the way %s" % str(errors.lines.slice(before, before + 2)))
	await _drop(map)
	done.append("L")


# ---------------------------------------------------------------- J: a Jump confirmed under the cover
func _confirm() -> String:   # the page draws itself, with its first route picked, and the player confirms the Jump
	ui.render()
	ui._confirm_map_jump()
	return ui.picked


func _queued_jump() -> void:
	# the same sector is built again (another detail level): the Jump waits for the sector that ends up on show
	_new_run(5)
	var detail: String = ui.map_quality
	var map := _map(0, true)
	_check(await _into(map, 12), "J the sector is half built")
	var want := _confirm()
	_check(map._queued_jump and not map._flying, "J a Jump to %s under the cover waits" % want)
	ui.map_quality = "low" if detail != "low" else "high"
	ui.render()
	var early := false
	var until := Time.get_ticks_msec() + 60000
	while map.loading and Time.get_ticks_msec() < until:
		early = early or c.RUN.get("pos") != null or map._flying
		await process_frame
	await _frames(5)   # with reduced motion a flight is over in one frame, so ask the campaign where the fleet is
	_check(not early and c.RUN.get("pos") == want and c.page["kind"] != "map" and not map._queued_jump,
		"J it flies to %s when the rebuilt sector is ready, not before (now at %s)" % [want, c.RUN.get("pos")])
	ui.map_quality = detail
	await _drop(map)

	# another sector arrives under the cover. Stop ids repeat, so its first stop has the confirmed id too
	for depth in [1, 12]:
		_new_run(5)
		map = _map(0, true)
		_check(await _into(map, depth), "J the sector is open at frame %d" % depth)
		want = _confirm()
		_new_run(6, 2, "world")
		ui.render()
		await _settle(map)
		await _frames(5)
		_check(c.RUN["map"]["cols"][0].any(func(n): return n["id"] == want), "J the next sector has a first stop %s too" % want)
		_check(c.RUN.get("pos") == null and c.page["kind"] == "map" and not map._queued_jump and str(ui.picked) == want,
			"J a Jump confirmed on the last sector at frame %d does not fly in this one (now at %s)" % [depth, c.RUN.get("pos")])
		await _drop(map)
	done.append("J")


# ---------------------------------------------------------------- C: the run ends half way
func _cancel() -> void:
	_new_run(9, 1, "nebula")
	var want := await _whole_shot()
	for depth in [1, 30]:
		var map := _map(0)
		_check(await _into(map, depth), "C the build is open at frame %d" % depth)
		var run = c.RUN
		c.RUN = null
		await _frames(3)
		_check(not map.loading and not map._building and map.root3 == null and map._nodes.is_empty() and map.token == null and _covers(map) == 0,
			"C ending the run at frame %d drops the half-built sector and the cover" % depth)
		c.RUN = run
		map.sync()
		await _settle(map)
		await _frames(2)
		_one_sector(map, want, "C the same run loads again after frame %d" % depth)
		await _drop(map)
	done.append("C")


# ---------------------------------------------------------------- S: a model file that does not land
func _hull_file() -> PackedScene:
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.25, 0.35)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var top := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	top.add_child(mi)
	mi.owner = top
	var packed := PackedScene.new()
	packed.pack(top)
	top.free()
	return packed


# What a windowed map does with its own reads. A headless one starts none (issue 4485), but it waits for them all the same.
func _ask(map: Control, paths: Array) -> void:
	map._prefetched_fleet_scenes.append_array(SV.prefetch_ship_scenes(paths, true))


# Reads every other model file and returns them for the caller to keep. A hosted runner reads one file at a time on its
# workers, so a held read would block every read behind it, and the build would rightly give up on those too.
func _rest_in_memory(reads: HeldReads, held: String) -> Array:
	return reads.scenes.keys().filter(func(p): return p != held).map(func(p): return load(p))


func _reads_over(paths: Array) -> bool:
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until:
		if SV.retired_build_count() == 0 and not paths.any(func(p): return SV.is_prefetch_pending(p)):
			return true
		await process_frame
	return false


func _drawn(map: Control, path: String) -> int:   # ships on the map made from this file
	return map.root3.find_children("*", "Node3D", true, false).filter(func(x): return x.get_script() == SV and x.hull_res == path).size()


func _waits(map: Control) -> int:   # stops and markers still without a model
	return map._nodes.values().filter(func(d): return not d["waits"].is_empty()).size() + map._token_waits.size()


func _quiet_parts(map: Control) -> bool:   # no drone or blinking light is left of a stop that was made again
	return (map._drones + map.props.blinkers).all(func(x): return is_instance_valid(x[0]) and map.root3.is_ancestor_of(x[0]))


func _stop_of(map: Control, type: String) -> Node3D:
	for id in map._nodes:
		if map._nodes[id]["n"]["type"] == type:
			return map._nodes[id]["obj"]
	return null


func _has_stop(type: String) -> bool:
	return c.RUN["map"]["cols"].any(func(col): return col.any(func(n): return n["type"] == type))


func _full_sector() -> void:   # a sector with each stop that reads a file, a way out, and wrecks around it
	for seed_value in range(1, 99):
		_new_run(seed_value, 2, "boneyard")
		if c.RUN["map"]["fac"] != "meridian" and ["event", "shipyard", "drydock"].all(_has_stop):
			break


func _until(what: Callable) -> bool:
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until:
		if what.call():
			return true
		await process_frame
	return false


func _forget_parts() -> void:   # as in a game that has not met a wreck or a rock yet
	LIVING._faction_wreck_cache.clear()
	WR._meshes.clear()
	Map3D.Props._rock_cache.clear()


func _plant_parts(reads: HeldReads) -> void:
	for fac in LIVING.FACTION_SCRAP_FACTIONS:
		for path in LIVING.faction_wreck_paths(fac):
			reads.scenes[path] = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	for rock in Map3D.Props.ROCK_NAMES_LANDMARK + Map3D.Props.ROCK_NAMES_HI + Map3D.Props.ROCK_NAMES_LO + Map3D.Props.ROCK_NAMES_FRONTIER:
		reads.scenes[ROCKS + rock + ".glb"] = ResourceLoader.load(WR.LIB_DIR + rock + ".glb", "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	WR.lib_dir = ROCKS


func _stalled() -> void:
	LIVING.faction_wreck_entries(LIVING.FACTION_SCRAP_FACTIONS)   # in memory until section K
	_full_sector()
	var theirs: String = c.RUN["map"]["fac"]
	var reads := HeldReads.new()
	var ships := {}
	var file := func(fac: String, cls: String) -> String:
		var code: String = HT.code_for(fac, cls)
		var path := "res://render/held_%s.tscn" % code
		ships[code] = {"res": path}
		reads.scenes[path] = _hull_file()
		return path
	var flagship: String = file.call("sunward", "Cruiser")   # the shipyard's docked ship too
	var wreck: String = file.call("meridian", "Battleship")
	var spare: String = file.call("meridian", "Super-dreadnought")   # not on the sector's list: the wrecks try it once that Battleship is missing
	var patrol: String = file.call(theirs, "Frigate")
	var escort: String = file.call("sunward", "Frigate")
	var kit: String = Map3D.Props.Podium.bay_kit_path_for("sunward")
	for path in [kit, Map3D.Props.EVENT_BEACON, Map3D.Props.JUMPGATE]:
		reads.scenes[path] = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	var held := [flagship, kit, Map3D.Props.EVENT_BEACON, Map3D.Props.JUMPGATE, wreck]
	var manifest: Variant = SV._manifest
	SV._manifest = {"ships": ships}
	Map3D.Props.Podium.clear_static()
	ResourceLoader.add_resource_format_loader(reads, true)
	SV._prefetch_cap_override = 2   # on any machine: two of the five reads below are under way and three wait in the queue
	var errs := errors.lines.size()
	var base := _loose()

	var map := _map(0, true, Windowed)
	reads.release([patrol, escort])
	_ask(map, [patrol, escort])
	_check(await _reads_over([patrol, escort]), "S two hull files land")
	_ask(map, held)
	_check(held.all(func(p): return SV.is_prefetch_pending(p)), "S five more are still on their way: %s" % str(held.map(func(p): return p.get_file())))
	var t0 := Time.get_ticks_msec()
	var last := t0
	var longest := 0
	map.sync()
	while map.loading and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
		longest = maxi(longest, Time.get_ticks_msec() - last)
		last = Time.get_ticks_msec()
	var took := last - t0
	var stuck := func() -> bool: return ResourceLoader.load_threaded_get_status(flagship) == ResourceLoader.THREAD_LOAD_IN_PROGRESS and SV.has_retired_load(flagship)
	_check(took >= Map3D.READ_WAIT_MS and not map.loading and _covers(map) == 0 and stuck.call() and reads.on_main.is_empty(),
		"S the cover goes after %d ms with the flagship's read still held and handed to the reaper, longest frame %d ms, asked for on the main thread: %s" % [took, longest, str(reads.on_main)])
	_check(held.all(func(p): return map._late_files.has(p)) and map._late_files.size() == 5 and map._nodes.size() == _stops()
		and not map._sector_files(SV).has(spare), "S the sector is whole but for those five files")
	_check(_drawn(map, patrol) > 0 and _drawn(map, escort) > 0 and _drawn(map, flagship) == 0 and _drawn(map, wreck) == 0,
		"S the files that landed are used: %d enemy frigates, %d of ours" % [_drawn(map, patrol), _drawn(map, escort)])
	var prism := func() -> bool: return map.token.get_children().any(func(x): return x is MeshInstance3D and x.mesh is PrismMesh)
	_check(prism.call() and map._engine_mounts.size() > 0 and map._wake_node != null, "S the fleet has its plain marker and its wake")
	_check(map._jump_gate == null and map.root3.get_node_or_null("GateExitSpur") != null and map._exit_gate_boss_id != "", "S the way out keeps its route and mark without its gate")
	_check(_stop_of(map, "event").find_child("EventBeacon", true, false) == null and _stop_of(map, "shipyard").find_child("MapShipyard", true, false) == null
		and _stop_of(map, "shipyard").find_children("*", "MeshInstance3D", true, false).size() > 5, "S the event has no beacon and the shipyard a plain dock")

	var spots := await _hits(map)
	var next := str(map._avail()[0])
	var ev := InputEventMouseMotion.new()
	ev.position = (map._caption_hits[next] as Rect2).get_center() if map._caption_hits.has(next) else Vector2.ZERO
	map._gui_input(ev)
	_check(spots.size() >= _stops() and map._hot == next, "S its stops answer the pointer")
	map._set_hot("")
	var old: Node3D = map.token
	map._token_sig = ""   # as after a sale: the marker is made again on the live map
	map._refresh()
	_check(map.token != old and prism.call() and stuck.call() and reads.on_main.is_empty(), "S a marker made again on the live map does not wait for the flagship either")
	var want := _confirm()
	await _frames(5)
	_check(c.RUN.get("pos") == want and stuck.call(), "S a Jump flies to %s, the read still held" % want)
	SV._prefetch_cap_override = held.size()   # now all five are under way, and nobody wants them
	SV.prefetch_ship_scenes(held)
	SV.retire_prefetched_scenes(held)
	_check(held.all(func(p): return SV.has_retired_load(p) and ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS), "S five reads are left over")
	reads.release([spare])
	map._build(map._sig)   # in one go it gives up on nothing itself: only those reads tell it to leave the files alone
	_check(map._late_files.is_empty() and stuck.call() and reads.on_main.is_empty() and prism.call() and map._jump_gate == null and _drawn(map, wreck) == 0
		and _stop_of(map, "event").find_child("EventBeacon", true, false) == null and _stop_of(map, "shipyard").find_child("MapShipyard", true, false) == null,
		"S a direct _build call waits for none of the five either: %s" % str(reads.on_main))

	reads.release(reads.scenes.keys())
	_check(await _reads_over(held), "S the late reads land and the reaper takes them all")
	_check(await _until(func(): return not prism.call()) and map.token.find_children("*", "Node3D", true, false).any(func(x): return x.get_script() == SV and x.hull_res == flagship)
		and reads.on_main.is_empty(), "S the marker then takes in its flagship by itself, read again on a worker")
	_check(await _until(func(): return _waits(map) == 0) and _stop_of(map, "event").find_child("EventBeacon", true, false) != null
		and _stop_of(map, "shipyard").find_child("MapShipyard", true, false) != null and reads.on_main.is_empty() and _quiet_parts(map), "S so do the event its beacon and the shipyard its dock")
	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	map.sync()   # the next build
	await _settle(map)
	await _frames(2)
	var got := _shown_shot(map)
	var whole := await _whole_shot(true)
	ui.map3d = map
	_check(map._late_files.is_empty() and _drawn(map, flagship) >= 2 and _drawn(map, wreck) > 0 and map._jump_gate != null and got == whole,
		"S the next build has every real model %s" % first_change(whole, got))
	ui.map_quality = detail
	await _drop(map)

	# a slow disk that still delivers: one file after 4 s, the last 4 s later, so 8 s in all
	reads.release(reads.scenes.keys())
	reads.open.erase(flagship)
	reads.open.erase(Map3D.Props.JUMPGATE)
	map = _map(0, true, Windowed)
	_ask(map, held)
	map.sync()
	t0 = Time.get_ticks_msec()
	while map.loading and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
		if Time.get_ticks_msec() - t0 > 4000:
			reads.release([flagship])
		if Time.get_ticks_msec() - t0 > 8000:
			reads.release([Map3D.Props.JUMPGATE])
	_check(Time.get_ticks_msec() - t0 >= 8000 and map._late_files.is_empty() and _drawn(map, flagship) >= 2 and map._jump_gate != null and reads.on_main.is_empty(),
		"S a slow disk that still delivers gets %d ms and leaves nothing out" % (Time.get_ticks_msec() - t0))
	await _drop(map)
	done.append("S")
	await _outlived(reads, file)
	await _late_escort(reads, file)
	await _broken_reads(reads, file)
	for tpl in c.HULLS:   # from here on every ship that has a model has a file
		var cls := str(c.HULLS[tpl].get("cls", "Frigate"))
		if HT.code_for(c.factionOfTpl(tpl), cls) != "":
			file.call(c.factionOfTpl(tpl), cls)
	await _title_ship(reads)
	var rocks: String = WR.lib_dir
	_plant_parts(reads)
	await _cold_parts(reads)
	await _listed(reads)
	await _any_order(reads)
	await _battle_suspend(reads)
	_check(reads.astray.is_empty(), "Z no worker read a model file that the check did not plant %s" % str(reads.astray.keys().slice(0, 3)))
	WR.lib_dir = rocks
	_forget_parts()

	ResourceLoader.remove_resource_format_loader(reads)
	SV._prefetch_cap_override = -1
	SV._manifest = manifest
	Map3D.Props.Podium.clear_static()
	_check(errors.lines.size() == errs and _loose() == base, "S, T, E, X, A, Z no error and no orphan (%d) %s" % [_loose() - base, str(errors.lines.slice(errs, errs + 2))])


# ---------------------------------------------------------------- T: a read that outlives its sector
func _guest_fights(map_or_null: Control = null) -> Dictionary:   # the fights here against a faction that does not hold the sector: id -> danger level
	var intel = map_or_null.intel if map_or_null != null else Map3D.Intel.new(c)
	var out := {}
	for col in c.RUN["map"]["cols"]:
		for n in col:
			if n["type"] == "battle" and c.nodeFaction(n) != c.RUN["map"]["fac"]:
				out[n["id"]] = int(intel.danger(n)["level"])
	return out


func _sell_best_escort() -> void:   # at the sector's first stop, through the shipyard's own orders
	c.act("enterNode", "0-0")
	var escorts: Array = c.RUN["fleet"].filter(func(x): return x["uid"] != c.RUN["flagUid"])
	escorts.sort_custom(func(a, b): return c.sellValue(a) > c.sellValue(b))
	c.act("sellShip", escorts[0]["uid"])
	c.act("sellConfirm", escorts[0]["uid"])
	c.act("leaveYard")


func _outlived(reads: HeldReads, file: Callable) -> void:
	# a sector where one guest fight will need its faction's cruiser once a ship is sold, and nothing needs it before
	var later: Dictionary
	var fight := ""
	for seed_value in range(1, 99):
		_new_run(seed_value)
		c.RUN["sector"] = 2
		c.RUN["map"] = c.genSector(2)
		c.RUN["map"]["region"] = "world"
		for i in 3:
			c.RUN["fleet"].append(c.RUN["fleet"].back().duplicate(true))
			c.RUN["fleet"].back()["uid"] = "extra%d" % i
		for ship in c.RUN["fleet"]:
			ship["mk"] = 2
			ship["hp"] = c.derive(ship)["maxHp"]
		c.mapScreen()
		later = c.RUN
		var before := _guest_fights()
		if before.is_empty() or before.values().max() > 2:
			continue
		c.RUN = later.duplicate(true)   # try the sale on a copy
		_sell_best_escort()
		var after := _guest_fights()
		c.RUN = later
		var risen := after.keys().filter(func(id): return after[id] > 2)
		if not risen.is_empty():
			fight = risen[0]
			break
	var fresh := later.duplicate(true)
	var foe := ""
	for col in later["map"]["cols"]:
		for n in col:
			if n["id"] == fight:
				foe = c.nodeFaction(n)
	var cruiser: String = file.call(foe, "Cruiser")
	reads.release(reads.scenes.keys())
	reads.open.erase(cruiser)
	reads.on_main.clear()
	var stuck := func() -> bool: return ResourceLoader.load_threaded_get_status(cruiser) == ResourceLoader.THREAD_LOAD_IN_PROGRESS and SV.has_retired_load(cruiser)

	for seed_value in range(1, 99):   # first a sector that faction holds: it needs the cruiser and gives up on it
		_new_run(seed_value, 2, "world")
		if c.RUN["map"]["fac"] == foe:
			break
	var map := _map(0, true, Windowed)
	var rest := _rest_in_memory(reads, cruiser)
	_ask(map, [cruiser])
	map.sync()
	await _settle(map)
	_check(rest.size() > 5 and map._late_files.keys() == [cruiser] and stuck.call(), "T a sector gives up on %s, its read still held" % cruiser.get_file())
	c.RUN = later
	c.mapScreen()
	map.sync()
	await _settle(map)
	await _frames(2)
	_check(map._nodes[fight]["fac"] == foe and map._late_files.is_empty() and not map._sector_files(SV).has(cruiser) and stuck.call(),
		"T the next sector does not need it yet and has no record of it")
	var stop: Node3D = map._nodes[fight]["obj"]
	var level: int = _guest_fights(map)[fight]
	_sell_best_escort()
	var t0 := Time.get_ticks_msec()
	map.sync()
	var took := Time.get_ticks_msec() - t0
	_check(_guest_fights(map)[fight] > 2 and level <= 2 and map._nodes[fight]["obj"] != stop and _drawn(map, cruiser) == 0 and stuck.call() and reads.on_main.is_empty(),
		"T a sale raises fight %s from danger %d to %d. The live map makes it again in %d ms without its cruiser, the read still held" % [fight, level, _guest_fights(map)[fight], took])
	var waiting: Node3D = map._nodes[fight]["obj"]
	await _frames(3)
	var spots := await _hits(map)
	_check(map.map_live() and spots.size() >= _stops() and stuck.call(), "T the live map goes on, its stops under the pointer")
	_check(map._nodes[fight]["obj"] == waiting and _waits(map) == 1, "T the fight waits as it is and is not made again until its cruiser is here")

	reads.release([cruiser])
	var healed: bool = await _until(func(): return _drawn(map, cruiser) > 0)
	_check(healed and _waits(map) == 0 and reads.on_main.is_empty() and not reads.here.has(cruiser),
		"T the read lands with the reaper. A worker reads the file again and the fight takes in its cruiser by itself")
	var parts := func(lines: Array[String]) -> Array[String]:   # in any order: a stop made again comes last. Not the view, which is still arriving
		var out: Array[String] = lines.filter(func(x): return not x.begins_with("env ") and not x.begins_with("camera "))
		out.sort()
		return out
	var mended: Array[String] = parts.call(_shown_shot(map))
	var built: Array[String] = parts.call(await _whole_shot(true))
	ui.map3d = map
	_check(built.size() > 200 and mended == built, "T the map is then the same as one built with the cruiser %s" % first_change(built, mended))
	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	map.sync()
	await _settle(map)
	await _frames(2)
	var got := _shown_shot(map)
	var whole := await _whole_shot(true)
	ui.map3d = map
	_check(_drawn(map, cruiser) > 0 and got == whole, "T the next build has the cruiser %s" % first_change(whole, got))
	ui.map_quality = detail
	await _drop(map)

	# the run changes while the cruiser is being read, long before the map would give up on it. The read ends with nobody
	# waiting for it, and the reaper takes it away. Then the same sale
	for fails_now in [true, false]:
		reads.open.erase(cruiser)
		reads.on_main.clear()
		reads.asked.clear()
		reads.here.clear()
		errors.failed = 0
		for seed_value in range(1, 99):
			_new_run(seed_value, 2, "world")
			if c.RUN["map"]["fac"] == foe:
				break
		map = _map(0, true, Windowed)
		map.sync()
		_check(await _until(func(): return map._building and reads.asked.get(cruiser) == 1), "T a sector reads the cruiser")
		c.RUN = fresh.duplicate(true)
		c.mapScreen()
		_check(await _until(func(): return SV.has_retired_load(cruiser)), "T another run takes its place at once")
		if fails_now:
			errors.broken = true
			reads.broken[cruiser] = true
		reads.release([cruiser])
		_check(await _reads_over([cruiser]) and ResourceLoader.load_threaded_get_status(cruiser) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and (errors.failed > 0) == fails_now,
			"T the old read %s and the loader forgets it" % ("fails" if fails_now else "lands"))
		await _settle(map)
		await _frames(2)
		_check(map._nodes[fight]["fac"] == foe and _guest_fights(map)[fight] <= 2 and reads.asked[cruiser] == 1, "T the new sector has no use for the file")
		reads.open.erase(cruiser)   # so the next worker is still at it when the stop is made
		_sell_best_escort()
		map.sync()
		_check(_guest_fights(map)[fight] > 2 and _drawn(map, cruiser) == 0 and not reads.here.has(cruiser), "T the sale raises the fight to danger %d and the main thread reads nothing" % _guest_fights(map)[fight])
		reads.release([cruiser])
		if fails_now:
			_check(await _until(func(): return map._late_files.get(cruiser, false)), "T a worker tries the file and fails too")
			for i in 4:
				map.sync()
				await _frames(2)
			_check(reads.asked[cruiser] == 2 and not reads.here.has(cruiser) and _drawn(map, cruiser) == 0 and map._nodes[fight]["obj"].is_inside_tree(), "T the fight stays without it, and nobody tries again")
		else:
			_check(await _until(func(): return _drawn(map, cruiser) > 0) and reads.asked[cruiser] == 2 and not reads.here.has(cruiser) and _waits(map) == 0, "T a worker reads it once more and the fight takes it in")
		reads.broken.clear()
		errors.broken = false
		await _drop(map)

	# a ship that joins on arrival and was never read
	_new_run(5)
	var destroyer: String = file.call("sunward", "Destroyer")
	var joins: Array = c.RUN["fleet"].filter(func(x): return c.HULLS[x["tpl"]]["cls"] == "Destroyer")
	c.RUN["fleet"] = c.RUN["fleet"].filter(func(x): return not joins.has(x))
	map = _map(0, true, Windowed)
	map.sync()
	await _settle(map)
	c.RUN["fleet"].append_array(joins)
	c.RUN["pos"] = map._avail()[0]
	map.sync()
	_check(joins.size() == 1 and SV.is_prefetch_pending(destroyer) and _drawn(map, destroyer) == 0, "T a ship joins on arrival and its file is on its way")
	reads.release([destroyer])
	var there: bool = await _until(func(): return _drawn(map, destroyer) == 1)
	_check(there and not reads.here.has(destroyer) and reads.asked[destroyer] == 1, "T it is on the marker as soon as a worker has read it")
	await _frames(3)
	_check(not SV.is_prefetch_pending(destroyer) and reads.asked[destroyer] == 1, "T it is not read twice")
	await _drop(map)
	done.append("T")


# ---------------------------------------------------------------- E: an escort whose file is still on its way
func _yard_run(escorts: Array) -> void:   # sector 2 opens at a shipyard, and nothing there needs a Meridian hull but a picket of ours
	for seed_value in range(1, 99):
		_new_run(seed_value)
		c.RUN["sector"] = 2
		c.RUN["map"] = c.genSector(2)
		c.RUN["map"]["region"] = "world"
		var fleet: Array = [c.RUN["fleet"][0]]
		for tpl in escorts:
			var ship: Dictionary = c.RUN["fleet"][1].duplicate(true)
			ship.merge({"uid": "escort%d" % fleet.size(), "tpl": tpl}, true)
			ship["hp"] = c.derive(ship)["maxHp"]
			fleet.append(ship)
		c.RUN["fleet"] = fleet
		c.mapScreen()
		if c.RUN["map"]["cols"][0][0]["type"] == "shipyard" and c.RUN["map"]["fac"] != "meridian" \
				and not c.RUN["map"]["cols"].any(func(col): return col.any(func(n): return c.nodeFaction(n) == "meridian")):
			return


func _late_escort(reads: HeldReads, file: Callable) -> void:
	var picket: String = file.call("meridian", "Frigate")
	file.call("sunward", "Destroyer")
	var status := func() -> int: return ResourceLoader.load_threaded_get_status(picket)
	for how in ["at the next sync", "by itself", "never"]:
		reads.release(reads.scenes.keys())
		reads.open.erase(picket)
		reads.on_main.clear()
		reads.asked.clear()
		reads.here.clear()
		_yard_run(["harrow", "harrow", "h_picket"])
		var map := _map(0, true, Windowed)
		map.sync()
		await _settle(map)
		await _frames(2)
		_check(map._token_ships.size() == 3 and not map._sector_files(SV).has(picket) and SV.is_prefetch_pending(picket), "E the marker shows three ships while a fourth one's file is on its way")
		_sell_best_escort()
		map.sync()
		_check(map._token_ships.size() == 2 and _drawn(map, picket) == 0 and SV.is_prefetch_pending(picket) and reads.on_main.is_empty(), "E a Harrow sold: two ships, and no wait for the picket")
		var marker: Node3D = map.token
		map.sync()
		await _frames(3)
		_check(map.token == marker, "E the marker is not made again for nothing while the file is on its way")
		marker.quaternion = Quaternion(Vector3.UP, 1.0)   # the heading it arrived with
		map.set_process(how == "by itself")
		if how == "never":
			errors.broken = true
			reads.broken[picket] = true
		reads.release([picket])
		var ends := ResourceLoader.THREAD_LOAD_FAILED if how == "never" else ResourceLoader.THREAD_LOAD_LOADED
		_check(await _until(func(): return not SV.is_prefetch_pending(picket)) and (how == "by itself" or status.call() == ends), "E the picket's read ends%s" % (", and has failed" if how == "never" else ""))
		if how == "never":
			map.set_process(true)
			for i in 4:
				map.sync()
				await _frames(2)
			_check(map._token_ships.size() == 2 and map.token == marker and reads.on_main.is_empty() and reads.asked[picket] == 1 and status.call() == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
				and errors.failed > 0, "E the marker stays at two ships, and no sync tries the file again")
			await _drop(map)
			reads.broken.clear()
			errors.broken = false
			continue
		if how == "by itself":
			await _frames(3)
		else:
			map.sync()
		_check(map._token_ships.size() == 3 and _drawn(map, picket) == 1 and reads.on_main.is_empty() and reads.asked.get(picket) == 1 and not reads.here.has(picket)
			and map.token.quaternion.is_equal_approx(Quaternion(Vector3.UP, 1.0)), "E the marker shows all three %s, on the same heading, the file read once" % how)
		marker = map.token
		map.sync()
		await _frames(3)
		_check(map.token == marker and is_same(marker.get_parent(), map.root3), "E and stays as it is")
		await _drop(map)

	# the build itself gives up on the picket. Its read lands later, or fails
	for fails_later in [false, true]:
		errors.failed = 0
		reads.open.erase(picket)
		reads.on_main.clear()
		reads.asked.clear()
		reads.here.clear()
		_yard_run(["harrow", "h_picket"])
		var map := _map(0, true, Windowed)
		var rest := _rest_in_memory(reads, picket)
		map.sync()
		await _settle(map)
		await _frames(2)   # the arrival asks for the fleet's files a moment later
		_check(rest.size() > 5 and map._late_files.keys() == [picket] and map._token_ships.size() == 2 and SV.has_retired_load(picket), "E a build gives up on the picket and shows two ships")
		if fails_later:
			errors.broken = true
			reads.broken[picket] = true
		map.set_process(false)   # or the marker may take the file before the reaper does
		reads.release([picket])
		_check(await _reads_over([picket]) and reads.asked[picket] == 1, "E its late read is over and the reaper has it")
		map.set_process(true)
		_check(await _until(func(): return reads.asked[picket] == 2 and not SV.is_prefetch_pending(picket)), "E a worker reads the file once more for the marker")
		await _frames(5)
		if fails_later:
			_check(map._token_ships.size() == 2 and reads.asked[picket] == 2 and reads.on_main.is_empty() and not reads.here.has(picket) and errors.failed > 0, "E that read fails: the marker stays at two ships and nobody tries again")
		else:
			_check(map._token_ships.size() == 3 and _drawn(map, picket) == 1 and reads.on_main.is_empty() and not reads.here.has(picket), "E the marker shows all three without a new build")
		await _drop(map)
		reads.broken.clear()
		errors.broken = false

	# a direct build in the middle of a sliced one's reads
	reads.open.erase(picket)
	reads.on_main.clear()
	_yard_run(["harrow", "h_picket"])
	var cut := _map(0, true, Windowed)
	var others := _rest_in_memory(reads, picket)
	cut.sync()
	_check(others.size() > 5 and await _until(func(): return cut._building and SV.is_prefetch_pending(picket)), "E a sliced build waits for its reads")
	cut._build(cut._sig)
	_check(cut._prefetched_fleet_scenes.is_empty() and SV.has_retired_load(picket) and reads.on_main.is_empty() and cut._token_ships.size() == 2,
		"E a direct _build then hands those reads to the reaper")
	reads.release([picket])
	await _settle(cut)
	_check(await _until(func(): return cut._token_ships.size() == 3) and _covers(cut) == 0 and reads.on_main.is_empty(), "E that map ends whole, with all three ships")
	await _drop(cut)
	await _reads_over([picket])
	others.clear()   # the next case needs them read again

	# another page that shares the queue drops this map's waiting reads: they go back to a worker, not to the main thread
	var cap: int = SV._prefetch_cap_override
	SV._prefetch_cap_override = 1
	reads.open.erase(picket)
	reads.here.clear()
	_yard_run(["harrow", "h_picket"])
	var shared := _map(0, true, Windowed)
	_ask(shared, [picket])   # the one read under way, so the rest wait behind it
	shared.sync()
	_check(await _until(func(): return shared._building and SV.prefetch_queued_count() >= 2), "E two files or more wait in the queue")
	var waiting: Array = SV._queued_loads.duplicate()
	SV.retire_prefetched_scenes(waiting)
	_check(SV.prefetch_queued_count() == 0, "E another page lets go of them")
	reads.release([picket])
	await _settle(shared)
	_check(shared._late_files.is_empty() and shared._token_ships.size() == 3 and reads.here.is_empty(), "E they are read on workers all the same %s" % str(reads.here))
	await _drop(shared)

	# the same queue thrown away under a direct build: every file it needs was let go of
	reads.open.erase(picket)
	reads.here.clear()
	_yard_run(["harrow", "h_picket"])
	var direct := _map(0, true, Windowed)
	_ask(direct, [picket])
	direct.sync()
	_check(await _until(func(): return direct._building and SV.prefetch_queued_count() >= 2), "E two files or more wait in the queue again")
	SV.retire_prefetched_scenes(SV._queued_loads.duplicate())
	direct._build(direct._sig)
	_check(reads.here.is_empty() and direct._token_ships.is_empty() and direct._token_waits.size() == 3 and direct._nodes.size() == _stops(), "E a direct _build reads none of them itself: %s" % str(reads.here))
	reads.release([picket])
	await _settle(direct)
	_check(await _until(func(): return _waits(direct) == 0) and direct._token_ships.size() == 3 and reads.here.is_empty() and _quiet_parts(direct), "E then its marker and its stops take in their ships, all read on workers")
	await _drop(direct)
	SV._prefetch_cap_override = cap

	# the fourth ship's read is let go of, and then a Harrow is sold
	for by in ["the map leaves the tree", "another page"]:
		for fails_now in [false, true]:
			reads.open.erase(picket)
			reads.asked.clear()
			reads.here.clear()
			_yard_run(["harrow", "harrow", "h_picket"])
			var map := _map(0, true, Windowed)
			map.sync()
			await _settle(map)
			await _frames(2)
			_check(SV.is_prefetch_pending(picket) and map._token_ships.size() == 3, "E the fourth ship's file is on its way")
			if by == "another page":
				SV.retire_prefetched_scenes([picket])
			else:
				ui.root.remove_child(map)
			if fails_now:
				errors.broken = true
				reads.broken[picket] = true
			reads.release([picket])
			_check(await _reads_over([picket]) and ResourceLoader.load_threaded_get_status(picket) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "E %s: its read is let go of and %s" % [by, "fails" if fails_now else "lands"])
			if by != "another page":
				ui.root.add_child(map)
			reads.open.erase(picket)   # so the next worker is still at it when the marker is made
			_sell_best_escort()
			map.sync()
			_check(map._token_ships.size() == 2 and not reads.here.has(picket), "E the sale reads nothing on the main thread")
			reads.release([picket])
			if fails_now:
				_check(await _until(func(): return map._late_files.get(picket, false)), "E a worker tries the file and fails too")
				map.sync()
				await _frames(3)
				_check(map._token_ships.size() == 2 and reads.asked[picket] == 2 and not reads.here.has(picket), "E the marker stays at two ships, and nobody tries again")
			else:
				_check(await _until(func(): return map._token_ships.size() == 3) and _drawn(map, picket) == 1 and reads.asked[picket] == 2 and not reads.here.has(picket), "E a worker reads it once more and the marker takes it in")
			reads.broken.clear()
			errors.broken = false
			await _drop(map)

	# the fourth ship's read fails and nobody has looked at it when the next build begins
	reads.open.erase(picket)
	reads.asked.clear()
	reads.here.clear()
	_yard_run(["harrow", "harrow", "h_picket"])
	var unseen := _map(0, true, Windowed)
	unseen.sync()
	await _settle(unseen)
	errors.broken = true
	reads.broken[picket] = true
	reads.release([picket])
	_check(await _until(func(): return ResourceLoader.load_threaded_get_status(picket) == ResourceLoader.THREAD_LOAD_FAILED) and unseen._late_files.is_empty(), "E the fourth ship's read fails unseen")
	reads.broken.clear()
	errors.broken = false
	unseen._sig = ""
	unseen.sync()
	await _settle(unseen)
	_check(await _reads_over([picket]) and unseen._late_files.is_empty() and reads.asked[picket] == 2, "E the next build lets go of it and has the file read again")
	_sell_best_escort()
	unseen.sync()
	_check(unseen._token_ships.size() == 3 and _drawn(unseen, picket) == 1 and reads.here.is_empty(), "E a Harrow sold: the fourth ship is on the marker at once")
	await _drop(unseen)

	# another page takes a finished read away, and the one that replaces it has failed before the build can look
	reads.open.erase(picket)
	reads.asked.clear()
	_yard_run(["harrow", "h_picket"])
	var hasty := _map(0, true, Hasty)
	others = _rest_in_memory(reads, picket)
	reads.here.clear()
	hasty.sync()
	_check(await _until(func(): return hasty._building and reads.asked.get(picket) == 1), "E a build waits for the picket")
	reads.release([picket])
	while SV.is_prefetch_pending(picket):   # no frame goes by, so the build does not see it land
		OS.delay_msec(1)
	SV.retire_prefetched_scenes([picket])
	errors.broken = true
	reads.broken[picket] = true
	_check(ResourceLoader.load_threaded_get_status(picket) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and not ResourceLoader.has_cached(picket), "E another page takes the file away")
	await _settle(hasty)
	_check(reads.asked[picket] == 2 and reads.here.is_empty() and hasty._late_files == {picket: true} and hasty._token_ships.size() == 2, "E the replacement fails at once: the build does without, no main thread read %s" % str(reads.here))
	reads.broken.clear()
	errors.broken = false
	others.clear()
	await _drop(hasty)
	done.append("E")


# ---------------------------------------------------------------- X: a model file whose read fails
func _broken_reads(reads: HeldReads, file: Callable) -> void:
	_full_sector()
	var theirs: String = c.RUN["map"]["fac"]
	var flagship: String = file.call("sunward", "Cruiser")
	var patrol: String = file.call(theirs, "Frigate")
	var wreck: String = file.call("meridian", "Battleship")
	var bad := [flagship, patrol, wreck]
	reads.release(reads.scenes.keys())
	reads.on_main.clear()
	reads.asked.clear()
	for path in bad:
		reads.broken[path] = true
	errors.broken = true
	errors.failed = 0
	var tried := func(times: int) -> bool: return bad.all(func(p): return reads.asked.get(p) == times)
	var let_go := func() -> bool: return bad.all(func(p): return ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and not SV.has_prefetched_scene(p) and not SV.has_retired_load(p))

	var map := _map(0, true, Windowed)
	map.sync()
	await _settle(map)
	await _frames(2)
	var lost: Array = map._late_files.keys()
	_check(bad.all(lost.has) and lost.size() == 3 and tried.call(1) and errors.failed >= 3, "X the reads of the flagship, the patrol and a wreck fail on their workers %s" % str(lost))
	_check(not map.loading and _covers(map) == 0 and map._nodes.size() == _stops() and reads.on_main.is_empty() and let_go.call(),
		"X the sector is ready without them, no file is tried again on the main thread %s and no failed read is left over" % str(reads.on_main))
	var prism := func() -> bool: return map.token.get_children().any(func(x): return x is MeshInstance3D and x.mesh is PrismMesh)
	_check(prism.call() and bad.all(func(p): return _drawn(map, p) == 0) and map._patrols.size() > 0, "X stand-ins take their places")
	map._token_sig = ""   # as after a sale, and every fight as after a rise in danger
	var fights: Array = map._nodes.keys().filter(func(id): return map._nodes[id]["obj"].has_node("EnemyFleet"))
	var old := {}
	for id in fights:
		old[id] = map._nodes[id]["obj"]
		old[id].get_node("EnemyFleet").set_meta("danger_level", -1)
	map.sync()
	await _frames(3)
	_check(fights.size() > 2 and fights.all(func(id): return map._nodes[id]["obj"] != old[id]) and prism.call() and reads.on_main.is_empty(), "X the live map makes its marker and %d fights again without a second try" % fights.size())
	map._build(map._sig)
	_check(prism.call() and map._late_files.is_empty() and reads.on_main.is_empty() and tried.call(1), "X nor does a direct _build")
	var again: bool = await _until(func(): return [flagship, patrol].all(func(p): return map._late_files.get(p, false)))
	await _frames(3)
	_check(again and reads.asked[flagship] == 2 and reads.asked[patrol] == 2 and reads.asked[wreck] == 1 and reads.on_main.is_empty(), "X that build forgot what failed, so a worker tries the ships once more, and only once")

	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	map.sync()   # the next build, the files still broken
	await _settle(map)
	_check(map._late_files.size() == 3 and reads.asked[flagship] == 3 and reads.asked[patrol] == 3 and reads.asked[wreck] == 2 and reads.on_main.is_empty() and let_go.call(), "X the next build asks the workers once more, and only them")
	# a headless map reads its files on the main thread: it finds a broken one there once, and the stops do not try it again
	reads.here.clear()
	var plain := _map(0, true)
	plain.sync()
	await _settle(plain)
	_check(bad.all(func(p): return reads.here.get(p) == 1) and plain._late_files.size() == 3 and plain._nodes.size() == _stops(), "X a map without workers tries each broken file once %s" % str(reads.here))
	await _drop(plain)
	ui.map3d = map
	reads.on_main.clear()
	reads.broken.clear()
	errors.broken = false
	ui.map_quality = detail
	map.sync()
	await _settle(map)
	await _frames(2)
	var got := _shown_shot(map)
	var whole := await _whole_shot(true)
	ui.map3d = map
	_check(map._late_files.is_empty() and _drawn(map, flagship) >= 2 and reads.on_main.is_empty() and got == whole,
		"X the files are good again: the next build has every real model %s" % first_change(whole, got))
	await _drop(map)
	done.append("X")


# ---------------------------------------------------------------- I: the title screen's ship, read past the cache
func _title_ship(reads: HeldReads) -> void:
	reads.release(reads.scenes.keys())
	var harrow: String = SV.hull_path({"fac": "sunward", "cls": "Frigate"})
	for left in [true, false]:   # the title is gone before its read ends, or still there and waiting for the same read
		var how := "I %s" % ("after the title left" if left else "beside the title")
		_new_run(4, 2, "world")
		var rest := _rest_in_memory(reads, harrow)
		reads.open.erase(harrow)
		reads.asked.clear()
		reads.here.clear()
		var title := Title.new()
		root.add_child(title)
		title._load_title_kit(harrow, title._build_gen)
		_check(await _until(func(): return reads.asked.has(harrow)) and not rest.has(null), how + ": a worker is on the Harrow for the title")
		if left:
			title.queue_free()
			await _frames(2)
			_check(SV.has_retired_load(harrow), how + ": its read is left over")
		var map := _map(0, true, Windowed)
		map.sync()
		_check(await _until(func(): return map._prefetched_fleet_scenes.has(harrow)) and map._nodes.is_empty() and not ResourceLoader.has_cached(harrow),
			how + ": the map takes that read over")
		reads.release([harrow])
		await _settle(map)
		await _frames(2)
		_check(reads.here.is_empty() and reads.asked == {harrow: 2}, how + ": the main thread reads no model, a worker reads the Harrow once more, into the cache: %s %s" % [str(reads.here), str(reads.asked)])
		_check(map._late_files.is_empty() and _waits(map) == 0 and _drawn(map, harrow) > 0, how + ": the fleet arrives with its %d Harrows" % _drawn(map, harrow))
		var got := _shown_shot(map)
		var whole := await _whole_shot(true)
		ui.map3d = map
		_check(got == whole, how + ": the sector is the same as ever %s" % first_change(whole, got))
		if not left:
			title.queue_free()
		await _drop(map)
		await _reads_over([harrow])

	# the map holds the Harrow, and another page begins an uncached read of it before the fleet is made: a load() would wait for that
	reads.release(reads.scenes.keys())
	var map := _map(0, true, Windowed)
	map.sync()
	_check(await _until(func(): return not map._nodes.is_empty()) and map._file_reads.has(harrow), "I the map has read the Harrow and builds its stops")
	reads.open.erase(harrow)
	ResourceLoader.load_threaded_request(harrow, "PackedScene", false, ResourceLoader.CACHE_MODE_IGNORE)
	SV.retire_build([harrow], [])
	await _settle(map)
	_check(_drawn(map, harrow) == 0 and SV.has_retired_load(harrow) and reads.here.is_empty(), "I a second read of a file the map holds: it goes on without that ship")
	reads.release([harrow])
	_check(await _until(func(): return _waits(map) == 0) and _drawn(map, harrow) > 0 and reads.here.is_empty(), "I and takes the ship in when that read is over %s" % str(reads.here))
	await _drop(map)
	await _reads_over([harrow])
	done.append("I")


# ---------------------------------------------------------------- K: the wrecks' loose pieces and the frontier's rocks
func _scraps(map: Control, fac: String) -> int:   # batches on the map made from this fleet's loose pieces
	var meshes: Array = LIVING._faction_wreck_cache.get(fac, []).map(func(piece): return piece["mesh"])
	return map.region_scenery.find_children("*", "MultiMeshInstance3D", true, false).filter(func(x): return meshes.has(x.multimesh.mesh)).size()


func _next_whole(map: Control, reads: HeldReads, what: String) -> void:   # the late file is here: the next build has it all
	map._sig = ""
	map.sync()
	await _settle(map)
	await _frames(2)
	_check(reads.here.is_empty() and map._late_files.is_empty(), what + ": the next build reads the rest on workers %s" % str(reads.here))
	var got := _shown_shot(map)
	_forget_parts()
	var whole := await _whole_shot(true)
	ui.map3d = map
	_check(got == whole, what + ": and is whole %s" % first_change(whole, got))
	_forget_parts()
	reads.here.clear()   # what the sector to compare with read, in one go and without workers


func _cold_parts(reads: HeldReads) -> void:
	reads.release(reads.scenes.keys())
	_new_run(11, 1, "boneyard")
	_forget_parts()
	reads.asked.clear()
	reads.here.clear()
	var map := _map(0, true, Windowed)
	map.sync()
	await _settle(map)
	var fleets: Array = LIVING._faction_wreck_cache.keys()
	var pieces: Array = fleets.map(LIVING.faction_wreck_paths).reduce(func(all, some): return all + some, [])
	_check(fleets.size() == 4 and pieces.all(func(p): return reads.asked.get(p) == 1) and reads.here.is_empty(),
		"K a cold boneyard: workers read %d wreck pieces of %d fleets, the main thread no model %s" % [pieces.size(), fleets.size(), str(reads.here)])
	_check(fleets.all(func(fac): return _scraps(map, fac) > 0), "K each of those fleets has its loose pieces")
	reads.asked.clear()
	await _next_whole(map, reads, "K a boneyard seen before")
	_check(not pieces.any(func(p): return reads.asked.has(p)), "K and its pieces are read once a game")

	# one shared plate is stuck, and the rest of its fleet's pieces are here
	var fleet: String = fleets[1]
	var plate: String = LIVING.faction_wreck_paths(fleet)[0]
	var rest := _rest_in_memory(reads, plate)
	reads.here.clear()
	reads.open.erase(plate)
	map._sig = ""
	map.sync()
	await _settle(map)
	_check(reads.here.is_empty() and map._late_files.keys() == [plate] and rest.size() > 30, "K a stuck %s: the boneyard goes on, and nothing waits for it %s" % [plate.get_file(), str(reads.here)])
	_check(not LIVING._faction_wreck_cache.has(fleet) and _scraps(map, fleet) == 0 and fleets.all(func(fac): return fac == fleet or _scraps(map, fac) > 0),
		"K that fleet's wrecks go without loose pieces, never with some of them, and the others have theirs")
	map._build(map._sector_sig())
	_check(reads.here.is_empty() and not LIVING._faction_wreck_cache.has(fleet), "K a direct _build does not wait for it either %s" % str(reads.here))
	reads.release([plate])
	await _reads_over([plate])
	await _next_whole(map, reads, "K once the plate is here")
	await _drop(map)

	_new_run(11, 2, "frontier")
	_forget_parts()
	rest.clear()
	reads.asked.clear()
	reads.here.clear()
	map = _map(0, true, Windowed)
	map.sync()
	await _settle(map)
	var rocks: Array = reads.asked.keys().filter(func(p): return p.begins_with(ROCKS))
	_check(rocks.size() == 13 and reads.here.is_empty() and WR.fallbacks.is_empty(), "K a cold frontier: workers read %d rocks, the main thread no model %s" % [rocks.size(), str(reads.here)])
	reads.asked.clear()
	await _next_whole(map, reads, "K a frontier seen before")
	_check(not rocks.any(func(p): return reads.asked.has(p)), "K and its rocks are read once a game")
	var full: int = map.region_scenery.find_children("*", "MultiMeshInstance3D", true, false).size()
	reads.broken[rocks[3]] = true
	errors.broken = true
	map._sig = ""
	map.sync()
	await _settle(map)
	errors.broken = false
	_check(reads.here.is_empty() and map._late_files.keys() == [rocks[3]] and WR._meshes.is_empty() and WR.fallbacks.is_empty()
		and map.region_scenery.find_children("*", "MultiMeshInstance3D", true, false).size() < full, "K a rock that cannot be read: the frontier keeps clear of rocks, and nobody tries it here %s" % str(reads.here))
	reads.broken.clear()
	await _next_whole(map, reads, "K once the rock can be read")
	await _drop(map)

	# the wrecks' hulls are in memory and their pieces are not: each place that dresses a wreck must see that for itself
	var hulls: Array = reads.scenes.keys().filter(func(p): return p.ends_with(".tscn")).map(func(p): return load(p))
	for region in ["boneyard", "frontier", "deep"]:
		_new_run(11, 2, region)
		map = _map(-1, false, Windowed)
		map.intel = Map3D.Intel.new(c)
		reads.here.clear()
		map._build(map._sector_sig())
		var wrecks: int = map.region_scenery.find_children("*", "Node3D", true, false).filter(func(x): return x.get_script() == SV).size()
		_check(wrecks > 0 and hulls.size() > 10 and reads.here.is_empty() and LIVING._faction_wreck_cache.is_empty() and WR._meshes.is_empty(),
			"K a direct _build, %s: %d wrecks and none of their pieces, no model read here %s" % [region, wrecks, str(reads.here)])
		await _drop(map)
	done.append("K")


# ---------------------------------------------------------------- A: the build asks for no file that it did not read first
func _listed(reads: HeldReads) -> void:
	reads.release(reads.scenes.keys())
	var rest := _rest_in_memory(reads, "")
	reads.here.clear()
	var asked := 0
	var off: Array[String] = []
	for sector in [1, 2, 3]:
		for region in REGIONS:
			_new_run(20 + sector, sector, region)
			_forget_parts()
			var map := _map(-1, false, Ledger)
			map.sync()
			await _settle(map)
			asked += map.asked.size()
			for path in map.asked:
				if not map.listed.has(path):
					off.append("sector %d %s: %s" % [sector, region, path])
			if _waits(map) > 0 or not map._late_files.is_empty():
				off.append("sector %d %s is not whole" % [sector, region])
			await _drop(map)
	_check(rest.size() > 20 and asked > 60 and off.is_empty() and reads.here.is_empty(), "A 15 sectors ask for %d files, each on the list the build reads first %s" % [asked, str(off.slice(0, 3))])
	done.append("A")


# ---------------------------------------------------------------- Z: anything, in any order
# Sales, new ships, other runs, leaving, other pages, direct builds, slow and failed reads, dealt by a seed. The main thread
# never reads a model, and the next build is whole whatever came before it.
func _any_order(reads: HeldReads, seeds := 6, steps := 14, first := 4615) -> void:
	var files: Array = reads.scenes.keys()
	var kinds: Array = c.HULLS.keys().filter(func(tpl): return files.any(func(p): return p == SV.hull_path({"fac": c.factionOfTpl(tpl), "cls": c.HULLS[tpl].get("cls", "Frigate")})))
	var bad: Array[String] = []
	var dealt := {}
	errors.broken = true
	for deal in seeds:
		var rng := RandomNumberGenerator.new()
		rng.seed = first + deal
		reads.release(files)
		_new_run(rng.randi_range(1, 60), 2, REGIONS[rng.randi() % REGIONS.size()])
		var spares: Array = c.RUN["fleet"].duplicate(true)
		var map := _map(0, true, Windowed)
		reads.here.clear()
		map.sync()
		var trail: Array[String] = []
		for step in steps:
			var some: Array = files.filter(func(_p): return rng.randf() < 0.3)
			var hulls: Array = some.filter(func(p): return p.contains("held_"))   # the engine would read a broken .glb itself, on a worker
			var what: String = ["sell", "buy", "run", "leave", "page", "take", "hold", "land", "break", "direct", "detail", "danger", "wait", "title", "cold"][rng.randi() % 15]
			trail.append(what)
			dealt[what] = true
			match what:
				"sell":
					if c.RUN["fleet"].size() > 1:
						c.RUN["fleet"].pop_back()
				"buy":
					var ship: Dictionary = spares.back().duplicate(true)
					ship.merge({"uid": "deal%d" % step, "tpl": kinds[rng.randi() % kinds.size()]}, true)
					c.RUN["fleet"].insert(1, ship)
				"run":
					_new_run(rng.randi_range(1, 60), 2, REGIONS[rng.randi() % REGIONS.size()])
				"leave":
					ui.root.remove_child(map)
					await _frames(rng.randi() % 3)
					ui.root.add_child(map)
				"page":
					SV.retire_prefetched_scenes(some if not some.is_empty() else [files[0]])
				"take":
					for path in some:
						if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_LOADED:
							SV.collect_prefetched(path)
				"hold":
					reads.lock.lock()
					for path in some:
						reads.open.erase(path)
					reads.lock.unlock()
				"land":
					reads.release(files)
				"break":
					reads.lock.lock()
					reads.broken.clear()
					for path in hulls:
						reads.broken[path] = true
					reads.lock.unlock()
				"direct":
					if map.is_inside_tree():
						map._build(map._sector_sig())
				"detail":
					ui.map_quality = "low" if ui.map_quality != "low" else "high"
				"danger":
					for d in map._nodes.values():
						if d["obj"].has_node("EnemyFleet"):
							d["obj"].get_node("EnemyFleet").set_meta("danger_level", -1)
				"title":   # its read past the cache, left over
					for path in some:
						if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
							ResourceLoader.load_threaded_request(path, "PackedScene", false, ResourceLoader.CACHE_MODE_IGNORE)
							SV.retire_build([path], [])
				"cold":
					_forget_parts()
			if what != "wait" and rng.randf() < 0.8:
				map.sync()
			await _frames(rng.randi() % 4)
			if not reads.here.is_empty():
				bad.append("deal %d %s: read here %s" % [deal, str(trail), str(reads.here.keys())])
				reads.here.clear()
		reads.lock.lock()
		reads.broken.clear()
		reads.lock.unlock()
		reads.release(files)
		await _settle(map)
		await _frames(3)
		map._sig = ""
		map.sync()
		await _settle(map)
		await _frames(2)
		if not reads.here.is_empty() or not map._late_files.is_empty() or _waits(map) > 0 or map._jump_gate == null or not _quiet_parts(map):
			bad.append("deal %d %s ends with read here %s, late %s" % [deal, str(trail), str(reads.here.keys()), str(map._late_files)])
		var got := _shown_shot(map)
		var whole := await _whole_shot(true)
		ui.map3d = map
		if got != whole:
			bad.append("deal %d %s: %s" % [deal, str(trail), first_change(whole, got)])
		await _drop(map)
		await _reads_over(files)
	errors.broken = false
	_check(bad.is_empty() and dealt.size() == 15, "Z %d deals of %d steps, %d kinds: no model read on the main thread, every map ends whole %s" % [seeds, steps, dealt.size(), str(bad.slice(0, 2))])
	done.append("Z")


# ---------------------------------------------------------------- B: battle suspension and backdrop-safe lazy rebind
func _battle_suspend(reads: HeldReads) -> void:
	reads.release(reads.scenes.keys())
	_new_run(11, 1, "boneyard")
	var base := _loose()
	var map := _map(1000000, true, Windowed)
	# 1) Release BEFORE first load (Continue into a saved battle before map ever rendered).
	map.release_for_battle()
	var pre_ok: bool = map.released_for_battle() and map.root3 == null and (map._suspended as Dictionary).is_empty() and not map.loading
	_check(pre_ok, "B release before first load drops viewport with empty suspended snapshot")
	map.restore_after_battle()
	map.backdrop = true
	map.sync()
	await _frames(2)
	_check(not map.loading and _covers(map) == 0 and map.root3 == null,
		"B backdrop sync after saved-battle resume raises no loading cover even without snapshot")
	map.backdrop = false
	map.sync()
	await _settle(map)
	await _frames(2)
	var want_default := _shown_shot(map)
	map._uz_t = 0.78
	map._pan_t = Vector3(5.0, 0.0, -3.0)
	await _frames(2)
	var want := _shown_shot(map)
	var had_wrecks: bool = not map._wreck_assets.is_empty()
	# 2) Release AFTER first load: suspend 4K hulls/wrecks, defer backdrop, restore camera on map return.
	map.release_for_battle()
	_check(map.root3 == null and map._wreck_assets.is_empty() and map._nodes.is_empty()
		and map.vp.size == Vector2i(2, 2) and map.released_for_battle() and not map.loading,
		"B release_for_battle suspends Boneyard hulls, wrecks and viewport (had_wrecks=%s)" % str(had_wrecks))
	map.restore_after_battle()
	var want_msaa: Viewport.MSAA = Viewport.MSAA_4X if str(map._effective_quality()) != "low" else Viewport.MSAA_2X
	_check(map.vpc.stretch and map.vp.msaa_3d == want_msaa and map.root3 == null and not map.released_for_battle(),
		"B restore_after_battle restores viewport without eager sector rebuild")
	map.backdrop = true
	map.sync()
	await _frames(2)
	_check(not map.loading and _covers(map) == 0 and map.root3 == null,
		"B backdrop sync behind Victory Rewards raises no loading cover")
	reads.here.clear()
	map.backdrop = false
	map.sync()
	await _settle(map)
	await _frames(2)
	var got := _shown_shot(map)
	_check(got == want, "B map return rebuilds bit-identical Boneyard %s" % first_change(want, got))
	_check(reads.here.is_empty(), "B map return reads zero models on main thread %s" % str(reads.here.keys()))
	_check(is_equal_approx(float(map._uz_t), 0.78) and (map._pan_t as Vector3).is_equal_approx(Vector3(5.0, 0.0, -3.0)),
		"B map return preserves pre-battle camera zoom/pan (uz=%.2f pan=%s)" % [float(map._uz_t), str(map._pan_t)])
	await _drop(map)
	# 3) Release DURING first load (seeded across cover-wait and mid-build slices).
	var rng := RandomNumberGenerator.new()
	rng.seed = 5093
	var mid_bad: Array[String] = []
	for cut_frames: int in [1, 3]:
		var m_mid := _map(0, true, Windowed)
		m_mid.sync()
		await _frames(cut_frames)
		m_mid.release_for_battle()
		if rng.randf() < 0.5:
			m_mid.sync()
		await _frames(1)
		if m_mid.loading or m_mid._building or m_mid.root3 != null or _covers(m_mid) != 0 or not m_mid.released_for_battle():
			mid_bad.append("frame %d release not clean" % cut_frames)
		m_mid.slice_us = 1000000
		m_mid.restore_after_battle()
		m_mid.backdrop = true
		for _sync_i in (1 + rng.randi() % 2):
			m_mid.sync()
		await _frames(2)
		if m_mid.loading or _covers(m_mid) != 0 or m_mid.root3 != null:
			mid_bad.append("frame %d backdrop raised cover" % cut_frames)
		m_mid.backdrop = false
		m_mid.sync()
		await _settle(m_mid)
		await _frames(2)
		var mid_got := _shown_shot(m_mid)
		if mid_got != want_default:
			mid_bad.append("frame %d rebuild diff: %s" % [cut_frames, first_change(want_default, mid_got)])
		await _drop(m_mid)
	_check(mid_bad.is_empty(), "B release during first load (frames 1, 3) cancels cleanly and rebuilds whole %s" % str(mid_bad))
	await _reads_over(reads.scenes.keys())
	_check(_loose() == base, "B battle suspend/resume leaves zero orphan nodes (%d)" % (_loose() - base))
	done.append("B")


# ---------------------------------------------------------------- D: out of the tree under the cover
# Takes the map out of the tree `frames` frames after its load began. `first`: before the load itself wakes in that frame.
func _leave(map: Control, frames: int, first: bool) -> void:
	if first and frames > 0:
		var left := [frames]
		var go := func() -> void:
			left[0] -= 1
			if left[0] == 0:
				ui.root.remove_child(map)
		process_frame.connect(go)
		map.sync()
		await _until(func(): return left[0] <= 0)
		process_frame.disconnect(go)
		return
	map.sync()
	await _frames(frames)
	ui.root.remove_child(map)


func _gone(map: Control) -> bool:
	return not map.loading and not map._building and map.root3 == null and _covers(map) == 0


func _detached() -> void:
	_new_run(7, 2, "world")
	var want := await _whole_shot()
	var before := errors.lines.size()
	var base := _loose()
	for slice_us in [-1, 0]:
		for frames in [0, 1, 2, 3]:   # at once, in the first and the second wait for the cover's paint, and in the build or the wait for the sky
			for first in [false, true]:
				for away in [0, 3]:
					var map := _map(slice_us, false, SkyWait)
					map.hold = true
					await _leave(map, frames, first)
					var clean := _gone(map)
					await _frames(away)
					clean = clean and _gone(map)
					map.hold = false
					ui.root.add_child(map)
					await _frames(1)
					var again: bool = map.loading and _covers(map) == 1
					await _settle(map)
					var at := "slices %d, frame %d%s, away for %d" % [slice_us, frames, " before the load wakes" if first else "", away]
					if not clean or not again or not _gone_well(map, want):
						_check(false, "D %s: left clean %s, loads again %s, ends %s" % [at, clean, again, first_change(want, shot(map)) if map.root3 != null else "empty"])
					await _drop(map)
	_check(errors.lines.size() == before and _loose() == base, "D 32 maps taken out of the tree at the start of their load come back whole, no error, no orphan (%d) %s" % [_loose() - base, str(errors.lines.slice(before, before + 2))])

	# the wait for the sky, with a Jump queued and the map out and in twice before it can load
	for first in [false, true]:
		_new_run(5)
		var map := _map(0, true, SkyWait)
		map.hold = true
		map.sync()
		_check(await _until(func(): return map.sector_world != null and not map._building and map.loading) and map.sector_world.pending_bakes == 1, "D the sector is built and waits for its sky")
		var jump := _confirm()
		await _frames(2)   # the page gives the map the keyboard a frame later
		var out := func() -> void: ui.root.remove_child(map)
		if first:
			await process_frame   # the sky asks for each next frame anew, so this one is ahead of it
			process_frame.connect(out, CONNECT_ONE_SHOT)
			await _frames(1)
		else:
			out.call()
		_check(_gone(map) and map._queued_jump, "D taken out there it leaves no cover and no sector")
		await _frames(3)
		map.hold = false
		ui.root.add_child(map)
		ui.root.remove_child(map)
		await _frames(2)
		_check(_gone(map) and c.RUN.get("pos") == null, "D out again before it could load, it loads nothing")
		ui.root.add_child(map)
		await _frames(1)
		_check(map.loading and _covers(map) == 1, "D back in the tree it loads under one cover")
		await _settle(map)
		await _frames(5)
		_check(_covers(map) == 0 and c.RUN.get("pos") == jump and not map._queued_jump, "D the cover goes and the queued Jump flies to %s" % jump)
		await _drop(map)

	# a direct _build while the load waits for the sky: the sky it waited for is gone
	_new_run(7, 2, "world")
	var other := _map(0, false, SkyWait)
	other.hold = true
	other.sync()
	_check(await _until(func(): return other.sector_world != null and not other._building and other.loading), "D another sector waits for its sky")
	var sky: Node = other.sector_world
	other.hold = false
	other._build(other._sig)
	_check(other.loading and other.sector_world != sky, "D a direct _build puts another sky in its place")
	_check(await _until(func(): return not other.loading) and _gone_well(other, want), "D the load goes on with that one and the cover goes")
	await _drop(other)

	# asked for while it is out of the tree, and freed there
	_new_run(7, 2, "world")
	var parked := _map(0)
	ui.root.remove_child(parked)
	parked.sync()
	_check(_gone(parked), "D a map out of the tree puts up no cover")
	ui.root.add_child(parked)
	await _frames(1)
	await _settle(parked)
	_check(_gone_well(parked, want), "D it loads when it is back")
	await _drop(parked)
	var lost := _map(0)
	lost.sync()
	await _frames(1)
	ui.root.remove_child(lost)
	ui.map3d = null
	lost.free()
	await _frames(3)
	_check(errors.lines.size() == before and _loose() == base, "D no error and no orphan (%d) %s" % [_loose() - base, str(errors.lines.slice(before, before + 2))])
	done.append("D")


func _gone_well(map: Control, want: Array[String]) -> bool:   # loaded, whole and uncovered
	var roots: int = map.vp.get_children().filter(func(x): return x.get_class() == "Node3D" and not x.is_queued_for_deletion()).size()
	return not map.loading and not map._building and _covers(map) == 0 and roots == 1 and shot(map) == want


# ---------------------------------------------------------------- F: freed half way
func _free() -> void:
	for region in REGIONS:
		_new_run(11, 2, region)
		var depth := 1
		var tries := 0
		var loose: Array[String] = []
		var before := errors.lines.size()
		while true:
			var base := _orphans()
			var map := _map(0)
			if not await _into(map, depth):
				await _drop(map)
				break
			tries += 1
			ui.map3d = null
			match tries % 3:
				0: map.free()
				1: map.queue_free()
				2:   # taken out of the tree first, as a page swap would
					ui.root.remove_child(map)
					await _frames(2)
					if map._building or map.loading:
						loose.append("frame %d: still loading out of the tree" % depth)
					map.free()
			await _frames(3)
			if _orphans() != base:
				loose.append("frame %d: %d orphans" % [depth, _orphans() - base])
			depth += 9
		_check(tries >= 4 and loose.is_empty(), "F %s: freed at %d depths, no orphan %s" % [region, tries, str(loose.slice(0, 3))])
		_check(errors.lines.size() == before, "F %s: no error from a freed map %s" % [region, str(errors.lines.slice(before, before + 2))])
	done.append("F")
