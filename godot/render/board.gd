extends Node3D

const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const FACTION_LOOK := preload("res://fx/faction_look.gd")
const FX_HULL := preload("res://fx/fx_hull.gd")
const SV := preload("res://render/ship_view.gd")   # issue 1434: retire_build collects a terrain load left running
const SKEEP := preload("res://render/shader_keep.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const Parked := preload("res://render/parked.gd")   # issue 4274: left for good, not just paused by an F9 note
# The hex board at the game's scale: pointy-top hexes of corner radius 10 (HEX_S), laid out as scene3d.js hexWorld does,
# with the world's z mirrored for Godot. One MultiMesh for the hex fills and one for the outlines (two draws for the
# whole board); overlays (move range, targets, hover, zones) only change instance colours.

const HT := preload("res://render/hull_table.gd")
const BL := preload("res://world/board_look.gd")   # the board look trial (today, A holo, B living, C cinematic + tactical)
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const A4P := preload("res://assets/ships/a4_props.gd")  # A4's painted station and derelicts (null when not built)
const TerrainScorch := preload("res://fx/terrain_scorch.gd")
const BattleLook := preload("res://render/look.gd")
const BV := preload("res://world/blocker_visuals.gd")
const PL := preload("res://world/world_planet.gd")   # issue 1765: the board planet's surfaces
const LS := preload("res://render/line_style.gd")   # issue 1374 (R362): the one line style (width, glow, fade, role colours)
const SHADER_CACHE := preload("res://render/shader_cache.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const HS := 10.0
var HW := HS * sqrt(3.0)
# The one scale table's board-side sizes (issue 710, R247; docs/playbooks/scale.md). All in world units, HEX_S = 10.
# issue 2471 (R490): the sizes live in render/hull_table.gd with the one size law; these names stay for the board's readers
const STATION_BIG_LEN := HT.STATION_BIG_LEN     # a cluster of 5 or more station hexes
const STATION_BIG_HEXES := HT.STATION_BIG_HEXES
static var HULK_SCALE: float = HT.hulk_length()   # a board wreck: the A4 hull scaled to this length (about 11)
const PLANET_R_DEFAULT := 3.0      # the map's planet radius in hexes when it names none
const PLANET_EDGE_K := 1.5         # planetEdge: R * 1.5 * HEX_S + HEX_S / 2

var api = null               # the rules API (godot/rules/battle_api.gd): read through view() and world_info()
var VW := {}                 # the view the board was built from
var WI := {}                 # world_info()
var planet_node: MeshInstance3D = null   # the board planet, when the map has one
var planet_pending := false              # issue 1765: its maps are still loading or baking
var planet_t0 := 0                       # issue 1765: when they started (one load deadline shared with the world)
var planet_ready_ms := -1                # when its maps arrived, from planet_t0 (-1: not yet)
var sun_dir := Vector3(0.4, 0.6, 0.7)   # toward the battle's key light (battle.gd sets it before build, then set_sun_dir)
# the board planet's look per battle, picked by the battle seed: 0 rock, 1 terran, 3 ice, 4 lava, 5 barren. Every colour
# lives in world_planet.gd BOARD_LOOKS, the one planet palette (issue 1765; the old map shader's copies are gone).
const PLANET_LOOKS := [0, 1, 3, 4, 5]
var ox := 0.0
var oz := 0.0
var cells: Array = []        # [{q, r}]
var index := {}              # "q,r" -> instance index
var fills: MultiMeshInstance3D
var rings: MultiMeshInstance3D
var cut_overlay_alpha := 1.0
var base_fill := {}          # "q,r" -> Color (terrain zone tints)
var overlay := {}            # "q,r" -> Color
var ring_over := {}          # "q,r" -> Color
var style_over := {}         # "q,r" -> 1 move hex, 2 hovered or planned move hex (F1: drawn with a lit edge, never a terrain look)
var danger_over := {}        # "q,r" -> 1, 2 or 3: how many enemies can reach the hex next turn (#271 hatching; 3 means 3 or more)
var hover_key := ""
var blocker_visuals: Node3D
var blocker_highlights: Node3D
var props: Node3D
var _station_pending: Array[Node3D] = []
var _station_warm := STAGE_IN.new()
var rock_meshes: Array = []
var wrecks := {}             # issue 1236: unit id -> "q,r" of each wreck the rules laid down during this battle
var wreck_hulls := {}        # issue 1236: unit id -> true where the board laid the burnt hulk (the death left no pieces)
var _wreck_bit_batches := {}   # issue 4107: "mesh_id|mat_id|faction|shadow" -> {"mmi": MultiMeshInstance3D, "xfs": Array[Transform3D], "dirty": bool, "shadow": bool}
var _defer_wreck_bits := false
var _cold_scraps := {}   # issue 4529: "mesh_id|faction" -> [kit mesh, its cooled copy]. Kept between battles, like the kit itself
var _warm_hulks: Dictionary[String, Node3D] = {}  # one drawn, unplaced fallback per eligible hull code
var stage_hulk_stock := false
const STAGE_HULK_LIMIT := 12
var _hulk_stock := {}   # Asset fingerprint -> imported scene, immutable burnt materials and first-draw status.
# Issue 4325: cutting a hole's derelict is the longest single step of a first battle's load (0.5 to 1.3 s a hull). It runs
# on a worker while the other terrain files load (_pump_hole_cuts), through the same source, cutter and cache as
# blocker_visuals' own cut, so that build finds the same pieces in the cutter's cache.
const HOLE_CUT_WAIT_MS := 15000
static var _hole_cut_done := {}          # not GPU: hull codes cut this session; a repeat takes the cutter's cached pieces
var _hole_todo := {}                     # hull code -> its file, not cut yet
var _hole_cuts: Array[Dictionary] = []   # {"code", "task", "source", "abort"} until _drop_hole_cuts
var _wreck_loads := []                   # the burnt hulls warm_wreck_hulks draws, loading while the fleet is built
var built := 0               # moves on at each build() and each retire_in_flight() (a late step knows its battle is gone)
var props_world := false     # G4 world draws the rocks, debris and nebula; the board keeps hulks, stations and the planet
var title_backdrop := false   # issue 1434: set by the battle for the title menu's backdrop (see _planet)

# The board plane passes through the lower half of tall hulls. Depth-test alone
# cannot protect those pixels, so mask opaque ship/terrain surfaces near the board.
const HULL_MASK := """
uniform sampler2D board_depth : hint_depth_texture, filter_nearest, repeat_disable;
void under_hulls(vec2 screen_uv, mat4 inv_projection, mat4 inv_view) {
	float z = texture(board_depth, screen_uv).r;
	if (z <= 0.000001) { return; }
	vec4 p = inv_projection * vec4(screen_uv * 2.0 - 1.0, z, 1.0);
	vec3 world = (inv_view * vec4(p.xyz / p.w, 1.0)).xyz;
	if (world.y > -20.0) { discard; }
}
"""

# Issue 3081 / 4101: pre-authored .gdshader + .tres ShaderMaterial wrappers so Vulkan export bakes .vulkan.cache blobs.
const FILL_MAT := preload("res://render/shaders/board_fill.tres")
const RING_MAT := preload("res://render/shaders/board_ring.tres")
const OUTLINE_MAT := preload("res://render/shaders/board_outline.tres")
static var FILL_SHADER: String:
	get:
		return FILL_MAT.shader.code
static var RING_SHADER: String:
	get:
		return RING_MAT.shader.code
static var OUTLINE_SHADER: String:
	get:
		return OUTLINE_MAT.shader.code
# board look trial: the edge round each patch of terrain (nebula, storm, debris, rock, zones, the well's rim and pull);
# issue 1374: the shared line shader (render/line_style.gd), its slow shimmer on (LS.material(true))
static var EDGE_SHADER: String:
	get:
		return LS.SHADER


func hex_world(q: float, r: float, y := 0.0) -> Vector3:
	return Vector3(HW * (q + r / 2.0) + ox, y, 1.5 * HS * r + oz)


func world_hex(p: Vector3) -> Vector2i:
	var x := p.x - ox
	var z := p.z - oz
	var rr := z / (1.5 * HS)
	var qq := x / HW - rr / 2.0
	# cube rounding
	var cx := qq
	var cz := rr
	var cy := -cx - cz
	var rx := roundf(cx)
	var ry := roundf(cy)
	var rz := roundf(cz)
	var dx := absf(rx - cx)
	var dy := absf(ry - cy)
	var dz := absf(rz - cz)
	if dx > dy and dx > dz:
		rx = -ry - rz
	elif dy > dz:
		ry = -rx - rz
	else:
		rz = -rx - ry
	return Vector2i(int(rx), int(rz))


func key(q, r) -> String:
	return str(int(q)) + "," + str(int(r))


# issue 1434 (LOAD13: start to board 0.9 to 1.4 s in one frame): the battle load passes slice, so each step below gets
# its own frame; build_us names each step's main-thread time for the load bench
var build_us := {}


func build(rules, slice := false, saved_wrecks := {}) -> void:
	build_us = {}
	var t := Time.get_ticks_usec()
	api = rules
	VW = api.view()
	wrecks.clear()
	wreck_hulls.clear()
	_wreck_bit_batches.clear()
	_defer_wreck_bits = false
	_warm_hulks.clear()
	retire_in_flight()
	var build_id := built
	planet_pending = false   # issue 1765: a rebuild never inherits the last build's planet wait
	WI = api.world_info() if api.has_method("world_info") else {}
	for c in get_children():
		c.queue_free()
	_clear_strips()
	cells = []
	for h in VW.get("hexes", []):
		cells.append({"q": int(h["q"]) if h is Dictionary else int(h.q), "r": int(h["r"]) if h is Dictionary else int(h.r)})
	# centre the board on the world origin (the game offsets by G.ox, G.oz the same way)
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for h in cells:
		var p := Vector2(HW * (float(h.q) + float(h.r) / 2.0), 1.5 * HS * float(h.r))
		lo = lo.min(p)
		hi = hi.max(p)
	ox = -(lo.x + hi.x) * 0.5
	oz = -(lo.y + hi.y) * 0.5
	index.clear()
	for i in cells.size():
		index[key(cells[i].q, cells[i].r)] = i
	t = _step("cells", t)
	fills = _mm(_hex_mesh(HS * 0.985, false), FILL_MAT)
	rings = _mm(_hex_mesh(HS, true), RING_MAT)
	outline = MeshInstance3D.new()
	outline.name = "ReachOutline"
	var om := OUTLINE_MAT.duplicate() as ShaderMaterial
	om.set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
	outline.material_override = om
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(outline)
	props = Node3D.new()
	props.name = "Terrain"
	add_child(props)
	t = _step("grid", t)
	var wreck_cells := {}
	for feet in saved_wrecks.values():
		for cell: Vector2i in feet:
			wreck_cells[key(cell.x, cell.y)] = true
	if slice:
		_hole_todo = _hole_hulk_files()
	if slice and DisplayServer.get_name() != "headless":
		# issue 1434 (LOAD14: terrain 0.9 s in one frame): the rock, hulk and station files load on worker threads first.
		# Every request is collected once or handed on (_drop_terrain_loads), also when the board leaves the tree mid-wait
		for p in _terrain_files(wreck_cells, saved_wrecks):
			if _terrain_keep.has(p):
				var kept = _terrain_keep[p]
				_terrain_keep.erase(p)
				_terrain_keep[p] = kept
				continue   # loaded by an earlier battle this session: load() is a cache hit
			_request_terrain(p)
		t = _step("terrain_request", t)
		# the cover stays up and frames keep drawing while this waits, so the wait is long; only a load that never ends
		# (60 s) goes on without it, logged, and then _terrain() loads that file itself
		var w0 := Time.get_ticks_msec()
		if not A4P.cold_load4() or not _terrain_loads.is_empty():
			while Time.get_ticks_msec() - w0 < TERRAIN_WAIT_MS:
				await get_tree().process_frame
				if _build_over(build_id):
					return
				_pump_hole_cuts()
				if not _any_loading(_terrain_loads):
					break
		# each request classified once (Artoo on PR 1445): a finished or failed one is collected here, an unfinished one
		# is handed on with no second status read in between
		var still_pending := []
		var raw_running := []
		for p in _terrain_loads:
			if SV.is_prefetch_pending(p):
				if A4P.has_pending_owner(p):
					continue
				still_pending.append(p)
				if not SV.has_prefetched_scene(p):
					raw_running.append(p)
			else:
				_take_terrain(p)
		_terrain_loads.clear()
		if not still_pending.is_empty():
			printerr("[board] %d terrain file(s) still loading after %d ms; the terrain loads them itself: %s" % [still_pending.size(), TERRAIN_WAIT_MS, ", ".join(still_pending)])
			SV.retire_prefetched_scenes(still_pending)
			if not raw_running.is_empty():
				SV.retire_build(raw_running, [])
		build_us["terrain_wait"] = (Time.get_ticks_msec() - w0) * 1000
		if stage_hulk_stock and not title_backdrop:
			_request_wreck_hulks()
		t = Time.get_ticks_usec()
	_defer_wreck_bits = true
	_terrain(slice and title_backdrop, wreck_cells)
	for id: String in saved_wrecks:
		var feet: Array[Vector2i] = saved_wrecks[id]
		var fac := _unit_faction(id)
		# Use the same id-seeded plates and burnt hulk as a live kill with no main death pieces.
		# The fresh board has no death FX to keep, and its terrain edges are built below.
		for hull in [false, true]:
			for i in feet.size():
				_put_wreck(id if i == 0 else id + ":bow", feet[i].x, feet[i].y, hull, fac)
	_defer_wreck_bits = false
	_flush_wreck_bits()
	while not _station_pending.is_empty():
		var station := _station_pending.front() as Node3D
		var pieces := station.find_children("*", "MeshInstance3D", true, false)
		if station is MeshInstance3D:
			pieces.push_front(station)
		if not await _station_warm.warm_meshes(self, pieces, "title station") or _build_over(build_id):
			return
		_station_pending.pop_front()
		_put_station(station)
	t = _step("terrain", t)
	if slice:
		await get_tree().process_frame
		if _build_over(build_id):
			return
		t = Time.get_ticks_usec()
		while _pump_hole_cuts() and Time.get_ticks_usec() - t < HOLE_CUT_WAIT_MS * 1000:
			await get_tree().process_frame
			if _build_over(build_id):
				return
		t = _step("hole_cut_wait", t)
	blocker_visuals = BV.new()
	props.add_child(blocker_visuals)
	blocker_visuals.build(VW, hex_world)
	_drop_hole_cuts()   # only now, so the build shares the burnt paint the sources hold
	_depth_fragments()
	blocker_highlights = Node3D.new()
	blocker_highlights.visible = cut_overlay_alpha >= 1.0
	add_child(blocker_highlights)
	_zones()
	_well_info()
	t = _step("blockers", t)
	if slice:
		await get_tree().process_frame
		if _build_over(build_id):
			return
		t = Time.get_ticks_usec()
	_terrain_edges()
	_solid_hatch()
	t = _step("edges", t)
	if slice:
		await get_tree().process_frame
		if _build_over(build_id):
			return
		t = Time.get_ticks_usec()
	apply_look(false)
	_step("look", t)


# Issue 4325: end the build under way. Its cuts are told to stop, its file requests are handed on, and moving built on
# stops any of its steps still awaiting a frame. A left battle's board stays in the tree and a kept stage's is built again,
# maybe before that step wakes, so being parked alone does not say whose step it is.
func retire_in_flight() -> void:
	built += 1
	_drop_hole_cuts()
	_drop_terrain_loads(false)


# After every await in build(): is this step from a build that was left or replaced?
func _build_over(build_id: int) -> bool:
	if build_id != built:
		return true
	if not _parked():
		return false
	retire_in_flight()   # switched off by a parent that did not stop it
	return true


# issue 1434 (LOAD15: b2 and b2r each waited 1.4 s for the same terrain files): recent battle terrain files kept
# across repeats (bounded LRU; title backdrops keep their own local list). GPU-holding static: static_caches clears it.
const TERRAIN_KEEP_LIMIT := 16
static var _terrain_keep := {}
var _terrain_local: Array = []


static func terrain_keep_count() -> int:
	return _terrain_keep.size()


static func clear_static() -> void:
	_terrain_keep.clear()
	_hole_cut_done.clear()
var _terrain_loads := []   # threaded requests not collected yet
const TERRAIN_WAIT_MS := 60000
var wreck_wait_ms := TERRAIN_WAIT_MS   # a check shortens it


# Collect one finished request. A title backdrop's files stay local, so its station and hulk scenes leave VRAM on exit.
func _take_terrain(path: String) -> void:
	var res: Resource = null
	if SV.has_prefetched_scene(path) or SV.has_retired_load(path):
		res = SV.collect_prefetched(path)
	elif ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		res = ResourceLoader.load_threaded_get(path)
	if res == null:
		return
	if title_backdrop:
		_terrain_local.append(res)
		return
	_terrain_keep.erase(path)
	if _terrain_keep.size() >= TERRAIN_KEEP_LIMIT:
		_terrain_keep.erase(_terrain_keep.keys()[0])
	_terrain_keep[path] = res   # kept for the session (bounded LRU), so load() finds it cached next battle


# The derelicts blocker_visuals will cut for this board's holes of two or more hexes, less those it has: code -> file.
func _hole_hulk_files() -> Dictionary:
	var out := {}
	var m = VW.get("map", {})
	if not (m is Dictionary and m.get("holes", []) is Array):
		return out
	for h in m.get("holes", []):
		if h is Dictionary and str(h.get("kind", "")) == "hulk" and (h.get("cells", []) as Array).size() > 1:
			var code := BV.hole_hulk_code(h["cells"], hex_world, WI, _battle_factions())
			var path := A4P._res(code)
			if path != "" and not _hole_cut_done.has(code):
				out[code] = path
	return out


# Start the cut of one hull whose file is in (one a frame: its surfaces are read back on the main thread). True while a
# file or a cut is still outstanding.
func _pump_hole_cuts() -> bool:
	for code: String in _hole_todo:
		var path: String = _hole_todo[code]
		if _terrain_loads.has(path):
			if SV.is_prefetch_pending(path):
				continue
			_terrain_loads.erase(path)
			_take_terrain(path)
		_hole_todo.erase(code)
		var source := BV.hulk_source(code)
		if not source.is_empty():
			load("res://fx/fx.gd")._watch_retired()   # the cut's owner arms the helper reaper first, as blocker_visuals does
			var abort := BV.HD.DEATH.CutAbort.new()
			var task := WorkerThreadPool.add_task(func() -> void: BV.HD.cut_source(source, abort, true), true, "hole hulk cut")
			_hole_cuts.append({"code": code, "task": task, "source": source, "abort": abort})
		break
	if not _hole_todo.is_empty():
		return true
	for job in _hole_cuts:
		if not WorkerThreadPool.is_task_completed(job["task"]):
			return true
	return false


# Join the finished cuts. One still running is told to stop and handed on, so a leave never waits for it.
func _drop_hole_cuts() -> void:
	_hole_todo = {}
	for job in _hole_cuts:
		if WorkerThreadPool.is_task_completed(job["task"]):
			WorkerThreadPool.wait_for_task_completion(job["task"])
			_hole_cut_done[job["code"]] = true
		else:
			(job["abort"] as BV.HD.DEATH.CutAbort).cancel()
			load("res://fx/fx.gd")._retire([job["task"]], [job["source"]])
	_hole_cuts.clear()


func _any_loading(paths) -> bool:
	SV.pump_prefetched_scenes()
	for path: String in paths:
		if SV.is_prefetch_pending(path):
			return true
	return false


# Asked for once the board's own files are in, so nothing the board waits for is held up behind them.
# Issue 4332: routed through ShipView's shared bounded queue so combined scene loads stay below WorkerThreadPool cap.
func _request_wreck_hulks() -> void:
	for code: String in _wreck_hulk_codes():
		var path := A4P._res(code)
		if path != "" and not _terrain_keep.has(path) and not _wreck_loads.has(path):
			var accepted := SV.prefetch_ship_scenes([path], false)
			if accepted.has(path) or SV.has_prefetched_scene(path):
				_wreck_loads.append(path)


# Parallel across files only, just like ship staging. Nested loads can stall the whole pool.
# So can many files at once: a thread making a mesh waits for its shader, which only the same pool can compile. 28 rock
# files on top of the fleet's hulls took every thread and hung the game for good (issue 4331), so rocks are read as placed.
# Issue 4332: terrain requests share ShipView's bounded queue (priority front so board.build waits finish first).
func _request_terrain(path: String) -> void:
	if path.is_empty() or _terrain_loads.has(path):
		return
	var accepted := SV.prefetch_ship_scenes([path], true)
	if accepted.has(path) or SV.has_prefetched_scene(path):
		_terrain_loads.append(path)


# collect every terrain request once; wait false: one still running goes to ShipView.retire_build, collected over the
# next frames (the same hand-off as the battle's hull loads), so a close or a leave never waits on it
func _drop_terrain_loads(wait := true) -> void:
	var prefetched := []
	var running := []
	_terrain_loads.append_array(_wreck_loads)
	_wreck_loads.clear()
	for p in _terrain_loads:
		if SV.has_prefetched_scene(p):
			if wait:
				SV.collect_prefetched(p)
			elif not A4P.has_pending_owner(p):
				prefetched.append(p)
		elif wait or ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				ResourceLoader.load_threaded_get(p)
		else:
			running.append(p)
	_terrain_loads.clear()
	if not prefetched.is_empty():
		SV.retire_prefetched_scenes(prefetched)
	if not running.is_empty():
		SV.retire_build(running, [])


# Issue 3055: the battle stage keeps this board between battles. Its meshes go in main's slices (battle.gd
# stage_encounter_nodes); this drops what the last build still held, as a leave did. The next build makes the rest.
func _evict_ephemeral_planet() -> void:
	if is_instance_valid(planet_node) and planet_node.has_meta("ephemeral_bake_key"):
		preload("res://world/world_bake.gd").evict_ephemeral(String(planet_node.get_meta("ephemeral_bake_key")))


func reset_encounter() -> void:
	_clear_strips()
	_evict_ephemeral_planet()
	_terrain_local.clear()
	for station in _station_pending:
		if is_instance_valid(station):
			station.free()
	_station_pending.clear()
	retire_in_flight()
	wrecks.clear()
	wreck_hulls.clear()
	_wreck_bit_batches.clear()
	_defer_wreck_bits = false
	_warm_hulks.clear()
	_clear_relay_refs()
	planet_pending = false


func _exit_tree() -> void:
	_clear_strips()
	_evict_ephemeral_planet()
	_terrain_local.clear()
	for station in _station_pending:
		if is_instance_valid(station):
			station.free()
	_station_pending.clear()
	_wreck_bit_batches.clear()
	_cold_scraps.clear()
	_defer_wreck_bits = false
	retire_in_flight()


static func _all_hulk_codes() -> Array[String]:
	var out: Array[String] = []
	if A4P.old_path():
		for code in A4P.OLD_HULKS:
			out.append(str(code))
		return out
	for fac in A4P.HULKS:
		for code in A4P.HULKS[fac]:
			var s := str(code)
			if not out.has(s):
				out.append(s)
	return out


# Issue 4051: exact hulk codes _terrain() will draw when props_world owns rocks and debris, sharing the
# exact RNG roll helpers (_roll_hulk_turn, _roll_wreck_bit) so no unused hulks are fetched and no live hulk misses.
func _predict_terrain_hulk_codes(T: Dictionary, in_hole: Dictionary, wreck_cells: Dictionary, ships: Dictionary, check_exists: bool) -> Array[String]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var facs := _battle_factions()
	var picked: Array[String] = []
	for k in T:
		if in_hole.has(k) or wreck_cells.has(k):
			continue
		if str(T[k]) != "hulk":
			continue
		var code := A4P.pick_hulk(rng.randi(), facs, "")
		var ship_entry = ships.get(code)
		var res_path := str(ship_entry.get("res", "")) if ship_entry is Dictionary else ""
		var has_scene := (not res_path.is_empty() and (not check_exists or ResourceLoader.exists(res_path)))
		var has_fallback := (not has_scene and ResourceLoader.exists("res://gen/hulls/%s.res" % code))
		if not has_scene and not has_fallback:
			# Missing asset falls back to BV.hulk_fallback() whose RNG stream differs; prefetch all eligible hulks.
			return _all_hulk_codes()
		if not picked.has(code):
			picked.append(code)
		_roll_hulk_turn(rng)
		var phase := 0.0
		for i in 2:
			phase = float(_roll_wreck_bit(rng, i, 1.25, 1.8, true, phase)["phase"])
	return picked


# every file _terrain may load for this view: the rock set (only when props_world is false), the hulks' painted hulls and the station
func _terrain_files(wreck_cells := {}, saved_wrecks := {}) -> Array:
	var man = JSON.parse_string(FileAccess.get_file_as_string("res://gen/manifest.json")) if FileAccess.file_exists("res://gen/manifest.json") else null
	if not (man is Dictionary):
		return []
	return _terrain_files_from(man, wreck_cells, saved_wrecks, true)


func _terrain_files_from(man: Dictionary, wreck_cells := {}, saved_wrecks := {}, check_exists := true) -> Array:
	var fast := A4P.cold_load4()
	var out := []
	var T: Dictionary = VW.get("terrain", {})
	var in_hole := {}
	var m0 = VW.get("map", {})
	if m0 is Dictionary and m0.get("holes", []) is Array:
		for h in m0.get("holes", []):
			if h is Dictionary:
				for cell in h.get("cells", []):
					in_hole[key(int(cell[0]), int(cell[1]))] = true
	var kinds := {}
	for k in T:
		if fast and (in_hole.has(k) or wreck_cells.has(k)):
			continue
		kinds[str(T[k])] = true
	# Issue 4051: when props_world is true, world_rocks draws rocks and _rocks() never runs; skip the legacy rock library.
	if (not fast or not props_world) and man.has("rocks"):
		var set_name := "RST"
		var biome = WI.get("biome")
		if biome is Dictionary and HT.ROCK_SET.has(biome.get("rock", "")):
			set_name = HT.ROCK_SET[biome["rock"]]
		for code in man["rocks"]:
			if man["rocks"][code]["set"] == set_name:
				out.append(str(man["rocks"][code]["res"]))
	var ships: Dictionary = man.get("ships", {}) if man.get("ships") is Dictionary else {}
	if kinds.has("hulk"):
		# Issue 4051: match a4_props.gd (HULKS / OLD_HULKS) instead of the legacy 4-hulk list.
		var hulk_codes: Array = A4P.OLD_HULKS
		if fast:
			hulk_codes = _predict_terrain_hulk_codes(T, in_hole, wreck_cells, ships, check_exists) if props_world else _all_hulk_codes()
		for code in hulk_codes:
			if ships.has(code):
				out.append(str(ships[code]["res"]))
	if fast and not saved_wrecks.is_empty():
		var facs := _battle_factions()
		for id_key in saved_wrecks:
			var id := str(id_key)
			var feet = saved_wrecks[id_key]
			if not (feet is Array):
				continue
			var fac := _unit_faction(id)
			for i in feet.size():
				var cell: Vector2i = feet[i]
				var k := key(cell.x, cell.y)
				if not index.is_empty() and not index.has(k):
					continue
				var wid := id if i == 0 else id + ":bow"
				var wrng := RandomNumberGenerator.new()
				wrng.seed = hash("wreck|%s|%s" % [wid, k])
				var code := A4P.pick_hulk(wrng.randi(), facs, fac)
				if ships.has(code):
					out.append(str(ships[code]["res"]))
	# issue 2459 (Neon on PR 2462): the one derelict of each multi-hex hulk hole, the same code blocker_visuals draws
	if m0 is Dictionary and m0.get("holes", []) is Array:
		for h in m0.get("holes", []):
			if h is Dictionary and str(h.get("kind", "")) == "hulk" and (h.get("cells", []) as Array).size() > 1:
				var code := BV.hole_hulk_code(h["cells"], hex_world, WI, _battle_factions())
				if ships.has(code):
					out.append(str(ships[code]["res"]))
	var spots := A4P.station_spots({"terrain": T, "map": VW.get("map", {})})
	if spots != Vector2i.ZERO:
		# the same station files the battle prefetches: T2 for the big cluster, the outpost for small ones and holes (1791)
		out += A4P.station_files(spots.x == 1, spots.y == 1)
	var obj = VW.get("obj")
	if obj is Dictionary and str(obj.get("type", "")) == "hold" and ships.has(A4P.BEACON_CODE):
		out.append(str(ships[A4P.BEACON_CODE]["res"]))
	if kinds.has("station") and (not fast or A4P.old_path() or not ResourceLoader.exists(A4P.T2_PATH)):
		if ships.has("O1_37"):
			out.append(str(ships["O1_37"]["res"]))
	var keep := []
	for p in out:
		if (not check_exists or ResourceLoader.exists(p)) and not keep.has(p):
			keep.append(p)
	return keep


func _step(name: String, t0: int) -> int:
	var t1 := Time.get_ticks_usec()
	build_us[name] = int(build_us.get(name, 0)) + t1 - t0
	return t1


func bounds() -> Vector2:
	var m := Vector2.ZERO
	for h in cells:
		var p := hex_world(h.q, h.r)
		m = m.max(Vector2(absf(p.x), absf(p.z)))
	return m + Vector2(HS, HS)


func _mm(mesh: Mesh, mat_or_code: Variant) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = cells.size()
	for i in cells.size():
		mm.set_instance_transform(i, Transform3D(Basis(), hex_world(cells[i].q, cells[i].r, -0.4)))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	if mat_or_code is ShaderMaterial:
		mi.material_override = (mat_or_code as ShaderMaterial).duplicate() as ShaderMaterial
	else:
		var m := ShaderMaterial.new()
		m.shader = SHADER_CACHE.for_code(str(mat_or_code))
		mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


# a pointy-top hexagon in the xz plane: a filled disc, or a thin ring (the outline)
func _hex_mesh(rad: float, ring: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array = []
	for i in 6:
		var an := deg_to_rad(60.0 * i + 30.0)
		pts.append(Vector2(cos(an), sin(an)))
	if ring:
		var w := LS.CORE_W
		for i in 6:
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[(i + 1) % 6]
			var a0 := Vector3(a.x * rad, 0, a.y * rad)
			var b0 := Vector3(b.x * rad, 0, b.y * rad)
			var a1 := Vector3(a.x * (rad - w), 0, a.y * (rad - w))
			var b1 := Vector3(b.x * (rad - w), 0, b.y * (rad - w))
			# UV.x runs 0 to 1 along each edge (the holo grid brightens the corners)
			# UV.y is 1 on the inner edge (the ring shader widens the line from there when it would draw thinner than a pixel)
			for v in [[a0, 0.0, 0.0], [b0, 1.0, 0.0], [b1, 1.0, 1.0], [a0, 0.0, 0.0], [b1, 1.0, 1.0], [a1, 0.0, 1.0]]:
				st.set_uv(Vector2(v[1], v[2]))
				st.add_vertex(v[0])
	else:
		for i in 6:
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[(i + 1) % 6]
			for v in [Vector3.ZERO, Vector3(a.x * rad, 0, a.y * rad), Vector3(b.x * rad, 0, b.y * rad)]:
				st.add_vertex(v)
	return st.commit()


const ZONE_TINT := {"neb": Color(LS.ROLE["edge_neb"], 0.075), "debris": Color(0.83, 0.75, 0.53, 0.065), "storm": Color(1.0, 0.91, 0.4, 0.065)}
const BASE_FILL := Color(0.04, 0.06, 0.09, 0.18)
# F1: a neutral grey grid (was a pale blue that blended with the move hexes); it fades away from the ship that is up
const BASE_RING: Color = LS.ROLE["grid"]
# F1: the hexes a ship can move to are blue, a colour no terrain, zone or marker uses (nebula violet, debris sand, storm
# yellow, exits green, perimeters red, the relay gold, your ships mint, enemies violet, the hovered hex ember)
const REACH_FILL: Color = LS.ROLE["move_fill"]
const REACH_HOT: Color = LS.ROLE["move_hot"]
const REACH_RING: Color = LS.ROLE["move"]
const REACH_EDGE: Color = LS.ROLE["move_edge"]
# the hovered hex's outline: the battle screen's ember (#ff8a3a; issue 271 step 2, lime retired by R191)
const HOVER_RING: Color = LS.ROLE["hover"]
const TARGET_RING: Color = LS.ROLE["target"]
# the threat map (R) and the reach hatching: bone, the sheet's TEXT (#f0eade) as a wash on the board. Red is the Hunter
# alarm's alone, lavender and purple are on Ryan's AI-tell list (R174), blue is the reach, ember the next action.
const THREAT: Color = LS.ROLE["threat"]


# objective zones (ui3d.js ZONE_INFO): the exit edge green, the transports' exit and the station perimeter red; the relay
# hex for hold gold
const ZONE_C := {"exit": Color(0.49, 1.0, 0.61, 0.16), "texit": Color(0.88, 0.48, 0.44, 0.16), "guard": Color(0.88, 0.48, 0.44, 0.14)}
var zone_of := {}


func _zones() -> void:
	zone_of.clear()
	var zones: Dictionary = VW.get("zones", {}) if VW.get("zones") is Dictionary else {}
	for h in cells:
		var z = zones.get(key(h.q, h.r))
		if z != null and ZONE_C.has(str(z)):
			var k := key(h.q, h.r)
			zone_of[k] = str(z)
			base_fill[k] = ZONE_C[str(z)]
	var o = VW.get("obj")
	if o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary:
		base_fill[key(o["hex"]["q"], o["hex"]["r"])] = Color(0.82, 0.65, 0.29, 0.3)


# Issue 3317 section 3: computed ring colour and shader style (1.0 overlay/hover, 0.0 plain grid) for one hex.
# Move hexes (style_over 1/2) draw one crisp rim in FILL_SHADER, never a second REACH_RING or plain grid seam;
# hovering an in-range enemy keeps its red TARGET_RING instead of overwriting with ember HOVER_RING.
func ring_state(k: String, base_ring := Color(-1, 0, 0, 0)) -> Dictionary:
	var br: Color = base_ring if base_ring.r >= 0.0 else _plain_ring(BL.spec())
	var is_move := float(style_over.get(k, 0)) > 0.5
	var has_over := ring_over.has(k) and not (is_move and (ring_over[k] as Color).is_equal_approx(REACH_RING))
	var rc: Color = ring_over[k] if has_over else (Color(0, 0, 0, 0) if is_move else br)
	var keep_target := has_over and rc.is_equal_approx(TARGET_RING)
	if k == hover_key and not keep_target:
		rc = HOVER_RING   # the hovered hex: the ember, the next action (issue 271; lime retired, R191)
	var shape := 0
	if colorblind and (has_over or k == hover_key):
		shape = cb_shape(rc)
		rc = cb_color(rc)
	return {"color": rc, "style": 1.0 if (has_over or k == hover_key) else 0.0, "shape": shape}


# ---------------------------------------------------------------- issue 1454 CB-1: colorblind mode
# Player setting "colorblind" (Settings, end of the Battle column). Off: the board is exactly as before. On: the ring roles that differ only by
# red against orange (target, in reach from the plan, the hovered hex, danger) each get a line shape (RING_SHADER shape 1 to 4)
# and a colour pair picked to stay apart under protanopia, deuteranopia and tritanopia (render/test/colorblind_1454_check.gd
# measures CIE76 distance on simulated colour vision, the same measure as glass_shell's FRIEND note).
static var colorblind := false
const CB_SHAPE := {"target": 1, "target_plan": 2, "hover": 3, "danger": 4}
const CB_COLOR := {
	"target": Color(0.9, 0.0, 0.3, 0.95),         # crimson, corner brackets: still the target, never close to the hover amber
	"target_plan": Color(1.0, 1.0, 0.9, 0.9),     # near white, dashed: "these guns reach it from the plan"
	"hover": Color(1.0, 0.6, 0.0, 0.9),           # amber, double line: the next action (the ember family)
	"danger": Color(0.9, 0.0, 0.3, 1.0),          # the target crimson, dotted: your own ship would be hit
}


static func cb_role(c: Color) -> String:
	for role in CB_SHAPE:
		if c.is_equal_approx(LS.ROLE[role]):
			return role
	return ""


static func cb_shape(c: Color) -> int:
	return int(CB_SHAPE.get(cb_role(c), 0))


static func cb_color(c: Color) -> Color:
	var role := cb_role(c)
	return CB_COLOR[role] if role != "" else c


# colorblind is one static for every board, so each live board refreshes on its own call (the battle and the title showcase
# can both be up; an early return on "already set" would leave the second one drawn in the old mode)
func set_colorblind(on: bool) -> void:
	colorblind = on
	if rings != null:
		refresh()


func refresh() -> void:
	var fm := fills.multimesh
	var rm := rings.multimesh
	var sp := BL.spec()
	var base_ring := _plain_ring(sp)
	for i in cells.size():
		var k := key(cells[i].q, cells[i].r)
		var c: Color
		if overlay.has(k):
			c = overlay[k]
		elif sp["fills"] and _fill_layer_on(k):
			c = base_fill.get(k, BASE_FILL if sp["plate"] else Color(0, 0, 0, 0))
		else:
			c = Color(0, 0, 0, 0)
		fm.set_instance_color(i, c)
		var stl := float(style_over.get(k, 0))
		fm.set_instance_custom_data(i, Color(stl, float(danger_over.get(k, 0)), 0, 0))
		var rs := ring_state(k, base_ring)
		rm.set_instance_color(i, rs["color"])
		rm.set_instance_custom_data(i, Color(rs["style"], rs["shape"], 0, 0))


# ---------------------------------------------------------------- issue 4407: what the player lets the board draw
# Four layers, each its own saved switch in battle Settings (the arrival edge has none: Cinematic view alone hides it).
# Orders are not layers: the move hexes, the target rings and the hovered hex always draw when the battle asks for them.
signal grid_layer_changed(on: bool)   # Z brought a hidden grid back, so its switch is on again
var show_zones := true      # exits, guard, hold, the dead star's rim and pull, the RELAY name and their tints
var show_terrain := true    # nebula, storm, debris and solid outlines, the hovered patch, the solid hatching and tints
var show_grid := true       # the plain hex grid, faint or full
var show_arrival := true    # the reinforcement and pursuit edges
var _held_tactical := false # the full grid was up when its layer was hidden: it comes back with the layer


func set_overlay_layers(zones: bool, terrain: bool, grid: bool, arrival: bool) -> void:
	var tinted := zones != show_zones or terrain != show_terrain
	var gridded := grid != show_grid
	show_zones = zones
	show_terrain = terrain
	show_grid = grid
	show_arrival = arrival
	var look := false
	if gridded:
		look = BL.tactical if not grid else _held_tactical
		_held_tactical = look and not grid
		if look: BL.tactical = grid
	if fills == null:
		return
	if look:
		apply_look(false)
	elif tinted or gridded:
		refresh()
	_sync_layers()


# The full grid is part of the grid layer: with the layer hidden, the plain hexes draw nothing at all.
func _plain_ring(sp: Dictionary) -> Color:
	return LOOK_RING.get(str(sp["grid"]), BASE_RING) if show_grid else Color(0, 0, 0, 0)


# The full grid's resting tint of one hex belongs to the zone or the terrain that gave it.
func _fill_layer_on(k: String) -> bool:
	if not base_fill.has(k):
		return true
	var o = VW.get("obj")
	var hold: bool = o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary and key(int(o["hex"]["q"]), int(o["hex"]["r"])) == k
	return show_zones if hold or zone_of.has(k) else show_terrain


# Every edge's visibility in one place: the title's showcase hides the fills and all of this goes with them.
func _sync_layers() -> void:
	var up := fills != null and fills.visible
	var ground := up and show_terrain
	_show_layer(edges, up and show_zones and _edge_gain > 0.0)
	_show_layer(gas_edges, ground and _gas_edge_gain > 0.0)
	_show_layer(hazard_edges, ground and _hazard_edge_gain > 0.0)
	_show_layer(solid_edges, ground and _solid_edge_gain > 0.0)
	_show_layer(cover_edges, ground and _cover_edge_gain > 0.0)
	_show_layer(solid_hatch, ground)
	_show_layer(solid_hatch_rim, ground)
	_show_layer(_hover_shown, ground)
	_show_layer(arrival_edge, show_arrival)
	_show_layer(pursuit_edge, show_arrival)
	if is_instance_valid(relay_label) and not show_zones:
		relay_label.visible = false   # place_relay_label brings it back on the battle's next frame


func _show_layer(mi, on: bool) -> void:   # untyped: a freed mesh is a valid thing to pass, and does nothing
	if is_instance_valid(mi):
		mi.visible = on


# fills and rings per hex ("q,r" -> Color); styles "q,r" -> 1 (a move hex) or 2 (the hovered or planned move hex)
func set_overlay(o: Dictionary, rings_o := {}, styles := {}) -> void:
	overlay = o
	ring_over = rings_o
	style_over = styles
	refresh()


# #271: the reach hatching bands ("q,r" -> 1, 2 or 3); an empty dictionary clears them
func set_danger(d: Dictionary) -> void:
	if d == danger_over:
		return
	danger_over = d
	refresh()


var _hover_raw := ""   # the hex under the cursor even off the board's cells (a set-piece hole), for the 1359 rims


func set_hover(q: int, r: int) -> void:
	_hover_raw = key(q, r)
	_show_hover_edge(_hover_raw)
	var k := key(q, r) if index.has(key(q, r)) else ""
	if k != hover_key:
		hover_key = k
		if rings != null and rings.material_override is ShaderMaterial:
			(rings.material_override as ShaderMaterial).set_shader_parameter("cursor", hex_world(q, r) if k != "" else Vector3(100000, 0, 100000))
		refresh()


# where the plain grid is brightest (the ship that is up, or the camera target)
func set_focus(p: Vector3) -> void:
	if rings != null and rings.material_override is ShaderMaterial:
		(rings.material_override as ShaderMaterial).set_shader_parameter("focus", p)


func set_cut_overlay_alpha(alpha: float) -> void:
	if alpha == cut_overlay_alpha:
		return
	cut_overlay_alpha = alpha
	for mesh in [fills, rings, edges, gas_edges, hazard_edges, solid_edges, cover_edges, solid_hatch, solid_hatch_rim, _hover_shown, arrival_edge, pursuit_edge, reach_edge, outline]:
		if is_instance_valid(mesh):
			(mesh.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", alpha)
	if is_instance_valid(blocker_highlights):
		blocker_highlights.visible = alpha >= 1.0


# F1: one bright line around the whole area a ship can reach (keys: "q,r" -> anything), drawn on the board just inside
# the outer hex edges, with a soft glow band; an empty dictionary clears it
var outline: MeshInstance3D
var outline_key := ""


func set_outline(keys: Dictionary, col := REACH_EDGE) -> void:
	# The per-hex soft rims carry the reachable area in every look.
	if outline != null:
		outline.mesh = null


func on_board(q: int, r: int) -> bool:
	return index.has(key(q, r))


# ---------------------------------------------------------------- board look trial (world/board_look.gd)
# Ryan, Nov 1 16:12: "it almost ends up just looking like a board game on top of a cool background with the gray and 2d
# plane aspect". The player look is cine. Z or the Grid button brings up the tactical grid.
# F8 cycles the four looks only in developer mode.

# the plain grid's colour per look (alpha is its strength where it shows)
const LOOK_RING := {"today": BASE_RING, "holo": LS.ROLE["grid_holo"], "ghost": LS.ROLE["grid_ghost"], "tactical": LS.ROLE["grid_tactical"]}
# the terrain edge colours (rgb) and strength (a)
const EDGE_C := {"neb": LS.ROLE["edge_neb"], "storm": LS.ROLE["edge_storm"], "debris": LS.ROLE["edge_debris"],
	"rock": LS.ROLE["edge_rock"], "exit": LS.ROLE["edge_exit"], "texit": LS.ROLE["edge_texit"],
	"guard": LS.ROLE["edge_guard"], "hold": LS.ROLE["edge_hold"], "rim": LS.ROLE["edge_rim"],
	"pull": LS.ROLE["edge_pull"], "assist": LS.ROLE["edge_assist"]}
var edges: MeshInstance3D
var well_c := Vector3.INF      # the gravity well's centre on the board (the dead star), INF when none
var grid_button_enabled := true
var _look_btn: Button = null
var _look_layer: CanvasLayer = null
var _toast: Label = null
var _toast_t := 0.0
var _edge_gain := 0.0
var gas_edges: MeshInstance3D
var _gas_edge_gain := 0.0
# Issue 1267 (Ryan's pick 1, Nov 20): the normal (cine) view keeps its big soft clouds but adds a faint line on the
# outer edge of nebula (cover) and ion storm (shield drain) patches, so where they stop reads without Z
var hazard_edges: MeshInstance3D
var _hazard_edge_gain := 0.0
const HAZARD_EDGE := ["neb", "storm"]
# Issue 1359 (Neon backdrop audit H4; Ryan picked B on Nov 20 11:30 CT, "only show up when you hover over it in
# cinematic mode and then when you have the full grid ... it shows by default"): an amber rim round solid ground (rock,
# hulk, station, planet and the map's set-piece holes) and a softer tan
# one round debris cover. Z draws every patch (solid_edge, cover_edge); the normal view draws only the patch under the
# cursor (edge_hover, at hover_solid and hover_cover). Z's gas edges leave rock and debris to these two.
const SOLID_EDGE_C: Color = LS.ROLE["edge_solid"]
var solid_edges: MeshInstance3D
var cover_edges: MeshInstance3D
var _solid_edge_gain := 0.0
var _cover_edge_gain := 0.0
var hover_edges: Node3D            # one child mesh per solid or debris patch, named by kind
var _hover_patch := {}             # "q,r" -> that hex's patch mesh under hover_edges
var _edge_hover := false
var _hover_gain := {"solid": 0.0, "cover": 0.0}
var _hover_shown: MeshInstance3D = null


func _well_info() -> void:
	well_c = Vector3.INF
	var meta = VW.get("map")
	if meta is Dictionary and meta.get("deadstar") is Dictionary:
		well_c = hex_world(int(meta["deadstar"]["q"]), int(meta["deadstar"]["r"]))


static func _hdist(q0: int, r0: int, q1: int, r1: int) -> int:
	var dq := q0 - q1
	var dr := r0 - r1
	return int((absi(dq) + absi(dq + dr) + absi(dr)) / 2)


# one mesh with the outer edge of every patch of terrain, objective zone and the well's rim and pull rings: a thin line
# and a soft band fading inward, coloured by kind; how strong it shows is the look's terrain_edge
func _terrain_edges() -> void:
	edges = MeshInstance3D.new()
	edges.name = "TerrainEdges"
	var em := LS.material(true)
	edges.material_override = em
	edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(edges)
	var groups := {}
	var T: Dictionary = VW.get("terrain", {})
	for k in T:
		var t := str(T[k])
		if t in ["hulk", "station", "planet"]:
			t = "rock"
		if EDGE_C.has(t) and index.has(k):
			if not groups.has(t):
				groups[t] = {}
			groups[t][k] = true
	for k in zone_of:
		var z := str(zone_of[k])
		if not groups.has(z):
			groups[z] = {}
		groups[z][k] = true
	var o = VW.get("obj")
	if o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary:
		groups["hold"] = {key(o["hex"]["q"], o["hex"]["r"]): true}
	var meta = VW.get("map")
	if well_c != Vector3.INF and meta is Dictionary:
		var wq := int(meta["deadstar"]["q"])
		var wr := int(meta["deadstar"]["r"])
		var ds_cells := {}
		for hole in meta.get("holes", []):
			if hole is Dictionary and str(hole.get("kind", "")) == "deadstar":
				for cell in hole.get("cells", []):
					if _hdist(int(cell[0]), int(cell[1]), wq, wr) <= 2: ds_cells[key(int(cell[0]), int(cell[1]))] = true
		for g in ["rim", "pull", "assist"]: groups[g] = ds_cells.duplicate()
		for h in cells:
			var d := _hdist(h.q, h.r, wq, wr)
			var k := key(h.q, h.r)
			if d <= 3: groups["rim"][k] = true
			if d <= 5: groups["pull"][k] = true
			if d <= 6: groups["assist"][k] = true
	# step 2: the natural terrain (nebula, ion storm, debris, rock) gets its own edge mesh, so look C can drop those hex
	# outlines (the gas, wrecks and rocks themselves show where they are) and the tactical grid still brings them back;
	# objective zones and the dead star's rings keep theirs
	gas_edges = MeshInstance3D.new()
	gas_edges.name = "GasEdges"
	gas_edges.material_override = em.duplicate()
	gas_edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gas_edges)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sg := SurfaceTool.new()
	sg.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0
	var ng := 0
	for g in groups:
		if g == "debris" or g == "rock":
			continue   # issue 1359: solid_edges and cover_edges draw these, in Z and on hover
		if g == "neb" or g == "storm":
			ng += _edge_into(sg, groups[g], EDGE_C[g])
		else:
			n += _edge_into(st, groups[g], EDGE_C[g])
	edges.mesh = st.commit() if n > 0 else null
	gas_edges.mesh = sg.commit() if ng > 0 else null
	hazard_edges = MeshInstance3D.new()
	hazard_edges.name = "HazardEdges"
	hazard_edges.material_override = em.duplicate()
	hazard_edges.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(hazard_edges)
	var sz := SurfaceTool.new()
	sz.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nz := 0
	for g in HAZARD_EDGE:
		if groups.has(g):
			nz += _edge_into(sz, groups[g], EDGE_C[g])
	hazard_edges.mesh = sz.commit() if nz > 0 else null
	# Issue 1359: solid ground includes the map's set-piece holes, which are never board cells
	var solid: Dictionary = (groups.get("rock", {}) as Dictionary).duplicate()
	if meta is Dictionary:
		for hole in meta.get("holes", []):
			if str(hole.get("kind", "")) == "deadstar": continue
			for cell in hole.get("cells", []): solid[key(int(cell[0]), int(cell[1]))] = true
	var cover: Dictionary = groups.get("debris", {})
	solid_edges = _edge_mesh(self, "SolidEdges", em, solid, SOLID_EDGE_C)
	cover_edges = _edge_mesh(self, "CoverEdges", em, cover, EDGE_C["debris"])
	hover_edges = Node3D.new()
	hover_edges.name = "HoverEdges"
	add_child(hover_edges)
	_hover_patch = {}
	_hover_shown = null
	for kind in ["solid", "cover"]:
		var keys: Dictionary = solid if kind == "solid" else cover
		for patch in _patches_of(keys):
			var mi := _edge_mesh(hover_edges, kind, em, patch, SOLID_EDGE_C if kind == "solid" else EDGE_C["debris"])
			mi.visible = false
			for k in patch: _hover_patch[k] = mi


# ---------------------------------------------------------------- issue 4137: blocked hexes that look empty
# Ryan's playtest (#005, #017): the hexes round a planet and over a dead star are solid in the rules, but nothing stands on
# them, so they read as open space. Both keep the quiet dark plate with diagonal hatching. Only the dead star keeps a
# permanent amber rim. The planet uses the solid patch on hover and Z. Issue 4273: the bare part of a big hole had it
# too and read as empty orange hatching. A moon, comet, asteroid, wreck or station now covers every hex of its hole
# (world/blocker_visuals.gd COVER_MIN), so none of those is ever hatched.
const HATCH_FILL := Color(0.008, 0.011, 0.017, 0.5)
const HATCH_FILL_STAR := 0.2        # the plate over the dead star stays thin: the star is the landmark
const HATCH_LINE := 0.2             # the hatch lines' strength, in SOLID_EDGE_C
const HATCH_RIM := 0.5              # the rim's strength, as the hovered solid rim (hover_solid)
const HATCH_STAR_R := 46.0          # the dead star's disc round its middle, 10 under the plane (world.gd)
var solid_hatch: MeshInstance3D
var solid_hatch_rim: MeshInstance3D
var hatch_keys := {}                # "q,r" -> true, the hatched hexes


# The board's own fill shader (render/shaders/board_fill.gdshader) with the hatch drawn in it. Ships stay crisp as with
# every fill. The planet and the dead star are opaque too, but they lie under the plane, so the plate draws over them.
static func hatch_code() -> String:
	return FILL_SHADER.replace("void under_hulls(", """uniform vec4 hatch : source_color = vec4(0.0);
uniform vec4 planet_ball = vec4(0.0);
uniform vec4 star_ball = vec4(0.0);
bool landmark(vec3 p) {
	return distance(p, planet_ball.xyz) < planet_ball.w || (p.y <= -10.0 && distance(p, star_ball.xyz) < star_ball.w);
}
void under_hulls(""").replace("if (world.y > -20.0) { discard; }", "if (world.y > -20.0 && !landmark(world)) { discard; }") \
		.replace("	ALBEDO = c;", """	// board space, the other way from the reach hatching, so it runs on across hexes and is never mistaken for it
	float hv = (wpos.x - wpos.y) * 0.70710678;
	float hpx = ls_px(hv);
	float hw = ls_core_w(hpx);
	float hd = abs(fract(hv / 3.4) - 0.5) * 3.4;
	float hl = (1.0 - smoothstep(0.5 * hw, 0.5 * hw + hpx, hd)) * ls_dim(hw) * hatch.a;
	float ha = hl + a * (1.0 - hl);
	c = (hatch.rgb * hl + c * a * (1.0 - hl)) / max(ha, 0.0001);
	a = ha;
	ALBEDO = c;""")


func _solid_hatch() -> void:
	var holes := {}    # "q,r" -> the map hole the hex belongs to
	var meta = VW.get("map")
	if meta is Dictionary:
		for hole in meta.get("holes", []):
			for cell in hole.get("cells", []):
				holes[key(int(cell[0]), int(cell[1]))] = hole
	# the rules' own list of what blocks (tables.json BLOCKING), so the board keeps none of its own
	var rules = api.get("R") if api != null else null
	var blocking = rules.get("BLOCKING") if rules != null else null
	hatch_keys = {}
	var star_keys := {}
	solid_hatch = null
	solid_hatch_rim = null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for cell: Vector2i in BV.solid_cells(VW, blocking if blocking is Dictionary else {}):
		var k := key(cell.x, cell.y)
		var hole: Dictionary = holes.get(k, {})
		if _reads_solid(k, hole):
			continue
		hatch_keys[k] = true
		if hole.get("kind") == "deadstar":
			star_keys[k] = true
			st.set_color(Color(HATCH_FILL, HATCH_FILL_STAR))
		else:
			st.set_color(HATCH_FILL)
		var c := hex_world(cell.x, cell.y, -0.38)
		for i in 6:
			for v in [Vector3.ZERO, _corner(i), _corner(i + 1)]:
				st.add_vertex(c + v * HS * 0.985)
	if hatch_keys.is_empty():
		return
	solid_hatch = MeshInstance3D.new()
	solid_hatch.name = "SolidHatch"
	solid_hatch.mesh = st.commit()
	var m := FILL_MAT.duplicate() as ShaderMaterial
	m.shader = SHADER_CACHE.for_code(hatch_code())
	m.set_shader_parameter("hatch", Color(SOLID_EDGE_C, HATCH_LINE))
	m.set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
	if is_instance_valid(planet_node):
		var at := planet_node.position
		m.set_shader_parameter("planet_ball", Vector4(at.x, at.y, at.z, (planet_node.mesh as SphereMesh).radius + 0.5))
	if well_c != Vector3.INF:
		m.set_shader_parameter("star_ball", Vector4(well_c.x, well_c.y - 10.0, well_c.z, HATCH_STAR_R))
	solid_hatch.material_override = m
	solid_hatch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(solid_hatch)
	if not star_keys.is_empty():
		solid_hatch_rim = _edge_mesh(self, "SolidHatchRim", LS.material(), star_keys, SOLID_EDGE_C)
		(solid_hatch_rim.material_override as ShaderMaterial).set_shader_parameter("gain", HATCH_RIM)


static func _corner(i: int) -> Vector3:
	var an := deg_to_rad(60.0 * i + 30.0)
	return Vector3(cos(an), 0.0, sin(an))


# does something the player can see stand on this blocked hex, above the plane? (every solid but the dead star and the planet's collar)
func _reads_solid(k: String, hole: Dictionary) -> bool:
	var qr := k.split(",")
	var c := hex_world(int(qr[0]), int(qr[1]))
	var kind := str(hole.get("kind", (VW.get("terrain", {}) as Dictionary).get(k, "")))
	if kind == "deadstar":
		return false
	if kind == "planet":
		# only the planet's cap rises through the plane; the hexes round it are bare
		if not is_instance_valid(planet_node):
			return false
		var rad := (planet_node.mesh as SphereMesh).radius
		var at := planet_node.position
		var cap := sqrt(maxf(rad * rad - at.y * at.y, 0.0))
		return Vector2(c.x - at.x, c.z - at.z).length() + HS <= cap
	return true


# connected groups of hex keys (six neighbours)
func _patches_of(keys: Dictionary) -> Array:
	var out: Array = []
	var seen := {}
	for k0 in keys:
		if seen.has(k0): continue
		var patch := {}
		var todo: Array = [k0]
		seen[k0] = true
		while not todo.is_empty():
			var k: String = str(todo.pop_back())
			patch[k] = true
			var qr: PackedStringArray = k.split(",")
			for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, -1], [-1, 1]]:
				var nk := key(int(qr[0]) + int(d[0]), int(qr[1]) + int(d[1]))
				if keys.has(nk) and not seen.has(nk):
					seen[nk] = true
					todo.append(nk)
		out.append(patch)
	return out


# issue 1359: the normal view shows the rim of the solid or debris patch under the cursor only
func _show_hover_edge(raw: String) -> void:
	var mi: MeshInstance3D = _hover_patch.get(raw) if _edge_hover else null
	if mi == _hover_shown: return
	if is_instance_valid(_hover_shown): _hover_shown.visible = false
	_hover_shown = mi
	if mi != null:
		(mi.material_override as ShaderMaterial).set_shader_parameter("gain", float(_hover_gain.get(str(mi.get_meta("edge_kind")), 0.0)))
		(mi.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
		mi.visible = show_terrain and (fills == null or fills.visible)


# inward: also mark each hex with chevrons pointing that way over the board (issue 4137; ZERO for none)
func _edge_mesh(parent: Node, nm: String, em: ShaderMaterial, keys: Dictionary, col: Color, inward := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.set_meta("edge_kind", nm)
	mi.material_override = em.duplicate()
	(mi.material_override as ShaderMaterial).set_shader_parameter("cut_overlay_alpha", cut_overlay_alpha)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := _edge_into(st, keys, col)
	if inward != Vector3.ZERO:
		_chevrons_into(st, keys, col, inward)
	mi.mesh = st.commit() if n > 0 else null
	return mi


# Issue 4137 (#017): two chevrons on each hex, one ahead of the other, pointing along dir in the shared line style.
# Each arm is a centred line; its halves meet at the tip on the chevron's own axis, so the point is sharp.
func _chevrons_into(st: SurfaceTool, keys: Dictionary, col: Color, dir: Vector3, y := -0.36) -> void:
	var side := Vector3(-dir.z, 0.0, dir.x)
	for k in keys:
		var qr: PackedStringArray = str(k).split(",")
		var c := hex_world(int(qr[0]), int(qr[1]), y)
		for ahead: float in [CHEVRON_AHEAD, -CHEVRON_AHEAD]:
			var tip := c + dir * (ahead + CHEVRON.x * 0.5)
			for s: float in [1.0, -1.0]:
				var tail := tip - dir * CHEVRON.x + side * s * CHEVRON.y
				var n := (dir * CHEVRON.y + side * s * CHEVRON.x).normalized()
				var m := dir / n.dot(dir)
				LS.strip_into(st, tail, tip, n, m, "edge", col, true)
				LS.strip_into(st, tail, tip, -n, -m, "edge", col, true)


# The way into the board from a strip of hexes at its edge: away from the open space beside it. A map hole is off the
# board as well, so its hexes do not count; a strip with no open side points at the board's middle.
func _inward_of(keys: Dictionary) -> Vector3:
	var hole := {}
	var meta = VW.get("map")
	if meta is Dictionary:
		for h in meta.get("holes", []):
			for cell in h.get("cells", []):
				hole[key(int(cell[0]), int(cell[1]))] = true
	var off := Vector3.ZERO
	var mid := Vector3.ZERO
	for k in keys:
		var qr: PackedStringArray = str(k).split(",")
		var q := int(qr[0])
		var r := int(qr[1])
		mid -= hex_world(q, r)
		for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, -1], [-1, 1]]:
			if not on_board(q + d[0], r + d[1]) and not hole.has(key(q + d[0], r + d[1])):
				off += hex_world(q, r) - hex_world(q + d[0], r + d[1])
	if off.length() < HS or off.dot(mid) < 0.0:
		off = mid
	return off.normalized() if off.length() > 0.01 else Vector3.RIGHT


# the outer edges of a set of hexes into a SurfaceTool, drawn with the shared line style (render/line_style.gd, issue
# 1374): the line sits just inside the outer hex edge and its glow band runs inward; col is the role's colour and strength
func _edge_into(st: SurfaceTool, keys: Dictionary, col: Color, y := -0.36) -> int:
	var corners: Array = []
	for i in 6:
		var an := deg_to_rad(60.0 * i + 30.0)
		corners.append(Vector3(cos(an), 0, sin(an)))
	var n := 0
	var r0 := HS * 0.97
	for k in keys:
		var qr: PackedStringArray = str(k).split(",")
		var c := hex_world(int(qr[0]), int(qr[1]), y)
		for i in 6:
			var a: Vector3 = corners[i]
			var b: Vector3 = corners[(i + 1) % 6]
			var nb := world_hex(c + (a + b) * 0.5 * HS * 2.0)
			if keys.has(key(nb.x, nb.y)):
				continue
			n += 1
			# toward the centre along the corner spokes, scaled so one unit along them is one unit in from the edge
			LS.strip_into(st, c + a * r0, c + b * r0, -a / 0.8660254, -b / 0.8660254, "edge", col)
	return n


# push the current look into the board's shaders, its colours and the world (gas, debris, the well, the dark floor)
func apply_look(toast := true) -> void:
	if fills == null:
		return
	var sp := BL.spec()
	var g := str(sp["grid"])
	var rm := rings.material_override as ShaderMaterial
	rm.set_shader_parameter("mode", {"today": 0, "holo": 1, "ghost": 2, "tactical": 3}.get(g, 0))
	rm.set_shader_parameter("well", Vector4(well_c.x, well_c.y, well_c.z, 0.0) if (sp["funnel"] and well_c != Vector3.INF) else Vector4.ZERO)
	_edge_gains(sp)
	refresh()
	if is_inside_tree():
		get_tree().call_group("vs_world", "set_look")
	_look_ui(toast)


func _edge_gains(sp: Dictionary) -> void:
	if edges != null:
		_edge_gain = float(sp["terrain_edge"])
		(edges.material_override as ShaderMaterial).set_shader_parameter("gain", _edge_gain)
		edges.visible = show_zones and _edge_gain > 0.0
	if gas_edges != null:
		_gas_edge_gain = float(sp.get("gas_edge", sp["terrain_edge"]))
		(gas_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _gas_edge_gain)
		gas_edges.visible = show_terrain and _gas_edge_gain > 0.0
	if hazard_edges != null:
		_hazard_edge_gain = float(sp.get("hazard_edge", 0.0))
		(hazard_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _hazard_edge_gain)
		hazard_edges.visible = show_terrain and _hazard_edge_gain > 0.0
	if solid_edges != null:
		_solid_edge_gain = float(sp.get("solid_edge", sp.get("gas_edge", sp["terrain_edge"])))
		(solid_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _solid_edge_gain)
		solid_edges.visible = show_terrain and _solid_edge_gain > 0.0
	if cover_edges != null:
		_cover_edge_gain = float(sp.get("cover_edge", sp.get("gas_edge", sp["terrain_edge"])))
		(cover_edges.material_override as ShaderMaterial).set_shader_parameter("gain", _cover_edge_gain)
		cover_edges.visible = show_terrain and _cover_edge_gain > 0.0
	if fills != null and fills.material_override is ShaderMaterial:
		(fills.material_override as ShaderMaterial).set_shader_parameter("hatch_hidden", 1.0 if bool(sp.get("hatch_hidden", false)) else 0.0)
	_edge_hover = bool(sp.get("edge_hover", false))
	_hover_gain = {"solid": float(sp.get("hover_solid", 0.0)), "cover": float(sp.get("hover_cover", 0.0))}
	if is_instance_valid(_hover_shown): _hover_shown.visible = false
	_hover_shown = null
	_show_hover_edge(_hover_raw)


func _look_ui(toast: bool) -> void:
	if not is_inside_tree():
		return
	if _look_layer == null:
		_look_layer = CanvasLayer.new()
		_look_layer.layer = 5
		add_child(_look_layer)
		_look_btn = Button.new()
		_look_btn.text = "Grid  (Z)"
		_look_btn.toggle_mode = true
		_look_btn.focus_mode = Control.FOCUS_NONE
		_look_btn.tooltip_text = "Show the full tactical grid"
		_look_btn.add_theme_font_size_override("font_size", 18)
		_look_btn.anchor_left = 1.0
		_look_btn.anchor_right = 1.0
		_look_btn.offset_left = -150.0
		_look_btn.offset_right = -18.0
		_look_btn.offset_top = 120.0
		_look_btn.offset_bottom = 160.0
		_look_btn.toggled.connect(func(on: bool) -> void:
			if BL.tactical != on:
				toggle_tactical_grid())
		_look_layer.add_child(_look_btn)
		_toast = Label.new()
		_toast.add_theme_font_size_override("font_size", 26)
		_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_toast.add_theme_constant_override("outline_size", 6)
		_toast.anchor_left = 0.5
		_toast.anchor_right = 0.5
		_toast.offset_left = -400.0
		_toast.offset_right = 400.0
		_toast.offset_top = 90.0
		_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast.visible = false
		_look_layer.add_child(_toast)
	_look_btn.set_pressed_no_signal(BL.tactical)
	_look_btn.visible = grid_button_enabled and BL.current() == "cine"
	if toast:
		_toast.text = "Board look: " + str(BL.NAMES.get(BL.current(), BL.current())) + ("  (F8: next look)" if BL.current() != "cine" else "  (Z: tactical grid, F8: next look)")
		_toast.visible = true
		_toast_t = 3.0


func _process(dt: float) -> void:
	if _toast != null and _toast.visible:
		_toast_t -= dt
		if _toast_t <= 0.0:
			_toast.visible = false
	# the title screen's showcase hides the grid: the edges and the button go with it
	if fills != null:
		_sync_layers()
		if _look_layer != null:
			_look_layer.visible = fills.visible
	_tick_relay(dt)


# The full grid and back. Z with the grid layer hidden shows the full grid and turns the layer's switch on again, so the
# key always answers and the switch never says Off over a grid the player can see (issue 4407).
func toggle_tactical_grid() -> void:
	if BL.current() == "cine":
		var hidden := not show_grid
		show_grid = true
		_held_tactical = false
		BL.tactical = hidden or not BL.tactical
		apply_look(false)
		if hidden: grid_layer_changed.emit(true)


func _unhandled_input(e: InputEvent) -> void:
	if fills == null or not fills.visible or ModalFocus.any_open():
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k := (e as InputEventKey).keycode
		if k == KEY_F8 and BL.developer_enabled():
			BL.next()
			apply_look(true)
			get_viewport().set_input_as_handled()
		elif k == KEY_Z and BL.current() == "cine":
			toggle_tactical_grid()
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- terrain props

func _rock_lib() -> Array:
	var man = JSON.parse_string(FileAccess.get_file_as_string("res://gen/manifest.json")) if FileAccess.file_exists("res://gen/manifest.json") else null
	var set_name := "RST"
	var biome = WI.get("biome")
	if biome is Dictionary and HT.ROCK_SET.has(biome.get("rock", "")):
		set_name = HT.ROCK_SET[biome["rock"]]
	var out: Array = []
	if man is Dictionary:
		for code in man["rocks"]:
			if man["rocks"][code]["set"] == set_name:
				out.append(load(man["rocks"][code]["res"]))
	return out


func _terrain(warm_station := false, wreck_cells := {}) -> void:
	base_fill.clear()
	rock_meshes = [] if props_world and A4P.cold_load4() else _rock_lib()
	var rng := RandomNumberGenerator.new()
	rng.seed = int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var T: Dictionary = VW.get("terrain", {})
	# Astra on PR 2462: a blocked hole's own renderer (world/blocker_visuals.gd) owns its hexes, so a terrain hulk, rock or
	# debris roll that lands inside a hole draws nothing here (two hulks drew in one hole on a colossus graveyard)
	var in_hole := {}
	var holes = VW.get("map", {}).get("holes", []) if VW.get("map") is Dictionary else []
	for h in (holes if holes is Array else []):
		if h is Dictionary:
			for cell in h.get("cells", []):
				in_hole[key(int(cell[0]), int(cell[1]))] = true
	for k in T:
		var typ: String = T[k]
		var qr: PackedStringArray = k.split(",")
		var q := int(qr[0])
		var r := int(qr[1])
		var c := hex_world(q, r)
		if ZONE_TINT.has(typ):
			base_fill[k] = ZONE_TINT[typ]
		if in_hole.has(k) or wreck_cells.has(k):
			continue
		match typ:
			"rock":
				if not props_world:
					_rocks(c, rng, 3 + rng.randi() % 3, 2.5, 6.5)
			"hulk":
				var faction := _hulk(c, rng)
				_hulk_bits(c, rng, faction)
			"debris":
				if not props_world:
					_wreck_bits(c, rng, 5, 0.5, 1.4)
			"station":
				pass
	_planet()
	_beacon()
	_relay_label()
	# one station structure per cluster of station hexes (the game builds one across the cluster)
	var seen := {}
	for k in T:
		if T[k] != "station" or seen.has(k) or in_hole.has(k):
			continue
		var stack := [k]
		var cl: Array = []
		seen[k] = true
		while not stack.is_empty():
			var cur: String = stack.pop_back()
			cl.append(cur)
			var qr: PackedStringArray = cur.split(",")
			for d in [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]:
				var nk := key(int(qr[0]) + d[0], int(qr[1]) + d[1])
				if T.get(nk, "") == "station" and not seen.has(nk) and not in_hole.has(nk):
					seen[nk] = true
					stack.append(nk)
		var cen := Vector3.ZERO
		var centres: Array[Vector3] = []
		for ck in cl:
			var qr2: PackedStringArray = ck.split(",")
			var p := hex_world(int(qr2[0]), int(qr2[1]))
			centres.append(p)
			cen += p
		cen /= float(cl.size())
		var clearance := HS
		for p in centres:
			clearance = maxf(clearance, cen.distance_to(p) + HS)
		var size := HT.station_length(cl.size())
		var teaching: bool = cl.size() == 3 and VW.get("map", {}).get("stationR", 0) == 1
		var rel: Array = []
		for p in centres:
			rel.append(Vector2(p.x - cen.x, p.z - cen.z))
		_station(cen, rng, size, teaching, clearance, rel, warm_station)


# Issue 1582 item 4: a few small loose fragments hang below the plane round each rock and debris hex, so a field has
# depth. They sit well below the battle plane where warships now rest (issue 4025, render/altitude_band.gd) and far
# below the wings' passes. They stay near the hex centre because a point under the plane draws a little toward the
# camera (Fable on PR 1874, item 3). Only the rock at the hex centre blocks. Fragments use their own seed so the
# board's other random draws do not shift. A look only.
const FRAG_Y := [4.6, 6.5]     # depth under the plane (world units)
const FRAG_S := [0.45, 1.25]   # fragment size
const FRAG_R := [1.2, 3.5]     # distance from the hex middle
var depth_frags: Node3D


func _depth_fragments() -> void:
	if depth_frags != null and is_instance_valid(depth_frags):
		depth_frags.queue_free()
	depth_frags = Node3D.new()
	depth_frags.name = "fx_depth_fragments"
	add_child(depth_frags)
	var T: Dictionary = VW.get("terrain", {}) if VW.get("terrain") is Dictionary else {}
	var biome = WI.get("biome")
	var rock_kind := str(biome.get("rock", "stone")) if biome is Dictionary else "stone"
	var names: Array = BV.WR.names_for(rock_kind)
	if names.is_empty():
		return
	# the same procedural rocks and finish the world's blockers use (world/blocker_visuals.gd), so the chips match
	var mat: ShaderMaterial = BV.WR.material(rock_kind, {"haze_max": 0.0})
	mat.set_shader_parameter("lift", 1.2)
	mat.set_shader_parameter("amb", 0.65)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("depth|%s" % str(WI.get("seed", 1)))
	var keys: Array = T.keys()
	keys.sort()
	for k in keys:
		var typ: String = T[k]
		if typ != "rock" and typ != "debris":
			continue
		var qr: PackedStringArray = str(k).split(",")
		var c := hex_world(int(qr[0]), int(qr[1]))
		for i in (3 if typ == "rock" else 2):
			var mesh_name := str(names[rng.randi() % names.size()])
			var a := rng.randf() * TAU
			var rad := rng.randf_range(FRAG_R[0], FRAG_R[1])
			var y := -rng.randf_range(FRAG_Y[0], FRAG_Y[1])
			var mi := BV.cluster_piece(depth_frags, BV.WR.mesh(mesh_name), mat, c + Vector3(cos(a) * rad, y, sin(a) * rad), rng.randf_range(FRAG_S[0], FRAG_S[1]), rng)
			mi.name = "frag_" + mesh_name
			var box := (mi.mesh as Mesh).get_aabb()
			mi.set_instance_shader_parameter("rock_radius", box.position.abs().max(box.end.abs()).length())
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _rocks(c: Vector3, rng: RandomNumberGenerator, n: int, s0: float, s1: float) -> void:
	if rock_meshes.is_empty():
		var mi := MeshInstance3D.new()
		mi.mesh = BV.WR.fallback_mesh("board_rock")
		mi.scale = Vector3.ONE * minf(s1, 7.5)
		mi.position = c + Vector3.UP
		props.add_child(mi)
		return
	for i in n:
		var mi := MeshInstance3D.new()
		mi.mesh = rock_meshes[rng.randi() % rock_meshes.size()]
		var s := rng.randf_range(s0, s1)
		var off := Vector3(rng.randf_range(-5.5, 5.5), rng.randf_range(-2.5, 2.5), rng.randf_range(-5.5, 5.5))
		mi.transform = Transform3D(Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)).scaled(Vector3.ONE * s), c + off)
		props.add_child(mi)


