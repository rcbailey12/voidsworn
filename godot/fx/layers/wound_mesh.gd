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


# Issue 3019 run 8 (Neon look r7): the broken outline keeps run 5's compact, curved, lobed mouth. Run 7 cut it into 13 to
# 18 straight chords and pushed chipped corners out by up to 0.2 R, so it read as a boot, a kite or a diamond and grew past
# run 5's footprint. Now the shell only breaks inward from run 5's curve: small seeded bites between sharp teeth (two
# per plate) and a fine jag, so the lip is broken but the mouth is run 5's shape and never bigger.
static func bite(mouth: Vector4, a: float, cells: float) -> float:
	var nc := cells * 2.0
	var u := fposmod(a + PI, TAU) / TAU * nc
	var c := floorf(u)
	var f := u - c
	var d := sh(fposmod(c, nc) * 1.37 + mouth.y * 2.11)
	return 0.06 * d * d * (1.0 - absf(2.0 * f - 1.0)) + 0.008 * (0.5 + 0.5 * sin(a * 29.0 + mouth.z * 3.0))


# How deep plate bite c is (0 to 1): the shards are pried from the deepest ones.
static func bite_depth(mouth: Vector4, c: int) -> float:
	return sh(float(c) * 1.37 + mouth.y * 2.11)


# Radius of the broken outline along angle a: run 5's curve less the bites.
static func outline_r(mouth: Vector4, a: float, cells: float) -> float:
	return mouth.x * (mouth_f(mouth, a) - 0.035 - bite(mouth, a, cells))


# Signed distance to the broken outline (radial), negative inside the hole (fx_hull.gd fx_armour).
static func outline_edge(mouth: Vector4, q: Vector2, cells: float) -> float:
	var a := atan2(q.y, q.x) if q.length_squared() > 1e-10 else 0.0
	return q.length() - outline_r(mouth, a, cells)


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
	var others: Array = seat.get("others", [])
	_plate_edge(shell, mouth, cells, T, skin, ray_at, others)
	_shards(shell, mouth, cells, T, variant, skin, others, ray_at)
	for g: Array in cracks.grooves:
		_groove(shell, g, T, R, others)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shell.arrays(size), [], {}, fmt)
	var sinew := _Strip.new()
	_strands(sinew, mouth, cells, T, D, variant.get("strands", []), skin, others)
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
	var total := S * RC
	var others: Array = seat.get("others", [])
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
		# Run 8 (Neon look r7: "a bright, shallow, matte clay apron"): run 5's deep recessed cavity. A narrow fibre shelf
		# right under the broken shell, then the muscle wall drops fast (steep near the top, easing into the floor), and
		# the membrane floor lies deep and nearly flat. Depths stay inside the skin cut's floor (scorch.gd floor_depth).
		var F := 0.04 + 0.03 * n2
		var rs := 0.975 - 0.02 * n1
		var rm := rs - 0.03 - 0.03 * n3
		var rf := 0.56 + 0.08 * n4
		var z_m := T + F + 0.03
		var z_f := maxf(D * 0.92, z_m + 0.15)
		var z_c := maxf(D * 1.10, z_f + 0.06)
		# layer: 0 fibre, 1 muscle, 2 membrane
		var k := 0
		for knot in [[SKIRT, T + 0.11, 0], [1.03, T + 0.015, 0], [rs, T + 0.02, 0], [rs - 0.008, T + 0.02 + F * 0.55, 0],
				[rs - 0.014, T + 0.02 + F, 1], [rm, z_m, 1]]:
			rho_k[k] = knot[0]
			z_k[k] = knot[1]
			layer_k[k] = knot[2]
			k += 1
		for i in range(1, MUSCLE_RINGS + 1):
			var t := float(i) / MUSCLE_RINGS
			rho_k[k] = lerpf(rm, rf, t)
			z_k[k] = lerpf(z_m, z_f, pow(t, 0.6))
			layer_k[k] = 1
			k += 1
		rho_k[k] = rf - 0.012
		z_k[k] = z_f + 0.03
		layer_k[k] = 2
		k += 1
		# The floor closes on a small inner ring, not one centre vertex (run 7's 128-triangle fan pinched a star hub).
		for i in range(1, FLOOR_RINGS + 1):
			var t := float(i) / FLOOR_RINGS
			var rr := lerpf(rf - 0.012, 0.05, t)
			var u := rr / (rf - 0.012)
			rho_k[k] = rr
			z_k[k] = lerpf(z_f + 0.03, z_c, 1.0 - u * u)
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
				# Run 8: deeper torn bundles, so the wall casts real troughs and crests (r7's 0.042 R read as smooth clay).
				z -= 0.07 * curl * bundle * env * swell * lerpf(0.40, 1.0, torn)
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
			# Run 8 (Neon look r7: the bowl hung past the hull's silhouette on B16_23 wound3): the rim and the upper wall are
			# drawn only where a real ray found the skin, not only the tucked skirt. The deep middle always stays, so the hole
			# is never left open onto the hull's inside.
			if rho > 0.6:
				var seen := lerpf(lerpf(seat_on[i00], seat_on[i00 + 1], tx), lerpf(seat_on[i00 + G], seat_on[i00 + G + 1], tx), ty)
				cover = 1.0 if seen >= 0.5 else 0.0
			# Two heavy wounds that overlap are one cavity: this bowl gives way inside an older wound's mouth.
			if _in_others(others, Vector2(qx, qy)):
				cover = 0.0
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
	# Triangles: ring r of segment j is vertex j * RC + r; the innermost ring is closed by a zigzag across it.
	var idx := PackedInt32Array()
	idx.resize(S * (RC - 1) * 6 + (S - 2) * 3)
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
	var lo := 0
	var hi := S - 1
	var flip := false
	while hi - lo > 1:
		if flip:
			idx[ii] = lo * RC + RC - 1
			idx[ii + 1] = (hi - 1) * RC + RC - 1
			idx[ii + 2] = hi * RC + RC - 1
			hi -= 1
		else:
			idx[ii] = lo * RC + RC - 1
			idx[ii + 1] = (lo + 1) * RC + RC - 1
			idx[ii + 2] = hi * RC + RC - 1
			lo += 1
		flip = not flip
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


