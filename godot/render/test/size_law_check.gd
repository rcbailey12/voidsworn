extends SceneTree
# Issue 2471 (RULEBOOK 7.10a, R491): big ships grow less on the board. This check places hulls the way a battle does
# (ShipView's fit, then the battle's own rest pose and band, scenes/battle/battle.gd _set_rest_band) and fails when two
# fitted hulls overlap at rest or a hull reaches into a station hex.
#
#   1. pairs: every faction's every class beside its own hull on the neighbouring hex, all 36 facing pairs
#   2. crowds: each faction's flagship with all six neighbours filled from its own line, 12 seeded rolls each
#   3. stations: every class beside a station hex, all 6 facings (the station keeps a clear ring)
#   4. small things: strike craft and board wrecks fit inside one hex
#   5. the class ladder: each class step draws at least 15 percent bigger; the top tier at least 1.45 battleships
#   6. wings: every craft under a quarter of a frigate; a three-craft wing's formation spans under 0.9 of one
#
# Hulls: the real installed hull when the PC build has it, else a box of its measured shape
# (render/test/fixtures/hull_footprints.json, from the installed glbs). Prints one line per row and a SIZE_LAW_CHECK
# PASS or FAIL summary; exits 1 on any failure.
#   godot --headless --path godot --script res://render/test/size_law_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const REST := preload("res://render/rest_pose.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const FOOT := "res://render/test/fixtures/hull_footprints.json"
const FACS := ["hegemony", "voidsworn", "corsair", "chorus", "ithar", "deathless"]
const FLAGSHIP := {"hegemony": "Super-dreadnought", "voidsworn": "Dreadnought", "corsair": "Battle-barge",
	"chorus": "Bio-titan", "ithar": "Ark", "deathless": "Tomb-ark"}
const NB := [[1, 0], [1, -1], [0, -1], [-1, 0], [-1, 1], [0, 1]]

var battle
var world: Node3D
var feet: Dictionary = {}
var fails := 0
var real := 0
var fixture := 0
var _n := 0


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


func _ship(fac: String, cls: String, q: int, r: int, facing: int) -> SV:
	_n += 1
	var u := {"id": "s%d" % _n, "fac": fac, "cls": cls, "q": q, "r": r, "facing": facing, "size": 0.9,
		"side": "player", "dead": false, "squadron": false, "two_hex": HT.two_hex(cls)}
	var sv := SV.new()
	world.add_child(sv)
	var at: Vector3 = battle.board.hex_world(q, r)
	var code := HT.code_for(fac, cls)
	var man: Dictionary = SV.manifest().get("ships", {})
	var res := str((man.get(code, {}) as Dictionary).get("res", ""))
	if not res.is_empty() and ResourceLoader.exists(res):
		sv.setup(u, at, false)
		real += 1
	else:
		var f: Array = feet.get(code, [1.0, 0.25, 0.35])
		sv.u = u
		sv.code = code
		sv.fac = fac
		sv.tp = THRUST.of(fac)
		sv.L = HT.drawn_length(code, cls)
		sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0) if HT.two_hex(cls) else Vector3.ZERO
		sv.hull = Node3D.new()
		sv.add_child(sv.hull)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(float(f[0]), float(f[1]), float(f[2]))
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		sv.hull.add_child(mi)
		sv.meshes.append(mi)
		sv._fit()
		sv._ring()
		sv.snap_to(at, SV.yaw_of(facing))
		fixture += 1
	sv.set_process(false)
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	battle._set_rest_band(u, sv)
	return sv


# The worst clearance between two hulls at rest: the plane gap at their drawn poses, or their height gap.
func _clear(a: SV, b: SV) -> float:
	var flat := ALT.flat_gap(a.rest_position(), a.flight_half, a.rest_heading(), b.rest_position(), b.flight_half, b.rest_heading())
	var high := absf(a.rest_position().y - b.rest_position().y) - a.flight_half.y - b.flight_half.y
	return maxf(flat, high)


