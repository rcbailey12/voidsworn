extends RefCounted
# Issue 3019 run 7: the heavy Chorus wound as real geometry in one mesh and one material (Neon look r6, Ryan Dec 6: "the
# armor edges and cracks are there, the inside looks like an actual wound").
#   surface 0, the bowl: stepped layers under the broken shell. A fibrous under-layer shelf, a step down to red-brown muscle
#     whose bundles are ridges in the mesh, a torn step down to the wet inner membrane, raised veins and sac domes on it.
#   surface 1, the broken shell: the plate's own thickness at the cut edge (a stepped fracture, built on the skin's broken
#     outline), a few shards of plate pried up or sunk into the hole, and a V groove under every crack in the skin.
#   surface 2, torn sinew: tapered strands that sag across the opening and root into the muscle wall; snapped ones hang.
# The hull's own skin shader cuts the same broken outline and the same cracks (fx_hull.gd fx_armour): both sides evaluate
# the functions below, so the shell edge and its thickness stay in step. Everything is seeded by the hit (scorch.gd
# wound_variant), so a replay matches and no two wounds are alike. All sizes are in mouth radii (R).
const SEGMENTS := 128
const PLATE := 0.09          # shell plate thickness
const LIFT := 0.004          # the plate edge's top stands this far over the skin, so the cut skin never shows a paper edge
const MAX_CRACKS := 6
const CRACK_STEP := 0.06     # crack march step along the hull
const CRACK_UNIT := 60.0     # crack stop lengths are packed in R / 60
const SKIRT := 1.15          # the bowl's tucked skirt reaches this far past the broken outline, under the intact skin


# A smooth hash both sides compute alike (no fract of a huge product, so GPU and CPU agree).
static func sh(x: float) -> float:
	return 0.5 + 0.5 * sin(x * 7.13 + 2.0 * sin(x * 3.31))


static func mouth_f(mouth: Vector4, a: float) -> float:
	return 1.0 + 0.16 * sin(3.0 * a + mouth.y) + 0.09 * sin(5.0 * a + mouth.z) + 0.05 * sin(9.0 * a + mouth.w)


static func chip_amount(d: float) -> float:
	return 0.10 * maxf(d - 0.30, 0.0) / 0.70 + 0.10 * maxf(d - 0.80, 0.0) / 0.20


# Corner c of the broken plate outline, in the mouth's tangent plane (world units of the seat frame).
static func corner(mouth: Vector4, c: float, cells: float) -> Vector2:
	var cc := fposmod(c, cells)
	var a := -PI + cc / cells * TAU
	return Vector2(cos(a), sin(a)) * mouth.x * (mouth_f(mouth, a) - 0.035 + chip_amount(sh(cc * 1.37 + mouth.y * 2.11)))


static func cell_of(a: float, cells: float) -> float:
	return floorf((a + PI) / TAU * cells)


# Radius of the broken outline along angle a (its straight edge between the two corners round a).
static func outline_r(mouth: Vector4, a: float, cells: float) -> float:
	a = fposmod(a + PI, TAU) - PI
	var c0 := cell_of(a, cells)
	var p0 := corner(mouth, c0, cells)
	var e := corner(mouth, c0 + 1.0, cells) - p0
	var u := Vector2(cos(a), sin(a))
	var den := e.x * u.y - e.y * u.x
	var t := -(p0.x * u.y - p0.y * u.x) / (den if absf(den) > 1e-9 else 1e-9)
	return (p0 + e * clampf(t, 0.0, 1.0)).length()


# Signed distance to the broken outline, negative inside the hole (fx_hull.gd fx_armour).
static func outline_edge(mouth: Vector4, q: Vector2, cells: float) -> float:
	var a := atan2(q.y, q.x) if q.length_squared() > 1e-10 else 0.0
	var c0 := cell_of(a, cells)
	var p0 := corner(mouth, c0, cells)
	var e := corner(mouth, c0 + 1.0, cells) - p0
	return -(e.x * (q.y - p0.y) - e.y * (q.x - p0.x)) / maxf(e.length(), 1e-6)


# Crack k's designed path: three straight runs with kinks, running out from the broken outline, and one branch.
static func crack_path(mouth: Vector4, k: int, count: float, cells: float) -> Dictionary:
	var sd := mouth.y
	var fk := float(k)
	var R := mouth.x
	var L := R * (0.55 + 1.0 * sh(fk * 4.3 + sd * 0.37))
	var hk := sh(fk * 2.71 + sd * 1.93)
	var ak := fposmod(sd + (fk + 0.2 + 0.6 * hk) / count * TAU + PI, TAU) - PI
	var q0 := Vector2(cos(ak), sin(ak)) * outline_r(mouth, ak, cells) * 0.985
	var t0 := ak + (sh(fk * 3.1 + sd * 0.7) - 0.5) * 0.9
	var t1 := ak + (sh(fk * 5.3 + sd * 1.1) - 0.5) * 1.2
	var t2 := ak + (sh(fk * 7.7 + sd * 1.7) - 0.5) * 1.2
	var q1 := q0 + Vector2(cos(t0), sin(t0)) * L * 0.30
	var q2 := q1 + Vector2(cos(t1), sin(t1)) * L * 0.35
	var q3 := q2 + Vector2(cos(t2), sin(t2)) * L * 0.35
	var tb := t0 + (1.0 if hk > 0.5 else -1.0) * (0.55 + 0.4 * sh(fk * 9.1 + sd))
	var qb := q1 + Vector2(cos(tb), sin(tb)) * L * 0.42
	return {"L": L, "main": [q0, q1, q2, q3], "branch": [q1, qb], "branch_at": L * 0.30, "branch_len": L * 0.42}


# Open half-width of a crack at distance s along it, closing to a hairline at its stop.
static func crack_w(s: float, stop: float, R: float) -> float:
	return R * (0.030 * pow(maxf(1.0 - s / maxf(stop, 1e-5), 0.0), 0.8) + 0.004)


