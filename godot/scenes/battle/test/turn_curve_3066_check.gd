extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3066 (R554, Ryan Dec 6 2026): gentle turns are flown as one curve; sharp reversals still pivot. Headless. Builds
# real rules routes, turns them into glide steps through battle.gd's own _glide_steps and bank limit, flies them through
# ShipView.play_glide at the battle's pace and 60 frames a second, and checks and logs, per class:
#   - every move ends exactly on the rules' last hex and final facing and passes inside every route hex (7.4);
#   - a 60 or 90 degree bend inside a move never drops below a set share of the move's peak speed (no corner stop);
#   - a gentle (60 degree) turn at the start or end of a move is flown, not pivoted at rest, and never spins faster than
#     the ship's own turn in place; at the start the nose comes round from the order and the hull pulls away behind it
#     (Neon on PC run 1: no pause): it waits at most 0.3 s longer than a straight start before it moves, the drive is
#     lit before the nose is 15 degrees round, and its course never runs more than 5 degrees ahead of its nose;
#   - (Neon on PC run 4: no S-wiggle, no end creep) the nose never swings back against its own turn (no overshoot past the
#     run's heading or the final facing, no wrong-way swing before the closing turn), and a closing 60 degree turn is
#     mostly flown while the hull brakes: at most 25 degrees of it are left when the hull has all but stopped (main: 54);
#   - a 120 or 180 degree reversal still pivots at rest (the hull holds still while the nose comes most of the way round);
#   - bank (7.5): frigates and cruisers bank in their ranges on a bend, capitals and carriers stay exactly level, and
#     Reduce motion removes bank.
# (The brief's optional climb trim is left out: the battle's clearance box budgets 1.2 degrees of nod, which the
# ignition and braking nod already use; Artoo's review on PR 3073.)
#   godot --headless --path godot --script res://scenes/battle/test/turn_curve_3066_check.gd
const MOVE_HEX := [680.0, 860.0]   # issue 4256: battle.gd MOVE_HEX (escort 560 to 680 ms a hex)
# class, size, drawn length, bank range on a 60 degree bend (degrees)
const CLASSES := [["Frigate", 0.46, 6.5, Vector2(6.0, 14.0)], ["Cruiser", 0.78, 14.5, Vector2(4.0, 6.0)],
	["Carrier", 0.9, 20.0, Vector2.ZERO], ["Battleship", 0.97, 21.0, Vector2.ZERO], ["Dreadnought", 1.18, 27.0, Vector2.ZERO]]
const DIRS := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
# "A" ahead, "S" slip to starboard, "T" turn to starboard, "U" turn to port
const ROUTES := {
	"bend60_mid": ["A", "T", "A", "A"],
	"bend60_late": ["A", "A", "T", "A"],
	"bend90": ["S", "A", "S", "A", "U", "A", "A"],
	"straight3": ["A", "A", "A"],
	"start60": ["T", "A", "A", "A"],
	"end60": ["A", "A", "A", "T"],
	"both60": ["T", "A", "A", "T"],
	"one_hex60": ["T", "A"],
	"start120": ["T", "T", "A", "A"],
	"corner120": ["A", "A", "T", "T", "A", "A"],
	"corner180": ["A", "A", "T", "T", "T", "A"],
}
const GRACE := 0.3   # seconds a 60 degree opening turn may hold the hull at its start beyond a straight start
var straight_still := 0.0
const SPEED_FLOOR := {"bend60_mid": 0.3, "bend60_late": 0.3, "bend90": 0.25}

var fails: Array = []
var B
var SV


