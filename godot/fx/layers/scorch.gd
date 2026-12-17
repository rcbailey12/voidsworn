extends RefCounted
# Issue 2419, layer-split effects experiment: the SCORCH layer (hot rims, cut faces that glow and cool, the soot and
# heat round a wound). Loaded only when VS_LAYER_SPLIT includes "scorch" (fx/fx_layers.gd); with it off nothing here
# is parsed and the game is unchanged.
#
# The existing scorch paths are shader patches: the shaders keep their own uniforms, vertex data and timing, and this file
# rewrites only the lines that draw the scorch and heat. No new nodes, particles, lights or random draws.
#   - wreck cut faces (fx_death SLAG): the lip glows across its whole bent strip, white at the outer edge and the
#     faction rim colour behind; it cools from its thin runs first, so the glow breaks up and retreats along the edge
#     instead of dimming evenly; the cooled lip keeps a faint heat stain in the faction's own cool colour. Glasswright
#     panes keep pearl stored light that drains slowly, with a thin pastel rainbow fringe on the outer edge (no orange).
#   - wreck and worn plating (fx_hull damage shader, fx_scorch): soot fans out from the wound in radial streaks
#     instead of a round blot; steel (Sunward, Hullbreakers) keeps a few smooth glowing cracks near the wound that cool
#     with the wreck, never the old glitter cells; Glasswright plating shows faint pearl fracture lines of stored light.
#   - a torpedo or blast wound on a live metal hull (fx_shaders HOLE and MARK, style 6): the torn plate edge glows and
#     cools in its faction's heat (ember ramp on steel, blue-white on Directorate), and the plating round the mouth
#     carries ragged heat tongues that shrink back to the edge over about two seconds.

