extends RefCounted
## Issue 4253 (Wave B3 of 4239): the open-bay polish, end-cap breach and Sunward label tear geometry, split out of
## fx_death.gd with no change in behaviour. Issue 2966: open-bay interiors clipped, bent and compacted inside the hull;
## issue 4103: buried transverse end caps carved open; issue 3156: Sunward label pieces given jagged peels and blasted rooms.
## fx_death.gd keeps a facade for each function. _breach_internal_end_caps takes fx_death.gd's lane reserve and batch
## runner as Callables, so this file never preloads it.
## Worker lanes run these: never `== null`, `!= null` or `not <Object>` here (issue 3499).
## Preloads the cut types, the plan math, the section kit, the peel and the caps only; never fx_death.gd.

const CUT_TYPES := preload("res://fx/fx_death_cut_types.gd")
const PLAN := preload("res://fx/fx_death_plan_math.gd")
const SECTION := preload("res://fx/fx_death_section.gd")
const PEEL := preload("res://fx/fx_death_peel.gd")
const CAPS := preload("res://fx/fx_death_caps.gd")
const CutAbort := CUT_TYPES.CutAbort


# Issue 2966 polish: evaluate a point against the plan's bite shaft. Returns Vector2(e_wave, tdep) where e_wave < 1.0
# lies inside the shaft cross-section and tdep is signed height along bite.out (0 at skin, negative inward to -drill).
static func _open_bay_bite_eval(bite: Dictionary, q: Vector3) -> Vector2:
	if bite.is_empty():
		return Vector2(INF, -INF)
	var bc: Vector3 = bite["c"]
	var rx: float = maxf(float(bite["rx"]), 1e-4)
	var ry: float = maxf(float(bite["ry"]), 1e-4)
	var d: Vector3 = q - bc
	var bite_waves: Array = bite["waves"]
	if bite.has("drill"):
		var out_v: Vector3 = bite["out"]
		var tdep: float = d.dot(out_v)
		var dp: Vector3 = d - out_v * tdep
		var e: float = Vector2(dp.x / rx, Vector2(dp.y, dp.z).length() / ry).length_squared()
		if e < 1.55:
			e += PLAN._wave_sum(bite_waves, bc + dp)
		return Vector2(e, tdep)
	var e2: float = Vector2(d.x / rx, Vector2(d.y, d.z).length() / ry).length_squared()
	if e2 < 1.55:
		e2 += PLAN._wave_sum(bite_waves, q)
	return Vector2(e2, 0.0)


# Build tight X-sliced hull envelope bounds and sampled outer-hull points for one piece (worker-safe).
static func _open_bay_hull_slices(pc: Dictionary, abort: CutAbort) -> Dictionary:
	var hbox := AABB()
	var has_h := false
	var pts := PackedVector3Array()
	var surfs: Array = pc["surfs"]
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return {}
		var sd: Dictionary = surfs[si]
		if bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for p: Vector3 in vs:
			if not p.is_finite():
				continue
			if not has_h:
				hbox = AABB(p, Vector3.ZERO)
				has_h = true
			else:
				hbox = hbox.expand(p)
		for i: int in range(0, vs.size(), maxi(1, vs.size() / 96)):
			if vs[i].is_finite():
				pts.append(vs[i])
	if not has_h:
		return {}
	var nbins := 32
	var x0: float = hbox.position.x
	var span_x: float = maxf(hbox.size.x, 1e-4)
	var inv_dx: float = float(nbins) / span_x
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	lo.resize(nbins); lo.fill(Vector3.INF)
	hi.resize(nbins); hi.fill(-Vector3.INF)
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for p: Vector3 in vs:
			if p.is_finite():
				var bi: int = clampi(int((p.x - x0) * inv_dx), 0, nbins - 1)
				lo[bi] = lo[bi].min(p)
				hi[bi] = hi[bi].max(p)
	var ylo_d := PackedFloat32Array()
	var yhi_d := PackedFloat32Array()
	var zlo_d := PackedFloat32Array()
	var zhi_d := PackedFloat32Array()
	var has_d := PackedByteArray()
	ylo_d.resize(nbins); yhi_d.resize(nbins)
	zlo_d.resize(nbins); zhi_d.resize(nbins)
	has_d.resize(nbins)
	for bi: int in nbins:
		var near_lo: Vector3 = lo[maxi(bi - 1, 0)].min(lo[bi]).min(lo[mini(bi + 1, nbins - 1)])
		var near_hi: Vector3 = hi[maxi(bi - 1, 0)].max(hi[bi]).max(hi[mini(bi + 1, nbins - 1)])
		ylo_d[bi] = near_lo.y
		yhi_d[bi] = near_hi.y
		zlo_d[bi] = near_lo.z
		zhi_d[bi] = near_hi.z
		has_d[bi] = 1 if near_lo.y < INF else 0
	return {"box": hbox, "x0": x0, "inv_dx": inv_dx, "nbins": nbins,
		"ylo_d": ylo_d, "yhi_d": yhi_d, "zlo_d": zlo_d, "zhi_d": zhi_d, "has_d": has_d,
		"pts": pts}


static func _open_bay_in_slice(slices: Dictionary, p: Vector3, margin: float) -> bool:
	var nbins: int = int(slices["nbins"])
	var bi: int = clampi(int(floor((p.x - float(slices["x0"])) * float(slices["inv_dx"]))), 0, nbins - 1)
	if slices.has("has_d"):
		var has_d: PackedByteArray = slices["has_d"]
		if has_d[bi] == 0:
			return true
		var ylo_d: PackedFloat32Array = slices["ylo_d"]
		var yhi_d: PackedFloat32Array = slices["yhi_d"]
		var zlo_d: PackedFloat32Array = slices["zlo_d"]
		var zhi_d: PackedFloat32Array = slices["zhi_d"]
		return p.y >= ylo_d[bi] - margin and p.y <= yhi_d[bi] + margin and p.z >= zlo_d[bi] - margin and p.z <= zhi_d[bi] + margin
	# Only a table made by hand comes this far (death_interiors_check hands one over): one row per slice, not yet widened.
	var cnt: PackedInt32Array = slices["cnt"]
	var ylo: PackedFloat32Array = slices["ylo"]
	var yhi: PackedFloat32Array = slices["yhi"]
	var zlo: PackedFloat32Array = slices["zlo"]
	var zhi: PackedFloat32Array = slices["zhi"]
	var min_y: float = INF
	var max_y: float = -INF
	var min_z: float = INF
	var max_z: float = -INF
	var found := false
	for off: int in [-1, 0, 1]:
		var j: int = clampi(bi + off, 0, nbins - 1)
		if cnt[j] <= 0:
			continue
		if ylo[j] < min_y: min_y = ylo[j]
		if yhi[j] > max_y: max_y = yhi[j]
		if zlo[j] < min_z: min_z = zlo[j]
		if zhi[j] > max_z: max_z = zhi[j]
		found = true
	if not found:
		return true
	return p.y >= min_y - margin and p.y <= max_y + margin and p.z >= min_z - margin and p.z <= max_z + margin


static func _open_bay_near_hull(pts: PackedVector3Array, p: Vector3, lim2: float) -> bool:
	for i: int in pts.size():
		if p.distance_squared_to(pts[i]) <= lim2:
			return true
	return false