# Pack crack stops (in R / 60) and branch quarters into the hull's spare mouth floats: two cracks per float.
static func pack_cracks(stops: Array, branches: Array) -> Array:
	var out := [0.0, 0.0, 0.0]
	for k in mini(stops.size(), MAX_CRACKS):
		var code := clampi(int(stops[k]), 0, 127) + 128 * clampi(int(branches[k]), 0, 3)
		out[k / 2] += float(code) * (1.0 if k % 2 == 0 else 512.0)
	return out


static func unpack_crack(packed: Array, k: int) -> Vector2i:
	var v := int(packed[k / 2])
	var c := v % 512 if k % 2 == 0 else (v / 512) % 512
	return Vector2i(c % 128, c / 128)


# ---------------------------------------------------------------------------------------------------------------------
# Build the whole wound mesh in the seat frame (x, y tangent, z out of the hull). Sets seat.skin_drop and seat.tears.
static func build(seat: Dictionary, size: float) -> ArrayMesh:
	var hull = seat.hull
	var frame: Transform3D = seat.frame
	var n := frame.basis.z
	var to_local := frame.basis.inverse()
	var mouth: Vector4 = seat.mouth
	var R := mouth.x
	var variant: Dictionary = seat.get("variant", {})
	var cells := float(variant.get("cells", 15))
	var count := float(mini(int(variant.get("cracks", 5)), MAX_CRACKS))
	var T := PLATE * float(variant.get("plate", 1.0))
	var D := float(seat.get("bowl_depth", R * 0.55)) / R
	var reach := size * 0.38
	var ray_at := func(q: Vector2) -> Dictionary:
		var at := frame * Vector3(q.x, q.y, 0.0)
		var hit: Dictionary = hull.ray(at + n * reach, -n) if hull != null and hull.has_method("ray") else {}
		if hit.is_empty():
			return {}
		var offset := n.dot((hit.p as Vector3) - at)
		if absf(offset) >= reach or n.dot(hit.n) <= 0.12:
			return {}
		return {"h": offset, "n": (to_local * (hit.n as Vector3)).normalized()}
	var skin := _skin_field(seat, size, ray_at)
	seat["skin_drop"] = skin.drop
	# The cracks first: their stops go to the hull's skin cut and their grooves into the shell surface.
	var cracks := _cracks(mouth, count, cells, T, ray_at)
	var packed := pack_cracks(cracks.stops, cracks.branches)
	seat["tears"] = Vector4(cells, count, packed[0], packed[1])
	seat["tan_w"] = packed[2]
	var mesh := ArrayMesh.new()
	var fmt := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var bowl := _bowl(seat, mouth, cells, T, D, size, skin, ray_at)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bowl, [], {}, fmt)
	var shell := _Strip.new()
	_plate_edge(shell, mouth, cells, T, skin, ray_at)
	_shards(shell, mouth, cells, T, variant, skin)
	for g: Array in cracks.grooves:
		_groove(shell, g, T, R)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shell.arrays(size), [], {}, fmt)
	var sinew := _Strip.new()
	_strands(sinew, mouth, cells, T, D, variant.get("strands", []), skin)
	if not sinew.pos.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sinew.arrays(size), [], {}, fmt)
	return mesh


# The skin under the wound, sampled on a coarse grid (one ray every second grid step, as in run 2) and kept at its lowest
# round each sample, so nothing of the bowl ever sits over the skin it is cut through. seated() says a real ray hit there.
static func _skin_field(seat: Dictionary, size: float, ray_at: Callable) -> Dictionary:
	var mouth: Vector4 = seat.mouth
	const G := 25
	var half := size * 0.5
	var stepw := size / float(G - 1)
	var hs := PackedFloat32Array()
	var on := PackedByteArray()
	var seated := PackedByteArray()
	hs.resize(G * G)
	on.resize(G * G)
	var drop := 0.0
	for k in G * G:
		var q := Vector2(-half + (k % G) * stepw, -half + (k / G) * stepw)
		var a := atan2(q.y, q.x) if q.length_squared() > 1e-10 else 0.0
		if q.length() > (SKIRT + 0.45) * mouth.x * mouth_f(mouth, a) + mouth.x * 0.2:
			continue
		var hit: Dictionary = ray_at.call(q)
		if hit.is_empty():
			continue
		hs[k] = float(hit.h)
		on[k] = 1
		if q.length() <= 1.25 * mouth.x * mouth_f(mouth, a):
			drop = maxf(drop, -float(hit.h))
	seated = on.duplicate()
	var near := func(k: int) -> Array:
		var out := []
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var x: int = k % G + dx
				var y: int = k / G + dy
				if x >= 0 and y >= 0 and x < G and y < G:
					out.append(y * G + x)
		return out
	for _pass in 3:
		var filled := on.duplicate()
		for k in G * G:
			if on[k] == 1:
				continue
			var low := INF
			for j: int in near.call(k):
				if on[j] == 1:
					low = minf(low, hs[j])
			if low < INF:
				hs[k] = low
				filled[k] = 1
		on = filled
	var lowest := hs.duplicate()
	for k in G * G:
		for j: int in near.call(k):
			if on[j] == 1:
				lowest[k] = minf(lowest[k], hs[j])
	return {"G": G, "half": half, "step": stepw, "h": lowest, "on": on, "seated": seated, "drop": drop}


static func _skin_h(skin: Dictionary, q: Vector2) -> float:
	var G: int = skin.G
	var fx_ := clampf((q.x + float(skin.half)) / float(skin.step), 0.0, G - 1.001)
	var fy := clampf((q.y + float(skin.half)) / float(skin.step), 0.0, G - 1.001)
	var x0 := int(fx_)
	var y0 := int(fy)
	var tx := fx_ - x0
	var ty := fy - y0
	var h: PackedFloat32Array = skin.h
	return lerpf(lerpf(h[y0 * G + x0], h[y0 * G + x0 + 1], tx), lerpf(h[(y0 + 1) * G + x0], h[(y0 + 1) * G + x0 + 1], tx), ty)


