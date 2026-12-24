extends SceneTree
# Issue 3062 (R554 items 2 and 8): the board's landmark lights the ships. Builds the battle world on a dead-star board, a
# planet map and an open map (which has a backdrop planet), each behind the battle's own light rig (LOOK.apply: key, fill,
# both rim lights), and prints where the key, fill and rim come from on each. Checks that one calibrated rig serves all
# three, that a kept stage resets between boards, that the reflection probe draws the battle's own sky with the planet or
# the disc in it, that the starfield is dimmed, that the approved post effects are on behind one switch each (the lens and
# decals opt in), and that gas over a hull keeps its hard cut unless the wisp test is switched on.
# Run: godot --headless --path godot --script res://render/test/landmark_light_probe.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const LIV := preload("res://world/world_living.gd")
const ION := preload("res://world/ion_storm.gd")
const API := preload("res://rules/battle_api.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "landmark_light_probe", 240.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")   # small planet and moon bakes: this probe reads lights, not surfaces
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if ok:
		print("  ok: " + why)
	else:
		failures += 1
		printerr("  FAIL: " + why)


func _v(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]


func _c(c: Color) -> String:
	return "(%.2f, %.2f, %.2f)" % [c.r, c.g, c.b]


func _hw(q: int, r: int) -> Vector3:
	return Vector3(q * 17.3205 + r * 8.66025, 0, r * 15.0)


# The battle's light rig as battle.gd builds it: key and fill beside each other, LOOK.apply adds both rim lights.
func _stage() -> Dictionary:
	var parent := Node3D.new()
	root.add_child(parent)
	var env := Environment.new()
	var key := DirectionalLight3D.new()
	parent.add_child(key)
	var fill := DirectionalLight3D.new()
	parent.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	var cam := Camera3D.new()
	cam.fov = 45.0
	parent.add_child(cam)
	cam.current = true
	return {"parent": parent, "env": env, "key": key, "fill": fill, "cam": cam}


func _scenario(seed: int, shape: String, map: String) -> Dictionary:
	var api = API.new()
	check(api.load_rules() == "", "rules load")
	api.new_battle_scenario({"seed": seed, "sector": 2, "admiral": "vex", "fleet": ["warden"], "fac": "glasswrights",
		"kind": "fight", "obj": "rout", "shape": shape, "map": map, "dep": "line"}, seed)
	return api.view()


func _build(st: Dictionary, view: Dictionary, seed: int):
	var w = WORLD.new()
	(st["parent"] as Node3D).add_child(w)
	w.build(view, {"hex_world": _hw, "quality": "max", "seed": seed, "environment": st["env"], "key_light": st["key"],
		"fac": "glasswrights"})
	return w


# The battle camera at r 170 looking at the board's middle, the rim light following it.
func _aim_camera(st: Dictionary, focus: Vector3) -> void:
	var cam: Camera3D = st["cam"]
	var pitch := deg_to_rad(34.0)
	cam.global_position = focus + Vector3(0.0, sin(pitch), cos(pitch)) * 170.0
	cam.look_at(focus, Vector3.UP)
	for n in ["LookRim", "LookRimSoft"]:
		var r = (st["parent"] as Node3D).get_node_or_null(n)
		if r != null:
			r.call("_follow")


# R512 with Neon r1: the reflection lobe stays on the true sky Sun; the key takes its bearing, from no lower than V2's angle
func _lobe_with_key(lobe, key: DirectionalLight3D) -> bool:
	var sun := (lobe as Vector3).normalized()
	var want := sun if sun.y >= LOOK.graze_up() else LOOK.graze_dir(sun)
	return _toward(key).dot(want) > 0.9999


func _toward(l: Light3D) -> Vector3:
	return l.global_transform.basis.z.normalized()   # a directional light shines along -Z: +Z points at its source


