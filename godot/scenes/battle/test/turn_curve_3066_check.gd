extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3066 (R554, Ryan Dec 6 2026): gentle turns are flown as one curve; sharp reversals still pivot. Headless. Builds
# real rules routes, turns them into glide steps through battle.gd's own _glide_steps and bank limit, flies them through
# ShipView.play_glide at the battle's pace and 60 frames a second, and checks and logs, per class:
#   - every move ends exactly on the rules' last hex and final facing and passes inside every route hex (7.4);
#   - a 60 or 90 degree bend inside a move never drops below a set share of the move's peak speed (no corner stop);
#   - a gentle (60 degree) turn at the start or end of a move is flown, not pivoted at rest: the drive is lit and the
#     hull is under way before the nose has come half round, and it never spins faster than its own turn in place;
#   - a 120 or 180 degree reversal still pivots at rest (the hull holds still while the nose comes most of the way round);
#   - bank (7.5): frigates and cruisers bank in their ranges on a bend, capitals and carriers stay exactly level, and
#     Reduce motion removes bank and the climb trim;
#   - a climb over a rock trims the nose up to 3 to 5 degrees, never more.
#   godot --headless --path godot --script res://scenes/battle/test/turn_curve_3066_check.gd
const MOVE_HEX := [560.0, 860.0]
# class, size, drawn length, bank range on a 60 degree bend (degrees)
const CLASSES := [["Frigate", 0.46, 6.5, Vector2(6.0, 14.0)], ["Cruiser", 0.78, 14.5, Vector2(4.0, 6.0)],
	["Carrier", 0.9, 20.0, Vector2.ZERO], ["Battleship", 0.97, 21.0, Vector2.ZERO], ["Dreadnought", 1.18, 27.0, Vector2.ZERO]]
const DIRS := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
# "A" ahead, "S" slip to starboard, "T" turn to starboard, "U" turn to port
const ROUTES := {
	"bend60_mid": ["A", "T", "A", "A"],
	"bend60_late": ["A", "A", "T", "A"],
	"bend90": ["S", "A", "S", "A", "U", "A", "A"],
	"start60": ["T", "A", "A", "A"],
	"end60": ["A", "A", "A", "T"],
	"both60": ["T", "A", "A", "T"],
	"one_hex60": ["T", "A"],
	"start120": ["T", "T", "A", "A"],
	"corner120": ["A", "A", "T", "T", "A", "A"],
	"corner180": ["A", "A", "T", "T", "T", "A"],
}
const SPEED_FLOOR := {"bend60_mid": 0.3, "bend60_late": 0.3, "bend90": 0.25}

var fails: Array = []
var B
var SV


func _init() -> void:
	GUARD.arm(self, "turn_curve_3066_check")
	SV = load("res://render/ship_view.gd")
	B = load("res://scenes/battle/battle.gd").new()
	B.board = load("res://render/board.gd").new()
	print("class       route        time    min speed  rest pivot  nose round at 0.02 / 0.1 hex  peak turn / in place  bank")
	for c in CLASSES:
		var sk := _mass(float(c[1]))
		var inplace := _inplace_peak(c, sk)
		for name in ROUTES:
			var r := _fly(c, sk, name)
			print("%-11s %-12s %5.2f s   %4.2f       %4.2f s      %5.1f / %5.1f deg             %4.0f / %4.0f deg/s      %5.2f deg" % [
				c[0], name, r.dur, r.minv, r.rest_pivot, r.turned_early, r.turned_at_move, r.peak_turn, inplace, r.bank])
			_check(c, name, r, inplace)
		# Reduce motion: no bank, no climb trim
		B.reduce_motion = true
		var calm := _fly(c, sk, "bend60_mid", true)
		B.reduce_motion = false
		if calm.bank != 0.0:
			fails.append("%s: Reduce motion still banks (%.2f deg)" % [c[0], calm.bank])
		var climb := _climb(c, sk, false)
		var climb_calm := _climb(c, sk, true)
		print("%-11s climb trim %.2f deg (Reduce motion %.2f)" % [c[0], climb, climb_calm])
		# the climb trim (up to 4 degrees, 3 on a capital) rides on the ignition and braking nod: 5 degrees at most in all
		if climb < 1.0 or climb > 5.0:
			fails.append("%s: climb trim %.2f deg, wanted 1 to 5" % [c[0], climb])
		if climb_calm > 1e-4:
			fails.append("%s: Reduce motion still trims the nose on a climb" % c[0])
	B.board.free()
	B.free()
	if fails.is_empty():
		print("turn curve 3066: PASS")
		quit(0)
	else:
		for m in fails:
			printerr("turn curve 3066: FAIL: " + str(m))
		quit(1)


static func _mass(size: float) -> float:
	var sk := (size - 0.5) / 0.45
	return clampf(sk if sk <= 1.0 else 1.0 + (sk - 1.0) * 0.5, 0.0, 1.4)


