extends SceneTree
# Issue 4341 (Refs #4255): headless regression check for Godot 4.5+ bent normal map plumbing.
# Verifies:
#   1. Exact Godot 4.7.2 StandardMaterial3D / ORMMaterial3D bent-normal properties and constants.
#   2. look_bent_normal.gd resolution for BOTH pooled gen/tex/<hash>_c.res scenes (by hull_code +
#      material_name, stripping Blender .001/.002 turret suffixes) AND unpooled *_orm.png fixtures,
#      graceful zero-error no-op when absent, and VS_BENT_NORMALS=0 toggle.
#   3. End-to-end ShipView intact-hull hook with pooled textures (OFF vs ON toggle) feeding cleanly
#      into fx_hull.damage_material().
#   4. fx_hull.gd damaged-hull shader compilation with bent normal ON and OFF (zero shader errors),
#      exact parity when disabled (no BENT_NORMAL_MAP token, unchanged plain EXTERIOR / alpha /
#      _damage_code), back-face BENT_NORMAL_MAP reset, LOOK.ao_floor preservation, and wreck/power-down
#      derivatives.
#   5. Shader bank registration in build_assets.gd + shader_bank_manifest.txt with 100% SKEEP bank hits
#      (0 misses) on bent-normal exterior, damaged, wreck, and power-down shaders, and late_shader_count == 0.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BN := preload("res://render/look_bent_normal.gd")
const LOOK := preload("res://render/look.gd")
const SV := preload("res://render/ship_view.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const SKEEP := preload("res://render/shader_keep.gd")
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


# Write a fixture PNG using save_png_to_buffer() + FileAccess.store_buffer() so picture_provenance_tests
# stays green (raw save_png is reserved for stamped capture sheets).
func _write_fixture_png(abs_path: String, col: Color) -> bool:
	var dir := abs_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var bytes := img.save_png_to_buffer()
	if bytes.is_empty():
		return false
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.close()
	return FileAccess.file_exists(abs_path)


func _rm_tree(abs_dir: String) -> void:
	if abs_dir.is_empty() or not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.list_dir_begin()
	var item := d.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var child := abs_dir.path_join(item)
			if d.current_is_dir():
				_rm_tree(child)
			else:
				DirAccess.remove_absolute(child)
		item = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)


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


func _check_loader_paths_and_pooled_resolution() -> void:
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
	_check(BN.candidate_path("res://gen/tex/72fda761618d2d12bc81_c.res") == "",
		"candidate_path skips pooled res://gen/tex/ texture paths")

	# Suffix stripping and role classification (including Mauler C14s_23_parts.001 turrets).
	_check(BN.strip_numeric_suffix("C14s_23_parts.001") == "C14s_23_parts" and BN.strip_numeric_suffix("V15_37_hull") == "V15_37_hull",
		"strip_numeric_suffix strips Blender .001 duplicate suffixes")
	_check(BN.classify_material_role("V15_37_hull", "V15_37") == "hull" and BN.classify_material_role("C14s_23_parts.001", "C14s_23") == "parts",
		"classify_material_role recognizes hull and .001-suffixed turret parts")
	_check(BN.classify_material_role("C14s_23_glow", "C14s_23") == "" and BN.classify_material_role("C14s_23_inside_panels", "C14s_23") == "",
		"classify_material_role ignores glow and interior materials")

	# Pooled gen/tex/<hash>_c.res material resolves by (hull_code, material_name), never to gen/tex/*_bent_normal.png.
	var pooled_ao := _make_dummy_tex(Color(0.5, 0.5, 0.5, 1.0))
	pooled_ao.resource_path = "res://gen/tex/72fda761618d2d12bc81_c.res"
	var pooled_hull := StandardMaterial3D.new()
	pooled_hull.resource_name = "V15_37_hull"
	pooled_hull.ao_enabled = true
	pooled_hull.ao_texture = pooled_ao
	var pooled_candidates := BN.candidate_paths(pooled_hull, "V15_37")
	_check(pooled_candidates.has("res://assets/ships/V15_37/V15_37_bent_normal.png")
		and pooled_candidates.has("res://assets/ships/bent_normals/V15_37_bent_normal.png")
		and not Array(pooled_candidates).any(func(p: String) -> bool: return p.begins_with("res://gen/tex/")),
		"pooled gen/tex material resolves to ship asset bent-normal candidates, never gen/tex/")

	var pooled_turret := StandardMaterial3D.new()
	pooled_turret.resource_name = "C14s_23_parts.001"
	pooled_turret.ao_enabled = true
	pooled_turret.ao_texture = pooled_ao
	var turret_candidates := BN.candidate_paths(pooled_turret, "C14s_23")
	_check(turret_candidates.has("res://assets/ships/C14s_23/C14s_23_parts_bent_normal.png"),
		"pooled turret material C14s_23_parts.001 resolves to C14s_23_parts_bent_normal.png")

	# Absent bent-normal maps are a silent no-op with zero engine errors.
	var err_before := logger.errors.size()
	var missing_mat := StandardMaterial3D.new()
	missing_mat.set_meta(BN.META_OVERRIDE, "res://assets/ships/nonexistent_4341/missing_bent_normal.png")
	_check(not BN.apply(missing_mat) and not missing_mat.bent_normal_enabled and missing_mat.bent_normal_texture == null,
		"BN.apply() is a clean no-op when res:// bent normal is absent")
	_check(not BN.apply(pooled_hull, "V15_37") and not pooled_hull.bent_normal_enabled,
		"BN.apply() is a clean no-op on pooled material when no bent normal asset exists")
	_check(logger.errors.size() == err_before,
		"absent bent normal triggers zero engine or No loader found errors (%s)" % [logger.errors.slice(err_before)])