func _hulk_bits(c: Vector3, rng: RandomNumberGenerator, faction: String) -> void:
	_wreck_bits(c, rng, 2, 1.25, 1.8, faction, true)


static func _roll_wreck_bit(rng: RandomNumberGenerator, i: int, s0: float, s1: float, around_hulk: bool, phase: float) -> Dictionary:
	var pick := rng.randi()
	var s := rng.randf_range(s0, s1)
	var off: Vector3
	if around_hulk:
		# Opposite flanks, below the raised hull. Keep the whole scrap inside the hex.
		phase += rng.randf() * TAU if i == 0 else PI + rng.randf_range(-0.55, 0.55)
		var radius := HT.hulk_fit_radius() - s - rng.randf_range(0.0, 0.45)
		off = Vector3(cos(phase) * radius, rng.randf_range(-1.6, 0.4), sin(phase) * radius)
	else:
		off = Vector3(rng.randf_range(-5.5, 5.5), rng.randf_range(-2.5, 2.5), rng.randf_range(-5.5, 5.5))
		# The square scatter can overshoot the hex at its corners. Reserve the
		# same unit mesh radius as the hulk flank without changing random draws.
		var horizontal := Vector2(off.x, off.z).limit_length(HT.hulk_fit_radius() - s)
		off.x = horizontal.x
		off.z = horizontal.y
	var euler := Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
	return {"pick": pick, "s": s, "off": off, "euler": euler, "phase": phase}