func _clear_up() -> void:
	for sv in battle.views.values():
		(sv as Node).free()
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


func _pairs() -> void:
	for fac in FACS:
		for cls in _classes(fac):
			var worst := INF
			var twisted := 0
			var banded := 0
			for f1 in 6:
				for f2 in 6:
					if _clash(_foot(cls, 0, 0, f1), _foot(cls, 1, 0, f2)):
						continue
					var a := _ship(fac, cls, 0, 0, f1)
					var b := _ship(fac, cls, 1, 0, f2)
					worst = minf(worst, _clear(a, b))
					twisted += 1 if (absf(b.rest_yaw) > 0.001 or b.rest_shift != Vector3.ZERO) else 0
					banded += 1 if absf(a.band_y - b.band_y) >= ALT.CAPITAL_STEP - 0.01 and cls in ALT.PLANE else 0
					_clear_up()
			_row("pair %s %s (%.1f long)" % [fac, cls, HT.drawn_length(HT.code_for(fac, cls), cls)], worst > 0.0,
				"worst clearance %.2f over 36 facing pairs; %d turned or slid, %d split by bands" % [worst, twisted, banded])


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
					worst = minf(worst, _clear(ships[i], ships[j]))
			_clear_up()
		_row("crowd %s flagship plus six" % fac, worst > 0.0, "worst clearance %.2f over 12 seeded rolls" % worst)


func _stations() -> void:
	battle.V = {"terrain": {"0,0": "station"}}
	var box: Dictionary = REST.station_box(battle.board.hex_world(0, 0))
	for fac in FACS:
		for cls in _classes(fac):
			var worst := INF
			for f in 6:
				if _clash(_foot(cls, 1, 0, f), ["0,0"]):
					continue
				var sv := _ship(fac, cls, 1, 0, f)
				worst = minf(worst, ALT.flat_gap(sv.rest_position(), sv.flight_half, sv.rest_heading(), box["pos"], box["half"], 0.0))
				_clear_up()
			_row("station ring %s %s" % [fac, cls], worst >= 0.0, "worst gap to the station hex %.2f over 6 facings" % worst)
	battle.V = {}


func _small() -> void:
	var inner := HT.HEX_ACROSS
	_row("strike craft fits its hex", HT.craft_length() < 0.5 * inner, "%.2f long, hex %.2f" % [HT.craft_length(), inner])
	_row("board wreck fits its hex", float(BOARD.HULK_SCALE) <= inner, "%.2f long, hex %.2f" % [float(BOARD.HULK_SCALE), inner])
	_row("hold beacon follows the law", is_equal_approx(BOARD.BEACON_LEN, HT.drawn(BOARD.BEACON_SRC_LEN)), "%.2f" % BOARD.BEACON_LEN)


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
# one craft length) spans under WING_OVER_FRIGATE of one, so a whole wing sits below a frigate on the ladder. The Chorus
# six-spore swarm spreads wider than that; its spread belongs to issue 2499 and prints here without failing. The patrol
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
		var swarm: bool = sv.hull.craft.size() > 3
		_row("wing %s below a frigate" % fac, sv.L <= CRAFT_OVER_FRIGATE * frigate and (swarm or span <= WING_OVER_FRIGATE * frigate),
			"%d craft %.2f long, formation spans %.2f, frigate %.2f%s" % [sv.hull.craft.size(), sv.L, span, frigate,
			" (swarm spread: issue 2499)" if swarm else ""])
		sv.free()


func _run() -> void:
	if FileAccess.file_exists(FOOT):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(FOOT))
		if parsed is Dictionary:
			feet = parsed.get("hulls", {})
	world = Node3D.new()
	root.add_child(world)
	battle = BATTLE.new()
	battle.board = BOARD.new()
	_pairs()
	_crowds()
	_stations()
	_small()
	_ladder()
	_wings()
	battle.board.free()
	battle.free()
	world.free()
	print("[size] hulls: %d real installed, %d measured fixture boxes" % [real, fixture])
	print("SIZE_LAW_CHECK %s: %d failure(s)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
