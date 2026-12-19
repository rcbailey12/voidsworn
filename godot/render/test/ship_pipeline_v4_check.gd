extends SceneTree
const GUARD := preload("res://tools/ci/check_guard.gd")
# Issue 4108 (Wave 5D): Offline-Baked Ship Pipeline V4 verification.
# Proves in one self-contained headless run (zero writes to repo or user://):
#   1. Full V4 build (build_assets.gd --ships-only): bakes LOOK.hull() + canonical detail_fit +
#      imported room split into gen/ships/<code>.scn, writes gen/shields/<code>.res for shielded
#      factions only, and writes uncompressed ("RSRC") BC7/BC5 gen/tex/*.res.
#   2. 100% material parity between offline-baked LOOK.hull() and runtime LOOK.hull() across
#      authored exterior, Sunward window (p3_glow_hull), and separated interior room surfaces
#      (including HULL.interior_material_v2()), zero-duplication runtime fast path in ShipView,
#      canonical vs non-canonical detail_fit(k), and lossless fallback on V2=0 / tune / faction
#      change / stale look_baked_ver / mutated extras.
#   3. Offline shield cage gen/shields/<code>.res parity (vertex count, triangle count, bounds,
#      shield_point hit) against runtime bake_shield_geometry(), direct load without marching
#      tetrahedra, and clean fallback when missing, stale stamp, stale ver, or VS_SHIELD_LOOK=fitted.
#   4. Fast lossless in-place V3 -> V4 upgrade: RSCC -> RSRC pool texture upgrade preserves exact
#      Image format, dimensions, mipmap count, and raw bytes with zero GLB re-import, bakes
#      LOOK + rooms into existing .scn, generates gen/shields/<code>.res, and stays warm on re-run.
#   5. Bounded parallel StageIn paint priming (4 to 6 concurrent WorkerThreadPool tasks), batch
#      paint prime path, mid-flight cancel/drain with zero dangling tasks, and threaded ship scene
#      prefetch + retirement.
#   godot --headless --path godot --script res://render/test/ship_pipeline_v4_check.gd
# Prints SHIP PIPELINE V4 PASS or FAIL; exit 0 only on PASS.

const BUILDER := preload("res://render/build_assets.gd")
const LOOK := preload("res://render/look.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const SHIELD_CACHE := preload("res://fx/fx_shield_cache.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")

const SHIP_A := "ZZ4108A"   # Sunward Cruiser (shielded, multi-surface with window + interior room)
const SHIP_B := "ZZ4108B"   # Chorus Frigate (unshielded, shares albedo with A)

var fails := 0
var scratch := ""


func _init() -> void:
	GUARD.arm(self, "ship_pipeline_v4_check", 480.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _rm_tree(path: String) -> void:
	if path.is_empty():
		return
	var da := DirAccess.open(path)
	if da == null:
		return
	for f in da.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for d in da.get_directories():
		_rm_tree(path.path_join(d))
	DirAccess.remove_absolute(path)


func _pattern(seed_val: int) -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var h := hash(Vector3i(x, y, seed_val))
			img.set_pixel(x, y, Color8(h & 255, (h >> 8) & 255, (h >> 16) & 255))
	return img


func _normal_pattern() -> Image:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			var n := Vector3(sin(x * 0.4) * 0.5, cos(y * 0.3) * 0.5, 1.0).normalized()
			img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	return img


func _ao_pattern() -> Image:
	var img := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
	for y in 32:
		for x in 32:
			var v := 0.25 + 0.5 * float((x + y) % 8) / 7.0
			img.set_pixel(x, y, Color(v, v, v))
	return img


# Patches glTF JSON material & node extras into an exported GLB so build_assets sees authentic paint-stack and destruct metadata.
func _patch_glb_extras(glb_path: String, extras_by_mat: Dictionary, extras_by_node: Dictionary = {}) -> bool:
	var b := FileAccess.get_file_as_bytes(glb_path)
	if b.size() < 20 or b.decode_u32(0) != 0x46546C67 or b.decode_u32(16) != 0x4E4F534A:
		return false
	var n := b.decode_u32(12)
	var j = JSON.parse_string(b.slice(20, 20 + n).get_string_from_utf8())
	if not (j is Dictionary):
		return false
	for m in (j as Dictionary).get("materials", []):
		if not (m is Dictionary):
			continue
		var nm := str((m as Dictionary).get("name", ""))
		if extras_by_mat.has(nm):
			(m as Dictionary)["extras"] = (extras_by_mat[nm] as Dictionary).duplicate(true)
	for nd in (j as Dictionary).get("nodes", []):
		if not (nd is Dictionary):
			continue
		var nn := str((nd as Dictionary).get("name", ""))
		if extras_by_node.has(nn):
			(nd as Dictionary)["extras"] = (extras_by_node[nn] as Dictionary).duplicate(true)
	var js := JSON.stringify(j).to_utf8_buffer()
	while js.size() % 4 != 0:
		js.append(0x20)
	var rest := b.slice(20 + n)
	var head := PackedByteArray()
	head.resize(20)
	head.encode_u32(0, 0x46546C67)
	head.encode_u32(4, 2)
	head.encode_u32(8, 20 + js.size() + rest.size())
	head.encode_u32(12, js.size())
	head.encode_u32(16, 0x4E4F534A)
	var f := FileAccess.open(glb_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(head + js + rest)
	f.close()
	return true


func _write_ship_a(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_A)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_A
	var mi := MeshInstance3D.new()
	mi.name = SHIP_A.to_lower() + "_hull"
	var am := ArrayMesh.new()
	# Surface 0: exterior box with albedo + normal + AO map + authored_look extras.
	var ext_box := BoxMesh.new()
	ext_box.size = Vector3(2.4, 0.55, 0.85)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ext_box.get_mesh_arrays())
	var m_ext := StandardMaterial3D.new()
	m_ext.resource_name = "v4_ext_hull"
	m_ext.albedo_color = Color(0.72, 0.68, 0.64, 1.0)
	m_ext.metallic = 0.45
	m_ext.roughness = 0.52
	m_ext.albedo_texture = ImageTexture.create_from_image(_pattern(11))
	m_ext.normal_enabled = true
	m_ext.normal_texture = ImageTexture.create_from_image(_normal_pattern())
	m_ext.ao_enabled = true
	m_ext.ao_texture = ImageTexture.create_from_image(_ao_pattern())
	m_ext.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	am.surface_set_material(0, m_ext)
	# Surface 1: Sunward window (p3_glow_hull) preserved untouched by LOOK.hull().
	var win_box := BoxMesh.new()
	win_box.size = Vector3(0.35, 0.14, 0.90)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, win_box.get_mesh_arrays())
	var m_win := StandardMaterial3D.new()
	m_win.resource_name = "p3_glow_hull"
	m_win.albedo_color = Color(0.18, 0.14, 0.12, 1.0)
	m_win.metallic = 0.1
	m_win.roughness = 0.18
	m_win.emission_enabled = true
	m_win.emission = Color(1.0, 0.72, 0.35)
	m_win.emission_energy_multiplier = 0.62
	am.surface_set_material(1, m_win)
	# Surface 2: interior room kit separated offline by HULL.separate_imported_rooms().
	var room_box := BoxMesh.new()
	room_box.size = Vector3(0.60, 0.20, 0.30)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, room_box.get_mesh_arrays())
	var m_room := StandardMaterial3D.new()
	m_room.resource_name = "v4_room_kit"
	m_room.albedo_color = Color(0.42, 0.34, 0.28, 1.0)
	m_room.metallic = 0.65
	m_room.roughness = 0.48
	m_room.emission_enabled = true
	m_room.emission = Color(0.95, 0.45, 0.15)
	m_room.emission_energy_multiplier = 0.55
	am.surface_set_material(2, m_room)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_A + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic %s.glb" % SHIP_A)
	r.free()
	var patched := _patch_glb_extras(glb, {
		"v4_ext_hull": {"authored_look": 1, "rim_soft": 1, "rim": 0.05, "rim_tint": 0.2, "ao_light": 0.88},
		"p3_glow_hull": {"hull_surface": 1, "ps_glow": 1},
	}, {
		SHIP_A.to_lower() + "_hull": {
			"voidsworn_destruct": {
				"version": 1,
				"interior_kit": 3,
				"interior_materials": ["v4_room_kit"],
			}
		}
	})
	_check(patched, "patched authentic glTF material + destruct extras onto %s.glb" % SHIP_A)
	return glb