static func _open_bay_append_skin(pc: Dictionary, out: PackedVector3Array, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		if not bool(sd.get("skin", false)):
			continue
		SECTION._section_faces(sd, out, abort)


static func _open_bay_point_enclosed(tm: TriangleMesh, p: Vector3, tol: float) -> bool:
	if is_same(tm, null):
		return true
	if not tm.intersect_ray(p, Vector3.UP).is_empty() and not tm.intersect_ray(p, Vector3.DOWN).is_empty():
		return true
	if not tm.intersect_ray(p, Vector3.FORWARD).is_empty() and not tm.intersect_ray(p, Vector3.BACK).is_empty():
		return true
	if tol > 0.0:
		for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			var hit: Dictionary = tm.intersect_ray(p, d)
			if not hit.is_empty() and (hit["position"] as Vector3).distance_to(p) <= tol:
				return true
		for off: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			var q: Vector3 = p + off * tol
			if not tm.intersect_ray(q, Vector3.UP).is_empty() and not tm.intersect_ray(q, Vector3.DOWN).is_empty():
				return true
			if not tm.intersect_ray(q, Vector3.FORWARD).is_empty() and not tm.intersect_ray(q, Vector3.BACK).is_empty():
				return true
	return false


static func _open_bay_near_any_break(plan: Dictionary, p: Vector3, band: float) -> bool:
	var breaks: Array = plan.get("breaks", [])
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent"):
			continue
		if absf(PEEL._sunward_break_dist(br, p)) < band:
			return true
	return false


# Issue 4925: the breaks laid out flat for the loops that ask one distance for every corner. Points._break_any is
# _sunward_break_dist to the bit when each break carries its whole plan. Otherwise this is null and the breaks are asked.
static func _open_bay_flat(breaks: Array) -> PLAN.Points:
	for br: Dictionary in breaks:
		if not br.has_all(["waves", "xmin", "xmax", "near", "cz", "hw", "cy"] if br.has("path") else ["waves", "at", "n", "k", "side", "zk"]):
			return null
	return PLAN.Points.new({"breaks": breaks})


# The stretch of x where a break can be nearer than `pad`: its waves add at most their own heights to the distance from its
# path. A break without a whole path runs at an angle, so nothing is ruled out for it.
static func _open_bay_reach(br: Dictionary, pad: float) -> Vector2:
	if not br.has_all(["path", "waves", "xmin", "xmax", "near", "cz", "hw", "cy"]):
		return Vector2(-INF, INF)
	for wave: Array in br["waves"]:
		pad += absf(float(wave[2]))
	return Vector2(float(br["xmin"]) - pad, float(br["xmax"]) + pad)


# Deterministically bend and step exposed interior vertices strictly inward near transverse break planes, open peel
# bays / blast craters, and the bite crater lip so exposed decks, ribs, and bulkheads read as torn, buckled warship
# structure instead of square CAD boxes.
static func _open_bay_bend_vertex(plan: Dictionary, p: Vector3, hbox: AABB, slices: Dictionary, piece_tm: TriangleMesh, L: float, peel_zones: Array = [], faction: String = "",
		known := false, best_dist: float = INF, best_idx: int = -1, best_f: float = 0.0, flat: PLAN.Points = null) -> Vector3:
	var is_meridian: bool = faction == "meridian"
	var band: float = L * (0.056 if is_meridian else 0.068)
	var bend_scale: float = 0.45 if is_meridian else 1.0
	var breaks: Array = plan.get("breaks", [])
	var center: Vector3 = hbox.get_center()
	for bi: int in range(0 if known else breaks.size()):   # nothing to do when the caller has found the nearest break
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var f: float = PEEL._sunward_break_dist(br, p)
		var af: float = absf(f)
		if af < best_dist:
			best_dist = af
			best_idx = bi
			best_f = f
	var out_p: Vector3 = p
	# Ship-scaled smooth fracture profile across the transverse plane (avoid fast oscillation along the break normal
	# so the setback Jacobian stays strictly positive and never folds interior triangles).
	var k_t: float = 24.0 / maxf(L, 0.1)
	var jag1: float = 0.5 + 0.5 * sin(p.y * k_t * 1.15 + p.z * k_t * 0.85)
	var jag2: float = 0.5 + 0.5 * cos(p.z * k_t * 1.25 - p.y * k_t * 0.75)
	var check_tol: float = L * 0.008
	if best_idx >= 0 and best_dist < band:
		var br: Dictionary = breaks[best_idx]
		var t: float = clampf(1.0 - best_dist / band, 0.0, 1.0)
		var w: float = t * t
		var n_raw_br: Variant = br.get("n", Vector3.RIGHT)
		var n_br: Vector3 = (n_raw_br as Vector3).normalized() if (n_raw_br is Vector3 and (n_raw_br as Vector3).length_squared() > 1e-8) else Vector3.RIGHT
		var inward_n: Vector3 = n_br if best_f >= 0.0 else -n_br
		# Issue 4103: Meridian breaks snap more crisply along modular ribs with less organic melt-sag than Sunward.
		var setback: float = L * 0.017 * (0.72 if is_meridian else 1.0) * w * (0.40 + 0.60 * jag1)
		var to_cy: float = center.y - p.y
		var inward_y: float = (1.0 if to_cy >= 0.0 else -1.0) * minf(absf(to_cy) * 0.25, L * 0.011 * bend_scale * w * (0.30 + 0.70 * jag2))
		var to_cz: float = center.z - p.z
		var inward_z: float = (1.0 if to_cz >= 0.0 else -1.0) * minf(absf(to_cz) * 0.25, L * 0.009 * bend_scale * w * (0.35 + 0.65 * jag1))
		var disp: Vector3 = inward_n * setback + Vector3(0.0, inward_y, inward_z)
		for frac: float in [1.0, 0.5, 0.25]:
			var cand: Vector3 = out_p + disp * frac
			if hbox.has_point(cand) and _open_bay_in_slice(slices, cand, 0.0) and _open_bay_point_enclosed(piece_tm, cand, check_tol):
				var new_f: float = PEEL._sunward_break_dist(br, cand) if is_same(flat, null) else flat._break_any(best_idx, cand)
				if (best_f >= 0.0 and new_f > 0.0) or (best_f < 0.0 and new_f < 0.0):
					out_p = cand
					break
	for pz_i: int in peel_zones.size():
		var peel: Dictionary = peel_zones[pz_i]
		var x0: float = float(peel["x0"])
		var x1: float = float(peel["x1"])
		if out_p.x < x0 - L * 0.025 or out_p.x > x1 + L * 0.025:
			continue
		var at_p: Vector3 = peel["at"]
		var n_in: Vector3 = peel["n_in"]
		var bay_d: float = maxf(float(peel["bay_depth"]), L * 0.03)
		var into: float = (out_p - at_p).dot(n_in)
		if into < -L * 0.015 or into > bay_d * 0.72:
			continue
		var top_w: float = clampf(1.0 - maxf(into, 0.0) / (bay_d * 0.72), 0.0, 1.0)
		var sx: float = maxf(x1 - x0, 1e-4)
		var u_p: float = clampf((out_p.x - x0) / sx, 0.0, 1.0)
		var hb: float = maxf(float(peel["half_beam"]), L * 0.05)
		var zn: float = clampf(out_p.z / hb, -1.0, 1.0)
		var pocket_d: float = PEEL._sunward_peel_blast_sdf(out_p, peel, false)
		var rim_w: float = clampf(1.0 - maxf(pocket_d, 0.0) / maxf(L * 0.075, 1e-4), 0.0, 1.0)
		var bw_p: float = top_w * (0.35 + 0.65 * rim_w * rim_w)
		if bw_p <= 0.02:
			continue
		# Asymmetric blast sag into the bay plus staggered rib/girder buckle along X and inward Z so snapped stubs
		# and blown-out deck edges tilt unevenly instead of forming a pristine parallel grid.
		var sag_wave: float = 0.45 + 0.55 * sin(u_p * 11.4 + zn * 3.7 + 0.4)
		var tilt_x: float = sin(u_p * 13.7 + zn * 3.1 - 0.6) * L * 0.020 * bw_p
		var to_cz_p: float = center.z - out_p.z
		var bend_z_raw: float = cos(u_p * 9.4 - zn * 4.3 + 0.9) * L * 0.014 * bw_p
		var bend_z: float = clampf(bend_z_raw, -absf(to_cz_p) * 0.35, absf(to_cz_p) * 0.35)
		if to_cz_p != 0.0 and bend_z * to_cz_p < 0.0:
			bend_z *= 0.35
		var disp_p: Vector3 = n_in * (L * 0.024 * bw_p * sag_wave) + Vector3(tilt_x, 0.0, bend_z)
		for frac_p: float in [1.0, 0.5, 0.25]:
			var cand_p: Vector3 = out_p + disp_p * frac_p
			if hbox.has_point(cand_p) and _open_bay_in_slice(slices, cand_p, 0.0) and _open_bay_point_enclosed(piece_tm, cand_p, check_tol):
				out_p = cand_p
				break
	var bite: Dictionary = plan.get("bite", {})
	if not bite.is_empty() and bite.has("drill"):
		var drill: float = maxf(float(bite["drill"]), 1e-4)
		var depth: float = (out_p - (bite["c"] as Vector3)).dot(bite["out"] as Vector3)
		var ev: Vector2 = _open_bay_bite_eval(bite, out_p) if depth > -drill * 0.48 and depth < drill * 0.15 else Vector2.INF
		if ev.x < 1.08 and ev.y > -drill * 0.48 and ev.y < drill * 0.15:
			var radial_w: float = clampf(1.0 - maxf(ev.x - 0.55, 0.0) / 0.53, 0.0, 1.0)
			var depth_w: float = clampf((ev.y + drill * 0.48) / (drill * 0.30), 0.0, 1.0)
			var bw: float = radial_w * radial_w * depth_w * depth_w
			var out_v: Vector3 = bite["out"]
			var to_cy2: float = center.y - out_p.y
			var bend_y: float = (1.0 if to_cy2 >= 0.0 else -1.0) * minf(absf(to_cy2) * 0.25, L * 0.007 * bw * (0.30 + 0.70 * jag1))
			var disp_b: Vector3 = -out_v * (L * 0.014 * bw * (0.40 + 0.60 * jag1)) + Vector3(0.0, bend_y, 0.0)
			for frac_b: float in [1.0, 0.5, 0.25]:
				var cand_b: Vector3 = out_p + disp_b * frac_b
				if hbox.has_point(cand_b) and _open_bay_point_enclosed(piece_tm, cand_b, check_tol):
					var ok_breaks := true
					for bi2: int in breaks.size():
						var br2: Dictionary = breaks[bi2]
						if br2.has("parent") or br2.has("span"):
							continue
						var f0: float = PEEL._sunward_break_dist(br2, out_p)
						var f1: float = PEEL._sunward_break_dist(br2, cand_b)
						if (f0 >= 0.0 and f1 <= 0.0) or (f0 < 0.0 and f1 >= 0.0):
							ok_breaks = false
							break
					if ok_breaks:
						out_p = cand_b
						break
	return out_p


static func _open_bay_solve_bends(surf_verts: Array, tris_per_surf: Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, abort: CutAbort, peel_zones: Array = [], faction: String = "") -> Dictionary:
	var q_bend: float = maxf(L * 0.000001, 1e-6)
	var bweld := {}
	var bend_orig := PackedVector3Array()
	var bend_pos := PackedVector3Array()
	var surf_bwid: Array = []
	var surf_moved := PackedByteArray()
	surf_moved.resize(surf_verts.size())
	surf_moved.fill(0)
	var any_moved := false
	var breaks: Array = plan.get("breaks", [])
	var bite: Dictionary = plan.get("bite", {})
	var has_bite: bool = not bite.is_empty() and bite.has("drill")
	var bite_c: Vector3 = (bite["c"] as Vector3) if has_bite else Vector3.ZERO
	var bite_r2: float = 0.0
	if has_bite:
		var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + float(bite["drill"]) * 0.70
		bite_r2 = bite_r * bite_r
	var band: float = L * 0.072
	var solved := {}   # an exact position -> its bend, or -1: a corner that several triangles share is bent once
	var t_idx := PackedInt32Array()
	var t_reach := PackedVector2Array()
	var t_breaks: Array = []
	var t_xlo := PackedFloat32Array()
	var t_xhi := PackedFloat32Array()
	var wave_pad: float = band + L * 0.16
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		t_breaks.append(br)
		t_idx.append(bi)
		t_reach.append(_open_bay_reach(br, band + L * 0.001))
		var at_v: Variant = br.get("at", Vector3.ZERO)
		var bx0: float = (at_v as Vector3).x if at_v is Vector3 else 0.0
		var bx1: float = bx0
		if br.has("path") and br["path"] is PackedVector2Array:
			for pt_b: Vector2 in br["path"]:
				if pt_b.x < bx0: bx0 = pt_b.x
				if pt_b.x > bx1: bx1 = pt_b.x
		t_xlo.append(bx0 - wave_pad)
		t_xhi.append(bx1 + wave_pad)
	var flat: PLAN.Points = _open_bay_flat(breaks)
	for k: int in surf_verts.size():
		if not is_same(abort, null) and abort.cancelled():
			return {}
		var vs: PackedVector3Array = surf_verts[k]
		var tris: PackedInt32Array = tris_per_surf[k]
		var bwid := PackedInt32Array()
		bwid.resize(vs.size())
		bwid.fill(-1)
		var seen := PackedByteArray()
		seen.resize(vs.size())
		seen.fill(0)
		for i: int in tris.size():
			var vi: int = tris[i]
			if vi < 0 or vi >= vs.size():
				continue
			if seen[vi] != 0:
				continue
			seen[vi] = 1
			var p: Vector3 = vs[vi]
			var done: int = solved.get(p, -2)
			if done >= 0:
				bwid[vi] = done
				surf_moved[k] = 1
			if done != -2 or not p.is_finite():
				continue
			solved[p] = -1
			# Fast spatial reject: skip vertices far outside every break plane, peel bay, and bite crater.
			var maybe_active: bool = has_bite and p.distance_squared_to(bite_c) <= bite_r2
			var best := INF
			var best_i := -1
			var best_f := 0.0
			for bi: int in t_breaks.size():
				if p.x < t_reach[bi].x or p.x > t_reach[bi].y:
					continue   # farther than any bend looks
				var f: float = PEEL._sunward_break_dist(t_breaks[bi], p) if is_same(flat, null) else flat._break_any(t_idx[bi], p)
				if absf(f) < best:
					best = absf(f)
					best_i = t_idx[bi]
					best_f = f
				if absf(f) < band and p.x >= t_xlo[bi] and p.x <= t_xhi[bi]:
					maybe_active = true
			if not maybe_active:
				for pz_i: int in peel_zones.size():
					var peel: Dictionary = peel_zones[pz_i]
					if p.x >= float(peel["x0"]) - L * 0.03 and p.x <= float(peel["x1"]) + L * 0.03:
						var into: float = (p - (peel["at"] as Vector3)).dot(peel["n_in"] as Vector3)
						if into >= -L * 0.02 and into <= maxf(float(peel["bay_depth"]), L * 0.03) * 0.74:
							maybe_active = true
							break
			if not maybe_active:
				continue
			var wk := Vector3i(roundi(p.x / q_bend), roundi(p.y / q_bend), roundi(p.z / q_bend))
			var w: int = int(bweld.get(wk, -1))
			if w < 0:
				var q: Vector3 = _open_bay_bend_vertex(plan, p, hbox, slices, envelope, L, peel_zones, faction, true, best, best_i, best_f, flat)
				if q == p:
					bweld[wk] = -2
					continue
				if w == -2:
					solved.clear()   # a corner beside it stayed put, and its later copies take this bend
				w = bend_orig.size()
				bweld[wk] = w
				bend_orig.append(p)
				bend_pos.append(q)
				any_moved = true
			solved[p] = w
			bwid[vi] = w
			surf_moved[k] = 1
		surf_bwid.append(bwid)
	# Guard bent interior triangles against flips, collapses, or steep folds (>30 deg) on one shared
	# welded vertex table across all surviving interior surfaces so adjacent materials stay closed at seams.
	if any_moved:
		var act_wa := PackedInt32Array()
		var act_wb := PackedInt32Array()
		var act_wc := PackedInt32Array()
		var act_oa := PackedVector3Array()
		var act_ob := PackedVector3Array()
		var act_oc := PackedVector3Array()
		var act_n0 := PackedVector3Array()
		var act_a0sq := PackedFloat32Array()
		for k: int in surf_verts.size():
			if surf_moved[k] == 0:
				continue
			var vs: PackedVector3Array = surf_verts[k]
			var tris: PackedInt32Array = tris_per_surf[k]
			var bwid: PackedInt32Array = surf_bwid[k]
			for t: int in range(0, tris.size() - 2, 3):
				var ia: int = tris[t]
				var ib: int = tris[t + 1]
				var ic: int = tris[t + 2]
				if ia < 0 or ib < 0 or ic < 0 or ia >= vs.size() or ib >= vs.size() or ic >= vs.size():
					continue
				var wa: int = bwid[ia]
				var wb: int = bwid[ib]
				var wc: int = bwid[ic]
				if (wa < 0 and wb < 0 and wc < 0) or not PEEL._sunward_valid_tri(vs, ia, ib, ic):
					continue
				var oa: Vector3 = vs[ia]
				var ob: Vector3 = vs[ib]
				var oc: Vector3 = vs[ic]
				var n0: Vector3 = (ob - oa).cross(oc - oa)
				var a0_sq: float = n0.length_squared()
				if not is_finite(a0_sq) or a0_sq <= 1e-22:
					continue
				act_wa.append(wa); act_wb.append(wb); act_wc.append(wc)
				act_oa.append(oa); act_ob.append(ob); act_oc.append(oc)
				act_n0.append(n0); act_a0sq.append(a0_sq)
		var converged := false
		var fresh := {}   # the corners the last pass changed: a triangle with none of them keeps its answer
		for pass_i: int in 32:
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var relax := {}
			for ai: int in act_wa.size():
				var wa: int = act_wa[ai]
				var wb: int = act_wb[ai]
				var wc: int = act_wc[ai]
				if pass_i > 0 and not (fresh.has(wa) or fresh.has(wb) or fresh.has(wc)):
					continue
				var da: Vector3 = (bend_pos[wa] - bend_orig[wa]) if wa >= 0 else Vector3.ZERO
				var db: Vector3 = (bend_pos[wb] - bend_orig[wb]) if wb >= 0 else Vector3.ZERO
				var dc: Vector3 = (bend_pos[wc] - bend_orig[wc]) if wc >= 0 else Vector3.ZERO
				if da == Vector3.ZERO and db == Vector3.ZERO and dc == Vector3.ZERO:
					continue
				var oa: Vector3 = act_oa[ai]
				var ob: Vector3 = act_ob[ai]
				var oc: Vector3 = act_oc[ai]
				var pa: Vector3 = (bend_pos[wa] if oa == bend_orig[wa] else oa + da) if wa >= 0 and da != Vector3.ZERO else oa
				var pb: Vector3 = (bend_pos[wb] if ob == bend_orig[wb] else ob + db) if wb >= 0 and db != Vector3.ZERO else ob
				var pc_v: Vector3 = (bend_pos[wc] if oc == bend_orig[wc] else oc + dc) if wc >= 0 and dc != Vector3.ZERO else oc
				var n1: Vector3 = (pb - pa).cross(pc_v - pa)
				var a1_sq: float = n1.length_squared()
				var a0_sq: float = act_a0sq[ai]
				if a1_sq < a0_sq * 0.09 or act_n0[ai].dot(n1) < sqrt(a0_sq * a1_sq) * 0.86:
					if wa >= 0: relax[wa] = true
					if wb >= 0: relax[wb] = true
					if wc >= 0: relax[wc] = true
			if relax.is_empty():
				converged = true
				break
			for w: int in relax:
				bend_pos[w] = bend_orig[w] if pass_i >= 4 else bend_orig[w].lerp(bend_pos[w], 0.5)
			fresh = relax
		if not converged:
			bend_pos = bend_orig.duplicate()
			surf_moved.fill(0)
	return {"bwid": surf_bwid, "orig": bend_orig, "pos": bend_pos, "surf_moved": surf_moved}


static func _open_bay_compact_surface(arr: Array, keep_tris: PackedInt32Array, plan: Dictionary, hbox: AABB, slices: Dictionary, envelope: TriangleMesh, L: float, do_bend: bool, shift_uv: bool = true, bwid: PackedInt32Array = PackedInt32Array(), bend_orig: PackedVector3Array = PackedVector3Array(), bend_pos: PackedVector3Array = PackedVector3Array()) -> Array:
	var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv: int = old_v.size()
	var remap := PackedInt32Array()
	remap.resize(nv)
	remap.fill(-1)
	var order := PackedInt32Array()
	var nidx := PackedInt32Array()
	for t: int in range(0, keep_tris.size() - 2, 3):
		var oa: int = keep_tris[t]
		var ob: int = keep_tris[t + 1]
		var oc: int = keep_tris[t + 2]
		if oa < 0 or ob < 0 or oc < 0 or oa >= nv or ob >= nv or oc >= nv or not (old_v[oa].is_finite() and old_v[ob].is_finite() and old_v[oc].is_finite()):
			continue
		for j: int in 3:
			var o: int = keep_tris[t + j]
			var m: int = remap[o]
			if m < 0:
				m = order.size()
				remap[o] = m
				order.append(o)
			nidx.append(m)
	var n_ord: int = order.size()
	var orig_v := PackedVector3Array()
	var pv := PackedVector3Array()
	orig_v.resize(n_ord)
	pv.resize(n_ord)
	var use_bwid: PackedInt32Array = bwid
	var use_orig: PackedVector3Array = bend_orig
	var use_pos: PackedVector3Array = bend_pos
	if do_bend and use_bwid.size() != nv:
		var solved: Dictionary = _open_bay_solve_bends([old_v], [keep_tris], plan, hbox, slices, envelope, L, null)
		var bwid_arr: Array = solved.get("bwid", [])
		if not bwid_arr.is_empty():
			use_bwid = bwid_arr[0]
			use_orig = solved["orig"]
			use_pos = solved["pos"]
	var any_moved := false
	var has_solved: bool = do_bend and use_bwid.size() == nv and not use_orig.is_empty()
	for i: int in n_ord:
		var o: int = order[i]
		var p: Vector3 = old_v[o]
		orig_v[i] = p
		var q: Vector3 = p
		if has_solved:
			var w: int = use_bwid[o]
			if w >= 0:
				var bo: Vector3 = use_orig[w]
				var bp: Vector3 = use_pos[w]
				var disp: Vector3 = bp - bo
				if disp != Vector3.ZERO:
					q = bp if p == bo else p + disp
		pv[i] = q
		if q != p:
			any_moved = true
	var na: Array = []
	na.resize(Mesh.ARRAY_MAX)
	var dn := PackedVector3Array()
	var has_n: bool = arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv
	if has_n:
		var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		dn.resize(n_ord)
		for i: int in n_ord:
			dn[i] = sn[order[i]]
	var dt := PackedFloat32Array()
	var has_t: bool = arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4
	if has_t:
		var st: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		dt.resize(n_ord * 4)
		for i: int in n_ord:
			var o4: int = order[i] * 4
			dt[i * 4] = st[o4]
			dt[i * 4 + 1] = st[o4 + 1]
			dt[i * 4 + 2] = st[o4 + 2]
			dt[i * 4 + 3] = st[o4 + 3]
	var duv := PackedVector2Array()
	var has_uv: bool = arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv
	if has_uv:
		var s2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		duv.resize(n_ord)
		for i: int in n_ord:
			duv[i] = s2[order[i]]
	var duv2 := PackedVector2Array()
	var has_uv2: bool = arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv
	if has_uv2:
		var s2b: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		duv2.resize(n_ord)
		for i: int in n_ord:
			duv2[i] = s2b[order[i]]
	var dc := PackedColorArray()
	var has_c: bool = arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv
	if has_c:
		var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		dc.resize(n_ord)
		for i: int in n_ord:
			dc[i] = sc[order[i]]
	# Keep repeating trim UVs unstretched across stepped/bent break-plane edges by advancing UV along each
	# triangle's original in-plane UV gradient. Split a bent vertex only where adjacent triangles disagree.
	if any_moved and shift_uv and has_uv:
		var orig_uv: PackedVector2Array = duv.duplicate()
		var uv_set := PackedByteArray()
		uv_set.resize(n_ord)
		uv_set.fill(0)
		for t: int in range(0, nidx.size() - 2, 3):
			var ia: int = nidx[t]
			var ib: int = nidx[t + 1]
			var ic: int = nidx[t + 2]
			if pv[ia] == orig_v[ia] and pv[ib] == orig_v[ib] and pv[ic] == orig_v[ic]:
				continue
			var ab: Vector3 = orig_v[ib] - orig_v[ia]
			var ac: Vector3 = orig_v[ic] - orig_v[ia]
			var n0: Vector3 = ab.cross(ac)
			var area2: float = n0.length_squared()
			if area2 <= 1e-22:
				continue
			var dub: Vector2 = orig_uv[ib] - orig_uv[ia]
			var duc: Vector2 = orig_uv[ic] - orig_uv[ia]
			var eb: Vector3 = ac.cross(n0) / area2
			var ec: Vector3 = n0.cross(ab) / area2
			var gu: Vector3 = eb * dub.x + ec * duc.x
			var gv: Vector3 = eb * dub.y + ec * duc.y
			if not (gu.is_finite() and gv.is_finite()):
				continue
			for k: int in 3:
				var vi: int = nidx[t + k]
				var delta: Vector3 = pv[vi] - orig_v[vi]
				if delta.length_squared() <= 1e-14:
					continue
				var target_uv: Vector2 = orig_uv[vi] + Vector2(delta.dot(gu), delta.dot(gv))
				if uv_set[vi] == 0:
					duv[vi] = target_uv
					uv_set[vi] = 1
				elif duv[vi].distance_squared_to(target_uv) > 1e-10:
					var ni: int = pv.size()
					pv.append(pv[vi])
					if has_n:
						dn.append(dn[vi])
					if has_t:
						var t4: int = vi * 4
						dt.append_array(PackedFloat32Array([dt[t4], dt[t4 + 1], dt[t4 + 2], dt[t4 + 3]]))
					duv.append(target_uv)
					if has_uv2:
						duv2.append(duv2[vi])
					if has_c:
						dc.append(dc[vi])
					nidx[t + k] = ni
	na[Mesh.ARRAY_VERTEX] = pv
	if has_n:
		na[Mesh.ARRAY_NORMAL] = dn
	if has_t:
		na[Mesh.ARRAY_TANGENT] = dt
	if has_uv:
		na[Mesh.ARRAY_TEX_UV] = duv
	if has_uv2:
		na[Mesh.ARRAY_TEX_UV2] = duv2
	if has_c:
		na[Mesh.ARRAY_COLOR] = dc
	na[Mesh.ARRAY_INDEX] = nidx
	return na


# Issue 2966 polish (Sunward open bays, worker-safe):
# 1. Clip interior triangles protruding outside the piece's own curved hull envelope and punch through the outer bite lip.
# 2. Cull tiny paper-thin disconnected interior slivers and orphaned floating islands via welded connected components.
# 3. Fracture, step, and bend surviving break-plane and bite-rim interior vertices strictly inward.
static func _polish_open_bay_piece(pc: Dictionary, plan: Dictionary, piece_tm: TriangleMesh, abort: CutAbort) -> void:
	var slices: Dictionary = _open_bay_hull_slices(pc, abort)
	if slices.is_empty():
		return
	var L: float = maxf(float(pc.get("L", plan.get("L", 1.0))), 0.1)
	var pc_faction: String = str(pc.get("faction", ""))
	var hbox: AABB = slices["box"]
	var hbox_grow: AABB = hbox.grow(L * 0.004)
	var hull_pts: PackedVector3Array = slices["pts"]
	var bite: Dictionary = plan.get("bite", {})
	var has_drill: bool = not bite.is_empty() and bite.has("drill")
	var drill: float = float(bite.get("drill", 0.0)) if has_drill else 0.0
	var bite_c: Vector3 = (bite["c"] as Vector3) if has_drill else Vector3.ZERO
	var bite_out: Vector3 = (bite["out"] as Vector3) if has_drill else Vector3.ZERO
	var bite_r2: float = 0.0
	if has_drill:
		var bite_r: float = maxf(float(bite["rx"]), float(bite["ry"])) * 1.45 + drill * 0.70
		bite_r2 = bite_r * bite_r
	var slice_margin: float = L * 0.018
	var edge_band: float = L * 0.05
	var piece_tol: float = L * 0.010
	var nbins_s: int = int(slices["nbins"])
	var x0_s: float = float(slices["x0"])
	var inv_dx_s: float = float(slices["inv_dx"])
	var ylo_d: PackedFloat32Array = slices["ylo_d"]
	var yhi_d: PackedFloat32Array = slices["yhi_d"]
	var zlo_d: PackedFloat32Array = slices["zlo_d"]
	var zhi_d: PackedFloat32Array = slices["zhi_d"]
	var has_d: PackedByteArray = slices["has_d"]
	var active_breaks: Array = []
	var br_xlo := PackedFloat32Array()
	var br_xhi := PackedFloat32Array()
	var br_reach := PackedVector2Array()
	var br_pad: float = edge_band + L * 0.16
	for br_a: Dictionary in plan.get("breaks", []):
		if br_a.has("parent"):
			continue
		active_breaks.append(br_a)
		br_reach.append(_open_bay_reach(br_a, edge_band + L * 0.001))
		var at_a: Variant = br_a.get("at", Vector3.ZERO)
		var ax0: float = (at_a as Vector3).x if at_a is Vector3 else 0.0
		var ax1: float = ax0
		if br_a.has("path") and br_a["path"] is PackedVector2Array:
			for pt_a: Vector2 in br_a["path"]:
				if pt_a.x < ax0: ax0 = pt_a.x
				if pt_a.x > ax1: ax1 = pt_a.x
		br_xlo.append(ax0 - br_pad)
		br_xhi.append(ax1 + br_pad)
	var has_piece_tm: bool = not is_same(piece_tm, null) and not active_breaks.is_empty()
	var flat: PLAN.Points = _open_bay_flat(active_breaks)
	var q_encl: float = maxf(L * 0.0002, 1e-5)
	var encl_cache := {}
	var surfs: Array = pc["surfs"]
	var in_surfs := PackedInt32Array()
	var kept_per_surf: Array = []
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		if not bool(sd.get("interior", false)) or sd.has("joint_face"):
			continue
		if not bool(sd.get("fixture_lens", false)):
			var sd_arr_in: Array = sd["arrays"]
			sd["arrays"] = PEEL._sunward_carve_interior_surface(sd_arr_in, plan, [], hbox, L, true, abort, pc_faction)
			if not is_same(abort, null) and abort.cancelled():
				return
		var is_liner: bool = bool(sd.get("room_finish", false))
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv_s: int = vs.size()
		# Pre-compute per-vertex box and dilated-slice membership once instead of 3x per triangle.
		var v_box := PackedByteArray()
		v_box.resize(nv_s)
		var v_slice := PackedByteArray()
		v_slice.resize(nv_s)
		for vi: int in nv_s:
			var pv: Vector3 = vs[vi]
			if not pv.is_finite() or not hbox_grow.has_point(pv):
				v_box[vi] = 0
				v_slice[vi] = 0
				continue
			v_box[vi] = 1
			var bi_s: int = clampi(int(floor((pv.x - x0_s) * inv_dx_s)), 0, nbins_s - 1)
			if has_d[bi_s] == 0 or (pv.y >= ylo_d[bi_s] - slice_margin and pv.y <= yhi_d[bi_s] + slice_margin and pv.z >= zlo_d[bi_s] - slice_margin and pv.z <= zhi_d[bi_s] + slice_margin):
				v_slice[vi] = 1
			else:
				v_slice[vi] = 0
		var v_encl := PackedByteArray()
		if has_piece_tm:
			v_encl.resize(nv_s)
			v_encl.fill(0)
		var kept := PackedInt32Array()
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= nv_s or ib >= nv_s or ic >= nv_s:
				continue
			if v_box[ia] == 0 or v_box[ib] == 0 or v_box[ic] == 0:
				continue
			var a: Vector3 = vs[ia]
			var b: Vector3 = vs[ib]
			var c: Vector3 = vs[ic]
			var q: Vector3 = (a + b + c) / 3.0
			var in_slice: bool = v_slice[ia] != 0 and v_slice[ib] != 0 and v_slice[ic] != 0
			var in_bite := false
			if has_drill and q.distance_squared_to(bite_c) <= bite_r2:
				# The bite's rim is only asked where its answer can count: above the depth it opens, or outside the slice.
				var deep: float = -drill * (0.48 if is_liner else 0.14)
				if (q - bite_c).dot(bite_out) > deep or (not in_slice and not is_liner):
					var ev: Vector2 = _open_bay_bite_eval(bite, q)
					if ev.y > deep and ev.x < (1.08 if is_liner else 0.72):
						continue
					in_bite = not is_liner and ev.x < 1.15
			if not in_slice and not in_bite:
				continue
			if has_piece_tm and (v_encl[ia] != 2 or v_encl[ib] != 2 or v_encl[ic] != 2):
				var near_br := false
				for abi: int in active_breaks.size():
					if q.x < br_xlo[abi] or q.x > br_xhi[abi] or q.x < br_reach[abi].x or q.x > br_reach[abi].y:
						continue
					if absf(PEEL._sunward_break_dist(active_breaks[abi], q) if is_same(flat, null) else flat._break_any(abi, q)) < edge_band:
						near_br = true
						break
				if near_br:
					var encl_ok := true
					for vi_e: int in [ia, ib, ic]:
						var st_e: int = v_encl[vi_e]
						if st_e == 0:
							var pe: Vector3 = vs[vi_e]
							var ek := Vector3i(roundi(pe.x / q_encl), roundi(pe.y / q_encl), roundi(pe.z / q_encl))
							var cached: int = int(encl_cache.get(ek, 0))
							if cached == 0:
								cached = 2 if _open_bay_point_enclosed(piece_tm, pe, piece_tol) else 1
								encl_cache[ek] = cached
							st_e = cached
							v_encl[vi_e] = st_e
						if st_e == 1:
							encl_ok = false
							break
					if not encl_ok:
						continue
			kept.append(ia)
			kept.append(ib)
			kept.append(ic)
		in_surfs.append(si)
		kept_per_surf.append(kept)
	if in_surfs.is_empty():
		return
	# Welded union-find across all interior surfaces of this piece to cull disconnected floating slivers and orphan shards.
	var q_weld: float = maxf(L * 0.002, 1e-5)
	var weld := {}
	var wpos := PackedVector3Array()
	var surf_wid: Array = []
	for k: int in in_surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[in_surfs[k]]
		var arr_k: Array = sd["arrays"]
		var vs: PackedVector3Array = arr_k[Mesh.ARRAY_VERTEX]
		var kept: PackedInt32Array = kept_per_surf[k]
		var wid := PackedInt32Array()
		wid.resize(vs.size())
		wid.fill(-1)
		for i: int in kept.size():
			var vi: int = kept[i]
			if wid[vi] >= 0:
				continue
			var p: Vector3 = vs[vi]
			var wk := Vector3i(roundi(p.x / q_weld), roundi(p.y / q_weld), roundi(p.z / q_weld))
			var w: int = int(weld.get(wk, -1))
			if w < 0:
				w = wpos.size()
				weld[wk] = w
				wpos.append(p)
			wid[vi] = w
		surf_wid.append(wid)
	var nw: int = wpos.size()
	var root := PackedInt32Array()
	var drop_comp := {}
	if nw > 0:
		root.resize(nw)
		for i: int in nw:
			root[i] = i
		for k: int in in_surfs.size():
			var kept: PackedInt32Array = kept_per_surf[k]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				if root[wid[kept[t]]] == root[wid[kept[t + 1]]] and root[wid[kept[t]]] == root[wid[kept[t + 2]]]:
					continue
				var ra: int = PLAN._uf_find(root, wid[kept[t]])
				var rb: int = PLAN._uf_find(root, wid[kept[t + 1]])
				if ra != rb:
					root[rb] = ra
				var rc: int = PLAN._uf_find(root, wid[kept[t + 2]])
				if ra != rc:
					root[rc] = ra
		# What each component holds, kept under its root.
		var comp_lo := PackedVector3Array(); comp_lo.resize(nw); comp_lo.fill(Vector3.INF)
		var comp_hi := PackedVector3Array(); comp_hi.resize(nw); comp_hi.fill(-Vector3.INF)
		var comp_area := PackedFloat64Array(); comp_area.resize(nw); comp_area.fill(0.0)
		var comp_tris := PackedInt32Array(); comp_tris.resize(nw); comp_tris.fill(0)
		var comp_lens := {}
		var w_root := PackedInt32Array()
		w_root.resize(nw)
		for w: int in nw:
			var r: int = PLAN._uf_find(root, w)
			w_root[w] = r
			comp_lo[r] = comp_lo[r].min(wpos[w])
			comp_hi[r] = comp_hi[r].max(wpos[w])
		for k: int in in_surfs.size():
			var sd: Dictionary = surfs[in_surfs[k]]
			var is_lens: bool = bool(sd.get("fixture_lens", false))
			var arr_c: Array = sd["arrays"]
			var vs: PackedVector3Array = arr_c[Mesh.ARRAY_VERTEX]
			var kept: PackedInt32Array = kept_per_surf[k]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				var r: int = w_root[wid[kept[t]]]
				var area: float = (vs[kept[t + 1]] - vs[kept[t]]).cross(vs[kept[t + 2]] - vs[kept[t]]).length() * 0.5
				comp_area[r] += area
				comp_tris[r] += 1
				if is_lens:
					comp_lens[r] = true
		var tiny_area: float = L * L * 0.00008
		var strip_area: float = L * L * 0.00035
		var orphan_area: float = L * L * 0.006
		var orphan_cands := {}
		for r: int in nw:
			if w_root[r] != r:
				continue
			var ext: Vector3 = comp_hi[r] - comp_lo[r]
			var max_e: float = maxf(ext.x, maxf(ext.y, ext.z))
			var min_e: float = minf(ext.x, minf(ext.y, ext.z))
			var ca: float = comp_area[r]
			var ct: int = comp_tris[r]
			var has_lens: bool = bool(comp_lens.get(r, false))
			var is_tiny: bool = (not has_lens) and ca < tiny_area and max_e < L * 0.030 and ct <= 6
			var is_strip: bool = (not has_lens) and min_e < L * 0.0045 and ct <= 10 and ca < strip_area
			if is_tiny or is_strip:
				drop_comp[r] = true
			elif ca < orphan_area:
				orphan_cands[r] = false
		if not orphan_cands.is_empty():
			var near_lim2: float = (L * 0.14) * (L * 0.14)
			for w: int in nw:
				var r: int = w_root[w]
				if orphan_cands.has(r) and not bool(orphan_cands[r]):
					if _open_bay_near_hull(hull_pts, wpos[w], near_lim2):
						orphan_cands[r] = true
			for r: int in orphan_cands:
				if not bool(orphan_cands[r]):
					drop_comp[r] = true
	var remove_surfs := {}
	var final_per_surf: Array = []
	var live_k := PackedInt32Array()
	var live_verts: Array = []
	var live_tris: Array = []
	var total_n: int = 0
	for k: int in in_surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var si: int = in_surfs[k]
		var sd: Dictionary = surfs[si]
		var kept: PackedInt32Array = kept_per_surf[k]
		var final_tris := PackedInt32Array()
		if drop_comp.is_empty():
			final_tris = kept
		elif not kept.is_empty():
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, kept.size() - 2, 3):
				var r: int = PLAN._uf_find(root, wid[kept[t]])
				if drop_comp.has(r):
					continue
				final_tris.append(kept[t])
				final_tris.append(kept[t + 1])
				final_tris.append(kept[t + 2])
		final_per_surf.append(final_tris)
		if final_tris.is_empty():
			remove_surfs[si] = true
		else:
			var arr_f: Array = sd["arrays"]
			live_k.append(k)
			live_verts.append(arr_f[Mesh.ARRAY_VERTEX])
			live_tris.append(final_tris)
	if not live_k.is_empty():
		var solved: Dictionary = _open_bay_solve_bends(live_verts, live_tris, plan, hbox, slices, piece_tm, L, abort, [], pc_faction)
		if not is_same(abort, null) and abort.cancelled():
			return
		var bend_bwids: Array = solved.get("bwid", [])
		var bend_orig: PackedVector3Array = solved.get("orig", PackedVector3Array())
		var bend_pos: PackedVector3Array = solved.get("pos", PackedVector3Array())
		for li: int in live_k.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var k: int = live_k[li]
			var si: int = in_surfs[k]
			var sd: Dictionary = surfs[si]
			var final_tris: PackedInt32Array = final_per_surf[k]
			var bwid_li: PackedInt32Array = bend_bwids[li] if li < bend_bwids.size() else PackedInt32Array()
			var shift_uv: bool = not bool(sd.get("fixture_lens", false))
			var sd_arr_c: Array = sd["arrays"]
			sd["arrays"] = _open_bay_compact_surface(sd_arr_c, final_tris, plan, hbox, slices, piece_tm, L, true, shift_uv, bwid_li, bend_orig, bend_pos)
	if not remove_surfs.is_empty():
		var next_surfs: Array = []
		for si: int in surfs.size():
			if not remove_surfs.has(si):
				next_surfs.append(surfs[si])
		pc["surfs"] = next_surfs
	var final_surfs: Array = pc["surfs"]
	var next_pts := PackedVector3Array()
	for si_n: int in final_surfs.size():
		var sd_n: Dictionary = final_surfs[si_n]
		var arr_n: Array = sd_n["arrays"]
		var vs_n: PackedVector3Array = arr_n[Mesh.ARRAY_VERTEX]
		var nv_n: int = vs_n.size()
		total_n += nv_n
		var step_n: int = maxi(1, nv_n / 120)
		for vi_n: int in range(0, nv_n, step_n):
			next_pts.append(vs_n[vi_n])
	pc["n"] = total_n
	pc["pts"] = next_pts