# How much of a real seated sample stands round q (0 where the skin was never found: a curve falling away, a gap).
static func _skin_seated(skin: Dictionary, q: Vector2) -> float:
	var G: int = skin.G
	var fx_ := clampf((q.x + float(skin.half)) / float(skin.step), 0.0, G - 1.001)
	var fy := clampf((q.y + float(skin.half)) / float(skin.step), 0.0, G - 1.001)
	var x0 := int(fx_)
	var y0 := int(fy)
	var tx := fx_ - x0
	var ty := fy - y0
	var s: PackedByteArray = skin.seated
	return lerpf(lerpf(s[y0 * G + x0], s[y0 * G + x0 + 1], tx), lerpf(s[(y0 + 1) * G + x0], s[(y0 + 1) * G + x0 + 1], tx), ty)


# March every crack along the hull from the broken outline. A crack stops where the skin turns away, steps up or down (a
# ridge, a fin, a seam) or leaves the plate, so it never runs over a raised fin. Returns the stops, the branch quarters and
# the groove samples (plane point, skin height, open half-width, groove depth share).
static func _cracks(mouth: Vector4, count: float, cells: float, T: float, ray_at: Callable) -> Dictionary:
	var R := mouth.x
	var stops := []
	var branches := []
	var grooves := []
	for k in int(count):
		var path := crack_path(mouth, k, count, cells)
		var main: Array = path.main
		var L := float(path.L)
		var walk := _march(main, [0.0, L * 0.30, L * 0.65], [L * 0.30, L * 0.35, L * 0.35], R, ray_at)
		var stop := float(walk.stop)
		var q := floori(stop / R * CRACK_UNIT)
		if q < int(0.25 * CRACK_UNIT):
			stops.append(0)
			branches.append(0)
			continue
		stop = float(q) * R / CRACK_UNIT
		stops.append(q)
		grooves.append(_groove_samples(walk.samples, stop, R, 1.0))
		var bq := 0
		if stop > float(path.branch_at) + R * 0.05:
			var bl := float(path.branch_len)
			var bwalk := _march(path.branch, [0.0], [bl], R, ray_at)
			bq = clampi(floori(float(bwalk.stop) / bl * 3.0 + 0.001), 0, 3)
			if bq > 0:
				grooves.append(_groove_samples(bwalk.samples, bl * bq / 3.0, R, 0.6))
		branches.append(bq)
	return {"stops": stops, "branches": branches, "grooves": grooves}


static func _march(pts: Array, starts: Array, lengths: Array, R: float, ray_at: Callable) -> Dictionary:
	var samples := []
	var last_h := NAN
	var last_n := Vector3.BACK
	var stop := 0.0
	for j in lengths.size():
		var a: Vector2 = pts[j]
		var b: Vector2 = pts[j + 1]
		var seg_len := float(lengths[j])
		var steps := maxi(2, ceili(seg_len / (R * CRACK_STEP)))
		for i in steps + 1:
			if j > 0 and i == 0:
				continue
			var t := float(i) / steps
			var q := a.lerp(b, t)
			var s := float(starts[j]) + seg_len * t
			var hit: Dictionary = ray_at.call(q)
			if hit.is_empty():
				return {"stop": stop, "samples": samples}
			var h := float(hit.h)
			var hn: Vector3 = hit.n
			if hn.z < 0.5 or absf(h) > R * 0.45:
				return {"stop": stop, "samples": samples}
			if not is_nan(last_h) and (absf(h - last_h) > R * 0.10 or hn.dot(last_n) < 0.87):
				return {"stop": stop, "samples": samples}
			last_h = h
			last_n = hn
			stop = s
			samples.append([q, h, s, (b - a).normalized()])
	return {"stop": stop, "samples": samples}


static func _groove_samples(samples: Array, stop: float, R: float, scale: float) -> Array:
	var out := []
	for smp: Array in samples:
		var s := float(smp[2])
		if s > stop + 1e-6:
			break
		out.append([smp[0], smp[1], crack_w(s, stop, R) * scale, pow(maxf(1.0 - s / stop, 0.0), 0.6) * scale, smp[3]])
	return out


# ---------------------------------------------------------------------------------------------------------------------
# The bowl: rings that follow the broken outline at every angle, so each layer's torn edge is a real step in the mesh.
# Profile knots per angle (share of the outline radius, depth under the skin in R, layer): the tucked skirt, the fibrous
# under-layer's shelf and its step down, the muscle ledge and its slope, the torn step to the membrane, the membrane floor.
const MUSCLE_RINGS := 8
const FLOOR_RINGS := 12
const BOWL_RINGS := 6 + MUSCLE_RINGS + 1 + FLOOR_RINGS


