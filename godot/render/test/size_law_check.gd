extends SceneTree
# Issue 2471 (RULEBOOK 7.10a, R491, R496): big ships grow less on the board. This check places hulls the way a battle
# does (ShipView's fit, then the battle's own rest pose and band, scenes/battle/battle.gd _set_rest_band) and fails when
# two fitted hulls overlap on the plane at rest (height bands are not counted) or a hull reaches into a solid hex.
#
#   1. pairs: every two classes of each faction on neighbouring hexes, all six directions, all 36 facing pairs
#   2. crowds: each faction's flagship with all six neighbours filled from its own line, 12 seeded rolls each
#   3. solid hexes: every class beside a station, rock, wreck and planet cell and every kind of map hole (the board's
#      own inventory, world/blocker_visuals.gd solid_cells), a two-hex station hole and a station ringed by a crowd
#   4. small things: strike craft, board wrecks (the fitted derelict too), the beacon and object sizes follow the law
#   5. the debris collider takes the same rest twist and slide as the drawn hull
#   6. the class ladder: each class step draws at least 15 percent bigger; the top tier at least 1.45 battleships
#   7. wings: every craft under a quarter of a frigate; a three-craft wing's formation spans under 0.9 of one and
#      every wing's formation stays inside its hex
#
# Hulls: the real installed hull when the PC build has it, else a box of its measured shape
# (render/test/fixtures/hull_footprints.json, from the installed glbs). Prints one line per row and a SIZE_LAW_CHECK
# PASS or FAIL summary; exits 1 on any failure.
#   godot --headless --path godot --script res://render/test/size_law_check.gd
# Issue 2770: add -- --require-real-assets to require every faction/class hull in these layouts. For an export,
# use tools/pc/jobs/size_law_pack_check.bat with the staged Voidsworn.pck, before promotion and after rebakes.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const REST := preload("res://render/rest_pose.gd")
const BV := preload("res://world/blocker_visuals.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const FOOT := "res://render/test/fixtures/hull_footprints.json"
# Use the same 0.01-unit tolerance as scale_check's manifest length check. Measure the fitted length in board units.
const FIT_TOL := 0.01
const FACS := ["meridian", "sunward", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const FLAGSHIP := {"meridian": "Super-dreadnought", "sunward": "Dreadnought", "hullbreakers": "Battle-barge",
	"chorus": "Bio-titan", "glasswrights": "Ark", "eclipse": "Tomb-ark"}
const NB := [[1, 0], [1, -1], [0, -1], [-1, 0], [-1, 1], [0, 1]]

var battle
var world: Node3D
var feet: Dictionary = {}
var fails := 0
var real := 0
var fixture := 0
var _n := 0
var _require_real := false
var _scenes := {}  # required fleet codes mapped to their checked PackedScenes
var _spares := {}  # reuse the fitted ShipViews, not just their bounds, across the placement sweep
var _worst_pair := INF
var _worst_pair_at := ""
var _worst_station := INF
var _worst_station_at := ""


func _init() -> void:
	GUARD.arm(self, "size_law_check")
	_run.call_deferred()


func _row(name: String, ok: bool, detail: String) -> void:
	if not ok:
		fails += 1
	print("[size] %-44s %s  %s" % [name, "PASS" if ok else "FAIL", detail])


func _classes(fac: String) -> Array:
	var out: Array = []
	for key in HT.AI_HULLS:
		var parts := str(key).split("|")
		if parts[0] == fac and HT.CLS_LEN.has(parts[1]):
			out.append(parts[1])
	return out


func _unit(fac: String, cls: String, q: int, r: int, facing: int) -> Dictionary:
	_n += 1
	return {"id": "s%d" % _n, "fac": fac, "cls": cls, "q": q, "r": r, "facing": facing, "size": 0.9,
		"side": "player", "dead": false, "squadron": false, "two_hex": HT.two_hex(cls)}


func _real_view(u: Dictionary, at: Vector3, model: Node3D) -> SV:
	var sv := SV.new()
	world.add_child(sv)
	sv.pre_inst = model   # same path as the battle's worker-instantiated hulls
	sv.setup(u, at, false)
	sv.set_process(false)
	return sv


# Read the real fleet before placing anything. A missing/invalid hull never reaches the clearance sweep as a box.
# A length error still leaves usable geometry, so report the clearance of that geometry too.
func _check_real_fleet() -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(SV.manifest_path))
	if not manifest is Dictionary or not manifest.get("ships") is Dictionary:
		_row("installed hull manifest", false, "missing or invalid %s" % SV.manifest_path)
		return false
	var ships: Dictionary = manifest["ships"]
	var expected_count := 0
	for fac in FACS:
		for cls in _classes(fac):
			expected_count += 1
			var code := HT.code_for(fac, cls)
			var name := "fitted %s %s" % [fac, cls]
			var entry = ships.get(code)
			var path := str(entry.get("res", "")) if entry is Dictionary else ""
			if path.is_empty() or not ResourceLoader.exists(path):
				_row(name, false, "expected %s, measured none (missing hull: %s)" % [code, path if path else "no manifest entry"])
				continue
			var scene := ResourceLoader.load(path) as PackedScene
			var model := scene.instantiate() if scene != null and scene.can_instantiate() else null
			if not model is Node3D:
				if model != null:
					model.free()
				_row(name, false, "expected %s, measured none (not a 3D hull: %s)" % [code, path])
				continue
			var measured_code := str(model.name)
			var sv := _real_view(_unit(fac, cls, 0, 0, 0), Vector3.ZERO, model)
			var extents := _fitted_extents(sv)
			var expected := HT.drawn_length(code, cls)
			var installed := sv.code == code and measured_code == code and model.get_parent() == sv.hull \
				and sv.hull_source == "ships" and sv.hull_res == path
			var usable := installed and extents.is_finite() and extents[extents.min_axis_index()] > 0.0
			var drift := (extents - 2.0 * sv.flight_half).abs()
			var fit := absf(extents.x - expected) <= FIT_TOL and drift[drift.max_axis_index()] <= FIT_TOL
			_row(name, usable and fit, ("expected %s X %.4f, measured %s X/Y/Z %.4f/%.4f/%.4f, "
				+ "clearance box %s, tolerance %.3f (%s from %s, %s)") % [code, expected, measured_code, extents.x,
				extents.y, extents.z, 2.0 * sv.flight_half, FIT_TOL, sv.code, sv.hull_source, path])
			if usable:
				_scenes[code] = scene
				_spares[code] = [sv]
			else:
				sv.free()
	var complete := expected_count > 0 and _scenes.size() == expected_count
	_row("real fleet coverage", complete, "%d of %d required hull codes loaded, no fixture boxes allowed" % [_scenes.size(), expected_count])
	return complete


# Measure the transformed hull meshes, not ShipView.L or the box that the clearance solver uses.
func _fitted_extents(sv: SV) -> Vector3:
	var to_pivot := sv.hull_pivot.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for mi: MeshInstance3D in sv.meshes:
		if mi.mesh == null:
			continue
		var bounds := (to_pivot * mi.global_transform) * mi.get_aabb()
		box = bounds if first else box.merge(bounds)
		first = false
	return box.size


func _ship(fac: String, cls: String, q: int, r: int, facing: int) -> SV:
	var u := _unit(fac, cls, q, r, facing)
	var at: Vector3 = battle.board.hex_world(q, r)
	var code := HT.code_for(fac, cls)
	var sv: SV
	if _require_real:
		var pool: Array = _spares[code]
		if pool.is_empty():
			var scene: PackedScene = _scenes[code]
			sv = _real_view(u, at, scene.instantiate() as Node3D)
		else:
			sv = pool.pop_back()
			sv.u = u
			sv.set_band(0.0)
			sv.snap_to(at, SV.yaw_of(facing))
			sv._rest_seen = false   # the next set_rest applies immediately, as on a newly fitted view
		real += 1
	else:
		sv = _ship_or_fixture(u, at, code)
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	battle._set_rest_band(u, sv)
	return sv


func _ship_or_fixture(u: Dictionary, at: Vector3, code: String) -> SV:
	var sv := SV.new()
	world.add_child(sv)
	var man: Dictionary = SV.manifest().get("ships", {})
	var res := str((man.get(code, {}) as Dictionary).get("res", ""))
	if not res.is_empty() and ResourceLoader.exists(res):
		sv.setup(u, at, false)
		real += 1
	else:
		var f: Array = feet.get(code, [1.0, 0.25, 0.35])
		sv.u = u
		sv.code = code
		sv.fac = u.fac
		sv.tp = THRUST.of(u.fac)
		sv.L = HT.drawn_length(code, u.cls)
		sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0) if u.two_hex else Vector3.ZERO
		sv.hull_pivot = Node3D.new()   # the same nodes ShipView.setup makes: hit reactions on the pivot, the drawn hull under it
		sv.hull_pivot.name = "hull_pivot"
		sv.add_child(sv.hull_pivot)
		sv.hull = Node3D.new()
		sv.hull_pivot.add_child(sv.hull)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(float(f[0]), float(f[1]), float(f[2]))
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		sv.hull.add_child(mi)
		sv.meshes.append(mi)
		sv._fit()
		sv._ring()
		sv.snap_to(at, SV.yaw_of(u.facing))
		fixture += 1
	sv.set_process(false)
	return sv