# Issue 4103: worker-safe Internal End-Cap Breach pass for open-bay pieces carrying real rooms.
# Some modular hulls (such as Meridian H8_23, H9_23, H10_23) bake closed solid module end-caps or flush
# inside_skin diaphragms directly on transverse seam joins, hiding real room geometry behind flat opaque walls.
# For each touching piece pair across a transverse break, compute the narrower shared interior cross-section
# (intersecting pc's nearby rooms with both pieces' intact hull envelopes inset by wreck_skin) and jaggedly
# carve only buried transverse (|nx| > 0.85) skin and room_finish triangles within [-0.015 L, +0.045 L].
# Genuine exterior step faces outside the opposing piece (e.g. H8_23 BLOCK shoulders, H9_23 canyon aft wall,
# H10_23 twin-rail gap and wedge rail steps) lie outside the shared cross-section and stay untouched.
static func _end_cap_break_x(br: Dictionary, z: float, bx: float) -> float:
	if br.has("path"):
		return PLAN._break_x(br, z)
	if not bool(br.get("skew_end_cap", false)):
		return bx
	var at: Vector3 = br["at"]
	var n: Vector3 = br["n"]
	var side: Vector3 = br["side"]
	var k: float = float(br.get("k", 0.0))
	var zk: float = float(br.get("zk", 0.0))
	var dz: float = z - at.z
	var nx: float = n.x
	if absf(nx) < 0.2:
		return bx
	var d1: float = nx - k * side.x
	var dx1: float = (-dz * n.z + k * (dz * side.z - zk)) / d1 if absf(d1) > 1e-4 else 0.0
	if dx1 * side.x + dz * side.z - zk >= 0.0:
		return at.x + dx1
	var d2: float = nx + k * side.x
	var dx2: float = (-dz * n.z - k * (dz * side.z - zk)) / d2 if absf(d2) > 1e-4 else 0.0
	return at.x + dx2


