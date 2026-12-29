extends RefCounted
# Issue 4242 (Option B1 of issue 4239): battle.gd's flight and glide planning, moved here unchanged. It turns a ruled move
# into what the hull flies (glide steps, nose-first legs, paces, the fitted flight box, the obstacles it must clear) and
# solves each hull's drawn rest pose and height band (issue 2471, RULEBOOK 7.10 and 7.10a). Presentation only: nothing
# here reads or changes the rules (RULEBOOK 7.4), and nothing awaits.
#
# A leaf module: it never preloads battle.gd. Every function is static; one that reads the battle's state (its board,
# views, view model, settings or move tuning) takes the battle node as b, read duck-typed, so the state, its lifetime and
# the tuning constants stay on the battle. battle.gd keeps thin facades under the old names for the checks and benches
# that call them on a battle (_glide_plan_data, _set_rest_band, _glide_steps, _nose_first and others); the names here
# keep battle.gd's spelling so the two read side by side.

const ShipView := preload("res://render/ship_view.gd")
const ALT_BAND := preload("res://render/altitude_band.gd")   # issue 1582
const REST_POSE := preload("res://render/rest_pose.gd")   # issue 2471: the drawn rest pose (RULEBOOK 7.10a)
const BLOCKERS := preload("res://world/blocker_visuals.gd")   # issue 2471: its solid-hex inventory


# issue 1581: an escort's pace factor k at size 0, easing to 1 at battleship size (the size scale sk)
static func _escort_k(sk: float, k: float) -> float:
	return lerpf(k, 1.0, clampf(sk, 0.0, 1.0))


# issue 1581: a move flown on thrusters is this many times slower than a burn: 1.6 for an escort (a frigate's two-hex
# back-off about 25 to 19 units a second) to issue 521's 1.45 from battleship up
static func _slide_pace(sk: float) -> float:
	return lerpf(SLIDE_PACE_ESCORT, SLIDE_PACE, clampf(sk, 0.0, 1.0))


# issue 1581: where in a flown move the guns of a Burn and fire start to turn: once the hull is braking for its last
# stop (from the speed profile: the last time it runs over half its cruise), or at 70 percent of the move when unclear
static func _pre_aim_at(sv) -> float:
	var ds: PackedFloat32Array = sv.gl_ds
	if ds.size() < 3 or float(sv.gl_T) <= 0.0:
		return 0.7
	var hexd := float(sv.gl_hexd)
	for i in range(ds.size() - 2, -1, -1):
		if (ds[i + 1] - ds[i]) / float(sv.gl_dtg) > 0.5 * hexd:
			var lead: float = sv.gl_clear_lead
			return clampf((lead + float(sv.gl_tm0) + float(i) * float(sv.gl_dtg)) / (float(sv.gl_T) + 2.0 * lead), 0.3, 0.95)
	return 0.7


# Cinematic moves as segments from rest to rest (ship_view.gd play_moves): consecutive turn steps make one turn about
# the centre; consecutive translation steps (ahead, sidestep, back off: the heading never changes in them) make one run.
# Weights share the move's time (the B2 pace is unchanged): a turn step weighs PACE.rot, a heavier hull spending a little
# more of its time on a turn; a run weighs its steps plus a little for its thrust-up and thrust-down.
static func _move_segments(b, sv, path: Array, mass: float, flip_ok := false) -> Array:
	var out: Array = []
	var la: float = sv.cur_yaw
	var pos := Vector3(sv.position.x, 0, sv.position.z)
	for st in path:
		var a: float = la + angle_difference(la, ShipView.yaw_of(st["f"]))
		if b._jt(st.get("rot")):
			if out.is_empty() or out[-1]["kind"] != "turn":
				out.append({"kind": "turn", "a0": la, "a1": a, "w": 0.0})
			out[-1]["a1"] = a
			out[-1]["w"] = float(out[-1]["w"]) + float(b.PACE["rot"]) * lerpf(0.9, 1.25, mass)
		else:
			if out.is_empty() or out[-1]["kind"] != "run":
				out.append({"kind": "run", "pts": [pos], "yaw": la, "w": 0.35, "fwd": 0, "other": 0})
			if b._jt(st.get("slip")) or b._jt(st.get("rev")) or (st.get("over") != null and float(st.get("over")) != 0.0):
				out[-1]["other"] = int(out[-1]["other"]) + 1
			else:
				out[-1]["fwd"] = int(out[-1]["fwd"]) + 1
			var ov := float(st.get("over", 0)) if st.get("over") != null else 0.0
			var p: Vector3 = b.board.hex_world(st["q"], st["r"])
			p.y = (9.0 if ov > 0 else -7.5) if ov != 0.0 else 0.0
			out[-1]["pts"].append(p)
			out[-1]["w"] = float(out[-1]["w"]) + 1.0
			pos = Vector3(p.x, 0, p.z)
		la = a
	# flip and burn (test): a straight run of 3 hexes or more on a cruiser or bigger
	if flip_ok:
		for g in out:
			if g["kind"] == "run" and int(g["other"]) == 0 and int(g["fwd"]) >= 3:
				g["flip"] = true
	# a run that ends over or under an obstacle still comes back to the board plane
	for g in out:
		if g["kind"] == "run":
			var last: Vector3 = g["pts"][-1]
			if absf(last.y) > 0.01:
				g["pts"].append(Vector3(last.x, 0, last.z))
	return out


