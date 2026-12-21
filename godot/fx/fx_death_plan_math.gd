extends RefCounted
## Issue 4249 (Wave B2 of 4239): the fracture plan's point functions, split out of fx_death.gd with no change in behaviour.
## fracture_plan in fx_death.gd builds the plan (issue 484: blown apart, not sliced); everything here is a plain function of
## a point and the plan, so the cut's worker lanes label each triangle by its centre. fx_death.gd keeps a facade for each.
## Worker lanes run these: never `== null`, `!= null` or `not <Object>` here (issue 3499).
## A leaf: it never preloads fx_death.gd.


# A few random plane waves: [direction * wave number, phase, amplitude]. Mostly across the hull (small x part), so the
# teeth run along the break.
static func _waves(r: RandomNumberGenerator, L: float, amp: float, count: int, lam_frac := 0.16) -> Array:
	var out: Array = []
	var lam := L * lam_frac
	var a := amp
	for i in count:
		var d := Vector3(r.randf_range(-0.35, 0.35), r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0)).normalized()
		out.append([d * (TAU / maxf(lam, 0.0001)), r.randf() * TAU, a])
		lam *= 0.5
		a *= 0.55
	return out


static func _wave_sum(waves: Array, q: Vector3) -> float:
	var v := 0.0
	for w: Array in waves:
		v += sin((w[0] as Vector3).dot(q) + float(w[1])) * float(w[2])
	return v


# The signed distance (roughly) to one break: positive on its +x side.
static func _break_f(b: Dictionary, q: Vector3) -> float:
	if b.has("path"):
		# far from the path its waves (at most 0.022 of the length) cannot change the side: skip them
		if q.x < float(b["xmin"]) - float(b["near"]): return q.x - float(b["xmin"])
		if q.x > float(b["xmax"]) + float(b["near"]): return q.x - float(b["xmax"])
		# the waves tear the plating raggedly in side view near the flanks and in plan over the deck, and the insides with
		# it: the height only counts near the flanks (s near 1), so a deck tears where the plating above it tears
		var s := clampf(absf(q.z - float(b["cz"])) / float(b["hw"]), 0.0, 1.0)
		s *= s
		var qw := Vector3(q.x, float(b["cy"]) + (q.y - float(b["cy"])) * s * s, q.z)
		var waves: Array = b["waves"]
		return _path_f(b, q) + _wave_sum(waves, qw)
	var b_at: Vector3 = b["at"]
	var b_n: Vector3 = b["n"]
	var b_side: Vector3 = b["side"]
	var waves: Array = b["waves"]
	var d: Vector3 = q - b_at
	if b.has("cy"):
		# issue 2429: a crosswise joint with no authored path (an added breakup joint) tears the same way, so a liner or a room
		# wall right under the plating stays with the plating over it (the raw height in the waves parted them: V16_37's
		# added joint left 32 inside triangles outside their piece)
		var s := clampf(absf(q.z - float(b["cz"])) / float(b["hw"]), 0.0, 1.0)
		s *= s
		var qw := Vector3(q.x, float(b["cy"]) + (q.y - float(b["cy"])) * s * s, q.z)
		return d.dot(b_n) - float(b["k"]) * absf(d.dot(b_side) - float(b["zk"])) + _wave_sum(waves, qw)
	return d.dot(b_n) - float(b["k"]) * absf(d.dot(b_side) - float(b["zk"])) + _wave_sum(waves, q)


# Issue 600 (R226, RULEBOOK 5.17): a seam's authored plan path, read from the export (its one home, R225). The path runs
# across the beam as (x, z) points from -z to +z and on past both ends at its end x; the sign comes from how many times a
# line from the point toward +x crosses it (even: the +x side), the size from the nearest crossing along x, or the
# nearest path segment when the point is close. Far from the path only the side matters, so it answers from its x range.
static func _path_f(b: Dictionary, q: Vector3) -> float:
	var near: float = b["near"]
	if q.x < float(b["xmin"]) - near: return q.x - float(b["xmin"])
	if q.x > float(b["xmax"]) + near: return q.x - float(b["xmax"])
	var pp: PackedVector2Array = b["path"]
	var n := pp.size()
	var crossings := 0
	var hx := INF
	# the two ends run on along z at their own x
	if q.z < pp[0].y:
		hx = absf(pp[0].x - q.x)
		if pp[0].x > q.x: crossings += 1
	if q.z >= pp[n - 1].y:
		hx = minf(hx, absf(pp[n - 1].x - q.x))
		if pp[n - 1].x > q.x: crossings += 1
	for i in n - 1:
		var a := pp[i]
		var c := pp[i + 1]
		if (a.y > q.z) == (c.y > q.z): continue
		var xi := a.x + (q.z - a.y) * (c.x - a.x) / (c.y - a.y)
		hx = minf(hx, absf(xi - q.x))
		if xi > q.x: crossings += 1
	var d := hx
	if d < near:
		var p2 := Vector2(q.x, q.z)
		if q.z < pp[0].y: d = minf(d, p2.distance_to(pp[0]))
		if q.z > pp[n - 1].y: d = minf(d, p2.distance_to(pp[n - 1]))
		for i in n - 1:
			d = minf(d, p2.distance_to(Geometry2D.get_closest_point_to_segment(p2, pp[i], pp[i + 1])))
	return -d if crossings % 2 == 1 else d


