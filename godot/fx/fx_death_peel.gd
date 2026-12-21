extends RefCounted
## Issue 4249 (Wave B2 of 4239): the Sunward peel and carve geometry, split out of fx_death.gd with no change in behaviour.
## Issue 2966: Sunward open-bay peel overhangs, curled rims, jagged joint faces and the blasted interior carve.
## fx_death.gd keeps a facade for each function.
## Worker lanes run these: never `== null`, `!= null` or `not <Object>` here (issue 3499).
## Preloads the cut types and the plan math only; never fx_death.gd.

const CUT_TYPES := preload("res://fx/fx_death_cut_types.gd")
const PLAN := preload("res://fx/fx_death_plan_math.gd")
const CutAbort := CUT_TYPES.CutAbort


static func _sunward_break_dist(br: Dictionary, p: Vector3) -> float:
	if br.has("waves"):
		if br.has("path"):
			if br.has("xmin") and br.has("xmax") and br.has("near") and br.has("cz") and br.has("hw") and br.has("cy"):
				return PLAN._break_f(br, p)
		elif br.has("at") and br.has("n") and br.has("k") and br.has("side") and br.has("zk"):
			return PLAN._break_f(br, p)
	var at_v: Variant = br.get("at", Vector3.ZERO)
	var n_v: Variant = br.get("n", Vector3.RIGHT)
	var at_p: Vector3 = (at_v as Vector3) if at_v is Vector3 else Vector3.ZERO
	var n_p: Vector3 = (n_v as Vector3) if n_v is Vector3 else Vector3.RIGHT
	if br.has("path") and br["path"] is PackedVector2Array and (br["path"] as PackedVector2Array).size() >= 2 and br.has("at") and br["at"] is Vector3:
		var sign_x: float = -1.0 if n_p.x < 0.0 else 1.0
		return (p.x - PLAN._break_x(br, p.z)) * sign_x
	var n_len: float = n_p.length()
	if n_len > 1e-6:
		return (p - at_p).dot(n_p / n_len)
	return p.x - at_p.x


# Issue 2966 r2: shared Sunward jagged open-bay peel overhangs & violently blasted internal structure
# (runs cleanly on worker threads for both _split_labels ships like Bastion V17_37 / #3156 and _cut ships like Vigil V16_37).
static func _sunward_valid_tri(vl: PackedVector3Array, a: int, b: int, c: int) -> bool:
	var nv: int = vl.size()
	if a < 0 or b < 0 or c < 0 or a >= nv or b >= nv or c >= nv:
		return false
	return vl[a].is_finite() and vl[b].is_finite() and vl[c].is_finite()


static func _sunward_peel_reach(u: float, side: float) -> float:
	if side >= 0.0:
		return clampf(0.32 + 0.24 * sin(u * 9.8 + 0.6) + 0.15 * sin(u * 21.3 - 1.1) + 0.08 * cos(u * 37.0 + 2.2), 0.03, 0.72)
	return clampf(0.30 + 0.24 * cos(u * 8.6 - 0.9) + 0.16 * sin(u * 19.7 + 2.0) + 0.08 * sin(u * 34.5 - 0.7), 0.03, 0.70)


static func _sunward_peel_y_wave(u: float, z_norm: float, side: float, cap_h: float) -> float:
	return clampf(0.18 + 0.16 * sin(u * 14.5 + side * 1.4) + 0.12 * cos(u * 29.0 - z_norm * 3.2), 0.0, 0.46) * cap_h


# Signed distance in world units for a Sunward jagged peel tear:
# <= 0 belongs to the base hull (including asymmetric jagged dorsal armor overhangs clinging over the open bay),
# > 0 peels away with the detached cap piece.
static func _sunward_peel_field(p: Vector3, peel: Dictionary) -> float:
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
	var half_beam: float = maxf(float(peel["half_beam"]), 1e-4)
	var z_norm: float = clampf(p.z / half_beam, -1.0, 1.0)
	var z_abs: float = absf(z_norm)
	var side: float = 1.0 if p.z >= 0.0 else -1.0
	var reach_z: float = _sunward_peel_reach(u, side)
	var end_aft: float = clampf(0.14 + 0.11 * sin(z_norm * 5.2 + 0.9) + 0.06 * cos(z_norm * 11.4 - 0.5), 0.02, 0.30)
	var end_fore: float = clampf(0.14 + 0.11 * cos(z_norm * 4.8 - 1.3) + 0.06 * sin(z_norm * 12.1 + 0.7), 0.02, 0.30)
	var d_flank: float = ((1.0 - reach_z) - z_abs) * half_beam
	var d_aft: float = (u - end_aft) * sx
	var d_fore: float = ((1.0 - end_fore) - u) * sx
	var d_open: float = minf(d_flank, minf(d_aft, d_fore))
	var at_p: Vector3 = peel["at"]
	var n_peel: Vector3 = peel["n_peel"]
	var dy: float = (p - at_p).dot(n_peel)
	var cap_h: float = maxf(float(peel["cap_h"]), 1e-4)
	var flank_mask: float = clampf((z_abs - 0.68) / 0.24, 0.0, 1.0)
	var y_wave: float = _sunward_peel_y_wave(u, z_norm, side, cap_h) * flank_mask
	var d_vert: float = dy - y_wave
	return minf(d_vert, d_open)