# Older heavy wounds on the same hull, in this wound's seat frame: [centre, radius] (scorch.gd _fit_pocket).
static func _in_others(others: Array, q: Vector2) -> bool:
	for o: Array in others:
		if q.distance_to(o[0]) < float(o[1]):
			return true
	return false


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
		# Run 8: wider, softer vessels (r7's 0.013 to 0.024 R ridges aliased into 1 px sparkles).
		for v in [[p0, p1, 0.040], [p1, p2, 0.030], [p1, fork, 0.024]]:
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
		v = maxf(v, 1.0 - smoothstep(0.0, float(sp[2]), d))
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
const KIND_CAP := 0.50   # run 8: the hull's own paint just under the skin cut, so the cut's pixel steps show hull
const KIND_GROOVE := 0.30
const KIND_STRAND := 1.0


# The plate's own thickness along the broken outline. Run 8 (Neon look r7: "double black stair-step seam", "no thickness
# on the side away from the camera"): the skin is cut on the outline, and right under that cut a band of the hull's own
# paint runs a little way out beneath the skin, so the cut's pixel steps show the hull, not a black gap. From the outline
# the broken top bevels down and in (a chamfer that faces up and in, so the plate's thickness reads from every side, the
# far side included), then the fracture face drops, the inner lamina stands out as a ledge on some plates, and the
# plate ends where the bowl's fibre shelf begins. Where a rib was cut away above the bowl, the fracture face runs all the
# way down to the bowl, so the bowl never shows past a lip-less edge. Built only where a ray found the skin.
const EDGE_SAMPLES := 112


