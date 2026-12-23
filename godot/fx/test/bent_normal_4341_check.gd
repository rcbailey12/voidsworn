extends SceneTree
# Issue 4341 (Refs #4255): headless regression check for Godot 4.5+ bent normal map plumbing.
# Verifies:
#   1. Exact Godot 4.7.2 StandardMaterial3D / ORMMaterial3D bent-normal properties and constants.
#   2. look_bent_normal.gd sibling path derivation, graceful no-op when absent (zero engine errors),
#      VS_BENT_NORMALS=0 toggle, explicit path override, and external PNG binding + clear().
#   3. fx_hull.gd damaged-hull shader compilation with bent normal ON and OFF (zero shader errors),
#      exact parity when disabled (no BENT_NORMAL_MAP token, unchanged EXTERIOR / exterior_alpha_code /
#      _damage_code), back-face BENT_NORMAL_MAP reset, LOOK.ao_floor preservation, and wreck/power-down
#      derivative compatibility.
#   4. Zero late shaders (HULL.late_shader_count() == 0) for both plain and bent-normal hulls once warmed.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BN := preload("res://render/look_bent_normal.gd")
const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")


class ErrorCapture:
	extends Logger
	var errors: Array[String] = []

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		if error_type == ERROR_TYPE_ERROR or error_type == ERROR_TYPE_SHADER or error_type == ERROR_TYPE_SCRIPT:
			errors.append("%s: %s" % [code, rationale])


var failures := 0
var logger := ErrorCapture.new()
var temp_dir := ""


func _init() -> void:
	GUARD.arm(self, "bent_normal_4341_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _make_dummy_tex(col: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _check_godot_47_api() -> void:
	var props := {}
	for p in ClassDB.class_get_property_list("StandardMaterial3D"):
		props[str(p["name"])] = true
	_check(props.has("bent_normal_enabled") and props.has("bent_normal_texture"),
		"StandardMaterial3D exposes native bent_normal_enabled and bent_normal_texture")
	_check(BaseMaterial3D.TEXTURE_BENT_NORMAL == 18 and BaseMaterial3D.FEATURE_BENT_NORMAL_MAPPING == 12,
		"BaseMaterial3D exposes TEXTURE_BENT_NORMAL and FEATURE_BENT_NORMAL_MAPPING constants")
	var sm := StandardMaterial3D.new()
	var om := ORMMaterial3D.new()
	var tex := _make_dummy_tex(Color(0.5, 0.5, 1.0, 1.0))
	_check(not sm.bent_normal_enabled and sm.bent_normal_texture == null,
		"StandardMaterial3D starts with bent normals disabled")
	_check(BN.bind(sm, tex, "res://assets/ships/V15_37/V15_37_bent_normal.png"),
		"BN.bind() binds tangent-space bent normal onto StandardMaterial3D")
	_check(sm.bent_normal_enabled and sm.bent_normal_texture == tex and sm.get_feature(BaseMaterial3D.FEATURE_BENT_NORMAL_MAPPING) and sm.get_texture(BaseMaterial3D.TEXTURE_BENT_NORMAL) == tex,
		"StandardMaterial3D feature and texture slot reflect bound bent normal")
	_check(BN.bind(om, tex), "BN.bind() binds tangent-space bent normal onto ORMMaterial3D")
	_check(om.bent_normal_enabled and om.bent_normal_texture == tex,
		"ORMMaterial3D exposes bound bent normal")
	BN.clear(sm)
	_check(not sm.bent_normal_enabled and sm.bent_normal_texture == null and not sm.has_meta(BN.META_PATH),
		"BN.clear() cleanly unbinds bent normal and metadata")


func _check_loader_paths_and_noop() -> void:
	_check(BN.candidate_path("res://assets/ships/V15_37/V15_37_orm.png") == "res://assets/ships/V15_37/V15_37_bent_normal.png",
		"candidate_path maps *_orm.png to *_bent_normal.png")
	_check(BN.candidate_path("res://assets/ships/V15_37/V15_37_parts_orm.png") == "res://assets/ships/V15_37/V15_37_parts_bent_normal.png",
		"candidate_path maps *_parts_orm.png to *_parts_bent_normal.png")
	_check(BN.candidate_path("res://assets/ships/C14s_23/C14s_23_ao.png") == "res://assets/ships/C14s_23/C14s_23_bent_normal.png",
		"candidate_path maps *_ao.png to *_bent_normal.png")
	_check(BN.candidate_path("res://assets/ships/C14s_23/C14s_23_normal.png") == "res://assets/ships/C14s_23/C14s_23_bent_normal.png",
		"candidate_path maps *_normal.png to *_bent_normal.png")
	_check(BN.candidate_path("") == "" and BN.candidate_path("res://gen/V15_37.scn::Texture2D_1") == "",
		"candidate_path returns empty for empty or embedded sub-resource paths")

	var err_before := logger.errors.size()
	var missing_mat := StandardMaterial3D.new()
	missing_mat.set_meta(BN.META_OVERRIDE, "res://assets/ships/nonexistent_4341/missing_bent_normal.png")
	_check(not BN.apply(missing_mat) and not missing_mat.bent_normal_enabled and missing_mat.bent_normal_texture == null,
		"BN.apply() is a clean no-op when res:// bent normal is absent")
	var empty_mat := StandardMaterial3D.new()
	_check(not BN.apply(empty_mat) and not empty_mat.bent_normal_enabled,
		"BN.apply() is a clean no-op on a material with no textures")
	_check(logger.errors.size() == err_before,
		"absent bent normal triggers zero engine or No loader found errors (%s)" % [logger.errors.slice(err_before)])

	# External PNG load test in OS.get_temp_dir() (never touches user:// or res://).
	temp_dir = OS.get_temp_dir().path_join("vs_bent_normal_4341_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(temp_dir)
	var png_path := temp_dir.path_join("V15_37_bent_normal.png")
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.62, 0.54, 0.98, 1.0))
	var save_err := img.save_png(png_path)
	_check(save_err == OK, "wrote temporary bent normal PNG in OS temp dir")

	var ext_mat := StandardMaterial3D.new()
	ext_mat.set_meta(BN.META_OVERRIDE, png_path)
	OS.set_environment(BN.ENV_TOGGLE, "0")
	_check(not BN.apply(ext_mat) and not ext_mat.bent_normal_enabled,
		"VS_BENT_NORMALS=0 disables bent normal loading for A/B captures")
	OS.unset_environment(BN.ENV_TOGGLE)

	var host := Node3D.new()
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.material = ext_mat
	mi.mesh = box
	host.add_child(mi)
	var bound_count := BN.apply_tree(host)
	_check(bound_count == 1 and BN.is_bound(ext_mat) and ext_mat.get_meta(BN.META_PATH, "") == png_path,
		"BN.apply_tree() loads and binds external bent normal PNG onto active hull material")
	host.free()