static func _bowl(seat: Dictionary, mouth: Vector4, cells: float, T: float, D: float, size: float, skin: Dictionary,
		ray_at: Callable) -> Array:
	var R := mouth.x
	var sd := mouth.y
	var variant: Dictionary = seat.get("variant", {})
	var bundles_n := float(variant.get("fibres", 16))
	var curl := minf(float(variant.get("curl", 1.0)), 1.3)
	var sacs := _sac_specs(mouth, int(variant.get("sacs", 3)))
	var veins := _vein_specs(mouth, cells)
	var S := SEGMENTS
	var RC := BOWL_RINGS
	var total := S * RC + 1
	var pos := PackedVector3Array()
	var cols := PackedColorArray()
	var custom := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	pos.resize(total)
	cols.resize(total)
	custom.resize(total * 4)
	uv.resize(total)
	uv2.resize(total)
	# The skin field, read inline (this loop runs for every vertex).
	var G: int = skin.G
	var hs: PackedFloat32Array = skin.h
	var seat_on: PackedByteArray = skin.seated
	var half := float(skin.half)
	var inv_step := 1.0 / float(skin.step)
	var rho_k := PackedFloat32Array()
	var z_k := PackedFloat32Array()
	var layer_k := PackedInt32Array()
	rho_k.resize(RC)
	z_k.resize(RC)
	layer_k.resize(RC)
	var vi := 0
	for j in S:
		var a := -PI + (float(j) + 0.5) / S * TAU
		var ca := cos(a)
		var sa := sin(a)
		var C := outline_r(mouth, a, cells)
		var n1 := 0.5 + 0.3 * sin(a * 3.0 + sd * 1.7) + 0.2 * sin(a * 7.0 - sd * 2.3)
		var n2 := 0.5 + 0.3 * sin(a * 4.0 - sd * 0.9) + 0.2 * sin(a * 9.0 + sd * 1.3)
		var n3 := 0.5 + 0.3 * sin(a * 2.0 + sd * 2.9) + 0.2 * sin(a * 6.0 + sd * 0.4)
		var n4 := 0.5 + 0.3 * sin(a * 5.0 + sd * 3.3) + 0.2 * sin(a * 11.0 - sd * 1.1)
		var F := 0.05 + 0.035 * n2
		var rs := 0.935 - 0.035 * n1
		var rm := rs - 0.06 - 0.05 * n3
		var rf := 0.50 + 0.08 * n4
		var z_m := T + F + 0.035
		var z_f := maxf(D * 0.80, z_m + 0.08)
		var z_c := maxf(D, z_f + 0.09)
		# layer: 0 fibre, 1 muscle, 2 membrane
		var k := 0
		for knot in [[SKIRT, T + 0.11, 0], [1.03, T + 0.015, 0], [rs, T + 0.02, 0], [rs - 0.010, T + 0.02 + F * 0.55, 0],
				[rs - 0.018, T + 0.02 + F, 1], [rm, z_m, 1]]:
			rho_k[k] = knot[0]
			z_k[k] = knot[1]
			layer_k[k] = knot[2]
			k += 1
		for i in range(1, MUSCLE_RINGS + 1):
			var t := float(i) / MUSCLE_RINGS
			rho_k[k] = lerpf(rm, rf, t)
			z_k[k] = lerpf(z_m, z_f, pow(t, 0.85))
			layer_k[k] = 1
			k += 1
		rho_k[k] = rf - 0.012
		z_k[k] = z_f + 0.045
		layer_k[k] = 2
		k += 1
		for i in range(1, FLOOR_RINGS + 1):
			var t := float(i) / FLOOR_RINGS
			var rr := lerpf(rf - 0.012, 0.0, t)
			var u := rr / (rf - 0.012)
			rho_k[k] = rr
			z_k[k] = lerpf(z_f + 0.045, z_c, 1.0 - u * u)
			layer_k[k] = 2
			k += 1
		# Muscle bundles: torn ridges down the wall from the shell to the membrane. Uneven: each bundle swells or thins,
		# some are torn short, and they wander as they run down, so the wall never reads as a pleated mould.
		var swell := clampf(0.55 + 0.35 * sin(a * 2.0 + sd * 1.3) + 0.30 * sin(a * 5.0 - sd * 0.7) + 0.2 * sin(a * 11.0 + sd), 0.15, 1.3)
		var felt := 0.010 * sin(a * 23.0 + sd * 3.0) * sin(a * 7.0 - sd)
		for r in RC:
			var rho := rho_k[r]
			var z := z_k[r]
			var layer := layer_k[r]
			var crest := 0.0
			var qx := ca * C * rho
			var qy := sa * C * rho
			var vein := 0.0
			var sac := 0.0
			if layer == 1:
				var wander := 1.4 * sin(rho * 8.0 + a * 2.0 + sd) + 0.6 * sin(rho * 17.0 - a * 3.0)
				var bundle := pow(0.5 + 0.5 * cos(a * bundles_n + 0.8 * sin(a * 3.0 + sd) + sd + wander), 1.6)
				var torn := smoothstep(0.35, 0.65, 0.5 + 0.5 * sin(a * bundles_n * 0.5 + sd * 2.0 + rho * 5.0))
				var env := maxf(smoothstep(rm + 0.01, rm - 0.06, rho) * (1.0 - 0.6 * smoothstep(rf + 0.12, rf, rho)), 0.35)
				z -= 0.042 * curl * bundle * env * swell * lerpf(0.45, 1.0, torn)
				crest = bundle * lerpf(0.5, 1.0, torn)
			elif layer == 0 and rho < 1.0:
				# The fibrous under-layer is torn felt, not a smooth ring.
				z += felt
			elif layer == 2:
				var uq := Vector2(qx, qy) / R
				vein = _vein_at(veins, uq)
				sac = _sac_at(sacs, uq)
				z -= 0.028 * vein + 0.085 * sac
			# Skin height here (bilinear on the lowest-skin field) and whether a real sample stood near.
			var fx_ := clampf((qx + half) * inv_step, 0.0, G - 1.001)
			var fy := clampf((qy + half) * inv_step, 0.0, G - 1.001)
			var x0 := int(fx_)
			var y0 := int(fy)
			var tx := fx_ - x0
			var ty := fy - y0
			var i00 := y0 * G + x0
			var hz := lerpf(lerpf(hs[i00], hs[i00 + 1], tx), lerpf(hs[i00 + G], hs[i00 + G + 1], tx), ty)
			var cover := 1.0
			if rho > 1.0:
				var seen := lerpf(lerpf(seat_on[i00], seat_on[i00 + 1], tx), lerpf(seat_on[i00 + G], seat_on[i00 + G + 1], tx), ty)
				cover = 1.0 if seen >= 0.5 else 0.0
			pos[vi] = Vector3(qx, qy, hz - z * R)
			cols[vi] = Color(cover, 0.0, clampf(z / maxf(D, 0.05), 0.0, 1.0), 0.0)
			var c4 := vi * 4
			custom[c4] = 1.0 if layer == 0 else 0.0
			custom[c4 + 1] = 1.0 if layer == 1 else 0.0
			custom[c4 + 2] = 1.0 if layer == 2 else 0.0
			custom[c4 + 3] = crest
			uv[vi] = Vector2(qx / size + 0.5, qy / size + 0.5)
			uv2[vi] = Vector2(vein, sac)
			vi += 1
	# The tucked skirt never stands over the skin: check its outer ring against the hull itself.
	for j in S:
		var i := j * RC
		var hit: Dictionary = ray_at.call(Vector2(pos[i].x, pos[i].y))
		if hit.is_empty():
			cols[i].r = 0.0
		else:
			pos[i].z = minf(pos[i].z, float(hit.h) - (T + 0.11) * R)
	# Triangles: ring r of segment j is vertex j * RC + r; the innermost rings close on the centre.
	var idx := PackedInt32Array()
	idx.resize(S * (RC - 1) * 6 + S * 3)
	var ii := 0
	for j in S:
		var j2 := (j + 1) % S
		for r in RC - 1:
			var a0 := j * RC + r
			var b0 := j2 * RC + r
			idx[ii] = a0
			idx[ii + 1] = b0
			idx[ii + 2] = a0 + 1
			idx[ii + 3] = b0
			idx[ii + 4] = b0 + 1
			idx[ii + 5] = a0 + 1
			ii += 6
	var centre := total - 1
	var cz := 0.0
	for j in S:
		cz += pos[j * RC + RC - 1].z
	pos[centre] = Vector3(0.0, 0.0, cz / S)
	cols[centre] = Color(1.0, 0.0, 1.0, 0.0)
	custom[centre * 4 + 2] = 1.0
	uv[centre] = Vector2(0.5, 0.5)
	for j in S:
		idx[ii] = j * RC + RC - 1
		idx[ii + 1] = ((j + 1) % S) * RC + RC - 1
		idx[ii + 2] = centre
		ii += 3
	# Smooth normals from the mesh itself (no flat facets, no painted slope), wound clockwise (Godot's front face).
	var nor := PackedVector3Array()
	nor.resize(total)
	for t in range(0, idx.size(), 3):
		var p0 := pos[idx[t]]
		var fn := (pos[idx[t + 1]] - p0).cross(pos[idx[t + 2]] - p0)
		if fn.z < 0.0:
			fn = -fn
		nor[idx[t]] += fn
		nor[idx[t + 1]] += fn
		nor[idx[t + 2]] += fn
	var tan := PackedFloat32Array()
	tan.resize(total * 4)
	for i in total:
		var nn := nor[i].normalized() if nor[i].length_squared() > 1e-20 else Vector3.BACK
		nor[i] = nn
		var tt := (Vector3.RIGHT - nn * nn.x).normalized()
		tan[i * 4] = tt.x
		tan[i * 4 + 1] = tt.y
		tan[i * 4 + 2] = tt.z
		tan[i * 4 + 3] = 1.0
	idx = orient(pos, nor, idx)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nor
	arrays[Mesh.ARRAY_TANGENT] = tan
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