static func _move_mass(b, u: Dictionary) -> float:
	var sk := (float(u.get("size", 0.5)) - 0.5) / 0.45
	return 0.0 if bool(u.get("squadron", false)) else clampf(sk if sk <= 1.0 else 1.0 + (sk - 1.0) * 0.5, 0.0, b.MOVE_SK_MAX)


static func _flight_half(b, sv: ShipView, bank_degrees: float, scale := 1.0) -> Vector3:
	# The fitted dimensions come from ShipView's HullTable-sized mesh box, at the drawn rest scale when one is given
	# (issue 2471: a hull drawn smaller to keep out of a solid hex).
	var half := sv.flight_half * scale
	if half == Vector3.ZERO:
		return half
	var bank_sin := sin(deg_to_rad(bank_degrees))
	var nod_sin := sin(deg_to_rad(ShipView.TRIM_LIMIT if not b.reduce_motion else 0.0))
	# issue 3157: the idle sway's reach past the rest box (zero unless VS_IDLE_MOTION is on)
	half += sv.idle_reach() * scale
	# No wave heave or unmodelled drift. Reserve only the rotations the view can apply.
	return half + Vector3((half.y + half.z * bank_sin) * nod_sin,
		half.x * nod_sin + half.z * bank_sin, half.y * bank_sin)


static func _bank_limit(b, u: Dictionary) -> float:
	if bool(u.get("squadron", false)) or b.reduce_motion:
		return 0.0
	var cls := str(u.get("cls", ""))
	return 0.0 if cls in ALT_BAND.PLANE or cls == "Carrier" else (5.5 if cls == "Cruiser" else 12.0)


static func _hull_obstacles(b, sv: ShipView, ram_target := "") -> Array:
	var boxes: Array = []
	for id in b.views:
		var other := b.views[id] as ShipView
		if not is_instance_valid(other) or other == sv or other.dead or not other.visible or not other.squad_kind.is_empty() or other.flight_half == Vector3.ZERO:
			continue
		# issue 2471: each hull where it is drawn at rest (its rest pose), not its rules root
		boxes.append({"pos": other.rest_position() + Vector3.UP * other.elev, "yaw": other.rest_heading(),
			"half": _flight_half(b, other, 0.0, other.rest_scale), "ram_target": id == ram_target})
	return boxes


# Issue 2471 (RULEBOOK 7.10a): the plane obstacles a hull's rest pose must clear: every other hull at its drawn rest pose
# (soft) and every solid hex (hard: map holes and every BLOCKING terrain cell, read through the board's own blocker
# inventory, world/blocker_visuals.gd solid_cells). Strike wings patrol above the ships and are left out.
static func _rest_obstacles(b, sv: ShipView) -> Array:
	var boxes := _hull_obstacles(b, sv)
	if is_instance_valid(b.board):
		for cell: Vector2i in BLOCKERS.solid_cells(b.V, b.TBL.get("BLOCKING", {})):
			boxes.append_array(REST_POSE.solid_hex_boxes(b.board.hex_world(cell.x, cell.y)))
	return boxes