func _check_fx_hull_shader_parity() -> void:
	var err_before := logger.errors.size()
	var plain_ext := HULL.EXTERIOR
	var plain_alpha := HULL.exterior_alpha_code()
	_check(not plain_ext.contains("BENT_NORMAL_MAP") and not plain_ext.contains("hull_bent_normal"),
		"plain EXTERIOR shader stays completely free of BENT_NORMAL_MAP tokens")
	_check(not plain_alpha.contains("BENT_NORMAL_MAP") and not plain_alpha.contains("hull_bent_normal"),
		"plain exterior_alpha_code() stays completely free of BENT_NORMAL_MAP tokens")

	var bn_ext := HULL.exterior_bent_normal_code(false)
	var bn_alpha := HULL.exterior_bent_normal_code(true)
	_check(bn_ext.contains("uniform sampler2D hull_bent_normal : hint_normal") and bn_ext.contains("uniform bool hull_has_bent_normal = false;") and bn_ext.contains("BENT_NORMAL_MAP = hull_has_bent_normal ? texture(hull_bent_normal, UV).rgb : vec3(0.5, 0.5, 1.0);"),
		"exterior_bent_normal_code(false) patches uniforms and BENT_NORMAL_MAP assignment")
	_check(bn_alpha.contains("ALPHA = hull_albedo.a * texture(hull_color, UV).a;") and bn_alpha.contains("BENT_NORMAL_MAP = hull_has_bent_normal"),
		"exterior_bent_normal_code(true) preserves ALPHA and BENT_NORMAL_MAP together")

	# Damaged hull WITHOUT bent normal (exact parity for all 51 existing ships).
	var ao_tex := _make_dummy_tex(Color(0.3, 0.7, 0.8, 1.0))
	var plain_src := StandardMaterial3D.new()
	plain_src.disable_fog = true
	plain_src.ao_enabled = true
	plain_src.ao_texture = ao_tex
	plain_src.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	LOOK.ao_floor(plain_src)

	var plain_dmg := HULL.damage_material(plain_src, Transform3D.IDENTITY, {}, 9.5)
	_check(plain_dmg != null and plain_dmg.shader != null, "damaged hull compiles cleanly with bent normal OFF")
	_check(not plain_dmg.shader.code.contains("BENT_NORMAL_MAP") and not plain_dmg.shader.code.contains("hull_bent_normal"),
		"damaged hull shader omits BENT_NORMAL_MAP and back-face reset when bent normal is OFF")
	var plain_uniforms := plain_dmg.shader.get_shader_uniform_list().map(func(u): return str(u["name"]))
	_check(not plain_uniforms.has("hull_has_bent_normal") and not plain_uniforms.has("hull_bent_normal"),
		"damaged hull uniform list stays unchanged when bent normal is OFF")

	# Edge case: bent_normal_enabled = true with null texture must stay on plain shader (no BENT_NORMAL_MAP_USED leak).
	var half_src := StandardMaterial3D.new()
	half_src.disable_fog = true
	half_src.bent_normal_enabled = true
	half_src.bent_normal_texture = null
	var half_dmg := HULL.damage_material(half_src, Transform3D.IDENTITY, {}, 9.5)
	_check(half_dmg.shader == plain_dmg.shader,
		"bent_normal_enabled without texture falls back to plain damaged shader")

	# Damaged hull WITH bent normal (2-hull trial V15_37 / C14s_23 parity on first hit).
	var bn_tex := _make_dummy_tex(Color(0.55, 0.48, 0.99, 1.0))
	var bn_src := StandardMaterial3D.new()
	bn_src.disable_fog = true
	bn_src.ao_enabled = true
	bn_src.ao_texture = ao_tex
	bn_src.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	LOOK.ao_floor(bn_src)
	BN.bind(bn_src, bn_tex)

	var bn_dmg := HULL.damage_material(bn_src, Transform3D.IDENTITY, {}, 9.5)
	_check(bn_dmg != null and bn_dmg.shader != null, "damaged hull compiles cleanly with bent normal ON")
	_check(bn_dmg.shader.code.contains("BENT_NORMAL_MAP = hull_has_bent_normal ? texture(hull_bent_normal, UV).rgb : vec3(0.5, 0.5, 1.0);"),
		"damaged hull shader forwards BENT_NORMAL_MAP when bent normal is ON")
	_check(bn_dmg.shader.code.contains("BENT_NORMAL_MAP = vec3(0.5, 0.5, 1.0); BACKLIGHT"),
		"damaged hull shader resets BENT_NORMAL_MAP to flat on interior back faces")
	_check(bool(bn_dmg.get_shader_parameter("hull_has_bent_normal")) and bn_dmg.get_shader_parameter("hull_bent_normal") == bn_tex,
		"damaged hull material carries hull_has_bent_normal=true and exact bent_normal_texture")
	var expected_ao_ch := LOOK.ao_floor_mask(BaseMaterial3D.TEXTURE_CHANNEL_RED, float(LOOK.v2_of("ao_floor")))
	_check(bn_dmg.get_shader_parameter("hull_ao_channel") == expected_ao_ch,
		"damaged hull with bent normal preserves LOOK.ao_floor channel mask")

	# Transparent + bent normal, fixed wreck, wreck_copy_shader, and DEATH.power_material derivatives.
	var alpha_bn_src := bn_src.duplicate() as StandardMaterial3D
	alpha_bn_src.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var alpha_bn_dmg := HULL.damage_material(alpha_bn_src, Transform3D.IDENTITY, {}, 9.5)
	var fixed_wreck_bn := HULL.damage_material(bn_src, Transform3D.IDENTITY, {}, 9.5, false, true)
	var wcopy := HULL.wreck_copy_shader(bn_dmg.shader)
	var pwr := DEATH.power_material(bn_dmg.duplicate() as ShaderMaterial, true)
	_check(alpha_bn_dmg.shader.code.contains("ALPHA = ") and alpha_bn_dmg.shader.code.contains("BENT_NORMAL_MAP"),
		"transparent bent-normal damaged shader compiles cleanly")
	_check(fixed_wreck_bn.shader.code.contains("BENT_NORMAL_MAP") and wcopy != null and wcopy.code.contains("DEPTH = FRAGCOORD.z"),
		"fixed wreck and wreck_copy_shader preserve BENT_NORMAL_MAP cleanly")
	_check(pwr != null and pwr.shader != null and pwr.shader.code.contains("BENT_NORMAL_MAP"),
		"death power-down derivative preserves BENT_NORMAL_MAP cleanly")
	_check(logger.errors.size() == err_before,
		"all bent-normal shader variants compiled with zero shader errors (%s)" % [logger.errors.slice(err_before)])


