extends SceneTree
# Issue 4137 (Phase 2C-C, Refs #3978): the board tells the truth about where a ship is and what it can enter.
#   height: no live hull rests or flies with its centre under the plane. The fast and the exact altitude solver agree to
#     the last digit, a raised ship can still come all the way down, and a crossed enemy is passed over its top.
#   storms: a bolt shows nothing between strikes, and each strike is a new branch in a new place inside its storm hex.
#   kit scraps: drifting wreck pieces stay matte, dark and cold whatever paint they wear.
#   blocked hexes: bare ground carries a dark hatched plate. Only the dead star has a permanent rim.
#   arrivals: the reinforcement strip carries chevrons pointing into the board.

const GUARD := preload("res://tools/ci/check_guard.gd")
const ALT := preload("res://render/altitude_band.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const BV := preload("res://world/blocker_visuals.gd")
const HT := preload("res://render/hull_table.gd")
const LIVING := preload("res://world/world_living.gd")
const LS := preload("res://render/line_style.gd")
const SV := preload("res://render/ship_view.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const DT := 1.0 / 60.0
const VERTS_PER_LINE := 6
const CHEVRON_LINES := 8   # two chevrons, two arms each, every arm drawn from both sides

class StubTables extends RefCounted:
	var BLOCKING := {"rock": 1, "hulk": 1, "planet": 1, "station": 1}

class StubRules extends RefCounted:
	var R := StubTables.new()
	var v := {}
	func view() -> Dictionary:
		return v

var failures := 0


func _init() -> void:
	OS.set_environment("VS_IDLE_MOTION", "0")   # the flights below need a still hull, as movement_playback_check does
	GUARD.arm(self, "board_truth_4137_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _run() -> void:
	_resting_floor()
	_solver_parity()
	_flights()
	_storm()
	_scraps()
	_stub_board()
	await _real_board("planet", {"shape": "dense", "map": "planet"})   # an open board cuts the planet's hexes off
	await _real_board("deadstar", {"shape": "deadstar", "map": "open"})
	print("board_truth_4137_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- height
func _resting_floor() -> void:
	var half := Vector3(8.0, 2.0, 3.0)
	var rock := {"pos": Vector3(0, 2.5, 0), "yaw": 0.0, "half": Vector3(4, 4, 4)}
	var up := 2.5 + 4.0 + 2.0 + ALT.CLEAR_MARGIN
	var band: float = ALT.resting_band(Vector3.ZERO, 0.0, half, 0.0, 0.0, [rock], false)
	_check(is_equal_approx(band, up), "a hull over a rock drawn at +2.5 rests at %.2f, want %.2f (the shorter way down was %.2f)" % [band, up, 2.5 - 6.08])
	_check(ALT.resting_band(Vector3.ZERO, 0.0, half, 0.0, -9.0, [], false) == 0.0, "open space never takes a band under the plane")
	for lift: float in [-1.0, 0.0, 1.5]:
		for y: float in [-8.0, -4.0, 0.0, 2.5, 6.0]:
			rock.pos.y = y
			var got: float = ALT.resting_band(Vector3.ZERO, 0.4, half, lift, 0.0, [rock], false)
			_check(got >= 0.0, "a rock at %.1f rests a hull of lift %.1f at %.2f, under the plane" % [y, lift, got])


# The fast (broadphase) solver against the exact one, over seeded crowds. Same heights, and never under the floor.
func _solver_parity() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4137
	var lifted := 0
	var descents := 0
	for run in 48:
		var band := 0.0 if run % 3 == 0 else r.randf_range(1.0, 9.0)
		var half := Vector3(r.randf_range(4, 14), r.randf_range(1, 3), r.randf_range(2, 5))
		var boxes: Array = []
		for _b in 4:
			boxes.append({"pos": Vector3(r.randf_range(22, 78), r.randf_range(-5, 5), r.randf_range(-12, 12)), "yaw": r.randf() * TAU,
				"half": Vector3(r.randf_range(3, 8), r.randf_range(1, 4), r.randf_range(2, 5))})
		# every third route asks for a dive in the middle, as the battle's old pass marker did
		var dive := -11.0 if run % 3 == 1 else 0.0
		var exact := func(t: float) -> Array: return [Vector3(t * 25.0, lerpf(dive * sin(PI * t / 4.0), -band, t / 4.0), 0.0), 0.0]
		var fast := func(t: float) -> Array: return [exact.call(t)[0], 0.0, 1.0, 0.0]
		var slow_sol: Dictionary = ALT.clearance_profile(exact, 4.0, half, band, boxes, INF, Callable(), -band)
		var fast_sol: Dictionary = ALT.clearance_profile(exact, 4.0, half, band, boxes, INF, fast, -band)
		var h: PackedFloat32Array = slow_sol.height
		_check(h == fast_sol.height and slow_sol.lead == fast_sol.lead, "run %d: the fast solver differs from the exact one" % run)
		if h.is_empty():
			_check(band == 0.0 and dive == 0.0, "run %d: no height curve for a route that changes height" % run)
			continue
		var low := INF
		for y in h:
			low = minf(low, band + y)
		_check(low >= -1e-4, "run %d: the flight sinks to %.3f" % [run, low])
		if h[-1] <= -band + 1e-4 and band > 0.0:
			descents += 1
		for y in h:
			if band + y > band + 0.5:
				lifted += 1
				break
	_check(descents >= 10 and lifted >= 10, "the seeded crowds cover descents to the plane (%d) and climbs (%d)" % [descents, lifted])


# The real ship view: a marked dive under an enemy, a raised hull coming home, and the boarding trim.
func _flights() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var battle: Node3D = BATTLE.new()
	battle.board = BOARD.new()
	battle.path_line = MeshInstance3D.new()
	world.add_child(battle.path_line)
	var u := _unit("crosser", "Frigate", 0, "player", 0.46)
	var sv := _ship(battle, world, u)
	var target := _ship(battle, world, _unit("crossed", "Battleship", 3, "enemy", 0.97))
	var path: Array = []
	for q in range(1, 7):
		path.append({"q": q, "r": 0, "f": 0})
	path[2]["over"] = -1
	_check(battle._pass_height(sv, -1.0, 3, 0) < 0.0, "fixture: the battle still marks the crossing as a dive")
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var line: PackedVector3Array = battle._preview_flight(u, path, false).points
	var mid: Vector3 = battle.board.hex_world(3, 0)
	var top: float = target.visual_position().y + target.flight_half.y
	var line_low := INF
	for p in line:
		if absf(p.x - mid.x) < 0.6:
			line_low = minf(line_low, p.y)
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var low := INF
	var over := INF
	for _f in 900:
		if not sv.burning():
			break
		sv._step_motion(DT)
		low = minf(low, sv.visual_position().y - sv.hull_lift)
		if absf(sv.position.x - mid.x) < 0.6:
			over = minf(over, sv.visual_position().y - sv.flight_half.y)
	_check(low >= -1e-3, "the crossing sinks to %.3f" % low)
	_check(over >= top, "the crossing's keel is at %.2f over the enemy, want above its top %.2f" % [over, top])
	_check(line_low >= top, "the preview line crosses at %.2f, want above the enemy's top %.2f" % [line_low, top])
	_check(absf(sv.band_y) < 1e-3, "the crossing ends back on the plane (band %.3f)" % sv.band_y)

	# raised enemy crossing: an enemy raised to band 15 makes _pass_height return 0, yet the crossing still routes over its top
	sv.snap_to(battle.board.hex_world(0, 0), 0.0)
	sv.band_y = 0.0
	target.band_y = 15.0
	_check(battle._pass_height(sv, -1.0, 3, 0) == 0.0, "fixture: a raised enemy at band 15 produces a zero _pass_height marker")
	var raised_data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var raised_line: PackedVector3Array = battle._preview_flight(u, path, false).points
	var raised_top: float = target.visual_position().y + target.flight_half.y
	_check(raised_top >= 17.50 - 1e-3, "fixture: raised enemy top is %.2f, want >= 17.50" % raised_top)
	var raised_line_low := INF
	for p in raised_line:
		if absf(p.x - mid.x) < 0.6:
			raised_line_low = minf(raised_line_low, p.y)
	sv.play_glide(raised_data.steps, raised_data.unit_s, raised_data.opts)
	var raised_low := INF
	var raised_over := INF
	for _f in 1200:
		if not sv.burning():
			break
		sv._step_motion(DT)
		raised_low = minf(raised_low, sv.visual_position().y - sv.hull_lift)
		if absf(sv.position.x - mid.x) < 0.6:
			raised_over = minf(raised_over, sv.visual_position().y - sv.flight_half.y)
	_check(raised_low >= -1e-3, "the raised-enemy crossing sinks to %.3f" % raised_low)
	_check(raised_over > raised_top and raised_over > 17.50, "the raised-enemy crossing keel is at %.2f, want above raised top %.2f" % [raised_over, raised_top])
	_check(raised_line_low > raised_top and raised_line_low > 17.50, "the raised-enemy preview crosses at %.2f, want above raised top %.2f" % [raised_line_low, raised_top])
	_check(absf(sv.band_y) < 1e-3, "the raised-enemy crossing ends back on the plane (band %.3f)" % sv.band_y)
	target.band_y = 0.0

	# a hull that rested high over something flies home to the plane, not back to its old height
	sv.snap_to(battle.board.hex_world(0, 3), 0.0)
	sv.band_y = 7.0
	var home: Array = []
	for q in range(1, 6):
		home.append({"q": q, "r": 3, "f": 0})
	data = battle._glide_plan_data(sv, u, home, false)
	sv.play_glide(data.steps, data.unit_s, data.opts)
	for _f in 900:
		if not sv.burning():
			break
		sv._step_motion(DT)
	_check(absf(sv.band_y) < 1e-3, "a raised hull comes down to the plane (band %.3f)" % sv.band_y)

	for band: float in [0.0, 6.0]:
		sv.band_y = band
		sv.elev = 0.0
		sv.elev_target = -20.0   # a target far below, as a breach beside a low hull asks for
		var trim_low := INF
		for _f in 240:
			sv._step_motion(DT)
			trim_low = minf(trim_low, sv.band_y + sv.elev)
		_check(trim_low >= -1e-4 and trim_low < 0.1, "a boarding trim from band %.1f goes to %.3f, want the plane and no lower" % [band, trim_low])
	battle.views.clear()
	battle.VU.clear()
	battle.board.free()
	battle.free()
	world.free()


func _unit(id: String, cls: String, q: int, side: String, size: float) -> Dictionary:
	return {"id": id, "fac": "sunward", "cls": cls, "q": q, "r": 0, "facing": 0, "size": size, "side": side, "dead": false, "squadron": false}


# a fitted box hull in the battle's own tables, as scenes/battle/test/movement_playback_check.gd builds one
func _ship(battle: Node3D, world: Node3D, u: Dictionary) -> Node3D:
	var sv := SV.new()
	world.add_child(sv)
	sv.u = u
	sv.code = HT.code_for(u.fac, u.cls)
	sv.fac = u.fac
	sv.tp = THRUST.of(u.fac)
	sv.L = HT.drawn_length(sv.code, u.cls)
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	(mi.mesh as BoxMesh).size = Vector3(1.0, 0.25, 0.35)
	sv.hull.add_child(mi)
	sv.meshes.append(mi)
	sv._fit()
	sv._ring()
	sv.snap_to(battle.board.hex_world(u.q, u.r), SV.yaw_of(u.facing))
	sv.set_process(false)
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	battle._set_rest_band(u, sv)
	return sv


# ---------------------------------------------------------------- storms (nebula_storm_3129_check runs the live cascade)
func _storm() -> void:
	_check(LIVING.FILAMENT_IDLE == 0.0, "a storm bolt's idle strength is %.3f, want 0.0" % LIVING.FILAMENT_IDLE)
	var living := LIVING.new()
	living._strike_rng.seed = 4137
	var near: Array[Vector3] = [Vector3(17.32, 0, 0), Vector3(8.66, 0, 15)]
	var slot: Dictionary = LIVING._filament_shape(living._strike_rng, Vector3.ZERO, near, 0.0, 1.0, 0.25)
	slot.merge({"home": Vector3.ZERO, "near": near, "strikes": 0})
	var seeds := {}
	var places := {}
	var rows := {}
	var inside := true
	var repeats := 0
	var taken: Array[Vector3] = []
	for _i in 60:
		var was := int(float(slot.seed) * 4.0)
		living._roll_strike(slot, taken)
		var row := int(float(slot.seed) * 4.0)
		repeats += 1 if row == was else 0
		rows[row] = true
		seeds[slot.seed] = true
		places[(slot.pos as Vector3).snapped(Vector3.ONE * 0.01)] = true
		inside = inside and Vector2(slot.pos.x, slot.pos.z).length() < BOARD.HS * sqrt(3.0) * 0.5 and slot.seed >= 0.0 and slot.seed < 1.0
	_check(seeds.size() == 60 and places.size() == 60 and rows.size() == 4 and repeats == 0,
		"60 strikes drew %d seeds, %d places and %d braid rows, with %d rows repeated" % [seeds.size(), places.size(), rows.size(), repeats])
	_check(inside, "a strike left its storm hex")
	var soft_peak := 0.0
	var hard_peak := 0.0
	for i in 101:
		soft_peak = maxf(soft_peak, living._filament_envelope(0.7 * i / 100.0, 0.7, true))
		hard_peak = maxf(hard_peak, living._filament_envelope(0.7 * i / 100.0, 0.7, false))
	_check(soft_peak <= 0.22 + 1e-4 and hard_peak > 0.65, "strike peaks: %.2f normal, %.2f under Reduce flashing (cap 0.22)" % [hard_peak, soft_peak])
	living.free()


# ---------------------------------------------------------------- kit scraps
func _scraps() -> void:
	_check(LIVING.SCRAP_METALLIC_MAX <= 0.25 and LIVING.SCRAP_ROUGHNESS_MIN >= 0.80 and LIVING.SCRAP_SPECULAR <= 0.20 and LIVING.SCRAP_ALBEDO_MAX <= 0.10,
		"the cold scrap limits drifted")
	var code: String = LIVING.WRECK_SHADER
	var body := code.substr(code.find("void fragment()"))
	_check(body.strip_edges().trim_suffix("}").strip_edges().ends_with(LIVING.SCRAP_FINISH.strip_edges()),
		"the cold finish is not the last thing the scrap shader does")
	_check(not code.contains("EMISSION"), "a drifting scrap glows")
	for line in ["METALLIC = min(METALLIC, 0.25)", "ROUGHNESS = max(ROUGHNESS, 0.8)", "SPECULAR = 0.2;", "ALBEDO = cold_albedo(ALBEDO)"]:
		_check(LIVING.SCRAP_FINISH.contains(line), "the scrap shader has no '%s'" % line)
	_check(BV.wreck_material().shader.get_shader_uniform_list().size() > 0, "the scrap shader does not compile")
	var r := RandomNumberGenerator.new()
	r.seed = 4137
	var worst := 0.0
	for _i in 400:
		var paint := Vector3(r.randf() * 2.0, r.randf() * 2.0, r.randf() * 2.0)
		var cold: Vector3 = LIVING.cold_scrap_albedo(paint)
		worst = maxf(worst, cold[cold.max_axis_index()])
		# Issue 4438: by luminance. The saturation cap greys a colour, so its weakest channel may rise while the light it gives does not
		var weigh := Vector3(0.2126, 0.7152, 0.0722)
		_check(cold.dot(weigh) <= paint.dot(weigh) + 1e-6, "the cold finish brightens paint %s" % str(paint))
	_check(worst <= 0.10 + 1e-6, "a scrap's linear albedo reaches %.3f, want 0.10 at most" % worst)
	var pale: Vector3 = LIVING.cold_scrap_albedo(Vector3.ONE * 0.8)
	var dark: Vector3 = LIVING.cold_scrap_albedo(Vector3.ONE * 0.2)
	_check(pale.x > dark.x * 1.3, "pale plates and grime end the same grey (%.3f and %.3f)" % [pale.x, dark.x])


# ---------------------------------------------------------------- blocked hexes
func _verts(mi: MeshInstance3D) -> PackedVector3Array:
	return mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] if mi != null and mi.mesh != null else PackedVector3Array()


func _hatch_checks(board: Node3D, label: String) -> void:
	var n: int = board.hatch_keys.size()
	_check(n > 0 and is_instance_valid(board.solid_hatch), "%s: nothing is hatched" % label)
	if n == 0:
		return
	_check(_verts(board.solid_hatch).size() == n * 18, "%s: the plate has %d vertices for %d hexes" % [label, _verts(board.solid_hatch).size(), n])
	if board.VW.map.get("holes", []).any(func(h): return h.get("kind") == "deadstar"):
		_check(not _verts(board.solid_hatch_rim).is_empty(), "%s: no rim round the dead star" % label)
	else:
		_check(board.solid_hatch_rim == null, "planet: a permanent rim duplicates the hover and Z footprint")
		var tactical := {}
		for v in _verts(board.solid_edges): tactical[v] = true
		var patches := {}
		for k in board.hatch_keys: patches[board._hover_patch.get(k)] = true
		for patch in patches:
			var rim := _verts(patch)
			_check(not rim.is_empty() and Array(rim).all(func(v): return tactical.has(v)), "planet: hover rim missing from Z")
	var mat := board.solid_hatch.material_override as ShaderMaterial
	_check(not mat.shader.get_shader_uniform_list().is_empty(), "%s: the hatch shader does not compile" % label)
	_check(mat.get_shader_parameter("hatch").a > 0.0 and board.HATCH_FILL.get_luminance() < 0.02, "%s: the plate is not a dark hatched one" % label)
	for v in _verts(board.solid_hatch):
		if not board.hatch_keys.has(_hex_at(board, v)):
			_check(false, "%s: the plate reaches outside its hexes at %s" % [label, str(v)])
			break
	var plate: MeshInstance3D = board.solid_hatch
	board._rebuild_edges()
	_check(board.solid_hatch == plate and plate.is_inside_tree() and not plate.is_queued_for_deletion(), "%s: an edge rebuild drops the hatch" % label)
	board.set_cut_overlay_alpha(0.25)
	_check(mat.get_shader_parameter("cut_overlay_alpha") == 0.25, "%s: a cinematic cut does not fade the hatch" % label)
	board.set_cut_overlay_alpha(1.0)


func _hex_at(board: Node3D, v: Vector3) -> String:
	var best := ""
	var near := INF
	for k in board.hatch_keys:
		var qr: PackedStringArray = k.split(",")
		var c: Vector3 = board.hex_world(int(qr[0]), int(qr[1]))
		var d := Vector2(v.x - c.x, v.z - c.z).length()
		if d < near:
			near = d
			best = k
	return best if near <= BOARD.HS + 1e-3 else ""


# Every kind of blocked ground on one small board: which hexes get the plate.
func _stub_board() -> void:
	var hexes: Array = []
	for r in range(-5, 6):
		for q in range(-7, 8):
			hexes.append({"q": q, "r": r})
	var hulk_hole: Array = []
	for q in range(-6, -1):
		hulk_hole.append([q, 3])
	var star_hole: Array = [[2, 3], [3, 3], [2, 4]]
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {"4,3": "rock", "-4,-2": "debris", "0,-3": "neb"},
		"map": {"holes": [{"kind": "hulk", "cells": hulk_hole}, {"kind": "asteroid", "cells": [[5, -2], [6, -2]]},
			{"kind": "deadstar", "cells": star_hole}]}}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	for k in ["4,3", "-4,-2", "0,-3", "5,-2", "6,-2", "0,0"]:
		_check(not board.hatch_keys.has(k), "stub: %s is hatched, but it is open or something stands on it" % k)
	# issue 4273: the wreck now fills its whole hole, so the hatch is left to the dead star and the planet's collar
	for cell in hulk_hole:
		_check(not board.hatch_keys.has("%d,%d" % [cell[0], cell[1]]), "stub: %s of the hulk's hole is hatched, but wreckage covers it" % str(cell))
	for cell in star_hole:
		_check(board.hatch_keys.has("%d,%d" % [cell[0], cell[1]]), "stub: the dead star's %s is not hatched" % str(cell))
	_hatch_checks(board, "stub")
	_arrivals(board)
	board.free()


# Real battles: the planet's collar and the dead star's hole.
func _real_board(kind: String, where: Dictionary) -> void:
	var api := API.new()
	_check(api.load_rules() == "", "%s: rules load" % kind)
	var cfg := {"seed": 4137, "sector": 2, "admiral": "vex", "fleet": ["warden"], "fac": "sunward", "kind": "fight", "obj": "rout", "dep": "line"}
	cfg.merge(where)
	api.new_battle_scenario(cfg, 4137)
	var board: Node3D = BOARD.new()
	root.add_child(board)
	await board.build(api)
	var view: Dictionary = api.view()
	var solid := {}
	for cell: Vector2i in BV.solid_cells(view, api.R.BLOCKING):
		solid[board.key(cell.x, cell.y)] = true
	for k in board.hatch_keys:
		_check(solid.has(k), "%s: %s is hatched and a ship can enter it" % [kind, k])
	var count := 0
	if kind == "planet":
		_check(is_instance_valid(board.planet_node), "fixture: no planet on the planet map")
		var ball: float = (board.planet_node.mesh as SphereMesh).radius
		var mid: Vector3 = board.planet_node.position
		var cap := sqrt(ball * ball - mid.y * mid.y)
		for k in view["terrain"]:
			if view["terrain"][k] != "planet":
				continue
			var qr: PackedStringArray = str(k).split(",")
			var c: Vector3 = board.hex_world(int(qr[0]), int(qr[1]))
			var off := Vector2(c.x - mid.x, c.z - mid.z).length()
			if off > cap:
				count += 1
				_check(board.hatch_keys.has(k), "planet: %s stands bare beside the planet and is not hatched" % k)
			elif off + BOARD.HS <= cap:
				_check(not board.hatch_keys.has(k), "planet: %s is under the planet's cap and is hatched" % k)
		_check(count > 0, "fixture: the planet has no bare collar hexes")
	else:
		for hole in view["map"]["holes"]:
			if hole["kind"] == "deadstar":
				for cell in hole["cells"]:
					count += 1
					_check(board.hatch_keys.has(board.key(int(cell[0]), int(cell[1]))), "deadstar: %s is not hatched" % str(cell))
		_check(count > 0, "fixture: no dead star hole on the dead star map")
	_hatch_checks(board, kind)
	print("%s: %d of %d blocked hexes hatched" % [kind, board.hatch_keys.size(), solid.size()])
	board.free()


# ---------------------------------------------------------------- arrivals
func _arrivals(board: Node3D) -> void:
	var sides := {"left": [[-7, 0], [-7, 1], [-6, 0]], "right": [[7, 0], [7, -1], [6, 0]], "top": [[0, -5], [1, -5], [2, -5]]}
	for side in sides:
		var keys := {}
		var mid := Vector3.ZERO
		for cell in sides[side]:
			keys[board.key(cell[0], cell[1])] = true
			mid += board.hex_world(cell[0], cell[1]) / 3.0
		board.set_arrival({})
		board.set_arrival(keys, "enemy")
		var dir: Vector3 = board._inward_of(keys)
		_check(dir.dot(-mid.normalized()) > 0.5, "%s: the chevrons point %s from %s, not into the board" % [side, str(dir), str(mid)])
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rim: int = board._edge_into(st, keys, Color.WHITE)
		var verts := _verts(board.arrival_edge)
		_check(verts.size() == (rim + 3 * CHEVRON_LINES) * VERTS_PER_LINE, "%s: the strip has %d vertices, want %d rim lines and 3 hexes of chevrons" % [side, verts.size(), rim])
		# each chevron's sharp end leads: its furthest point along dir sits on the hex's own axis, its tails off it
		for h in 3:
			var cell: Array = sides[side][h]
			var c: Vector3 = board.hex_world(cell[0], cell[1])
			var lead := -INF
			var lead_side := 0.0
			var wide := 0.0
			var wide_at := 0.0
			for v in verts.slice(rim * VERTS_PER_LINE + h * CHEVRON_LINES * VERTS_PER_LINE, rim * VERTS_PER_LINE + (h + 1) * CHEVRON_LINES * VERTS_PER_LINE):
				var d := v - c
				d.y = 0.0
				_check(d.length() < BOARD.HS * sqrt(3.0) * 0.5, "%s: a chevron leaves its hex" % side)
				var across := absf(d.dot(Vector3(-dir.z, 0.0, dir.x)))
				if d.dot(dir) > lead + 1e-4:
					lead = d.dot(dir)
					lead_side = across
				if across > wide:
					wide = across
					wide_at = d.dot(dir)
			_check(lead_side < 0.05 and wide > 3.0 and wide_at < lead - 1.0, "%s: a chevron does not point inward (tip %.2f ahead and %.2f off axis)" % [side, lead, lead_side])
	_check(LS.ROLE["edge_arrive_enemy"] != BOARD.SOLID_EDGE_C and LS.ROLE["edge_arrive_ally"] != BOARD.SOLID_EDGE_C, "an arrival strip wears the solid ground colour")
	board.set_arrival({})
	_check(board.arrival_edge == null, "an empty strip clears the chevrons")