static func _roll_hulk_turn(rng: RandomNumberGenerator) -> Basis:
	return Basis.from_euler(Vector3(rng.randf_range(-0.5, 0.5), rng.randf() * TAU, rng.randf_range(-0.6, 0.6)))


# Issue 2459 (RC6) + 1362 + 4107: loose pieces round a hulk hex and on a debris hex draw faction-matched
# ship-kit scraps via the shared resolver, batched per (mesh, material, faction, shadow) into MultiMeshInstance3D.
# Sub-2m decorative bits skip the directional shadow pass; >= 2.0m scrap pieces keep full shadows while preserving
# exact RNG draws, transforms, faction metadata, and cleanup. Issue 4529: every piece is a cold, scorched wreck
# (render/dead_wreck.gd), no lighter than the charred derelict it floats beside.
func _wreck_bits(c: Vector3, rng: RandomNumberGenerator, n: int, s0: float, s1: float, own := "", around_hulk := false) -> void:
	var raw_facs: Variant = [own] if not own.is_empty() and BV.LIVING.is_valid_scrap_faction(own) else _battle_factions()
	var facs := BV.LIVING.resolve_debris_factions(raw_facs)
	var faction_entries: Array = BV.LIVING.faction_wreck_entries(facs)
	var pieces: Array = BV.LIVING.wreck_pieces() if faction_entries.is_empty() else []
	var phase := 0.0
	for i in n:
		var roll := _roll_wreck_bit(rng, i, s0, s1, around_hulk, phase)
		var pick: int = int(roll["pick"])
		phase = float(roll["phase"])
		var mesh: Mesh
		var mat: Material = null
		var fac := ""
		if not faction_entries.is_empty():
			var entry: Dictionary = faction_entries[pick % faction_entries.size()]
			mesh = entry["mesh"] as Mesh
			fac = String(entry["faction"])
		else:
			mesh = pieces[pick % pieces.size()]
			mat = BV.wreck_material()
		if mesh == null:
			continue
		var s: float = float(roll["s"])
		var off: Vector3 = roll["off"]
		var euler: Vector3 = roll["euler"]
		var xf := Transform3D(Basis.from_euler(euler).scaled(Vector3.ONE * s), c + off)
		_add_wreck_bit_instance(mesh, mat, fac, xf)
	if not _defer_wreck_bits:
		_flush_wreck_bits()


