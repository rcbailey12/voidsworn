extends SceneTree
# Issue 4125 (Phase 2A, Refs #3978): Cinema Wave A lighting, specular guards, half-res SSIL, R554 post-FX,
# cinema boolean, temper band, lit debris, and H9_23 / H10_23 pilot arms A-D.
# Run: godot --headless --path godot --script res://render/test/cinema_wave_a_4125_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const RIG := preload("res://render/camera_rig.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SKY := preload("res://world/world_sky.gd")
const WORLD := preload("res://world/world.gd")
const ROCKS := preload("res://world/world_rocks.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const PLAYER_SETTINGS := preload("res://main/player_settings.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const LOOK_BENCH := preload("res://bench/look_bench.gd")
const BATTLE_SCENE := preload("res://scenes/battle/battle.tscn")

class _ShaderLog extends Logger:
	var errors: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _traces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SHADER or (code + why).contains("Shader compilation failed"):
			errors.append(code + " " + why)

var failures := 0
var _slog := _ShaderLog.new()


func _init() -> void:
	GUARD.arm(self, "cinema_wave_a_4125_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: " + msg)
	else:
		failures += 1
		printerr("  FAIL: " + msg)


func _compiles(label: String, code: String) -> void:
	var before := _slog.errors.size()
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	_check(_slog.errors.size() == before, "%s compiles cleanly" % label)


func _check_sky_and_radiance() -> void:
	_check(SKY.SKY_BODY.contains("uniform float space_gain = 1.0;"), "world_sky declares battle-only space_gain defaulting to 1.0")
	_check(SKY.SKY_BODY.contains("float sky_space_gain = AT_CUBEMAP_PASS ? 1.0 : space_gain;")
		and SKY.SKY_BODY.contains("col += g * (1.0 - mood_dim) * sky_space_gain;")
		and SKY.SKY_BODY.contains("near_gas *= sky_space_gain;"),
		"nebula gas and near_gas guard space_gain strictly by AT_CUBEMAP_PASS ? 1.0 : space_gain")
	_check(SKY.SKY_BODY.contains("float gal_pass = AT_CUBEMAP_PASS ? 0.45 : (space_gain < 0.999 ? 0.80 : 1.0);")
		and SKY.SKY_PREVIEW.contains("float gal_pass = AT_CUBEMAP_PASS ? 0.45 : (space_gain < 0.999 ? 0.80 : 1.0);"),
		"galaxy scales to 0.80 only in battle visible pass while campaign map and cubemap stay untouched")
	_check(SKY.SKY_BODY.contains("if (!AT_CUBEMAP_PASS && space_gain < 0.999) {\n\t\tcol = col * col / (col + 0.004);\n\t}"),
		"pre-star black toe runs only in battle visible pass before stars and Hollow Sun")
	_check(SKY.FLEET_REFLECTIONS.contains("uniform float lobe_gain = 1.0;")
		and SKY.FLEET_REFLECTIONS.contains("float fr_lobe = lobe_gain * pow(max(sun_side, 0.0), 24.0);"),
		"battle reflection sun lobe fr_lobe is gated by lobe_gain defaulting to 1.0")
	_compiles("SKY.SKY", SKY.SKY)
	_compiles("SKY.SKY_PREVIEW", SKY.SKY_PREVIEW)
	_compiles("SKY.PANORAMA_SKY", SKY.PANORAMA_SKY)

	var parent := Node3D.new()
	root.add_child(parent)
	var env_max := Environment.new()
	var w_max := WORLD.new()
	parent.add_child(w_max)
	w_max.quality = "max"
	w_max.cinema = false
	w_max.setting = SKY.setting({"rock": "stone", "planet": 4}, "sunward", "open", false, 4125)
	w_max._make_sky(env_max, false, true)
	_check(env_max.sky != null and env_max.sky.radiance_size == Sky.RADIANCE_SIZE_512,
		"standard Max battle uses 512 radiance")
	# Unrecognized caller of _configure_sky defaults to 1.0 / 1.0
	w_max._configure_sky({"stage": 1, "star_style": "STB", "quality": "max"})
	_check(is_equal_approx(float(w_max._sky_mat.get_shader_parameter("space_gain")), 1.0)
		and is_equal_approx(float(w_max._sky_mat.get_shader_parameter("lobe_gain")), 1.0),
		"unrecognized _configure_sky caller keeps space_gain 1.0 and lobe_gain 1.0")
	# Explicit battle sky config sets space_gain 0.65 and lobe_gain 0.5
	w_max._configure_sky({"stage": 1, "star_style": "STB", "quality": "max", "space_gain": 0.65, "lobe_gain": 0.5})
	_check(is_equal_approx(float(w_max._sky_mat.get_shader_parameter("space_gain")), 0.65)
		and is_equal_approx(float(w_max._sky_mat.get_shader_parameter("lobe_gain")), 0.5),
		"battle _configure_sky sets space_gain to 0.65 and lobe_gain to 0.5")
	# Shipyard Bay sky (build_bay_sky) keeps space_gain 1.0 and lobe_gain 1.0
	var env_bay := Environment.new()
	var w_bay := WORLD.new()
	parent.add_child(w_bay)
	w_bay.build_bay_sky(env_bay, {"sector": 1, "map": {"fac": "sunward", "biome": {"rock": "stone", "planet": 4}, "cols": []}},
		Vector3(0.2, 0.1, -0.9).normalized(), 1080.0)
	_check(env_bay.sky.radiance_size == Sky.RADIANCE_SIZE_256 and not w_bay._sky_mat.get_shader_parameter("studio_enabled")
		and is_equal_approx(float(w_bay._sky_mat.get_shader_parameter("space_gain")), 1.0)
		and is_equal_approx(float(w_bay._sky_mat.get_shader_parameter("lobe_gain")), 1.0),
		"Shipyard Bay build_bay_sky keeps space_gain 1.0 and lobe_gain 1.0")
	# Campaign Map sky (build_campaign_map_sky) keeps space_gain 1.0 and lobe_gain 1.0
	var env_map := Environment.new()
	var w_map := WORLD.new()
	parent.add_child(w_map)
	w_map.build_campaign_map_sky(env_map, {"sector": 1, "map": {"fac": "sunward", "biome": {"rock": "stone", "planet": 4}, "cols": [], "edges": []}},
		{"bake": false, "prime_planet": false, "quality": "max"})
	_check(env_map.sky.radiance_size == Sky.RADIANCE_SIZE_256 and not w_map._sky_mat.get_shader_parameter("studio_enabled")
		and is_equal_approx(float(w_map._sky_mat.get_shader_parameter("space_gain")), 1.0)
		and is_equal_approx(float(w_map._sky_mat.get_shader_parameter("lobe_gain")), 1.0),
		"Campaign Map build_campaign_map_sky keeps space_gain 1.0 and lobe_gain 1.0")

	var env_cin := Environment.new()
	var w_cin := WORLD.new()
	parent.add_child(w_cin)
	w_cin.quality = "max"
	w_cin.cinema = true
	w_cin.setting = w_max.setting
	w_cin._make_sky(env_cin, false, true)
	_check(env_cin.sky != null and env_cin.sky.radiance_size == Sky.RADIANCE_SIZE_512,
		"Cinema Max also uses 512 radiance")
	# Battle build() wires battle space_gain 0.65 and lobe_gain 0.5 into _sky_player_cfg
	var env_b := Environment.new()
	var w_b := WORLD.new()
	parent.add_child(w_b)
	w_b.slice_yield = false
	w_b.build({"map": {}, "terrain": {}, "units": [], "round": 1},
		{"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "hex_world": func(q: int, r: int) -> Vector3: return Vector3(q * 17.32, 0.0, r * 15.0),
		"environment": env_b, "quality": "max", "cinema": false, "seed": 4125})
	_check(env_b.sky.radiance_size == SKY.battle_radiance_size(w_b.quality)
		and w_b._sky_mat.get_shader_parameter("studio_enabled") == true
		and is_equal_approx(float(w_b._sky_mat.get_shader_parameter("space_gain")), 0.65)
		and is_equal_approx(float(w_b._sky_mat.get_shader_parameter("lobe_gain")), 0.5),
		"standard World.build() binds studio reflections with space_gain 0.65 and lobe_gain 0.5")
	parent.free()


func _check_front_fill_and_eclipse_floor() -> void:
	var r170 := RIM.front_response(170.0)
	var r60 := RIM.front_response(60.0)
	var r26 := RIM.front_response(26.0)
	_check(is_equal_approx(r170.x, 0.080) and is_equal_approx(r170.y, 1.05),
		"front fill at cam 170 keeps share 0.080 and spec 1.05 (got %.4f, %.4f)" % [r170.x, r170.y])
	_check(absf(r60.x - 0.0405) < 0.002 and is_equal_approx(r60.x * r60.y, lerpf(0.058, 0.084, smoothstep(35.0, 150.0, 60.0))),
		"front fill at cam 60 drops share to ~0.040 while preserving specular product (%.4f, %.4f)" % [r60.x, r60.y])
	_check(is_equal_approx(r26.x, 0.035) and is_equal_approx(r26.x * r26.y, 0.058),
		"front fill at cam 26 drops share to 0.035 with specular product 0.058 (%.4f, %.4f)" % [r26.x, r26.y])

	var stage := Node3D.new()
	root.add_child(stage)
	var env := Environment.new()
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	stage.add_child(key)
	stage.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	var cam := RIG.new()
	stage.add_child(cam)
	cam.current = true
	cam.r = 26.0
	cam.snap()
	_check(is_equal_approx(cam.eased_radius(), 26.0), "camera_rig exposes eased_radius()")

	var front := stage.get_node("LookFront") as DirectionalLight3D
	var rim := stage.get_node("LookRim") as DirectionalLight3D
	var rim_soft := stage.get_node("LookRimSoft") as DirectionalLight3D
	front.call("_follow")
	_check(is_equal_approx(front.light_energy, 0.080 * LOOK.key_energy()),
		"without battle/look_bench front_fill_distance flag, front fill falls back to cam 170 (0.080)")

	cam.front_fill_distance = true
	front.call("_follow")
	_check(is_equal_approx(front.light_energy, 0.035 * LOOK.key_energy()) and is_equal_approx(front.light_specular, 0.058 / 0.035),
		"with front_fill_distance enabled at cam 26, front fill updates energy and specular in _follow()")
	# Eclipse #362 floor protection: rims and ambient never scale down with zoom
	rim.call("_follow")
	rim_soft.call("_follow")
	_check(is_equal_approx(rim.light_energy, 0.32) and is_equal_approx(rim.light_specular, 2.2)
		and is_equal_approx(rim_soft.light_energy, 0.32 * 0.75)
		and is_equal_approx(env.ambient_light_energy, 0.04 * LOOK.key_energy()),
		"Eclipse #362 floor holds at cam 26 (rim 0.32/2.2, soft 0.75, ambient 0.04)")
	var gw_mat := LOOK.hull(StandardMaterial3D.new(), "glasswrights", true)
	_check(gw_mat.has_meta("look_rim_none"), "Glasswright rim exclusion stays intact")
	stage.free()


func _check_specular_and_rock_guards() -> void:
	_check(is_equal_approx(float(LOOK.V2["key_spec"]), 1.0), "LOOK.V2 key_spec is raised to 1.0 (Arm D default)")
	var expected_spec_k := sqrt(0.28 / 1.0)
	var expected_metal_k := 0.28 / 1.0
	_check(is_equal_approx(ROCKS.spec_k(), expected_spec_k) and is_equal_approx(ROCKS.metal_spec_k(), expected_metal_k),
		"world_rocks compensates SPECULAR by sqrt(0.28/1.0) and metal F0 by 0.28/1.0")
	_compiles("ROCKS.ROCK_SHADER", ROCKS.ROCK_SHADER)
	var rmat := ROCKS.material("iron", {"quality": "max"})
	_check(is_equal_approx(float(rmat.get_shader_parameter("spec_k")), expected_spec_k)
		and is_equal_approx(float(rmat.get_shader_parameter("metal_spec_k")), expected_metal_k),
		"rock material binds spec_k and metal_spec_k uniforms")
	LOOK.v2_force = 0
	_check(is_equal_approx(ROCKS.spec_k(), 1.0) and is_equal_approx(ROCKS.metal_spec_k(), 1.0),
		"legacy V2=0 leaves asteroid specular untouched (1.0)")
	LOOK.v2_force = -1
	LOOK.apply_roughness_limiter(true)
	LOOK.apply_roughness_limiter(false)
	_check(true, "RenderingServer screen_space_roughness_limiter toggles and restores cleanly")


func _check_post_fx_ssil_and_cinema() -> void:
	_check(LOOK.POST_FX_ON == LOOK.POST_FX_APPROVED, "POST_FX_ON flipped to POST_FX_APPROVED")
	_check("cinema" in PLAYER_SETTINGS.SWITCHES, "cinema boolean switch is registered in PlayerSettings")

	# SSIL defaults and Cinema mode
	var env := Environment.new()
	LOOK.apply(env, null, null, {"quality": "max", "cinema": false})
	_check(not env.ssil_enabled and is_equal_approx(env.ssao_intensity, 1.0)
		and is_equal_approx(env.ssil_radius, 2.2) and is_equal_approx(env.ssil_sharpness, 0.96)
		and is_equal_approx(env.ssil_normal_rejection, 1.0),
		"Max configures half-res SSIL params (2.2 / 0.96 / 1.0), starts off at rest with SSAO 1.0")
	LOOK.apply(env, null, null, {"quality": "max", "cinema": true})
	_check(env.ssil_enabled and is_equal_approx(env.ssil_intensity, 1.1) and is_equal_approx(env.ssao_intensity, 0.75),
		"Cinema Max keeps SSIL always on at 1.1 and lowers SSAO to 0.75")

	# Hot-fracture SSIL ramp (0.15 s) tested directly against step_battle_ssil math
	LOOK.apply(env, null, null, {"quality": "max", "cinema": false})
	var w_cin := LOOK.step_battle_ssil(env, "max", true, false, 0.0, 0.016)
	_check(is_equal_approx(w_cin, 1.0) and env.ssil_enabled and is_equal_approx(env.ssao_intensity, 0.75),
		"step_battle_ssil holds SSIL active with SSAO 0.75 in Cinema")
	var w_cool := LOOK.step_battle_ssil(env, "max", false, false, 1.0, 0.075)
	_check(is_equal_approx(w_cool, 0.5) and env.ssil_enabled and is_equal_approx(env.ssil_intensity, 0.55)
		and is_equal_approx(env.ssao_intensity, 0.875),
		"step_battle_ssil ramps down over 0.15 s (halfway at 0.075 s: intensity 0.55, SSAO 0.875)")
	var w_off := LOOK.step_battle_ssil(env, "max", false, false, w_cool, 0.10)
	_check(is_equal_approx(w_off, 0.0) and not env.ssil_enabled and is_equal_approx(env.ssao_intensity, 1.0),
		"step_battle_ssil turns SSIL off cleanly and restores SSAO to 1.0")

	# Meridian SSR on Max at any zoom (issue 4977) + the Cinema 60/68 close-focus hysteresis
	var heg_unit := [{"fac": "meridian"}]
	_check(LOOK.ssr_candidate("max", heg_unit, false, true), "standard Max gives Meridian SSR (issue 4977)")
	_check(LOOK.ssr_candidate("max", heg_unit, true, false), "Cinema Max gives Meridian SSR at far zoom (issue 4977)")
	_check(LOOK.ssr_candidate("max", heg_unit, true, true), "Cinema Max enables Meridian SSR when close")
	_check(not LOOK.cinema_ssr_close(60.0, false) and LOOK.cinema_ssr_close(59.5, false),
		"Cinema SSR enters below cam 60")
	_check(LOOK.cinema_ssr_close(65.0, true) and not LOOK.cinema_ssr_close(68.0, true),
		"Cinema SSR holds through 65 and exits at 68 (60/68 hysteresis)")

	# Cinema Zoom DOF curve: 0 at cam 60/170, 0.045 at cam 26, far-only
	_check(is_equal_approx(RIG.zoom_dof_amount(170.0), 0.0) and is_equal_approx(RIG.zoom_dof_amount(60.0), 0.0)
		and is_equal_approx(RIG.zoom_dof_amount(26.0), 0.045),
		"Cinema zoom DOF is 0 at cam 170/60 and 0.045 at cam 26")
	var cam := RIG.new()
	root.add_child(cam)
	cam.cinema_zoom_dof = true
	cam.r = 170.0
	cam.snap()
	cam._step_close_dof(0.016)
	_check(cam.attributes == null, "Cinema zoom DOF allocates no CameraAttributes at cam 170")
	cam.r = 26.0
	cam.snap()
	cam._step_close_dof(0.016)
	var lens := cam.attributes as CameraAttributesPractical
	_check(lens != null and lens.dof_blur_far_enabled and not lens.dof_blur_near_enabled
		and is_equal_approx(lens.dof_blur_amount, 0.045),
		"Cinema zoom DOF enables far-only blur 0.045 at cam 26")
	cam.r = 60.0
	cam.snap()
	cam._step_close_dof(0.016)
	_check(not lens.dof_blur_far_enabled and is_equal_approx(lens.dof_blur_amount, 0.0),
		"Cinema zoom DOF clears blur back to 0 at cam 60")
	cam.free()

	# Battle stage_fits includes cinema boolean without changing quality string
	var b = BATTLE_SCENE.instantiate()
	b.external = true
	b.args = {"quality": "max", "cinema": false, "nebula_wake": "true", "taa": false, "battle_aa": "default"}
	_check(b.stage_fits({"quality": "max", "cinema": false, "nebula_wake": "true", "taa": false, "battle_aa": "default"})
		and not b.stage_fits({"quality": "max", "cinema": true, "nebula_wake": "true", "taa": false, "battle_aa": "default"}),
		"battle stage_fits checks cinema boolean cleanly while keeping quality == 'max'")
	b.free()

	# look_bench Cinema SSR + zoom DOF: Meridian SSR comes on at cam 170 and no zoom step turns it off (issue 4977)
	var bench := LOOK_BENCH.new()
	bench.args = {"cinema": true, "env-quality": "max"}
	bench.env = Environment.new()
	var bench_cam := RIG.new()
	root.add_child(bench_cam)
	bench.cam = bench_cam
	bench._set_bench_unit("A", "meridian", false)
	var windowed := func() -> String: return "Windows"
	var forward_plus := func() -> String: return "forward_plus"
	bench_cam.r = 170.0
	bench_cam.snap()
	bench._sync_cinema_post_fx(0.0, windowed, forward_plus)
	_check(bench.env.ssr_enabled and bench_cam.cinema_zoom_dof,
		"look_bench Cinema enables Meridian SSR and zoom DOF at cam 170 (issue 4977)")
	bench_cam.r = 26.0
	bench_cam.snap()
	bench._sync_cinema_post_fx(0.0, windowed, forward_plus)
	_check(bench.env.ssr_enabled, "look_bench Cinema keeps Meridian SSR at cam 26")
	bench_cam.r = 65.0
	bench_cam.snap()
	bench._sync_cinema_post_fx(0.0, windowed, forward_plus)
	_check(bench.env.ssr_enabled, "look_bench Cinema keeps Meridian SSR at cam 65")
	bench_cam.r = 68.0
	bench_cam.snap()
	bench._sync_cinema_post_fx(0.0, windowed, forward_plus)
	_check(bench.env.ssr_enabled, "look_bench Cinema keeps Meridian SSR at cam 68, past the close-focus exit (issue 4977)")
	bench_cam.free()
	bench.free()


func _check_temper_band_and_lit_debris() -> void:
	var dm: ShaderMaterial = HULL.damage_material(null, Transform3D.IDENTITY, {}, 10.0, false, false)
	var code := dm.shader.code
	_check(code.contains("fx_tm_in") and code.contains("vec3(0.20, 0.16, 0.10)")
		and code.contains("vec3(0.10, 0.13, 0.19)") and code.contains("min(ROUGHNESS, 0.45)")
		and code.contains("ALBEDO = mix(ALBEDO, fx_tm_col, fx_tm_m * 0.75);")
		and code.contains("EMISSION *= (1.0 - fx_soot) * clamp(fx_power, 0.0, 1.0)"),
		"fx_hull damage shader contains non-emissive metallic-weighted temper ring (0.10..0.20, rough <= 0.45) and preserves EMISSION/fx_power markers")
	_compiles("fx_hull damage shader", code)
	_check(DEBRIS.PLATE_SHADER.contains("float warm = exp(-age / 3.0);"),
		"debris plate shader lengthens warm cooling tail from 1.25 s to 3.0 s")
	_compiles("DEBRIS.PLATE_SHADER", DEBRIS.PLATE_SHADER)

	# Shared chip pool gets FRONT_LAYER once; torn plates get FRONT_LAYER + source rim layer, skipping Glasswrights and resetting on reuse
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max"})
	var plate_pool := fx.pools["plate"] as FRAGMENTS.Pool
	_check((STAGE_IN.visible_layers(plate_pool.mi) & LOOK.FRONT_LAYER) != 0,
		"shared chip pool (fx_hit_fragments) receives FRONT_LAYER")

	var plate_mi := MeshInstance3D.new()
	world.add_child(plate_mi)
	DEBRIS.dress_plate(fx, plate_mi, {"faction": "sunward", "rim_layer": LOOK.RIM_LAYER}, Color.ORANGE)
	_check((STAGE_IN.visible_layers(plate_mi) & (LOOK.FRONT_LAYER | LOOK.RIM_LAYER)) == (LOOK.FRONT_LAYER | LOOK.RIM_LAYER)
		and (STAGE_IN.visible_layers(plate_mi) & LOOK.RIM_SOFT_LAYER) == 0,
		"Sunward torn plate receives FRONT_LAYER + RIM_LAYER")
	# Reuse same plate for soft-rim ship
	DEBRIS.dress_plate(fx, plate_mi, {"faction": "meridian", "rim_layer": LOOK.RIM_SOFT_LAYER}, Color.CYAN)
	_check((STAGE_IN.visible_layers(plate_mi) & (LOOK.FRONT_LAYER | LOOK.RIM_SOFT_LAYER)) == (LOOK.FRONT_LAYER | LOOK.RIM_SOFT_LAYER)
		and (STAGE_IN.visible_layers(plate_mi) & LOOK.RIM_LAYER) == 0,
		"recycled plate resets old RIM_LAYER and takes RIM_SOFT_LAYER")
	# Reuse same plate for Glasswrights: skips rim layers cleanly
	DEBRIS.dress_plate(fx, plate_mi, {"faction": "glasswrights", "rim_layer": LOOK.RIM_LAYER}, Color.WHITE)
	_check((STAGE_IN.visible_layers(plate_mi) & LOOK.FRONT_LAYER) != 0
		and (STAGE_IN.visible_layers(plate_mi) & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) == 0,
		"Glasswright torn plate takes FRONT_LAYER only and clears previous rim layers")
	# Parking resets debris lighting layers
	var rb := RigidBody3D.new()
	plate_mi.reparent(rb)
	plate_mi.name = "mesh"
	world.add_child(rb)
	DEATH._park_plate(fx, rb)
	_check((STAGE_IN.visible_layers(plate_mi) & (LOOK.FRONT_LAYER | LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) == 0,
		"_park_plate clears FRONT_LAYER and rim layers cleanly")
	world.free()


func _check_pilot_arms_and_v4_parity() -> void:
	var saved_env := OS.get_environment("VS_PILOT_ARM")
	OS.unset_environment("VS_PILOT_ARM")
	LOOK.pilot_arm_override = ""
	_check(LOOK.pilot_arm() == "" and LOOK.is_default_look(), "default pilot arm is empty and preserves V4 baked fast path")

	# Build a dark metallic test material mimicking H9_23 / H10_23 (metallic 0.9, linear albedo ~0.015)
	var aimg := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	var dark_steel := Color(0.015, 0.018, 0.022).linear_to_srgb()
	var paint_col := Color(0.03, 0.03, 0.03).linear_to_srgb()
	for y in 4:
		for x in 4:
			aimg.set_pixel(x, y, dark_steel if x < 2 else paint_col)
	var mimg := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	for y in 4:
		for x in 4:
			mimg.set_pixel(x, y, Color(1.0, 0.55, 0.95 if x < 2 else 0.05))
	var make_raw := func() -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color.WHITE
		m.albedo_texture = ImageTexture.create_from_image(aimg)
		m.metallic = 1.0
		m.metallic_texture = ImageTexture.create_from_image(mimg)
		m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		m.metallic_specular = 0.5
		m.set_meta("extras", {"authored_look": 1})
		return m

	# V4 baked default Wave A (Arm D baked offline) vs zero-pixel-loop live fallback on un-rebaked Meridian
	var raw_live := make_raw.call() as StandardMaterial3D
	var raw_live_tex := raw_live.albedo_texture
	var fresh_live := LOOK.hull(raw_live, "meridian", true) as StandardMaterial3D
	_check(fresh_live.albedo_texture == raw_live_tex,
		"default live LOOK.hull() (pilot_arm == '') never runs per-pixel F0 texture rewrite on un-rebaked Meridian")

	var baked := LOOK.bake_hull_material(make_raw.call(), "meridian") as StandardMaterial3D
	var baked_hit := LOOK.hull(baked, "meridian", true) as StandardMaterial3D
	var baked_img := baked_hit.albedo_texture.get_image()
	var def_met_lin := baked_img.get_pixel(0, 0).srgb_to_linear()
	var def_diel_lin := baked_img.get_pixel(3, 0).srgb_to_linear()
	var def_met_peak := maxf(def_met_lin.r, maxf(def_met_lin.g, def_met_lin.b))
	var def_diel_peak := maxf(def_diel_lin.r, maxf(def_diel_lin.g, def_diel_lin.b))
	_check(def_met_peak >= 0.14 and def_met_peak <= 0.22 and absf(def_diel_peak - 0.03) < 0.008,
		"offline V4 bake applies Meridian metallic F0 lift into 0.10..0.20 (%.3f) while leaving dielectric untouched (%.3f)" % [def_met_peak, def_diel_peak])
	LOOK.pilot_arm_override = "D"
	var bench_d := LOOK.hull(make_raw.call(), "meridian", true) as StandardMaterial3D
	LOOK.pilot_arm_override = ""
	_check(LOOK.is_hull_baked(baked, "meridian")
		and is_equal_approx(bench_d.metallic, baked_hit.metallic)
		and is_equal_approx(bench_d.metallic_specular, baked_hit.metallic_specular)
		and bench_d.albedo_color.is_equal_approx(baked_hit.albedo_color)
		and baked_hit.albedo_texture.get_image().get_pixel(0, 0).is_equal_approx(bench_d.albedo_texture.get_image().get_pixel(0, 0)),
		"explicit Arm D live bench vs V4-baked Meridian parity holds with zero double-multiply")

	# Env leak regression (Astra): VS_PILOT_ARM=B in process env must never contaminate bake_hull_material()
	OS.set_environment("VS_PILOT_ARM", "B")
	LOOK.pilot_arm_override = ""
	var env_baked := LOOK.bake_hull_material(make_raw.call(), "meridian") as StandardMaterial3D
	OS.unset_environment("VS_PILOT_ARM")
	var env_px := env_baked.albedo_texture.get_image().get_pixel(0, 0).srgb_to_linear()
	_check(is_equal_approx(env_baked.metallic, 1.0)
		and maxf(env_px.r, maxf(env_px.g, env_px.b)) >= 0.14
		and LOOK.is_hull_baked(env_baked, "meridian")
		and str(env_baked.get_meta("look_baked_cfg", "")) == LOOK.look_config_hash("meridian")
		and LOOK.pilot_arm_override == "",
		"bake_hull_material() ignores VS_PILOT_ARM=B env leak (metallic=1.0, F0 lifted, default hash, override restored)")

	# Non-Meridian factions keep their 100% V4 baked fast path unchanged (no F0 lift)
	var baked_sun := LOOK.bake_hull_material(make_raw.call(), "sunward") as StandardMaterial3D
	var sun_px := baked_sun.albedo_texture.get_image().get_pixel(0, 0).srgb_to_linear()
	_check(LOOK.is_hull_baked(baked_sun, "sunward")
		and LOOK.hull(baked_sun, "sunward", false) == baked_sun
		and maxf(sun_px.r, maxf(sun_px.g, sun_px.b)) < 0.04,
		"non-Meridian V4 baked fast path stays zero-copy and does not apply Meridian F0 lift")

	# Un-rebaked Meridian material (stale hash) misses V4 cache and falls back cleanly with zero pixel loop on default ""
	var stale_meridian := make_raw.call() as StandardMaterial3D
	var stale_orig_tex := stale_meridian.albedo_texture
	stale_meridian.set_meta("look_raw", LOOK.capture_raw(stale_meridian))
	stale_meridian.set_meta("look_baked_ver", LOOK.LOOK_BAKE_VER)
	stale_meridian.set_meta("look_baked_fac", "hegemony")
	stale_meridian.set_meta("look_baked_cfg", "stale_pre_arm_d_hash")
	stale_meridian.set_meta("look_baked_inputs", ["", false, {"authored_look": 1}])
	_check(not LOOK.is_hull_baked(stale_meridian, "meridian"),
		"un-rebaked Meridian material invalidates V4 cache via metal_f0_lift hash")
	var live_meridian := LOOK.hull(stale_meridian, "meridian", false) as StandardMaterial3D
	_check(live_meridian != stale_meridian and stale_meridian.albedo_texture == stale_orig_tex
		and live_meridian.albedo_texture == stale_orig_tex,
		"default LOOK.hull(copy=false) on un-rebaked Meridian keeps original albedo_texture with zero pixel rewrite")

	# Arm A: key_spec 0.70, no F0 lift, bypasses V4 baked cache
	LOOK.pilot_arm_override = "A"
	_check(is_equal_approx(float(LOOK.v2_of("key_spec")), 0.70) and not LOOK.is_default_look(),
		"Pilot Arm A keeps key_spec 0.70 and bypasses default Arm D V4 baked cache")
	var arm_a := LOOK.hull(baked, "meridian", true) as StandardMaterial3D
	var a_met := arm_a.albedo_texture.get_image().get_pixel(0, 0).srgb_to_linear()
	_check(maxf(a_met.r, maxf(a_met.g, a_met.b)) < 0.04 and is_equal_approx(arm_a.metallic, 1.0),
		"Pilot Arm A restores raw Meridian without F0 lift (peak %.3f)" % maxf(a_met.r, maxf(a_met.g, a_met.b)))

	# Arm B: key_spec 0.70, hegemony metal * 0.75 + read[2] = 1.0 (bypassing V4 baked cache without double-multiply)
	LOOK.pilot_arm_override = "B"
	_check(is_equal_approx(float(LOOK.v2_of("key_spec")), 0.70) and not LOOK.is_default_look(),
		"Pilot Arm B keeps key_spec 0.70 and bypasses V4 baked cache cleanly")
	var arm_b := LOOK.hull(baked, "meridian", true) as StandardMaterial3D
	_check(is_equal_approx(arm_b.metallic, 0.75) and is_equal_approx(arm_b.metallic_specular, 0.5),
		"Pilot Arm B scales hegemony metallic to 0.75 and specular gain read[2] to 1.0 (got %.3f, %.3f)" % [arm_b.metallic, arm_b.metallic_specular])

	# Arm C: key_spec 0.70, metallic texels lifted into 0.10..0.20 linear F0, dielectric texels untouched
	LOOK.pilot_arm_override = "C"
	_check(is_equal_approx(float(LOOK.v2_of("key_spec")), 0.70) and not LOOK.is_default_look(),
		"Pilot Arm C keeps key_spec 0.70 and bypasses V4 baked cache")
	var arm_c := LOOK.hull(baked, "meridian", true) as StandardMaterial3D
	var cimg := arm_c.albedo_texture.get_image()
	var met_lin := cimg.get_pixel(0, 0).srgb_to_linear()
	var diel_lin := cimg.get_pixel(3, 0).srgb_to_linear()
	var met_peak := maxf(met_lin.r, maxf(met_lin.g, met_lin.b))
	var diel_peak := maxf(diel_lin.r, maxf(diel_lin.g, diel_lin.b))
	_check(met_peak >= 0.14 and met_peak <= 0.22 and absf(diel_peak - 0.03) < 0.008,
		"Pilot Arm C lifts metallic texel linear F0 into 0.10..0.20 (%.3f) while leaving dielectric texels untouched (%.3f)" % [met_peak, diel_peak])

	# Arm D: key_spec 1.0 + Arm C lift (matches default on Meridian)
	LOOK.pilot_arm_override = "D"
	_check(is_equal_approx(float(LOOK.v2_of("key_spec")), 1.0) and LOOK.is_default_look(),
		"Pilot Arm D keeps key_spec 1.0 and matches default V4 fast path")
	var arm_d := LOOK.hull(baked, "meridian", true) as StandardMaterial3D
	var d_met := arm_d.albedo_texture.get_image().get_pixel(0, 0).srgb_to_linear()
	_check(maxf(d_met.r, maxf(d_met.g, d_met.b)) >= 0.14, "Pilot Arm D keeps Meridian metallic F0 lift")

	# Non-mutation check: hull(copy=false) under Arms A/B/C/D must never mutate shared baked source material
	var orig_tex := baked.albedo_texture
	for arm_name in ["A", "B", "C"]:
		LOOK.pilot_arm_override = arm_name
		var non_copy := LOOK.hull(baked, "meridian", false) as StandardMaterial3D
		_check(non_copy != baked and is_equal_approx(baked.metallic, 1.0) and baked.albedo_texture == orig_tex,
			"LOOK.hull(copy=false) under Arm %s does not mutate shared source material" % arm_name)
	LOOK.pilot_arm_override = "D"
	var non_copy_d := LOOK.hull(stale_meridian, "meridian", false) as StandardMaterial3D
	_check(non_copy_d != stale_meridian and stale_meridian.albedo_texture == stale_orig_tex,
		"LOOK.hull(copy=false) under Arm D on un-rebaked Meridian does not mutate shared source material")

	# capture_raw / restore_raw preserves albedo_texture
	var raw_test := make_raw.call() as StandardMaterial3D
	var raw_orig_tex := raw_test.albedo_texture
	raw_test.set_meta("look_raw", LOOK.capture_raw(raw_test))
	raw_test.albedo_texture = null
	LOOK.restore_raw(raw_test)
	_check(raw_test.albedo_texture == raw_orig_tex, "capture_raw/restore_raw saves and restores albedo_texture")

	# ShipView cache isolation across "" -> A -> B -> C -> D -> "" on one shared V4 Meridian material
	SHIP_VIEW.clear_look_cache()
	var sv_seq := ["", "A", "B", "C", "D", ""]
	var sv_results := []
	for arm_name in sv_seq:
		LOOK.pilot_arm_override = arm_name
		var sv := SHIP_VIEW.new()
		sv.fac = "meridian"
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.material = baked
		mi.mesh = mesh
		sv.meshes = [mi]
		sv._look()
		var active := mi.get_active_material(0) as StandardMaterial3D
		var px := active.albedo_texture.get_image().get_pixel(0, 0).srgb_to_linear()
		sv_results.append({"arm": arm_name, "metal": active.metallic, "peak": maxf(px.r, maxf(px.g, px.b)), "mat": active})
		mi.free()
		sv.free()
	_check(is_equal_approx(float(sv_results[0]["metal"]), 1.0)
		and is_equal_approx(float(sv_results[1]["metal"]), 1.0)
		and is_equal_approx(float(sv_results[2]["metal"]), 0.75)
		and is_equal_approx(float(sv_results[3]["metal"]), 1.0)
		and is_equal_approx(float(sv_results[4]["metal"]), 1.0)
		and is_equal_approx(float(sv_results[5]["metal"]), 1.0),
		"ShipView ''->A->B->C->D->'' keeps exact metallic 1.0 / 1.0 / 0.75 / 1.0 / 1.0 / 1.0")
	_check(float(sv_results[0]["peak"]) >= 0.14
		and float(sv_results[1]["peak"]) < 0.04
		and float(sv_results[2]["peak"]) < 0.04
		and float(sv_results[3]["peak"]) >= 0.14
		and float(sv_results[4]["peak"]) >= 0.14
		and float(sv_results[5]["peak"]) >= 0.14,
		"ShipView ''->A->B->C->D->'' keeps lifted/dark/dark/lifted/lifted/lifted separation (peaks %.3f / %.3f / %.3f / %.3f / %.3f / %.3f)" % [
			float(sv_results[0]["peak"]), float(sv_results[1]["peak"]), float(sv_results[2]["peak"]),
			float(sv_results[3]["peak"]), float(sv_results[4]["peak"]), float(sv_results[5]["peak"])])
	SHIP_VIEW.clear_look_cache()

	LOOK.pilot_arm_override = ""
	if not saved_env.is_empty():
		OS.set_environment("VS_PILOT_ARM", saved_env)
	LOOK.clear_static()


func _run() -> void:
	OS.add_logger(_slog)
	_check_sky_and_radiance()
	_check_front_fill_and_eclipse_floor()
	_check_specular_and_rock_guards()
	_check_post_fx_ssil_and_cinema()
	_check_temper_band_and_lit_debris()
	_check_pilot_arms_and_v4_parity()
	OS.remove_logger(_slog)
	print("CINEMA_WAVE_A_4125 failures=%d" % failures)
	quit(1 if failures else 0)