# Issue 3020's floor keeps the fill almost opposite the key; a planet board leans it toward the planet's side (mirrored
# across the plane square to the key when the planet sits on the key's side).
func _planet_fill_ok(fill: Light3D, key: Light3D, to_planet: Vector3) -> bool:
	var f := _toward(fill)
	var k := _toward(key)
	var p := to_planet.normalized()
	var far := p - 2.0 * p.dot(k) * k if p.dot(k) > 0.0 else p
	# compared flat (Neon r2: the fill keeps the planet's bearing but never comes from under the board, so a planet below
	# the horizon no longer pulls it down; its lean toward the planet is in the bearing)
	var flat := func(v: Vector3) -> Vector3: return Vector3(v.x, 0.0, v.z).normalized()
	var ff: Vector3 = flat.call(f)
	var fk: Vector3 = flat.call(-k)
	var fp: Vector3 = flat.call(far)
	return f.dot(k) < -0.5 and ff.dot(fp) >= fk.dot(fp) - 0.001


func _report(name: String, w, st: Dictionary) -> Dictionary:
	var info: Dictionary = w.landmark_info()
	var key: DirectionalLight3D = st["key"]
	var fill: DirectionalLight3D = st["fill"]
	var rim: DirectionalLight3D = (st["parent"] as Node3D).get_node("LookRim")
	var key_dir: Vector3 = info.get("key_dir", Vector3.ZERO)
	print("%s: landmark %s" % [name, info.get("kind", "?")])
	if info.get("kind") == "deadstar":
		var disc: OmniLight3D = w._disc_light
		print("  key   from the Hollow Sun disc (omni at the well %s), toward it %s, colour %s, energy %.1f, on the ring %.2f, shadow %s" % [
			_v(disc.global_position), _v(key_dir), _c(disc.light_color), disc.light_energy, float(info.get("key_e_ring", 0.0)),
			str(disc.shadow_enabled)])
		print("        plus the sky key toward %s at %.2f (share %.2f), shadow %s" % [_v(_toward(key)), key.light_energy,
			float(info.get("key_share", 0.0)), str(key.shadow_enabled)])
	else:
		print("  key   directional toward %s, colour %s, energy %.2f, shadow %s" % [_v(_toward(key)), _c(key.light_color),
			key.light_energy, str(key.shadow_enabled)])
	print("  fill  toward %s, colour %s, energy %.3f" % [_v(_toward(fill)), _c(fill.light_color), fill.light_energy])
	print("  rim   toward %s, colour %s, turn up to %.0f deg" % [_v(_toward(rim)), _c(rim.light_color), float(info.get("rim_turn", 0.0))])
	return info