const RUPTURE := preload("res://fx/layers/rupture.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const WOUND := preload("res://fx/layers/wound_mesh.gd")

static var _patched := {}   # not GPU: patched shader text by source hash


static func warm_mats(fx) -> Array:
	return RUPTURE.warm_mats(fx, ["wound_lip"])


static func rupture_lip(fx, look: Dictionary, p: Vector3, n: Vector3, dir: Vector3, size: float, at: float,
		wreck: Node3D = null) -> MeshInstance3D:
	var axis := dir.slide(n).normalized()
	if axis.is_zero_approx():
		axis = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var part := "wreck_lip" if wreck != null else "wound_lip"
	return RUPTURE.draw(fx, part, "wound_lip", look,
		p + n * size * 0.045, axis, n.cross(axis), Vector2(size, size * 0.60),
		at, 1.5 if wreck != null else 1.1, Vector3.ZERO, wreck, Vector2(7, 15) if wreck != null else Vector2(0, 9), true)


static func rupture_pocket(fx, target, look: Dictionary, local: Vector3, n: Vector3, dir: Vector3,
		size: float, pose_of: Callable) -> void:
	# Issue 3019 run 6 (Artoo on PR 3045): each heavy wound on a ship gets the next hit id. Its detail and its skin's cracks
	# are seeded by that id with the place, so two hits on one spot differ, and the same battle replayed matches.
	var hit_id := int(target.get_meta("rupture_wound_seq", 0)) + 1 if target is Object else 1
	if target is Object:
		target.set_meta("rupture_wound_seq", hit_id)
	RUPTURE.queue_pocket(fx, target, local, size, _fit_pocket.bind(fx, look, local, n, dir, size, pose_of, hit_id))


static func _fit_pocket(target, fx, look: Dictionary, local: Vector3, n: Vector3, dir: Vector3,
		size: float, pose_of: Callable, hit_id := 0) -> MeshInstance3D:
	var pose := pose_of.bind(target)
	var frame: Transform3D = pose.call()
	if not frame.is_finite():
		return null
	var x := dir.slide(n).normalized()
	if x.is_zero_approx():
		x = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var y := n.cross(x)
	# Issue 3019: one mouth shape for the bowl and for the hull skin it is cut through.
	# The bowl and the hull's skin cut share this one mouth (radius and phases), so they stay in step.
	var seed_v := fposmod(local.dot(Vector3(1.73, 3.11, 2.37)) + float(hit_id) * 2.39996, TAU)
	var variant := wound_variant(local, hit_id)
	var mouth := Vector4(size * RUPTURE.MOUTH_SHARE * float(variant.size), seed_v, seed_v * 1.7 + 0.9, seed_v * 2.3 + 2.1)
	# Run 9 (Neon look r8: B16_23 wound 1 peaked north over the dorsal rib to the tentacle base): the mouth's lobes are
	# turned to lie on the plate the hit landed on, away from a rib standing over it or a curve falling off it, and only if
	# no turn fits does the mouth shrink a little. The shape itself is the hit's own, as before.
	var fit := _lie_on_plate(target.hull if target is Object else null, local, x, y, n, mouth, size)
	x = fit[0]
	y = fit[1]
	mouth.x = float(fit[2])
	var seat := {"hull": target.hull, "frame": Transform3D(Basis(x, y, n), local), "mouth": mouth, "variant": variant}
	# Run 8 (Neon look r7: two heavy wounds on B21_11's pod made a flat slab cut by slits): wounds that overlap are one
	# cavity. This wound's shell, skirt and rim give way inside an older wound's mouth (wound_mesh.gd), and each older
	# wound clears its own shell and skirt inside this one's (rupture.gd clip_mouths).
	var basis_here := Basis(x, y, n)
	var others := []
	var older := []
	if target is Object:
		for w: Array in target.get_meta("rupture_wounds", []):
			var node := (w[0] as WeakRef).get_ref() as MeshInstance3D
			if not is_instance_valid(node) or node.is_queued_for_deletion():
				continue
			var there: Vector3 = w[1]
			var b_old: Basis = w[2]
			var r_old := float(w[3])
			var c_here := basis_here.transposed() * (there - local)
			var reach := mouth.x * 1.3 + r_old * 1.3
			if Vector2(c_here.x, c_here.y).length() >= reach:
				continue
			others.append([Vector2(c_here.x, c_here.y), r_old * 0.92])
			older.append([node, b_old.transposed() * (local - there)])
	seat["others"] = others
	# Run 7: the pried shards wear the hull's own paint from the plate under the hit.
	seat["paint"] = FRAGMENTS.source(target, frame * local, (frame.basis * n).normalized(), true, frame)
	# Run 7: the mesh is built on the skin's own height (the plate edge stands on the cut outline), so the node sits exactly
	# on the contact, not lifted off it.
	var wound := RUPTURE.draw(fx, "heavy_wound", "wound_lip", look, frame * local,
		frame.basis * x, frame.basis * y, Vector2(size, size), fx.now, 1.1, Vector3.ZERO, null,
		Vector2(0, 9), true, seat)
	if wound != null:
		# Issue 3019 run 4: the cut floor sits a bowl depth below the deepest skin inside the mouth, not a bowl depth
		# below the hit plane. Where B16_23's flank curves away, the skin under the old floor (0.63 R) was left over the
		# bowl as a straight glossy bar and a tan tab across the top of the wound (Neon look r3).
		# Run 8: the deeper bowl (wound_mesh.gd: floor 1.1 bowl depths plus sacs) stays above the cut floor.
		var floor_depth := mouth.x * (RUPTURE.BOWL_DEPTH * float(variant.depth) * 1.15 + 0.12) + float(seat.get("skin_drop", 0.0))
		wound.set_meta("skin_mouth", [Vector4(local.x, local.y, local.z, mouth.x),
			Vector4(n.x, n.y, n.z, floor_depth), Vector4(x.x, x.y, x.z, float(seat.get("tan_w", 0.0))),
			Vector4(0.0, mouth.y, mouth.z, mouth.w), seat.get("tears", Vector4.ZERO)])
		for o: Array in older:
			var om := (o[0] as MeshInstance3D).material_override as ShaderMaterial
			if om == null:
				continue
			var clips: Array = om.get_meta("clip_mouths", [])
			if clips.size() >= 2:
				continue
			var c: Vector3 = o[1]
			clips.append(Vector4(c.x, c.y, c.z, mouth.x * 0.92))
			om.set_meta("clip_mouths", clips)
			var arr := PackedVector4Array(clips)
			arr.resize(2)
			om.set_shader_parameter("clip_mouths", arr)
		if target is Object:
			var list: Array = target.get_meta("rupture_wounds", [])
			list.append([weakref(wound), local, basis_here, mouth.x])
			target.set_meta("rupture_wounds", list)
	RUPTURE.follow_hull(fx, wound, pose)
	return wound


# Issue 3019 run 9: how badly a mouth (lobes turned to the frame x, y) lies on the hull round the hit: rays down the hit
# normal round its outline, as the wound mesh casts them (wound_mesh.gd build). A ray that finds a raised rib or step over
# the hit plane, finds the skin turned away, or misses the hull altogether counts against it.
static func _mouth_misfit(hull, local: Vector3, x: Vector3, y: Vector3, n: Vector3, mouth: Vector4, size: float) -> float:
	var reach := size * 0.38
	var R := mouth.x
	var bad := 0.0
	const N := 24
	for i in N:
		var a := -PI + (float(i) + 0.5) / float(N) * TAU
		var f := WOUND.mouth_f(mouth, a)
		for share: float in [0.7, 1.0, 1.15]:
			var q := Vector2(cos(a), sin(a)) * R * f * share
			var at := local + x * q.x + y * q.y
			var hit: Dictionary = hull.ray(at + n * reach, -n)
			var weight := share
			if hit.is_empty():
				bad += weight
				continue
			var h := n.dot((hit.p as Vector3) - at)
			if absf(h) >= reach or n.dot(hit.n) <= 0.12:
				bad += weight
				continue
			if h > R * 0.12:
				bad += weight * clampf((h - R * 0.12) / (R * 0.3), 0.0, 1.5)
			elif h < -R * 0.55:
				bad += weight * 0.5
	return bad


# Turn the mouth's lobes (eight turns round the hit normal) to the one that lies best on the plate; keep the first turn
# unless another is clearly better, then shrink the mouth (never below 0.8) while it still rides a rib or a fall.
static func _lie_on_plate(hull, local: Vector3, x: Vector3, y: Vector3, n: Vector3, mouth: Vector4, size: float) -> Array:
	if hull == null or not hull.has_method("ray"):
		return [x, y, mouth.x]
	var best := [x, y]
	var best_bad := _mouth_misfit(hull, local, x, y, n, mouth, size)
	if best_bad > 0.05:
		for k in range(1, 8):
			var t := float(k) / 8.0 * TAU
			var xk := x * cos(t) + y * sin(t)
			var yk := n.cross(xk)
			var bad := _mouth_misfit(hull, local, xk, yk, n, mouth, size)
			if bad < best_bad - 0.25:
				best_bad = bad
				best = [xk, yk]
	var r := mouth.x
	var m := mouth
	while best_bad > 1.0 and r > mouth.x * 0.81:
		r -= mouth.x * 0.05
		m.x = r
		best_bad = _mouth_misfit(hull, local, best[0], best[1], n, m, size)
	return [best[0], best[1], r]


# Issue 3019 run 6: no two heavy wounds alike (Ryan Dec 6). Seeded by the hit id and its place on the hull, so a replay matches:
# the mouth's size, the bowl's depth, how far the torn lip curls, the muscle bundles, the sacs and the torn sinew strands.
# The outline keeps run 5's shape (Ryan: "the wound shape is right"); its lobes already turn with the hit's phases.
static func wound_variant(local: Vector3, hit_id := 0) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([hit_id, Vector3i(roundi(local.x * 97.0), roundi(local.y * 97.0), roundi(local.z * 97.0))])
	var strands := []
	var intact := rng.randi_range(1, 3)
	var torn := rng.randi_range(0, 2)
	var turn := rng.randf() * TAU
	# Issue 3019 run 9 (Neon look r8: thick stick-like strands crowd the wound and hide the inside): fewer and much thinner.
	# Every strand's draws are still taken, so the rest of the hit's variant is unchanged; only up to two intact and one
	# snapped strand are kept, at about 0.45 of run 8's thickness.
	var keep_intact := mini(intact, 2)
	var keep_torn := mini(torn, 1)
	for k in intact + torn:
		var snapped := k >= intact
		var spec := [turn + k * TAU / (intact + torn) + rng.randf_range(-0.4, 0.4), rng.randf_range(-0.7, 0.7),
			rng.randf_range(0.10, 0.32), rng.randf_range(0.016, 0.055) * 0.45, snapped, rng.randf()]
		if (not snapped and k < keep_intact) or (snapped and k < intact + keep_torn):
			strands.append(spec)
	var out := {"size": rng.randf_range(0.90, 1.10), "depth": rng.randf_range(0.80, 1.30), "curl": rng.randf_range(0.55, 1.6),
		"fibres": rng.randi_range(12, 20), "sacs": rng.randi_range(2, 5), "strands": strands}
	# Issue 3019 run 7: the broken shell (wound_mesh.gd, fx_hull fx_armour): how many plates its outline broke into, how
	# many cracks run out, the plate's thickness and how many shards are pried up or sunk.
	out["cells"] = rng.randi_range(13, 18)
	out["cracks"] = rng.randi_range(4, 6)
	out["plate"] = rng.randf_range(0.85, 1.20)
	out["shards"] = rng.randi_range(2, 4)
	return out


static func _swap(code: String, old: String, new: String, what: String) -> String:
	var n := code.count(old)
	if n != 1:
		push_error("scorch layer: %s patch point found %d times" % [what, n])
		return code
	return code.replace(old, new)


# ------------------------------------------------------------------ fx.gd _mat: the wound shaders (HOLE, MARK)

static func patch_fx(code: String) -> String:
	var key := code.hash()
	if _patched.has(key):
		return _patched[key]
	var out := code
	var SH = load("res://fx/fx_shaders.gd")
	if code == SH.HOLE:
		out = _swap(code, "\tALBEDO = base;\n\tROUGHNESS = rough;", HOLE_RIM + "\tALBEDO = base;\n\tROUGHNESS = rough;", "HOLE rim")
	elif code == SH.MARK:
		out = _swap(code, "\tALBEDO = alb;\n\tALPHA = clamp(a, 0.0, 1.0);", MARK_HEAT + "\tALBEDO = alb;\n\tALPHA = clamp(a, 0.0, 1.0);", "MARK heat")
	elif code == load("res://fx/fx_death.gd").SLAG:
		return slag(code)
	_patched[key] = out
	return out


const HOLE_RIM := """	// issue 2419 scorch layer: the torn plate edge of a blast or breach glows in its faction's heat and cools from its
	// thin runs first (ember ramp on steel, blue-white on Directorate); the skin backs just inside the lip catch a little
	if (wound_v2 <= 2 && (style == 6 || style == 0 || style == 2)) {
		float ls_cool = exp(-age / 1.15);
		float ls_run = smoothstep(0.28, 0.66, n2 + 0.22 * sin(dot(p, vec3(9.0, 13.0, 7.0)) + seed * 5.0));
		float ls_h = clamp(ls_cool * 1.15 - (1.0 - ls_run) * 0.45 * (1.0 - ls_cool), 0.0, 1.0);
		vec3 ls_hc = wound_v2 == 1
			? mix(mix(v2_interior_accent * 0.18, v2_interior_accent, smoothstep(0.05, 0.5, ls_h)), vec3(0.93, 0.96, 1.0), smoothstep(0.65, 1.0, ls_h))
			: heatRamp(ls_h);
		float ls_k = part > 0.95 ? 1.0 : ((part > 0.2 && part < 0.3) ? 0.3 * (1.0 - smoothstep(0.0, 0.45, deep)) : 0.0);
		em_hdr += ls_hc * ls_h * ls_h * ls_k * 3.2 * smoothstep(0.0, 0.05, age);
	}
"""

const MARK_HEAT := """	// issue 2419 scorch layer: a blast on metal leaves ragged heat tongues on the plating round the torn mouth; they soak
	// out a little past the rim and shrink back to the edge as they cool, in the faction's own heat (no orange on
	// Directorate). It comes up over a few frames (no flash) and is gone in about two and a half seconds.
	if (style == 6 && wound_v2 <= 2) {
		float ls_tongue = fbm(vec2(ang * 2.3 + seed * 3.0, u * 1.2 + seed));
		float ls_fine = fbm(q / R * 6.0 + seed * 5.0);
		float ls_reach = 0.42 + 0.75 * ls_tongue;
		float ls_x = max(u - 0.9, 0.0) / ls_reach;
		float ls_cool = exp(-age / 1.25);
		float ls_t = clamp(ls_cool * (1.15 - ls_x) - (1.0 - ls_cool) * ls_x * 0.6 + (ls_fine - 0.5) * 0.25, 0.0, 1.0);
		ls_t *= smoothstep(0.74, 0.92, u) * smoothstep(0.0, 0.08, age);
		vec3 ls_hc = wound_v2 == 1
			? mix(mix(v2_interior_accent * 0.15, v2_interior_accent, smoothstep(0.05, 0.55, ls_t)), vec3(0.93, 0.96, 1.0), smoothstep(0.7, 1.0, ls_t))
			: heatRamp(ls_t);
		float ls_e = ls_t * ls_t * 2.4;
		em += ls_hc * ls_e;
		a = max(a, min(1.0, ls_t * 1.6));
		// what the heat leaves: the plating it soaked is darker and matte where the tongues reached
		float ls_soak = (1.0 - smoothstep(0.6, 1.0, ls_x)) * smoothstep(0.85, 1.0, u) * (1.0 - ls_cool);
		alb = mix(alb, alb * 0.55, ls_soak * 0.6);
		rough = mix(rough, 0.95, ls_soak * 0.5);
	}
"""


# ------------------------------------------------------------------ fx_hull.gd _damage_code: the plating scorch

const HULL_FUNCS := """float fx_ls_vn(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(burnt_hash(i), burnt_hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(burnt_hash(i + vec3(0.0, 1.0, 0.0)), burnt_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(burnt_hash(i + vec3(0.0, 0.0, 1.0)), burnt_hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(burnt_hash(i + vec3(0.0, 1.0, 1.0)), burnt_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}
// straight-edged cells in 3D: the distance to the nearest cell wall (F2 - F1), for Glasswright fracture planes
float fx_ls_cells(vec3 p) {
	vec3 g = floor(p);
	vec3 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int k = -1; k <= 1; k++) {
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec3 o = vec3(float(i), float(j), float(k));
				vec3 c = o + vec3(burnt_hash(g + o), burnt_hash(g + o + 17.3), burnt_hash(g + o + 41.9)) - f;
				float d = dot(c, c);
				if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
			}
		}
	}
	return sqrt(d2) - sqrt(d1);
}
// issue 2419 scorch layer: x the stain (1 at the wound), y the streak value of the strongest wound at this point
vec2 fx_ls_scorch(vec3 p) {
	float s = 0.0;
	float st = 0.5;
	for (int i = 0; i < 8; i++) {
		if (i >= fx_scorch_count) { break; }
		float R = max(fx_scorch[i].w, 0.0001);
		vec3 d = p - fx_scorch[i].xyz;
		if (dot(d, d) >= (1.7 * R) * (1.7 * R)) { continue; }
		vec3 q = d / R;
		float lq = length(q);
		// soot thrown out from the wound in radial fans: the noise follows the direction, not the distance
		float fan = fx_ls_vn(q / max(lq, 0.001) * 4.5 + vec3(float(i) * 7.3)) * 0.7 + fx_ls_vn(q * 3.0) * 0.3;
		float wob = 0.14 * sin(dot(q, vec3(7.1, 3.3, 5.9))) + 0.08 * sin(dot(q, vec3(-4.3, 13.7, 9.1)));
		float si = 1.0 - smoothstep(0.15, 1.0, lq + wob - (fan - 0.5) * 0.7);
		if (si > s) { s = si; st = fan; }
	}
	return vec2(s, st);
}
float fx_scorch_at(vec3 p) {"""

const HULL_OLD_BLOCK_START := "if (fx_scorch_count > 0) {\n\t// issue 484: soot black at the wound"
const HULL_OLD_BLOCK_END := "so the plating keeps only its soot and heat stain round the wound.\n}\n"

const HULL_BLOCK := """if (fx_scorch_count > 0) {
	// issue 2419 scorch layer: soot fans out from the wound in streaks; a light heat stain edges it; steel keeps a few
	// smooth glowing cracks near the wound that cool with the wreck (no glitter cells); Glasswright plating shows faint
	// pearl fracture lines of stored light; Chorus and Eclipse plating carry nothing here, as before (soot weight 0)
	vec2 fx_ls = fx_ls_scorch(fx_hull_p);
	float fx_sc = fx_ls.x;
	float fx_sw = clamp(fx_v2_soot, 0.0, 1.0);
	float fx_soot_k = smoothstep(0.22, 0.8, fx_sc) * (0.75 + 0.25 * fx_ls.y);
	ALBEDO *= mix(vec3(1.0), vec3(0.78, 0.70, 0.66), smoothstep(0.0, 0.3, fx_sc) * fx_sw) * (1.0 - 0.93 * fx_soot_k * fx_sw);
	ROUGHNESS = mix(ROUGHNESS, 1.0, fx_sc * fx_sw);
	vec3 fx_lq = fx_hull_p / max(fx_burnt_cell, vec3(0.001));
	float fx_heat = clamp(fx_scorch_heat, 0.0, 1.0);
	if (fx_v2 < 0 || fx_v2 == 0 || fx_v2 == 2) {
		// ridged noise: thin cracks in the crust over the hottest part of the wound
		// r2: fewer, wider cracks with a soft halo (r1's fine network read as scribbles at camera 26)
		float fx_cd = abs(fx_ls_vn(fx_lq * 1.05) - 0.5);
		float fx_cr = (1.0 - smoothstep(0.0, 0.045, fx_cd)) + 0.3 * (1.0 - smoothstep(0.03, 0.14, fx_cd));
		fx_cr *= smoothstep(0.48, 0.72, fx_ls_vn(fx_lq * 0.45 + vec3(3.1)));
		float fx_loc = fx_heat * smoothstep(0.7, 0.98, fx_sc);
		float fx_t = clamp(fx_loc * 1.3 - (1.0 - fx_ls.y) * 0.4, 0.0, 1.0);
		vec3 fx_hc = mix(fx_scorch_col * 0.28, fx_scorch_col, smoothstep(0.1, 0.7, fx_t));
		EMISSION += fx_hc * fx_cr * fx_t * 1.1 * fx_sw;
	} else if (fx_v2 == 4) {
		// r2: straight fracture planes (cell edges), not r1's wavy contour lines
		float fx_pl = 0.0;
		if (fx_sc > 0.3) { fx_pl = 1.0 - smoothstep(0.0, 0.06, fx_ls_cells(fx_lq * 0.8)); }
		float fx_hue = 0.42 + 0.46 * fract(dot(fx_lq, vec3(0.11, 0.07, 0.13)));
		vec3 fx_spec = mix(0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + fx_hue)), vec3(1.0), 0.45);
		// issue 4048 R3 (Ryan, Order 18B: the wound "reads much brighter than the rest of the ship"): a faint glow only
		EMISSION += mix(fx_scorch_col, fx_spec, 0.5) * fx_pl * smoothstep(0.35, 0.9, fx_sc) * (0.02 + 0.08 * fx_heat);
		// issue 4048: each fracture plane is a cleaved glass facet: glossy, never a dull or dark line; R3: its pearl is the
		// hull's own dim ivory, so the plane catches scene light instead of reading as a pale painted stripe
		float fx_gfp = fx_pl * smoothstep(0.35, 0.9, fx_sc);
		ALBEDO = mix(ALBEDO, vec3(0.38, 0.41, 0.41), fx_gfp * 0.22);
		ROUGHNESS = mix(ROUGHNESS, 0.08, fx_gfp * 0.6);
	}
}
"""


static func hull_funcs(code: String) -> String:
	return _swap(code, "float fx_scorch_at(vec3 p) {", HULL_FUNCS, "hull scorch funcs")


static func hull_inside(inside: String) -> String:
	var a := inside.find(HULL_OLD_BLOCK_START)
	var b := inside.find(HULL_OLD_BLOCK_END)
	if a < 0 or b < a:
		push_error("scorch layer: hull scorch block not found")
		return inside
	return inside.substr(0, a) + HULL_BLOCK + inside.substr(b + HULL_OLD_BLOCK_END.length())


# ------------------------------------------------------------------ fx_death.gd: the wreck cut faces (SLAG)

const SLAG_GLASS_OLD := "\t\t\tEMISSION = heat_hot * edge * (0.24 + 0.38 * coarse) * temperature * temperature * fx_gain;"
const SLAG_GLASS_NEW := """			// issue 2419 scorch layer: the stored light drains slowly from the pane's lip (pearl, from the rim colour); its
			// outer edge splits into a thin pastel rainbow fringe that shifts with the view. Never orange: the hue stays
			// in the cyan to violet to pink band and is mixed toward white.
			float ls_lipw = smoothstep(0.30, 1.0, slag_band.y);
			float ls_fr = smoothstep(0.80, 0.96, slag_band.y);
			float ls_hue = 0.42 + 0.46 * fract(dot(p, vec3(0.9, 1.7, 1.3)) * 0.35 + (1.0 - abs(dot(NORMAL, VIEW))) * 0.9);
			vec3 ls_spec = mix(0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + ls_hue)), vec3(1.0), 0.35);
			float ls_store = pow(temperature, 1.4) * 0.9 + 0.1 * smoothstep(0.0, 0.04, temperature);
			vec3 ls_pearl = mix(heat_hot, heat_white, 0.5);
			EMISSION = (ls_pearl * ls_lipw * (0.20 + 0.34 * coarse) + ls_spec * ls_fr * (0.65 + 0.35 * coarse)) * ls_store * fx_gain;"""

const SLAG_METAL_OLD := """			vec3 hot = mix(heat_cool, heat_hot, smoothstep(0.10, 0.72, temperature));
			hot = mix(hot, heat_white, 0.18 * smoothstep(0.82, 1.0, temperature));
			float seam = edge * mix(0.06, 1.0, smoothstep(0.27, 0.68, coarse));
			float glow = heat_peak * pow(temperature, cool_pow) * seam * structure;
			EMISSION = min(hot * glow, vec3(heat_peak)) * fx_gain;"""
const SLAG_METAL_NEW := """			// issue 2419 scorch layer: the whole bent lip glows, white-hot at the outer edge and the rim colour behind it. It
			// cools from its thin runs first, so the glow breaks up and retreats along the edge instead of dimming evenly,
			// and the cooled lip keeps a faint heat stain in the faction's own cool colour. Peak stays heat_peak.
			float ls_lipw = lip ? smoothstep(0.30, 1.0, slag_band.y) : 0.0;
			float ls_runs = clamp(coarse + 0.22 * sin(dot(p, vec3(5.0, 3.0, 7.0)) * 1.3), 0.0, 1.0);
			float ls_t = clamp((temperature - (1.0 - ls_runs) * 0.5 * (1.0 - temperature * 0.5)) / 0.8, 0.0, 1.0);
			ls_t *= mix(0.5, 1.0, ls_lipw);
			vec3 hot = mix(heat_cool, heat_hot, smoothstep(0.06, 0.55, ls_t));
			hot = mix(hot, heat_white, 0.6 * smoothstep(0.62, 1.0, ls_t) * smoothstep(0.75, 1.0, slag_band.y));
			float glow = heat_peak * pow(ls_t, max(cool_pow * 0.5, 1.0)) * pow(ls_lipw, 0.6) * structure;
			float ls_ox = ls_lipw * (1.0 - smoothstep(0.15, 0.8, temperature));
			ALBEDO = mix(ALBEDO, interior_cut[2] * 1.6 + ALBEDO * 0.5, ls_ox * 0.6);
			EMISSION = min(hot * glow, vec3(heat_peak)) * fx_gain;"""


static func slag(code: String) -> String:
	var key := code.hash()
	if _patched.has(key):
		return _patched[key]
	var out := _swap(code, SLAG_GLASS_OLD, SLAG_GLASS_NEW, "slag glass")
	out = _swap(out, SLAG_METAL_OLD, SLAG_METAL_NEW, "slag metal")
	_patched[key] = out
	return out