static func _sac_specs(mouth: Vector4, count: int) -> Array:
	var out := []
	var sd := mouth.y
	for k in count:
		var h := sh(float(k) * 1.91 + sd * 0.83)
		var a := sd * 1.7 + float(k) * 2.39996 + h
		var rr := lerpf(0.12, 0.40, sh(float(k) * 3.3 + sd * 0.29))
		out.append([Vector2(cos(a), sin(a)) * rr, lerpf(0.06, 0.11, sh(float(k) * 5.9 + sd * 1.21))])
	return out


static func _sac_at(specs: Array, u: Vector2) -> float:
	var s := 0.0
	for sp: Array in specs:
		var d := u.distance_to(sp[0]) / float(sp[1])
		s = maxf(s, sqrt(maxf(1.0 - d * d, 0.0)))
	return s


# Veins: a few vessels running in from the torn muscle edge across the membrane, each with a fork.
static func _vein_specs(mouth: Vector4, cells: float) -> Array:
	var out := []
	var sd := mouth.y
	var count := 3 + int(sh(sd * 2.7) * 3.0)
	for k in count:
		var a := sd * 0.9 + (float(k) + sh(float(k) * 1.3 + sd)) / count * TAU
		var p0 := Vector2(cos(a), sin(a)) * 0.58
		var bend := (sh(float(k) * 2.2 + sd * 1.4) - 0.5) * 1.4
		var p1 := Vector2(cos(a + bend * 0.5), sin(a + bend * 0.5)) * 0.32
		var p2 := Vector2(cos(a + bend), sin(a + bend)) * (0.06 + 0.10 * sh(float(k) * 4.1 + sd))
		var fork := p1 + Vector2(cos(a + bend + 1.1), sin(a + bend + 1.1)) * 0.16
		for v in [[p0, p1, 0.024], [p1, p2, 0.018], [p1, fork, 0.013]]:
			var m: Vector2 = (v[0] + v[1]) * 0.5
			var reach: float = (v[0] as Vector2).distance_to(v[1]) * 0.5 + float(v[2])
			out.append([v[0], v[1], v[2], m, reach * reach])
	return out


static func _vein_at(specs: Array, u: Vector2) -> float:
	var v := 0.0
	for sp: Array in specs:
		if u.distance_squared_to(sp[3]) > float(sp[4]):
			continue
		var a: Vector2 = sp[0]
		var b: Vector2 = sp[1]
		var e := b - a
		var t := clampf((u - a).dot(e) / maxf(e.length_squared(), 1e-10), 0.0, 1.0)
		var d := u.distance_to(a + e * t)
		v = maxf(v, 1.0 - smoothstep(float(sp[2]) * 0.35, float(sp[2]), d))
	return v


