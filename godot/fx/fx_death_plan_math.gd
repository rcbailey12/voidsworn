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


## Issue 4326: one plan laid out flat for the loops that ask where each triangle goes. Every static call and every read of
## another object takes a lock the whole process shares, and _piece_at made up to a dozen for each point; here a point
## costs one or two. piece_at is _piece_at and along is fx_death.gd _along_break, with the same sums in the same order, so
## the answers are the same to the bit (fx/test/lossless_perf_pass6_check.gd). The plan must not change while one is in use.
static var perf6 := OS.get_environment("VS_LOSSLESS_PERF6") != "0"


class Points:
	var L := 1.0
	var authored := false
	# the machines' boxes
	var has_mach := false
	var mach_all := AABB()
	var bins: Array[PackedInt32Array] = []
	var boxes: Array[AABB] = []
	var mach_x0 := 0.0
	var mach_bw := 1.0
	var mach_piece := PackedInt32Array()
	# the bite
	var has_bite := false
	var bite_c := Vector3.ZERO
	var bite_rx := 1.0
	var bite_ry := 1.0
	var drilled := false
	var drill := 0.0
	var bite_out := Vector3.ZERO
	var bite_subs := PackedVector3Array()
	var bite_first := 0
	var bite_w := Vector2i.ZERO
	# the chips
	var has_chips := false
	var band := 0.0
	var seeds := PackedVector3Array()
	var per := 0
	var chips_first := 0
	var chip_reach := 0.0
	# the breaks, one entry each
	var n := 0
	var parent := PackedInt32Array()     # -1: none
	var piece := PackedInt32Array()
	var on_path := PackedByteArray()
	var paths: Array[PackedVector2Array] = []
	var near := PackedFloat64Array()
	var xmin := PackedFloat64Array()
	var xmax := PackedFloat64Array()
	var lo := PackedFloat64Array()       # left of lo and right of hi the path only gives the side
	var hi := PackedFloat64Array()
	var tall := PackedByteArray()        # the waves read the height only near the flanks
	var cy := PackedFloat64Array()
	var cz := PackedFloat64Array()
	var hw := PackedFloat64Array()
	var at := PackedVector3Array()
	var nrm := PackedVector3Array()
	var side := PackedVector3Array()
	var k := PackedFloat64Array()
	var zk := PackedFloat64Array()
	var w_from := PackedInt32Array()
	var w_to := PackedInt32Array()
	var f := PackedFloat64Array()        # this point's distance to each break
	# every wave of the plan: direction times wave number, phase, amplitude
	var wd := PackedVector3Array()
	var wp := PackedFloat64Array()
	var wa := PackedFloat64Array()

	func _init(plan: Dictionary) -> void:
		if plan.is_empty():
			return
		L = float(plan.get("L", 1.0))
		authored = bool(plan.get("authored", false))
		var mach: Dictionary = plan.get("mach", {})
		if not mach.is_empty():
			has_mach = true
			mach_all = mach["all"]
			for row: PackedInt32Array in mach["bins"]:
				bins.append(row)
			for box: AABB in mach["boxes"]:
				boxes.append(box)
			mach_x0 = float(mach["x0"])
			mach_bw = float(mach["bw"])
			mach_piece = mach["piece"]
		var bite: Dictionary = plan.get("bite", {})
		if not bite.is_empty():
			has_bite = true
			bite_c = bite["c"]
			bite_rx = float(bite["rx"])
			bite_ry = float(bite["ry"])
			drilled = bite.has("drill")
			if drilled:
				drill = float(bite["drill"])
				bite_out = bite["out"]
			bite_subs = bite["subs"]
			bite_first = int(bite["first"])
			bite_w = _waves_in(bite["waves"])
		var chips: Dictionary = plan.get("chips", {})
		if not chips.is_empty():
			has_chips = true
			band = float(chips["band"])
			seeds = chips["seeds"]
			per = int(chips["per"])
			chips_first = int(chips["first"])
			chip_reach = float(chips["reach"]) * float(chips["reach"])
		for b: Dictionary in plan["breaks"]:
			n += 1
			parent.append(int(b["parent"]) if b.has("parent") else -1)
			piece.append(int(b["piece"]) if b.has("piece") else -1)
			var pathed := b.has("path")
			on_path.append(1 if pathed else 0)
			paths.append(b["path"] if pathed else PackedVector2Array())
			near.append(float(b["near"]) if pathed else 0.0)
			xmin.append(float(b["xmin"]) if pathed else 0.0)
			xmax.append(float(b["xmax"]) if pathed else 0.0)
			lo.append(xmin[-1] - near[-1])
			hi.append(xmax[-1] + near[-1])
			var high := pathed or b.has("cy")
			tall.append(1 if high else 0)
			cy.append(float(b["cy"]) if high else 0.0)
			cz.append(float(b["cz"]) if high else 0.0)
			hw.append(float(b["hw"]) if high else 1.0)
			at.append(Vector3.ZERO if pathed else b["at"])
			nrm.append(Vector3.ZERO if pathed else b["n"])
			side.append(Vector3.ZERO if pathed else b["side"])
			k.append(0.0 if pathed else float(b["k"]))
			zk.append(0.0 if pathed else float(b["zk"]))
			var span := _waves_in(b["waves"])
			w_from.append(span.x)
			w_to.append(span.y)
		f.resize(n)

	func _waves_in(waves: Array) -> Vector2i:
		var from := wd.size()
		for w: Array in waves:
			wd.append(w[0])
			wp.append(float(w[1]))
			wa.append(float(w[2]))
		return Vector2i(from, wd.size())

	# _piece_at: _machine_at, then _plan_assign
	func piece_at(q: Vector3) -> int:
		if has_mach and mach_all.has_point(q):
			var bi := int(floor((q.x - mach_x0) / mach_bw))
			if bi >= 0 and bi < bins.size():
				var best := -1
				var bd := INF
				for m in bins[bi]:
					var bb := boxes[m]
					if not bb.has_point(q): continue
					var d := (q - bb.get_center()).abs() / (bb.size * 0.5).max(Vector3.ONE * 1e-6)
					var dn := maxf(d.x, maxf(d.y, d.z))
					if dn < bd:
						bd = dn
						best = m
				if best >= 0: return mach_piece[best]
		if has_bite:
			var d: Vector3 = q - bite_c
			var e := Vector2(d.x / bite_rx, Vector2(d.y, d.z).length() / bite_ry).length_squared()
			if drilled:
				var tdep := d.dot(bite_out)
				var dp := d - bite_out * tdep
				e = Vector2(dp.x / bite_rx, Vector2(dp.y, dp.z).length() / bite_ry).length_squared()
				if tdep < -drill: e = INF
				elif e < 1.35 and e + _waves_at(bite_w.x, bite_w.y, bite_c + dp) < 1.0: e = -1.0
				else: e = INF
			if e < 1.35 and e + _waves_at(bite_w.x, bite_w.y, q) < 1.0:
				var best := 0
				var bd := INF
				for j in bite_subs.size():
					var dd := q.distance_squared_to(bite_subs[j])
					if dd < bd:
						bd = dd
						best = j
				return bite_first + best
		var main := 0
		for i in n:
			var fi: float
			if on_path[i] != 0 and q.x < lo[i]: fi = q.x - xmin[i]
			elif on_path[i] != 0 and q.x > hi[i]: fi = q.x - xmax[i]
			else: fi = _break(i, q)
			f[i] = fi
			if fi > 0.0 and parent[i] < 0: main += 1
			if has_chips and absf(fi) < band:
				var best := -1
				var bd := INF
				for j in range(i * per, (i + 1) * per):
					var dd := q.distance_squared_to(seeds[j])
					if dd < bd:
						bd = dd
						best = j
				if best >= 0 and bd < chip_reach: return chips_first + best
		if authored:
			for i in n:
				if parent[i] >= 0 and main == parent[i] and f[i] > 0.0: main = piece[i]
		return main

	# _break_f inside a path's reach, or for a plane
	func _break(i: int, q: Vector3) -> float:
		var qw := q
		if tall[i] != 0:
			var s := clampf(absf(q.z - cz[i]) / hw[i], 0.0, 1.0)
			s *= s
			qw = Vector3(q.x, cy[i] + (q.y - cy[i]) * s * s, q.z)
		var v := 0.0
		for j in range(w_from[i], w_to[i]):
			v += sin(wd[j].dot(qw) + wp[j]) * wa[j]
		if on_path[i] == 0:
			var d: Vector3 = q - at[i]
			return d.dot(nrm[i]) - k[i] * absf(d.dot(side[i]) - zk[i]) + v
		# _path_f
		var pp := paths[i]
		var m := pp.size()
		var crossings := 0
		var hx := INF
		if q.z < pp[0].y:
			hx = absf(pp[0].x - q.x)
			if pp[0].x > q.x: crossings += 1
		if q.z >= pp[m - 1].y:
			hx = minf(hx, absf(pp[m - 1].x - q.x))
			if pp[m - 1].x > q.x: crossings += 1
		for j in m - 1:
			var a := pp[j]
			var c := pp[j + 1]
			if (a.y > q.z) == (c.y > q.z): continue
			var xi := a.x + (q.z - a.y) * (c.x - a.x) / (c.y - a.y)
			hx = minf(hx, absf(xi - q.x))
			if xi > q.x: crossings += 1
		var d := hx
		if d < near[i]:
			var p2 := Vector2(q.x, q.z)
			if q.z < pp[0].y: d = minf(d, p2.distance_to(pp[0]))
			if q.z > pp[m - 1].y: d = minf(d, p2.distance_to(pp[m - 1]))
			for j in m - 1:
				d = minf(d, p2.distance_to(Geometry2D.get_closest_point_to_segment(p2, pp[j], pp[j + 1])))
		return (-d if crossings % 2 == 1 else d) + v

	func _break_any(i: int, q: Vector3) -> float:
		if on_path[i] != 0 and q.x < lo[i]: return q.x - xmin[i]
		if on_path[i] != 0 and q.x > hi[i]: return q.x - xmax[i]
		return _break(i, q)

	func _waves_at(from: int, to: int, q: Vector3) -> float:
		var v := 0.0
		for j in range(from, to):
			v += sin(wd[j].dot(q) + wp[j]) * wa[j]
		return v

	# fx_death.gd _along_break, for the calm plan
	func along(p0: Vector3, p1: Vector3, p2: Vector3) -> bool:
		var out := (p1 - p0).cross(p2 - p0)
		if out.length_squared() < 1e-20: return false
		out = out.normalized()
		var c := (p0 + p1 + p2) / 3.0
		var best := -1
		var close := L * 0.03
		for i in n:
			var fi: float
			if on_path[i] != 0 and c.x < lo[i]: fi = absf(c.x - xmin[i])
			elif on_path[i] != 0 and c.x > hi[i]: fi = absf(c.x - xmax[i])
			else: fi = absf(_break(i, c))
			if fi < close:
				close = fi
				best = i
		if best < 0: return false
		var h := L * 0.004
		var g := Vector3(_break_any(best, c + Vector3(h, 0, 0)) - _break_any(best, c - Vector3(h, 0, 0)),
			_break_any(best, c + Vector3(0, h, 0)) - _break_any(best, c - Vector3(0, h, 0)),
			_break_any(best, c + Vector3(0, 0, h)) - _break_any(best, c - Vector3(0, 0, h)))
		if g.length_squared() < 1e-20: return false
		return absf(g.normalized().dot(out)) > 0.87