# Issue 2471: the rest pose for a hull standing at pos with the rules facing yaw (its drawn twist and slide).
static func _solve_rest(b, u: Dictionary, sv: ShipView, pos: Vector3, yaw: float) -> Dictionary:
	if b.title_backdrop or sv.flight_half == Vector3.ZERO or not sv.squad_kind.is_empty() or bool(u.get("squadron", false)):
		return {"yaw": 0.0, "shift": Vector3.ZERO, "scale": 1.0}
	# R497: a two-hex hull is centred half a hex ahead of its stern (its rules root); it twists or slides from there
	var at := pos + Basis(Vector3.UP, yaw) * sv.foot_shift
	return REST_POSE.solve(Vector3(at.x, 0.0, at.z), yaw, _flight_half(b, sv, 0.0), _rest_obstacles(b, sv))


# Issue 2471: hulls share the room. Every idle hull near this one whose drawn hull sits too close solves its own rest pose
# again (it eases there; its rules root and band stay), and takes the new pose when it leaves that hull more room on the
# plane than its old one without reaching into a solid hex. A few passes let a crowd settle: a turn on every side clears
# far more than one hull turning alone. Small crowds only, so it stays cheap.
const SETTLE_PASSES := 4
const HEX_REACH := 17.33   # one neighbour step


static func _nudge_neighbours(b, sv: ShipView) -> void:
	if b.title_backdrop or sv.flight_half == Vector3.ZERO or not sv.squad_kind.is_empty():
		return
	for pass_i in SETTLE_PASSES:
		var moved := false
		for id in _rest_crowd(b, sv):
			var other := b.views[id] as ShipView
			var now := _rest_score(b, other)
			if now[0] >= REST_POSE.MARGIN and now[1] >= 0.0:
				continue
			var r := _solve_rest(b, b.VU.get(id, {}), other, other.position, other.cur_yaw)
			var after := [float(r.get("gap", INF)), float(r.get("solid_gap", INF))]
			if after[1] >= 0.0 and (now[1] < 0.0 or after[0] > now[0] + 0.05):
				other.set_rest(float(r["yaw"]), r["shift"], float(r.get("scale", 1.0)))   # the target pose; the view eases there
				moved = true
		if not moved:
			return


# The idle hulls within reach of sv's drawn hull, sv itself included.
static func _rest_crowd(b, sv: ShipView) -> Array:
	var out: Array = []
	var reach := 2.0 * Vector2(sv.flight_half.x, sv.flight_half.z).length() + 2.0 * REST_POSE.SLIDE_MAX + HEX_REACH
	var center := sv.footprint_position()
	for id in b.views:
		var other := b.views[id] as ShipView
		if not is_instance_valid(other) or other.dead or (other != sv and other.busy()) or not other.visible \
				or not other.squad_kind.is_empty() or other.flight_half == Vector3.ZERO:
			continue
		if other.footprint_position().distance_to(center) <= reach:
			out.append(id)
	return out


# A hull's worst plane gap at its current rest pose: [to other hulls, to solid hexes].
static func _rest_score(b, sv: ShipView) -> Array:
	var half := _flight_half(b, sv, 0.0, sv.rest_scale)
	var hulls: Array = []
	var solids: Array = []
	for box in _rest_obstacles(b, sv):
		(solids if bool(box.get("solid", false)) else hulls).append(box)
	return [REST_POSE.worst_gap(sv.rest_position(), half, sv.rest_heading(), hulls),
		REST_POSE.worst_gap(sv.rest_position(), half, sv.rest_heading(), solids)]