# The x of a seam at a point across the beam: on its path where it has one (the nearest crossing to `at`), else its plane.
static func _break_x(b: Dictionary, z: float) -> float:
	if not b.has("path"): return float((b["at"] as Vector3).x)
	var pp: PackedVector2Array = b["path"]
	if z <= pp[0].y: return pp[0].x
	if z >= pp[pp.size() - 1].y: return pp[pp.size() - 1].x
	var best := float((b["at"] as Vector3).x)
	var bd := INF
	for i in pp.size() - 1:
		var a := pp[i]
		var c := pp[i + 1]
		if (a.y > z) == (c.y > z): continue
		var xi := a.x + (z - a.y) * (c.x - a.x) / (c.y - a.y)
		if absf(xi - float((b["at"] as Vector3).x)) < bd:
			bd = absf(xi - float((b["at"] as Vector3).x))
			best = xi
	return best


# Issue 600 (R226): the machine (gun, turret ring, engine, claw, mast...) whose box from the export holds a point, or -1.
# Where boxes overlap, the one whose centre is nearest in its own size wins.
static func _machine_at(plan: Dictionary, q: Vector3) -> int:
	var mach: Dictionary = plan.get("mach", {})
	if mach.is_empty() or not (mach["all"] as AABB).has_point(q): return -1
	var bins: Array = mach["bins"]
	var bi := int(floor((q.x - float(mach["x0"])) / float(mach["bw"])))
	if bi < 0 or bi >= bins.size(): return -1
	var boxes: Array = mach["boxes"]
	var best := -1
	var bd := INF
	for k in (bins[bi] as PackedInt32Array):
		var bb: AABB = boxes[k]
		if not bb.has_point(q): continue
		var d := (q - bb.get_center()).abs() / (bb.size * 0.5).max(Vector3.ONE * 1e-6)
		var dn := maxf(d.x, maxf(d.y, d.z))
		if dn < bd:
			bd = dn
			best = k
	return best


# The piece a point goes to: a machine's own piece wherever its box holds the point (it never tears), else the plan.
static func _piece_at(plan: Dictionary, q: Vector3) -> int:
	var m := _machine_at(plan, q)
	if m >= 0:
		var mach: Dictionary = plan["mach"]
		var mach_piece: PackedInt32Array = mach["piece"]
		return int(mach_piece[m])
	return _plan_assign(plan, q)


# The main piece a point belongs to (0 at the hull's low x end), ignoring the bite and the chips.
static func _plan_main(plan: Dictionary, q: Vector3) -> int:
	var i := 0
	var breaks: Array = plan["breaks"]
	for b: Dictionary in breaks:
		if b.has("parent"): continue
		if _break_f(b, q) > 0.0: i += 1
	for b: Dictionary in breaks:
		if b.has("parent") and i == int(b["parent"]) and _break_f(b, q) > 0.0: i = int(b["piece"])
	return i


# The piece a triangle centre belongs to: a bite fragment, a chip, or a main piece.
static func _plan_assign(plan: Dictionary, q: Vector3) -> int:
	var bite: Dictionary = plan["bite"]
	if not bite.is_empty():
		var bite_c: Vector3 = bite["c"]
		var bite_waves: Array = bite["waves"]
		var d: Vector3 = q - bite_c
		var e := Vector2(d.x / float(bite["rx"]), Vector2(d.y, d.z).length() / float(bite["ry"])).length_squared()
		if bite.has("drill"):
			# issue 600: on an authored hull the bite is a short shaft into the hull from the hit side, so the plating, its
			# liner and the decks under it go together (an ellipsoid took the plating and left the liner over the hole)
			var out: Vector3 = bite["out"]
			var tdep := d.dot(out)
			var dp := d - out * tdep
			e = Vector2(dp.x / float(bite["rx"]), Vector2(dp.y, dp.z).length() / float(bite["ry"])).length_squared()
			if tdep < -float(bite["drill"]): e = INF
			elif e < 1.35 and e + _wave_sum(bite_waves, bite_c + dp) < 1.0: e = -1.0   # walls along the shaft
			else: e = INF
		if e < 1.35 and e + _wave_sum(bite_waves, q) < 1.0:   # the two waves add at most 0.34
			var subs: PackedVector3Array = bite["subs"]
			var best := 0
			var bd := INF
			for j in subs.size():
				var dd := q.distance_squared_to(subs[j])
				if dd < bd:
					bd = dd
					best = j
			return int(bite["first"]) + best
	var chips: Dictionary = plan["chips"]
	var breaks: Array = plan["breaks"]
	var main := 0
	for bi in breaks.size():
		var br: Dictionary = breaks[bi]
		var f := _break_f(br, q)
		if f > 0.0 and not br.has("parent"): main += 1
		if not chips.is_empty() and absf(f) < float(chips["band"]):
			var seeds: PackedVector3Array = chips["seeds"]
			var best := -1
			var bd := INF
			for j in range(bi * int(chips["per"]), (bi + 1) * int(chips["per"])):
				var dd := q.distance_squared_to(seeds[j])
				if dd < bd:
					bd = dd
					best = j
			if best >= 0 and bd < float(chips["reach"]) * float(chips["reach"]): return int(chips["first"]) + best
	if bool(plan.get("authored", false)):
		for b: Dictionary in breaks:
			if b.has("parent") and main == int(b["parent"]) and _break_f(b, q) > 0.0: main = int(b["piece"])
	return main


static func _uf_find(root: PackedInt32Array, i: int) -> int:
	while root[i] != i:
		root[i] = root[root[i]]
		i = root[i]
	return i