func _check_ship_view_intact_hook_and_toggle() -> void:
	temp_dir = OS.get_temp_dir().path_join("vs_bent_normal_4341_%d" % Time.get_ticks_usec())
	var hull_png := temp_dir.path_join("C14s_23/C14s_23_bent_normal.png")
	var parts_png := temp_dir.path_join("C14s_23/C14s_23_parts_bent_normal.png")
	_check(_write_fixture_png(hull_png, Color(0.62, 0.54, 0.98, 1.0)) and _write_fixture_png(parts_png, Color(0.45, 0.56, 0.99, 1.0)),
		"wrote temporary bent normal fixtures in OS temp dir via buffer write")

	# Build a ShipView fixture with real-style pooled gen/tex/*_c.res textures + .001 turret material.
	var pooled_ao := _make_dummy_tex(Color(0.35, 0.72, 0.85, 1.0))
	pooled_ao.resource_path = "res://gen/tex/64714bdd7e8855c6ae17_c.res"
	var hull_mat := StandardMaterial3D.new()
	hull_mat.resource_name = "C14s_23_hull"
	hull_mat.ao_enabled = true
	hull_mat.ao_texture = pooled_ao
	var turret_mat := StandardMaterial3D.new()
	turret_mat.resource_name = "C14s_23_parts.001"
	turret_mat.ao_enabled = true
	turret_mat.ao_texture = pooled_ao
	var glow_mat := StandardMaterial3D.new()
	glow_mat.resource_name = "C14s_23_glow"

	var sv := SV.new()
	root.add_child(sv)
	sv.set_process(false)
	sv.fac = "hullbreakers"
	sv.code = "C14s_23"
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mi_hull := MeshInstance3D.new()
	var box_hull := BoxMesh.new()
	box_hull.material = hull_mat
	mi_hull.mesh = box_hull
	sv.hull.add_child(mi_hull)
	var mi_turret := MeshInstance3D.new()
	var box_turret := BoxMesh.new()
	box_turret.material = turret_mat
	mi_turret.mesh = box_turret
	sv.hull.add_child(mi_turret)
	var mi_glow := MeshInstance3D.new()
	var box_glow := BoxMesh.new()
	box_glow.material = glow_mat
	mi_glow.mesh = box_glow
	sv.hull.add_child(mi_glow)
	sv._collect(sv.hull)

	OS.set_environment(BN.ENV_DIR, temp_dir)

	# 1. Control run: VS_BENT_NORMALS=0 must bind 0 materials through ShipView._look().
	OS.set_environment(BN.ENV_TOGGLE, "0")
	sv._look()
	var off_hull_mat := mi_hull.get_active_material(0) as BaseMaterial3D
	var off_turret_mat := mi_turret.get_active_material(0) as BaseMaterial3D
	_check(sv.bent_normal_bound == 0 and int(sv.stage_us.get("bent_normals", -1)) == 0
		and off_hull_mat != null and not off_hull_mat.bent_normal_enabled
		and off_turret_mat != null and not off_turret_mat.bent_normal_enabled,
		"ShipView._look() leaves bent normals disabled when VS_BENT_NORMALS=0")
	var off_dmg := HULL.damage_material(off_hull_mat, Transform3D.IDENTITY, {}, 9.5)
	_check(not off_dmg.shader.code.contains("BENT_NORMAL_MAP"),
		"ShipView VS_BENT_NORMALS=0 hull transitions to plain damaged shader without BENT_NORMAL_MAP")

	# 2. Treatment run: VS_BENT_NORMALS=1 binds BOTH C14s_23_hull and C14s_23_parts.001, skipping glow.
	OS.unset_environment(BN.ENV_TOGGLE)
	mi_hull.set_surface_override_material(0, null)
	mi_turret.set_surface_override_material(0, null)
	mi_glow.set_surface_override_material(0, null)
	sv._look()
	var on_hull_mat := mi_hull.get_active_material(0) as BaseMaterial3D
	var on_turret_mat := mi_turret.get_active_material(0) as BaseMaterial3D
	var on_glow_mat := mi_glow.get_active_material(0) as BaseMaterial3D
	_check(sv.bent_normal_bound == 2 and int(sv.stage_us.get("bent_normals", -1)) == 2,
		"ShipView._look() binds both pooled hull and .001 turret parts materials (bound=%d)" % sv.bent_normal_bound)
	_check(on_hull_mat != null and on_hull_mat.bent_normal_enabled and on_hull_mat.bent_normal_texture != null
		and on_turret_mat != null and on_turret_mat.bent_normal_enabled and on_turret_mat.bent_normal_texture != null
		and on_glow_mat != null and not on_glow_mat.bent_normal_enabled,
		"ShipView._look() binds bent normal textures onto intact hull + turret and skips glow")
	var on_dmg := HULL.damage_material(on_hull_mat, Transform3D.IDENTITY, {}, 9.5)
	_check(on_dmg.shader.code.contains("BENT_NORMAL_MAP") and bool(on_dmg.get_shader_parameter("hull_has_bent_normal"))
		and on_dmg.get_shader_parameter("hull_bent_normal") == on_hull_mat.bent_normal_texture,
		"ShipView bent-normal intact material flows seamlessly into damaged hull shader")

	# 3. Switching back to VS_BENT_NORMALS=0 on reused scene materials clears previously bound bent normals.
	OS.set_environment(BN.ENV_TOGGLE, "0")
	mi_hull.set_surface_override_material(0, null)
	mi_turret.set_surface_override_material(0, null)
	sv._look()
	var reset_hull_mat := mi_hull.get_active_material(0) as BaseMaterial3D
	_check(sv.bent_normal_bound == 0 and reset_hull_mat != null and not reset_hull_mat.bent_normal_enabled,
		"ShipView._look() cleanly clears loader-bound bent normals when VS_BENT_NORMALS=0 is restored")

	# 4. Round 3 regression: loader-owned dir A (red) -> dir B (blue) -> empty dir re-resolves and clears cleanly,
	#    while authored (non-loader) bindings stay preserved across directory switches.
	var dir_a := temp_dir.path_join("dir_a")
	var dir_b := temp_dir.path_join("dir_b")
	var dir_empty := temp_dir.path_join("dir_empty")
	DirAccess.make_dir_recursive_absolute(dir_empty)
	var red_col := Color(0.92, 0.16, 0.20, 1.0)
	var blue_col := Color(0.18, 0.24, 0.94, 1.0)
	_check(_write_fixture_png(dir_a.path_join("C14s_23/C14s_23_parts_bent_normal.png"), red_col)
		and _write_fixture_png(dir_b.path_join("C14s_23/C14s_23_parts_bent_normal.png"), blue_col),
		"wrote dir A (red) and dir B (blue) bent normal fixtures")

	OS.unset_environment(BN.ENV_TOGGLE)
	var switch_mat := StandardMaterial3D.new()
	switch_mat.resource_name = "C14s_23_parts.001"
	switch_mat.ao_enabled = true
	switch_mat.ao_texture = pooled_ao
	OS.set_environment(BN.ENV_DIR, dir_a)
	var ok_a := BN.apply(switch_mat, "C14s_23")
	var px_a := switch_mat.bent_normal_texture.get_image().get_pixel(0, 0) if ok_a and switch_mat.bent_normal_texture != null else Color.BLACK
	OS.set_environment(BN.ENV_DIR, dir_b)
	var ok_b := BN.apply(switch_mat, "C14s_23")
	var px_b := switch_mat.bent_normal_texture.get_image().get_pixel(0, 0) if ok_b and switch_mat.bent_normal_texture != null else Color.BLACK
	OS.set_environment(BN.ENV_DIR, dir_empty)
	var ok_empty := BN.apply(switch_mat, "C14s_23")
	_check(ok_a and px_a.r > 0.8 and px_a.b < 0.3,
		"loader binds dir A red bent normal on pooled C14s_23_parts.001")
	_check(ok_b and px_b.b > 0.8 and px_b.r < 0.3,
		"loader re-resolves dir A -> dir B to blue bent normal on same pooled material")
	_check(not ok_empty and not switch_mat.bent_normal_enabled and switch_mat.bent_normal_texture == null,
		"loader clears loader-owned binding when switching dir B -> empty dir")

	var authored_tex := _make_dummy_tex(Color(0.25, 0.85, 0.50, 1.0))
	var authored_mat := StandardMaterial3D.new()
	authored_mat.resource_name = "C14s_23_parts.001"
	BN.bind(authored_mat, authored_tex)
	OS.set_environment(BN.ENV_DIR, dir_empty)
	_check(BN.apply(authored_mat, "C14s_23") and authored_mat.bent_normal_texture == authored_tex,
		"authored (non-loader) bent normal binding stays preserved when VS_BENT_NORMAL_DIR is empty")

	# 5. Round 3 regression: ShipView._look_cache must not serve stale material across:
	#    (a) dir A -> off -> dir B, and (b) empty -> dir A on the same source material.
	var sv_ab := SV.new()
	root.add_child(sv_ab)
	sv_ab.set_process(false)
	sv_ab.fac = "hullbreakers"
	sv_ab.code = "C14s_23"
	sv_ab.hull = Node3D.new()
	sv_ab.add_child(sv_ab.hull)
	var mi_ab := MeshInstance3D.new()
	var box_ab := BoxMesh.new()
	var src_ab := StandardMaterial3D.new()
	src_ab.resource_name = "C14s_23_parts.001"
	src_ab.ao_enabled = true
	src_ab.ao_texture = pooled_ao
	box_ab.material = src_ab
	mi_ab.mesh = box_ab
	sv_ab.hull.add_child(mi_ab)
	sv_ab._collect(sv_ab.hull)

	# Sequence (a): dir A -> off -> dir B
	OS.unset_environment(BN.ENV_TOGGLE)
	OS.set_environment(BN.ENV_DIR, dir_a)
	sv_ab._look()
	var mat_a := mi_ab.get_active_material(0) as BaseMaterial3D
	var active_px_a := mat_a.bent_normal_texture.get_image().get_pixel(0, 0) if mat_a != null and mat_a.bent_normal_texture != null else Color.BLACK
	_check(sv_ab.bent_normal_bound == 1 and mat_a != null and mat_a.bent_normal_enabled and active_px_a.r > 0.8 and active_px_a.b < 0.3,
		"ShipView sequence dir A -> off -> dir B: dir A binds red active material")

	OS.set_environment(BN.ENV_TOGGLE, "0")
	mi_ab.set_surface_override_material(0, null)
	sv_ab._look()
	var mat_off := mi_ab.get_active_material(0) as BaseMaterial3D
	_check(sv_ab.bent_normal_bound == 0 and mat_off != null and not mat_off.bent_normal_enabled,
		"ShipView sequence dir A -> off -> dir B: off clears active material")

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.set_environment(BN.ENV_DIR, dir_b)
	mi_ab.set_surface_override_material(0, null)
	sv_ab._look()
	var mat_b := mi_ab.get_active_material(0) as BaseMaterial3D
	var active_px_b := mat_b.bent_normal_texture.get_image().get_pixel(0, 0) if mat_b != null and mat_b.bent_normal_texture != null else Color.BLACK
	_check(sv_ab.bent_normal_bound == 1 and mat_b != null and mat_b.bent_normal_enabled and active_px_b.b > 0.8 and active_px_b.r < 0.3,
		"ShipView sequence dir A -> off -> dir B: dir B binds fresh blue active material (no stale red cache)")

	# Sequence (b): empty -> dir A on a fresh source material
	var sv_ea := SV.new()
	root.add_child(sv_ea)
	sv_ea.set_process(false)
	sv_ea.fac = "hullbreakers"
	sv_ea.code = "C14s_23"
	sv_ea.hull = Node3D.new()
	sv_ea.add_child(sv_ea.hull)
	var mi_ea := MeshInstance3D.new()
	var box_ea := BoxMesh.new()
	var src_ea := StandardMaterial3D.new()
	src_ea.resource_name = "C14s_23_parts.001"
	src_ea.ao_enabled = true
	src_ea.ao_texture = pooled_ao
	box_ea.material = src_ea
	mi_ea.mesh = box_ea
	sv_ea.hull.add_child(mi_ea)
	sv_ea._collect(sv_ea.hull)

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.set_environment(BN.ENV_DIR, dir_empty)
	sv_ea._look()
	var mat_empty := mi_ea.get_active_material(0) as BaseMaterial3D
	_check(sv_ea.bent_normal_bound == 0 and mat_empty != null and not mat_empty.bent_normal_enabled,
		"ShipView sequence empty -> dir A: empty dir leaves active material unbound")

	OS.set_environment(BN.ENV_DIR, dir_a)
	mi_ea.set_surface_override_material(0, null)
	sv_ea._look()
	var mat_ea_on := mi_ea.get_active_material(0) as BaseMaterial3D
	var active_px_ea := mat_ea_on.bent_normal_texture.get_image().get_pixel(0, 0) if mat_ea_on != null and mat_ea_on.bent_normal_texture != null else Color.BLACK
	_check(sv_ea.bent_normal_bound == 1 and mat_ea_on != null and mat_ea_on.bent_normal_enabled and active_px_ea.r > 0.8 and active_px_ea.b < 0.3,
		"ShipView sequence empty -> dir A: switching to dir A binds red active material (no stale empty cache)")

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.unset_environment(BN.ENV_DIR)
	sv_ab.free()
	sv_ea.free()

	# 6. Round 4 regression: offline-baked hull material (LOOK.is_hull_baked == true) at non-standard
	#    1.3x scale through ShipView._look() + _detail_fit(1.3) -> LOOK.fitted() across:
	#    (a) off -> dir A, and (b) dir A -> off -> dir B, asserting zero stale cached views.
	var detail_alb := _make_dummy_tex(Color(0.8, 0.8, 0.8, 1.0))
	var detail_nrm := _make_dummy_tex(Color(0.5, 0.5, 1.0, 1.0))
	var make_baked_sv := func() -> Array:
		var b_src := StandardMaterial3D.new()
		b_src.resource_name = "C14s_23_parts.001"
		b_src.ao_enabled = true
		b_src.ao_texture = pooled_ao
		LOOK.bake_hull_material(b_src, "hullbreakers", 1.0, [detail_alb, detail_nrm, 0.5])
		var b_sv := SV.new()
		root.add_child(b_sv)
		b_sv.set_process(false)
		b_sv.fac = "hullbreakers"
		b_sv.code = "C14s_23"
		b_sv.hull = Node3D.new()
		b_sv.add_child(b_sv.hull)
		var b_mi := MeshInstance3D.new()
		var b_box := BoxMesh.new()
		b_box.material = b_src
		b_mi.mesh = b_box
		b_sv.hull.add_child(b_mi)
		b_sv._collect(b_sv.hull)
		return [b_sv, b_mi, b_src]

	# (a) Baked 1.3x: off -> dir A
	var pair_oa: Array = make_baked_sv.call()
	var sv_oa: SV = pair_oa[0]
	var mi_oa: MeshInstance3D = pair_oa[1]
	_check(LOOK.is_hull_baked(pair_oa[2], "hullbreakers"),
		"Round 4 fixture material is offline-baked (LOOK.is_hull_baked == true)")

	OS.set_environment(BN.ENV_TOGGLE, "0")
	OS.set_environment(BN.ENV_DIR, dir_a)
	sv_oa._look()
	sv_oa._detail_fit(1.3)
	var oa_off := mi_oa.get_active_material(0) as BaseMaterial3D
	_check(sv_oa.bent_normal_bound == 0 and oa_off != null and not oa_off.bent_normal_enabled,
		"Baked 1.3x off -> dir A: off draws unbound fitted material")

	OS.unset_environment(BN.ENV_TOGGLE)
	mi_oa.set_surface_override_material(0, null)
	sv_oa._look()
	sv_oa._detail_fit(1.3)
	var oa_on := mi_oa.get_active_material(0) as BaseMaterial3D
	var oa_px := oa_on.bent_normal_texture.get_image().get_pixel(0, 0) if oa_on != null and oa_on.bent_normal_texture != null else Color.BLACK
	_check(sv_oa.bent_normal_bound == 1 and oa_on != null and oa_on.bent_normal_enabled and oa_px.r > 0.8 and oa_px.b < 0.3,
		"Baked 1.3x off -> dir A: dir A draws red bent normal through LOOK.fitted() (no stale off copy)")

	# (b) Baked 1.3x: dir A -> off -> dir B
	var pair_aob: Array = make_baked_sv.call()
	var sv_aob: SV = pair_aob[0]
	var mi_aob: MeshInstance3D = pair_aob[1]

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.set_environment(BN.ENV_DIR, dir_a)
	sv_aob._look()
	sv_aob._detail_fit(1.3)
	var aob_a := mi_aob.get_active_material(0) as BaseMaterial3D
	var aob_px_a := aob_a.bent_normal_texture.get_image().get_pixel(0, 0) if aob_a != null and aob_a.bent_normal_texture != null else Color.BLACK
	_check(sv_aob.bent_normal_bound == 1 and aob_a != null and aob_a.bent_normal_enabled and aob_px_a.r > 0.8 and aob_px_a.b < 0.3,
		"Baked 1.3x dir A -> off -> dir B: dir A draws red bent normal")

	OS.set_environment(BN.ENV_TOGGLE, "0")
	mi_aob.set_surface_override_material(0, null)
	sv_aob._look()
	sv_aob._detail_fit(1.3)
	var aob_off := mi_aob.get_active_material(0) as BaseMaterial3D
	_check(sv_aob.bent_normal_bound == 0 and aob_off != null and not aob_off.bent_normal_enabled,
		"Baked 1.3x dir A -> off -> dir B: off draws unbound fitted material (no stale red copy)")

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.set_environment(BN.ENV_DIR, dir_b)
	mi_aob.set_surface_override_material(0, null)
	sv_aob._look()
	sv_aob._detail_fit(1.3)
	var aob_b := mi_aob.get_active_material(0) as BaseMaterial3D
	var aob_px_b := aob_b.bent_normal_texture.get_image().get_pixel(0, 0) if aob_b != null and aob_b.bent_normal_texture != null else Color.BLACK
	_check(sv_aob.bent_normal_bound == 1 and aob_b != null and aob_b.bent_normal_enabled and aob_px_b.b > 0.8 and aob_px_b.r < 0.3,
		"Baked 1.3x dir A -> off -> dir B: dir B draws blue bent normal (no stale red copy)")

	OS.unset_environment(BN.ENV_TOGGLE)
	OS.unset_environment(BN.ENV_DIR)
	sv_oa.free()
	sv_aob.free()
	sv.free()