func _init() -> void:
	GUARD.arm(self, "turn_curve_3066_check")
	SV = load("res://render/ship_view.gd")
	B = load("res://scenes/battle/battle.gd").new()
	B.board = load("res://render/board.gd").new()
	# Issue 4256: this check flies the battle's own pace; a copy that drifts from battle.gd would test an old one
	if MOVE_HEX != B.MOVE_HEX:
		fails.append("MOVE_HEX copy %s is not battle.gd's %s" % [str(MOVE_HEX), str(B.MOVE_HEX)])
	print("class       route        time    min speed  rest pivot  still at start  course ahead of nose  peak turn / in place  bank       swing back  left at stop")
	for c in CLASSES:
		var sk := _mass(float(c[1]))
		var inplace := _inplace_peak(c, sk)
		straight_still = float(_fly(c, sk, "straight3").still)
		for name in ROUTES:
			var r := _fly(c, sk, name)
			print("%-11s %-12s %5.2f s   %4.2f       %4.2f s      %4.2f s          %5.1f deg             %4.0f / %4.0f deg/s      %5.2f deg  %5.1f deg   %5.1f deg" % [
				c[0], name, r.dur, r.minv, r.rest_pivot, r.still, r.lead, r.peak_turn, inplace, r.bank, r.back, r.left_at_stop])
			_check(c, name, r, inplace)
		# Reduce motion: no bank
		B.reduce_motion = true
		var calm := _fly(c, sk, "bend60_mid", true)
		B.reduce_motion = false
		if calm.bank != 0.0:
			fails.append("%s: Reduce motion still banks (%.2f deg)" % [c[0], calm.bank])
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
	sv.u = {"id": "t", "fac": "sunward", "cls": c[0]}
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
			"course": atan2(-mv.y, mv.x) if mv.length() > 1e-6 else NAN,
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
	# how long the hull sat within 0.05 hex of its start after the order, and how far its course ever ran ahead of its
	# nose in the turn's direction (sideways off its nose) once it moved at 5 percent of its peak speed
	var still := 0.0
	for x in tel:
		if float(x.moved) > 0.05 * B.board.HW:
			break
		still += dt
	var lead := 0.0
	for x in tel:
		if float(x.v) > 0.05 * vpk and not is_nan(float(x.course)):
			lead = maxf(lead, -rad_to_deg(angle_difference(float(x.yaw), float(x.course))))
	# the biggest swing of the nose back against its own move's net turn (0.3 degree hysteresis), and the degrees still
	# to turn once the hull has all but stopped (under 2 percent of its peak speed) at the end
	var net := float(tel[-1].yaw) - float(tel[0].yaw) if not tel.is_empty() else 0.0
	var back := 0.0
	var ext := float(tel[0].yaw) if not tel.is_empty() else 0.0
	for x in tel:
		var y := float(x.yaw)
		if (y - ext) * signf(net) > 0.0:
			ext = y
		back = maxf(back, rad_to_deg((ext - y) * signf(net)))
	var stop_i := tel.size() - 1
	while stop_i > 0 and float(tel[stop_i].v) < 0.02 * vpk:
		stop_i -= 1
	var left_at_stop := rad_to_deg(absf(angle_difference(float(tel[stop_i].yaw), float(tel[-1].yaw)))) if not tel.is_empty() else 0.0
	return {"back": back, "left_at_stop": left_at_stop, "still": still, "lead": lead, "dur": t, "minv": minv, "rest_pivot": rest_pivot, "turned_at_move": turned, "turned_early": turned_early, "peak_turn": ypk, "bank": bank,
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
		# flown, not pivoted (main sat 2.1 s, nose coming round, before a cruiser moved; Neon on run 1: no pause): the nose
		# starts round with the order and the hull pulls away behind it, waiting at most GRACE longer than a straight start
		if float(r.still) > float(straight_still) + GRACE:
			fails.append("%s: the hull waits %.2f s before it moves (a straight start waits %.2f s)" % [tag, r.still, straight_still])
		# and it never sets off sideways: its course stays behind its nose (issue 1581's turn, then burn)
		if float(r.lead) > 5.0:
			fails.append("%s: the hull sets off %.1f degrees ahead of its nose (sideways)" % [tag, r.lead])
		var lit := false
		for x in r.tel:
			if absf(rad_to_deg(float(x.yaw))) > 15.0:
				break
			lit = lit or float(x.thrust) > 0.3
		if not lit:
			fails.append("%s: the drive is not lit before the nose swings" % tag)
	if name in ["start60", "end60", "both60", "one_hex60"] and float(r.back) > 0.5:
		fails.append("%s: the nose swings %.1f degrees back against its turn (an overshoot or a wrong-way swing)" % [tag, r.back])
	if name in ["end60", "both60"] and float(r.left_at_stop) > 25.0:
		fails.append("%s: %.0f degrees of the closing turn are left once the hull has stopped (an end creep)" % [tag, r.left_at_stop])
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

