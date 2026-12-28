extends SceneTree
# Issue 4993: dead_wreck.gd cold-blackout gate across all 8 derelict donors in a4_props.gd:HULKS.
const GUARD := preload("res://tools/ci/check_guard.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const HT := preload("res://render/hull_table.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const EXPECTED_DONORS := ["B20_11", "B21_11", "C14s_23", "D20_23", "H8_23", "I11_37", "I15_11", "V15_37"]
const GLOW_SHADER := "shader_type spatial;\nvoid fragment() {\n\tALBEDO = vec3(0.9);\n\tMETALLIC = 0.9;\n\tROUGHNESS = 0.1;\n\tRIM = 1.0;\n\tCLEARCOAT = 1.0;\n\tEMISSION = vec3(5.0);\n}\n"
var failures := 0
func _init() -> void:
	GUARD.arm(self, "derelict_donor_blackout_check", 180.0); process_frame.connect(_run, CONNECT_ONE_SHOT)
func _check(ok: bool, msg: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", msg])
	if not ok: failures += 1
func _make_fixture() -> Dictionary:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8); img.fill(Color(0.9, 0.2, 0.9)); var tex := ImageTexture.create_from_image(img)
	var std := StandardMaterial3D.new(); var orm := ORMMaterial3D.new(); var bmats: Array[BaseMaterial3D] = [std, orm]
	for m in bmats:
		m.albedo_color = Color(0.9, 0.82, 0.7); m.albedo_texture = tex; m.metallic_specular = 0.85; m.clearcoat_enabled = true; m.rim_enabled = true; m.anisotropy_enabled = true; m.backlight_enabled = true; m.subsurf_scatter_enabled = true
		m.emission_enabled = true; m.emission = Color(1.0, 0.65, 0.2); m.emission_energy_multiplier = 8.0; m.next_pass = StandardMaterial3D.new(); m.set_meta("look_hull", true); m.set_meta("look_baked_k", 1)
	std.metallic = 0.9; std.roughness = 0.12; std.roughness_texture = tex; orm.orm_texture = tex
	var unsh := StandardMaterial3D.new(); unsh.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; unsh.albedo_color = Color(1.0, 0.9, 0.8); var sh := ShaderMaterial.new(); sh.shader = Shader.new(); sh.shader.code = GLOW_SHADER; sh.set_meta("look_hull", true)
	var mats: Array = [std, orm, unsh, sh, null]; var mesh := ArrayMesh.new(); var arr: Array = BoxMesh.new().get_mesh_arrays()
	for i in mats.size():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		if mats[i] != null: mesh.surface_set_material(i, mats[i] as Material)
	var mi := MeshInstance3D.new(); mi.mesh = mesh; var ov := StandardMaterial3D.new(); ov.emission_enabled = true; ov.emission_energy_multiplier = 4.0; mi.material_overlay = ov
	var r := Node3D.new(); r.add_child(mi); mi.owner = r; var ps := PackedScene.new(); _check(ps.pack(r) == OK, "packed synthetic donor scene"); r.free()
	return {"ps": ps, "std": std, "orm": orm, "sh": sh}
func _cold_err(m: Material, fac: String, band: Vector2, label: String) -> String:
	if m == null or not DEAD.is_dead_material(m) or m.next_pass != null: return label + ": untagged or next_pass leak"
	for key in m.get_meta_list():
		if String(key) in DEAD.LIVE_METAS or String(key).begins_with(DEAD.LIVE_META_PREFIX): return label + ": live meta " + String(key)
	var cap: float = DEAD.metallic_cap(fac)
	if m is ShaderMaterial:
		var sm := m as ShaderMaterial; var lim: Variant = sm.get_shader_parameter(DEAD.LIMITS)
		if sm.shader == null or not (lim is Vector4) or (lim as Vector4).z > cap + 1e-5 or (lim as Vector4).y > band.y + 1e-5: return label + ": bad shader limits"
		var sc: String = sm.shader.code; var at: int = sc.rfind("dead_wreck_limits.z")
		return "" if at >= 0 and (not sc.contains("EMISSION") or (sc.contains("uniform bool cold_debris") and bool(sm.get_shader_parameter("cold_debris"))) or sc.substr(at).contains("EMISSION = vec3(0.0);")) else label + ": shader emission leak"
	if not (m is StandardMaterial3D): return label + ": unconverted " + m.get_class()
	var b := m as StandardMaterial3D
	if b.emission_enabled or not is_zero_approx(b.emission_energy_multiplier) or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED or b.clearcoat_enabled or b.rim_enabled or b.anisotropy_enabled or b.backlight_enabled or b.subsurf_scatter_enabled: return label + ": light or shine leak"
	if not b.detail_enabled or b.metallic > cap + 1e-5 or b.roughness < DEAD.ROUGHNESS - 1e-5 or b.roughness_texture != null or b.metallic_specular > DEAD.SPECULAR_MAX + 1e-5: return label + ": pbr cap breach"
	return "" if DEAD.effective_luma(DEAD.texture_mean(b), b.albedo_color) <= band.y + 1e-3 else label + ": luma above band"
func _audit_and_free(wreck: Node3D, fac: String, tag_name: String) -> void:
	_check(wreck != null, tag_name + " builds")
	if wreck == null: return
	var bad: Array[String] = []; var band: Vector2 = DEAD.hulk_band(fac); var surfaces := 0
	if not DEAD.is_dead(wreck): bad.append("root missing dead tag")
	for ln in wreck.find_children("*", "Light3D", true, false):
		if (ln as Light3D).visible and (ln as Light3D).light_energy > 0.0: bad.append("active Light3D " + String(ln.name))
	for ch in wreck.find_children("*", "MeshInstance3D", true, false):
		var mi := ch as MeshInstance3D
		if mi.mesh == null: continue
		if mi.material_overlay != null: bad.append(String(mi.name) + ": overlay leak")
		for i in (1 if mi.material_override != null else mi.mesh.get_surface_count()):
			surfaces += 1; var mat: Material = mi.material_override if mi.material_override != null else mi.get_active_material(i)
			var err := _cold_err(mat, fac, band, "%s[%d]" % [String(mi.name), i])
			if not err.is_empty(): bad.append(err)
	_check(surfaces > 0 and bad.is_empty(), "%s (%s): %d surfaces blacked out %s" % [tag_name, fac, surfaces, "; ".join(bad.slice(0, 4))]); MESH_RETIRE.detach_tree(wreck); wreck.free()
func _audit_real(code: String, fac: String) -> int:
	var stock: Dictionary = A4P.hulk_stock(code)
	if not stock.is_empty(): _audit_and_free(A4P.hulk(code, stock), fac, code + " built"); stock.clear(); return 1
	var glb := "res://assets/ships/%s/%s.glb" % [code, code]
	if not FileAccess.file_exists(glb): return 0
	var doc := GLTFDocument.new(); var st := GLTFState.new()
	var sc: Node3D = (doc.generate_scene(st) as Node3D) if doc.append_from_file(ProjectSettings.globalize_path(glb), st) == OK else null
	if sc != null:
		for ch in sc.find_children("*", "MeshInstance3D", true, false):
			var mi := ch as MeshInstance3D
			if mi.mesh == null: continue
			for i in mi.mesh.get_surface_count():
				var src := mi.get_active_material(i) as BaseMaterial3D
				if src != null: mi.set_surface_override_material(i, A4P.derelict_shared(src, fac))
		DEAD.apply(sc, fac, DEAD.hulk_band(fac))
	_audit_and_free(sc, fac, code + " glb"); return 1 if sc != null else 0
func _audit_donors() -> Vector2i:
	var donors := {}; var codes: Array = []; var reviewed: Dictionary = HT.reviewed_ships()
	for fac_k in A4P.HULKS:
		var fac := str(fac_k)
		for c_v in (A4P.HULKS[fac] as Array):
			var code := str(c_v); donors[code] = fac; codes.append(code); var row: Dictionary = reviewed.get(code, {})
			_check(not row.is_empty() and FactionIds.canon(str(row.get("faction", ""))) == fac and A4P.hulk_faction(code) == fac, "donor %s registered under %s" % [code, fac])
	codes.sort(); _check(codes == EXPECTED_DONORS and A4P.HULKS.size() == 6, "live a4_props.HULKS holds exact 8 donors across 6 factions")
	var fx := _make_fixture(); var ps := fx["ps"] as PackedScene; var real_n := 0
	for c_item in codes:
		var code := str(c_item); var fac := str(donors[code])
		_audit_and_free(A4P.hulk(code, {"scene": ps, "paint": {}}), fac, code + " synthetic"); real_n += _audit_real(code, fac)
	_check((fx["std"] as StandardMaterial3D).emission_enabled and (fx["orm"] as ORMMaterial3D).emission_enabled and (fx["std"] as StandardMaterial3D).has_meta("look_hull") and (fx["sh"] as ShaderMaterial).shader.code == GLOW_SHADER, "source live donor materials untouched"); return Vector2i(codes.size(), real_n)
func _run() -> void:
	var counts := _audit_donors(); STATIC_CACHES.clear_all()
	await process_frame
	print("DERELICT_DONOR_BLACKOUT %s: %d donors (%d real on disk), %d failures" % ["PASS" if failures == 0 else "FAIL", counts.x, counts.y, failures]); quit(0 if failures == 0 else 1)