func _check_late_shader_zero() -> void:
	HULL.clear_shader_cache()
	HULL.reset_late()

	var fx := FX.new()
	root.add_child(fx)
	fx.setup({"quality": "low"})
	fx.defer_initial_cuts = true

	var plain_ship := Node3D.new()
	fx.add_child(plain_ship)
	var plain_mi := MeshInstance3D.new()
	var plain_box := BoxMesh.new()
	var plain_mat := StandardMaterial3D.new()
	plain_mat.disable_fog = true
	plain_box.material = plain_mat
	plain_mi.mesh = plain_box
	plain_ship.add_child(plain_mi)
	fx.add_ship("plain_hull", plain_ship, {"faction": "sunward", "cls": "Destroyer", "meshes": [plain_mi]})

	var bn_ship := Node3D.new()
	fx.add_child(bn_ship)
	bn_ship.position.z = 16.0
	var bn_mi := MeshInstance3D.new()
	var bn_box := BoxMesh.new()
	var bn_mat := StandardMaterial3D.new()
	bn_mat.disable_fog = true
	BN.bind(bn_mat, _make_dummy_tex(Color(0.5, 0.5, 1.0, 1.0)))
	bn_box.material = bn_mat
	bn_mi.mesh = bn_box
	bn_ship.add_child(bn_mi)
	fx.add_ship("bn_hull", bn_ship, {"faction": "hullbreakers", "cls": "Destroyer", "meshes": [bn_mi]})

	await fx.prepare_battle_hulls()
	fx.manual = true
	HULL.start_late_watch()

	var healthy := {"hp": 100, "max": 100}
	fx.sync_ship("plain_hull", {"hp": 70, "maxHp": 100, "sec": {"eng": healthy, "mid": healthy, "prow": healthy}})
	fx.sync_ship("bn_hull", {"hp": 70, "maxHp": 100, "sec": {"eng": healthy, "mid": healthy, "prow": healthy}})
	fx.step(0.05)

	var plain_override := plain_mi.get_surface_override_material(0) as ShaderMaterial
	var bn_override := bn_mi.get_surface_override_material(0) as ShaderMaterial
	_check(plain_override != null and not plain_override.shader.code.contains("BENT_NORMAL_MAP"),
		"live damaged plain hull uses non-bent-normal shader")
	_check(bn_override != null and bn_override.shader.code.contains("BENT_NORMAL_MAP") and bool(bn_override.get_shader_parameter("hull_has_bent_normal")),
		"live damaged bent-normal hull preserves bent normal on first wear/damage")
	_check(HULL.late_shader_count() == 0,
		"late_shader_count == 0 after warming plain and bent-normal hulls (%s)" % [HULL.late_shader_names()])

	HULL.reset_late()
	fx.release()
	fx.queue_free()
	await process_frame


func _cleanup_temp() -> void:
	if temp_dir.is_empty():
		return
	var d := DirAccess.open(temp_dir)
	if d != null:
		for f in d.get_files():
			DirAccess.remove_absolute(temp_dir.path_join(f))
	DirAccess.remove_absolute(temp_dir)
	temp_dir = ""


func _run() -> void:
	_check_godot_47_api()
	_check_loader_paths_and_noop()
	_check_fx_hull_shader_parity()
	await _check_late_shader_zero()
	_cleanup_temp()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	OS.remove_logger(logger)
	print("BENT_NORMAL_4341 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