# Godot draws clockwise faces as front faces. The material draws both sides but flips the normal on a back face, so
# every triangle must wind clockwise seen from the side its normal faces. Returns the reordered indices.
static func orient(pos: PackedVector3Array, nor: PackedVector3Array, idx: PackedInt32Array) -> PackedInt32Array:
	for t in range(0, idx.size(), 3):
		var fn := (pos[idx[t + 1]] - pos[idx[t]]).cross(pos[idx[t + 2]] - pos[idx[t]])
		if fn.dot(nor[idx[t]] + nor[idx[t + 1]] + nor[idx[t + 2]]) > 0.0:
			var keep := idx[t + 1]
			idx[t + 1] = idx[t + 2]
			idx[t + 2] = keep
	return idx


# ---------------------------------------------------------------------------------------------------------------------
# A flat-shaded triangle list for the shell surface and the strands.
class _Strip:
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var cols := PackedColorArray()
	var custom := PackedFloat32Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()

	func vert(p: Vector3, nn: Vector3, kind: float, lam: float, rnd: float, plane: Vector2, extra := 0.0) -> int:
		pos.append(p)
		nor.append(nn)
		cols.append(Color(1.0, kind, lam, rnd))
		custom.append_array([extra, 0.0, 0.0, 0.0])
		uv2.append(plane)
		return pos.size() - 1

	# A flat quad (a, b, c, d in order round it), facing toward `toward` where that is given.
	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, kind: float, lams: Vector4, rnd: float, R: float,
			toward := Vector3.ZERO) -> void:
		var fn := (c - a).cross(d - b)
		fn = fn.normalized() if fn.length_squared() > 1e-24 else Vector3.BACK
		if toward != Vector3.ZERO and fn.dot(toward) < 0.0:
			fn = -fn
		var i0 := vert(a, fn, kind, lams.x, rnd, Vector2(a.x, a.y) / R)
		var i1 := vert(b, fn, kind, lams.y, rnd, Vector2(b.x, b.y) / R)
		var i2 := vert(c, fn, kind, lams.z, rnd, Vector2(c.x, c.y) / R)
		var i3 := vert(d, fn, kind, lams.w, rnd, Vector2(d.x, d.y) / R)
		_tri(i0, i1, i2, fn)
		_tri(i0, i2, i3, fn)

	func _tri(i0: int, i1: int, i2: int, fn: Vector3) -> void:
		if (pos[i1] - pos[i0]).cross(pos[i2] - pos[i0]).dot(fn) >= 0.0:
			idx.append_array([i0, i1, i2])
		else:
			idx.append_array([i0, i2, i1])

	func tri(i0: int, i1: int, i2: int) -> void:
		_tri(i0, i1, i2, nor[i0])

	func arrays(size: float) -> Array:
		# Clockwise seen from the side the normal faces (Godot's front face), as orient() below.
		for t in range(0, idx.size(), 3):
			var fn := (pos[idx[t + 1]] - pos[idx[t]]).cross(pos[idx[t + 2]] - pos[idx[t]])
			if fn.dot(nor[idx[t]] + nor[idx[t + 1]] + nor[idx[t + 2]]) > 0.0:
				var keep := idx[t + 1]
				idx[t + 1] = idx[t + 2]
				idx[t + 2] = keep
		var uv := PackedVector2Array()
		var tan := PackedFloat32Array()
		for i in pos.size():
			uv.append(Vector2(pos[i].x / size + 0.5, pos[i].y / size + 0.5))
			var nn := nor[i]
			var tt := (Vector3.RIGHT - nn * nn.x)
			tt = tt.normalized() if tt.length_squared() > 1e-8 else Vector3.UP
			tan.append_array([tt.x, tt.y, tt.z, 1.0])
		var out := []
		out.resize(Mesh.ARRAY_MAX)
		out[Mesh.ARRAY_VERTEX] = pos
		out[Mesh.ARRAY_NORMAL] = nor
		out[Mesh.ARRAY_TANGENT] = tan
		out[Mesh.ARRAY_COLOR] = cols
		out[Mesh.ARRAY_TEX_UV] = uv
		out[Mesh.ARRAY_TEX_UV2] = uv2
		out[Mesh.ARRAY_CUSTOM0] = custom
		out[Mesh.ARRAY_INDEX] = idx
		return out


# Shell kinds read by the wound material (COLOR.g): the plate's broken cross-section and the top of a pried shard.
const KIND_SECTION := 0.25
const KIND_SHARD := 0.45
const KIND_GROOVE := 0.30
const KIND_STRAND := 1.0


# The plate's own thickness along the broken outline: a stepped fracture. The outer lamina broke back to the outline the
# skin is cut on; the inner lamina stands out under it as a ledge of its own width per broken plate, then the plate ends
# in the fibrous layer below. Flat-shaded facets, like broken horn.
static func _plate_edge(shell: _Strip, mouth: Vector4, cells: float, T: float, skin: Dictionary, ray_at: Callable) -> void:
	var R := mouth.x
	var sd := mouth.y
	const SUB := 3
	var ring := []
	var nc := int(cells)
	for c in nc:
		var p0 := corner(mouth, float(c), cells)
		var p1 := corner(mouth, float(c + 1), cells)
		var j1 := sh(float(c) * 2.3 + sd * 0.9)
		var u1 := 0.30 + 0.25 * sh(float(c) * 4.7 + sd * 1.3)
		for s in SUB:
			var q := p0.lerp(p1, float(s) / SUB)
			var hit: Dictionary = ray_at.call(q)
			var hz := float(hit.h) if not hit.is_empty() else _skin_h(skin, q)
			ring.append([q, hz, j1, u1, float(c)])
	var m := ring.size()
	var profile := func(e: Array) -> Array:
		var q: Vector2 = e[0]
		var inward := -q.normalized()
		var hz := float(e[1])
		# Some plates broke clean through; on others the inner lamina stands out under the broken top as a ledge.
		var ledge := (0.004 + 0.075 * smoothstep(0.35, 1.0, float(e[2]))) * R
		var u1 := float(e[3])
		return [Vector3(q.x, q.y, hz + LIFT * R),
			_v3(q + inward * 0.006 * R, hz - T * u1 * R),
			_v3(q + inward * (0.006 * R + ledge), hz - (T * u1 + 0.006) * R),
			_v3(q + inward * (0.012 * R + ledge), hz - T * R),
			_v3(q + inward * (0.022 * R + ledge), hz - (T + 0.03) * R)]
	var lams := [0.0, 0.5, 0.55, 1.0, 1.0]
	for i in m:
		var e0: Array = ring[i]
		var e1: Array = ring[(i + 1) % m]
		var a: Array = profile.call(e0)
		var b: Array = profile.call(e1)
		var mid := (e0[0] as Vector2 + e1[0] as Vector2) * 0.5
		var toward := Vector3(-mid.x, -mid.y, R * 0.6)
		var rnd := sh(float(e0[4]) * 1.7 + sd)
		for r in 4:
			# The ledge (r == 1 -> 2) faces up; the faces above and below it face into the hole.
			shell.quad(a[r], b[r], b[r + 1], a[r + 1], KIND_SECTION,
				Vector4(lams[r], lams[r], lams[r + 1], lams[r + 1]), rnd, R, toward if r != 1 else Vector3(0, 0, 1))