# The plane gap between two hulls at their drawn rest poses. Height bands are not counted: the rest pose must clear on
# the plane by itself (bands stay a second aid, RULEBOOK 7.10a).
func _flat(a: SV, b: SV, layout: String) -> float:
	var gap := ALT.flat_gap(a.rest_position(), a.rest_half(), a.rest_heading(), b.rest_position(), b.rest_half(), b.rest_heading())
	if gap < _worst_pair:
		_worst_pair = gap
		_worst_pair_at = "%s, %s + %s" % [layout, _placement(a), _placement(b)]
	return gap


func _placement(sv: SV) -> String:
	return "%s (%d,%d facing %d)" % [sv.code, sv.u.q, sv.u.r, sv.u.facing]


# The height gap between two hulls (their bands), the second aid.
func _high(a: SV, b: SV) -> float:
	return absf(a.rest_position().y - b.rest_position().y) - a.flight_half.y - b.flight_half.y


func _clear_up() -> void:
	for sv: SV in battle.views.values():
		if _require_real:
			_spares[sv.code].append(sv)
		else:
			sv.free()
	battle.views.clear()
	battle.VU.clear()


# R497 (issue 2501): the hexes a ship covers in the rules: its own, plus the bow hex for a two-hex class. Placements the
# rules forbid (a ship on another's bow hex) are skipped, as a battle never makes them.
const DIRS := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]