# One cooled copy for each kit mesh and faction. Holding the kit mesh too keeps its id from being used again.
func _cold_scrap(mesh: Mesh, faction: String) -> Mesh:
	var ckey := "%d|%s" % [mesh.get_instance_id(), faction]
	if not _cold_scraps.has(ckey):
		_cold_scraps[ckey] = [mesh, DEAD.cold_mesh(mesh, faction, DEAD.SCRAP_BAND)]
	return _cold_scraps[ckey][1]


func _add_wreck_bit_instance(mesh: Mesh, mat: Material, faction: String, xf: Transform3D) -> void:
	var cast_shadow: bool = BV.LIVING.scrap_casts_shadow(mesh, xf.basis.get_scale())
	var bkey := "%d|%d|%s|%d" % [mesh.get_instance_id(), mat.get_instance_id() if mat != null else 0, faction, 1 if cast_shadow else 0]
	var batch: Dictionary = _wreck_bit_batches.get(bkey, {})
	var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
	if not is_instance_valid(mmi) or mmi.get_parent() != props:
		mmi = MultiMeshInstance3D.new()
		mmi.name = "WreckBits_%s_%s_%d" % [faction if not faction.is_empty() else "kit", "s1" if cast_shadow else "s0", _wreck_bit_batches.size()]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _cold_scrap(mesh, faction) if mat == null else mesh
		mmi.multimesh = mm
		mmi.material_override = mat
		DEAD.apply_to(mmi, faction, DEAD.SCRAP_BAND)   # the tag, and a cold copy of the plain kit's one material
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.set_meta("wreck_bit", true)
		if not faction.is_empty():
			mmi.set_meta("wreck_faction", faction)
		props.add_child(mmi)
		batch = {"mmi": mmi, "xfs": [] as Array[Transform3D], "dirty": true, "shadow": cast_shadow}
		_wreck_bit_batches[bkey] = batch
	(batch["xfs"] as Array[Transform3D]).append(xf)
	batch["dirty"] = true