static func _plate_edge(shell: _Strip, mouth: Vector4, cells: float, T: float, skin: Dictionary, ray_at: Callable,
		others: Array) -> void:
	var R := mouth.x
	var sd := mouth.y
	var ring := []
	for i in EDGE_SAMPLES:
		var a := -PI + (float(i) + 0.5) / EDGE_SAMPLES * TAU
		var q := Vector2(cos(a), sin(a)) * outline_r(mouth, a, cells)
		var hit: Dictionary = ray_at.call(q)
		var plate := floorf(fposmod(a + PI, TAU) / TAU * cells * 2.0)
		ring.append([q, float(hit.h) if not hit.is_empty() else NAN, _skin_h(skin, q * 0.97), plate,
			_in_others(others, q)])
	var profile := func(e: Array) -> Array:
		var q: Vector2 = e[0]
		var inward := -q.normalized()
		var hz := float(e[1])
		var low := float(e[2])
		var c := float(e[3])
		var j1 := sh(c * 2.3 + sd * 0.9)
		var u1 := 0.30 + 0.25 * sh(c * 4.7 + sd * 1.3)
		var bev := (0.022 + 0.035 * sh(c * 3.9 + sd * 0.4)) * R
		var ledge := (0.004 + 0.06 * smoothstep(0.35, 1.0, j1)) * R
		var foot := minf(hz - (T + 0.03) * R, low - (T + 0.02) * R)
		return [_v3(q - inward * 0.035 * R, hz - 0.006 * R),
			_v3(q, hz - 0.001 * R),
			_v3(q + inward * bev, hz - T * 0.35 * R),
			_v3(q + inward * (bev + 0.004 * R), hz - T * u1 * R),
			_v3(q + inward * (bev + 0.004 * R + ledge), hz - (T * u1 + 0.006) * R),
			_v3(q + inward * (bev + 0.010 * R + ledge), hz - T * R),
			_v3(q + inward * (bev + 0.020 * R + ledge), foot)]
	# Per face: kind, lamina at its two rows, and which way it faces (0 up, 1 into the hole).
	var faces := [[KIND_CAP, 0.0, 0.0, 0], [KIND_SECTION, 0.0, 0.30, 0], [KIND_SECTION, 0.30, 0.50, 1],
		[KIND_SECTION, 0.50, 0.55, 0], [KIND_SECTION, 0.55, 1.0, 1], [KIND_SECTION, 1.0, 1.0, 1]]
	var m := ring.size()
	for i in m:
		var e0: Array = ring[i]
		var e1: Array = ring[(i + 1) % m]
		if is_nan(float(e0[1])) or is_nan(float(e1[1])) or bool(e0[4]) or bool(e1[4]):
			continue
		var a: Array = profile.call(e0)
		var b: Array = profile.call(e1)
		var mid := (e0[0] as Vector2 + e1[0] as Vector2) * 0.5
		var into := Vector3(-mid.x, -mid.y, R * 0.6)
		var rnd := sh(float(e0[3]) * 1.7 + sd)
		for r in faces.size():
			var f: Array = faces[r]
			var toward := Vector3(0, 0, 1) if int(f[3]) == 0 else into
			shell.quad(a[r], b[r], b[r + 1], a[r + 1], float(f[0]), Vector4(f[1], f[1], f[2], f[2]), rnd, R, toward)


static func _v3(q: Vector2, z: float) -> Vector3:
	return Vector3(q.x, q.y, z)