func _foot(cls: String, q: int, r: int, f: int) -> Array:
	var out := ["%d,%d" % [q, r]]
	if HT.two_hex(cls):
		out.append("%d,%d" % [q + int(DIRS[f][0]), r + int(DIRS[f][1])])
	return out


func _clash(a: Array, b: Array) -> bool:
	for k in a:
		if k in b:
			return true
	return false


# Every two classes of a faction (each class with itself too) on neighbouring hexes, in all six directions, all 36
# facing pairs. The plane gap must be positive.
func _pairs() -> void:
	for fac in FACS:
		var line := _classes(fac)
		for i in line.size():
			for j in range(i, line.size()):
				var worst := INF
				var moved := 0
				for d in NB:
					for f1 in 6:
						for f2 in 6:
							if _clash(_foot(line[i], 0, 0, f1), _foot(line[j], int(d[0]), int(d[1]), f2)):
								continue   # R497: a battle never puts a ship on another's bow hex
							var a := _ship(fac, line[i], 0, 0, f1)
							var b := _ship(fac, line[j], int(d[0]), int(d[1]), f2)
							worst = minf(worst, _flat(a, b, "pair"))
							moved += 1 if (absf(a.rest_yaw) > 0.001 or a.rest_shift != Vector3.ZERO
								or absf(b.rest_yaw) > 0.001 or b.rest_shift != Vector3.ZERO) else 0
							_clear_up()
				_row("pair %s %s + %s" % [fac, line[i], line[j]], is_finite(worst) and worst > 0.0,
					"worst plane gap %.2f over 6 directions x 36 facing pairs; %d of 216 turned or slid" % [worst, moved])