static func _set_rest_band(b, u: Dictionary, sv: ShipView) -> void:
	var y := ALT_BAND.height(u)
	var rest := _solve_rest(b, u, sv, sv.position, sv.cur_yaw)
	sv.set_rest(float(rest["yaw"]), rest["shift"], float(rest.get("scale", 1.0)))
	if float(rest.get("gap", INF)) < REST_POSE.MARGIN or float(rest.get("solid_gap", INF)) < 0.0:
		# not clear on its own: let the idle neighbours turn too, then take the room they leave
		_nudge_neighbours(b, sv)
		rest = _solve_rest(b, u, sv, sv.position, sv.cur_yaw)
		sv.set_rest(float(rest["yaw"]), rest["shift"], float(rest.get("scale", 1.0)))
	if not b.title_backdrop and y != ALT_BAND.WING and sv.flight_half != Vector3.ZERO:
		var half := _flight_half(b, sv, 0.0, sv.rest_scale)
		var obstacles := _flight_obstacles(b, sv, [], half) if is_instance_valid(b.board) else _hull_obstacles(b, sv)
		var at := sv.position + sv.rest_offset()
		y = ALT_BAND.resting_band(at, sv.rest_heading(), half, sv.hull_lift, y, obstacles, str(u.get("cls", "")) in ALT_BAND.PLANE)
	sv.set_band(y)


# What a ship clears over one hex, as one box: the box round _rock_boxes.
static func _rock_box(b, q: int, r: int) -> Dictionary:
	var boxes := _rock_boxes(b, q, r)
	if boxes.size() == 1:
		return boxes[0]
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for box in boxes:
		var ends: AABB = Transform3D(Basis(Vector3.UP, float(box["yaw"])), box["pos"]) * AABB(-box["half"], box["half"] * 2.0)
		lo = lo.min(ends.position)
		hi = hi.max(ends.end)
	return {"pos": (lo + hi) * 0.5, "yaw": 0.0, "half": (hi - lo) * 0.5}


# The same in the pieces the solver tests: a solid rock hole's hex gives a box out to each of its sides, as far as the
# drawn rock goes (issue 4273, blocker_visuals.gd flight_boxes); any other hex gives one box.
static func _rock_boxes(b, q: int, r: int) -> Array:
	var p: Vector3 = b.board.hex_world(q, r)
	var props = b.board.blocker_visuals
	var rock = props.visuals.get(b.board.key(q, r)) if is_instance_valid(props) else null
	if is_instance_valid(rock) and rock.is_inside_tree() and b.is_inside_tree():
		var bounds := AABB()
		var to_battle: Transform3D = b.global_transform.affine_inverse()
		var solid = props.get("flight_boxes")   # null on a check's bare stand-in
		var drawn: Array = solid.get(b.board.key(q, r), []) if solid is Dictionary else []
		if not drawn.is_empty():
			var to: Transform3D = to_battle * props.global_transform
			return drawn.map(func(box: Dictionary) -> Dictionary: return {"pos": to * (box["pos"] as Vector3), "yaw": box["yaw"], "half": box["half"]})
		for child in rock.get_children():
			if child is MeshInstance3D and child.mesh != null:
				var extent: AABB = (to_battle * child.global_transform) * child.get_aabb()
				bounds = extent if bounds.size == Vector3.ZERO else bounds.merge(extent)
		if bounds.size != Vector3.ZERO:
			return [{"pos": bounds.get_center(), "yaw": 0.0, "half": bounds.size * 0.5}]
	if b.V.get("terrain", {}).get(b.board.key(q, r)) == "rock":
		# The terrain renderer batches rotating rocks. Reserve its whole inner-hex footprint.
		return [{"pos": p + Vector3.UP * 2.5, "yaw": 0.0, "half": Vector3(8.7, 8.7, 8.7)}]
	return [{"pos": p + Vector3.UP * 1.8, "yaw": 0.0, "half": Vector3(8.7, 6.3, 8.7)}]


const ROCK_REACH := 14.5   # the furthest a hex's rock boxes go from its middle (m4a_blockers_comets_check)
static func _flight_obstacles(b, sv: ShipView, steps: Array, half: Vector3, ram_target := "") -> Array:
	if half == Vector3.ZERO:
		return []
	var lo := sv.position
	var hi := lo
	for step in steps:
		if step["kind"] == "move":
			lo = lo.min(step["p"])
			hi = hi.max(step["p"])
	var radius := Vector2(half.x, half.z).length() + 1.0 + sv.foot_shift.length()   # R497: a two-hex hull is drawn up to half a hex ahead of its stern, all round a pivot
	var boxes: Array = []
	for box in _hull_obstacles(b, sv, ram_target):
		var ext: Vector3 = box["half"]
		if _near_flight_box(box["pos"], lo, hi, radius + Vector2(ext.x, ext.z).length()):
			boxes.append(box)
	for cell: Vector2i in _rock_cells(b).values():
		if not _near_flight_box(b.board.hex_world(cell.x, cell.y), lo, hi, radius + ROCK_REACH):
			continue
		for box in _rock_boxes(b, cell.x, cell.y):
			var ext: Vector3 = box["half"]
			if _near_flight_box(box["pos"], lo, hi, radius + Vector2(ext.x, ext.z).length()):
				boxes.append(box)
	return boxes