func _write_ship_b(ships_dir: String) -> String:
	var dir := ships_dir.path_join(SHIP_B)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Node3D.new()
	r.name = SHIP_B
	var mi := MeshInstance3D.new()
	mi.name = SHIP_B.to_lower() + "_hull"
	var am := ArrayMesh.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.6, 0.4, 0.6)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var m := StandardMaterial3D.new()
	m.resource_name = "v4_chorus_hull"
	m.albedo_color = Color(0.55, 0.50, 0.45, 1.0)
	m.metallic = 0.2
	m.roughness = 0.6
	m.albedo_texture = ImageTexture.create_from_image(_pattern(11))
	am.surface_set_material(0, m)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var glb := dir.path_join(SHIP_B + ".glb")
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	_check(doc.write_to_filesystem(st, glb) == OK, "wrote synthetic %s.glb" % SHIP_B)
	r.free()
	return glb


func _write_ships_manifest(ships_dir: String) -> void:
	var m := {
		"ships": {
			SHIP_A: {"faction": "sunward", "cls": "Cruiser", "files": {SHIP_A + ".glb": {}}},
			SHIP_B: {"faction": "chorus", "cls": "Frigate", "files": {SHIP_B + ".glb": {}}},
		}
	}
	var f := FileAccess.open(ships_dir.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m))
	f.close()


func _run_builder(ships_dir: String, gen_dir: String, env := {}) -> String:
	for k in env:
		OS.set_environment(k, str(env[k]))
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--ships-only", "--ships", ships_dir, "--gen", gen_dir]
	var out := []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	for k in env:
		OS.unset_environment(k)
	var log := "\n".join(out)
	if code != 0 or "SCRIPT ERROR" in log or "Parse Error" in log:
		printerr(log)
	_check(code == 0 and not ("SCRIPT ERROR" in log) and not ("Parse Error" in log),
		"build_assets.gd ran cleanly into %s (%s), exit %d" % [gen_dir.get_file(), env, code])
	return log


func _read_manifest(gen_dir: String) -> Dictionary:
	var p := gen_dir.path_join("manifest.json")
	if not FileAccess.file_exists(p):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Dictionary else {}


func _find_mat_by_name(root_node: Node, target_name: String) -> StandardMaterial3D:
	for mi: MeshInstance3D in root_node.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as StandardMaterial3D
			if m != null and m.resource_name == target_name:
				return m
	return null


func _same_color(a: Color, b: Color, eps := 0.002) -> bool:
	return absf(a.r - b.r) <= eps and absf(a.g - b.g) <= eps and absf(a.b - b.b) <= eps and absf(a.a - b.a) <= eps