func _flush_wreck_bits() -> void:
	for bkey in _wreck_bit_batches:
		var batch: Dictionary = _wreck_bit_batches[bkey]
		if not bool(batch.get("dirty", false)):
			continue
		var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
		if not is_instance_valid(mmi) or mmi.multimesh == null:
			continue
		var xfs: Array[Transform3D] = batch["xfs"]
		var mm := mmi.multimesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		batch["dirty"] = false


func _hulk(c: Vector3, rng: RandomNumberGenerator, own := "") -> String:
	# issue 1767 (R419): all six factions' derelicts, mostly the factions in this battle, so a Chorus or Glasswright
	# graveyard shows their own dead. One draw, as before, so the rest of the board's props do not shift.
	var code := A4P.pick_hulk(rng.randi(), _battle_factions(), own)
	var node_v: Variant = _warm_hulks.get(code)
	_warm_hulks.erase(code)
	var warmed := is_instance_valid(node_v)
	var node: Node3D = (node_v as Node3D) if warmed else _make_hulk(code, own)
	var faction := own if not own.is_empty() else A4P.hulk_faction(code)
	if node == null:
		BV.hulk_fallback(props, c, rng, faction)
		return faction
	# Same rotation draws and scale as the cold path. Move the parked hulk before making it visible.
	var turn := _roll_hulk_turn(rng)
	node.transform = Transform3D(turn.scaled(_hulk_scale(node)), c)
	if node.get_parent() == null:
		props.add_child(node)
	BV.fit_hulk(node, c)
	if warmed:
		node.show()
	return str(node.get_meta("hulk_faction", node.get_meta("wreck_fallback_faction", faction)))