# The asteroid hexes on the board (rock terrain and asteroid holes; hulks, stations, the dead star and planets are not rock).
static func _rock_cells(b) -> Dictionary:
	var rock_cells := {}
	for hole in b.V.get("map", {}).get("holes", []):
		if str(hole.get("kind", "")) in ["hulk", "station", "deadstar", "planet"]:
			continue
		for cell in hole.get("cells", []):
			rock_cells[b.board.key(cell[0], cell[1])] = Vector2i(cell[0], cell[1])
	var terrain: Dictionary = b.V.get("terrain", {})
	for key in terrain:
		if terrain[key] == "rock" and not rock_cells.has(key):
			var qr: PackedStringArray = str(key).split(",")
			rock_cells[key] = Vector2i(int(qr[0]), int(qr[1]))
	return rock_cells


# issue 3125: the hex centres of the asteroid hexes a move passes over (a ship may fly above or below a rock for +1
# movement but never end on it), in path order. The glide plays evt_asteroid_scrape as the hull crosses each one.
static func _scrape_points(b, path: Array) -> Array:
	var rocks := _rock_cells(b)
	var out: Array = []
	if rocks.is_empty():
		return out
	for st in path:
		if b._jt(st.get("rot")) or not st.has("q") or not st.has("r"):
			continue
		if rocks.has(b.board.key(int(st["q"]), int(st["r"]))):
			out.append(b.board.hex_world(int(st["q"]), int(st["r"])))
	return out


static func _near_flight_box(p: Vector3, lo: Vector3, hi: Vector3, margin: float) -> bool:
	return p.x >= lo.x - margin and p.x <= hi.x + margin and p.z >= lo.z - margin and p.z <= hi.z + margin


# Project both rims at the live pitch and yaw. The full height bounds keep
# a tilted horn inside its envelope. Height never steers the charge.
static func _ram_rim(outline: PackedVector2Array, box: AABB, pose: Transform3D) -> PackedVector2Array:
	var points := PackedVector2Array()
	for y: float in [box.position.y, box.end.y]:
		for p: Vector2 in outline:
			var v := pose * Vector3(p.x, y, p.y)
			points.append(Vector2(v.x, v.z))
	return Geometry2D.convex_hull(points)


