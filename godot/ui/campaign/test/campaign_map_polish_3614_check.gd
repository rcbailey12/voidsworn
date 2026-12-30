extends SceneTree
# Issue 3614 headless verification for campaign map 3D scene polish:
# 1. Hollow Sun has zero asteroid-belt debris ring meshes across genuine Sectors 1-3 (High & Low) while keeping _debris API intact.
# 2. Strict authored-hull guard (zero placeholder BoxMesh fallbacks):
#    (a) Missing-asset skip path on bare repo (no installed ship manifest or missing manifest target): zero placeholder hull
#        errors, zero BoxMesh nodes, _dead_hull returns null and boneyard cleanly skips unbuilt wrecks.
#    (b) Authored-asset path (committed Blender .glb hull PackedScene manifest fixture): all 6 sector factions resolve valid
#        non-empty HT.code_for codes for all 9 slots, strict 3D/screen-plane/AABB clearance on genuine Sector I/II/III graphs,
#        placement exhaustion skip, asymmetric jagged splits, instance shader cache + _exit_tree cleanup, and RULEBOOK 6.9a
#        compliance across BOTH MeshInstance3D and MultiMeshInstance3D (zero BoxMesh/PrimitiveMesh/QuadMesh/GLOW).
# 3. Strict Blender wreckage kit (LIVING.wreck_pieces_strict): zero rock or BoxMesh fallback in boneyard tear dressing and
#    wreck_scraps, plus missing-kit clean skip test.
# 4. Upgraded campaign map rocks (world/rocks scans + craggy procedural fallback) have finite normals, dark mineral albedo
#    and roughness bounds (no flat clay RIM or dark-side emission) and jagged boulder hollow-asteroid collar (zero TorusMesh).
# 5. All five regions ("boneyard", "world", "frontier", "nebula", "deep") build cleanly in High and Low quality with zero errors
#    and ZERO placeholder hull error suppression in ErrorCapture.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const MapSys := preload("res://ui/campaign/map3d_system.gd")
const MapProps := preload("res://ui/campaign/map3d_props.gd")
const MapSH := preload("res://ui/campaign/map3d_shaders.gd")
const HT := preload("res://render/hull_table.gd")
const ShipView := preload("res://render/ship_view.gd")
const PG := preload("res://render/placeholder_guard.gd")
const LIVING := preload("res://world/world_living.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const World := preload("res://world/world.gd")
const WS := preload("res://world/world_shaders.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")

const ALL_FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const FIXTURE_DIR := "user://polish_3614_fixture"

var _fails := 0
var _checks := 0


class ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(method: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		var msg := "%s (%s:%d): %s %s" % [method, file, line, code, rationale]
		if error_type == Logger.ERROR_TYPE_SCRIPT or error_type == Logger.ERROR_TYPE_SHADER:
			lines.append(msg)
			return
		# Zero placeholder hull suppression: any placeholder hull error fails this test immediately.
		if msg.contains("World bake compute failed, trying raster:"):
			return
		if msg.contains(".godot/imported/") or msg.contains("res://world/sky/"):
			return
		lines.append(msg)


func _init() -> void:
	GUARD.arm(self, "campaign_map_polish_3614_check", 180.0)
	_run.call_deferred()


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		printerr("FAIL: " + label)
	else:
		print("PASS: " + label)


func _wait_map(chart: Control) -> bool:
	var deadline := Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	for _i in 2:
		await process_frame
	return not chart.loading


func _create_authored_fixture() -> Dictionary:
	DirAccess.make_dir_recursive_absolute(FIXTURE_DIR)
	var kit := LIVING.wreck_pieces_strict()
	if kit.is_empty():
		return {}
	var hull_path := FIXTURE_DIR.path_join("authored_hull.scn")
	var root_n := Node3D.new()
	root_n.name = "AuthoredHullFixture"
	var mi := MeshInstance3D.new()
	mi.name = "HullMesh"
	mi.mesh = kit[3] if kit.size() > 3 else kit[0]
	root_n.add_child(mi)
	mi.owner = root_n
	var ps := PackedScene.new()
	if ps.pack(root_n) != OK or ResourceSaver.save(ps, hull_path) != OK:
		root_n.free()
		return {}
	root_n.free()
	var ships := {}
	for code in HT.AI_HULLS.values():
		ships[str(code)] = {"res": hull_path}
	var manifest_path := FIXTURE_DIR.path_join("manifest.json")
	var f := FileAccess.open(manifest_path, FileAccess.WRITE)
	if f == null:
		return {}
	f.store_string(JSON.stringify({"ships": ships}))
	f.close()
	var broken_manifest := FIXTURE_DIR.path_join("broken_manifest.json")
	var fb := FileAccess.open(broken_manifest, FileAccess.WRITE)
	if fb != null:
		fb.store_string(JSON.stringify({"ships": {"H10_23": {"res": FIXTURE_DIR.path_join("does_not_exist.scn")}}}))
		fb.close()
	# Existing-on-disk, unimported raw GLB target: FileAccess.file_exists is true, ResourceLoader.exists("PackedScene") is false.
	var unimported_glb := FIXTURE_DIR.path_join("unimported_hull.glb")
	var raw_glb := FileAccess.get_file_as_bytes("res://world/wreckage/hull_section.glb")
	var fg := FileAccess.open(unimported_glb, FileAccess.WRITE)
	if fg != null:
		fg.store_buffer(raw_glb)
		fg.close()
	var unimported_ships := {}
	for code in HT.AI_HULLS.values():
		unimported_ships[str(code)] = {"res": unimported_glb}
	var unimported_manifest := FIXTURE_DIR.path_join("unimported_manifest.json")
	var fu := FileAccess.open(unimported_manifest, FileAccess.WRITE)
	if fu != null:
		fu.store_string(JSON.stringify({"ships": unimported_ships}))
		fu.close()
	return {
		"hull": hull_path,
		"manifest": manifest_path,
		"broken_manifest": broken_manifest,
		"unimported_glb": unimported_glb,
		"unimported_manifest": unimported_manifest,
		"missing_manifest": FIXTURE_DIR.path_join("no_such_manifest.json"),
	}


func _cleanup_fixture(fx: Dictionary) -> void:
	for key in ["hull", "manifest", "broken_manifest", "unimported_glb", "unimported_manifest"]:
		if fx.has(key) and FileAccess.file_exists(str(fx[key])):
			DirAccess.remove_absolute(str(fx[key]))
	DirAccess.remove_absolute(FIXTURE_DIR)


func _use_manifest(path: String) -> void:
	ShipView.clear_static()
	ShipView.manifest_path = path


func _make_campaign(sector: int, region: String, seed_v: int, sector_fac: String = "") -> RefCounted:
	var c := Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, "campaign tables load: " + err)
		return null
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.rng.rnd_seed(seed_v)
	c.newRun("vex", "sunward")
	if sector > 1:
		c.RUN["sector"] = sector
		c.RUN["map"] = c.genSector(sector)
		c.RUN["pos"] = null
	if sector_fac != "":
		c.RUN["map"]["fac"] = sector_fac
	c.RUN["map"]["region"] = region
	c.mapScreen()
	return c


func _open_map(sector: int, region: String, quality: String, seed_v: int, sector_fac: String = "") -> Dictionary:
	var c := _make_campaign(sector, region, seed_v, sector_fac)
	if c == null:
		return {}
	var ui := CampaignUI.new()
	ui.map_quality = quality
	root.add_child(ui)
	ui.bind(c)
	var chart: Control = ui.map3d
	chart.set_quality(quality)
	await process_frame
	chart.sync()
	var loaded := await _wait_map(chart)
	return {"C": c, "ui": ui, "chart": chart, "loaded": loaded}


func _check_mesh_geometry(mesh: Mesh, label: String) -> Dictionary:
	var ok_surf := mesh != null and mesh.get_surface_count() > 0
	if not ok_surf:
		_check(false, label + ": missing mesh surface")
		return {"verts": 0, "tris": 0}
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx_raw = arrays[Mesh.ARRAY_INDEX]
	var idx: PackedInt32Array = idx_raw if idx_raw is PackedInt32Array else PackedInt32Array()
	var cols = arrays[Mesh.ARRAY_COLOR]
	var aabb := mesh.get_aabb()
	var bad_v := 0
	var bad_n := 0
	var step := maxi(1, verts.size() / 256)
	for i in range(0, verts.size(), step):
		if not verts[i].is_finite():
			bad_v += 1
		if i < norms.size():
			var n := norms[i]
			if not n.is_finite() or absf(n.length() - 1.0) > 0.08:
				bad_n += 1
	var col_ok := true
	if cols is PackedColorArray and (cols as PackedColorArray).size() == verts.size():
		for i in range(0, verts.size(), step):
			var col_v: Color = (cols as PackedColorArray)[i]
			if not is_finite(col_v.r) or not is_finite(col_v.b) or not is_finite(col_v.a) or col_v.r < -0.01 or col_v.r > 1.01:
				col_ok = false
				break
	var tris := idx.size() / 3 if not idx.is_empty() else verts.size() / 3
	_check(verts.size() >= 24 and norms.size() == verts.size() and bad_v == 0 and bad_n == 0 and aabb.size.length() > 0.1 and col_ok,
		"%s geometry valid (verts=%d, tris=%d, aabb=(%.2f,%.2f,%.2f), bad_v=%d, bad_n=%d)" % [
			label, verts.size(), tris, aabb.size.x, aabb.size.y, aabb.size.z, bad_v, bad_n])
	return {"verts": verts.size(), "tris": tris}


func _hull_body_world_aabb(body: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for child in body.get_children():
		if child.name in ["Hulk", "MajorSection", "ShearedSection"]:
			for mi in child.find_children("*", "MeshInstance3D", true, false):
				var m := mi as MeshInstance3D
				if not m.visible or m.mesh == null:
					continue
				var wb := m.global_transform * m.get_aabb()
				box = wb if first else box.merge(wb)
				first = false
	return box


# Scans BOTH ordinary MeshInstance3D and batched MultiMeshInstance3D nodes for RULEBOOK 6.9a primitives or GLOW quads.
func _subtree_has_primitive_or_glow(root_node: Node) -> bool:
	for mi in root_node.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if not m.visible:
			continue
		if m.mesh is PrimitiveMesh:
			return true
		if m.material_override is ShaderMaterial and (m.material_override as ShaderMaterial).shader != null:
			if (m.material_override as ShaderMaterial).shader.code.contains("uniform float hole = 0.0;"):
				return true
	for mmn in root_node.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := mmn as MultiMeshInstance3D
		if mmi.multimesh != null and mmi.multimesh.mesh is PrimitiveMesh:
			return true
		if mmi.material_override is ShaderMaterial and (mmi.material_override as ShaderMaterial).shader != null:
			if (mmi.material_override as ShaderMaterial).shader.code.contains("uniform float hole = 0.0;"):
				return true
	return false


func _check_rocks_and_scraps() -> void:
	var sys_hi := MapSys.new()
	sys_hi.rng = RandomNumberGenerator.new()
	sys_hi.rng.seed = 3614
	sys_hi.q = 1.0
	var props_hi := MapProps.new(sys_hi)
	var rock_hi := props_hi.rock_meshes(false)
	var rock_lm := props_hi.rock_meshes(true)
	_check(rock_hi.size() == 6 and rock_lm.size() == 6, "Props rock_meshes returns 6 field and 6 landmark meshes")
	for i in rock_hi.size():
		_check_mesh_geometry(rock_hi[i], "rock_hi[%d]" % i)
	_check_mesh_geometry(rock_lm[2], "rock_landmark[2]")
	_check_mesh_geometry(props_hi._craggy_rock_mesh(3, 0), "craggy_fallback_rock")
	var lib := sys_hi.rocks_lib()
	_check(lib.size() == 4, "System rocks_lib returns 4 meshes")
	for i in lib.size():
		_check_mesh_geometry(lib[i], "sys_rock[%d]" % i)
	_check_mesh_geometry(sys_hi.rock_mesh(1000), "sys_fallback_rock")

	var tints_dark := true
	for tint in MapProps.ROCK_TINTS:
		var c: Color = tint
		var luma := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
		if luma > 0.32 or luma < 0.12:
			tints_dark = false
	_check(tints_dark, "ROCK_TINTS stay in realistic dark mineral luminance bounds (0.12..0.32)")
	_check(MapSH.ROCK_HI.contains("EMISSION = vec3(0.0);")
		and not MapSH.ROCK_HI.contains("RIM =")
		and MapSH.ROCK_HI.contains("vc.r")
		and MapSH.ROCK_HI.contains("vc.b")
		and MapSH.ROCK_HI.contains("ridge_n")
		and MapSH.ROCK_HI.contains("crack"),
		"ROCK_HI shader uses crevice AO, ridge/crack bump, zero clay RIM and zero dark-side emission")

	var hollow_holder := Node3D.new()
	root.add_child(hollow_holder)
	props_hi.hollow_asteroid(hollow_holder)
	var main_rock := hollow_holder.get_child(0) as MeshInstance3D
	var torus_count := 0
	for mi in hollow_holder.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).mesh is TorusMesh:
			torus_count += 1
	var collar_mm := hollow_holder.find_children("*", "MultiMeshInstance3D", true, false)
	_check(main_rock != null
		and main_rock.material_override is ShaderMaterial
		and (main_rock.material_override as ShaderMaterial).shader.code.contains("discard")
		and main_rock.mesh.surface_get_array_index_len(0) >= 20480 * 3
		and torus_count == 0
		and collar_mm.size() >= 3,
		"hollow_asteroid uses scanned rock >=20480 tris (idx=%d), jagged bore discard, boulder collar (mm=%d) and zero TorusMesh" % [
			main_rock.mesh.surface_get_array_index_len(0) if main_rock != null and main_rock.mesh != null else 0, collar_mm.size()])
	hollow_holder.queue_free()

	# Strict Blender wreckage kit checks + missing-kit skip test (zero rocks or BoxMesh fallback).
	var strict_kit := LIVING.wreck_pieces_strict()
	var missing_kit := LIVING.wreck_pieces_strict("res://world/wreckage_missing_3614/")
	_check(strict_kit.size() == LIVING.WRECK_NAMES.size() and missing_kit.is_empty(),
		"LIVING.wreck_pieces_strict loads %d authored Blender GLBs and returns [] when kit dir is missing" % strict_kit.size())

	var scrap_holder := Node3D.new()
	root.add_child(scrap_holder)
	sys_hi.wreck_scraps(scrap_holder, 10, 3.2, Color(0.22, 0.20, 0.19))
	var scrap_mms := scrap_holder.find_children("*", "MultiMeshInstance3D", true, false)
	var scrap_total := 0
	var scrap_uses_strict_kit := true
	var scrap_ember_zero := true
	for mmn in scrap_mms:
		var mmi := mmn as MultiMeshInstance3D
		var mm := mmi.multimesh
		scrap_total += mm.instance_count
		if not strict_kit.has(mm.mesh) or mm.mesh is PrimitiveMesh:
			scrap_uses_strict_kit = false
		var sm := mmi.material_override as ShaderMaterial
		if sm == null or not is_zero_approx(float(sm.get_shader_parameter("ember"))):
			scrap_ember_zero = false
	_check(scrap_total == 10 and scrap_mms.size() == mini(10, strict_kit.size()) and scrap_uses_strict_kit and scrap_ember_zero and not _subtree_has_primitive_or_glow(scrap_holder),
		"wreck_scraps scatters %d strict Blender wreckage kit pieces across %d distinct kit meshes (zero PrimitiveMesh, all ember==0.0)" % [scrap_total, scrap_mms.size()])
	scrap_holder.queue_free()

	var empty_scrap_holder := Node3D.new()
	root.add_child(empty_scrap_holder)
	sys_hi.wreck_scraps(empty_scrap_holder, 10, 3.2, Color(0.22, 0.20, 0.19), missing_kit)
	_check(empty_scrap_holder.get_child_count() == 0,
		"wreck_scraps skips cleanly with 0 nodes when strict Blender wreckage kit is unavailable")
	empty_scrap_holder.queue_free()


func _cap_mirror(col: Vector3, r: float, cap: Vector3) -> Vector4:
	if cap.z <= 0.0 or cap.y <= cap.x: return Vector4(col.x, col.y, col.z, 1.0)
	var fade := 1.0 - smoothstep(cap.x, cap.y, r)
	var enter := smoothstep(maxf(cap.x - 1.5, 0.0), cap.x, r) if cap.x > 0.0 else 1.0
	var pk := maxf(col.x, maxf(col.y, col.z))
	var out := col * lerpf(1.0, minf(1.0, cap.z / pk) if pk > 1e-4 else 1.0, enter) * fade
	return Vector4(out.x, out.y, out.z, fade)

func _crown_mirror(st: int, u: float, side: float, elev: float, sp: float) -> Vector2:
	var up_e := smoothstep(0.05, 0.62, elev); var dn_e := smoothstep(0.10, 0.72, -elev)
	if st == 1:
		var dh := (u - 0.10) / 0.10; var dl := (u - 0.08) / 0.08
		return Vector2((exp(-dh * dh) * smoothstep(0.16, 0.76, elev) + exp(-dl * dl) * dn_e * 0.25) * (0.75 + 0.35 * sp), 0.68)
	if st == 2:
		var au := 0.12 + 0.34 * (1.0 - side * side); var da := (u - au) / (0.14 + 0.08 * (1.0 - side * side))
		var b := exp(-da * da) * up_e; var dl := (u - 0.15) / 0.12
		return Vector2((b * 1.12 + (1.0 - smoothstep(0.06, au + 0.06, u)) * up_e * 0.30 + exp(-dl * dl) * dn_e * 0.45) * (0.58 + 0.64 * sp), clampf(b * 0.32, 0.0, 0.35))
	var db := (u - 0.15) / 0.14; var gx := (side - 0.04) / 0.22
	var la := (side + 0.46) / 0.28; var lr := (u - (0.54 + 0.10 * sp)) / 0.20
	var ra := (side - 0.42) / 0.22; var rr_s := (u - (0.42 + 0.08 * sp)) / 0.16
	var sh := (exp(-la * la - lr * lr) + exp(-ra * ra - rr_s * rr_s) * 1.14) * smoothstep(0.05, 0.45, elev) * (0.48 + 0.88 * sp)
	var dl := (u - 0.16) / 0.13
	return Vector2((exp(-db * db) * up_e * (1.0 - 0.44 * exp(-gx * gx)) + exp(-dl * dl) * dn_e * 0.56) * (0.55 + 0.70 * sp) + sh * 0.95, clampf(sh * 0.40, 0.0, 0.55))

func _shader_uniforms(code: String) -> Array[String]:
	var sh := Shader.new(); sh.code = code
	var out: Array[String] = []
	for u in sh.get_shader_uniform_list(): out.append(str((u as Dictionary).get("name", "")))
	return out

func _check_broken_crown() -> void:
	var sl := HS.shared_lens_shader(WS.LENS)
	_check(_shader_uniforms(sl).has("map_stage") and _shader_uniforms(sl).has("calm") and _shader_uniforms(MapSH.BH_LENSED).has("map_stage")
		and _shader_uniforms(HS.shared_disc_shader(WS.DISC)).has("outer_cap") and _shader_uniforms(HS.shared_disc_shader(WS.disc_soft())).has("outer_cap")
		and _shader_uniforms(HS.shared_haze_shader(WS.DISC_HAZE)).has("outer_cap") and sl.contains("calm > 0.5 ? 0.95 : (0.95 + 0.05 * sin(t * 0.7))"),
		"P1-04 shaders compile with map_stage, calm and outer_cap across High and Low/Compatibility")
	var c28 := _cap_mirror(Vector3(1.5, 0.8, 0.3), 28.0, Vector3(28.0, 33.5, 0.18)).x + 2.0 * _cap_mirror(Vector3(0.6, 0.3, 0.1), 28.0, Vector3(28.0, 33.5, 0.06)).x
	var c30 := _cap_mirror(Vector3(1.5, 0.8, 0.3), 30.75, Vector3(28.0, 33.5, 0.18)).x + 2.0 * _cap_mirror(Vector3(0.6, 0.3, 0.1), 30.75, Vector3(28.0, 33.5, 0.06)).x
	var c33 := _cap_mirror(Vector3(1.5, 0.8, 0.3), 33.5, Vector3(28.0, 33.5, 0.18)); var l28 := _cap_mirror(Vector3(1.5, 0.8, 0.3), 28.0, Vector3(28.0, 33.5, 0.30))
	var l35 := _cap_mirror(Vector3(1.5, 0.8, 0.3), 35.2, Vector3(28.0, 33.5, 0.30))
	_check(c28 <= 0.3001 and c30 <= 0.1501 and is_zero_approx(c33.x) and is_zero_approx(c33.w) and l28.x <= 0.3001 and is_zero_approx(l35.x) and is_zero_approx(l35.w),
		"P1-04 S3 composite gas/haze cap holds <=0.30 from r=28 and tapers smoothly to 0 by 33.5")
	var s1a := _crown_mirror(1, 0.10, 0.0, 1.0, 0.5); var s1b := _crown_mirror(1, 0.60, 0.0, 1.0, 0.5)
	var s2a := _crown_mirror(2, 0.46, 0.0, 1.0, 0.5); var s2b := _crown_mirror(2, 0.46, 0.85, 0.5, 0.5)
	var s3l := _crown_mirror(3, 0.59, -0.46, 0.88, 0.5); var s3r := _crown_mirror(3, 0.46, 0.42, 0.90, 0.5); var s3g := _crown_mirror(3, 0.52, 0.04, 0.99, 0.5)
	_check(s1a.x > 0.8 and s1a.y >= 0.65 and s1b.x < 0.01 and s2a.x > s2b.x * 2.0 and s3l.x > s3g.x * 1.4 and s3r.x > s3g.x * 1.4 and absf(s3l.x - s3r.x) > 0.05,
		"P1-04 crown profiles separate S1 white hairline, S2 bent far edge and S3 two uneven hot shoulders")
	var holder := Node3D.new(); root.add_child(holder)
	var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	var non_map := World.build_hollow_sun_body(holder, Vector3.ZERO, 15.0, {"quality": "high"})
	var nm_mats: Dictionary = non_map["materials"]; var nm_lm: Variant = nm_mats.get("lens", null); var nm_dm: ShaderMaterial = nm_mats["disc"]
	_check((nm_dm.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(Vector3.ZERO)
		and (compat or (nm_lm is ShaderMaterial and int((nm_lm as ShaderMaterial).get_shader_parameter("map_stage")) == 0 and is_zero_approx(float((nm_lm as ShaderMaterial).get_shader_parameter("calm"))))),
		"Non-map World.build_hollow_sun_body keeps map_stage=0, calm=0 and outer_cap=ZERO")
	var cur_t := 0.0; var live_ok := true
	for pair in [[false, false], [true, false], [false, true], [true, true], [false, false]]:
		var rm := bool(pair[0]); var rf := bool(pair[1]); cur_t += 2.5
		if nm_lm is ShaderMaterial:
			var lm := nm_lm as ShaderMaterial
			var ph0 := float(lm.get_shader_parameter("spin_phase")) + cur_t * float(lm.get_shader_parameter("spin"))
			World.set_hollow_sun_accessibility(non_map, rm, rf, cur_t, 1.42)
			var ph1 := float(lm.get_shader_parameter("spin_phase")) + cur_t * float(lm.get_shader_parameter("spin"))
			if not is_equal_approx(float(lm.get_shader_parameter("calm")), 1.0 if (rm or rf) else 0.0) or not is_equal_approx(ph0, ph1) \
					or not is_equal_approx(float(lm.get_shader_parameter("arc_gain")), float(nm_mats["base_arc_gain"]) * (0.88 if rf else 1.0) * 1.42) \
					or not is_equal_approx(float(lm.get_shader_parameter("photon")), float(nm_mats["base_photon"]) * (0.88 if rf else 1.0)):
				live_ok = false
	_check(live_ok, "Shared lens set_hollow_sun_accessibility honors all 4 comfort states with phase and dawn preserved")
	var msys := MapSys.new(); msys.rng = RandomNumberGenerator.new(); msys.rng.seed = 5121; msys.q = 1.0; msys.set_sector(3)
	var entry_ok := true
	for pair in [[false, false], [true, false], [false, true], [true, true]]:
		var rm := bool(pair[0]); var rf := bool(pair[1])
		var hi_m: Dictionary = msys.hollow_sun(holder, Map3D.SUN_R, {"quality": "high", "stage": 3, "reduce_motion": rm, "reduce_flashing": rf, "local_t": 4.0})["body"]["materials"]
		var lo_m: Dictionary = msys.hollow_sun(holder, Map3D.SUN_R, {"quality": "low", "stage": 3, "reduce_motion": rm, "reduce_flashing": rf, "local_t": 4.0})["body"]["materials"]
		var lm_lo: ShaderMaterial = lo_m["low_lens"]
		if int(lm_lo.get_shader_parameter("map_stage")) != 3 or not is_equal_approx(float(lm_lo.get_shader_parameter("spin")), 0.0 if rm else 0.3) \
				or not is_equal_approx(float(lm_lo.get_shader_parameter("gain")), float(lm_lo.get_meta("base_gain", 0.0)) * (0.88 if rf else 1.0)):
			entry_ok = false
		if not compat:
			var lm_hi: ShaderMaterial = hi_m["lens"]
			if int(lm_hi.get_shader_parameter("map_stage")) != 3 or not is_equal_approx(float(lm_hi.get_shader_parameter("calm")), 1.0 if (rm or rf) else 0.0) \
					or not is_equal_approx(float(lm_hi.get_shader_parameter("spin")), 0.0 if rm else 0.35):
				entry_ok = false
	_check(entry_ok, "MapSys.hollow_sun entry construction honors all 4 comfort states on High and Low/Compatibility")
	holder.queue_free()


func _check_map_crown_camera(chart: Control, sector: int, disc_r: float) -> void:
	var sl := HS.shared_lens_shader(WS.LENS)
	var uses_arch_up := sl.contains("vec2 arch_up = map_stage > 0 ? vec2(ax2.y, -ax2.x) : up2;") \
		and sl.contains("float up = smoothstep(-0.35, 0.35, dot(pd, arch_up));") \
		and sl.contains("hs_map_crown_rgb(map_stage, c, u, side_s, clamp(dot(pd, arch_up), -1.0, 1.0), sp, band)")
	var tilt_node: Node3D = chart._sun_body["tilt"]
	var db: Basis = tilt_node.global_transform.basis.orthonormalized()
	var cam_w: Vector3 = chart.cam.global_position
	var view_xf: Transform3D = chart.cam.global_transform.affine_inverse()
	var sun_w: Vector3 = chart.sys.sun_pos
	var n_d: Vector3 = db.y.normalized()
	var vd: Vector3 = (sun_w - cam_w).normalized()
	var fdir: Vector3 = vd - n_d * vd.dot(n_d)
	fdir = fdir.normalized() if fdir.length() > 1e-4 else Vector3(0.0, 0.0, 1.0)
	var ax_w: Vector3 = n_d.cross(vd)
	ax_w = ax_w.normalized() if ax_w.length() > 1e-4 else db.x.normalized()
	var r_core: float = float(chart.sys.sun_core_radius(Map3D.SUN_R))
	var disc_r_mid: float = lerpf(r_core * 1.2, disc_r, 1.0 / 2.6)
	var hv3: Vector3 = view_xf * sun_w
	var hv := Vector2(hv3.x, hv3.y)
	var uf3: Vector3 = view_xf * (sun_w + fdir * disc_r_mid)
	var ua3: Vector3 = view_xf * (sun_w + ax_w * disc_r_mid)
	var up2 := (Vector2(uf3.x, uf3.y) - hv + Vector2(0.0, 1e-5)).normalized()
	var ax2 := (Vector2(ua3.x, ua3.y) - hv + Vector2(1e-5, 0.0)).normalized()
	var arch_up := Vector2(ax2.y, -ax2.x)
	var crown_dir := arch_up if uses_arch_up else up2
	var sc_c: Vector2 = chart._screen(sun_w)
	var sc_f: Vector2 = chart._screen(sun_w + fdir * disc_r_mid)
	var true_up := Vector2(sc_f.x - sc_c.x, sc_c.y - sc_f.y).normalized()
	var old_deg := absf(rad_to_deg(atan2(up2.x, up2.y)))
	var crown_deg := absf(rad_to_deg(atan2(crown_dir.x, crown_dir.y)))
	var true_diff := rad_to_deg(acos(clampf(crown_dir.dot(true_up), -1.0, 1.0)))
	var endp: Vector3 = sun_w + ax_w * disc_r_mid
	var q_e: Vector3 = db.transposed() * (endp - sun_w)
	var t_w: Vector3 = db * Vector3(-q_e.z, 0.0, q_e.x)
	var dop_r: float = t_w.normalized().dot((cam_w - endp).normalized())
	var side_sgn: float = -1.0 if dop_r < 0.0 else 1.0
	var mats: Dictionary = chart._sun_body.get("materials", {})
	var lm_v: Variant = mats.get("lens", null)
	var basis_ok := true
	if lm_v is ShaderMaterial:
		var db_u: Variant = (lm_v as ShaderMaterial).get_shader_parameter("disc_basis")
		basis_ok = db_u is Basis and (db_u as Basis).is_equal_approx(db)
	var s3_ok := true
	if sector == 3:
		var pd_l := Vector2(-0.46, 0.888).normalized()
		var pd_r := Vector2(0.42, 0.908).normalized()
		var pd_g := Vector2(0.04, 0.999).normalized()
		var hi_l := _crown_mirror(3, 0.59, clampf(pd_l.dot(ax2), -1.0, 1.0) * side_sgn, clampf(pd_l.dot(crown_dir), -1.0, 1.0), 0.5)
		var hi_r := _crown_mirror(3, 0.46, clampf(pd_r.dot(ax2), -1.0, 1.0) * side_sgn, clampf(pd_r.dot(crown_dir), -1.0, 1.0), 0.5)
		var hi_g := _crown_mirror(3, 0.52, clampf(pd_g.dot(ax2), -1.0, 1.0) * side_sgn, clampf(pd_g.dot(crown_dir), -1.0, 1.0), 0.5)
		var old_l := _crown_mirror(3, 0.59, clampf(pd_l.dot(ax2), -1.0, 1.0) * side_sgn, clampf(pd_l.dot(up2), -1.0, 1.0), 0.5)
		var lo_l := _crown_mirror(3, 0.59, pd_l.x, pd_l.y, 0.5)
		var lo_r := _crown_mirror(3, 0.46, pd_r.x, pd_r.y, 0.5)
		s3_ok = hi_l.x > 0.70 and hi_r.x > 0.80 and hi_l.x > hi_g.x * 4.0 and hi_r.x > hi_g.x * 4.0 \
			and absf(hi_l.x - hi_r.x) > 0.05 and absf(hi_l.x - lo_l.x) < 0.05 and absf(hi_r.x - lo_r.x) < 0.05 and old_l.x < 0.10
	_check(uses_arch_up and basis_ok and old_deg > 40.0 and crown_deg < 10.0 and true_diff < 5.0 and ax2.x * side_sgn > 0.95 and s3_ok,
		"Sector %d live map camera keeps High crown upright within 10 deg and matches Low parity (arch=%.2f deg, true_diff=%.2f deg, old_up2=%.2f deg)" % [
			sector, crown_deg, true_diff, old_deg])


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var orig_manifest_path: String = ShipView.manifest_path
	var fx := _create_authored_fixture()
	_check(not fx.is_empty(), "authored Blender .glb hull PackedScene manifest fixture built cleanly")
	if fx.is_empty():
		quit(1)
		return

	var logger := ErrorCapture.new()
	OS.add_logger(logger)
	await process_frame

	# 0. Missing-asset skip path (no ship manifest AND broken manifest target): zero placeholder hull errors, zero BoxMesh.
	_use_manifest(str(fx["manifest"]))
	var skip_ctx := await _open_map(1, "boneyard", "high", 314, "meridian")
	if not skip_ctx.is_empty():
		var skip_chart: Control = skip_ctx["chart"]
		var skip_ui: CanvasLayer = skip_ctx["ui"]
		_use_manifest(str(fx["missing_manifest"]))
		var all_factions_skip := true
		for sfac in ALL_FACTIONS:
			if skip_chart._wreck_hull_authored(sfac, "Cruiser"):
				all_factions_skip = false
			if not (skip_chart._boneyard_wreck_specs(sfac) as Array).is_empty():
				all_factions_skip = false
		if skip_chart.region_scenery != null:
			skip_chart.root3.remove_child(skip_chart.region_scenery)
			skip_chart.region_scenery.free()
			skip_chart.region_scenery = null
		skip_chart._build_region()
		var bare_lm: Node3D = skip_chart.region_scenery.get_node("Landmark")
		var dead_null_ok := true
		var test_parent := Node3D.new()
		skip_chart.region_scenery.add_child(test_parent)
		for sfac in ALL_FACTIONS:
			if skip_chart._dead_hull(test_parent, 7.0, false, sfac, "Cruiser") != null:
				dead_null_ok = false
			if skip_chart._dead_hull(test_parent, 7.0, true, sfac, "Cruiser") != null:
				dead_null_ok = false
		_check(all_factions_skip and bare_lm.get_child_count() == 0 and dead_null_ok and test_parent.get_child_count() == 0
			and not _subtree_has_primitive_or_glow(bare_lm),
			"Missing ship manifest cleanly skips all boneyard wrecks and _dead_hull returns null across all 6 factions (0 placeholder errors, 0 BoxMesh)")
		# Broken manifest entry pointing to a nonexistent .scn also skips cleanly with zero placeholder guard increments.
		var pg_before_broken: int = PG.count
		_use_manifest(str(fx["broken_manifest"]))
		var broken_authored: bool = skip_chart._wreck_hull_authored("meridian", "Battleship")
		var broken_body = skip_chart._dead_hull(test_parent, 7.0, false, "meridian", "Battleship")
		_check(not broken_authored and broken_body == null and test_parent.get_child_count() == 0 and PG.count == pg_before_broken,
			"Broken manifest target (.scn missing on disk) rejects placeholder, returns null and keeps PG.count=%d" % PG.count)
		# Existing-on-disk unimported GLB (FileAccess.file_exists==true, ResourceLoader.exists("PackedScene")==false)
		# must reject cleanly BEFORE ShipView is called so PG.count stays 0 and zero BoxMesh placeholders are built.
		var pg_before_unimp: int = PG.count
		var glb_exists_on_disk: bool = FileAccess.file_exists(str(fx["unimported_glb"]))
		_use_manifest(str(fx["unimported_manifest"]))
		var unimp_authored: bool = skip_chart._wreck_hull_authored("meridian", "Battleship")
		var unimp_specs: Array = skip_chart._boneyard_wreck_specs("meridian")
		var unimp_body = skip_chart._dead_hull(test_parent, 7.0, true, "meridian", "Battleship")
		_check(glb_exists_on_disk and not unimp_authored and unimp_specs.is_empty() and unimp_body == null
			and test_parent.get_child_count() == 0 and PG.count == pg_before_unimp,
			"Existing unimported GLB target skips before ShipView with 0 BoxMesh and unchanged PG.count=%d" % PG.count)
		# Verify dead_hull shader omits shared orange shader-noise embers and produces byte-identical LF output under CRLF source.
		var dh_split := MapSH.dead_hull(true)
		var dh_intact := MapSH.dead_hull(false)
		var sh_src := FileAccess.get_file_as_string("res://ui/campaign/map3d_shaders.gd")
		var crlf_src := sh_src.replace("\r\n", "\n").replace("\n", "\r\n")
		var crlf_script := GDScript.new()
		crlf_script.source_code = crlf_src
		var crlf_err := crlf_script.reload()
		var crlf_intact: String = str(crlf_script.call("dead_hull", false)) if crlf_err == OK else ""
		var crlf_split: String = str(crlf_script.call("dead_hull", true)) if crlf_err == OK else ""
		_check(crlf_err == OK
			and crlf_src.contains("\r\n")
			and not crlf_intact.contains("\r") and not crlf_split.contains("\r")
			and not dh_intact.contains("\r") and not dh_split.contains("\r")
			and crlf_intact == dh_intact and crlf_split == dh_split
			and not crlf_split.contains("hot_lip") and not crlf_split.contains("ember_gain")
			and not crlf_split.contains("vec3(1.0, 0.36, 0.08)")
			and crlf_split.contains("render_mode cull_disabled;")
			and crlf_split.contains("d_cut") and crlf_split.contains("cut_jag")
			and crlf_split.contains("hull_inv") and crlf_split.contains("!FRONT_FACING")
			and not crlf_split.contains("win_col * wmask"),
			"dead_hull shader omits orange noise embers (RULEBOOK 6.9a) and produces byte-identical LF output from CRLF source")
		test_parent.queue_free()
		skip_ui.queue_free()
		await process_frame
		await process_frame
	skip_ctx.clear()

	# Switch to the authored Blender .glb hull fixture for all live map checks (zero placeholder suppression!).
	_use_manifest(str(fx["manifest"]))

	# 1. Hollow Sun: zero asteroid-belt debris meshes, P1-04 broken crown stage params, S3 gas/haze cap, boss crown/stop clearance + 12px, and live comfort toggles.
	var total_hs_debris_meshes := 0
	var radii_by_sector := [3.0, 6.5, 11.0]
	for sector in [1, 2, 3]:
		var built := await _open_map(sector, "world", "high", 700 + sector * 11)
		if built.is_empty():
			continue
		var c_sec: RefCounted = built["C"]
		var chart: Control = built["chart"]
		var ui: CanvasLayer = built["ui"]
		if sector > 1:
			var col0_type := str(c_sec.RUN["map"]["cols"][0][0]["type"])
			_check(col0_type == "shipyard", "Sector %d uses genuine regenerated genSector route graph (col0=%s)" % [sector, col0_type])
		chart._settle_arrival(); chart._live_frame(0.1); chart.overlay.queue_redraw()
		await process_frame; await process_frame
		var last_col: Array = c_sec.RUN["map"]["cols"].back()
		var boss_id := str((last_col[0] as Dictionary)["id"])
		var boss_pos: Vector3 = (chart._nodes[boss_id] as Dictionary)["pos"]
		var disc_r: float = float(chart.sys.sun_core_radius(Map3D.SUN_R)) * float(chart.sys.approach["disc_outer"])
		var crown_r: float = float(chart.sys.sun_core_radius(Map3D.SUN_R)) * 1.62
		var sc_c: Vector2 = chart._screen(chart.sys.sun_pos)
		var cam_b: Basis = chart.cam.global_transform.basis
		var sc_r := Vector2(absf(chart._screen(chart.sys.sun_pos + Vector3(disc_r, 0.0, 0.0)).x - sc_c.x), absf(chart._screen(chart.sys.sun_pos + Vector3(0.0, 0.0, disc_r)).y - sc_c.y))
		var cr_r := Vector2(absf(chart._screen(chart.sys.sun_pos + cam_b.x * crown_r).x - sc_c.x), absf(chart._screen(chart.sys.sun_pos + cam_b.y * crown_r).y - sc_c.y))
		var sun_rect: Rect2 = chart._sun_rect()
		var crown_rect := Rect2(sc_c - cr_r, cr_r * 2.0).grow(ui.px(12))
		var scale_k: float = ui.k
		var boss_rect: Rect2 = chart._body_rect(boss_id, scale_k)
		var boss_icon: Rect2 = chart._icon_hits.get(boss_id, Rect2())
		var hit_c: String = chart._node_at(boss_rect.get_center())
		var hit_e: String = chart._node_at(Vector2(boss_rect.end.x - 3.0 * scale_k, boss_rect.get_center().y))
		var hit_i: String = chart._node_at(boss_icon.get_center()) if boss_icon.has_area() else ""
		_check(sun_rect.is_equal_approx(Rect2(sc_c - sc_r, sc_r * 2.0).grow(ui.px(12))) and ui.px(12) > 0 and boss_rect.has_area() and boss_icon.has_area()
			and not boss_icon.intersects(sun_rect) and not boss_icon.intersects(crown_rect) and not boss_rect.intersects(crown_rect)
			and chart._body_hits.size() == chart._nodes.size()
			and boss_pos.distance_to(chart.sys.sun_pos) - (33.5 if sector == 3 else disc_r) >= 6.5
			and hit_c == boss_id and hit_e == boss_id and hit_i == boss_id,
			"Sector %d boss crown, stop/hit area and Hollow Sun +12 scaled px exclusion box stay clear (vp=%s sun=%s icon=%s hits=%s/%s/%s)" % [
				sector, str(root.size), str(sun_rect), str(boss_icon), hit_c, hit_e, hit_i])
		_check_map_crown_camera(chart, sector, disc_r)
		var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
		for qv in ["high", "low"]:
			if qv == "low":
				ui.map_quality = "low"; chart.set_quality("low"); await _wait_map(chart)
			var hs_root: Node3D = chart.root3.get_node_or_null("HollowSun") if chart.root3 != null else null
			var deb: Node3D = chart._debris
			var mi_list: Array = deb.find_children("*", "MeshInstance3D", true, false) if deb != null else []
			var mm_list: Array = deb.find_children("*", "MultiMeshInstance3D", true, false) if deb != null else []
			total_hs_debris_meshes += mi_list.size() + mm_list.size()
			_check(bool(built["loaded"]) and hs_root != null and deb != null and deb.get_parent() == hs_root and deb.get_child_count() == 0 and mi_list.is_empty() and mm_list.is_empty(),
				"Sector %d (%s) HollowSun has zero asteroid-belt debris meshes (children=%d, mi=%d, mm=%d)" % [
					sector, qv, deb.get_child_count() if deb != null else -1, mi_list.size(), mm_list.size()])
			var mats: Dictionary = chart._sun_body.get("materials", {})
			var dm: ShaderMaterial = mats.get("disc", null); var dm2: ShaderMaterial = mats.get("disc_soft", null)
			if qv == "high" and not compat:
				var lm: ShaderMaterial = mats.get("lens", null); var hz_list: Array = mats.get("haze", [])
				var dcap := Vector3(28.0, 33.5, 0.18) if sector == 3 else Vector3.ZERO
				var hcap := Vector3(28.0, 33.5, 0.06) if sector == 3 else Vector3.ZERO
				_check(is_equal_approx(float(chart._sun_body.get("core_r", 0.0)), float(radii_by_sector[sector - 1]))
					and lm != null and int(lm.get_shader_parameter("map_stage")) == sector and is_zero_approx(float(lm.get_shader_parameter("calm")))
					and (dm.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(dcap) and (dm2.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(dcap)
					and hz_list.size() == 2 and hz_list.all(func(m: ShaderMaterial) -> bool: return (m.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(hcap)),
					"Sector %d High HollowSun binds map_stage=%d, calm=0 and S3 composite outer_cap" % [sector, sector])
				if sector == 3:
					var live_ok := true; var base_a := float(mats["base_arc_gain"])
					for pair in [[false, false], [true, false], [false, true], [true, true], [false, false]]:
						var rm := bool(pair[0]); var rf := bool(pair[1]); chart._live_frame(0.4)
						var t_loc := float(lm.get_shader_parameter("local_t"))
						var ph0 := float(lm.get_shader_parameter("spin_phase")) + t_loc * float(lm.get_shader_parameter("spin"))
						chart.set_accessibility(rm, rf)
						var ph1 := float(lm.get_shader_parameter("spin_phase")) + t_loc * float(lm.get_shader_parameter("spin"))
						if not is_equal_approx(float(lm.get_shader_parameter("calm")), 1.0 if (rm or rf) else 0.0) or not is_equal_approx(ph0, ph1) or not is_equal_approx(float(lm.get_shader_parameter("arc_gain")), base_a * (0.88 if rf else 1.0)): live_ok = false
					_check(live_ok, "Sector 3 High live set_accessibility honors all 4 comfort states with continuous local phase")
			else:
				var low_lm: ShaderMaterial = mats.get("low_lens", null)
				var lcap := Vector3(28.0, 33.5, 0.30) if sector == 3 else Vector3.ZERO
				_check(chart._sun_body.get("lens") == null and low_lm != null and low_lm.shader != null and low_lm.shader.code == MapSH.BH_LENSED
					and int(low_lm.get_shader_parameter("map_stage")) == sector and (dm.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(lcap)
					and (dm2.get_shader_parameter("outer_cap") as Vector3).is_equal_approx(lcap),
					"Sector %d Low/Compatibility BH_LENSED binds map_stage=%d and S3 outer_cap" % [sector, sector])
				if sector == 3:
					var low_live_ok := true; var low_base := float(low_lm.get_meta("base_gain", 0.0))
					for pair in [[false, false], [true, false], [false, true], [true, true], [false, false]]:
						var rm := bool(pair[0]); var rf := bool(pair[1]); chart.set_accessibility(rm, rf)
						if not is_equal_approx(float(low_lm.get_shader_parameter("spin")), 0.0 if rm else 0.3) or not is_equal_approx(float(low_lm.get_shader_parameter("gain")), low_base * (0.88 if rf else 1.0)): low_live_ok = false
					_check(low_live_ok, "Sector 3 Low/Compatibility live set_accessibility honors all 4 comfort states")
		ui.queue_free()
		await process_frame
		await process_frame
	print("METRIC hollow_sun_debris_mesh_total=%d" % total_hs_debris_meshes)
	_check_broken_crown()

	# 2. Old Battlefield ("boneyard"): real Sector I/II/III graphs, clearance, asymmetric splits, RULEBOOK 6.9a (MI+MMI), shader cache.
	var min_pair_3d_margin := INF
	var min_pair_perp_margin := INF
	var min_node_xz_margin := INF
	var min_sun_3d_margin := INF
	var cut_offsets: Array[String] = []
	var boneyard_cases := [
		{"sector": 1, "quality": "high", "seed": 42},
		{"sector": 1, "quality": "low", "seed": 42},
		{"sector": 2, "quality": "high", "seed": 107},
		{"sector": 3, "quality": "high", "seed": 219},
	]
	for cfg in boneyard_cases:
		var built := await _open_map(int(cfg["sector"]), "boneyard", str(cfg["quality"]), int(cfg["seed"]))
		if built.is_empty():
			continue
		var c_by: RefCounted = built["C"]
		var chart: Control = built["chart"]
		var ui: CanvasLayer = built["ui"]
		if int(cfg["sector"]) > 1:
			var c0 := str(c_by.RUN["map"]["cols"][0][0]["type"])
			_check(c0 == "shipyard", "Boneyard S%d uses genuine genSector(%d) graph (col0=%s)" % [int(cfg["sector"]), int(cfg["sector"]), c0])
		var scenery: Node3D = chart.region_scenery
		var landmark: Node3D = scenery.get_node("Landmark")
		var graves: Array = []
		var factions := {}
		var classes := {}
		var archetypes := {}
		var split_count := 0
		var split_ok := true
		var authored_ok := true
		var no_primitive_or_glow := not _subtree_has_primitive_or_glow(landmark)
		var live_scraps_cold := true
		var live_scrap_mmis := 0
		for mmn in landmark.find_children("*", "MultiMeshInstance3D", true, false):
			live_scrap_mmis += 1
			var sm_sc := (mmn as MultiMeshInstance3D).material_override as ShaderMaterial
			if sm_sc == null or not is_zero_approx(float(sm_sc.get_shader_parameter("ember"))):
				live_scraps_cold = false
		if live_scrap_mmis == 0:
			live_scraps_cold = false
		var shared_shader_ok := true
		var aabb_overlaps := 0
		var pair_3d_ok := true
		var pair_perp_ok := true
		var node_clear_ok := true
		var sun_clear_ok := true
		var sun_r: float = float(chart.sys.sun_core_radius(Map3D.SUN_R)) * float(chart.sys.approach["disc_outer"])

		for grave in landmark.get_children():
			var gnode := grave as Node3D
			var body: Node3D = null
			for ch in gnode.get_children():
				if ch.has_meta("wreck"):
					body = ch
					break
			if body == null:
				continue
			var meta: Dictionary = body.get_meta("wreck")
			var wfac := str(meta["fac"])
			var wcls := str(meta["cls"])
			var expected_code := HT.code_for(wfac, wcls)
			if expected_code == "" or str(meta.get("code", "")) != expected_code:
				authored_ok = false
			for nd_ch in body.find_children("*", "Node3D", true, false):
				if nd_ch is ShipView:
					var sv := nd_ch as ShipView
					if sv.code == "" or sv.code != expected_code or sv.hull_source != "ships" or sv.hull_res == "":
						authored_ok = false
			factions[wfac] = true
			classes[wcls] = true
			archetypes[str(meta.get("archetype", ""))] = true
			var r_v := float(meta.get("radius", float(meta["length"]) * 0.6))
			var wb := _hull_body_world_aabb(body)
			graves.append({"name": gnode.name, "pos": gnode.global_position, "rot": gnode.rotation, "r": r_v, "meta": meta, "body": body, "aabb": wb})

			for id in chart._nodes:
				var nd: Dictionary = chart._nodes[id]
				var np: Vector3 = nd["pos"]
				var rr: float = float(nd.get("ring_r", Map3D.RING_R))
				var xz := Vector2(gnode.global_position.x - np.x, gnode.global_position.z - np.z).length()
				var margin := xz - (r_v + rr)
				min_node_xz_margin = minf(min_node_xz_margin, margin)
				if margin < 5.95:
					node_clear_ok = false
			var sun_m := gnode.global_position.distance_to(chart.sys.sun_pos) - (r_v + sun_r)
			min_sun_3d_margin = minf(min_sun_3d_margin, sun_m)
			if sun_m < 7.95:
				sun_clear_ok = false

			if bool(meta["split"]):
				split_count += 1
				var coff := absf(float(meta.get("cut_offset", 0.0)))
				if int(cfg["sector"]) == 1 and str(cfg["quality"]) == "high":
					cut_offsets.append("%.3f" % float(meta.get("cut_offset", 0.0)))
				var cdir: Vector3 = meta.get("cut_dir", Vector3.ZERO)
				if coff < 0.10 or body.get_child_count() < 8 or absf(cdir.length() - 1.0) > 0.02:
					split_ok = false
				var arch := str(meta.get("archetype", ""))
				var offs: Array = meta.get("piece_offsets", [])
				var rots: Array = meta.get("piece_rotations", [])
				if arch == "sheared_drift":
					if offs.size() != 2 or rots.size() != 2:
						split_ok = false
					else:
						var sep: float = (offs[1] as Vector3).distance_to(offs[0] as Vector3)
						var rdiff: float = ((rots[1] as Vector3) - (rots[0] as Vector3)).length()
						if sep < float(meta["length"]) * 0.45 or rdiff < 0.35:
							split_ok = false
				elif arch == "shattered_end":
					if offs.size() != 1:
						split_ok = false
				var found_split_mat := false
				for mi in body.find_children("*", "MeshInstance3D", true, false):
					var m := mi as MeshInstance3D
					if m.mesh == null:
						continue
					for s in m.mesh.get_surface_count():
						var ov := m.get_surface_override_material(s)
						if ov is ShaderMaterial and (ov as ShaderMaterial).shader != null:
							var sh := (ov as ShaderMaterial).shader
							if sh.code.contains("cut_jag") and sh.code.contains("hull_inv") and sh.code.contains("discard") and sh.code.contains("cull_disabled"):
								found_split_mat = true
								if sh != chart._dead_hull_shaders.get(true):
									shared_shader_ok = false
				if not found_split_mat:
					split_ok = false

		for i in graves.size():
			for j in range(i + 1, graves.size()):
				var gi: Dictionary = graves[i]
				var gj: Dictionary = graves[j]
				var d3: float = (gi["pos"] as Vector3).distance_to(gj["pos"] as Vector3)
				var dp: float = chart._cam_perp_dist(gi["pos"], gj["pos"])
				var sum_r: float = float(gi["r"]) + float(gj["r"])
				min_pair_3d_margin = minf(min_pair_3d_margin, d3 - sum_r)
				min_pair_perp_margin = minf(min_pair_perp_margin, dp - sum_r)
				if d3 < sum_r + 5.45:
					pair_3d_ok = false
				if dp < sum_r + 4.15:
					pair_perp_ok = false
				var bi: AABB = gi["aabb"]
				var bj: AABB = gj["aabb"]
				if bi.size != Vector3.ZERO and bj.size != Vector3.ZERO and bi.intersects(bj):
					aabb_overlaps += 1

		var parts: Dictionary = chart._parts(scenery)
		var layers_ok: bool = parts["vis"].all(func(v): return v.layers == Map3D.LAYER_SCENERY) and parts["lights"].all(func(l): return l[0].light_cull_mask == Map3D.LAYER_SCENERY)
		var tag := "Boneyard S%d %s seed=%d" % [int(cfg["sector"]), str(cfg["quality"]), int(cfg["seed"])]
		_check(graves.size() >= 8 and graves.size() <= 12 and factions.size() >= 3 and classes.size() >= 4 and split_count >= 4,
			"%s variety ok (wrecks=%d, factions=%d, classes=%d, splits=%d)" % [tag, graves.size(), factions.size(), classes.size(), split_count])
		_check(archetypes.has("hulk") and archetypes.has("sheared_drift") and archetypes.has("shattered_end") and split_ok and authored_ok,
			"%s asymmetric splits, authored hull codes and divergent piece poses valid" % tag)
		_check(no_primitive_or_glow and live_scraps_cold and shared_shader_ok and chart._dead_hull_shaders.size() <= 2,
			"%s RULEBOOK 6.9a clean across MI+MMI (zero PrimitiveMesh/GLOW, cold scraps) and cached shaders (%d)" % [tag, chart._dead_hull_shaders.size()])
		_check(pair_3d_ok and pair_perp_ok and aabb_overlaps == 0,
			"%s zero pairwise overlaps (3d_ok=%s, perp_ok=%s, aabb_overlaps=%d)" % [tag, str(pair_3d_ok), str(pair_perp_ok), aabb_overlaps])
		_check(node_clear_ok and sun_clear_ok and layers_ok,
			"%s clears all stops and Hollow Sun and isolates LAYER_SCENERY" % tag)
		root.remove_child(ui)
		_check(chart._dead_hull_shaders.is_empty(), "%s clears _dead_hull_shaders on _exit_tree" % tag)
		ui.queue_free()
		await process_frame
		await process_frame

	print("METRIC min_pair_3d_margin=%.2f min_pair_perp_margin=%.2f min_node_xz_margin=%.2f min_sun_3d_margin=%.2f split_cut_offsets=[%s]" % [
		min_pair_3d_margin, min_pair_perp_margin, min_node_xz_margin, min_sun_3d_margin, ", ".join(cut_offsets)])

	# 2b. All 6 sector factions: zero unauthored placeholders + missing-kit _dead_hull clean skip + placement exhaustion skip.
	var fac_smoke := await _open_map(1, "boneyard", "high", 515, "hullbreakers")
	if not fac_smoke.is_empty():
		var c_f: RefCounted = fac_smoke["C"]
		var ui_f: CanvasLayer = fac_smoke["ui"]
		var chart_f: Control = fac_smoke["chart"]
		for sfac in ALL_FACTIONS:
			c_f.RUN["map"]["fac"] = sfac
			c_f.RUN["map"]["region"] = "boneyard"
			chart_f.sync()
			var ok_f := await _wait_map(chart_f)
			var lm_f: Node3D = chart_f.region_scenery.get_node("Landmark")
			var fac_wreck_count := 0
			var fac_authored := true
			var fac_factions := {}
			var fac_classes := {}
			for grave in lm_f.get_children():
				for ch in grave.get_children():
					if not ch.has_meta("wreck"):
						continue
					fac_wreck_count += 1
					var wm: Dictionary = ch.get_meta("wreck")
					var wf := str(wm["fac"])
					var wc := str(wm["cls"])
					var exp_code := HT.code_for(wf, wc)
					fac_factions[wf] = true
					fac_classes[wc] = true
					if exp_code == "" or str(wm.get("code", "")) != exp_code:
						fac_authored = false
					for nd_ch in ch.find_children("*", "Node3D", true, false):
						if nd_ch is ShipView:
							var sv := nd_ch as ShipView
							if sv.code == "" or sv.code != exp_code or sv.hull_source != "ships" or sv.hull_res == "":
								fac_authored = false
			var fac_no_prim := not _subtree_has_primitive_or_glow(lm_f)
			_check(ok_f and fac_wreck_count == 9 and fac_authored and fac_no_prim and fac_factions.has(sfac) and fac_factions.size() >= 4 and fac_classes.size() >= 4,
				"Sector faction %s boneyard resolves all %d wrecks to authored hulls (factions=%d, classes=%d, zero PrimitiveMesh)" % [
					sfac, fac_wreck_count, fac_factions.size(), fac_classes.size()])

		# Direct _dead_hull guard on unauthored pairs (corsair|Battleship, deathless|Battleship) + missing-kit tear skip.
		var guard_holder := Node3D.new()
		chart_f.region_scenery.add_child(guard_holder)
		var g1 = chart_f._dead_hull(guard_holder, 7.0, false, "hullbreakers", "Battleship")
		var g2 = chart_f._dead_hull(guard_holder, 7.0, true, "eclipse", "Battleship", {"wreck_kit": []})
		var m1: Dictionary = g1.get_meta("wreck") if g1 != null else {}
		var m2: Dictionary = g2.get_meta("wreck") if g2 != null else {}
		_check(g1 != null and g2 != null
			and HT.code_for(str(m1.get("fac", "")), str(m1.get("cls", ""))) != ""
			and HT.code_for(str(m2.get("fac", "")), str(m2.get("cls", ""))) != ""
			and g2.get_child_count() == 2
			and not _subtree_has_primitive_or_glow(guard_holder),
			"_dead_hull resolves unauthored pairs (%s|%s, %s|%s) and skips tear chunks cleanly when strict kit is empty" % [
				str(m1.get("fac", "")), str(m1.get("cls", "")), str(m2.get("fac", "")), str(m2.get("cls", ""))])
		guard_holder.queue_free()

		# Placement exhaustion skip: impossible sun clearance and impossible blocking wreck return {} instead of overlapping fallback.
		var sample_specs: Array = chart_f._boneyard_wreck_specs("meridian")
		var ex_sun: Dictionary = chart_f._place_boneyard_wreck(sample_specs[0], [], 5000.0)
		var ex_crowd: Dictionary = chart_f._place_boneyard_wreck(sample_specs[0], [{"pos": Vector3.ZERO, "radius": 5000.0}], 10.0)
		_check(ex_sun.is_empty() and ex_crowd.is_empty(),
			"_place_boneyard_wreck returns {} and skips cleanly on placement exhaustion (sun=%s, crowd=%s)" % [
				str(ex_sun.is_empty()), str(ex_crowd.is_empty())])

		ui_f.queue_free()
		await process_frame
		await process_frame
	fac_smoke.clear()

	# 3. Upgraded asteroid rocks, dark mineral materials, hollow_asteroid collar, strict wreckage kit and missing-kit skip.
	_check_rocks_and_scraps()

	# 4. Smoke-build all 5 regions in High & Low quality reusing one UI cleanly and step _live_frame.
	var smoke := await _open_map(1, "boneyard", "high", 901)
	var region_ok := not smoke.is_empty() and bool(smoke["loaded"])
	if not smoke.is_empty():
		var c_s: RefCounted = smoke["C"]
		var ui_s: CanvasLayer = smoke["ui"]
		var chart_s: Control = smoke["chart"]
		for reg in ["boneyard", "world", "frontier", "nebula", "deep"]:
			for qv in ["high", "low"]:
				c_s.RUN["map"]["region"] = reg
				if reg == "nebula": chart_s.set_accessibility(false, true)
				ui_s.map_quality = qv
				chart_s.set_quality(qv)
				chart_s.sync()
				var ok_r := await _wait_map(chart_s)
				if reg == "nebula":
					var clouds: Array[ShaderMaterial] = []
					for mesh in chart_s.root3.find_children("*", "MeshInstance3D", true, false):
						var mat := mesh.material_override as ShaderMaterial
						if mat != null and mat.shader != null and mat.shader.code == MapSH.CLOUD:
							clouds.append(mat)
					var storms := clouds.filter(func(m): return m.get_shader_parameter("storm") > 0.0)
					_check(storms.size() == (33 + 8 if qv == "high" else 22 + 4)
						and MapSH.CLOUD.contains("storm > 0.0 && !reduce_flashing"),
						qv + " regional and landmark storm flashes share the accessibility guard")
					for reduced in [true, false, true]:
						_check(clouds.all(func(m): return m.get_shader_parameter("reduce_flashing") == reduced),
							qv + " all cloud cards honor Reduce Flashing " + str(reduced))
						chart_s.set_accessibility(false, not reduced)
				chart_s._live_frame(0.1)
				if not ok_r or chart_s.region_scenery == null or str(chart_s.region_scenery.get_meta("region", "")) != reg:
					region_ok = false
		ui_s.queue_free()
		await process_frame
		await process_frame
	smoke.clear()
	_check(region_ok, "All 5 campaign regions build and animate cleanly in both High and Low quality")

	OS.remove_logger(logger)
	_check(PG.count == 0, "PlaceholderGuard count stayed 0 across the entire polish check (count=%d)" % PG.count)
	_check(logger.lines.is_empty(), "zero Godot engine, script, or placeholder hull errors with zero suppression (%d errors: %s)" % [
		logger.lines.size(), "; ".join(logger.lines.slice(0, 4))])

	_use_manifest(orig_manifest_path)
	_cleanup_fixture(fx)
	StaticCaches.clear_all()
	await process_frame
	print("Campaign map polish 3614: " + ("PASS" if _fails == 0 else "FAIL (%d)" % _fails) + " (%d checks)" % _checks)
	quit(0 if _fails == 0 else 1)