func _path(name: String) -> Array:
	var q := 0
	var r := 0
	var f := 0
	var out: Array = []
	for s in ROUTES[name]:
		if s == "T" or s == "U":
			f = (f + (1 if s == "T" else 5)) % 6
			out.append({"q": q, "r": r, "f": f, "rot": true})
			continue
		var df: int = {"A": f, "S": (f + 1) % 6}[s]
		q += int(DIRS[df][0])
		r += int(DIRS[df][1])
		var st := {"q": q, "r": r, "f": f}
		if s == "S":
			st["slip"] = 1
		out.append(st)
	return out


func _view(c: Array, calm := false):
	var sv = SV.new()
	sv.set_process(false)
	root.add_child(sv)
	sv.u = {"id": "t", "fac": "voidsworn", "cls": c[0]}
	sv.calm = calm
	sv.L = float(c[2]) * 1.6
	sv.half_w = sv.L * 0.12
	sv.half_h = sv.L * 0.06
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	sv._ring()
	sv.position = B.board.hex_world(0, 0)
	sv.cur_yaw = 0.0
	sv.rotation.y = 0.0
	return sv


func _unit_s(sk: float, jets_only: bool) -> float:
	var per: float = lerpf(MOVE_HEX[0], MOVE_HEX[1], sk) * float(B._escort_k(sk, B.MOVE_ESCORT_PACE))
	return per * B.MOVE_CRUISE * (B._slide_pace(sk) if jets_only else 1.0) / 1000.0


func _inplace_peak(c: Array, sk: float) -> float:
	var r := _fly(c, sk, "", false, [{"q": 0, "r": 0, "f": 1, "rot": true}])
	return float(r.peak_turn)


func _fly(c: Array, sk: float, name: String, calm := false, path_in: Array = []) -> Dictionary:
	var sv = _view(c, calm)
	var path: Array = path_in if not path_in.is_empty() else _path(name)
	var u := {"cls": c[0], "squadron": false}
	var steps: Array = B._glide_steps(sv, path, sk)
	var jets_only: bool = not steps.is_empty() and bool((steps[-1] as Dictionary).get("thrusters", false))
	var gopts := {"mass": sk, "cap": 7.0, "thrusters": jets_only, "bank_degrees": float(B._bank_limit(u)),
		"nose_first": not steps.is_empty() and bool((steps[-1] as Dictionary).get("nose_first", false))}
	sv.play_glide(steps, _unit_s(sk, jets_only), gopts)
	var cells: Array = []
	for st in path:
		if not st.has("rot"):
			cells.append(B.board.hex_world(st["q"], st["r"]))
	var near: Array = []
	for _h in cells:
		near.append(INF)
	var dt := 1.0 / 60.0
	var t := 0.0
	var tel: Array = []
	var prev_pos: Vector3 = sv.position
	var start: Vector3 = sv.position
	var prev_yaw := 0.0
	var bank := 0.0
	while sv.burning() and t < 14.0:
		sv._process(dt)
		t += dt
		var mv := Vector2(sv.position.x - prev_pos.x, sv.position.z - prev_pos.z)
		tel.append({"v": mv.length() / dt, "yr": rad_to_deg(absf(angle_difference(prev_yaw, float(sv.cur_yaw)))) / dt, "yaw": float(sv.cur_yaw),
			"moved": Vector2(sv.position.x - start.x, sv.position.z - start.z).length(), "thrust": float(sv.thrust)})
		bank = maxf(bank, absf(rad_to_deg(float(sv.bank))))
		for k in cells.size():
			near[k] = minf(float(near[k]), Vector2(sv.position.x - (cells[k] as Vector3).x, sv.position.z - (cells[k] as Vector3).z).length())
		prev_pos = sv.position
		prev_yaw = float(sv.cur_yaw)
	var end_err := 0.0
	if not cells.is_empty():
		end_err = Vector2(sv.position.x - (cells[-1] as Vector3).x, sv.position.z - (cells[-1] as Vector3).z).length()
	var yaw_err := absf(angle_difference(float(sv.cur_yaw), SV.yaw_of(path[-1]["f"])))
	sv.queue_free()
	var vpk := 0.0
	var ypk := 0.0
	for x in tel:
		vpk = maxf(vpk, float(x.v))
		ypk = maxf(ypk, float(x.yr))
	# under way: from the first frame at half the peak speed to the last one
	var i0 := 0
	var i1 := tel.size() - 1
	while i0 < tel.size() and float(tel[i0].v) < 0.5 * vpk:
		i0 += 1
	while i1 > 0 and float(tel[i1].v) < 0.5 * vpk:
		i1 -= 1
	var minv := 1.0
	for i in range(i0, i1 + 1):
		minv = minf(minv, float(tel[i].v) / maxf(vpk, 1e-6))
	# time spent turning with the hull all but still (under 5 percent of its peak speed)
	var rest_pivot := 0.0
	for x in tel:
		if float(x.v) < 0.05 * vpk and float(x.yr) > 3.0:
			rest_pivot += dt
	# how far the nose had come round when the hull had moved a fiftieth and a tenth of a hex
	var turned := 0.0
	var turned_early := 0.0
	for x in tel:
		if float(x.moved) > 0.02 * B.board.HW and turned_early == 0.0:
			turned_early = rad_to_deg(absf(float(x.yaw)))
		if float(x.moved) > 0.1 * B.board.HW:
			turned = rad_to_deg(absf(float(x.yaw)))
			break
	return {"dur": t, "minv": minv, "rest_pivot": rest_pivot, "turned_at_move": turned, "turned_early": turned_early, "peak_turn": ypk, "bank": bank,
		"end_err": end_err, "yaw_err": yaw_err, "near": near, "tel": tel, "vpk": vpk}