# A few shards of shell at the deepest bites in the outline. Run 8 (Neon look r7: "too small and flat to read"): bigger
# pieces whose tops follow the hull's own ribbed surface (sampled from the skin under them, so ribs and swells carry on
# across the shard) and carry the hull's own paint. Pried ones are hinged on the lip and stand proud of the skin, inner
# edge up; sunk ones broke in and rest on the fibre shelf. Every shard shows its plate thickness on all sides.
# Run 9 (Neon look r8: one shard floated free below B16_23 wound 3; the rest read as flat grey or beige pebbles and a
# stuck-on tab): a shard is made only where the skin was really found under every point of it, on a plate that does not
# fall away under it, so it always sits on the hull. Its top takes the hull's own normal at each point (tilted with the
# piece), so the ribs and swells light across it as they do on the plate it broke from; pried ones lift only a little.
static func _shards(shell: _Strip, mouth: Vector4, cells: float, T: float, variant: Dictionary, skin: Dictionary,
		others: Array, ray_at: Callable) -> void:
	var R := mouth.x
	var sd := mouth.y
	var nc := int(cells * 2.0)
	var bites := []
	for c in nc:
		bites.append([bite_depth(mouth, c), c])
	bites.sort_custom(func(x, y): return x[0] > y[0])
	var want := int(variant.get("shards", 3))
	var used := {}
	var made := 0
	for bb: Array in bites:
		if made >= want:
			break
		var c := int(bb[1])
		var clash := false
		for k in range(-2, 3):
			clash = clash or used.has((c + k + nc) % nc)
		if clash:
			continue
		var a := -PI + (float(c) + 0.5) / float(nc) * TAU
		var C := outline_r(mouth, a, cells)
		var radial := Vector2(cos(a), sin(a))
		if _in_others(others, radial * C):
			continue
		var along := Vector2(-radial.y, radial.x)
		var hs := sh(float(c) * 6.1 + sd * 0.53)
		var lifted := made % 2 == 0
		var half_t := R * lerpf(0.12, 0.19, hs)
		var half_r := R * lerpf(0.08, 0.12, sh(float(c) * 2.9 + sd))
		var centre := radial * (C - half_r * (1.05 if lifted else 1.6) - R * (0.0 if lifted else 0.03))
		var hinge := centre + radial * half_r
		var thick := T * 0.85 * R
		var tilt := deg_to_rad(lerpf(8.0, 15.0, hs)) if lifted else -deg_to_rad(lerpf(16.0, 26.0, hs))
		var drop := 0.0 if lifted else (T + 0.05) * R
		var rnd := sh(float(c) * 7.3 + sd)
		# A broken outline for the piece: a jagged polygon round a small grid, so its top bends with the hull.
		var rim := []
		for k in 7:
			var ang := float(k) / 7.0 * TAU + (sh(float(k) * 3.7 + float(c) + sd) - 0.5) * 0.5
			var rad := lerpf(0.72, 1.0, sh(float(k) * 5.3 + float(c) * 1.9 + sd))
			rim.append(Vector2(cos(ang) * half_t * rad, sin(ang) * half_r * rad))
		# Seat it: every point of the piece (and the hinge) must stand over skin a ray really found, facing out, and the
		# skin under it must not drop or rise away from the hinge (a curve falling off the silhouette, a rib edge).
		var pts: Array = [Vector2.ZERO]
		for p: Vector2 in rim:
			pts.append(p * 0.5)
			pts.append(p)
		var normals := {}
		var seated := true
		var h_hinge := _skin_h(skin, hinge)
		if _skin_seated(skin, hinge) < 0.999:
			seated = false
		for p: Vector2 in pts:
			if not seated:
				break
			var w: Vector2 = centre + along * p.x + radial * p.y
			var hit: Dictionary = ray_at.call(w)
			if hit.is_empty() or _skin_seated(skin, w) < 0.999 or (hit.n as Vector3).z < 0.55 \
					or absf(float(hit.h) - h_hinge) > R * 0.12:
				seated = false
				break
			normals[p] = hit.n
		if not seated:
			continue
		used[c] = true
		var place := func(p: Vector2) -> Vector3:
			var w: Vector2 = centre + along * p.x + radial * p.y
			var back := (hinge - w).dot(radial)
			return Vector3(w.x, w.y, _skin_h(skin, w) - drop + back * tan(tilt))
		var turn := Basis(Vector3(along.x, along.y, 0.0), -tilt)
		var up := Vector3(-radial.x * sin(tilt), -radial.y * sin(tilt), cos(tilt)).normalized()
		var n_at := func(p: Vector2) -> Vector3:
			return (turn * (normals.get(p, Vector3.BACK) as Vector3)).normalized()
		# Top: a fan from the centre over the jagged rim, subdivided once so it follows the hull's curve; each point takes
		# the hull's own normal there, so the plate's ribs and swells shade across the piece.
		var ctop: Vector3 = place.call(Vector2.ZERO)
		var ci := shell.vert(ctop, n_at.call(Vector2.ZERO), KIND_SHARD, 0.0, rnd, Vector2(ctop.x, ctop.y) / R)
		var mids := []
		var tops := []
		for p: Vector2 in rim:
			var mp: Vector3 = place.call(p * 0.5)
			var tp: Vector3 = place.call(p)
			mids.append(shell.vert(mp, n_at.call(p * 0.5), KIND_SHARD, 0.0, rnd, Vector2(mp.x, mp.y) / R))
			tops.append(tp)
		var top_i := []
		for k in rim.size():
			var tp: Vector3 = tops[k]
			# The rim of the top carries a little of the break (lam 0.3: shaded darker at the broken edge).
			top_i.append(shell.vert(tp, n_at.call(rim[k]), KIND_SHARD, 0.3, rnd, Vector2(tp.x, tp.y) / R))
		for k in rim.size():
			var k2 := (k + 1) % rim.size()
			shell.tri(ci, mids[k], mids[k2])
			shell.tri(mids[k], top_i[k], top_i[k2])
			shell.tri(mids[k], top_i[k2], mids[k2])
		# Underside and the broken sides: the plate's cross-section.
		var bots := []
		for tp: Vector3 in tops:
			bots.append(tp - up * thick)
		var cb: Vector3 = ctop - up * thick
		var bi := shell.vert(cb, -up, KIND_SECTION, 1.0, rnd, Vector2(cb.x, cb.y) / R)
		var bot_i := []
		for bp: Vector3 in bots:
			bot_i.append(shell.vert(bp, -up, KIND_SECTION, 1.0, rnd, Vector2(bp.x, bp.y) / R))
		for k in rim.size():
			shell.tri(bi, bot_i[(k + 1) % rim.size()], bot_i[k])
		for k in rim.size():
			var k2 := (k + 1) % rim.size()
			var side_mid: Vector3 = ((tops[k] as Vector3) + (tops[k2] as Vector3)) * 0.5
			shell.quad(tops[k], tops[k2], bots[k2], bots[k], KIND_SECTION, Vector4(0.0, 0.0, 1.0, 1.0), rnd, R, side_mid - ctop)
		made += 1