func _crowds() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2471
	for fac in FACS:
		var line := _classes(fac)
		var worst := INF
		for roll in 12:
			var f0 := rng.randi() % 6
			var ships: Array = [_ship(fac, FLAGSHIP[fac], 0, 0, f0)]
			var taken: Array = _foot(FLAGSHIP[fac], 0, 0, f0)
			for d in NB:
				var cls: String = line[rng.randi() % line.size()]
				var f := rng.randi() % 6
				var foot := _foot(cls, int(d[0]), int(d[1]), f)
				if _clash(foot, taken):
					continue
				taken.append_array(foot)
				ships.append(_ship(fac, cls, int(d[0]), int(d[1]), f))
			for i in ships.size():
				for j in range(i + 1, ships.size()):
					var g := _flat(ships[i], ships[j], "flagship crowd")
					if g <= 0.0 and OS.has_environment("SIZE_DEBUG"):
						print("  overlap %s(%d,%d f%d) %s(%d,%d f%d) %.2f" % [ships[i].u.cls, ships[i].u.q, ships[i].u.r, ships[i].u.facing,
							ships[j].u.cls, ships[j].u.q, ships[j].u.r, ships[j].u.facing, g])
					worst = minf(worst, g)
			_clear_up()
		_row("crowd %s flagship plus six" % fac, is_finite(worst) and worst > 0.0, "worst plane gap %.2f over 12 seeded rolls" % worst)


# The worst plane gap from a hull's drawn rest pose to every solid hex of the board's own inventory.
func _solid_gap(sv: SV) -> float:
	var boxes: Array = []
	for cell: Vector2i in BV.solid_cells(battle.V, battle.TBL.get("BLOCKING", {})):
		boxes.append_array(REST.solid_hex_boxes(battle.board.hex_world(cell.x, cell.y)))
	return REST.worst_gap(sv.rest_position(), sv.rest_half(), sv.rest_heading(), boxes)


func _note_station(sv: SV, gap: float, layout: String) -> void:
	if gap < _worst_station:
		_worst_station = gap
		_worst_station_at = "%s, %s" % [layout, _placement(sv)]


# The board's solid inventory must be exactly the cells a fixture expects, so a missing or extra cell fails here.
func _cells_match(name: String, want: Array) -> bool:
	var got: Array = BV.solid_cells(battle.V, battle.TBL.get("BLOCKING", {}))
	var a: Array = []
	for c: Vector2i in got:
		a.append("%d,%d" % [c.x, c.y])
	var b: Array = []
	for c in want:
		b.append("%d,%d" % [int(c[0]), int(c[1])])
	a.sort()
	b.sort()
	var ok := a == b
	if not ok:
		_row("solid cells %s" % name, false, "board lists %s, fixture expects %s" % [a, b])
	return ok