static func _v3(q: Vector2, z: float) -> Vector3:
	return Vector3(q.x, q.y, z)


# A few shards of shell at the biggest bites in the outline: some pried up out of the hole, hinged under the lip, some
# broken in and sunk onto the muscle. Their tops carry the hull's own paint; their sides the plate's cross-section.
static func _shards(shell: _Strip, mouth: Vector4, cells: float, T: float, variant: Dictionary, skin: Dictionary) -> void:
	var R := mouth.x
	var sd := mouth.y
	var nc := int(cells)
	var bites := []
	for c in nc:
		bites.append([chip_amount(sh(float(c) * 1.37 + sd * 2.11)), c])
	bites.sort_custom(func(x, y): return x[0] > y[0])
	var want := int(variant.get("shards", 3))
	var used := {}
	var made := 0
	for b: Array in bites:
		if made >= want:
			break
		var c := int(b[1])
		if used.has(c) or used.has((c + 1) % nc) or used.has((c + nc - 1) % nc):
			continue
		used[c] = true
		var a := -PI + (float(c) + 0.5) / cells * TAU
		var C := outline_r(mouth, a, cells)
		var radial := Vector2(cos(a), sin(a))
		var along := Vector2(-radial.y, radial.x)
		var hs := sh(float(c) * 6.1 + sd * 0.53)
		var lifted := made % 2 == 0
		var half_t := R * lerpf(0.07, 0.12, hs)
		var half_r := R * lerpf(0.05, 0.08, sh(float(c) * 2.9 + sd))
		var centre := radial * (C - half_r - R * (0.02 if lifted else 0.09))
		var hinge := centre + radial * half_r
		var hz := _skin_h(skin, hinge)
		var thick := T * 0.75 * R
		# Pried up: hinged under the lip, inner edge raised past the skin. Sunk: broken in, inner edge down on the muscle.
		var tilt := deg_to_rad(lerpf(16.0, 28.0, hs)) if lifted else -deg_to_rad(lerpf(22.0, 38.0, hs))
		var base_z := hz - T * 0.55 * R if lifted else hz - (T + 0.07) * R
		var outline := []
		for k in 5:
			var ang := float(k) / 5.0 * TAU + (sh(float(k) * 3.7 + float(c) + sd) - 0.5) * 0.7
			var rad := lerpf(0.65, 1.0, sh(float(k) * 5.3 + float(c) * 1.9 + sd))
			outline.append(centre + along * cos(ang) * half_t * rad + radial * sin(ang) * half_r * rad)
		var top := []
		var bot := []
		var up := Vector3(-radial.x * sin(tilt), -radial.y * sin(tilt), cos(tilt)).normalized()
		for p: Vector2 in outline:
			var back := (hinge - p).dot(radial)
			var z := base_z + back * tan(tilt)
			top.append(Vector3(p.x, p.y, z))
			bot.append(Vector3(p.x, p.y, z) - up * thick)
		var rnd := sh(float(c) * 7.3 + sd)
		var fan := []
		for p: Vector3 in top:
			fan.append(shell.vert(p, up, KIND_SHARD, 0.0, rnd, Vector2(p.x, p.y) / R))
		for k in range(1, 4):
			shell.tri(fan[0], fan[k], fan[k + 1])
		var fan2 := []
		for p: Vector3 in bot:
			fan2.append(shell.vert(p, -up, KIND_SECTION, 1.0, rnd, Vector2(p.x, p.y) / R))
		for k in range(1, 4):
			shell.tri(fan2[0], fan2[k], fan2[k + 1])
		var mid := Vector3(centre.x, centre.y, base_z)
		for k in 5:
			var k2 := (k + 1) % 5
			var side_mid: Vector3 = ((top[k] as Vector3) + (top[k2] as Vector3)) * 0.5
			shell.quad(top[k], top[k2], bot[k2], bot[k], KIND_SECTION, Vector4(0.0, 0.0, 1.0, 1.0), rnd, R, side_mid - mid)
		made += 1


# The V groove under a crack in the skin: two walls of the plate's cross-section meeting below the split, closing to a
# hairline at the tip. Its lips tuck just under the skin past the split, so only the split shows it.
static func _groove(shell: _Strip, samples: Array, T: float, R: float) -> void:
	for i in samples.size() - 1:
		var s0: Array = samples[i]
		var s1: Array = samples[i + 1]
		var walls := []
		for smp: Array in [s0, s1]:
			var q: Vector2 = smp[0]
			var dir: Vector2 = smp[4]
			var side := Vector2(-dir.y, dir.x)
			var hz := float(smp[1])
			var w := float(smp[2]) * 1.35
			var depth := (T * 0.9 * float(smp[3]) + 0.006) * R
			walls.append([_v3(q + side * w, hz - 0.003 * R), _v3(q, hz - depth), _v3(q - side * w, hz - 0.003 * R)])
		var a: Array = walls[0]
		var b: Array = walls[1]
		var rnd := sh(float(i) * 0.7)
		shell.quad(a[0], b[0], b[1], a[1], KIND_GROOVE, Vector4(0.0, 0.0, 1.0, 1.0), rnd, R, Vector3(0, 0, 1))
		shell.quad(a[1], b[1], b[2], a[2], KIND_GROOVE, Vector4(1.0, 1.0, 0.0, 0.0), rnd, R, Vector3(0, 0, 1))


