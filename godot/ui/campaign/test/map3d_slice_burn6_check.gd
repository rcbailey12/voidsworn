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
const SECTIONS := ["W", "P", "H", "R", "L", "J", "C", "S", "T", "F"]


class Errors extends Logger:   # every engine or script error, not only SCRIPT ERROR (check_guard.gd stops on those)
	var lock := Mutex.new()
	var lines: Array[String] = []

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING or (code + rationale).contains("placeholder hull"):
			return   # a checkout holds no built hulls, so ship_view.gd says so for every ship
		lock.lock()
		lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])
		lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


class Windowed extends Map3D:   # asks for the fleet's files as a map in a window does; a headless one never does (issue 4485)
	func _prefetch_fleet_scenes(C) -> void:
		_prefetched_fleet_scenes.append_array(SV.prefetch_ship_scenes(_fleet_files(C)))


class HeldReads extends ResourceFormatLoader:   # the chosen files stay on their worker until the check opens them
	const LIMIT_MS := 40000   # then a read lands by itself, so a build that waits for it fails the check and does not hang it
	var lock := Mutex.new()
	var scenes := {}   # path -> the scene its read ends with
	var open := {}     # path -> true: its read may land
	var on_main: Array[String] = []   # asked for on the main thread while held

	func _recognize_path(path: String, _type: StringName) -> bool:
		return scenes.has(path)

	func _handles_type(type: StringName) -> bool:
		return type == &"PackedScene"

	func _get_resource_type(_path: String) -> String:
		return "PackedScene"

	func _exists(path: String) -> bool:
		return scenes.has(path)

	func _load(path: String, _original: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		var until := Time.get_ticks_msec() + LIMIT_MS
		while not is_open(path) and Time.get_ticks_msec() < until:
			if OS.get_thread_caller_id() == OS.get_main_thread_id():
				lock.lock()
				on_main.append(path)
				lock.unlock()
				break
			OS.delay_msec(5)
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
	var out := shot(map)
	await _drop(map)
	return out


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
		var got := shot(map)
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


func _reads_over(paths: Array) -> bool:
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until:
		if SV.retired_build_count() == 0 and not paths.any(func(p): return SV.is_prefetch_pending(p)):
			return true
		await process_frame
	return false


func _drawn(map: Control, path: String) -> int:   # ships on the map made from this file
	return map.root3.find_children("*", "Node3D", true, false).filter(func(x): return x.get_script() == SV and x.hull_res == path).size()


func _stop_of(map: Control, type: String) -> Node3D:
	for id in map._nodes:
		if map._nodes[id]["n"]["type"] == type:
			return map._nodes[id]["obj"]
	return null


func _has_stop(type: String) -> bool:
	return c.RUN["map"]["cols"].any(func(col): return col.any(func(n): return n["type"] == type))


func _stalled() -> void:
	for seed_value in range(1, 99):   # a sector with each stop that reads a file, a way out, and wrecks around it
		_new_run(seed_value, 2, "boneyard")
		if c.RUN["map"]["fac"] != "meridian" and ["event", "shipyard", "drydock"].all(_has_stop):
			break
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
	var spare: String = file.call("meridian", "Frigate")   # not on the sector's list: the wrecks try it once that Battleship is missing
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
	_check(await _reads_over(held) and held.all(func(p): return ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE),
		"S the late reads land and the reaper takes them all")
	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	map.sync()   # the next build
	await _settle(map)
	await _frames(2)
	var got := shot(map)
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
	map = _map(0, true)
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

	ResourceLoader.remove_resource_format_loader(reads)
	SV._prefetch_cap_override = -1
	SV._manifest = manifest
	Map3D.Props.Podium.clear_static()
	_check(errors.lines.size() == errs and _loose() == base, "S, T no error and no orphan (%d) %s" % [_loose() - base, str(errors.lines.slice(errs, errs + 2))])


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
	_ask(map, [cruiser])
	map.sync()
	await _settle(map)
	_check(map._late_files.keys() == [cruiser] and stuck.call(), "T a sector gives up on %s, its read still held" % cruiser.get_file())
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
	await _frames(3)
	var spots := await _hits(map)
	_check(map.map_live() and spots.size() >= _stops() and stuck.call(), "T the live map goes on, its stops under the pointer")

	reads.release([cruiser])
	_check(await _reads_over([cruiser]), "T the read lands and the reaper takes it")
	var detail: String = ui.map_quality
	ui.map_quality = "low" if detail != "low" else "high"
	map.sync()
	await _settle(map)
	await _frames(2)
	var got := shot(map)
	var whole := await _whole_shot(true)
	ui.map3d = map
	_check(_drawn(map, cruiser) > 0 and got == whole, "T the next build has the cruiser %s" % first_change(whole, got))
	ui.map_quality = detail
	await _drop(map)

	# arriving asks for the fleet's files. One that is on its way because of that is not late: a marker made again then has its ship
	_new_run(5)
	var destroyer: String = file.call("sunward", "Destroyer")
	reads.on_main.clear()
	var joins: Array = c.RUN["fleet"].filter(func(x): return c.HULLS[x["tpl"]]["cls"] == "Destroyer")
	c.RUN["fleet"] = c.RUN["fleet"].filter(func(x): return not joins.has(x))
	map = _map(0, true, Windowed)
	map.sync()
	await _settle(map)
	c.RUN["fleet"].append_array(joins)
	c.RUN["pos"] = map._avail()[0]
	map.sync()
	_check(joins.size() == 1 and _drawn(map, destroyer) == 1 and reads.on_main == [destroyer], "T a ship that joins on arrival is on the marker at once")
	await _frames(2)
	_check(not SV.is_prefetch_pending(destroyer) and map._fleet_files(c).has(destroyer), "T it is not read twice")
	await _drop(map)
	done.append("T")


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