# The V groove under a crack in the skin: two walls of the plate's cross-section meeting below the split, closing to a
# hairline at the tip. Its lips tuck just under the skin past the split, so only the split shows it.
static func _groove(shell: _Strip, samples: Array, T: float, R: float, others: Array) -> void:
	for i in samples.size() - 1:
		var s0: Array = samples[i]
		var s1: Array = samples[i + 1]
		if _in_others(others, s0[0]) or _in_others(others, s1[0]):
			continue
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
static func _strands(sinew: _Strip, mouth: Vector4, cells: float, T: float, D: float, specs: Array, skin: Dictionary,
		others: Array) -> void:
	var R := mouth.x
	var k := 0
	# Run 8 (Neon look r7: a strand ran into a lip crack on B16_23 wound1): roots sit well down the muscle wall, clear of
	# the broken shell and its cracks, a little under the tissue's surface so they grow out of it.
	var root_z := T + 0.07 + (D * 0.92 - T - 0.07) * 0.45
	for spec: Array in specs:
		var a := float(spec[0])
		var snapped := bool(spec[4])
		var phase := float(spec[5])
		var b := a + PI + float(spec[1])
		var root := func(ang: float) -> Vector3:
			var C := outline_r(mouth, ang, cells)
			var q := Vector2(cos(ang), sin(ang)) * C * 0.78
			return Vector3(q.x, q.y, _skin_h(skin, q) - root_z * R)
		var p0: Vector3 = root.call(a)
		var p1: Vector3 = root.call(b)
		if _in_others(others, Vector2(p0.x, p0.y)) or _in_others(others, Vector2(p1.x, p1.y)):
			k += 1
			continue
		# Run 9 (Neon look r8: stick-like tubes 6-12 px wide at cam 26): thin wet strands, the thickness as drawn.
		var thick := maxf(R * float(spec[3]), R * 0.008)
		# It sags into the bowl but stays clear of the membrane floor (run 6's could sink out of sight).
		var room := maxf(D * 1.0 - root_z - 0.06, 0.06)
		var sag := R * minf(0.10 + float(spec[2]) * 0.9, room)
		var bow := R * (0.10 + 0.10 * sh(phase * 7.0 + k)) * (1.0 if sh(phase * 3.0) > 0.5 else -1.0)
		if snapped:
			var reach := p0.lerp(p1, 0.45)
			p1 = Vector3(reach.x, reach.y, reach.z - sag * 0.9)
		_tube(sinew, p0, p1, thick, sag if not snapped else sag * 0.25, bow, snapped, phase, R, D)
		if sh(phase * 11.0 + k * 1.3) > 0.70 and not snapped:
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
		# Run 9: a finer middle and smaller root flares, so each strand tapers like wet tissue, not a rod.
		var w := thick * (0.32 + 0.68 * pow(absf(2.0 * t - 1.0), 1.8)) if not snapped else thick * (1.0 - 0.9 * pow(t, 0.7))
		w *= 1.0 + 0.35 * (1.0 - smoothstep(0.0, 0.10, t)) + (0.35 * smoothstep(0.90, 1.0, t) if not snapped else 0.0)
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
			# Run 8: the ring radius rides along, so the material can hold a minimum on-screen thickness (rupture.gd).
			sinew.custom.append_array([slack, t, w, 0.0])
			sinew.uv2.append(Vector2(t, float(j) / RING))
	for i in SEG:
		for j in RING:
			var a0 := base + i * RING + j
			var a1 := base + i * RING + (j + 1) % RING
			sinew.idx.append_array([a0, a0 + RING, a1, a1, a0 + RING, a1 + RING])