func _make_hulk(code: String, faction := "") -> Node3D:
	var a4 := A4P.hulk(code)
	if a4 != null:
		return a4
	var p := "res://gen/hulls/%s.res" % code
	if not ResourceLoader.exists(p):
		return null
	if faction.is_empty(): faction = A4P.hulk_faction(code)
	return _fallback_hulk(load(p) as Mesh, faction)


static func _fallback_hulk(mesh: Mesh, faction: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	# Old painted hulls already have a finish. Only an unpainted surface
	# needs the picked wreck faction's deliberate fallback.
	if faction.is_empty(): faction = FACTION_LOOK.FALLBACK
	for i in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(i) as BaseMaterial3D
		var m := src.duplicate() as BaseMaterial3D if src != null else StandardMaterial3D.new()
		if src == null:
			m.albedo_color = FRAGMENTS.fallback_paint(faction)
			m.roughness = 0.85
			m.metallic = 0.3
		m.emission_enabled = false
		mi.set_surface_override_material(i, m)
	mi.set_meta("wreck_fallback_faction", faction)
	return mi


func _hulk_scale(node: Node3D) -> Vector3:
	return Vector3.ONE * HULK_SCALE if node.has_meta("hulk_faction") else Vector3(HULK_SCALE, HULK_SCALE, -HULK_SCALE)


func _wreck_hulk_codes() -> Array:
	if A4P.old_path():
		return A4P.OLD_HULKS
	var codes := []
	for fac in _battle_factions():
		codes.append_array(A4P.HULKS.get(fac, []))
	return codes


func _hide_pending_hulks(pending_draw: Array) -> void:
	for entry in pending_draw:
		var pn_v: Variant = entry["node"]
		if not is_instance_valid(pn_v):
			var stale_code := str(entry.get("code", ""))
			if not stale_code.is_empty() and _warm_hulks.has(stale_code) and not is_instance_valid(_warm_hulks.get(stale_code)):
				_warm_hulks.erase(stale_code)
			continue
		var pn: Node3D = pn_v as Node3D
		pn.hide()


# Issue 2319: a split with no cut pieces lays this burnt board hulk on the following process frame.
# Build its real paint (including the source texture readback) and draw its real mesh and material passes under
# the cover. Keep that hulk parked on the board and reuse it without a load, repaint or reparent on the kill frame.
func warm_wreck_hulks(cam: Camera3D, keep_going: Callable) -> void:
	if not is_instance_valid(cam) or not is_instance_valid(props):
		return
	var build_id := built
	var headless := DisplayServer.get_name() == "headless"
	var pending_draw: Array = []   # [{"code": String, "node": Node3D, "stock": Dictionary}]
	var stuck := []   # still loading at the limit: handed on, and not warmed, because load() would wait for them
	var t0 := Time.get_ticks_msec()
	while not _wreck_loads.is_empty():
		SV.pump_prefetched_scenes()
		var running := []
		for path: String in _wreck_loads:
			if SV.is_prefetch_pending(path):
				SV.promote_prefetched_scene(path)
				running.append(path)
			else:
				_take_terrain(path)
		_wreck_loads = running
		if running.is_empty():
			break
		if Time.get_ticks_msec() - t0 >= wreck_wait_ms:
			printerr("[board] %d wreck hull file(s) still loading after %d ms; not warmed: %s" % [running.size(), wreck_wait_ms, ", ".join(running)])
			var raw_running := []
			for p in running:
				if not SV.has_prefetched_scene(p):
					raw_running.append(p)
			SV.retire_prefetched_scenes(running)
			if not raw_running.is_empty():
				SV.retire_build(raw_running, [])
			stuck = running
			_wreck_loads = []
			break
		await get_tree().process_frame
		if _parked() or build_id != built or not is_instance_valid(props) or not keep_going.call():
			return   # retire_in_flight hands the rest on
	var at := cam.global_transform * Vector3(0, 0, -30)
	for code: String in _wreck_hulk_codes():
		if _warm_hulks.has(code) and is_instance_valid(_warm_hulks.get(code)):
			continue
		if not stuck.is_empty() and stuck.has(A4P._res(code)):
			continue
		if _parked() or build_id != built or not is_instance_valid(props) or not keep_going.call():
			_hide_pending_hulks(pending_draw)
			return
		var stock: Dictionary = {}
		var key := SV.hull_asset_key(code) if stage_hulk_stock else ""
		if not key.is_empty():
			if _hulk_stock.has(key):
				stock = _hulk_stock[key]
				_hulk_stock.erase(key)
			else:
				stock = A4P.hulk_stock(code)
			if not stock.is_empty():
				if _hulk_stock.size() >= STAGE_HULK_LIMIT:
					_hulk_stock.erase(_hulk_stock.keys()[0])
				_hulk_stock[key] = stock
		var node := _make_hulk(code) if stock.is_empty() else A4P.hulk(code, stock)
		if node == null:
			continue
		_warm_hulks[code] = node
		if stock.get("drawn", false):
			node.hide()
			props.add_child(node)
			continue
		node.transform = Transform3D(Basis.from_scale(_hulk_scale(node)), props.to_local(at))
		props.add_child(node)
		BV.fit_hulk(node, at - Vector3.UP * 2.0)
		pending_draw.append({"code": code, "node": node, "stock": stock})
	if pending_draw.is_empty():
		return
	# Issue 1542: batch all un-drawn wreck hulks into one shared 2-frame warm draw instead of serial per-hulk fences.
	for i in 2:
		if headless:
			await get_tree().process_frame
		else:
			await RenderingServer.frame_post_draw
		if _parked() or build_id != built or not is_instance_valid(props) or not keep_going.call():
			_hide_pending_hulks(pending_draw)
			return
	for entry in pending_draw:
		var pn_v: Variant = entry["node"]
		if not is_instance_valid(pn_v):
			var stale_code := str(entry.get("code", ""))
			if not stale_code.is_empty() and _warm_hulks.has(stale_code) and not is_instance_valid(_warm_hulks.get(stale_code)):
				_warm_hulks.erase(stale_code)
			continue
		var pn: Node3D = pn_v as Node3D
		pn.hide()
		var st: Dictionary = entry["stock"]
		if not st.is_empty():
			st["drawn"] = true


# the faction of unit `id` ("" when the view has no such unit), so a ship that dies leaves its own faction's hulk
func _unit_faction(id: String) -> String:
	var base_id := id.trim_suffix(":bow")
	for u in VW.get("units", []):
		if u is Dictionary and str(u.get("id", "")) == base_id and u.get("fac") != null:
			return str(u["fac"])
	return ""


# the factions with ships in this battle (both sides), for the hulk draw
func _battle_factions() -> Array:
	var out: Array = []
	for u in VW.get("units", []):
		if u is Dictionary and u.get("fac") != null and not out.has(str(u["fac"])):
			out.append(str(u["fac"]))
	return out


# the biome's station kind (rules REGION_BIOME: rig, ring or spire), "" when the battle rolled none
func station_kind() -> String:
	var biome = WI.get("biome")
	return str(biome.get("station", "")) if biome is Dictionary else ""


func _station(c: Vector3, rng: RandomNumberGenerator, size := STATION_BIG_LEN, teaching := false, clearance := 0.0, cells: Array = [], warm := false) -> void:
	# The painted station for this cluster size, with the original hull below as a fallback. issue 1767: station_T2 on
	# every cluster, fitted inside the cluster's own hexes at its bearing (A4P.fit_scale), level and lifted in proportion.
	# The bearing is drawn first (A4P draws nothing, so the board's random stream is as before).
	var bearing := rng.randf() * 6.0
	var a4 := A4P.station(size, clearance, station_kind(), true, cells, HS, bearing)
	if a4 != null:
		var t2 := a4.has_meta("station_T2")
		bearing = float(a4.get_meta("station_bearing", bearing))   # a fitted T2's best turn (A4P.best_bearing)
		var attitude := Vector3(0, bearing, 0) if t2 else Vector3(0.06, bearing, 0.04)
		var k: float = a4.scale.x
		var offset := Vector3(0, 3, 0) * k
		if bool(a4.get_meta("station_outpost", false)):
			offset.y = A4P.lift_outpost(a4)
		if teaching and not t2:
			# Bank O1_37 into the triangular cluster at full scale and lift its low edge above the grid.
			attitude = Vector3(deg_to_rad(-63.0), deg_to_rad(65.0), 0.0)
			offset = Vector3(2.0, 13.0, 1.5)
		a4.transform = Transform3D(Basis.from_euler(attitude).scaled(Vector3.ONE * k), c + offset)
		_stage_station(a4, warm)
		return
	var p := "res://gen/hulls/O1_37.res"
	if not ResourceLoader.exists(p):
		return
	# the game's station (ships3d.js buildMeshStation): one structure across the station hexes, 46 long, lifted 3
	var mi := MeshInstance3D.new()
	mi.mesh = load(p)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.36, 0.38, 0.42)
	m.metallic = 0.55
	m.roughness = 0.5
	var src = (mi.mesh as Mesh).surface_get_material(0)
	if src is StandardMaterial3D:
		m.normal_enabled = (src as StandardMaterial3D).normal_enabled
		m.normal_texture = (src as StandardMaterial3D).normal_texture
		m.ao_enabled = (src as StandardMaterial3D).ao_enabled
		m.ao_texture = (src as StandardMaterial3D).ao_texture
		m.ao_texture_channel = (src as StandardMaterial3D).ao_texture_channel
	BattleLook.ao_floor(m)   # issue 3020 r3: the old O1_37's AO map bakes 0 in its pockets
	mi.material_override = m
	mi.transform = Transform3D(Basis.from_euler(Vector3(0.06, bearing, 0.04)).scaled(Vector3(size, size, -size)), c + Vector3(0, 3, 0))
	_stage_station(mi, warm)



func _stage_station(station: Node3D, warm: bool) -> void:
	if warm:
		_station_pending.append(station)
	else:
		_put_station(station)


func _put_station(station: Node3D) -> void:
	props.add_child(station)
	station.set_meta("board_station", true)
	if station.has_meta("station_T2") and BattleLook.post_fx_enabled("DECALS"):
		TerrainScorch.station(station)


func station_at(point: Vector3) -> Node3D:
	var nearest: Node3D
	var best := INF
	for node in props.get_children():
		if not node.has_meta("board_station"): continue
		var candidate := node as Node3D
		var distance := Vector2(point.x, point.z).distance_squared_to(
			Vector2(candidate.global_position.x, candidate.global_position.z))
		if distance < best:
			nearest = candidate
			best = distance
	return nearest