# The stretch of x within `pad` of an end cap's break, or all of it when the break runs at an angle.
static func _end_cap_reach(br: Dictionary, bx: float, pad: float) -> Vector2:
	var reach := Vector2(bx, bx)
	for point: Vector2 in br.get("path", []):
		reach = Vector2(minf(point.x, reach.x), maxf(point.x, reach.y))   # in this order a NaN keeps what is already found
	return Vector2(reach.x - pad, reach.y + pad) if br.has("path") or not bool(br.get("skew_end_cap", false)) else Vector2(-INF, INF)


static func _end_cap_outer_clearance(tm: TriangleMesh, q: Vector3, skin_w: float, max_need: float = INF) -> float:
	var min_clear: float = INF
	var solid_cap: float = maxf(skin_w * 1.65, 0.02)
	for d: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		var hit: Dictionary = tm.intersect_ray(q, d)
		if hit.is_empty():
			return -1.0
		var hp: Vector3 = hit["position"]
		var dist: float = (hp - q).dot(d)
		# On SOLIDIFY double-walled hulls the first hit is the inner skin already inset by wreck_skin;
		# probe just past it only when dist is below the breach margin so deep interior points skip extra rays.
		if dist < max_need:
			var outer_hit: Dictionary = tm.intersect_ray(hp + d * 0.002, d)
			if not outer_hit.is_empty():
				var extra: float = ((outer_hit["position"] as Vector3) - hp).dot(d)
				if extra > 0.0 and extra <= solid_cap:
					dist += extra
		if dist < min_clear:
			min_clear = dist
	return min_clear