# The first contact of two convex rims sliding along X is a vertex of
# either rim meeting an edge of the other at the same Z.
static func _ram_clearance(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var gap := INF
	for side in 2:
		var edges := a if side == 0 else b
		var vertices := b if side == 0 else a
		for i in edges.size() - 1:
			var p := edges[i]
			var q := edges[i + 1]
			if absf(p.y - q.y) < 0.000001:
				continue
			for v: Vector2 in vertices:
				if v.y < minf(p.y, q.y) or v.y > maxf(p.y, q.y):
					continue
				var d := v.x - lerpf(p.x, q.x, (v.y - p.y) / (q.y - p.y))
				gap = minf(gap, d if side == 0 else -d)
	return maxf(gap - 0.001, 0.0) if gap < ShipView.HT.HEX_ACROSS else 0.0  # Allow for triangle snapping.


static func _ram_gap(sv: ShipView, target_ref: WeakRef, finish: Transform3D) -> float:
	var target := target_ref.get_ref() as ShipView
	if target == null or target.dead or not is_instance_valid(target.hull) or target.attach == null:
		return 0.0
	if not is_instance_valid(sv) or not is_instance_valid(sv.hull) or sv.attach == null:
		return 0.0
	var a := ShipView.ram_outline(sv.attach.tm)
	var b := ShipView.ram_outline(target.attach.tm)
	if a.is_empty() or b.is_empty():
		sv._ram_gap = Callable()  # Skip reach for this charge, even if the outline arrives before impact.
		return 0.0
	var plate := finish.affine_inverse() * target.transform * target._jet_motion()
	return _ram_clearance(_ram_rim(a, sv.attach.box, sv._jet_motion()), _ram_rim(b, target.attach.box, plate))


# One adapter from the rules route to the rendered preview and the played glide.
static func _glide_plan_data(b, sv: ShipView, u: Dictionary, path: Array, charge: bool, ram_target := "") -> Dictionary:
	var sk := _move_mass(b, u)
	var wing := bool(u.get("squadron", false))
	var cls := str(u.get("cls", ""))
	var capital := cls in ALT_BAND.PLANE
	var corner := 0.28 if capital or cls == "Carrier" else (0.48 if cls == "Cruiser" else 0.65)
	var steps := _glide_steps(b, sv, path, sk)
	var bank_degrees := _bank_limit(b, u) if steps.any(func(step): return step.has("corner_angle")) else 0.0
	var half := _flight_half(b, sv, bank_degrees)
	var last: Dictionary = steps[-1] if not steps.is_empty() else {}
	var jets_only := bool(last.get("thrusters", false))
	var pace := lerpf(b.MOVE_HEX[0], b.MOVE_HEX[1], sk) * pow(float(b.MOVE_PER.get(str(u.get("fac", "")), 1.0)), 0.35)
	pace *= b.MOVE_SQUAD if wing else 1.0
	if b.movement != "brisk":
		pace *= _escort_k(sk, b.MOVE_ESCORT_PACE)
	var unit_s: float = pace * b.MOVE_CRUISE * (_slide_pace(sk) if jets_only else 1.0) * (0.72 if charge else 1.0) / 1000.0
	var obstacles := [] if wing else _flight_obstacles(b, sv, steps, half, ram_target)
	var end_band := sv.band_y if charge else ALT_BAND.height(u)
	var end := sv.position
	for step in steps:
		if step["kind"] == "move":
			end = step["p"]
	var end_yaw := ShipView.yaw_of(path[-1]["f"]) if not path.is_empty() else sv.cur_yaw
	# issue 2471: the drawn rest pose at the end hex, solved before the band so the band sees where the hull is drawn
	var rest := {"yaw": 0.0, "shift": Vector3.ZERO, "scale": 1.0} if charge else _solve_rest(b, u, sv, end, end_yaw)
	if not charge and not obstacles.is_empty():
		var at := Vector3(end.x, end.y, end.z) + Basis(Vector3.UP, end_yaw) * ((rest["shift"] as Vector3) + sv.foot_shift)   # R497: the drawn centre
		var end_half := _flight_half(b, sv, 0.0, float(rest.get("scale", 1.0)))   # at the drawn rest scale, like _set_rest_band
		end_band = ALT_BAND.resting_band(at, end_yaw + float(rest["yaw"]), end_half, sv.hull_lift, ALT_BAND.height(u), obstacles, capital)
	var opts := {
		"rest_yaw": float(rest["yaw"]), "rest_shift": rest["shift"], "rest_scale": float(rest.get("scale", 1.0)),
		"mass": sk, "cap": b.MOVE_CAP / 1000.0, "thrusters": jets_only, "nose_first": bool(last.get("nose_first", false)),
		"corner_pace": corner, "bank_degrees": bank_degrees, "end_band": end_band, "clear_half": half,
		"obstacles": obstacles, "charge": charge, "wing": wing}
	if charge and not end.is_equal_approx(sv.position) and is_instance_valid(b.views.get(ram_target)):
		opts["ram_gap"] = _ram_gap.bind(sv, weakref(b.views[ram_target]), Transform3D(Basis(Vector3.UP, end_yaw), end))
	return {"steps": steps, "unit_s": unit_s, "pace": pace, "opts": opts}


# One weighted glide step per ruled turn and hex. Runs longer than one hex
# turn the nose into the course, except a deliberate slide or back-off.
static func _glide_steps(b, sv, path: Array, sk: float) -> Array:
	var out: Array = []
	var la: float = sv.cur_yaw
	for st in path:
		var a: float = la + angle_difference(la, ShipView.yaw_of(st["f"]))
		if b._jt(st.get("rot")):
			out.append({"kind": "turn", "yaw": a, "w": _turn_w(b, la, a, sk)})
		else:
			var ov := float(st.get("over", 0)) if st.get("over") != null else 0.0
			var p: Vector3 = b.board.hex_world(st["q"], st["r"])
			p.y = _pass_height(b, sv, ov, int(st["q"]), int(st["r"])) if ov != 0.0 and sv.squad_kind.is_empty() else 0.0
			var step := {"kind": "move", "p": p, "w": 1.0, "slide": b._jt(st.get("slip")) or b._jt(st.get("rev"))}
			if ov < 0.0 and sv.squad_kind.is_empty():
				step["cross"] = true
			out.append(step)
		la = a
	var n_hex := 0
	for g in out:
		n_hex += 1 if g["kind"] == "move" else 0
	if n_hex <= 1:
		if n_hex == 1:
			for g in out:
				if g["kind"] == "move" and bool(g["slide"]):
					out[-1]["thrusters"] = true
		return out
	return _nose_first(b, out, sv.position, float(sv.cur_yaw), la, sk)


static func _turn_w(b, a0: float, a1: float, sk: float) -> float:
	return lerpf(b.MOVE_ROT[0], b.MOVE_ROT[1], sk) * _escort_k(sk, b.MOVE_ESCORT_TURN) * maxf(absf(angle_difference(a0, a1)) / (PI / 3.0), 0.5)


# Preserve the rules' over/under intent at the pass knot, using fitted heights.
static func _pass_height(b, sv: ShipView, ov: float, q: int, r: int) -> float:
	var own := sv.band_y + sv.hull_lift
	var pad := _flight_half(b, sv, 0.0).y + ALT_BAND.CLEAR_MARGIN
	if ov > 0.0:
		var box := _rock_box(b, q, r)
		return maxf(0.0, (box["pos"] as Vector3).y + (box["half"] as Vector3).y + pad - own)
	var depth := 0.0
	for uu in b.VU.values():
		if bool(uu.get("dead", false)) or bool(uu.get("squadron", false)):
			continue
		if not (uu.get("foot", [uu]) as Array).any(func(h): return int(h.q) == q and int(h.r) == r):
			continue
		var other: ShipView = b.views.get(uu["id"])
		if is_instance_valid(other) and other != sv and not other.dead and other.squad_kind.is_empty():
			depth = minf(depth, other.visual_position().y - _flight_half(b, other, 0.0, other.rest_scale).y - pad - own)
	return depth


# Issue 521 tuning values (judged by eye on the issue 521 strips; movement_spec.md section 1):
const LEG_TOL := 0.55        # hex centres within this share of a hex of a straight line fly as one leg (a zigzag of two
                             # hex directions is one straight diagonal run, not a heading change every hex)
const LEG_PULL := 0.85       # inside a leg the hull is drawn this share of the way onto the straight line, so it still
                             # passes inside every hex of the ruled route (issue 1581: was 0.6; the hull came within
                             # 0.3 hex of each centre and wove 0.2 hex about its line, a 23 degree skid off a held nose;
                             # now 0.43 from a centre, 0.08 off the line, and the nose follows the rest)
const ASTERN := 2.1          # radians: a run this far behind both the heading and the final facing is backed on retro jets
const SLIDE_PACE := 1.45     # a move flown only on thrusters (a one-hex slide, a straight back-off) takes this many times
                             # the burn's time per hex: visibly slower and gentler than the main engine (battleship up)
const SLIDE_PACE_ESCORT := 1.6   # issue 1581: an escort's thruster moves, slower still (see _slide_pace)


# A move of two hexes or more as the ship would fly it: the route's hex centres are split into straight legs; the nose
# comes round onto each leg before the burn (a turn before the run, or at a corner), the main engine does the travelling,
# and the ship turns to the rules' final facing while it brakes (play_glide's trailing turn). A one-hex leg that the
# rules flew as a sidestep or back-off stays a slide on the heading of the leg before it (the dogleg drift); a run
# straight astern of both the heading and the final facing is backed on retro jets.
# Returns the glide steps; "thrusters" in the last step's dict says the whole move is flown on thrusters.
static func _nose_first(b, rsteps: Array, p0: Vector3, yaw0: float, yaw_end: float, sk: float) -> Array:
	var pts: Array = [Vector3(p0.x, 0.0, p0.z)]
	var slide: Array = []
	var cross: Array = [false]
	for g in rsteps:
		if g["kind"] == "move":
			pts.append(g["p"])
			slide.append(bool(g.get("slide", false)))
			cross.append(bool(g.get("cross", false)))
	var flat: Array = []
	for q in pts:
		flat.append(Vector2((q as Vector3).x, (q as Vector3).z))
	var hexd := 0.0
	for i in flat.size() - 1:
		hexd += ((flat[i + 1] as Vector2) - (flat[i] as Vector2)).length()
	hexd = maxf(hexd / maxf(flat.size() - 1, 1), 1.0)
	var keep := {0: true, flat.size() - 1: true}
	_rdp(flat, 0, flat.size() - 1, LEG_TOL * hexd, keep)
	var idx: Array = keep.keys()
	idx.sort()
	var out: Array = []
	var h := yaw0
	var engine := false
	for li in idx.size() - 1:
		var i0 := int(idx[li])
		var i1 := int(idx[li + 1])
		var d: Vector2 = (flat[i1] as Vector2) - (flat[i0] as Vector2)
		var head := h
		var powered := false
		if d.length() > 1e-3 and not (i1 - i0 == 1 and bool(slide[i0])):
			var tgt := atan2(-d.y, d.x)   # ShipView's yaw: the bow is (cos yaw, 0, -sin yaw)
			if not (absf(angle_difference(h, tgt)) > ASTERN and absf(angle_difference(yaw_end, tgt)) > ASTERN):
				head = h + angle_difference(h, tgt)
				engine = true
				powered = true
		if absf(angle_difference(h, head)) > 0.02:
			out.append({"kind": "turn", "yaw": head, "w": _turn_w(b, h, head, sk)})
		h = head
		var ln := d.normalized() if d.length() > 1e-3 else Vector2.ZERO
		for i in range(i0 + 1, i1 + 1):
			var q: Vector3 = pts[i]
			if i < i1:
				var rel: Vector2 = (flat[i] as Vector2) - (flat[i0] as Vector2)
				var on: Vector2 = (flat[i0] as Vector2) + ln * rel.dot(ln)
				var pulled: Vector2 = (flat[i] as Vector2).lerp(on, LEG_PULL)
				q = Vector3(pulled.x, q.y, pulled.y)
			var step := {"kind": "move", "p": q, "w": 1.0, "slide": not powered}
			if cross[i]:
				step["cross"] = true
			if i == i1 and li + 2 < idx.size():
				# A true leg junction, not the small weave left inside a diagonal leg.
				var next_leg: Vector2 = (flat[idx[li + 2]] as Vector2) - (flat[i1] as Vector2)
				step["corner_angle"] = absf(d.angle_to(next_leg))
			out.append(step)
	if absf(angle_difference(h, yaw_end)) > 0.02:
		out.append({"kind": "turn", "yaw": h + angle_difference(h, yaw_end), "w": _turn_w(b, h, yaw_end, sk)})
	if not out.is_empty():
		out[-1]["thrusters"] = not engine
		out[-1]["nose_first"] = true
	return out


# Ramer-Douglas-Peucker: keep the points that stand more than tol off the straight line between kept points
static func _rdp(flat: Array, i0: int, i1: int, tol: float, keep: Dictionary) -> void:
	if i1 - i0 < 2:
		return
	var a: Vector2 = flat[i0]
	var b: Vector2 = flat[i1]
	var ab := b - a
	var worst := -1.0
	var wi := -1
	for i in range(i0 + 1, i1):
		var p: Vector2 = flat[i]
		var dev := (p - a).length() if ab.length() < 1e-3 else absf(ab.cross(p - a)) / ab.length()
		if dev > worst:
			worst = dev
			wi = i
	if worst > tol:
		keep[wi] = true
		_rdp(flat, i0, wi, tol, keep)
		_rdp(flat, wi, i1, tol, keep)