func _same_mat_props(a: StandardMaterial3D, b: StandardMaterial3D, label: String) -> void:
	_check(a != null and b != null, "%s: both materials exist" % label)
	if a == null or b == null:
		return
	_check(_same_color(a.albedo_color, b.albedo_color), "%s: albedo_color matches (%s vs %s)" % [label, a.albedo_color, b.albedo_color])
	_check(is_equal_approx(a.metallic, b.metallic), "%s: metallic matches (%.4f vs %.4f)" % [label, a.metallic, b.metallic])
	_check(is_equal_approx(a.metallic_specular, b.metallic_specular), "%s: metallic_specular matches" % label)
	_check(is_equal_approx(a.roughness, b.roughness), "%s: roughness matches" % label)
	_check(is_equal_approx(a.ao_light_affect, b.ao_light_affect), "%s: ao_light_affect matches (%.4f vs %.4f)" % [label, a.ao_light_affect, b.ao_light_affect])
	_check(a.rim_enabled == b.rim_enabled and is_equal_approx(a.rim, b.rim) and is_equal_approx(a.rim_tint, b.rim_tint),
		"%s: rim settings match (%s %.4f %.4f vs %s %.4f %.4f)" % [label, a.rim_enabled, a.rim, a.rim_tint, b.rim_enabled, b.rim, b.rim_tint])
	_check(is_equal_approx(a.emission_energy_multiplier, b.emission_energy_multiplier),
		"%s: emission_energy matches (%.4f vs %.4f)" % [label, a.emission_energy_multiplier, b.emission_energy_multiplier])
	_check(a.disable_fog == b.disable_fog and a.texture_filter == b.texture_filter, "%s: disable_fog & texture_filter match" % label)
	_check(a.detail_enabled == b.detail_enabled and a.uv2_triplanar == b.uv2_triplanar, "%s: detail_enabled & uv2_triplanar match" % label)
	_check(a.uv2_scale.is_equal_approx(b.uv2_scale), "%s: uv2_scale matches (%s vs %s)" % [label, a.uv2_scale, b.uv2_scale])
	_check(a.normal_enabled == b.normal_enabled and absf(a.normal_scale - b.normal_scale) <= 0.005,
		"%s: normal_enabled & normal_scale match (%.4f vs %.4f)" % [label, a.normal_scale, b.normal_scale])
	_check(a.clearcoat_enabled == b.clearcoat_enabled and a.backlight_enabled == b.backlight_enabled, "%s: clearcoat/backlight flags match" % label)
	for meta in ["look_hull", "look_rim_soft", "look_rim_none", "look_detail", "fx_open_bay_trim"]:
		_check(a.get_meta(meta, null) == b.get_meta(meta, null), "%s: meta %s matches (%s vs %s)" % [label, meta, a.get_meta(meta, null), b.get_meta(meta, null)])
	_check(a.has_meta("look_ao_floor") == b.has_meta("look_ao_floor"), "%s: look_ao_floor presence matches" % label)