func _check_fx_hull_shader_parity_and_bank() -> void:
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

	# Edge case: bent_normal_enabled = true with null texture must stay on plain shader.
	var half_src := StandardMaterial3D.new()
	half_src.disable_fog = true
	half_src.bent_normal_enabled = true
	half_src.bent_normal_texture = null
	var half_dmg := HULL.damage_material(half_src, Transform3D.IDENTITY, {}, 9.5)
	_check(half_dmg.shader == plain_dmg.shader,
		"bent_normal_enabled without texture falls back to plain damaged shader")

	# Build a fresh temporary shader bank via BUILD_ASSETS and verify 100% bank hits (0 misses) for bent-normal shaders.
	var bank_dir := temp_dir.path_join("shader_bank")
	var bank_res := BUILD_ASSETS.build_shader_bank(bank_dir)
	var errors := SHADER_BANK.manifest_errors([
		"fx_hull:exterior_bent_normal", "fx_hull:exterior_alpha_bent_normal",
		"fx_hull:dmg_opaque_bn_nofog_live", "fx_hull:dmg_alpha_bn_nofog_live",
		"fx_hull:dmg_opaque_bn_nofog_wreck", "fx_hull:dmg_opaque_bn_nofog_live_wreck_copy",
		"fx_hull:dmg_opaque_bn_nofog_live_power",
	], bank_res)
	_check(errors.is_empty(), "built bank matches manifest including bent-normal variants " + ", ".join(errors))

	SKEEP.clear_static()
	HULL.clear_shader_cache()
	SKEEP.set_bank_dir(bank_dir)

	var bn_tex := _make_dummy_tex(Color(0.55, 0.48, 0.99, 1.0))
	var bn_src := StandardMaterial3D.new()
	bn_src.disable_fog = true
	bn_src.ao_enabled = true
	bn_src.ao_texture = ao_tex
	bn_src.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	LOOK.ao_floor(bn_src)
	BN.bind(bn_src, bn_tex)

	var bn_dmg := HULL.damage_material(bn_src, Transform3D.IDENTITY, {}, 9.5)
	var alpha_bn_src := bn_src.duplicate() as StandardMaterial3D
	alpha_bn_src.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var alpha_bn_dmg := HULL.damage_material(alpha_bn_src, Transform3D.IDENTITY, {}, 9.5)
	var fixed_wreck_bn := HULL.damage_material(bn_src, Transform3D.IDENTITY, {}, 9.5, false, true)
	var wcopy := HULL.wreck_copy_shader(bn_dmg.shader)
	var pwr := DEATH.power_material(bn_dmg.duplicate() as ShaderMaterial, true)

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
	_check(alpha_bn_dmg.shader.code.contains("ALPHA = ") and alpha_bn_dmg.shader.code.contains("BENT_NORMAL_MAP"),
		"transparent bent-normal damaged shader compiles cleanly")
	_check(fixed_wreck_bn.shader.code.contains("BENT_NORMAL_MAP") and wcopy != null and wcopy.code.contains("DEPTH = FRAGCOORD.z"),
		"fixed wreck and wreck_copy_shader preserve BENT_NORMAL_MAP cleanly")
	_check(pwr != null and pwr.shader != null and pwr.shader.code.contains("BENT_NORMAL_MAP"),
		"death power-down derivative preserves BENT_NORMAL_MAP cleanly")
	_check(SKEEP.bank_hits >= 7 and SKEEP.bank_misses == 0,
		"all bent-normal exterior, damaged, alpha, wreck, and power-down shaders hit shader bank with 0 misses (hits=%d misses=%d %s)" % [
			SKEEP.bank_hits, SKEEP.bank_misses, SKEEP.miss_report()])
	_check(logger.errors.size() == err_before,
		"all bent-normal shader variants compiled with zero shader errors (%s)" % [logger.errors.slice(err_before)])

	SKEEP.clear_static()
	HULL.clear_shader_cache()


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


func _run() -> void:
	_check_godot_47_api()
	_check_loader_paths_and_pooled_resolution()
	_check_ship_view_intact_hook_and_toggle()
	_check_fx_hull_shader_parity_and_bank()
	await _check_late_shader_zero()
	_rm_tree(temp_dir)
	temp_dir = ""
	FX.clear_static()
	STATIC_CACHES.clear_all()
	OS.remove_logger(logger)
	print("BENT_NORMAL_4341 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