# Solid hexes keep a clear ring: every class on every hex beside a solid hex, every facing, never reaches into it. The
# solid hex comes the ways a battle has them: a station, rock, wreck or planet terrain cell, a one-hex map hole of each
# kind, a two-hex station hole (a ship beside both of its hexes), a pinch between two solids, and a station with a crowd of
# hulls round it. Each case names the solid cells it expects; the gap must be a real number, never INF.
func _solids() -> void:
	var cases := [
		["station terrain", {"terrain": {"0,0": "station"}}, NB, [[0, 0]]],
		["rock terrain", {"terrain": {"0,0": "rock"}}, [NB[0], NB[2], NB[4]], [[0, 0]]],
		["wreck terrain", {"terrain": {"0,0": "hulk"}}, [NB[1], NB[3], NB[5]], [[0, 0]]],
		["planet terrain", {"terrain": {"0,0": "planet"}}, [NB[0], NB[3]], [[0, 0]]],
		["station hole", {"map": {"holes": [{"kind": "station", "cells": [[0, 0]]}]}}, [NB[1], NB[4]], [[0, 0]]],
		["hulk hole", {"map": {"holes": [{"kind": "hulk", "cells": [[0, 0]]}]}}, [NB[2], NB[5]], [[0, 0]]],
		["asteroid hole", {"map": {"holes": [{"kind": "asteroid", "cells": [[0, 0]]}]}}, [NB[0]], [[0, 0]]],
		["deadstar hole", {"map": {"holes": [{"kind": "deadstar", "cells": [[0, 0]]}]}}, [NB[3]], [[0, 0]]],
		["two-hex station hole", {"map": {"holes": [{"kind": "station", "cells": [[0, 0], [1, -1]]}]}}, [[1, 0], [0, -1]],
			[[0, 0], [1, -1]]],
		# The review's pinch (PR 2481 round 2): a ship at (0,0) with a station on one side and a rock on the other.
		["station and rock pinch", {"terrain": {"1,0": "station", "0,-1": "rock"}}, [[0, 0]], [[1, 0], [0, -1]]],
		# The last resort: solids on all six sides, so no turn or slide fits and the drawn hull must shrink in its hex.
		["boxed in by six rocks", {"terrain": {"1,0": "rock", "1,-1": "rock", "0,-1": "rock", "-1,0": "rock",
			"-1,1": "rock", "0,1": "rock"}}, [[0, 0]], NB],
	]
	for c in cases:
		battle.V = c[1]
		if not _cells_match(c[0], c[3]):
			continue
		var solid: Array = []
		for cell: Vector2i in BV.solid_cells(battle.V, battle.TBL.get("BLOCKING", {})):
			solid.append("%d,%d" % [cell.x, cell.y])
		var worst := INF
		var moved := 0
		var shrunk := 0
		var off_scale := 0
		var n := 0
		for fac in FACS:
			for cls in _classes(fac):
				for d in c[2]:
					for f in 6:
						if _clash(_foot(cls, int(d[0]), int(d[1]), f), solid):
							continue   # R497: a two-hex bow never sits on a solid hex
						var sv := _ship(fac, cls, int(d[0]), int(d[1]), f)
						var gap := _solid_gap(sv)
						worst = minf(worst, gap)
						if c[0] in ["station terrain", "station hole", "two-hex station hole"]:
							_note_station(sv, gap, c[0])
						elif c[0] == "station and rock pinch":
							var station := REST.solid_hex_boxes(battle.board.hex_world(1, 0))
							_note_station(sv, REST.worst_gap(sv.rest_position(), sv.rest_half(), sv.rest_heading(), station), c[0])
						var at: Vector3 = battle.board.hex_world(int(d[0]), int(d[1]))
						if sv.position.distance_to(at) > 0.0001 or int(sv.u.q) != int(d[0]) or int(sv.u.r) != int(d[1]):
							moved += 1
						shrunk += 1 if sv.rest_scale < 0.999 else 0
						# The drawn hull carries the same scale the gap was measured at.
						var want: float = sv.hull_basis.get_scale().abs().x * sv.rest_scale
						off_scale += 1 if absf(sv.hull.transform.basis.get_scale().abs().x - want) > 0.001 * want else 0
						n += 1
						_clear_up()
		_row("solid ring %s" % c[0], worst >= 0.0 and is_finite(worst) and moved == 0 and off_scale == 0,
			"worst plane gap to a solid hex %.2f over %d hulls; %d drawn smaller to fit (%d drawn at another scale); %d moved off their hex"
			% [worst, n, shrunk, off_scale, moved])
	# A station with a full ring round it: the faction's flagship and five more from its line, with no three top-tier
	# hulls side by side round the ring (R497 puts the top tier on two hexes, so a ring of them cannot stand on six). No
	# hull reaches into the station hex, and every two hulls clear each other on the plane; bands do not count.
	battle.V = {"terrain": {"0,0": "station"}}
	var rng := RandomNumberGenerator.new()
	rng.seed = 24710
	for fac in FACS:
		var line := _classes(fac)
		var worst_solid := INF
		var worst_pair := INF
		var bad := 0
		var rolls := 0
		var tries := 0
		while rolls < 6 and tries < 200:
			tries += 1
			var picks: Array = [FLAGSHIP[fac]]
			for k in 5:
				picks.append(line[rng.randi() % line.size()])
			if _three_top_in_a_row(picks):
				continue
			# R497 (Codex sol on PR 2481): every ship's whole footprint is legal before the roll counts. Each ship draws facings
			# until its footprint misses the station and the hexes already taken; a ring where some ship has no legal facing is
			# thrown away, so every counted roll is a full ring of six a battle could make.
			var taken: Array = ["0,0"]
			var faces: Array = []
			for k in NB.size():
				var f := -1
				for draw in 12:
					var g := rng.randi() % 6
					if not _clash(_foot(picks[k], int(NB[k][0]), int(NB[k][1]), g), taken):
						f = g
						break
				if f < 0:
					break
				taken.append_array(_foot(picks[k], int(NB[k][0]), int(NB[k][1]), f))
				faces.append(f)
			if faces.size() < NB.size():
				continue
			rolls += 1
			var ships: Array = []
			for k in NB.size():
				ships.append(_ship(fac, picks[k], int(NB[k][0]), int(NB[k][1]), int(faces[k])))
			for i in ships.size():
				var gap := _solid_gap(ships[i])
				worst_solid = minf(worst_solid, gap)
				_note_station(ships[i], gap, "station ring crowd")
				for j in range(i + 1, ships.size()):
					var g := _flat(ships[i], ships[j], "station ring crowd")
					worst_pair = minf(worst_pair, g)
					if g <= 0.0:
						bad += 1
						if OS.has_environment("SIZE_DEBUG"):
							print("  ring overlap %s %s(%d,%d f%d) %s(%d,%d f%d) %.2f" % [fac, ships[i].u.cls, ships[i].u.q,
								ships[i].u.r, ships[i].u.facing, ships[j].u.cls, ships[j].u.q, ships[j].u.r, ships[j].u.facing, g])
			_clear_up()
		_row("station ring crowd %s" % fac, rolls == 6 and worst_solid >= 0.0 and bad == 0,
			"%d legal rolls; worst gap to the station %.2f; worst plane gap between hulls %.2f; %d overlaps"
			% [rolls, worst_solid, worst_pair, bad])
	battle.V = {}