static func _sunward_peel_spec(base_pc: Dictionary, cap_pc: Dictionary, br: Dictionary, base_pi: int, cap_pi: int, L: float, abort: CutAbort) -> Dictionary:
	var span_raw: Variant = br["span"]
	var s0: float = 0.0
	var s1: float = 0.0
	if span_raw is Array and (span_raw as Array).size() >= 2:
		var sa: Array = span_raw
		s0 = float(sa[0])
		s1 = float(sa[1])
	elif span_raw is Vector2:
		var sv: Vector2 = span_raw
		s0 = sv.x
		s1 = sv.y
	else:
		return {}
	var x0: float = minf(s0, s1)
	var x1: float = maxf(s0, s1)
	var at_raw: Variant = br.get("at", Vector3.INF)
	var n_raw_v: Variant = br.get("n", Vector3.UP)
	if not (at_raw is Vector3) or not (at_raw as Vector3).is_finite():
		return {}
	var at_p: Vector3 = at_raw
	var n_raw: Vector3 = (n_raw_v as Vector3).normalized() if (n_raw_v is Vector3 and (n_raw_v as Vector3).length_squared() > 1e-8) else Vector3.UP
	var cap_sum := Vector3.ZERO
	var cap_cnt := 0
	var base_sum := Vector3.ZERO
	var base_cnt := 0
	var half_beam: float = 0.0
	var cap_min_n: float = INF
	var cap_max_n: float = -INF
	var base_min_n: float = INF
	var base_max_n: float = -INF
	var pad_x: float = L * 0.02
	for pass_i: int in 2:
		var pc_cur: Dictionary = cap_pc if pass_i == 0 else base_pc
		var surfs: Array = pc_cur["surfs"]
		for si: int in surfs.size():
			if not is_same(abort, null) and abort.cancelled():
				return {}
			var sd: Dictionary = surfs[si]
			if not bool(sd.get("skin", false)):
				continue
			var arr_sp: Array = sd["arrays"]
			if arr_sp.size() <= Mesh.ARRAY_VERTEX or not (arr_sp[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var vs: PackedVector3Array = arr_sp[Mesh.ARRAY_VERTEX]
			var step: int = maxi(1, vs.size() >> 12)
			for vi: int in range(0, vs.size(), step):
				var v: Vector3 = vs[vi]
				if not v.is_finite():
					continue
				if v.x >= x0 - pad_x and v.x <= x1 + pad_x:
					half_beam = maxf(half_beam, absf(v.z))
					var hn: float = (v - at_p).dot(n_raw)
					if pass_i == 0:
						if hn < cap_min_n: cap_min_n = hn
						if hn > cap_max_n: cap_max_n = hn
					else:
						if hn < base_min_n: base_min_n = hn
						if hn > base_max_n: base_max_n = hn
				if pass_i == 0:
					cap_sum += v
					cap_cnt += 1
				else:
					base_sum += v
					base_cnt += 1
	if cap_cnt == 0 or base_cnt == 0:
		return {}
	var cap_cen: Vector3 = cap_sum / float(cap_cnt)
	var base_cen: Vector3 = base_sum / float(base_cnt)
	var flip_n: bool = (cap_cen - base_cen).dot(n_raw) < 0.0
	var n_peel: Vector3 = -n_raw if flip_n else n_raw
	var cap_top: float = (-cap_min_n if cap_min_n < INF else -INF) if flip_n else cap_max_n
	var base_bot: float = (-base_max_n if base_max_n > -INF else INF) if flip_n else base_min_n
	var cap_h: float = maxf(cap_top if cap_top > 0.0 else L * 0.025, L * 0.015)
	var bay_depth: float = maxf(-base_bot if base_bot < 0.0 else L * 0.06, L * 0.04)
	half_beam = maxf(half_beam, L * 0.05)
	return {
		"at": at_p,
		"n_peel": n_peel,
		"n_in": -n_peel,
		"x0": x0,
		"x1": x1,
		"half_beam": half_beam,
		"cap_h": cap_h,
		"bay_depth": bay_depth,
		"joint_id": int(br.get("label_joint", -1)),
		"base_pi": base_pi,
		"cap_pi": cap_pi,
	}


# Subdivide and partition a peeled roof skin surface across the jagged overhang tear field so irregular dorsal armor
# tongues transfer cleanly onto the base hull while the central cap peels away.
static func _sunward_peel_transfer_skin(arr: Array, peel: Dictionary, L: float, abort: CutAbort) -> Dictionary:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return {}
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return {}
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
	var vf := PackedFloat32Array()
	vf.resize(n0)
	var x0: float = float(peel["x0"]) - L * 0.025
	var x1: float = float(peel["x1"]) + L * 0.025
	for i: int in n0:
		var p: Vector3 = vl[i]
		vf[i] = _sunward_peel_field(p, peel) if (p.is_finite() and p.x >= x0 and p.x <= x1) else 1.0
	var eps: float = maxf(L * 0.018, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.040, eps * 2.0)
	var mids := {}
	var base_idx := PackedInt32Array()
	var cap_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 24000
	var steps := 0
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return {}
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if not _sunward_valid_tri(vl, a0, b0, c0):
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		if maxf(pa0.x, maxf(pb0.x, pc0.x)) < x0 or minf(pa0.x, minf(pb0.x, pc0.x)) > x1:
			cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		var fa0: float = vf[a0]
		var fb0: float = vf[b0]
		var fc0: float = vf[c0]
		if fa0 <= -sample_len and fb0 <= -sample_len and fc0 <= -sample_len:
			base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			continue
		if fa0 >= sample_len and fb0 >= sample_len and fc0 >= sample_len:
			cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		var sa0: bool = fa0 <= 0.0
		if sa0 == (fb0 <= 0.0) and sa0 == (fc0 <= 0.0) and lmax2 <= sample_len * sample_len:
			if sa0:
				base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			else:
				cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		if lmax2 < eps2:
			if fa0 + fb0 + fc0 <= 0.0:
				base_idx.append(a0); base_idx.append(b0); base_idx.append(c0)
			else:
				cap_idx.append(a0); cap_idx.append(b0); cap_idx.append(c0)
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return {}
			var sn: int = stack.size()
			var a: int = stack[sn - 4]
			var b: int = stack[sn - 3]
			var c: int = stack[sn - 2]
			var depth: int = stack[sn - 1]
			stack.resize(sn - 4)
			if depth >= 4:
				var fm_d: float = _sunward_peel_field((vl[a] + vl[b] + vl[c]) / 3.0, peel)
				if fm_d <= 0.0:
					base_idx.append(a); base_idx.append(b); base_idx.append(c)
				else:
					cap_idx.append(a); cap_idx.append(b); cap_idx.append(c)
				continue
			var marks := 0
			for ei: int in 3:
				var ia: int = a if ei == 0 else (b if ei == 1 else c)
				var ib: int = b if ei == 0 else (c if ei == 1 else a)
				var qa: Vector3 = vl[ia]
				var qb: Vector3 = vl[ib]
				var l2: float = qa.distance_squared_to(qb)
				var key: int = mini(ia, ib) * 16777216 + maxi(ia, ib)
				var got: int = int(mids.get(key, -2))
				if got == -2:
					got = -1
					if l2 >= eps2 and vl.size() - n0 < cap_limit:
						var sa: bool = vf[ia] <= 0.0
						var sb: bool = vf[ib] <= 0.0
						var cross: bool = sa != sb
						if not cross and l2 > sample_len * sample_len:
							var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 6)
							for j: int in range(1, n_chk):
								if (_sunward_peel_field(qa.lerp(qb, float(j) / float(n_chk)), peel) <= 0.0) != sa:
									cross = true
									break
						if cross:
							got = vl.size()
							var mid_p: Vector3 = (qa + qb) * 0.5
							vl.append(mid_p)
							vf.append(_sunward_peel_field(mid_p, peel))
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
					mids[key] = got
				m[ei] = got
				if got >= 0:
					marks += 1
			if marks == 0:
				var fm_0: float = _sunward_peel_field((vl[a] + vl[b] + vl[c]) / 3.0, peel)
				if fm_0 <= 0.0:
					base_idx.append(a); base_idx.append(b); base_idx.append(c)
				else:
					cap_idx.append(a); cap_idx.append(b); cap_idx.append(c)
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
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return {"arr": full_arr, "base_idx": base_idx, "cap_idx": cap_idx}


static func _sunward_compact_raw(arr: Array, keep_idx: PackedInt32Array) -> Array:
	if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
		return arr
	var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nv: int = old_v.size()
	var remap := PackedInt32Array()
	remap.resize(nv)
	remap.fill(-1)
	var order := PackedInt32Array()
	var nidx := PackedInt32Array()
	for t: int in range(0, keep_idx.size() - 2, 3):
		var oa: int = keep_idx[t]
		var ob: int = keep_idx[t + 1]
		var oc: int = keep_idx[t + 2]
		if not _sunward_valid_tri(old_v, oa, ob, oc):
			continue
		for o: int in [oa, ob, oc]:
			var m: int = remap[o]
			if m < 0:
				m = order.size()
				remap[o] = m
				order.append(o)
			nidx.append(m)
	var n_ord: int = order.size()
	var na: Array = []
	na.resize(Mesh.ARRAY_MAX)
	var pv := PackedVector3Array()
	pv.resize(n_ord)
	for i: int in n_ord:
		pv[i] = old_v[order[i]]
	na[Mesh.ARRAY_VERTEX] = pv
	if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv:
		var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var dn := PackedVector3Array()
		dn.resize(n_ord)
		for i: int in n_ord:
			dn[i] = sn[order[i]]
		na[Mesh.ARRAY_NORMAL] = dn
	if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
		var st: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		var dt := PackedFloat32Array()
		dt.resize(n_ord * 4)
		for i: int in n_ord:
			var o4: int = order[i] * 4
			dt[i * 4] = st[o4]; dt[i * 4 + 1] = st[o4 + 1]; dt[i * 4 + 2] = st[o4 + 2]; dt[i * 4 + 3] = st[o4 + 3]
		na[Mesh.ARRAY_TANGENT] = dt
	if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == nv:
		var su: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var du := PackedVector2Array()
		du.resize(n_ord)
		for i: int in n_ord:
			du[i] = su[order[i]]
		na[Mesh.ARRAY_TEX_UV] = du
	if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == nv:
		var su2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		var du2 := PackedVector2Array()
		du2.resize(n_ord)
		for i: int in n_ord:
			du2[i] = su2[order[i]]
		na[Mesh.ARRAY_TEX_UV2] = du2
	if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv:
		var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var dc := PackedColorArray()
		dc.resize(n_ord)
		for i: int in n_ord:
			dc[i] = sc[order[i]]
		na[Mesh.ARRAY_COLOR] = dc
	na[Mesh.ARRAY_INDEX] = nidx
	return na


# Pry and curl the torn dorsal overhang lip edges upward/outward on welded skin vertices with fold-guard so ripped
# armor tongues read as blasted steel plates rather than flat CAD cutouts.
static func _sunward_curl_peel_rim(pc: Dictionary, peel: Dictionary, is_cap: bool, L: float, abort: CutAbort) -> void:
	var surfs: Array = pc["surfs"]
	var skin_sis := PackedInt32Array()
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if bool(sd.get("skin", false)):
			skin_sis.append(si)
	if skin_sis.is_empty():
		return
	var x0: float = float(peel["x0"]) - L * 0.02
	var x1: float = float(peel["x1"]) + L * 0.02
	var sx: float = maxf(float(peel["x1"]) - float(peel["x0"]), 1e-4)
	var at_p: Vector3 = peel["at"]
	var n_peel: Vector3 = peel["n_peel"]
	var half_beam: float = maxf(float(peel["half_beam"]), L * 0.05)
	var band: float = maxf(L * 0.028, 1e-4)
	var q_w: float = maxf(L * 0.000001, 1e-6)
	var weld := {}
	var orig := PackedVector3Array()
	var pos := PackedVector3Array()
	var surf_wid: Array = []
	var surf_moved := PackedByteArray()
	surf_moved.resize(skin_sis.size())
	surf_moved.fill(0)
	var surf_dirty := PackedByteArray()
	surf_dirty.resize(skin_sis.size())
	surf_dirty.fill(0)
	var any_moved := false
	var any_dirty := false
	for k: int in skin_sis.size():
		if not is_same(abort, null) and abort.cancelled():
			return
		var sd: Dictionary = surfs[skin_sis[k]]
		var arr_k: Array = sd["arrays"]
		if arr_k.size() <= Mesh.ARRAY_INDEX or not (arr_k[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr_k[Mesh.ARRAY_INDEX] is PackedInt32Array):
			surf_wid.append(PackedInt32Array())
			continue
		var vs: PackedVector3Array = arr_k[Mesh.ARRAY_VERTEX]
		var idx_k: PackedInt32Array = arr_k[Mesh.ARRAY_INDEX]
		var dirty_k := false
		var wid := PackedInt32Array()
		wid.resize(vs.size())
		wid.fill(-1)
		for vi: int in vs.size():
			var p: Vector3 = vs[vi]
			if not p.is_finite():
				dirty_k = true
				continue
			if p.x < x0 or p.x > x1:
				continue
			var dy: float = (p - at_p).dot(n_peel)
			if dy < -L * 0.003:
				continue
			var fp: float = _sunward_peel_field(p, peel)
			var dist_rim: float = fp if is_cap else -fp
			if dist_rim < -L * 0.004 or dist_rim >= band:
				continue
			var wk := Vector3i(roundi(p.x / q_w), roundi(p.y / q_w), roundi(p.z / q_w))
			var w: int = int(weld.get(wk, -1))
			if w < 0:
				w = orig.size()
				weld[wk] = w
				orig.append(p)
				var tw: float = clampf(1.0 - maxf(dist_rim, 0.0) / band, 0.0, 1.0)
				var cw: float = tw * tw
				var u: float = clampf((p.x - float(peel["x0"])) / sx, 0.0, 1.0)
				var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
				var curl_amp: float = L * (0.008 + 0.013 * (0.5 + 0.5 * sin(u * 17.3 + zn * 5.1))) * cw
				var pry_dir: Vector3 = n_peel if not is_cap else -n_peel * 0.65
				var out_z: float = (1.0 if p.z >= 0.0 else -1.0) * L * 0.004 * cw
				pos.append(p + pry_dir * curl_amp + Vector3(0.0, 0.0, out_z))
				any_moved = true
			wid[vi] = w
			surf_moved[k] = 1
		if not dirty_k:
			for t: int in range(0, idx_k.size() - 2, 3):
				if not _sunward_valid_tri(vs, idx_k[t], idx_k[t + 1], idx_k[t + 2]):
					dirty_k = true
					break
		if dirty_k:
			surf_dirty[k] = 1
			any_dirty = true
		surf_wid.append(wid)
	if not any_moved and not any_dirty:
		return
	var converged := false
	if any_moved:
		var act_wa := PackedInt32Array()
		var act_wb := PackedInt32Array()
		var act_wc := PackedInt32Array()
		var act_oa := PackedVector3Array()
		var act_ob := PackedVector3Array()
		var act_oc := PackedVector3Array()
		var act_n0 := PackedVector3Array()
		var act_a0sq := PackedFloat32Array()
		for k: int in skin_sis.size():
			if surf_moved[k] == 0:
				continue
			var sd: Dictionary = surfs[skin_sis[k]]
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var wid: PackedInt32Array = surf_wid[k]
			for t: int in range(0, idx.size() - 2, 3):
				var ia: int = idx[t]
				var ib: int = idx[t + 1]
				var ic: int = idx[t + 2]
				if not _sunward_valid_tri(vs, ia, ib, ic):
					surf_dirty[k] = 1
					any_dirty = true
					continue
				var wa: int = wid[ia]
				var wb: int = wid[ib]
				var wc: int = wid[ic]
				if wa < 0 and wb < 0 and wc < 0:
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
		for pass_i: int in 24:
			var relax := {}
			for ai: int in act_wa.size():
				var wa: int = act_wa[ai]
				var wb: int = act_wb[ai]
				var wc: int = act_wc[ai]
				var da: Vector3 = (pos[wa] - orig[wa]) if wa >= 0 else Vector3.ZERO
				var db: Vector3 = (pos[wb] - orig[wb]) if wb >= 0 else Vector3.ZERO
				var dc: Vector3 = (pos[wc] - orig[wc]) if wc >= 0 else Vector3.ZERO
				if da == Vector3.ZERO and db == Vector3.ZERO and dc == Vector3.ZERO:
					continue
				var pa: Vector3 = act_oa[ai] + da
				var pb: Vector3 = act_ob[ai] + db
				var pc_v: Vector3 = act_oc[ai] + dc
				var n1: Vector3 = (pb - pa).cross(pc_v - pa)
				var a1_sq: float = n1.length_squared()
				var a0_sq: float = act_a0sq[ai]
				if a1_sq < a0_sq * 0.12 or act_n0[ai].dot(n1) < sqrt(a0_sq * a1_sq) * 0.78:
					if wa >= 0: relax[wa] = true
					if wb >= 0: relax[wb] = true
					if wc >= 0: relax[wc] = true
			if relax.is_empty():
				converged = true
				break
			for w: int in relax:
				pos[w] = orig[w] if pass_i >= 4 else orig[w].lerp(pos[w], 0.5)
	for k: int in skin_sis.size():
		var apply_move: bool = converged and surf_moved[k] != 0
		var need_clean: bool = surf_dirty[k] != 0
		if not apply_move and not need_clean:
			continue
		var sd: Dictionary = surfs[skin_sis[k]]
		var arr: Array = (sd["arrays"] as Array).duplicate()
		var vs: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		if apply_move:
			var wid: PackedInt32Array = surf_wid[k]
			for vi: int in vs.size():
				var w: int = wid[vi]
				if w < 0:
					continue
				var d: Vector3 = pos[w] - orig[w]
				if d != Vector3.ZERO:
					vs[vi] = vs[vi] + d
			arr[Mesh.ARRAY_VERTEX] = vs
		if need_clean:
			var idx_c: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var valid_idx := PackedInt32Array()
			for t: int in range(0, idx_c.size() - 2, 3):
				var ia: int = idx_c[t]
				var ib: int = idx_c[t + 1]
				var ic: int = idx_c[t + 2]
				if _sunward_valid_tri(vs, ia, ib, ic):
					valid_idx.append(ia); valid_idx.append(ib); valid_idx.append(ic)
			arr = _sunward_compact_raw(arr, valid_idx)
		sd["arrays"] = arr


static func _sunward_jagged_joint_face(pc: Dictionary, peel: Dictionary, L: float) -> void:
	var joint_id: int = int(peel["joint_id"])
	if joint_id < 0:
		return
	var surfs: Array = pc["surfs"]
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var half_beam: float = maxf(float(peel["half_beam"]), L * 0.05)
	var cap_h: float = maxf(float(peel["cap_h"]), L * 0.015)
	var n_peel: Vector3 = peel["n_peel"]
	var skin_w: float = float(pc.get("wreck_skin", 0.011 * L))
	var rim_band: float = maxf(skin_w * 1.8, L * 0.025)
	var z_inner: float = maxf(half_beam - rim_band, 0.0)
	var z_core: float = maxf(half_beam - rim_band * 1.35, 0.0)
	var x_in0: float = x0 + rim_band
	var x_in1: float = x1 - rim_band
	var remove_jf := {}
	for si: int in surfs.size():
		var sd: Dictionary = surfs[si]
		if not sd.has("joint_face") or int(sd.get("joint", -1)) != joint_id:
			continue
		var arr: Array = (sd["arrays"] as Array).duplicate()
		if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
			continue
		var vs: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var col_raw: Variant = arr[Mesh.ARRAY_COLOR]
		var cols := PackedColorArray()
		if col_raw is PackedColorArray and (col_raw as PackedColorArray).size() == vs.size():
			cols = col_raw
		var kept := PackedInt32Array()
		var kept_rim := PackedInt32Array()
		var dropped_central := false
		for t: int in range(0, idx.size() - 2, 3):
			var ia: int = idx[t]
			var ib: int = idx[t + 1]
			var ic: int = idx[t + 2]
			if not _sunward_valid_tri(vs, ia, ib, ic):
				continue
			var c: Vector3 = (vs[ia] + vs[ib] + vs[ic]) / 3.0
			# Issue 2966 r3: hollow out any central joint_face sheet spanning the open room bay so the
			# solid flat slag tarp never seals shut the authored interior rooms below; keep only the
			# narrow outer hull-thickness forged rim ring hugging the perimeter.
			var in_center_x: bool = x_in1 > x_in0 and c.x > x_in0 and c.x < x_in1
			var has_rim_v: bool = not cols.is_empty() and (cols[ia].g > 0.75 or cols[ib].g > 0.75 or cols[ic].g > 0.75)
			if in_center_x and z_inner > 0.0 and absf(c.z) < z_inner and not has_rim_v:
				dropped_central = true
				continue
			if in_center_x and z_core > 0.0 and absf(c.z) < z_core:
				dropped_central = true
				continue
			kept_rim.append(ia); kept_rim.append(ib); kept_rim.append(ic)
			# Drop straight strip faces buried deep inside a kept jagged overhang tongue.
			if _sunward_peel_field(c, peel) > -L * 0.014:
				kept.append(ia); kept.append(ib); kept.append(ic)
		var use_idx: PackedInt32Array = kept
		if use_idx.size() < maxi(9, kept_rim.size() / 5):
			use_idx = kept_rim
		if use_idx.is_empty():
			if dropped_central:
				remove_jf[si] = true
			continue
		arr = _sunward_compact_raw(arr, use_idx)
		vs = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		for vi: int in vs.size():
			var p: Vector3 = vs[vi]
			if not p.is_finite():
				continue
			var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
			var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
			var side: float = 1.0 if p.z >= 0.0 else -1.0
			var yw: float = _sunward_peel_y_wave(u, zn, side, cap_h)
			vs[vi] = p + n_peel * (yw * 0.65)
		arr[Mesh.ARRAY_VERTEX] = vs
		sd["arrays"] = arr
	if not remove_jf.is_empty():
		var next_surfs: Array = []
		for si: int in surfs.size():
			if not remove_jf.has(si):
				next_surfs.append(surfs[si])
		pc["surfs"] = next_surfs


# Evaluate signed distance to Sunward interior blast craters (upper deck blowouts) and snapped rib gaps inside a peel bay.
# Negative = blasted away (carved out); positive = surviving structure.
static func _sunward_peel_blast_sdf(p: Vector3, peel: Dictionary, is_vertical_rib: bool) -> float:
	var x0: float = float(peel["x0"])
	var x1: float = float(peel["x1"])
	var sx: float = maxf(x1 - x0, 1e-4)
	var half_beam: float = maxf(float(peel["half_beam"]), 1e-4)
	var bay_d: float = maxf(float(peel["bay_depth"]), 1e-4)
	if p.x < x0 - sx * 0.04 or p.x > x1 + sx * 0.04:
		return 1.0
	var at_p: Vector3 = peel["at"]
	var n_in: Vector3 = peel["n_in"]
	var into: float = (p - at_p).dot(n_in)
	var u: float = clampf((p.x - x0) / sx, 0.0, 1.0)
	var zn: float = clampf(p.z / half_beam, -1.0, 1.0)
	var best: float = 1.0
	if is_vertical_rib:
		# Snap asymmetric jagged chunks out of the upper 58% of exposed ribs/bulkheads so neighboring ribs break
		# on opposing sides and leave uneven bent girder stubs instead of intact parallel crossbars.
		if into < -bay_d * 0.20 or into > bay_d * 0.58:
			return 1.0
		var rib_bin: float = floorf(u * 5.0 + 0.35)
		var z_cen: float = 0.26 * sin(rib_bin * 2.3 + 0.7) * half_beam
		var z_rad: float = (0.30 + 0.14 * (0.5 + 0.5 * cos(rib_bin * 3.1 - 0.4))) * half_beam
		var jag_r: float = 0.22 * sin(p.x * 19.0 / maxf(sx, 0.1) + p.y * 17.0 / maxf(bay_d, 0.1)) \
			+ 0.14 * cos(p.z * 14.0 / maxf(half_beam, 0.1) - p.y * 23.0 / maxf(bay_d, 0.1))
		var d_z: float = absf(p.z - z_cen) - z_rad * (1.0 + jag_r)
		var d_depth: float = into - bay_d * (0.46 + 0.12 * sin(u * 13.0 + zn * 4.5))
		best = maxf(d_z, d_depth)
		return best
	# Horizontal/upper deck and room-box lid blowout craters (top 44% of exposed bay depth,
	# leaving lower sub-decks, magazine racks, gun hoists, and ribs clearly visible beneath).
	if into < -bay_d * 0.20 or into > bay_d * 0.46:
		return 1.0
	var c1_x: float = lerpf(x0, x1, 0.38)
	var c1_z: float = half_beam * 0.06
	var rx1: float = sx * 0.31
	var rz1: float = half_beam * 0.58
	var dx1: float = (p.x - c1_x) / rx1
	var dz1: float = (p.z - c1_z) / rz1
	var ang1: float = atan2(dz1, dx1)
	var rad1: float = sqrt(dx1 * dx1 + dz1 * dz1)
	var jag1: float = 1.0 + 0.24 * sin(ang1 * 3.0 + 0.7) + 0.15 * cos(ang1 * 5.0 - 1.2) + 0.08 * sin(ang1 * 8.0 + 2.1)
	var d1: float = (rad1 - jag1) * minf(rx1, rz1)
	var c2_x: float = lerpf(x0, x1, 0.75)
	var c2_z: float = -half_beam * 0.18
	var rx2: float = sx * 0.24
	var rz2: float = half_beam * 0.44
	var dx2: float = (p.x - c2_x) / rx2
	var dz2: float = (p.z - c2_z) / rz2
	var ang2: float = atan2(dz2, dx2)
	var rad2: float = sqrt(dx2 * dx2 + dz2 * dz2)
	var jag2: float = 1.0 + 0.22 * cos(ang2 * 3.0 - 0.9) + 0.14 * sin(ang2 * 6.0 + 1.4)
	var d2: float = (rad2 - jag2) * minf(rx2, rz2)
	var d_xy: float = minf(d1, d2)
	var d_dep: float = into - bay_d * (0.40 + 0.06 * sin(u * 15.0 - zn * 5.0))
	return maxf(d_xy, d_dep)


# Evaluate jagged blast notches along transverse break edges for exposed decks & upper edge cross-beams,
# plus a ragged central breach opening through solid transverse bulkheads sitting flush on a split face.
static func _sunward_break_blast_sdf(p: Vector3, plan: Dictionary, L: float, is_vertical_rib: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	var breaks: Array = plan.get("breaks", [])
	var best: float = 1.0
	var is_meridian: bool = faction == "meridian"
	var max_reach: float = L * ((0.038 if is_meridian else 0.044) if is_vertical_rib else (0.056 if is_meridian else 0.068))
	var has_hbox: bool = hbox.size.y > 0.05 and hbox.size.z > 0.05
	for bi: int in breaks.size():
		var br: Dictionary = breaks[bi]
		if br.has("parent") or br.has("span"):
			continue
		var f: float = absf(_sunward_break_dist(br, p))
		if f > max_reach * 1.35:
			continue
		if is_vertical_rib and f < L * (0.042 if is_meridian else 0.036):
			# Issue 2966 r3 / 4103: blow a jagged central aperture through a solid transverse bulkhead sitting
			# right on the split face while keeping the perimeter structural rib ring and stanchions intact.
			var ry: float = maxf(L * 0.030, 0.25)
			var rz: float = maxf(L * 0.056, 0.45)
			var cy_b: float = L * 0.005
			var cz_b: float = -L * 0.006 * (1.0 if (bi & 1) == 0 else -1.0)
			if is_meridian and has_hbox:
				# Wide Meridian decks/bulkheads scale the central blast aperture to the hull cross-section
				# while preserving the outer structural stanchion ring and modular frame edges.
				ry = maxf(ry, hbox.size.y * 0.24)
				rz = maxf(rz, hbox.size.z * 0.30)
				cy_b = hbox.get_center().y
			var dy_b: float = (p.y - cy_b) / ry
			var dz_b: float = (p.z - cz_b) / rz
			var ang_b: float = atan2(dz_b, dy_b)
			var rad_b: float = sqrt(dy_b * dy_b + dz_b * dz_b)
			var jag_b: float = (1.0 + 0.16 * sin(ang_b * 4.0 + float(bi) * 1.3) + 0.10 * cos(ang_b * 6.0 - 0.8)) if is_meridian \
				else (1.0 + 0.24 * sin(ang_b * 3.0 + float(bi) * 1.3) + 0.15 * cos(ang_b * 5.0 - 0.8))
			var d_open_b: float = (rad_b - jag_b) * minf(ry, rz)
			best = minf(best, maxf(d_open_b, f - L * (0.042 if is_meridian else 0.036)))
		var k: float = 18.0 / maxf(L, 0.1)
		var wave: float = 0.5 + 0.5 * sin(p.z * k * 1.1 + p.y * k * 0.9 + float(bi) * 1.7)
		var wave2: float = 0.5 + 0.5 * cos(p.z * k * 2.3 - p.y * k * 1.4 + 0.6)
		var notch_gate: float = wave * 0.65 + wave2 * 0.35
		if notch_gate < 0.58:
			continue
		var reach: float = max_reach * clampf((notch_gate - 0.58) / 0.42, 0.0, 1.0)
		best = minf(best, f - reach)
	return best


static func _sunward_carve_sdf(p: Vector3, plan: Dictionary, peel_zones: Array, L: float, is_vertical_rib: bool, cut_mode: bool, faction: String = "", hbox: AABB = AABB()) -> float:
	var best: float = 1.0
	for pi: int in peel_zones.size():
		var peel_zone: Dictionary = peel_zones[pi]
		best = minf(best, _sunward_peel_blast_sdf(p, peel_zone, is_vertical_rib))
	if not cut_mode or peel_zones.is_empty():
		best = minf(best, _sunward_break_blast_sdf(p, plan, L, is_vertical_rib, faction, hbox))
	return best


# Refine and carve jagged blown-out deck craters and snapped rib gaps on one open-bay interior surface.
static func _sunward_carve_interior_surface(arr: Array, plan: Dictionary, peel_zones: Array, hbox: AABB, L: float, cut_mode: bool, abort: CutAbort, faction: String = "") -> Array:
	if arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return arr
	var vl: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var n0: int = vl.size()
	var idx_in: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	if n0 == 0 or idx_in.size() < 3:
		return arr
	var has_peel: bool = not peel_zones.is_empty()
	var breaks: Array = plan.get("breaks", [])
	var break_xs := PackedFloat32Array()
	for bi: int in breaks.size():
		var br_chk: Dictionary = breaks[bi]
		if not br_chk.has("parent") and not br_chk.has("span"):
			var at_chk: Variant = br_chk.get("at", Vector3.INF)
			if at_chk is Vector3 and (at_chk as Vector3).is_finite():
				break_xs.append((at_chk as Vector3).x)
	var has_transverse: bool = not break_xs.is_empty()
	if not has_peel and not has_transverse:
		return arr
	if cut_mode and not has_peel and idx_in.size() < 12:
		return arr
	var peel_x0: float = INF
	var peel_x1: float = -INF
	for pzi: int in peel_zones.size():
		var pz: Dictionary = peel_zones[pzi]
		peel_x0 = minf(peel_x0, float(pz["x0"]) - L * 0.03)
		peel_x1 = maxf(peel_x1, float(pz["x1"]) + L * 0.03)
	var break_pad: float = L * 0.14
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
	var eps: float = maxf(L * 0.018, 1e-4)
	var eps2: float = eps * eps
	var sample_len: float = maxf(L * 0.040, eps * 2.0)
	var out_idx := PackedInt32Array()
	var stack := PackedInt32Array()
	var m := PackedInt32Array([-1, -1, -1])
	var cap_limit: int = 18000
	var carved_any := false
	var dropped_invalid := false
	var steps := 0
	var h_mid_y: float = hbox.get_center().y
	var cache_deck := PackedFloat32Array()
	cache_deck.resize(n0)
	cache_deck.fill(INF)
	var cache_rib := PackedFloat32Array()
	cache_rib.resize(n0)
	cache_rib.fill(INF)
	for t: int in range(0, idx_in.size() - 2, 3):
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled():
			return arr
		var a0: int = idx_in[t]
		var b0: int = idx_in[t + 1]
		var c0: int = idx_in[t + 2]
		if not _sunward_valid_tri(vl, a0, b0, c0):
			dropped_invalid = true
			continue
		var pa0: Vector3 = vl[a0]
		var pb0: Vector3 = vl[b0]
		var pc0: Vector3 = vl[c0]
		# Fast X-span reject before normal/SDF math: skip triangles outside every peel bay and break slab.
		var t_lo_x: float = minf(pa0.x, minf(pb0.x, pc0.x))
		var t_hi_x: float = maxf(pa0.x, maxf(pb0.x, pc0.x))
		var active_x: bool = has_peel and t_hi_x >= peel_x0 and t_lo_x <= peel_x1
		if not active_x and has_transverse:
			for bxi: int in break_xs.size():
				var bx: float = break_xs[bxi]
				if t_hi_x >= bx - break_pad and t_lo_x <= bx + break_pad:
					active_x = true
					break
		if not active_x:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var gn: Vector3 = (pb0 - pa0).cross(pc0 - pa0)
		var g_len2: float = gn.length_squared()
		if not is_finite(g_len2) or g_len2 <= 1e-22:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var unit_n: Vector3 = gn / sqrt(g_len2)
		var is_vert_rib: bool = absf(unit_n.x) > 0.45
		var is_horiz_deck: bool = absf(unit_n.y) > 0.45
		if not is_vert_rib and not is_horiz_deck:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		# In cut mode (Vigil), only notch upper decks above mid-height so lower decks stay densely packed,
		# while vertical transverse bulkheads sitting flush on the split plane still open through the center.
		if cut_mode and not has_peel and not is_vert_rib and ((pa0.y + pb0.y + pc0.y) / 3.0) < h_mid_y - L * 0.015:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		var cache: PackedFloat32Array = cache_rib if is_vert_rib else cache_deck
		var fa: float = cache[a0]
		if fa == INF:
			fa = _sunward_carve_sdf(pa0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[a0] = fa
		var fb: float = cache[b0]
		if fb == INF:
			fb = _sunward_carve_sdf(pb0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[b0] = fb
		var fc: float = cache[c0]
		if fc == INF:
			fc = _sunward_carve_sdf(pc0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
			cache[c0] = fc
		var lmax2: float = maxf(pa0.distance_squared_to(pb0), maxf(pb0.distance_squared_to(pc0), pc0.distance_squared_to(pa0)))
		var sa0_c: bool = fa <= 0.0
		if sa0_c == (fb <= 0.0) and sa0_c == (fc <= 0.0) and lmax2 <= sample_len * sample_len:
			if not sa0_c:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		if fa > sample_len and fb > sample_len and fc > sample_len and lmax2 < sample_len * sample_len * 4.0:
			out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			continue
		if fa < -sample_len and fb < -sample_len and fc < -sample_len and lmax2 < sample_len * sample_len * 4.0:
			carved_any = true
			continue
		if lmax2 < eps2:
			if fa + fb + fc > 0.0:
				out_idx.append(a0); out_idx.append(b0); out_idx.append(c0)
			else:
				carved_any = true
			continue
		stack.append(a0); stack.append(b0); stack.append(c0); stack.append(0)
		while not stack.is_empty():
			steps += 1
			if (steps & 255) == 0 and not is_same(abort, null) and abort.cancelled():
				return arr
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
				if _sunward_carve_sdf((qa_c + qb_c + qc_c) / 3.0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox) > 0.0:
					out_idx.append(a); out_idx.append(b); out_idx.append(c)
				else:
					carved_any = true
				continue
			var s_a: float = cache[a]
			if s_a == INF:
				s_a = _sunward_carve_sdf(qa_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[a] = s_a
			var s_b: float = cache[b]
			if s_b == INF:
				s_b = _sunward_carve_sdf(qb_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[b] = s_b
			var s_c: float = cache[c]
			if s_c == INF:
				s_c = _sunward_carve_sdf(qc_c, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				cache[c] = s_c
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
					var mid_s: float = INF
					if not cross and l2 > sample_len * sample_len:
						var n_chk: int = clampi(int(ceil(sqrt(l2) / sample_len)), 2, 6)
						for j_chk: int in range(1, n_chk):
							var tj: float = float(j_chk) / float(n_chk)
							var sj: float = _sunward_carve_sdf(qa.lerp(qb, tj), plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
							if j_chk * 2 == n_chk:
								mid_s = sj
							if (sj <= 0.0) != (sa <= 0.0):
								cross = true
								break
					if cross:
						got = vl.size()
						var mid_p: Vector3 = (qa + qb) * 0.5
						vl.append(mid_p)
						if mid_s == INF:
							mid_s = _sunward_carve_sdf(mid_p, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
						cache_deck.append(mid_s if not is_vert_rib else INF)
						cache_rib.append(mid_s if is_vert_rib else INF)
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
				var cm_s: float = _sunward_carve_sdf((qa_c + qb_c + qc_c) / 3.0, plan, peel_zones, L, is_vert_rib, cut_mode, faction, hbox)
				if cm_s > 0.0:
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
	if not carved_any and not dropped_invalid:
		return arr
	var full_arr := arr.duplicate()
	full_arr[Mesh.ARRAY_VERTEX] = vl
	if not nrm.is_empty(): full_arr[Mesh.ARRAY_NORMAL] = nrm
	if not tng.is_empty(): full_arr[Mesh.ARRAY_TANGENT] = tng
	if not uv.is_empty(): full_arr[Mesh.ARRAY_TEX_UV] = uv
	if not uv2.is_empty(): full_arr[Mesh.ARRAY_TEX_UV2] = uv2
	if not col.is_empty(): full_arr[Mesh.ARRAY_COLOR] = col
	return _sunward_compact_raw(full_arr, out_idx)