# R591 (issue 4266, superseding issue 1536): in a Hold battle the Navy relay beacon O3_11 stands upright (+Y) strictly
# centred at (h.x, y, h.z) directly beneath the gold hex with BEACON_TOP = -4.0 (safely below every warship keel at
# y = 0, zero hull clipping, zero altitude lift, excluded from solid and rest-pose obstacle inventories). Above it,
# a depth-softened vertical amber-gold collimated signal column (y = -4.0..+13.5) rises through the hex centre into a
# rotating overhead segmented capture crown (y = +13.2..+15.8, clear of WING = 10 strike craft, steady under Reduce
# Motion, zero collision box) reflecting Neutral, Player-held, Enemy-held and Contested Hold state, while one unshadowed
# low-range warm amber-gold OmniLight3D lights the O3_11 dish and occupying hulls without brightening neighbouring hexes.
const BEACON_SRC_LEN := HT.BEACON_SRC_LEN   # O3's length_world
static var BEACON_LEN: float = HT.beacon_length()   # through the one size law (below its knee; issue 2471)
const BEACON_TOP := -4.0
const RELAY_FLOW_TEX := "res://fx/textures/w2_weapon_flow.png"
const RELAY_BEAM_Y0 := -4.0
const RELAY_BEAM_Y1 := 13.5
const RELAY_BEAM_R := 1.45
const RELAY_CROWN_Y := 14.5
const RELAY_CROWN_R := 4.4
const RELAY_CROWN_H := 2.6   # spans y = +13.2..+15.8 (matching R591 / RULEBOOK 6.19, clear of WING = 10)
const RELAY_CROWN_SPIN := 0.32
const RELAY_LIGHT_Y := -2.5
const RELAY_LIGHT_RANGE := 20.0
const RELAY_LIGHT_ENERGY := 1.45
const RELAY_CONTESTED_HZ := 0.55   # WCAG 2.3.1 compliant slow breathing pulse (well below 3 Hz, RULEBOOK 6.2)
const RELAY_STATE_COLORS := {
	"neutral": Color(1.0, 0.78, 0.349),    # warm gold #ffc759
	"player": Color(0.54, 0.96, 0.74),     # bright mint-gold upward pulse
	"enemy": Color(0.84, 0.46, 0.96),      # violet-amber inward pulse
	"contested": Color(1.0, 0.62, 0.24),   # amber-gold slow breathing pulse
}
const RELAY_BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 state_col = vec3(1.0, 0.78, 0.349);
uniform float flow_dir = 1.0;
uniform float pulse_gain = 1.0;
uniform float flow_time = 0.0;
uniform float mesh_height = 17.5;
varying float beam_h;
void vertex() {
	// Normalized 0.0 (bottom) to 1.0 (top) from local VERTEX.y; CylinderMesh side UV.y runs 0..0.5 top-to-bottom.
	beam_h = clamp(VERTEX.y / max(mesh_height, 0.001) + 0.5, 0.0, 1.0);
}
void fragment() {
	vec2 uv_a = vec2(UV.x * 2.0, beam_h * 1.35 - flow_time * 0.26 * flow_dir);
	vec2 uv_b = vec2(UV.x * 3.0 + 0.37, beam_h * 2.2 - flow_time * 0.42 * flow_dir);
	vec3 fl_a = texture(flow_tex, uv_a).rgb;
	vec3 fl_b = texture(flow_tex, uv_b).rgb;
	float stream = 0.52 + 0.32 * fl_a.r + 0.16 * fl_b.g;
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float core = facing * facing;
	float sheath = smoothstep(0.08, 0.72, facing);
	float v_end = smoothstep(0.0, 0.14, beam_h) * (1.0 - smoothstep(0.86, 1.0, beam_h));
	float dz = texture(depth_tex, SCREEN_UV).r;
	float soft_hull = 1.0;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	if (dz < 0.999999) {
		vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dz * 2.0 - 1.0, 1.0);
		float scene_dist = -vp.z / vp.w;
		soft_hull = clamp((scene_dist + VERTEX.z) / 3.0, 0.0, 1.0);
	}
#else
	if (dz > 0.000001) {
		vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dz, 1.0);
		float scene_dist = -vp.z / vp.w;
		soft_hull = clamp((scene_dist + VERTEX.z) / 3.0, 0.0, 1.0);
	}
#endif
	float energy = (0.34 * sheath + 0.56 * core) * stream * v_end * soft_hull * pulse_gain;
	vec3 hot = mix(state_col, vec3(1.0, 0.96, 0.86), 0.36 * core);
	ALBEDO = hot * energy;
	ALPHA = clamp(energy * 0.62, 0.0, 0.78);
}
"""
const RELAY_CROWN_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 state_col = vec3(1.0, 0.78, 0.349);
uniform float flow_dir = 1.0;
uniform float pulse_gain = 1.0;
uniform float flow_time = 0.0;
uniform float mesh_height = 2.6;
varying float crown_h;
void vertex() {
	// Normalized 0.0 (bottom) to 1.0 (top) from local VERTEX.y so both top and bottom rails render cleanly.
	crown_h = clamp(VERTEX.y / max(mesh_height, 0.001) + 0.5, 0.0, 1.0);
}
void fragment() {
	vec2 fuv = vec2(UV.x * 3.0 - flow_time * 0.14 * flow_dir, crown_h * 1.2 - flow_time * 0.08 * flow_dir);
	vec3 fl = texture(flow_tex, fuv).rgb;
	float seg = fract(UV.x * 6.0);
	float arc = smoothstep(0.06, 0.13, seg) * (1.0 - smoothstep(0.87, 0.94, seg));
	float edge_v = smoothstep(0.0, 0.16, crown_h) * (1.0 - smoothstep(0.84, 1.0, crown_h));
	float rail = (1.0 - smoothstep(0.08, 0.22, crown_h)) + smoothstep(0.78, 0.92, crown_h);
	float band = 0.55 + 0.45 * (fl.r * 0.65 + fl.b * 0.35);
	float body = arc * (edge_v * 0.62 + clamp(rail, 0.0, 1.0) * 0.85) * band;
	if (body <= 0.01) { discard; }
	vec3 col = mix(state_col, vec3(1.0, 0.95, 0.84), clamp(rail, 0.0, 1.0) * 0.40);
	ALBEDO = col * (0.95 + 0.35 * fl.g) * pulse_gain;
	ALPHA = clamp(body * 0.84, 0.0, 0.92);
}
"""
var beacon_node: Node3D = null
var relay_fx: Node3D = null
var relay_beam: MeshInstance3D = null
var relay_crown: MeshInstance3D = null
var relay_light: OmniLight3D = null
var relay_state := "neutral"
var relay_reduce_motion := false
var relay_reduce_flashing := false
var _relay_beam_mat: ShaderMaterial = null
var _relay_crown_mat: ShaderMaterial = null
var _relay_flow_time := 0.0
var _relay_pulse_time := 0.0
var _relay_sync_rev := -1


func _clear_relay_refs() -> void:
	for node in [beacon_node, relay_fx]:
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	beacon_node = null
	relay_fx = null
	relay_beam = null
	relay_crown = null
	relay_light = null
	_relay_beam_mat = null
	_relay_crown_mat = null
	relay_state = "neutral"
	_relay_flow_time = 0.0
	_relay_pulse_time = 0.0
	_relay_sync_rev = -1


func _relay_reduce_motion() -> bool:
	if relay_reduce_motion:
		return true
	var p := get_parent()
	if p == null:
		return false
	var v: Variant = p.get("reduce_motion")
	return v is bool and v


func _relay_reduce_flashing() -> bool:
	if relay_reduce_flashing:
		return true
	var p := get_parent()
	if p == null:
		return false
	var v: Variant = p.get("reduce_flashing")
	return v is bool and v


# Live Hold ownership matching rules.gd (non-squadron alive ships within hex distance <= 1 of obj.hex).
func relay_hold_state(view: Dictionary = {}) -> String:
	var v: Dictionary = view if not view.is_empty() else VW
	var o = v.get("obj")
	if not (o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary):
		return "neutral"
	var hq := int(o["hex"]["q"])
	var hr := int(o["hex"]["r"])
	var has_p := false
	var has_e := false
	for u in v.get("units", []):
		if not (u is Dictionary):
			continue
		if bool(u.get("dead", false)) or bool(u.get("isSq", false)) or bool(u.get("squadron", false)):
			continue
		if str(u.get("cls", "")) == "Squadron":
			continue
		var d := _hdist(int(u.get("q", 0)), int(u.get("r", 0)), hq, hr)
		var foot = u.get("foot")
		if foot is Array:
			for cell in foot:
				if cell is Dictionary:
					d = mini(d, _hdist(int(cell.get("q", 0)), int(cell.get("r", 0)), hq, hr))
		if d <= 1:
			if str(u.get("side", "")) == "player":
				has_p = true
			elif str(u.get("side", "")) == "enemy":
				has_e = true
	if has_p and has_e:
		return "contested"
	if has_p:
		return "player"
	if has_e:
		return "enemy"
	return "neutral"


# Read the already-displayed battle view from parent (battle.gd updates V and _v_rev only in _sync() after playback
# finishes, never ahead of _play_batch animation). Falls back to VW when standalone.
func _displayed_relay_view() -> Dictionary:
	var p := get_parent()
	if p != null:
		var dv: Variant = p.get("V")
		if dv is Dictionary and not (dv as Dictionary).is_empty():
			return dv as Dictionary
	return VW


func update_relay_state(state_or_view: Variant = null) -> String:
	if state_or_view is String and RELAY_STATE_COLORS.has(state_or_view):
		relay_state = state_or_view
	elif state_or_view is Dictionary:
		relay_state = relay_hold_state(state_or_view)
	else:
		relay_state = relay_hold_state(_displayed_relay_view())
	_apply_relay_visuals()
	return relay_state


func _relay_pulse_gain() -> float:
	if relay_state == "contested":
		var amp := 0.12 if (_relay_reduce_flashing() or _relay_reduce_motion()) else 0.26
		return 1.0 + amp * sin(_relay_pulse_time * TAU * RELAY_CONTESTED_HZ)
	if relay_state == "player":
		return 1.12
	if relay_state == "enemy":
		return 1.06
	return 1.0


func _apply_relay_visuals() -> void:
	var col: Color = RELAY_STATE_COLORS[relay_state] if RELAY_STATE_COLORS.has(relay_state) else RELAY_STATE_COLORS["neutral"]
	var col_v := Vector3(col.r, col.g, col.b)
	var flow_dir := -1.0 if relay_state == "enemy" else 1.0
	var gain := _relay_pulse_gain()
	if _relay_beam_mat != null:
		_relay_beam_mat.set_shader_parameter("state_col", col_v)
		_relay_beam_mat.set_shader_parameter("flow_dir", flow_dir)
		_relay_beam_mat.set_shader_parameter("pulse_gain", gain)
		_relay_beam_mat.set_shader_parameter("flow_time", _relay_flow_time)
	if _relay_crown_mat != null:
		_relay_crown_mat.set_shader_parameter("state_col", col_v)
		_relay_crown_mat.set_shader_parameter("flow_dir", flow_dir)
		_relay_crown_mat.set_shader_parameter("pulse_gain", gain)
		_relay_crown_mat.set_shader_parameter("flow_time", _relay_flow_time)
	if is_instance_valid(relay_light):
		var light_col: Color = RELAY_STATE_COLORS["neutral"].lerp(col, 0.35)
		relay_light.light_color = light_col
		relay_light.light_energy = RELAY_LIGHT_ENERGY * lerpf(0.92, 1.08, clampf((gain - 0.74) / 0.52, 0.0, 1.0))


func _tick_relay(dt: float) -> void:
	if not is_instance_valid(relay_fx):
		return
	var p := get_parent()
	if p != null:
		var rev_v: Variant = p.get("_v_rev")
		if rev_v is int and rev_v != _relay_sync_rev:
			_relay_sync_rev = rev_v
			var dv: Variant = p.get("V")
			if dv is Dictionary and not (dv as Dictionary).is_empty():
				relay_state = relay_hold_state(dv as Dictionary)
	var calm := _relay_reduce_motion()
	if not calm:
		_relay_flow_time += dt
		if is_instance_valid(relay_crown):
			relay_crown.rotate_y(RELAY_CROWN_SPIN * dt)
	_relay_pulse_time += dt
	_apply_relay_visuals()


func _build_relay_fx(h: Vector3) -> void:
	var root_fx := Node3D.new()
	root_fx.name = "relay_signal_rig"
	root_fx.position = Vector3(h.x, 0.0, h.z)
	props.add_child(root_fx)
	relay_fx = root_fx

	var beam_mat := ShaderMaterial.new()
	beam_mat.shader = FX_HULL.shared_shader(RELAY_BEAM_SHADER, "relay signal column")
	beam_mat.set_shader_parameter("flow_tex", load(RELAY_FLOW_TEX))
	beam_mat.set_shader_parameter("mesh_height", RELAY_BEAM_Y1 - RELAY_BEAM_Y0)
	beam_mat.render_priority = 1
	var beam_mesh := CylinderMesh.new()
	beam_mesh.top_radius = RELAY_BEAM_R
	beam_mesh.bottom_radius = RELAY_BEAM_R * 1.15
	beam_mesh.height = RELAY_BEAM_Y1 - RELAY_BEAM_Y0
	beam_mesh.radial_segments = 24
	beam_mesh.rings = 1
	beam_mesh.cap_top = false
	beam_mesh.cap_bottom = false
	var beam := MeshInstance3D.new()
	beam.name = "relay_signal_column"
	beam.mesh = beam_mesh
	beam.material_override = beam_mat
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.position = Vector3(0.0, (RELAY_BEAM_Y0 + RELAY_BEAM_Y1) * 0.5, 0.0)
	root_fx.add_child(beam)
	relay_beam = beam
	_relay_beam_mat = beam_mat

	var crown_mat := ShaderMaterial.new()
	crown_mat.shader = FX_HULL.shared_shader(RELAY_CROWN_SHADER, "relay capture crown")
	crown_mat.set_shader_parameter("flow_tex", load(RELAY_FLOW_TEX))
	crown_mat.set_shader_parameter("mesh_height", RELAY_CROWN_H)
	crown_mat.render_priority = 2
	var crown_mesh := CylinderMesh.new()
	crown_mesh.top_radius = RELAY_CROWN_R
	crown_mesh.bottom_radius = RELAY_CROWN_R * 0.90
	crown_mesh.height = RELAY_CROWN_H
	crown_mesh.radial_segments = 48
	crown_mesh.rings = 1
	crown_mesh.cap_top = false
	crown_mesh.cap_bottom = false
	var crown := MeshInstance3D.new()
	crown.name = "relay_capture_crown"
	crown.mesh = crown_mesh
	crown.material_override = crown_mat
	crown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	crown.position = Vector3(0.0, RELAY_CROWN_Y, 0.0)
	root_fx.add_child(crown)
	relay_crown = crown
	_relay_crown_mat = crown_mat

	var light := OmniLight3D.new()
	light.name = "relay_light"
	light.light_color = RELAY_STATE_COLORS["neutral"]
	light.light_energy = RELAY_LIGHT_ENERGY
	light.omni_range = RELAY_LIGHT_RANGE
	light.omni_attenuation = 1.8
	light.shadow_enabled = false
	light.light_volumetric_fog_energy = 0.0
	light.position = Vector3(0.0, RELAY_LIGHT_Y, 0.0)
	root_fx.add_child(light)
	relay_light = light

	var p := get_parent()
	if p != null:
		var rev_v: Variant = p.get("_v_rev")
		if rev_v is int:
			_relay_sync_rev = rev_v
	relay_state = relay_hold_state(_displayed_relay_view())
	_apply_relay_visuals()


func _beacon() -> void:
	_clear_relay_refs()
	var o = VW.get("obj")
	if not (o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary):
		return
	var h := hex_world(float(o["hex"]["q"]), float(o["hex"]["r"]), 0.0)
	_build_relay_fx(h)
	var t0 := Time.get_ticks_usec()
	var n := A4P.beacon(BEACON_LEN)
	if n == null:
		return
	print("[board] relay beacon ready in %.1f ms (threaded prefetch collected, R591)" % ((Time.get_ticks_usec() - t0) / 1000.0))
	# R591: stand O3_11 upright (+Y) with its lens (+X) aimed straight up into the signal column,
	# strictly centred at (h.x, y, h.z) with top at BEACON_TOP = -4.0 below all warship keels.
	var basis := Basis(Vector3.BACK, PI / 2.0)
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D(basis, Vector3.ZERO) * _rel_to(mi as Node3D, n)
		var bb: AABB = xf * (mi as MeshInstance3D).get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	var drop := BEACON_TOP - box.end.y
	n.transform = Transform3D(basis, Vector3(h.x - box.get_center().x, drop, h.z - box.get_center().z))
	props.add_child(n)
	beacon_node = n