# Three top-tier hulls on neighbouring ring hexes (the ring wraps round).
func _three_top_in_a_row(picks: Array) -> bool:
	for k in picks.size():
		var run := true
		for m in 3:
			run = run and str(picks[(k + m) % picks.size()]) in TOP
		if run:
			return true
	return false


func _small() -> void:
	var across := HT.HEX_ACROSS
	var inner := 0.5 * across
	_row("strike craft fits its hex", HT.craft_length() < 0.5 * across, "%.2f long, hex %.2f" % [HT.craft_length(), across])
	_fitted_wrecks()
	_row("hold beacon follows the law", is_equal_approx(BOARD.BEACON_LEN, HT.beacon_length()), "%.2f" % BOARD.BEACON_LEN)
	_row("object sizes come from the law", is_equal_approx(HT.object_length("S1_51"), HT.craft_length())
		and is_equal_approx(HT.object_length("O3_11"), HT.beacon_length()) and HT.object_length("V14_23") < 0.0,
		"craft %.2f, transport %.2f, beacon %.2f, station %.2f" % [HT.object_length("S2_23"), HT.object_length("O2_37"),
		HT.object_length("O3_11"), HT.object_length("O1_37")])
	# A fitted board wreck (the derelict a hulk hex draws) stays inside its own hex on the plane.
	var rng := RandomNumberGenerator.new()
	var worst := 0.0
	for seed_value in 12:
		rng.seed = 2471 + seed_value
		var wreck := BV.hulk_fallback(world, Vector3.ZERO, rng)
		var box := BV._bounds(wreck)
		worst = maxf(worst, maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z))))
		wreck.free()
	_row("fitted board wreck inside its hex", worst <= inner, "reaches %.2f from its centre over 12 seeds, hex %.2f" % [worst, inner])


# A board wreck the way board.gd draws one (render/board.gd _place_hulk): the derelict at the shared wreck scale with a
# random tilt and yaw, then BV.fit_hulk. Its fitted bounds must meet the size table's targets: never longer than
# HT.hulk_length(), never past HT.hulk_fit_radius() from its hex centre, and at one of the two (not shrunk for nothing).
# The multi-hex hole cap comes from the same table (world/test/hole_one_piece_check.gd measures the drawn hole).
func _fitted_wrecks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 24712
	var shapes := [Vector3(1.0, 0.25, 0.35), Vector3(1.0, 0.6, 0.8), Vector3(0.6, 0.5, 0.6)]
	var longest := 0.0
	var reach := 0.0
	var loose := 0
	var n := 0
	for shape: Vector3 in shapes:
		for roll in 24:
			var node := Node3D.new()
			var mi := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = shape
			mi.mesh = mesh
			node.add_child(mi)
			world.add_child(node)
			var c := Vector3(rng.randf_range(-40, 40), 0.0, rng.randf_range(-40, 40))
			var turn := Basis.from_euler(Vector3(rng.randf_range(-0.5, 0.5), rng.randf() * TAU, rng.randf_range(-0.6, 0.6)))
			node.transform = Transform3D(turn.scaled(Vector3.ONE * float(BOARD.HULK_SCALE)), c)
			BV.fit_hulk(node, c)
			var box := BV._bounds(node)
			var span := maxf(box.size.x, box.size.z)
			var far := 0.0
			for corner in [Vector2(box.position.x, box.position.z), Vector2(box.end.x, box.position.z),
					Vector2(box.position.x, box.end.z), Vector2(box.end.x, box.end.z)]:
				far = maxf(far, (corner - Vector2(c.x, c.z)).length())
			longest = maxf(longest, span)
			reach = maxf(reach, far)
			if span < HT.hulk_length() - 0.01 and far < HT.hulk_fit_radius() - 0.01:
				loose += 1
			n += 1
			node.free()
	_row("fitted board wreck meets the size table", longest <= HT.hulk_length() + 0.01
		and reach <= HT.hulk_fit_radius() + 0.01 and reach < 0.5 * HT.HEX_ACROSS and loose == 0,
		"%d wrecks: longest %.2f (table %.2f), farthest corner %.2f from its centre (table %.2f, hex %.2f), %d short of both"
		% [n, longest, HT.hulk_length(), reach, HT.hulk_fit_radius(), 0.5 * HT.HEX_ACROSS, loose])
	_row("wreck hole cap from the size table", is_equal_approx(BV.HULK_HOLE_MAX_LEN, HT.hulk_hole_max_len())
		and BV.HULK_HOLE_MAX_LEN <= HT.drawn(float(HT.CLS_LEN["Super-dreadnought"])) + 0.01,
		"%.2f, the largest class drawn" % BV.HULK_HOLE_MAX_LEN)