func _run() -> void:
	var key_e := LOOK.key_energy()

	# 1. dead-star board
	var st := _stage()
	var ds_view := _scenario(4110, "deadstar", "open")
	var w = _build(st, ds_view, 4110)
	_aim_camera(st, w._center)
	var info := _report("dead-star board", w, st)
	check(info.get("kind") == "deadstar", "the dead-star board takes the Hollow Sun disc as its landmark")
	var disc: OmniLight3D = w._disc_light
	var dkey: DirectionalLight3D = st["key"]
	var share := float(LOOK.LANDMARK["deadstar"]["sky_share"])
	check(is_equal_approx(dkey.light_energy, key_e * share) and not dkey.shadow_enabled,
		"the sky key keeps a %.0f percent share, shadowless: the disc's own light is the key" % (share * 100.0))
	# Neon blocker 2: the disc's shadows are cascades on LookDiscKey, never a board-wide cube shadow
	var dk := (st["parent"] as Node).get_node_or_null("LookDiscKey") as DirectionalLight3D
	var dir_share := float(LOOK.LANDMARK["deadstar"]["dir_share"])
	check(dk != null and dk.visible and dk.shadow_enabled and dk.directional_shadow_mode == dkey.directional_shadow_mode
		and is_equal_approx(dk.light_energy, key_e * (1.0 - share) * dir_share) and _toward(dk).dot(info.get("key_dir", Vector3.ZERO)) > 0.999,
		"the disc's directional light casts the shadows with the key's cascades, aimed from the disc")
	var liv = LIV.new()
	liv.W = w
	check((liv.gas_sun() as Vector3).dot(info.get("key_dir", Vector3.ZERO)) > 0.999,
		"the gas is lit from the live landmark light (the disc), not a fixed sun")
	liv.free()
	check(disc != null and not disc.shadow_enabled and LOOK.cube_shadows_left(self) == LOOK.CUBE_SHADOW_MAX,
		"the disc spends no cube shadow: the blast shadows keep the whole budget (%d)" % LOOK.CUBE_SHADOW_MAX)
	if dk != null:
		dkey.directional_shadow_max_distance = 333.0
		dk.call("_process", 0.016)
		check(is_equal_approx(dk.directional_shadow_max_distance, 333.0), "the disc's shadow follows the key's shadow reach")
	var ring_total := float(info.get("key_e_ring", 0.0)) + dkey.light_energy
	check(absf(ring_total - key_e) < key_e * 0.01,
		"one calibrated rig: on the %.0f-hex ring disc plus sky share light hulls at the key's strength (%.2f + %.2f vs %.2f)" % [
			float(LOOK.LANDMARK["deadstar"]["ref_hexes"]), float(info.get("key_e_ring", 0.0)), dkey.light_energy, key_e])
	var near := LOOK.omni_falloff(3.5 * LOOK.HEX_W, disc.omni_range, disc.omni_attenuation) * disc.light_energy
	var far := LOOK.omni_falloff(9.0 * LOOK.HEX_W, disc.omni_range, disc.omni_attenuation) * disc.light_energy
	print("  disc light on hulls: %.2f at 3.5 hexes, %.2f at 9 hexes (range %.0f)" % [near, far, disc.omni_range])
	var disc_ring := LOOK.omni_falloff(float(LOOK.LANDMARK["deadstar"]["ref_hexes"]) * LOOK.HEX_W, disc.omni_range, disc.omni_attenuation) * disc.light_energy
	check(near > disc_ring and far < disc_ring and far > disc_ring * 0.5, "ships near the well read warmer, the far edge keeps most of the disc's light")
	var kd: Vector3 = info.get("key_dir", Vector3.ZERO)
	check(kd.y > 0.05 and kd.y < 0.25, "the disc's light grazes the hulls from just above the board plane (%.1f deg): lit decks, long shadows" % rad_to_deg(asin(kd.y)))
	var disc_dir: Vector3 = info.get("disc_dir", Vector3.ZERO)
	check(disc_dir.y < 0.0 and Vector2(kd.x, kd.z).normalized().dot(Vector2(disc_dir.x, disc_dir.z).normalized()) > 0.999,
		"the disc's light keeps the disc's bearing (the well itself sits under the plane, %.1f deg)" % rad_to_deg(asin(disc_dir.y)))
	# the well at the board centre: the disc's light keeps the sky key's bearing (Neon r1: the old +X fallback was 41 deg off)
	var tmp_root := Node3D.new()
	var tmp_key := DirectionalLight3D.new()
	tmp_key.transform = dkey.transform
	var tmp_disc := OmniLight3D.new()
	tmp_root.add_child(tmp_key)
	tmp_root.add_child(tmp_disc)
	var c_info := LOOK.landmark_rig(tmp_key, {"kind": "deadstar", "disc": tmp_disc, "well": Vector3(0.0, -10.0, 0.0),
		"board_c": Vector3.ZERO, "board_far": 200.0})
	var c_kd: Vector3 = c_info.get("key_dir", Vector3.ZERO)
	var sky_kd := _toward(dkey)
	check(c_kd.y > 0.05 and Vector2(c_kd.x, c_kd.z).normalized().dot(Vector2(sky_kd.x, sky_kd.z).normalized()) > 0.999,
		"with the well at the board centre the disc's light keeps the sky's Hollow Sun bearing, from above the plane")
	tmp_root.free()
	check(disc.light_color.r > disc.light_color.g and disc.light_color.g > disc.light_color.b, "the disc's light is amber")
	var rim: DirectionalLight3D = (st["parent"] as Node3D).get_node("LookRim")
	check(rim.light_color.r > rim.light_color.b + 0.1, "the rim takes the disc's amber")
	# the rim turns toward the well when the well is beyond the ships
	var well_flat := Vector3(w._well.x, 0.0, w._well.z)
	var cam: Camera3D = st["cam"]
	var focus_far := well_flat + Vector3(60.0, 0.0, 120.0)
	_aim_camera(st, focus_far)
	var rim_to := _toward(rim)
	rim.call("set_landmark", rim.light_color, 0.0, 0.0, Vector3.INF, Vector3.ZERO)
	var plain := _toward(rim)
	var to_well := (well_flat - focus_far).normalized()
	var a_plain := Vector3(plain.x, 0, plain.z).normalized().angle_to(to_well)
	var a_lm := Vector3(rim_to.x, 0, rim_to.z).normalized().angle_to(to_well)
	print("  rim bearing off the well: %.1f deg with the landmark, %.1f deg without" % [rad_to_deg(a_lm), rad_to_deg(a_plain)])
	check(a_lm < a_plain - deg_to_rad(5.0), "the rim turns toward the well")
	w._landmark_light(ds_view.get("map", {}), _hw, true, 4110)   # put the landmark back after the A/B above
	# reflections: the battle sky, with the disc in it
	var env: Environment = st["env"]
	var sky_mat: ShaderMaterial = env.sky.sky_material if env.sky != null else null
	check(env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY and sky_mat != null and sky_mat == w._sky_mat,
		"the reflection probe uses the battle's own sky material")
	check(sky_mat != null and sky_mat.shader.code.contains("col = landmark_reflections(col, EYEDIR);")
		and sky_mat.shader.code.contains("if (AT_CUBEMAP_PASS && fleet_reflections) {\n\t\tcol = landmark_reflections"),
		"the cubemap pass draws the real sky (nebula, Hollow Sun, galaxy) and the landmarks before the #1679 lobes")
	if sky_mat != null:
		var gain = sky_mat.get_shader_parameter("refl_sky_gain")
		print("  reflections: sky gain %s, disc %s at %s, sun lobe toward %s" % [str(gain), str(sky_mat.get_shader_parameter("refl_well_k")),
			_v(sky_mat.get_shader_parameter("refl_well_dir")), _v(sky_mat.get_shader_parameter("reflection_sun_dir"))])
		check(is_equal_approx(float(gain), float(LOOK.REFL["sky_gain"])) and float(sky_mat.get_shader_parameter("refl_well_k")) > 0.0,
			"the disc is in the reflections and the real sky is lifted in them")
		check((sky_mat.get_shader_parameter("refl_well_dir") as Vector3).is_equal_approx(disc_dir),
			"the disc's warm band sits in the reflections where the disc's light comes from")
		check(_lobe_with_key(sky_mat.get_shader_parameter("reflection_sun_dir"), dkey),
			"the sun lobe stays on the sky's Hollow Sun, the sky key on its bearing (R512)")
		check(is_equal_approx(float(sky_mat.get_shader_parameter("star_dim")), LOOK.STAR_DIM),
			"the starfield is 1.5 stops dimmer (x%.3f)" % LOOK.STAR_DIM)
	check(env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR, "the ambient never samples the sky: dark in diffuse")

	# 2. a planet map on the same kept stage (issue 3055 keeps one battle stage alive)
	w.queue_free()
	await process_frame
	var pl_view := _scenario(5150, "standard", "planet")
	w = _build(st, pl_view, 5150)
	_aim_camera(st, w._center)
	info = _report("planet map", w, st)
	check(info.get("kind") == "planet", "a planet map takes its planet as the landmark")
	check(dkey.visible and dkey.shadow_enabled and is_equal_approx(dkey.light_energy, key_e),
		"a kept stage brings the full directional key and its shadow back after a dead-star board")
	# Neon r1: the sky's Hollow Sun sits under the plane; the key keeps its bearing but lights the decks from above
	var sun_true: Vector3 = w._sky_landmarks.get("hs_world", Vector3.ZERO) if "_sky_landmarks" in w else Vector3.ZERO
	var key_to := _toward(dkey)
	print("  sky Sun toward %s, key toward %s" % [_v(sun_true), _v(key_to)])
	check(key_to.y >= LOOK.graze_up() - 0.001 and (sun_true.is_zero_approx()
		or Vector2(key_to.x, key_to.z).normalized().dot(Vector2(sun_true.x, sun_true.z).normalized()) > 0.999),
		"the key keeps the sky Sun's bearing and comes from at least V2's grazing angle above the plane")
	var dk_kept := (st["parent"] as Node).get_node_or_null("LookDiscKey") as DirectionalLight3D
	check(dk_kept == null or (not dk_kept.visible and not dk_kept.shadow_enabled),
		"and hides the dead-star board's disc light and its shadow")
	var fill: DirectionalLight3D = st["fill"]
	sky_mat = w._sky_mat
	check(env.sky != null and env.sky.sky_material == sky_mat, "the new board's sky is the reflection source")
	var pdir: Vector3 = sky_mat.get_shader_parameter("refl_planet_dir")
	check(_planet_fill_ok(fill, st["key"], pdir), "the fill comes from the planet's side, away from the key (3020's floor)")
	check(_toward(fill).y >= -LOOK.FILL_DIR.normalized().y - 1e-4,
		"the planet's fill comes from at least the calibrated fill's angle above the board, never from below (Neon r2)")
	# the front fill (issue 3020's last black pockets): above and behind the camera, hull layers only, planet-tinted
	var front := (st["parent"] as Node).get_node_or_null("LookFront") as DirectionalLight3D
	check(front != null, "the front fill exists beside the rim lights")
	if front != null:
		front.call("_follow")
		var fcam: Camera3D = st["cam"]
		var back := fcam.global_transform.basis.z.normalized()
		var src := _toward(front)
		print("  front toward (%.3f, %.3f, %.3f), colour %s, energy %.3f, spec %.2f" % [src.x, src.y, src.z,
			str(front.light_color), front.light_energy, front.light_specular])
		check(src.dot(back) > 0.8 and src.y > back.y, "the front fill sits just above and behind the camera")
		check(front.visible and not front.shadow_enabled and front.light_cull_mask == (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER),
			"the front fill is shadowless and lights hulls and solid board props only")
		# a station_T2 mesh joins the front fill's layer, and never the rims'
		var st_root := Node3D.new()
		st_root.set_meta("station_T2", true)
		var st_mesh := MeshInstance3D.new()
		st_mesh.mesh = BoxMesh.new()
		st_root.add_child(st_mesh)
		(st["parent"] as Node).add_child(st_root)
		front.call("_mark", st_mesh)
		var rim_l = (st["parent"] as Node).get_node("LookRim")
		rim_l.call("_mark", st_mesh)
		check(st_mesh.layers & LOOK.FRONT_LAYER and not (st_mesh.layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)),
			"station_T2 takes the front fill (Ryan's shot 8) and no rim")
		st_root.queue_free()
		# Neon r1 blocker 1: the board's hulks and wreck pieces crushed to pure black; each prop kind takes the front fill.
		# Issue 4438: a derelict pile and loose wreck pieces take the dim one, never none and never both
		var props_ok := true
		for m in ["hole_piece", "hulk_faction", "solid_derelict", "hole_debris", "wreck_piece", "wreck_bit", "station_dock",
				"wreck_fallback_faction"]:
			var pr := Node3D.new()
			pr.set_meta(m, true)
			var mid := Node3D.new()
			pr.add_child(mid)
			var pm := MeshInstance3D.new()
			pm.mesh = BoxMesh.new()
			mid.add_child(pm)
			(st["parent"] as Node).add_child(pr)
			front.call("_mark", pm)
			rim_l.call("_mark", pm)
			var fills: int = pm.layers & (LOOK.FRONT_LAYER | RIM.WRECK_FRONT_LAYER)
			if fills != (RIM.WRECK_FRONT_LAYER if m in ["solid_derelict", "wreck_piece"] else LOOK.FRONT_LAYER) \
					or (pm.layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)):
				props_ok = false
				print("  prop %s missed its front fill" % m)
			pr.queue_free()
		var plain_m := MeshInstance3D.new()
		plain_m.mesh = BoxMesh.new()
		(st["parent"] as Node).add_child(plain_m)
		front.call("_mark", plain_m)
		check(props_ok and not (plain_m.layers & (LOOK.FRONT_LAYER | RIM.WRECK_FRONT_LAYER)),
			"derelict hulks take the front fill, loose piles and pieces the dim one, and no rim; a plain board mesh (rock, gas) does not")
		var dim := front.get_node_or_null("WreckFront") as DirectionalLight3D
		check(dim != null and dim.is_visible_in_tree() and dim.light_cull_mask == RIM.WRECK_FRONT_LAYER and not dim.shadow_enabled
			and is_equal_approx(dim.light_energy, front.light_energy * RIM.WRECK_FRONT_SHARE) and dim.light_color == front.light_color
			and dim.global_transform.basis.is_equal_approx(front.global_transform.basis),
			"loose wreckage is lit from the front at %.0f%% of a hull's fill" % (RIM.WRECK_FRONT_SHARE * 100.0))
		plain_m.queue_free()
		var fc: Color = fill.light_color
		check(front.light_color.is_equal_approx(LOOK.FILL_COL.lerp(fc, float(LOOK.front_of()["tint"]))),
			"the front fill takes the planet's tint")
	check(absf(fill.light_color.get_luminance() - LOOK.FILL_COL.get_luminance()) < 0.03 and fill.light_color != LOOK.FILL_COL,
		"the fill takes the planet's colour at the calibrated fill's brightness")
	check(sky_mat != null and float(sky_mat.get_shader_parameter("refl_planet_k")) > 0.0
		and float(sky_mat.get_shader_parameter("refl_well_k")) == 0.0, "the planet is in the reflections, the disc is not")
	check(_lobe_with_key(w._sky_mat.get_shader_parameter("reflection_sun_dir"), dkey),
		"the sun lobe sits on the sky's Hollow Sun, the key on its bearing")

	# 3. an open map: its backdrop planet fills
	w.queue_free()
	await process_frame
	var op_view := _scenario(6260, "standard", "belt")
	w = _build(st, op_view, 6260)
	_aim_camera(st, w._center)
	info = _report("open map (backdrop planet)", w, st)
	check(info.get("kind") == "planet" and w._planet_dir != Vector3.ZERO, "an open map's backdrop planet gives the fill")
	check(_planet_fill_ok(fill, st["key"], w._planet_dir), "the fill comes from the backdrop planet's side, away from the key")
	check(_toward(fill).y >= -LOOK.FILL_DIR.normalized().y - 1e-4,
		"the backdrop planet's fill comes from above the board, never from below (Neon r2)")
	check(absf(fill.light_energy - (st["key"] as DirectionalLight3D).light_energy * float(LOOK.v2_of("fill"))) < 1e-4,
		"the fill keeps its calibrated share")
	# with no planet at all the calibrated rig is untouched
	var bare := LOOK.landmark_rig(st["key"], {"kind": "open"})
	print("no landmark: key toward %s, fill toward %s, colour %s" % [_v(_toward(st["key"])), _v(_toward(fill)), _c(fill.light_color)])
	check(bare["kind"] == "open" and fill.light_color == LOOK.FILL_COL and _toward(fill).is_equal_approx(-LOOK.FILL_DIR.normalized()),
		"a board with no landmark keeps the calibrated fill")
	check(is_equal_approx(rim.light_color.r, (LOOK.RIM["color"] as Color).r), "and the plain rim colour")
	w.queue_free()

	# post effects: Look.POST_FX_ON on by default in Forward+ with one off switch each; the approved ones wait for their PC
	# look (Neon blocker 8), LENSING and DECALS for Ryan's pick (the battle_post_fx_check covers the matrix)
	var windowed := func() -> String: return "Windows"
	var fwd := func() -> String: return "forward_plus"
	check(LOOK.POST_FX_ON == LOOK.POST_FX_APPROVED and LOOK.POST_FX_APPROVED == ["LUT", "DOF", "SSR", "SHOCKWAVE"],
		"the R554 approved post effects (LUT, DOF, SSR, SHOCKWAVE) are on by default in Forward+ (issue 4125)")
	for flag in ["LUT", "DOF", "SSR", "SHOCKWAVE", "LENSING", "DECALS"]:
		var saved := OS.get_environment("VS_BATTLE_" + flag)
		OS.unset_environment("VS_BATTLE_" + flag)
		var dflt := LOOK.post_fx_enabled(flag, windowed, fwd)
		OS.set_environment("VS_BATTLE_" + flag, "0" if flag in LOOK.POST_FX_ON else "1")
		var flipped := LOOK.post_fx_enabled(flag, windowed, fwd)
		if saved == "":
			OS.unset_environment("VS_BATTLE_" + flag)
		else:
			OS.set_environment("VS_BATTLE_" + flag, saved)
		check(dflt == (flag in LOOK.POST_FX_ON) and flipped != dflt, flag + (" is on, and =0 turns it off" if dflt else " is opt in, and =1 turns it on"))
	# the flagship podium's far DoF keeps its opt-in default outside the battle (Artoo on PR 3089)
	var dof_saved := OS.get_environment("VS_BATTLE_DOF")
	OS.unset_environment("VS_BATTLE_DOF")
	var podium_default := LOOK.post_fx_opt_in("DOF", windowed, fwd)
	OS.set_environment("VS_BATTLE_DOF", "1")
	var podium_on := LOOK.post_fx_opt_in("DOF", windowed, fwd)
	if dof_saved == "":
		OS.unset_environment("VS_BATTLE_DOF")
	else:
		OS.set_environment("VS_BATTLE_DOF", dof_saved)
	var podium_src := FileAccess.get_file_as_string("res://ui/campaign/flagship_podium.gd")
	check(not podium_default and podium_on and podium_src.contains('Look.post_fx_opt_in("DOF")')
		and not podium_src.contains('Look.post_fx_enabled("DOF")'),
		"the flagship podium's far DoF stays opt in (VS_BATTLE_DOF=1)")

	# gas over a hull: today's crisp cut by default; the wisp test (Ryan, Dec 6 15:42) only with VS_GAS_WISPS=1
	for pair in [["nebula", LIV.GAS_SHADER], ["storm", ION.CARDS]]:
		var code: String = pair[1]
		check(code.contains("uniform float hull_wisp_cap = 0.0;") and code.contains("if (over_hull > 0.5 && hull_wisp_cap <= 0.0) { discard; }"),
			str(pair[0]) + " gas keeps the hard cut over hulls by default (RULEBOOK 10.4)")
		check(code.contains("min(") and code.contains("hull_wisp_cap), over_hull)"), str(pair[0]) + " gas has the capped wisp for the test")
	var saved_w := OS.get_environment("VS_GAS_WISPS")
	OS.unset_environment("VS_GAS_WISPS")
	var off := LIV.wisps_on()
	OS.set_environment("VS_GAS_WISPS", "1")
	var on := LIV.wisps_on()
	if saved_w == "":
		OS.unset_environment("VS_GAS_WISPS")
	else:
		OS.set_environment("VS_GAS_WISPS", saved_w)
	check(not off and on, "the wisps are off by default and VS_GAS_WISPS=1 turns them on")
	var stack := int(LIV.HULL_WISP_STACK)
	var stacked := 1.0 - pow(1.0 - maxf(float(LIV.HULL_WISP["gas"]), float(LIV.HULL_WISP["storm"])), stack)
	check(stacked <= 0.18, "%d stacked gas cards over a hull stay at or under 0.18 alpha (%.3f; Neon r1 saw 0.14 each stack to 0.53)" % [stack, stacked])
	print("landmark light probe: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)