static func _end_cap_breach_sdf(p: Vector3, spec: Dictionary) -> float:
	var y_lo: float = float(spec["y_lo"])
	var y_hi: float = float(spec["y_hi"])
	var z_lo: float = float(spec["z_lo"])
	var z_hi: float = float(spec["z_hi"])
	var box_d: float = minf(minf(p.y - y_lo, y_hi - p.y), minf(p.z - z_lo, z_hi - p.z))
	var clear: float = box_d
	var grid: PackedFloat32Array = spec["grid"]
	if not grid.is_empty():
		var ny: int = int(spec["ny"])
		var nz: int = int(spec["nz"])
		var u: float = clampf((p.y - y_lo) / maxf(y_hi - y_lo, 1e-5), 0.0, 1.0) * float(ny - 1)
		var v: float = clampf((p.z - z_lo) / maxf(z_hi - z_lo, 1e-5), 0.0, 1.0) * float(nz - 1)
		var iy0: int = clampi(int(floor(u)), 0, ny - 2)
		var iz0: int = clampi(int(floor(v)), 0, nz - 2)
		var fu: float = u - float(iy0)
		var fv: float = v - float(iz0)
		var g00: float = grid[iy0 * nz + iz0]
		var g01: float = grid[iy0 * nz + iz0 + 1]
		var g10: float = grid[(iy0 + 1) * nz + iz0]
		var g11: float = grid[(iy0 + 1) * nz + iz0 + 1]
		var g_clear: float = lerpf(lerpf(g00, g01, fv), lerpf(g10, g11, fv), fu)
		clear = minf(box_d, g_clear)
	var jag_amp: float = float(spec["jag_amp"])
	var k_j: float = float(spec["k_j"])
	var phase: float = float(spec["phase"])
	var jag: float = jag_amp * (
		0.55 * sin(p.z * k_j * 1.3 + p.y * k_j * 0.9 + phase)
		+ 0.30 * cos(p.z * k_j * 2.7 - p.y * k_j * 1.8 - phase * 0.7)
		+ 0.15 * sin(p.y * k_j * 3.9 + p.z * k_j * 2.1 + phase * 1.3)
	)
	# Negative = carved away (inside buried breach); positive = preserved hull / jagged rim collar.
	return jag - clear