# The fx debris collider sits under hull_pivot (fx.gd add_ship); a rest twist and slide must move it exactly as it moves
# the drawn hull, so debris strikes the hull where it is drawn.
func _collider() -> void:
	var sv := _ship("meridian", "Super-dreadnought", 0, 0, 0)
	sv.calm = true
	sv.set_rest(0.0, Vector3.ZERO)
	sv._apply_rest_now()
	var col := Node3D.new()
	sv.hull_pivot.add_child(col)
	col.transform = Transform3D(Basis(Vector3.UP, 0.2), Vector3(1.5, 0.3, -0.7))
	sv.follow_rest(col)
	var hull0: Transform3D = sv.hull.transform
	var col0: Transform3D = col.transform
	sv.set_rest(deg_to_rad(20.0), Vector3(3.0, 0.0, -2.0))
	for i in 240:
		sv._step_motion(1.0 / 60.0)
	var moved_hull: Transform3D = sv.hull.transform * hull0.affine_inverse()
	var moved_col: Transform3D = col.transform * col0.affine_inverse()
	var off := (moved_hull.origin - moved_col.origin).length() + (moved_hull.basis.x - moved_col.basis.x).length()
	_row("debris collider follows the rest pose", sv.rest_shift != Vector3.ZERO and moved_hull.origin.length() > 1.0 and off < 0.001,
		"hull moved %.2f, collider off by %.4f" % [moved_hull.origin.length(), off])
	_clear_up()