func _load_raw_glb_scene(glb_path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if BUILDER.append_ship_glb(doc, glb_path, st) != OK:
		return null
	return doc.generate_scene(st) as Node3D


func _make_ship_view(code: String, fac: String, cls: String, scn_path: String) -> SHIP_VIEW:
	var sv := SHIP_VIEW.new()
	sv.u = {"id": code + "_u", "code": code, "tpl": code, "faction": fac, "cls": cls, "facing": 0, "side": 0}
	sv.code = code
	sv.fac = fac
	sv.L = HT.drawn_length(code, cls)
	sv.a4 = true
	sv.hull_source = "ships"
	sv.hull_res = scn_path
	sv.hull_pivot = Node3D.new()
	sv.hull_pivot.name = "hull_pivot"
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull.name = "hull"
	sv.hull_pivot.add_child(sv.hull)
	var ps := ResourceLoader.load(scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var inst := ps.instantiate() as Node3D
	sv.hull.add_child(inst)
	sv._rooms_pending = not HULL.rooms_already_separated(sv.hull)
	if not sv._rooms_pending:
		sv._collect(sv.hull)
	sv._end_pending = true
	sv._end_pos = Vector3.ZERO
	sv._proc_was = false
	sv.set_process(false)
	return sv


func _test_look_and_ship_view(glb_a: String, scn_a: String) -> void:
	print("--- Section 2: Offline LOOK.hull() parity, zero-cost fast path, and fallback ---")
	var ps := ResourceLoader.load(scn_a, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	_check(ps != null, "baked scene loads cleanly")
	var baked_root := ps.instantiate() as Node3D
	_check(int(baked_root.get_meta("look_baked_ver", 0)) == LOOK.LOOK_BAKE_VER, "baked root carries look_baked_ver")
	_check(str(baked_root.get_meta("look_baked_fac", "")) == "voidsworn", "baked root carries look_baked_fac=voidsworn")
	_check(str(baked_root.get_meta("look_baked_hash", "")) == LOOK.look_config_hash("sunward"), "baked root carries matching look_baked_hash")
	_check(bool(baked_root.get_meta("fx_rooms_separated", false)), "baked root carries fx_rooms_separated=true")
	_check(baked_root.find_child("interior_rooms", true, false) != null, "interior_rooms was separated offline")

	# Runtime reference from raw GLB
	var raw_root := _load_raw_glb_scene(glb_a)
	_check(raw_root != null, "raw reference GLB loads")
	HULL.separate_imported_rooms(raw_root)
	var fit_k := BUILDER._canonical_fit_scale(raw_root, SHIP_A, "sunward", "Cruiser")
	var raw_ext := _find_mat_by_name(raw_root, "v4_ext_hull")
	var raw_win := _find_mat_by_name(raw_root, "p3_glow_hull")
	var raw_room := _find_mat_by_name(raw_root, "v4_room_kit")
	var ref_ext := LOOK.fitted(LOOK.hull(raw_ext, "sunward", true), fit_k) as StandardMaterial3D
	var ref_win := LOOK.hull(raw_win, "sunward", true) as StandardMaterial3D
	var ref_room := LOOK.hull(raw_room, "sunward", true) as StandardMaterial3D

	var baked_ext := _find_mat_by_name(baked_root, "v4_ext_hull")
	var baked_win := _find_mat_by_name(baked_root, "p3_glow_hull")
	var baked_room := _find_mat_by_name(baked_root, "v4_room_kit")
	_same_mat_props(baked_ext, ref_ext, "exterior hull")
	_same_mat_props(baked_win, ref_win, "sunward window")
	_same_mat_props(baked_room, ref_room, "separated interior room")

	# Check HULL.interior_material_v2() parity between offline-baked room and raw room
	var iv_raw: ShaderMaterial = HULL.interior_material_v2(raw_room, Transform3D.IDENTITY, {}, {}, 10.0)
	var iv_baked: ShaderMaterial = HULL.interior_material_v2(baked_room, Transform3D.IDENTITY, {}, {}, 10.0)
	_check(_same_color(iv_raw.get_shader_parameter("base_albedo"), iv_baked.get_shader_parameter("base_albedo")),
		"interior_material_v2 base_albedo identical on offline-baked room")
	_check(is_equal_approx(float(iv_raw.get_shader_parameter("base_metal")), float(iv_baked.get_shader_parameter("base_metal"))),
		"interior_material_v2 base_metal identical on offline-baked room")
	_check(is_equal_approx(float(iv_raw.get_shader_parameter("base_emission_energy")), float(iv_baked.get_shader_parameter("base_emission_energy"))),
		"interior_material_v2 base_emission_energy identical on offline-baked room")

	# Zero-cost fast path through ShipView
	var sv := _make_ship_view(SHIP_A, "sunward", "Cruiser", scn_a)
	get_root().add_child(sv)
	_check(not sv._rooms_pending, "ShipView skipped room split on pre-separated V4 scene")
	var ok_look := sv.setup_look(-1)
	_check(ok_look and int(sv.stage_us.get("look_baked_hits", 0)) >= 3,
		"ShipView.setup_look hit baked fast path on all surfaces (hits=%d)" % int(sv.stage_us.get("look_baked_hits", 0)))
	sv.setup_end()
	var overrides := 0
	for m in sv.meshes:
		var mi := m as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(i) != null:
				overrides += 1
	_check(overrides == 0, "ShipView bound zero surface_override_materials at canonical scale (got %d)" % overrides)
	var sv_ext := _find_mat_by_name(sv.hull, "v4_ext_hull")
	_check(sv_ext != null and LOOK.ao_floor_held(sv_ext), "ensure_ao_floor rebound AO floor on baked material at runtime")
	_check(LOOK.hull(sv_ext, "sunward", false) == sv_ext, "LOOK.hull(baked, copy=false) returns exact instance without mutation")

	# Non-canonical scale triggers detail_fit copy cleanly without mutating shared material
	var orig_uv2 := sv_ext.uv2_scale
	sv._detail_fit(fit_k * 2.0)
	var fitted_ov: StandardMaterial3D = null
	for m in sv.meshes:
		var mi := m as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var ov := mi.get_surface_override_material(i) as StandardMaterial3D
			if ov != null and ov.resource_name == "v4_ext_hull":
				fitted_ov = ov
	_check(fitted_ov != null and fitted_ov != sv_ext and fitted_ov.uv2_scale.is_equal_approx(orig_uv2 * 2.0),
		"non-canonical _detail_fit creates scaled override copy without mutating baked material")
	_check(sv_ext.uv2_scale.is_equal_approx(orig_uv2), "shared baked material uv2_scale remained untouched")

	# Seamless fallbacks on overrides / stale version / faction mismatch / mutated extras
	LOOK.v2_force = 0
	_check(not LOOK.is_hull_baked(baked_ext, "sunward"), "V2=0 bypasses baked fast path")
	var fb_v1 := LOOK.hull(baked_ext, "sunward", true) as StandardMaterial3D
	var ref_v1 := LOOK.hull(raw_ext, "sunward", true) as StandardMaterial3D
	_same_mat_props(fb_v1, ref_v1, "fallback V2=0")
	LOOK.v2_force = -1

	LOOK.tune = {"read": {"voidsworn": {"rim": 0.42}}}
	_check(not LOOK.is_hull_baked(baked_ext, "sunward"), "LOOK.tune bypasses baked fast path")
	var fb_tune := LOOK.hull(baked_ext, "sunward", true) as StandardMaterial3D
	var ref_tune := LOOK.hull(raw_ext, "sunward", true) as StandardMaterial3D
	_same_mat_props(fb_tune, ref_tune, "fallback LOOK.tune")
	LOOK.tune = {}

	_check(not LOOK.is_hull_baked(baked_ext, "meridian"), "faction mismatch bypasses baked fast path")
	var fb_fac := LOOK.hull(baked_ext, "meridian", true) as StandardMaterial3D
	var ref_fac := LOOK.hull(raw_ext, "meridian", true) as StandardMaterial3D
	_same_mat_props(fb_fac, ref_fac, "fallback faction override")

	var stale := baked_ext.duplicate() as StandardMaterial3D
	for meta in baked_ext.get_meta_list():
		stale.set_meta(meta, baked_ext.get_meta(meta))
	stale.set_meta("look_baked_ver", 0)
	_check(not LOOK.is_hull_baked(stale, "sunward"), "stale look_baked_ver bypasses baked fast path")
	var fb_stale := LOOK.fitted(LOOK.hull(stale, "sunward", true), fit_k) as StandardMaterial3D
	_same_mat_props(fb_stale, ref_ext, "fallback stale look_baked_ver")

	var mut_ex := baked_ext.duplicate() as StandardMaterial3D
	for meta in baked_ext.get_meta_list():
		mut_ex.set_meta(meta, baked_ext.get_meta(meta))
	mut_ex.set_meta("extras", {"authored_look": 1, "rim_soft": 1, "rim": 0.19, "rim_tint": 0.2, "ao_light": 0.88})
	_check(not LOOK.is_hull_baked(mut_ex, "sunward"), "mutated extras invalidates material_bake_hash")
	var fb_ex := LOOK.hull(mut_ex, "sunward", true) as StandardMaterial3D
	_check(absf(fb_ex.rim - 0.19 * float((LOOK.V2["read"]["voidsworn"] as Array)[1])) < 0.002,
		"mutated extras fallback recomputes authored rim accurately")

	sv.queue_free()
	baked_root.free()
	raw_root.free()


func _build_fx_shield_probe(scn_path: String) -> Array:
	var host := Node3D.new()
	get_root().add_child(host)
	var fx := FX.new()
	host.add_child(fx)
	var sv := _make_ship_view(SHIP_A, "sunward", "Cruiser", scn_path)
	host.add_child(sv)
	sv.setup_look(-1)
	sv.setup_end()
	var sh: FX_SHIP = FX_SHIP.new()
	sh.setup(fx, SHIP_A + "_fx", sv, {"faction": "sunward", "sh": 20, "maxSh": 20, "hp": 30, "maxHp": 30})
	return [host, fx, sv, sh]


func _clear_fx_shield_caches() -> void:
	SHIELD_CACHE.clear_prebaked_cache()
	FX_SHIP._shield_skin_arrays.clear()
	FX_SHIP._session_shield_keys.clear()


func _test_prebaked_shields(gen_dir: String, scn_a: String, shield_a: String) -> void:
	print("--- Section 3: Pre-baked gen/shields/*.res parity and fallbacks ---")
	SHIELD_CACHE.off = false
	_clear_fx_shield_caches()

	# Prebaked fast path
	var pre := _build_fx_shield_probe(scn_a)
	var sh_pre: FX_SHIP = pre[3]
	var mesh_pre: ArrayMesh = sh_pre._shield_mi.mesh as ArrayMesh
	_check(sh_pre.shield_from_prebake, "FxShip loaded gen/shields/%s.res via prebake fast path" % SHIP_A)
	_check(mesh_pre != null and mesh_pre.get_surface_count() == 1, "prebaked shield produced valid ArrayMesh")
	var arr_pre := mesh_pre.surface_get_arrays(0)
	var v_pre: PackedVector3Array = arr_pre[Mesh.ARRAY_VERTEX]
	var i_pre: PackedInt32Array = arr_pre[Mesh.ARRAY_INDEX]
	var bb_pre := mesh_pre.get_aabb()
	var hit_pre: Vector3 = sh_pre.shield_point(Vector3(10.0, 0.0, 0.0)).get("p", Vector3.INF)

	# Cold runtime bake reference (SHIELD_CACHE.off = true bypasses prebake + user cache)
	SHIELD_CACHE.off = true
	_clear_fx_shield_caches()
	var cold := _build_fx_shield_probe(scn_a)
	var sh_cold: FX_SHIP = cold[3]
	var mesh_cold: ArrayMesh = sh_cold._shield_mi.mesh as ArrayMesh
	_check(not sh_cold.shield_from_prebake, "SHIELD_CACHE.off forces runtime bake")
	var arr_cold := mesh_cold.surface_get_arrays(0)
	var v_cold: PackedVector3Array = arr_cold[Mesh.ARRAY_VERTEX]
	var i_cold: PackedInt32Array = arr_cold[Mesh.ARRAY_INDEX]
	var bb_cold := mesh_cold.get_aabb()
	var hit_cold: Vector3 = sh_cold.shield_point(Vector3(10.0, 0.0, 0.0)).get("p", Vector3.INF)
	SHIELD_CACHE.off = false

	_check(v_pre.size() == v_cold.size() and i_pre.size() == i_cold.size(),
		"prebaked shield matches runtime vertex/index counts (%d/%d vs %d/%d)" % [v_pre.size(), i_pre.size(), v_cold.size(), i_cold.size()])
	_check(bb_pre.position.distance_to(bb_cold.position) < 0.01 and bb_pre.size.distance_to(bb_cold.size) < 0.01,
		"prebaked shield AABB matches runtime bake (%s vs %s)" % [bb_pre, bb_cold])
	_check(hit_pre.is_finite() and hit_cold.is_finite() and hit_pre.distance_to(hit_cold) < 0.02,
		"prebaked shield_point() hit matches runtime bake (%s vs %s)" % [hit_pre, hit_cold])

	# Fallback 1: VS_SHIELD_LOOK=fitted bypasses cage prebake
	OS.set_environment("VS_SHIELD_LOOK", "fitted")
	_clear_fx_shield_caches()
	var fit_p := _build_fx_shield_probe(scn_a)
	var sh_fit: FX_SHIP = fit_p[3]
	_check(not sh_fit.shield_from_prebake and sh_fit._shield_mi != null and sh_fit._shield_mi.mesh != null,
		"VS_SHIELD_LOOK=fitted falls back cleanly without using cage prebake")
	OS.unset_environment("VS_SHIELD_LOOK")

	# Fallback 2: stale shield_src_stamp
	var orig_bytes := FileAccess.get_file_as_bytes(shield_a)
	var bad_mesh := ResourceLoader.load(shield_a, "ArrayMesh", ResourceLoader.CACHE_MODE_IGNORE) as ArrayMesh
	bad_mesh.set_meta("shield_src_stamp", "stale-stamp")
	ResourceSaver.save(bad_mesh, shield_a, 0)
	_clear_fx_shield_caches()
	var st_p := _build_fx_shield_probe(scn_a)
	_check(not (st_p[3] as FX_SHIP).shield_from_prebake and (st_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"stale shield_src_stamp falls back cleanly to runtime bake")

	# Fallback 3: stale shield_bake_ver
	bad_mesh.set_meta("shield_src_stamp", str(_read_manifest(gen_dir)["ships"][SHIP_A]["src"]))
	bad_mesh.set_meta("shield_bake_ver", 0)
	ResourceSaver.save(bad_mesh, shield_a, 0)
	_clear_fx_shield_caches()
	var ver_p := _build_fx_shield_probe(scn_a)
	_check(not (ver_p[3] as FX_SHIP).shield_from_prebake and (ver_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"stale shield_bake_ver falls back cleanly to runtime bake")

	# Fallback 4: missing shield file
	DirAccess.remove_absolute(shield_a)
	_clear_fx_shield_caches()
	var mis_p := _build_fx_shield_probe(scn_a)
	_check(not (mis_p[3] as FX_SHIP).shield_from_prebake and (mis_p[3] as FX_SHIP)._shield_mi.mesh != null,
		"missing gen/shields/%s.res falls back cleanly to runtime bake" % SHIP_A)

	# Restore valid shield bytes
	var rf := FileAccess.open(shield_a, FileAccess.WRITE)
	rf.store_buffer(orig_bytes)
	rf.close()

	for p in [pre, cold, fit_p, st_p, ver_p, mis_p]:
		(p[0] as Node).queue_free()


func _test_inplace_v4_upgrade(ships_dir: String) -> void:
	print("--- Section 4: Lossless RSCC -> RSRC + fast V3 -> V4 in-place upgrade ---")
	var gen_v3 := scratch.path_join("gen_v3")
	DirAccess.make_dir_recursive_absolute(gen_v3)
	# Step A: build an authentic V3 cache (no V4 look bake, no V4 shields)
	_run_builder(ships_dir, gen_v3, {"VS_BAKE_LOOK_V4": "0", "VS_BAKE_SHIELDS_V4": "0"})
	var m_v3 := _read_manifest(gen_v3)
	_check(not (m_v3["ships"][SHIP_A] as Dictionary).has("look_bake"), "V3 baseline has no look_bake")
	_check(not FileAccess.file_exists(gen_v3.path_join("shields/%s.res" % SHIP_A)), "V3 baseline has no shield prebake")

	# Step B: re-compress every gen_v3/tex/*.res with FLAG_COMPRESS ("RSCC") and capture exact Image bytes
	var tex_dir := gen_v3.path_join("tex")
	var snapshots := {}
	var da := DirAccess.open(tex_dir)
	for f in da.get_files():
		if not f.ends_with(".res"):
			continue
		var tp := tex_dir.path_join(f)
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image()
		snapshots[f] = {
			"fmt": img.get_format(),
			"w": img.get_width(),
			"h": img.get_height(),
			"mips": img.get_mipmap_count(),
			"bytes": img.get_data(),
		}
		_check(ResourceSaver.save(tex, tp, ResourceSaver.FLAG_COMPRESS) == OK, "re-saved %s as RSCC" % f)
		_check(BUILDER.is_compressed_res(tp), "%s starts with RSCC magic before V4 upgrade" % f)
	_check(snapshots.size() >= 3, "captured >= 3 pool textures for lossless RSCC->RSRC check (got %d)" % snapshots.size())

	# Step C: run default V4 builder on gen_v3 (source_stamp unchanged -> fast in-place V4 upgrade!)
	var up_log := _run_builder(ships_dir, gen_v3)
	_check(("[assets] V4 upgrade %s" % SHIP_A) in up_log, "in-place upgrade logged V4 upgrade for %s" % SHIP_A)
	_check(not ("[assets] A4 ship %s" % SHIP_A) in up_log, "in-place upgrade did NOT re-import GLB for %s" % SHIP_A)
	_check(not ("[assets] A4 ship %s" % SHIP_B) in up_log, "in-place upgrade did NOT re-import GLB for %s" % SHIP_B)

	# Verify every original pool texture is now uncompressed RSRC with bit-for-bit identical Image bytes
	for f in snapshots:
		var tp := tex_dir.path_join(f)
		_check(not BUILDER.is_compressed_res(tp), "%s upgraded to uncompressed RSRC" % f)
		var hdr := FileAccess.get_file_as_bytes(tp).slice(0, 4)
		_check(hdr == PackedByteArray([82, 83, 82, 67]), "%s 4-byte magic is RSRC" % f)
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image()
		var snap: Dictionary = snapshots[f]
		_check(img.get_format() == int(snap["fmt"]) and img.get_width() == int(snap["w"])
			and img.get_height() == int(snap["h"]) and img.get_mipmap_count() == int(snap["mips"])
			and img.get_data() == (snap["bytes"] as PackedByteArray),
			"%s RSCC -> RSRC preserved exact format, size, mipmaps, and raw BC7/BC5 bytes" % f)

	# Verify upgraded scene & shield
	var m_up := _read_manifest(gen_v3)
	var up_a: Dictionary = m_up["ships"][SHIP_A]
	_check(not str(up_a.get("look_bake", "")).is_empty(), "upgraded manifest records look_bake")
	_check(FileAccess.file_exists(gen_v3.path_join("shields/%s.res" % SHIP_A)), "upgraded cache generated gen/shields/%s.res" % SHIP_A)
	var up_scn_path := gen_v3.path_join("ships/%s.scn" % SHIP_A)
	var up_deps := "\n".join(ResourceLoader.get_dependencies(up_scn_path)) + "\n"
	var deps_ok := true
	for tf in up_a.get("tex", []):
		if not (("/%s\n" % str(tf)) in up_deps):
			deps_ok = false
	_check(deps_ok and not (up_a.get("tex", []) as Array).is_empty(),
		"in-place upgraded scene keeps all %d pool textures as external ExtResources (no inlining)" % (up_a.get("tex", []) as Array).size())
	var ps_up := ResourceLoader.load(up_scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var r_up := ps_up.instantiate() as Node3D
	_check(int(r_up.get_meta("look_baked_ver", 0)) == LOOK.LOOK_BAKE_VER and bool(r_up.get_meta("fx_rooms_separated", false)),
		"in-place upgraded scene carries look_baked_ver and fx_rooms_separated")
	r_up.free()

	# Step D: second V4 run is 100% warm no-op
	var warm_log := _run_builder(ships_dir, gen_v3)
	_check(not ("[assets] A4 ship " in warm_log) and not ("[assets] V4 upgrade " in warm_log),
		"second V4 run is a 100% warm no-op")


func _test_parallel_stage_in_and_prefetch(scn_a: String, scn_b: String) -> void:
	print("--- Section 5: Parallel StageIn paint prime, cancel/drain, and threaded prefetch ---")
	var conc := STAGE_IN.paint_prime_concurrency()
	_check(conc >= STAGE_IN.PAINT_PRIME_MIN and conc <= STAGE_IN.PAINT_PRIME_MAX,
		"paint_prime_concurrency is bounded in [4, 6] (got %d)" % conc)

	# 5a. Bounded concurrent WorkerThreadPool queue + full drain
	var stage := STAGE_IN.new()
	var fmts := [
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2,
		Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR,
	]
	var test_meshes: Array = []
	var mats: Array = []
	for idx in 6:
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (idx >= 3)
		var mi := MeshInstance3D.new()
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		test_meshes.append(mi)
		mats.append(m)
		var already := stage.queue_paint_prime(mi, 0, m)
		_check(not already, "cold paint job %d queued" % idx)
	_check(stage.paint_prime_pending_count() == 6, "6 distinct cold paint jobs queued")
	stage.pump_paint_primes()
	var active_now := stage.paint_prime_active_count()
	_check(active_now <= conc, "active paint prime tasks stay within concurrency cap (%d <= %d)" % [active_now, conc])
	stage.drain_paint_primes()
	_check(stage.paint_prime_active_count() == 0 and stage.paint_prime_pending_count() == 0,
		"drain_paint_primes completed all 6 jobs cleanly")
	var all_primed := true
	for idx in 6:
		if not stage.paint_surface_ready(test_meshes[idx], 0, mats[idx]):
			all_primed = false
	_check(all_primed, "all 6 concurrently primed shader/layout pairs are marked ready")

	# 5b. Parallel batch mode through ShipView.setup_look() -> take_paint_prime() -> bake_paint_prime() -> finish_paint_prime()
	var stage_b := STAGE_IN.new()
	stage_b.parallel_paint_override = 1
	var sv := SHIP_VIEW.new()
	sv.fac = "glasswrights"
	for idx in 6:
		var mi := MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.emission_enabled = (idx % 2 == 1)
		m.ao_enabled = (idx >= 2)
		m.roughness = 0.2 + 0.1 * idx
		var tri := STAGE_IN._triangle(int(fmts[idx]))
		tri.surface_set_material(0, m)
		mi.mesh = tri
		sv.add_child(mi)
		sv.meshes.append(mi)
	sv._end_pending = true
	var done := sv.setup_look(-1, {}, stage_b.paint_surface_ready)
	_check(not done, "setup_look paused to prime cold unbaked surfaces")
	var job := stage_b.take_paint_prime()
	var batch: Array = job.get("batch", [])
	_check(batch.size() == mini(6, conc) - 1,
		"parallel take_paint_prime batched %d sibling cold surfaces with primary (total %d, cap %d)" % [batch.size(), batch.size() + 1, mini(6, conc)])
	STAGE_IN.bake_paint_prime(job)
	stage_b.finish_paint_prime(str(job["key"]))
	var rounds := 1
	while not done and rounds < 8:
		done = sv.setup_look(-1, {}, stage_b.paint_surface_ready)
		var next_job := stage_b.take_paint_prime()
		if not next_job.is_empty():
			rounds += 1
			STAGE_IN.bake_paint_prime(next_job)
			stage_b.finish_paint_prime(str(next_job["key"]))
	_check(done and rounds <= 2, "all 6 cold surfaces finished in %d parallel rounds (vs 6 serial)" % rounds)

	# 5c. Mid-flight cancel_paint_primes() + stop() drains cleanly with zero leaks
	var stage_c := STAGE_IN.new()
	for idx in 6:
		stage_c.queue_paint_prime(test_meshes[idx], 0, mats[idx])
	stage_c.pump_paint_primes()
	stage_c.cancel_paint_primes()
	_check(stage_c.paint_prime_active_count() == 0 and stage_c.paint_prime_pending_count() == 0,
		"cancel_paint_primes cleared active and queued tasks cleanly")
	SHIP_VIEW.drain_build()
	_check(SHIP_VIEW.retired_build_count() == 0, "zero dangling build tasks after cancel + drain")

	# 5d. Threaded ship scene prefetch + collection + retirement
	var prefetched: Array[String] = stage_c.prefetch_ship_scenes([scn_a, scn_b, scn_a])
	_check(prefetched.size() == 2, "prefetch_ship_scenes deduplicated and requested 2 distinct scenes (got %d)" % prefetched.size())
	var ps_a := SHIP_VIEW.collect_prefetched_scene(scn_a)
	_check(ps_a != null and ps_a is PackedScene, "collect_prefetched_scene returned valid PackedScene for %s" % SHIP_A)
	stage_c.stop()
	SHIP_VIEW.drain_build()
	_check(SHIP_VIEW.retired_build_count() == 0, "stage.stop() retired remaining prefetched scene cleanly")

	for mi in test_meshes:
		(mi as Node).free()
	sv.free()


func _run() -> void:
	scratch = OS.get_temp_dir().path_join("vs_pipeline_v4_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var ships_dir := scratch.path_join("ships")
	var gen_dir := scratch.path_join("gen")
	DirAccess.make_dir_recursive_absolute(ships_dir)
	DirAccess.make_dir_recursive_absolute(gen_dir)
	var seed_f := FileAccess.open(gen_dir.path_join("manifest.json"), FileAccess.WRITE)
	seed_f.store_string(JSON.stringify({"version": BUILDER.GEN_VERSION, "complete": true,
		"hulls": {}, "hi": {}, "rocks": {}, "sky": "", "ships": {}}))
	seed_f.close()

	print("--- Section 1: Full V4 build (build_assets.gd --ships-only) ---")
	var glb_a := _write_ship_a(ships_dir)
	_write_ship_b(ships_dir)
	_write_ships_manifest(ships_dir)
	_run_builder(ships_dir, gen_dir)

	var m := _read_manifest(gen_dir)
	_check(int(m.get("version", 0)) == BUILDER.GEN_VERSION, "manifest version stays GEN_VERSION=%d" % BUILDER.GEN_VERSION)
	var row_a: Dictionary = m.get("ships", {}).get(SHIP_A, {})
	var row_b: Dictionary = m.get("ships", {}).get(SHIP_B, {})
	_check(int(row_a.get("v", 0)) == BUILDER.GEN_VERSION and int(row_b.get("v", 0)) == BUILDER.GEN_VERSION,
		"ship rows record GEN_VERSION=%d" % BUILDER.GEN_VERSION)
	var scn_a := str(row_a.get("res", ""))
	var scn_b := str(row_b.get("res", ""))
	var shield_a := str(row_a.get("shield", ""))
	_check(not str(row_a.get("look_bake", "")).is_empty(), "%s manifest row carries look_bake signature" % SHIP_A)
	_check(not str(row_b.get("look_bake", "")).is_empty(), "%s manifest row carries look_bake signature" % SHIP_B)
	_check(not shield_a.is_empty() and FileAccess.file_exists(shield_a), "%s built gen/shields/%s.res" % [SHIP_A, SHIP_A])
	_check(str(row_a.get("shield_tag", "")) == SHIELD_CACHE.prebake_tag(CAGE.shape_tag(true)),
		"%s shield_tag matches prebake_tag(CAGE.shape_tag(true))" % SHIP_A)
	_check(not row_b.has("shield") and not FileAccess.file_exists(gen_dir.path_join("shields/%s.res" % SHIP_B)),
		"unshielded Chorus ship %s skips shield cage prebake" % SHIP_B)

	var tex_dir := gen_dir.path_join("tex")
	var da := DirAccess.open(tex_dir)
	var tex_files := da.get_files() if da != null else PackedStringArray()
	_check(tex_files.size() >= 3, "gen/tex pool populated (%d files)" % tex_files.size())
	var saw_bc7 := false
	var saw_bc5 := false
	var all_rsrc := true
	for f in tex_files:
		if not f.ends_with(".res"):
			continue
		var tp := tex_dir.path_join(f)
		if BUILDER.is_compressed_res(tp):
			all_rsrc = false
		var tex := ResourceLoader.load(tp, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
		var img := tex.get_image() if tex != null else null
		if img != null and img.has_mipmaps():
			if img.get_format() == Image.FORMAT_BPTC_RGBA:
				saw_bc7 = true
			elif img.get_format() == Image.FORMAT_RGTC_RG:
				saw_bc5 = true
	_check(all_rsrc, "every gen/tex/*.res uses uncompressed RSRC format (zero RSCC)")
	_check(saw_bc7 and saw_bc5, "gen/tex/*.res preserves mipmapped BC7 color and BC5 normal formats")

	_test_look_and_ship_view(glb_a, scn_a)
	_test_prebaked_shields(gen_dir, scn_a, shield_a)
	_test_inplace_v4_upgrade(ships_dir)
	_test_parallel_stage_in_and_prefetch(scn_a, scn_b)

	await process_frame
	SHIP_VIEW.clear_static()
	LOOK.clear_static()
	_clear_fx_shield_caches()
	_rm_tree(scratch)

	if fails == 0:
		print("SHIP PIPELINE V4 PASS")
		quit(0)
	else:
		printerr("SHIP PIPELINE V4 FAIL (%d failures)" % fails)
		quit(1)