# Council item 23 (issue 1403): "I cannot find the relay". The hold hex carries a gold RELAY name on the board, drawn over
# the ships and the beacon at a fixed size on screen (readable zoomed out), at the hex's far edge so a ship holding the hex
# does not cover it. Built with or without the O3_11 beacon. Picture only; the rules place nothing there.
const RELAY_LABEL_TEXT := "RELAY"
const RELAY_LABEL_COL := Color(1.0, 0.78, 0.35)   # line_style edge_hold, the relay hex's own outline gold
var relay_label: Label3D = null


func _relay_label() -> void:
	relay_label = null
	var o = VW.get("obj")
	if not (o is Dictionary and str(o.get("type", "")) == "hold" and o.get("hex") is Dictionary):
		return
	var l := Label3D.new()
	l.name = "relay_label"
	l.text = RELAY_LABEL_TEXT
	l.font = GS.bold()   # issue 4457: Big Shoulders Display, the game's head face (R436)
	l.font_size = 40
	l.outline_size = 12
	l.pixel_size = 0.0005
	l.fixed_size = true
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.double_sided = true
	l.modulate = RELAY_LABEL_COL
	l.outline_modulate = Color(0.05, 0.04, 0.02, 0.85)
	l.render_priority = 2
	relay_label = l
	_seat_relay_label(true)
	props.add_child(l)


# The name stands on the hex's far edge, or hangs from its near edge.
func _seat_relay_label(far: bool) -> void:
	var h: Dictionary = VW["obj"]["hex"]
	relay_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM if far else VERTICAL_ALIGNMENT_TOP
	relay_label.position = hex_world(float(h["q"]), float(h["r"]), 0.4) + Vector3(0.0, 0.0, HS * (-0.55 if far else 0.55))


# Issue 4302: the RELAY name never runs under a HUD panel. It stands on the hex's far edge, moves to the near edge when a
# panel covers the far one, and steps aside when neither is clear (the gold edge marker then points to the hex).
func place_relay_label(cam: Camera3D, covers: Array[Rect2]) -> void:
	if not is_instance_valid(relay_label):
		return
	if not show_zones:
		relay_label.visible = false
		return
	for far in [true, false]:
		_seat_relay_label(far)
		var box := relay_label_rect(cam)
		if not covers.any(func(r: Rect2) -> bool: return r.intersects(box)):
			relay_label.visible = true
			return
	_seat_relay_label(true)
	relay_label.visible = false


# The name's rectangle on screen. A fixed-size label keeps the size it would have one unit from the camera.
func relay_label_rect(cam: Camera3D) -> Rect2:
	var per_unit := cam.get_viewport().get_visible_rect().size.y / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))
	var box := relay_label.get_aabb()
	var at := cam.unproject_position(relay_label.global_position)
	return Rect2(at.x + box.position.x * per_unit, at.y - box.end.y * per_unit, box.size.x * per_unit, box.size.y * per_unit)


# The battle camera's opening view (scenes/battle/battle.gd _begin uses this): it looks at a point 30% of the way from the
# player's fleet centre to the enemy's, from home_r away (the fleets' distance * 0.75, 130 to 210).
func home_view(units: Array) -> Dictionary:
	var pc := Vector3.ZERO
	var ec := Vector3.ZERO
	var np := 0
	var ne := 0
	for u in units:
		if str(u.get("side", "")) == "player":
			pc += hex_world(u["q"], u["r"])
			np += 1
		else:
			ec += hex_world(u["q"], u["r"])
			ne += 1
	pc /= maxf(1.0, np)
	ec = ec / maxf(1.0, ne) if ne > 0 else pc
	var target := pc.lerp(ec, 0.3)
	target.y = 0.0
	return {"target": target, "r": clampf(pc.distance_to(ec) * 0.75, 130.0, 210.0)}


# a node's transform relative to an ancestor (before either is in the tree)
static func _rel_to(node: Node3D, ancestor: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var p: Node = node
	while p != null and p != ancestor:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


func _planet() -> void:
	var meta = VW.get("map")
	if not (meta is Dictionary) or not meta.has("planet"):
		return
	var pl = meta["planet"]
	if not (pl is Dictionary) or not pl.has("q"):
		return
	# battle.js planetEdge: R * 1.5 * HEX_S + HEX_S / 2
	var rad: float = float(pl.get("R", PLANET_R_DEFAULT)) * PLANET_EDGE_K * HS + HS * 0.5 if pl.has("R") else 40.0
	var sp := SphereMesh.new()
	sp.radius = rad
	sp.height = rad * 2.0
	sp.radial_segments = 192   # issue 1765: a smooth limb when the planet fills half the frame
	sp.rings = 96
	var mi := MeshInstance3D.new()
	mi.mesh = sp
	# Keep the map's radius and sink 78% of it. At radius 50: centre -39, cap 11, board-plane chord about 63.
	mi.position = hex_world(pl.q, pl.r, -rad * 0.78)
	props.add_child(mi)
	planet_node = mi
	# Issue 1765 (R419, Planets V2): the planet's surface comes from world_planet.gd. Rocky and barren worlds draw the
	# authored 8K R01 relief, turned and tinted per battle; terran, ice and volcanic worlds bake a 4K surface with a
	# relief map. The campaign map's icon shader is no longer used here.
	var seed_v := int(WI.get("seed", 1)) if WI.get("seed") != null else 1
	var look_kind: int = PLANET_LOOKS[posmod(seed_v, PLANET_LOOKS.size())]
	# Issue 1434 (LOAD32): the rocky and barren looks draw the two 8K R01 maps, 853 MB with mips, uploaded in one frame
	# whatever thread asks (682 ms of a 910 ms cold title frame, 914 ms warm). Under the title menu there is no loading
	# cover to hide that, so the title's board takes the next baked look (4K maps) unless this run already holds R01.
	if title_backdrop and not PL.r01_uploaded():
		var at := posmod(seed_v, PLANET_LOOKS.size())
		for i in PLANET_LOOKS.size():
			var k: int = PLANET_LOOKS[(at + i) % PLANET_LOOKS.size()]
			if PL.uses_r01(k): continue
			look_kind = k
			break
	var sun := mi.position + sun_dir.normalized() * 100000.0
	var shell := MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = rad * 1.03
	ss.height = rad * 2.06
	ss.radial_segments = 128
	ss.rings = 64
	shell.mesh = ss
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.position = mi.position
	props.add_child(shell)
	planet_pending = true
	planet_t0 = Time.get_ticks_msec()
	planet_ready_ms = -1
	mi.set_meta("planet_look", look_kind)
	var gen := built
	await PL.install_board(mi, shell, look_kind, seed_v, sun, title_backdrop)
	if built == gen:
		planet_pending = false   # an older build's install never clears a newer build's wait
		planet_ready_ms = Time.get_ticks_msec() - planet_t0   # Neon item 7: when the planet itself finished


# Issue 4557: the battle's own Hollow Sun, from the world beside this board (world.gd _sync_sun). It is only placed once the board
# is built, so the planet turns to it here; on a kept stage battle.gd first puts sun_dir back to the plain key each battle.
func set_sun_dir(dir: Vector3) -> void:
	if dir.is_zero_approx():
		return
	sun_dir = dir.normalized()
	if is_instance_valid(planet_node):
		PL.set_board_sun(planet_node, sun_dir)


# issue 1519: a left battle stays in the tree switched off (PROCESS_MODE_DISABLED) while main.gd frees it in slices
# behind the title; its awaits still wake there, so a build or wait under way stops as it would out of the tree
func _parked() -> bool:
	return Parked.is_parked(self)


# Issue 1765: the battle's loading cover waits for the board planet's maps. The maps start loading when the board is
# built, alongside the world's bakes, so the 20 s cap counts from then, not after the world is ready (Artoo, PR 1776).
# Maps that miss the cover are never swapped in mid-battle (a late 4K or 8K upload would hitch the first turns): the
# planet keeps its lit stand-in for this battle, and the finished bake stays cached for the next.
func wait_planet() -> void:
	while planet_pending and Time.get_ticks_msec() - planet_t0 < 20000:
		await get_tree().process_frame
		if _parked(): return   # issue 1434: a left battle waits two draws out of the tree before its free
	if planet_pending and is_instance_valid(planet_node):
		planet_node.set_meta("planet_frozen", true)
		push_warning("[planet] board planet maps missed the loading cover; the stand-in stays for this battle")
	if is_instance_valid(planet_node):
		# the PC load proof reads this line (issue 1765)
		# Neon item 7: the planet's own ready time, not when the battle got round to asking (it waits on the world first)
		print("[planet] board planet ready in %d ms after board build (cover asked at %d ms): %s, look %s%s; video memory %.0f MB, static memory peak %.0f MB" % [
			planet_ready_ms if planet_ready_ms >= 0 else Time.get_ticks_msec() - planet_t0, Time.get_ticks_msec() - planet_t0, str(planet_node.get_meta("planet_code", "stand-in")),
			str(planet_node.get_meta("planet_look", "?")), ", FROZEN (missed the cover)" if planet_node.get_meta("planet_frozen", false) else "",
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, OS.get_static_memory_peak_usage() / 1048576.0])


# issue 1236: a dead cruiser or capital's hex became a wreck in the rules ("wreck" event). The board marks it as it marks
# a wreck the map started with: the hex joins the blocked terrain (its edge shows with the grid, Z, as every rock and
# hulk hex does), with the same scatter of torn rock and plate, and the ship's own pieces settle inside it (fx_death
# _leash). hull: also lay the map's burnt hulk there, for a death that left no pieces (or a battle without the effects).
func add_wreck(id: String, q: int, r: int, hull := false, fac := "") -> void:
	if _put_wreck(id, q, r, hull, fac):
		_rebuild_edges()


func add_wreck_pair(id: String, stern: Vector2i, bow: Vector2i, fac: String) -> void:
	# Place both cells before testing freshness so a new stern never skips the bow.
	var stern_fresh := _put_wreck(id, stern.x, stern.y, false, fac)
	var bow_fresh := _put_wreck(id + ":bow", bow.x, bow.y, false, fac)
	if stern_fresh or bow_fresh:
		_rebuild_edges()


func _put_wreck(id: String, q: int, r: int, hull: bool, fac: String) -> bool:
	var k := key(q, r)
	if not index.has(k):
		return false
	var T: Dictionary = VW.get("terrain", {}) if VW.get("terrain") is Dictionary else {}
	VW["terrain"] = T
	var fresh := not wrecks.has(id)
	wrecks[id] = k
	T[k] = "hulk"
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("wreck|%s|%s" % [id, k])
	var c := hex_world(q, r)
	var faction := fac if fac != "" else _unit_faction(id)
	if hull and not wreck_hulls.has(id):
		wreck_hulls[id] = true
		faction = _hulk(c, rng, faction)
	if fresh:
		_hulk_bits(c, rng, faction)
	return fresh


func _rebuild_edges() -> void:
	for n in [edges, gas_edges, hazard_edges, solid_edges, cover_edges, hover_edges]:
		if is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_terrain_edges()
	_edge_gains(BL.spec())


# Issue 1446: the strip at the board edge where the next reinforcements come in, shown from the warning round until
# they land (battle_api arrival_strip). keys: "q,r" -> true; side "enemy" or "player"; an empty dictionary clears it.
# Its own mesh in the shared line style, with the slow shimmer of the other zone edges, shown in every board look.
# Issue 4137: its hexes also carry chevrons pointing into the board, so the strip reads as a way in and never as the
# amber rim of something solid.
const CHEVRON := Vector2(2.6, 3.6)   # a chevron's length along its point and the reach of each arm to the side
const CHEVRON_AHEAD := 1.9           # each of the two sits this far ahead of or behind the hex's middle
var arrival_edge: MeshInstance3D
var arrival_key := ""
var pursuit_edge: MeshInstance3D
var pursuit_key := ""


# Issue 4632: build queues the old children, while a kept stage frees them before reset.
# Continue can ask for exactly the same strips on this same board.
func _clear_strips() -> void:
	set_arrival({})
	set_pursuit({})
	set_reach({})
	outline_key = ""


# Untyped so a reference to a freed child can reach is_instance_valid().
func _strip_live(edge) -> bool:
	return is_instance_valid(edge) and not edge.is_queued_for_deletion() and edge.get_parent() == self and edge.mesh != null


func set_pursuit(keys: Dictionary) -> void:
	var next := ",".join(PackedStringArray(keys.keys()))
	if pursuit_key == next and (keys.is_empty() or _strip_live(pursuit_edge)):
		return
	pursuit_key = next
	if is_instance_valid(pursuit_edge): pursuit_edge.queue_free()
	pursuit_edge = null
	if not keys.is_empty():
		pursuit_edge = _edge_mesh(self, "ArrivalEdgeRear", LS.material(true), keys,
			LS.ROLE["edge_arrive_enemy"], _inward_of(keys))
		pursuit_edge.visible = show_arrival


func set_arrival(keys: Dictionary, side := "enemy") -> void:
	var k := side + "|" + ",".join(PackedStringArray(keys.keys()))
	if keys.is_empty():
		k = ""
	if k == arrival_key and (keys.is_empty() or _strip_live(arrival_edge)):
		return
	arrival_key = k
	if is_instance_valid(arrival_edge):
		arrival_edge.queue_free()
	arrival_edge = null
	if keys.is_empty():
		return
	arrival_edge = _edge_mesh(self, "ArrivalEdge", LS.material(true), keys,
		LS.ROLE["edge_arrive_enemy" if side == "enemy" else "edge_arrive_ally"], _inward_of(keys))
	arrival_edge.visible = show_arrival


# issue 1446: the outline of every hex an inspected enemy can reach next turn (one edge around the area, never a fill,
# so it still reads as a shape when the enemy can reach most of the board)
var reach_edge: MeshInstance3D
var reach_key := ""


func set_reach(keys: Dictionary) -> void:
	var k := ",".join(PackedStringArray(keys.keys())) if not keys.is_empty() else ""
	if k == reach_key and (keys.is_empty() or _strip_live(reach_edge)):
		return
	reach_key = k
	if is_instance_valid(reach_edge):
		reach_edge.queue_free()
	reach_edge = null
	if keys.is_empty():
		return
	reach_edge = _edge_mesh(self, "ReachEdge", LS.material(true), keys, LS.ROLE["edge_reach_enemy"])


# area (issue 3111 run 2, Ryan Dec 11 polish): every cell of a map hole the blocked line crosses, a subtle perimeter rim
# around the stronger on-line blockers, so a station's whole blocking area shows without overpowering the 3D scene
func show_blockers(hexes: Array, area: Array = []) -> void:
	if not is_instance_valid(blocker_highlights): return
	for child in blocker_highlights.get_children():
		blocker_highlights.remove_child(child)
		child.queue_free()
	var on_line := {}
	for h in hexes: on_line[key(h["q"], h["r"])] = true
	var faint: Color = LS.ROLE["blocker"]
	faint.a = 0.26
	var line_col: Color = LS.ROLE["blocker"]
	line_col.a = 0.78
	for h in area:
		if not on_line.has(key(h["q"], h["r"])): BV.outline(blocker_highlights, hex_world(h["q"], h["r"]), faint, 0.34, true, 0)
	for h in hexes:
		BV.outline(blocker_highlights, hex_world(h["q"], h["r"]), line_col, 0.56, true, 1)