# Ryan, Nov 30 21:33 UTC: "make sure the super-dread, the battle barge, etc don't end up being too muddied with other
# classes in size. they should feel powerful and distinct". Each step up the ladder draws at least STEP bigger, the top
# tier at least TOP_OVER_BB times a battleship, and a carrier sits between a cruiser and a battleship.
const STEP := 1.15
const TOP_OVER_BB := 1.45
const LADDER := ["Frigate", "Destroyer", "Cruiser", "Battleship", "TOP"]
const TOP := ["Dreadnought", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark"]


func _ladder() -> void:
	var bb := HT.drawn(float(HT.CLS_LEN["Battleship"]))
	var cr := HT.drawn(float(HT.CLS_LEN["Cruiser"]))
	var low_top := INF
	for c in TOP:
		low_top = minf(low_top, HT.drawn_length("", c))
	_row("ladder top tier over a battleship", low_top >= TOP_OVER_BB * bb - 0.01,
		"smallest top-tier ship %.2f is %.2f battleships (want %.2f)" % [low_top, low_top / bb, TOP_OVER_BB])
	var carrier := HT.drawn(float(HT.CLS_LEN["Carrier"]))
	_row("ladder carrier between cruiser and battleship", carrier > cr and carrier < bb, "%.2f < %.2f < %.2f" % [cr, carrier, bb])
	for fac in FACS:
		var have := {}
		for cls in _classes(fac):
			var key: String = "TOP" if cls in TOP else cls
			have[key] = HT.drawn_length(HT.code_for(fac, cls), cls)
		var prev := ""
		var ok := true
		var parts: Array = []
		for step in LADDER:
			if not have.has(step):
				continue
			if prev != "":
				var r: float = float(have[step]) / float(have[prev])
				ok = ok and r >= STEP - 0.005
				parts.append("%s x%.2f" % [step.to_lower(), r])
			else:
				parts.append("%s %.1f" % [step.to_lower(), float(have[step])])
			prev = step
		_row("ladder %s" % fac, ok, ", ".join(parts))


# Ryan, Nov 30 21:46 UTC: "the squadrons look a bit too large now, especially if we're shrinking other ships" (issue 2499).
# Each craft draws under CRAFT_OVER_FRIGATE of a frigate, and a three-craft wing's formation at rest (its craft slots plus
# one craft length) spans under WING_OVER_FRIGATE of one, so a whole wing sits below a frigate on the ladder, the six-spore
# Chorus swarm included (its spores draw smaller to fit, HT.wing_span()). The patrol
# sweep around the hex is the wing's motion, not its size.
const CRAFT_OVER_FRIGATE := 0.25
const WING_OVER_FRIGATE := 0.9


func _wings() -> void:
	var frigate := HT.drawn(float(HT.CLS_LEN["Frigate"]))
	for fac in FACS:
		_n += 1
		var u := {"id": "w%d" % _n, "fac": fac, "cls": "Squadron", "q": 0, "r": 0, "facing": 0, "side": "player",
			"dead": false, "squadron": true}
		var sv := SV.new()
		world.add_child(sv)
		sv.setup(u, Vector3.ZERO, false)
		var lo := Vector2(INF, INF)
		var hi := -lo
		for r: Vector3 in sv.hull.rests:
			lo = lo.min(Vector2(r.x, r.z))
			hi = hi.max(Vector2(r.x, r.z))
		var span := maxf(hi.x - lo.x, hi.y - lo.y) + sv.L
		var reach := 0.0
		for r: Vector3 in sv.hull.rests:
			reach = maxf(reach, Vector2(r.x, r.z).length())
		# issue 2499 (Codex sol review on PR 2502): no exception for the six-spore Chorus swarm (HT.wing_span shrinks it)
		_row("wing %s formation inside its hex" % fac, reach + 0.5 * sv.L <= 0.5 * HT.HEX_ACROSS,
			"formation reaches %.2f from the wing's centre, hex %.2f" % [reach + 0.5 * sv.L, 0.5 * HT.HEX_ACROSS])
		_row("wing %s below a frigate" % fac, sv.L <= CRAFT_OVER_FRIGATE * frigate and span <= WING_OVER_FRIGATE * frigate + 1e-4,
			"%d craft %.2f long, formation spans %.2f, frigate %.2f" % [sv.hull.craft.size(), sv.L, span, frigate])
		sv.free()


func _run() -> void:
	_require_real = "--require-real-assets" in OS.get_cmdline_user_args()
	print("[size] mode: %s" % ["real assets required" if _require_real else "measured fixture fallback allowed"])
	if not _require_real and FileAccess.file_exists(FOOT):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(FOOT))
		if parsed is Dictionary:
			feet = parsed.get("hulls", {})
	world = Node3D.new()
	root.add_child(world)
	if _require_real and not _check_real_fleet():
		world.free()
		_finish()
		return
	battle = BATTLE.new()
	battle.board = BOARD.new()
	var tables = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var tbl: Dictionary = (tables as Dictionary).get("tables", {}) if tables is Dictionary else {}
	battle.TBL = {"BLOCKING": tbl.get("BLOCKING", {})}
	_row("rules BLOCKING table loaded", not (battle.TBL["BLOCKING"] as Dictionary).is_empty(), str(battle.TBL["BLOCKING"].keys()))
	_pairs()
	_crowds()
	_solids()
	_small()
	_collider()
	_ladder()
	_wings()
	battle.board.free()
	battle.free()
	world.free()
	_finish()


func _finish() -> void:
	_spares.clear()
	_scenes.clear()
	SV.clear_static()
	print("[size] worst pair clearance: %s" % ("%.4f at %s" % [_worst_pair, _worst_pair_at]
		if is_finite(_worst_pair) else "not measured"))
	print("[size] worst station clearance: %s" % ("%.4f at %s" % [_worst_station, _worst_station_at]
		if is_finite(_worst_station) else "not measured"))
	print("[size] hull placements: %d real installed, %d measured fixture boxes" % [real, fixture])
	print("SIZE_LAW_CHECK %s: %d failure(s)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