func _check(c: Array, name: String, r: Dictionary, inplace: float) -> void:
	var tag := "%s %s" % [c[0], name]
	if float(r.end_err) > 1e-3 or float(r.yaw_err) > 1e-4:
		fails.append("%s: ends off its hex or facing (%.4f units, %.5f rad)" % [tag, r.end_err, r.yaw_err])
	for k in (r.near as Array).size():
		if float(r.near[k]) > 0.45 * B.board.HW:
			fails.append("%s: passes %.2f hexes from route hex %d" % [tag, float(r.near[k]) / B.board.HW, k + 1])
	if SPEED_FLOOR.has(name) and float(r.minv) < float(SPEED_FLOOR[name]):
		fails.append("%s: drops to %.2f of its peak speed at the bend (floor %.2f)" % [tag, r.minv, SPEED_FLOOR[name]])
	# the new flown end curves never spin the hull faster than its own turn in place (corners: movement_flight_check)
	if name in ["start60", "end60", "both60", "one_hex60"] and float(r.peak_turn) > inplace * 1.1 + 1.0:
		fails.append("%s: turns at %.0f deg/s, faster than its own turn in place (%.0f)" % [tag, r.peak_turn, inplace])
	if name in ["start60", "both60", "one_hex60"]:
		# flown, not pivoted (main pivots 57 of the 60 degrees with the hull still and the drive dark): the hull is under
		# way before the nose is half round, and the last quarter of the swing at least is flown past the first tenth of a hex
		if float(r.turned_early) > 30.0 or float(r.turned_at_move) > 45.0:
			fails.append("%s: the nose came %.0f degrees round by a fiftieth of a hex and %.0f by a tenth (a pivot)" % [tag, r.turned_early, r.turned_at_move])
		var lit := false
		for x in r.tel:
			if absf(rad_to_deg(float(x.yaw))) > 15.0:
				break
			lit = lit or float(x.thrust) > 0.3
		if not lit:
			fails.append("%s: the drive is not lit before the nose swings" % tag)
	if name in ["start120"]:
		if float(r.turned_at_move) < 90.0:
			fails.append("%s: a 120 degree start no longer pivots first (%.0f degrees round at the first tenth of a hex)" % [tag, r.turned_at_move])
	if name in ["corner120", "corner180"]:
		var need := 0.5 * (120.0 if name == "corner120" else 180.0) / (inplace if inplace > 0.0 else 1.0)
		if float(r.rest_pivot) < need:
			fails.append("%s: a sharp reversal no longer pivots at rest (%.2f s, wanted %.2f s)" % [tag, r.rest_pivot, need])
	var bounds: Vector2 = c[3]
	if name in ["bend60_mid", "bend60_late"]:
		if bounds == Vector2.ZERO:
			if float(r.bank) != 0.0:
				fails.append("%s: a capital banks %.2f degrees (R554: level)" % [tag, r.bank])
		elif float(r.bank) < bounds.x or float(r.bank) > bounds.y:
			fails.append("%s: banks %.2f degrees, outside %.0f to %.0f" % [tag, r.bank, bounds.x, bounds.y])
	elif bounds == Vector2.ZERO and float(r.bank) != 0.0:
		fails.append("%s: a capital banks %.2f degrees (R554: level)" % [tag, r.bank])


# a three-hex run straight over a rock in the middle hex; the largest nose trim (degrees)
func _climb(c: Array, sk: float, calm: bool) -> float:
	var sv = _view(c, calm)
	var hd: float = B.board.HW
	var steps := [{"kind": "move", "p": Vector3(hd, 0, 0), "w": 1.0}, {"kind": "move", "p": Vector3(2.0 * hd, sv.L * 0.18, 0), "w": 1.0},
		{"kind": "move", "p": Vector3(3.0 * hd, 0, 0), "w": 1.0}]
	sv.position = Vector3.ZERO
	sv.play_glide(steps, _unit_s(sk, false), {"mass": sk, "cap": 7.0})
	var peak := 0.0
	var t := 0.0
	while sv.burning() and t < 14.0:
		sv._process(1.0 / 60.0)
		t += 1.0 / 60.0
		peak = maxf(peak, absf(rad_to_deg(float(sv.nod))))
	sv.queue_free()
	return peak