static func _end_cap_carve_surface(arr: Array, specs: Array, L: float, normal_min: float, abort: CutAbort) -> Dictionary:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return {"changed": false, "arr": arr}
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return {"changed": false, "arr": arr}
	var nrm := PackedVector3Array()
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n0:
		nrm = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var tng := PackedFloat32Array()
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == n0 * 4:
		tng = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
	var uv := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n0:
		uv = (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var uv2 := PackedVector2Array()
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n0:
		uv2 = (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
	var col := PackedColorArray()
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n0:
		col = (arr[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
	var eps: float = maxf(L * 0.014, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.036, eps * 2.0)
	var out_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 16000
	var carved_any := false
	var steps := 0
	var d_lo: float = -L * 0.015
	var d_hi: float = L * 0.055
	var near := Vector2(INF, -INF)   # no triangle whose middle lies outside this stretch is in any spec's band
	for sp: Dictionary in specs:
		var reach: Vector2 = _end_cap_reach(sp["br"], float(sp["bx"]), L * 0.056)
		near = Vector2(minf(near.x, reach.x), maxf(near.y, reach.y))
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return {"changed": false, "arr": arr}
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if a0 < 0 or b0 < 0 or c0 < 0 or a0 >= n0 or b0 >= n0 or c0 >= n0:
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		var cen0: Vector3 = (pa0 + pb0 + pc0) / 3.0
		if not cen0.is_finite() and not PEEL._sunward_valid_tri(vl, a0, b0, c0):
			continue
		if cen0.x < near.x or cen0.x > near.y:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var gn: Vector3 = (pb0 - pa0).cross(pc0 - pa0)
		var g_len2: float = gn.length_squared()
		if not is_finite(g_len2) or g_len2 <= 1e-22:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var unit_n: Vector3 = gn / sqrt(g_len2)
		if absf(unit_n.x) <= normal_min:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var hit_spec: Dictionary = {}
		for si: int in specs.size():
			var sp: Dictionary = specs[si]
			var br: Dictionary = sp["br"]
			var in_s: float = float(sp["inward_sign"])
			var d_bx: float = (cen0.x - float(sp["bx"])) * in_s
			var d_br: float = d_bx
			var in_seam := false
			if br.has("path"):
				d_br = (cen0.x - PLAN._break_x(br, cen0.z)) * in_s
			elif bool(br.get("skew_end_cap", false)):
				d_br = PLAN._break_f(br, cen0) * in_s
				if br.has("seam_x"):
					var d_seam: float = (cen0.x - float(br["seam_x"])) * in_s
					in_seam = d_seam >= d_lo and d_seam <= d_hi
			var in_band: bool = (d_bx >= d_lo and d_bx <= d_hi) or (d_br >= d_lo and d_br <= d_hi) or in_seam
			if not in_band:
				continue
			var t_ylo: float = minf(pa0.y, minf(pb0.y, pc0.y))
			var t_yhi: float = maxf(pa0.y, maxf(pb0.y, pc0.y))
			var t_zlo: float = minf(pa0.z, minf(pb0.z, pc0.z))
			var t_zhi: float = maxf(pa0.z, maxf(pb0.z, pc0.z))
			if t_yhi < float(sp["y_lo"]) or t_ylo > float(sp["y_hi"]) or t_zhi < float(sp["z_lo"]) or t_zlo > float(sp["z_hi"]):
				continue
			hit_spec = sp
			break
		if hit_spec.is_empty():
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var fa: float = _end_cap_breach_sdf(pa0, hit_spec)
		var fb: float = _end_cap_breach_sdf(pb0, hit_spec)
		var fc: float = _end_cap_breach_sdf(pc0, hit_spec)
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		if fa <= 0.0 and fb <= 0.0 and fc <= 0.0 and lmax2 <= sample_len * sample_len:
			carved_any = true
			continue
		if fa > sample_len and fb > sample_len and fc > sample_len and lmax2 <= sample_len * sample_len * 4.0:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		if lmax2 < eps2:
			if _end_cap_breach_sdf(cen0, hit_spec) > 0.0:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return {"changed": false, "arr": arr}
			var sn: int = stack.size()
			var a: int = stack[sn - 4]
			var b: int = stack[sn - 3]
			var c: int = stack[sn - 2]
			var depth: int = stack[sn - 1]
			stack.resize(sn - 4)
			var qa_c: Vector3 = vl[a]
			var qb_c: Vector3 = vl[b]
			var qc_c: Vector3 = vl[c]
			if depth >= 4:
				if _end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var s_a: float = _end_cap_breach_sdf(qa_c, hit_spec)
			var s_b: float = _end_cap_breach_sdf(qb_c, hit_spec)
			var s_c: float = _end_cap_breach_sdf(qc_c, hit_spec)
			var marks := 0
			for ei: int in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var sa: float = s_a if ei == 0 else (s_b if ei == 1 else s_c)
				var sb: float = s_b if ei == 0 else (s_c if ei == 1 else s_a)
				var qa: Vector3 = vl[ia]
				var qb: Vector3 = vl[ib]
				var l2: float = qa.distance_squared_to(qb)
				var got: int = -1
				if l2 >= eps2 and vl.size() - n0 < cap_limit:
					var cross: bool = (sa <= 0.0) != (sb <= 0.0)
					if not cross and l2 > sample_len * sample_len:
						var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 8)
						for j_chk: int in range(1, n_chk):
							var sj: float = _end_cap_breach_sdf(qa.lerp(qb, float(j_chk) / float(n_chk)), hit_spec)
							if (sj <= 0.0) != (sa <= 0.0):
								cross = true
								break
					if cross:
						got = vl.size()
						vl.append((qa + qb) * 0.5)
						if not nrm.is_empty():
							var nn: Vector3 = nrm[ia] + nrm[ib]
							nrm.append(nn.normalized() if nn.length_squared() > 1e-12 else nrm[ia])
						if not tng.is_empty():
							var tv := Vector3(tng[ia * 4] + tng[ib * 4], tng[ia * 4 + 1] + tng[ib * 4 + 1], tng[ia * 4 + 2] + tng[ib * 4 + 2])
							tv = tv.normalized() if tv.length_squared() > 1e-12 else Vector3(tng[ia * 4], tng[ia * 4 + 1], tng[ia * 4 + 2])
							tng.append_array(PackedFloat32Array([tv.x, tv.y, tv.z, tng[ia * 4 + 3]]))
						if not uv.is_empty(): uv.append((uv[ia] + uv[ib]) * 0.5)
						if not uv2.is_empty(): uv2.append((uv2[ia] + uv2[ib]) * 0.5)
						if not col.is_empty(): col.append(col[ia].lerp(col[ib], 0.5))
				m[ei] = got
				if got >= 0:
					marks += 1
			if marks == 0:
				if _end_cap_breach_sdf((qa_c + qb_c + qc_c) / 3.0, hit_spec) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var mab: int = m[0]
			var mbc: int = m[1]
			var mca: int = m[2]
			var kids: Array
			if marks == 3:
				kids = [a, mab, mca, mab, b, mbc, mca, mbc, c, mab, mbc, mca]
			elif marks == 1:
				if mab >= 0: kids = [a, mab, c, mab, b, c]
				elif mbc >= 0: kids = [a, b, mbc, a, mbc, c]
				else: kids = [a, b, mca, mca, b, c]
			elif mca < 0: kids = [mab, b, mbc, a, mab, mbc, a, mbc, c]
			elif mab < 0: kids = [mbc, c, mca, b, mbc, mca, b, mca, a]
			else: kids = [mca, a, mab, c, mca, mab, c, mab, b]
			for ki: int in kids.size():
				stack.append(int(kids[ki]))
				if ki % 3 == 2:
					stack.append(depth + 1)
	if not carved_any:
		return {"changed": false, "arr": arr}
	if out_idx.is_empty():
		return {"changed": true, "arr": []}
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return {"changed": true, "arr": PEEL._sunward_compact_raw(full_arr, out_idx)}


static func _end_cap_has_candidate(pc: Dictionary, br: Dictionary, bx: float, inward_sign: float, y_lo: float, y_hi: float, z_lo: float, z_hi: float, L: float) -> bool:
	var d_lo: float = -L * 0.015
	var d_hi: float = L * 0.055
	var has_path: bool = br.has("path")
	var skew_cap: bool = not has_path and bool(br.get("skew_end_cap", false))
	for sd: Dictionary in pc["surfs"]:
		var is_skin: bool = bool(sd.get("skin", false))
		var is_liner: bool = bool(sd.get("room_finish", false)) and not sd.has("joint_face")
		if not is_skin and not is_liner:
			continue
		var arr: Array = sd["arrays"]
		if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
			continue
		var vl: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv: int = vl.size()
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= nv or ib >= nv or ic >= nv:
				continue
			var pa: Vector3 = vl[ia]
			var pb: Vector3 = vl[ib]
			var pc_v: Vector3 = vl[ic]
			var cen: Vector3 = (pa + pb + pc_v) / 3.0
			var d_bx: float = (cen.x - bx) * inward_sign
			var d_br: float = (cen.x - PLAN._break_x(br, cen.z)) * inward_sign if has_path else (PLAN._break_f(br, cen) * inward_sign if skew_cap else d_bx)
			var in_seam := false
			if skew_cap and br.has("seam_x"):
				var d_seam: float = (cen.x - float(br["seam_x"])) * inward_sign
				in_seam = d_seam >= d_lo and d_seam <= d_hi
			if not ((d_bx >= d_lo and d_bx <= d_hi) or (d_br >= d_lo and d_br <= d_hi) or in_seam):
				continue
			if maxf(pa.y, maxf(pb.y, pc_v.y)) < y_lo or minf(pa.y, minf(pb.y, pc_v.y)) > y_hi:
				continue
			if maxf(pa.z, maxf(pb.z, pc_v.z)) < z_lo or minf(pa.z, minf(pb.z, pc_v.z)) > z_hi:
				continue
			var gn: Vector3 = (pb - pa).cross(pc_v - pa)
			var g_len2: float = gn.length_squared()
			if g_len2 > 1e-22 and absf(gn.x) > 0.85 * sqrt(g_len2):
				return true
	return false


static func _end_cap_break_slab_tm(pieces: Array, br: Dictionary, bx: float, L: float, fallback: TriangleMesh, abort: CutAbort) -> TriangleMesh:
	var x_lo: float = bx
	var x_hi: float = bx
	if br.has("path") and br["path"] is PackedVector2Array:
		for pt_p: Vector2 in br["path"]:
			if pt_p.x < x_lo: x_lo = pt_p.x
			if pt_p.x > x_hi: x_hi = pt_p.x
	elif bool(br.get("skew_end_cap", false)):
		if br.has("seam_x"):
			var sx_s: float = float(br["seam_x"])
			if sx_s < x_lo:
				x_lo = sx_s
			if sx_s > x_hi:
				x_hi = sx_s
		var cz_s: float = float(br["cz"]) if br.has("cz") else (br["at"] as Vector3).z
		var hw_s: float = float(br.get("hw", L * 0.25))
		var side_z_s: float = (br["side"] as Vector3).z
		var zk_z_s: float = clampf((br["at"] as Vector3).z + float(br.get("zk", 0.0)) * side_z_s, cz_s - hw_s, cz_s + hw_s)
		for gz_s: float in [cz_s - hw_s, cz_s, zk_z_s, cz_s + hw_s]:
			var xs_s: float = _end_cap_break_x(br, gz_s, bx)
			if xs_s < x_lo:
				x_lo = xs_s
			if xs_s > x_hi:
				x_hi = xs_s
	var pad: float = L * 0.08
	x_lo -= pad
	x_hi += pad
	var faces := PackedVector3Array()
	for pc: Dictionary in pieces:
		if not is_same(abort, null) and abort.cancelled():
			return fallback
		for sd: Dictionary in pc["surfs"]:
			if not bool(sd.get("skin", false)):
				continue
			var arr: Array = sd["arrays"]
			if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nv: int = vs.size()
			var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
			if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
				var idx: PackedInt32Array = idx_v
				for t: int in range(0, idx.size() - 2, 3):
					var ia: int = idx[t]
					var ib: int = idx[t + 1]
					var ic: int = idx[t + 2]
					if ia < 0 or ib < 0 or ic < 0 or ia >= nv or ib >= nv or ic >= nv:
						continue
					var a: Vector3 = vs[ia]
					var b: Vector3 = vs[ib]
					var c: Vector3 = vs[ic]
					if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
						continue
					faces.append(a); faces.append(b); faces.append(c)
			else:
				for t: int in range(0, nv - 2, 3):
					var a: Vector3 = vs[t]
					var b: Vector3 = vs[t + 1]
					var c: Vector3 = vs[t + 2]
					if maxf(a.x, maxf(b.x, c.x)) < x_lo or minf(a.x, minf(b.x, c.x)) > x_hi:
						continue
					faces.append(a); faces.append(b); faces.append(c)
	return SECTION._section_trimesh(faces) if not faces.is_empty() else fallback


static func _breach_piece_end_caps(pc: Dictionary, specs: Array, L: float, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	var drop_surfs := {}
	var any_changed := false
	for si: int in surfs.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[si]
		var is_skin: bool = bool(sd.get("skin", false))
		var is_liner: bool = bool(sd.get("room_finish", false)) and not sd.has("joint_face")
		if not is_skin and not is_liner:
			continue
		var res: Dictionary = _end_cap_carve_surface(sd["arrays"], specs, L, 0.85, abort)
		if bool(res["changed"]):
			any_changed = true
			var next_arr: Array = res["arr"]
			if next_arr.is_empty():
				drop_surfs[si] = true
			else:
				sd["arrays"] = next_arr
	if any_changed:
		if not drop_surfs.is_empty():
			var kept_surfs: Array = []
			for si: int in surfs.size():
				if not drop_surfs.has(si):
					kept_surfs.append(surfs[si])
			pc["surfs"] = kept_surfs
		var final_surfs: Array = pc["surfs"]
		var next_pts := PackedVector3Array()
		var total_n := 0
		for si_n: int in final_surfs.size():
			var vs_n: PackedVector3Array = final_surfs[si_n]["arrays"][Mesh.ARRAY_VERTEX]
			var nv_n: int = vs_n.size()
			total_n += nv_n
			var step_n: int = maxi(1, nv_n / 120)
			for vi_n: int in range(0, nv_n, step_n):
				if vs_n[vi_n].is_finite():
					next_pts.append(vs_n[vi_n])
		pc["n"] = total_n
		pc["pts"] = next_pts


# reserve_lanes and run_batch are fx_death.gd's _reserve_cut_lanes and _run_cut_batch, passed in so this leaf never preloads
# it; unless both are valid the breach runs serially.
static func _breach_internal_end_caps(pieces: Array, plan: Dictionary, envelope: TriangleMesh, abort: CutAbort, parallel := false, share_lanes := false,
		reserve_lanes := Callable(), run_batch := Callable()) -> void:
	var breaks: Array = plan.get("breaks", [])
	if pieces.size() < 2 or breaks.is_empty():
		return
	var L: float = maxf(float(plan.get("L", 1.0)), 0.1)
	var n_main: int = mini(int(plan.get("n_main", pieces.size())), pieces.size())
	if n_main < 2:
		return
	# Collect skin X extents for every main piece before mutating any geometry.
	var skin_xlo := PackedFloat32Array()
	var skin_xhi := PackedFloat32Array()
	skin_xlo.resize(n_main); skin_xlo.fill(INF)
	skin_xhi.resize(n_main); skin_xhi.fill(-INF)
	for pi: int in n_main:
		if not is_same(abort, null) and abort.cancelled():
			return
		var pc_s: Dictionary = pieces[pi]
		for sd_s: Dictionary in pc_s["surfs"]:
			if not bool(sd_s.get("skin", false)):
				continue
			var vs_s: PackedVector3Array = sd_s["arrays"][Mesh.ARRAY_VERTEX]
			for v_s: Vector3 in vs_s:
				if v_s.is_finite():
					if v_s.x < skin_xlo[pi]: skin_xlo[pi] = v_s.x
					if v_s.x > skin_xhi[pi]: skin_xhi[pi] = v_s.x
	var specs_per_piece: Array = []
	for _i: int in n_main:
		specs_per_piece.append([])
	for bi: int in breaks.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var bx: float = (br["at"] as Vector3).x
		var neg_pi := -1
		var neg_best := INF
		var pos_pi := -1
		var pos_best := INF
		for pi: int in n_main:
			if skin_xlo[pi] >= skin_xhi[pi]:
				continue
			var mid_x: float = (skin_xlo[pi] + skin_xhi[pi]) * 0.5
			if mid_x < bx and skin_xhi[pi] >= bx - L * 0.14 and skin_xlo[pi] < bx - L * 0.02:
				var gap_n: float = absf(skin_xhi[pi] - bx)
				if gap_n < neg_best:
					neg_best = gap_n
					neg_pi = pi
			elif mid_x > bx and skin_xlo[pi] <= bx + L * 0.14 and skin_xhi[pi] > bx + L * 0.02:
				var gap_p: float = absf(skin_xlo[pi] - bx)
				if gap_p < pos_best:
					pos_best = gap_p
					pos_pi = pi
		if neg_pi < 0 or pos_pi < 0 or neg_pi == pos_pi:
			continue
		var slab_tm: TriangleMesh = null
		var slab_built := false
		for side_pair: Array in [[neg_pi, pos_pi, -1.0], [pos_pi, neg_pi, 1.0]]:
			var pc_i: int = int(side_pair[0])
			var opp_i: int = int(side_pair[1])
			var inward_sign: float = float(side_pair[2])
			var pc: Dictionary = pieces[pc_i]
			var opp: Dictionary = pieces[opp_i]
			if bool(pc.get("frag", false)) or not pc.has("wreck_skin") or not CAPS._carries_rooms(pc):
				continue
			var skin_w: float = maxf(float(pc.get("wreck_skin", 0.0)), L * 0.005)
			# Gather pc's nearby room AABB and both pieces' nearby skin AABBs around br.
			var rm_ylo := INF; var rm_yhi := -INF
			var rm_zlo := INF; var rm_zhi := -INF
			var pc_sk_ylo := INF; var pc_sk_yhi := -INF
			var pc_sk_zlo := INF; var pc_sk_zhi := -INF
			var skew_cap_b: bool = not br.has("path") and bool(br.get("skew_end_cap", false)) and br.has("seam_x")
			var seam_x_b: float = float(br["seam_x"]) if skew_cap_b else bx
			var reach: Vector2 = _end_cap_reach(br, bx, L * 0.091)   # every band below ends within 0.09 L of the break
			for sd_p: Dictionary in pc["surfs"]:
				var is_sk_p: bool = bool(sd_p.get("skin", false))
				var is_rm_p: bool = bool(sd_p.get("interior", false)) and not bool(sd_p.get("room_finish", false)) and not sd_p.has("joint_face")
				if not is_sk_p and not is_rm_p:
					continue
				var vs_p: PackedVector3Array = sd_p["arrays"][Mesh.ARRAY_VERTEX]
				for v_p: Vector3 in vs_p:
					if v_p.x < reach.x or v_p.x > reach.y or not v_p.is_finite():
						continue
					# Only the box is kept, so a corner inside what is already found adds nothing.
					if v_p.y >= rm_ylo and v_p.y <= rm_yhi and v_p.z >= rm_zlo and v_p.z <= rm_zhi and not is_sk_p:
						continue
					if v_p.y >= pc_sk_ylo and v_p.y <= pc_sk_yhi and v_p.z >= pc_sk_zlo and v_p.z <= pc_sk_zhi and not is_rm_p:
						continue
					var br_x_p: float = _end_cap_break_x(br, v_p.z, bx)
					var d_p: float = (v_p.x - br_x_p) * inward_sign
					var d_sp: float = (v_p.x - seam_x_b) * inward_sign if skew_cap_b else d_p
					if is_rm_p and ((d_p >= -L * 0.02 and d_p <= L * 0.09) or (skew_cap_b and d_sp >= -L * 0.02 and d_sp <= L * 0.09)):
						if v_p.y < rm_ylo: rm_ylo = v_p.y
						if v_p.y > rm_yhi: rm_yhi = v_p.y
						if v_p.z < rm_zlo: rm_zlo = v_p.z
						if v_p.z > rm_zhi: rm_zhi = v_p.z
					elif is_sk_p and ((d_sp >= L * 0.005 and ((d_p >= L * 0.005 and d_p <= L * 0.09) or d_sp <= L * 0.09)) if skew_cap_b else (d_p >= L * 0.005 and d_p <= L * 0.09)):
						if v_p.y < pc_sk_ylo: pc_sk_ylo = v_p.y
						if v_p.y > pc_sk_yhi: pc_sk_yhi = v_p.y
						if v_p.z < pc_sk_zlo: pc_sk_zlo = v_p.z
						if v_p.z > pc_sk_zhi: pc_sk_zhi = v_p.z
			if rm_ylo >= rm_yhi or rm_zlo >= rm_zhi or pc_sk_ylo >= pc_sk_yhi or pc_sk_zlo >= pc_sk_zhi:
				continue
			var opp_sk_ylo := INF; var opp_sk_yhi := -INF
			var opp_sk_zlo := INF; var opp_sk_zhi := -INF
			for sd_o: Dictionary in opp["surfs"]:
				if not bool(sd_o.get("skin", false)):
					continue
				var vs_o: PackedVector3Array = sd_o["arrays"][Mesh.ARRAY_VERTEX]
				for v_o: Vector3 in vs_o:
					if v_o.x < reach.x or v_o.x > reach.y or not v_o.is_finite():
						continue
					if v_o.y >= opp_sk_ylo and v_o.y <= opp_sk_yhi and v_o.z >= opp_sk_zlo and v_o.z <= opp_sk_zhi:
						continue
					var br_x_o: float = _end_cap_break_x(br, v_o.z, bx)
					var d_o: float = (v_o.x - br_x_o) * (-inward_sign)
					var d_so: float = (v_o.x - seam_x_b) * (-inward_sign) if skew_cap_b else d_o
					if (d_so >= L * 0.005 and ((d_o >= L * 0.005 and d_o <= L * 0.09) or d_so <= L * 0.09)) if skew_cap_b else (d_o >= L * 0.005 and d_o <= L * 0.09):
						if v_o.y < opp_sk_ylo: opp_sk_ylo = v_o.y
						if v_o.y > opp_sk_yhi: opp_sk_yhi = v_o.y
						if v_o.z < opp_sk_zlo: opp_sk_zlo = v_o.z
						if v_o.z > opp_sk_zhi: opp_sk_zhi = v_o.z
			if opp_sk_ylo >= opp_sk_yhi or opp_sk_zlo >= opp_sk_zhi:
				continue
			var pad: float = skin_w * 0.5
			var y_lo: float = maxf(rm_ylo - pad, maxf(pc_sk_ylo, opp_sk_ylo) + skin_w)
			var y_hi: float = minf(rm_yhi + pad, minf(pc_sk_yhi, opp_sk_yhi) - skin_w)
			var z_lo: float = maxf(rm_zlo - pad, maxf(pc_sk_zlo, opp_sk_zlo) + skin_w)
			var z_hi: float = minf(rm_zhi + pad, minf(pc_sk_zhi, opp_sk_zhi) - skin_w)
			if y_hi - y_lo < skin_w * 1.2 or z_hi - z_lo < skin_w * 1.2:
				continue
			if not _end_cap_has_candidate(pc, br, bx, inward_sign, y_lo, y_hi, z_lo, z_hi, L):
				continue
			# Build a 2D clearance grid across the shared envelope cross-section on both sides of br
			# using a local break-slab TriangleMesh so non-convex features (U-canyons, twin-rail gaps,
			# beveled shoulders) stay intact at low raycast cost.
			var ny := 11
			var nz := 17
			var grid := PackedFloat32Array()
			if not is_same(envelope, null):
				if not slab_built:
					slab_tm = _end_cap_break_slab_tm(pieces, br, bx, L, envelope, abort)
					slab_built = true
				var ray_tm: TriangleMesh = slab_tm if not is_same(slab_tm, null) else envelope
				grid.resize(ny * nz)
				var pc_len: float = maxf(skin_xhi[pc_i] - skin_xlo[pc_i], L * 0.02)
				var opp_len: float = maxf(skin_xhi[opp_i] - skin_xlo[opp_i], L * 0.02)
				var off_pc: float = minf(L * 0.032, pc_len * 0.40)
				var off_opp: float = minf(L * 0.032, opp_len * 0.40)
				var req_clear: float = skin_w * 0.85
				var max_need: float = req_clear + skin_w * 1.15
				var out_val: float = -maxf(skin_w * 3.0, maxf((y_hi - y_lo) / float(ny - 1), (z_hi - z_lo) / float(nz - 1)))
				var any_buried := false
				for iy: int in ny:
					var gy: float = lerpf(y_lo, y_hi, float(iy) / float(ny - 1))
					for iz: int in nz:
						var gz: float = lerpf(z_lo, z_hi, float(iz) / float(nz - 1))
						var br_xz: float = _end_cap_break_x(br, gz, bx)
						var x_pc: float = br_xz + inward_sign * off_pc
						var x_opp: float = br_xz - inward_sign * off_opp
						if skew_cap_b:
							# Straddle both the skewed tear and the authored step seam so a diagonal tear crossing
							# into a wider block never puts both probes on the wider side and carves exterior shoulders.
							if inward_sign > 0.0:
								x_pc = maxf(br_xz, seam_x_b) + off_pc
								x_opp = minf(br_xz, seam_x_b) - off_opp
							else:
								x_pc = minf(br_xz, seam_x_b) - off_pc
								x_opp = maxf(br_xz, seam_x_b) + off_opp
						var q_pc := Vector3(x_pc, gy, gz)
						var q_opp := Vector3(x_opp, gy, gz)
						var c_pc: float = _end_cap_outer_clearance(ray_tm, q_pc, skin_w, max_need)
						var c_opp: float = _end_cap_outer_clearance(ray_tm, q_opp, skin_w, max_need) if c_pc >= 0.0 else -1.0
						var val: float = out_val
						if c_pc >= 0.0 and c_opp >= 0.0:
							val = minf(c_pc, c_opp) - req_clear
							if val > 0.0:
								any_buried = true
						grid[iy * nz + iz] = val
				if not any_buried:
					continue
			var jag_amp: float = minf(skin_w * 0.85, minf(y_hi - y_lo, z_hi - z_lo) * 0.12)
			var spec := {
				"br": br, "bx": bx, "inward_sign": inward_sign,
				"y_lo": y_lo, "y_hi": y_hi, "z_lo": z_lo, "z_hi": z_hi,
				"ny": ny, "nz": nz, "grid": grid,
				"jag_amp": jag_amp, "k_j": 16.0 / L, "phase": float(pc_i) * 2.13 + float(bi) * 1.37,
			}
			(specs_per_piece[pc_i] as Array).append(spec)
	var breach_pis := PackedInt32Array()
	for pi: int in n_main:
		if not (specs_per_piece[pi] as Array).is_empty():
			breach_pis.append(pi)
	if breach_pis.is_empty():
		return
	var breach_lanes: int = reserve_lanes.call(breach_pis.size(), share_lanes) if parallel and breach_pis.size() > 1 and reserve_lanes.is_valid() and run_batch.is_valid() else 0
	if breach_lanes == 0:
		for bi_p: int in breach_pis.size():
			if not is_same(abort, null) and abort.cancelled():
				return
			var pi: int = breach_pis[bi_p]
			_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort)
	else:
		run_batch.call(func(i: int) -> void:
			var pi: int = breach_pis[i]
			_breach_piece_end_caps(pieces[pi], specs_per_piece[pi], L, abort),
			breach_pis.size(), breach_lanes, "death cut end-cap breach")


# Apply jagged peel dorsal overhangs and blasted interior damage across Sunward _split_labels pieces (Bastion V17_37 & #3156).
static func _sunward_jagged_label_damage(pieces: Array, plan: Dictionary, L: float, abort: CutAbort) -> void:
	var breaks: Array = plan.get("breaks", [])
	if pieces.size() < 2 or breaks.is_empty():
		return
	var piece_peels: Array = []
	var shrank_pieces := {}
	for _i: int in pieces.size():
		piece_peels.append([])
	# Phase 1: Re-partition peeled dorsal armor skin into asymmetric jagged overhangs clinging to the main hull.
	var peel_joint_ids := {}
	for bi: int in breaks.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var br: Dictionary = breaks[bi]
		if not br.has("span") or not br.has("label_pairs"):
			continue
		var pairs: Array = br["label_pairs"]
		for pi_pair: int in pairs.size():
			var pair: Vector2i = pairs[pi_pair]
			var pa_i: int = pair.x
			var pb_i: int = pair.y
			if pa_i < 0 or pb_i < 0 or pa_i >= pieces.size() or pb_i >= pieces.size() or pa_i == pb_i:
				continue
			var n_a: int = int((pieces[pa_i] as Dictionary).get("n", 0))
			var n_b: int = int((pieces[pb_i] as Dictionary).get("n", 0))
			var base_pi: int = pa_i if n_a >= n_b else pb_i
			var cap_pi: int = pb_i if base_pi == pa_i else pa_i
			var base_pc: Dictionary = pieces[base_pi]
			var cap_pc: Dictionary = pieces[cap_pi]
			var peel: Dictionary = PEEL._sunward_peel_spec(base_pc, cap_pc, br, base_pi, cap_pi, L, abort)
			if peel.is_empty():
				continue
			peel_joint_ids[int(peel["joint_id"])] = true
			(piece_peels[base_pi] as Array).append(peel)
			var cap_surfs: Array = cap_pc["surfs"]
			var base_surfs: Array = base_pc["surfs"]
			var moved_any := false
			for si: int in cap_surfs.size():
				if not is_same(abort, null) and abort.cancelled():
					return
				var sd: Dictionary = cap_surfs[si]
				if not bool(sd.get("skin", false)):
					continue
				var sd_skin_arr: Array = sd["arrays"]
				var split_res: Dictionary = PEEL._sunward_peel_transfer_skin(sd_skin_arr, peel, L, abort)
				if split_res.is_empty():
					continue
				var base_idx: PackedInt32Array = split_res["base_idx"]
				var cap_idx: PackedInt32Array = split_res["cap_idx"]
				# Keep both pieces carrying real skin geometry.
				if base_idx.size() < 9 or cap_idx.size() < 24:
					continue
				var full_arr: Array = split_res["arr"]
				sd["arrays"] = PEEL._sunward_compact_raw(full_arr, cap_idx)
				var overhang_sd: Dictionary = sd.duplicate()
				overhang_sd["arrays"] = PEEL._sunward_compact_raw(full_arr, base_idx)
				base_surfs.append(overhang_sd)
				moved_any = true
			if moved_any:
				shrank_pieces[cap_pi] = true
				PEEL._sunward_curl_peel_rim(base_pc, peel, false, L, abort)
				PEEL._sunward_curl_peel_rim(cap_pc, peel, true, L, abort)
			# Always hollow out central peel joint_face tarps on Sunward pieces even when cap skin didn't transfer.
			PEEL._sunward_jagged_joint_face(base_pc, peel, L)
			PEEL._sunward_jagged_joint_face(cap_pc, peel, L)
	# Phase 2: Hollow transverse joint_faces covering authored rooms, clear open-bay inner liner ceilings,
	# blast-carve exposed upper decks/room lids, snap selected exposed ribs, and buckle/tilt torn girders.
	for pi: int in pieces.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var pc: Dictionary = pieces[pi]
		var peels: Array = piece_peels[pi]
		var shrank: bool = shrank_pieces.has(pi)
		var surfs: Array = pc["surfs"]
		var has_interior := false
		for si_chk: int in surfs.size():
			var sd_chk: Dictionary = surfs[si_chk]
			if bool(sd_chk.get("interior", false)) and not sd_chk.has("joint_face"):
				has_interior = true
				break
		if has_interior:
			# Hollow out any non-peel transverse joint_face sheets covering real authored interior rooms.
			var jf_rim_base: float = maxf(float(pc.get("wreck_skin", 0.011 * L)) * 1.35, L * 0.014)
			var drop_tjf := {}
			for si_jf: int in surfs.size():
				var sd_jf: Dictionary = surfs[si_jf]
				if not sd_jf.has("joint_face") or peel_joint_ids.has(int(sd_jf.get("joint", -1))):
					continue
				var jarr: Array = sd_jf["arrays"]
				if jarr.size() <= Mesh.ARRAY_INDEX or not (jarr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (jarr[Mesh.ARRAY_INDEX] is PackedInt32Array):
					continue
				var jvs: PackedVector3Array = jarr[Mesh.ARRAY_VERTEX]
				var jidx: PackedInt32Array = jarr[Mesh.ARRAY_INDEX]
				var y_lo: float = INF; var y_hi: float = -INF
				var z_lo: float = INF; var z_hi: float = -INF
				for jv: Vector3 in jvs:
					if jv.is_finite():
						y_lo = minf(y_lo, jv.y); y_hi = maxf(y_hi, jv.y)
						z_lo = minf(z_lo, jv.z); z_hi = maxf(z_hi, jv.z)
				var hy_j: float = (y_hi - y_lo) * 0.5
				var hz_j: float = (z_hi - z_lo) * 0.5
				if hy_j <= 0.12 or hz_j <= 0.12:
					continue
				var cy_j: float = (y_lo + y_hi) * 0.5
				var cz_j: float = (z_lo + z_hi) * 0.5
				var rim_y: float = minf(jf_rim_base, hy_j * 0.38)
				var rim_z: float = minf(jf_rim_base, hz_j * 0.38)
				var iy_j: float = maxf(hy_j - rim_y, 1e-4)
				var iz_j: float = maxf(hz_j - rim_z, 1e-4)
				var jcol_raw: Variant = jarr[Mesh.ARRAY_COLOR]
				var jcols := PackedColorArray()
				if jcol_raw is PackedColorArray and (jcol_raw as PackedColorArray).size() == jvs.size():
					jcols = jcol_raw
				var jkept := PackedInt32Array()
				var jdropped := false
				for jt: int in range(0, jidx.size() - 2, 3):
					var ja: int = jidx[jt]; var jb: int = jidx[jt + 1]; var jc: int = jidx[jt + 2]
					if not PEEL._sunward_valid_tri(jvs, ja, jb, jc):
						jdropped = true
						continue
					var jcen: Vector3 = (jvs[ja] + jvs[jb] + jvs[jc]) / 3.0
					var dy_e: float = (jcen.y - cy_j) / iy_j
					var dz_e: float = (jcen.z - cz_j) / iz_j
					var rim_tag: bool = not jcols.is_empty() and (jcols[ja].g > 0.75 or jcols[jb].g > 0.75 or jcols[jc].g > 0.75)
					if dy_e * dy_e + dz_e * dz_e < 1.0 and (not rim_tag or dy_e * dy_e + dz_e * dz_e < 0.55):
						jdropped = true
						continue
					jkept.append(ja); jkept.append(jb); jkept.append(jc)
				if jdropped:
					if jkept.is_empty():
						drop_tjf[si_jf] = true
					else:
						sd_jf["arrays"] = PEEL._sunward_compact_raw(jarr, jkept)
			if not drop_tjf.is_empty():
				var cleaned_surfs: Array = []
				for si_c: int in surfs.size():
					if not drop_tjf.has(si_c):
						cleaned_surfs.append(surfs[si_c])
				pc["surfs"] = cleaned_surfs
				surfs = cleaned_surfs
			var slices: Dictionary = _open_bay_hull_slices(pc, abort)
			if not slices.is_empty():
				var hbox: AABB = slices["box"]
				var hbox_grow: AABB = hbox.grow(L * 0.005)
				# Build TriangleMesh only for shrunken cap pieces (tiny skin) so we never spend seconds building
				# a full battleship BVH on the cut worker; base hull bends are bounded strictly by hbox and slices.
				var piece_tm: TriangleMesh = null
				if shrank:
					var pfaces := PackedVector3Array()
					for si: int in surfs.size():
						var sd_f: Dictionary = surfs[si]
						if bool(sd_f.get("skin", false)) or sd_f.has("joint_face"):
							SECTION._section_faces(sd_f, pfaces, abort)
					piece_tm = SECTION._section_trimesh(pfaces)
				var piece_tol: float = L * 0.012
				var in_sis := PackedInt32Array()
				var live_verts: Array = []
				var live_tris: Array = []
				var remove_surfs := {}
				for si: int in surfs.size():
					if not is_same(abort, null) and abort.cancelled():
						return
					var sd: Dictionary = surfs[si]
					if not bool(sd.get("interior", false)) or sd.has("joint_face"):
						continue
					var is_liner_lbl: bool = bool(sd.get("room_finish", false))
					if is_liner_lbl and not peels.is_empty():
						# Clear untextured _inside_skin ceiling triangles inside open dorsal peel bays so they never
						# hang under the peeled roof as a flat muddy blanket.
						var larr: Array = sd["arrays"]
						if larr.size() > Mesh.ARRAY_INDEX and larr[Mesh.ARRAY_VERTEX] is PackedVector3Array and larr[Mesh.ARRAY_INDEX] is PackedInt32Array:
							var lvs: PackedVector3Array = larr[Mesh.ARRAY_VERTEX]
							var lidx: PackedInt32Array = larr[Mesh.ARRAY_INDEX]
							var lkept := PackedInt32Array()
							var ldropped := false
							for lt: int in range(0, lidx.size() - 2, 3):
								var la: int = lidx[lt]; var lb: int = lidx[lt + 1]; var lc: int = lidx[lt + 2]
								if not PEEL._sunward_valid_tri(lvs, la, lb, lc):
									ldropped = true
									continue
								var lcen: Vector3 = (lvs[la] + lvs[lb] + lvs[lc]) / 3.0
								var in_peel_ceil := false
								for lpi: int in peels.size():
									var lpeel: Dictionary = peels[lpi]
									var lx0: float = float(lpeel["x0"]) - L * 0.02
									var lx1: float = float(lpeel["x1"]) + L * 0.02
									if lcen.x >= lx0 and lcen.x <= lx1:
										var lat: Vector3 = lpeel["at"]
										var lin_dir: Vector3 = lpeel["n_in"]
										var linto: float = (lcen - lat).dot(lin_dir)
										var lbay: float = maxf(float(lpeel["bay_depth"]), L * 0.04)
										if linto < lbay * 0.42:
											in_peel_ceil = true
											break
								if in_peel_ceil:
									ldropped = true
								else:
									lkept.append(la); lkept.append(lb); lkept.append(lc)
							if ldropped:
								sd["arrays"] = PEEL._sunward_compact_raw(larr, lkept)
					elif not bool(sd.get("fixture_lens", false)):
						var sd_arr_in: Array = sd["arrays"]
						sd["arrays"] = PEEL._sunward_carve_interior_surface(sd_arr_in, plan, peels, hbox, L, false, abort)
					var arr: Array = sd["arrays"]
					var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
					var kept := PackedInt32Array()
					if shrank and not is_same(piece_tm, null):
						# Only ray-filter unmoved interior vertices on pieces whose outer skin shrank (the detached roof cap).
						# Cache enclosure per vertex index to avoid repeated raycasts on shared vertices.
						var v_ok := PackedByteArray()
						v_ok.resize(vs.size())
						v_ok.fill(0)
						for t: int in range(0, idx.size() - 2, 3):
							var ia: int = idx[t]
							var ib: int = idx[t + 1]
							var ic: int = idx[t + 2]
							if not PEEL._sunward_valid_tri(vs, ia, ib, ic):
								continue
							var tri_ok := true
							for vi_c: int in [ia, ib, ic]:
								var st_v: int = v_ok[vi_c]
								if st_v == 0:
									var pv_c: Vector3 = vs[vi_c]
									var ok_c: bool = hbox_grow.has_point(pv_c) and _open_bay_point_enclosed(piece_tm, pv_c, piece_tol)
									v_ok[vi_c] = 1 if ok_c else 2
									st_v = v_ok[vi_c]
								if st_v != 1:
									tri_ok = false
									break
							if tri_ok:
								kept.append(ia); kept.append(ib); kept.append(ic)
					else:
						kept = idx
					if kept.is_empty():
						remove_surfs[si] = true
					else:
						in_sis.append(si)
						live_verts.append(vs)
						live_tris.append(kept)
				if not in_sis.is_empty():
					var solved: Dictionary = _open_bay_solve_bends(live_verts, live_tris, plan, hbox, slices, piece_tm, L, abort, peels)
					if not is_same(abort, null) and abort.cancelled():
						return
					var bend_bwids: Array = solved.get("bwid", [])
					var bend_orig: PackedVector3Array = solved.get("orig", PackedVector3Array())
					var bend_pos: PackedVector3Array = solved.get("pos", PackedVector3Array())
					var surf_moved: PackedByteArray = solved.get("surf_moved", PackedByteArray())
					for li: int in in_sis.size():
						var si: int = in_sis[li]
						var sd: Dictionary = surfs[si]
						var kept_li: PackedInt32Array = live_tris[li]
						var moved_li: bool = li < surf_moved.size() and surf_moved[li] != 0
						if not shrank and not moved_li:
							continue
						var bwid_li: PackedInt32Array = bend_bwids[li] if li < bend_bwids.size() else PackedInt32Array()
						var shift_uv: bool = not bool(sd.get("fixture_lens", false))
						var sd_arr_c: Array = sd["arrays"]
						sd["arrays"] = _open_bay_compact_surface(sd_arr_c, kept_li, plan, hbox, slices, piece_tm, L, moved_li, shift_uv, bwid_li, bend_orig, bend_pos)
				if not remove_surfs.is_empty():
					var next_surfs: Array = []
					for si: int in surfs.size():
						if not remove_surfs.has(si):
							next_surfs.append(surfs[si])
					pc["surfs"] = next_surfs
		# Refresh piece vertex count and sample cloud after jagged peel transfer and blast carving.
		var final_surfs: Array = pc["surfs"]
		var next_pts := PackedVector3Array()
		var total_n := 0
		for si_n: int in final_surfs.size():
			var sd_n: Dictionary = final_surfs[si_n]
			var arr_n: Array = sd_n["arrays"]
			var vs_n: PackedVector3Array = arr_n[Mesh.ARRAY_VERTEX]
			var nv_n: int = vs_n.size()
			total_n += nv_n
			var step_n: int = maxi(1, nv_n / 120)
			for vi_n: int in range(0, nv_n, step_n):
				if vs_n[vi_n].is_finite():
					next_pts.append(vs_n[vi_n])
		pc["n"] = total_n
		pc["pts"] = next_pts