# ---------------------------------------------------------------------------------------------------------------------
# Torn sinew. Each spec is [angle, span, sag, thickness, snapped, phase] (scorch.gd wound_variant). An intact strand roots
# in the muscle wall on both sides and sags into the bowl like wet tissue (thick, flared roots, a thin wet middle, never a
# straight rod); a snapped one hangs from one root and tapers to a frayed end. A thinner companion strand runs beside some.
static func _strands(sinew: _Strip, mouth: Vector4, cells: float, T: float, D: float, specs: Array, skin: Dictionary) -> void:
	var R := mouth.x
	var k := 0
	for spec: Array in specs:
		var a := float(spec[0])
		var snapped := bool(spec[4])
		var phase := float(spec[5])
		var b := a + PI + float(spec[1])
		var root := func(ang: float) -> Vector3:
			var C := outline_r(mouth, ang, cells)
			var q := Vector2(cos(ang), sin(ang)) * C * 0.84
			# Rooted in the muscle wall, a little under its surface so it grows out of the tissue.
			return Vector3(q.x, q.y, _skin_h(skin, q) - (T + 0.16) * R)
		var p0: Vector3 = root.call(a)
		var p1: Vector3 = root.call(b)
		var thick := R * float(spec[3]) * 1.1
		# It sags into the bowl but stays clear of the membrane floor (run 6's could sink out of sight).
		var room := maxf(D * 0.72 - (T + 0.16) - 0.05, 0.06)
		var sag := R * minf(0.10 + float(spec[2]) * 0.9, room)
		var bow := R * (0.10 + 0.10 * sh(phase * 7.0 + k)) * (1.0 if sh(phase * 3.0) > 0.5 else -1.0)
		if snapped:
			var reach := p0.lerp(p1, 0.45)
			p1 = Vector3(reach.x, reach.y, reach.z - sag * 0.9)
		_tube(sinew, p0, p1, thick, sag if not snapped else sag * 0.25, bow, snapped, phase, R, D)
		if sh(phase * 11.0 + k * 1.3) > 0.45 and not snapped:
			var off := Vector3(-(p1 - p0).y, (p1 - p0).x, 0.0).normalized() * thick * 2.6
			_tube(sinew, p0 + off, p1 + off * 0.6, thick * 0.38, sag * 1.08, -bow * 0.7, false, phase + 0.37, R, D)
		k += 1


static func _tube(sinew: _Strip, p0: Vector3, p1: Vector3, thick: float, sag: float, bow: float, snapped: bool,
		phase: float, R: float, D: float) -> void:
	const SEG := 20
	const RING := 8
	var span := p1 - p0
	var side := Vector3(-span.y, span.x, 0.0)
	side = side.normalized() if side.length_squared() > 1e-12 else Vector3.RIGHT
	var pts := []
	for i in SEG + 1:
		var t := float(i) / SEG
		var droop := 4.0 * t * (1.0 - t) if not snapped else t * t
		var p := p0.lerp(p1, t) + Vector3(0.0, 0.0, -sag * droop) + side * bow * sin(PI * t) * (1.0 if not snapped else t)
		# A sinew is never ruled: a slow kink along it.
		p += side * R * 0.012 * sin(t * 9.0 + phase * 6.2) + Vector3(0, 0, R * 0.008 * sin(t * 7.0 + phase * 4.0))
		pts.append(p)
	var base := sinew.pos.size()
	for i in SEG + 1:
		var t := float(i) / SEG
		var along: Vector3 = ((pts[mini(i + 1, SEG)] as Vector3) - (pts[maxi(i - 1, 0)] as Vector3)).normalized()
		var ref := Vector3.BACK if absf(along.z) < 0.9 else Vector3.RIGHT
		var e1 := along.cross(ref).normalized()
		var e2 := along.cross(e1)
		# Flared roots, a thin wet middle, uneven along its length; a snapped end frays to a point.
		var w := thick * (0.42 + 0.58 * pow(absf(2.0 * t - 1.0), 1.6)) if not snapped else thick * (1.0 - 0.85 * pow(t, 0.8))
		w *= 1.0 + 0.6 * (1.0 - smoothstep(0.0, 0.10, t)) + (0.6 * smoothstep(0.90, 1.0, t) if not snapped else 0.0)
		w *= 0.85 + 0.15 * sin(t * 13.0 + phase * 9.0)
		var depth := clampf(-(pts[i] as Vector3).z / maxf(D * R, 1e-4), 0.0, 1.0)
		var slack := (1.0 - absf(2.0 * t - 1.0)) if not snapped else t
		for j in RING:
			var ang := TAU * j / RING + t * 1.3
			var off := e1 * cos(ang) * 1.0 + e2 * sin(ang) * 0.82
			var p: Vector3 = pts[i] + off * w
			sinew.pos.append(p)
			sinew.nor.append(off.normalized())
			sinew.cols.append(Color(1.0, KIND_STRAND, depth, phase))
			sinew.custom.append_array([slack, t, 0.0, 0.0])
			sinew.uv2.append(Vector2(t, float(j) / RING))
	for i in SEG:
		for j in RING:
			var a0 := base + i * RING + j
			var a1 := base + i * RING + (j + 1) % RING
			sinew.idx.append_array([a0, a0 + RING, a1, a1, a0 + RING, a1 + RING])
