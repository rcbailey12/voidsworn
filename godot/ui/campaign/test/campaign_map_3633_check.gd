extends SceneTree
# Issue 3633 headless regression check for campaign map 3D updates (Ryan Dec 10 review):
# 1. Jump Gate 3D landmark & exit stop marker on Sectors I and II (sector < 3) ONLY; absent on Sector III (Hollow Sun finale).
#    - Custom faceted ArrayMesh via SurfaceTool (zero PrimitiveMesh, zero procedural noise volumetric shaders).
#    - Clears boss hull and Hollow Sun disc; boss stop click/pick hit test remains unobstructed across Sectors 1, 2, 3.
# 2. Old Battlefield ("boneyard") wrecks & scraps keep cold faction materials (zero orange embers) with no glowing sun rim
#    (issue 4136, note 002) and the shared dead wreck finish, plus CRLF-safe shader output.
# 3. Asteroid Frontier ("frontier") breaks up the linear fence row into asymmetric multi-tier pockets, hero monoliths,
#    sweeping pebble drift (wide scale contrast, 2D XZ + Y non-collinearity, varied rock meshes/orientations/aspects),
#    dark mineral ROCK_HI quality, and zero repeating linear row of wrecks or mining rigs.
# 4. Zero PlaceholderGuard hits and zero Godot/script/shader errors across Sectors 1-3, boneyard, and frontier.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const System := preload("res://ui/campaign/map3d_system.gd")
const Props := preload("res://ui/campaign/map3d_props.gd")
const ShaderKeep := preload("res://render/shader_keep.gd")
const MapSH := preload("res://ui/campaign/map3d_shaders.gd")
const HT := preload("res://render/hull_table.gd")
const ShipView := preload("res://render/ship_view.gd")
const PG := preload("res://render/placeholder_guard.gd")
const LIVING := preload("res://world/world_living.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const FIXTURE_DIR := "user://check_3633_fixture"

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
		if msg.contains("World bake compute failed, trying raster:"):
			return
		if msg.contains(".godot/imported/") or msg.contains("res://world/sky/"):
			return
		lines.append(msg)


func _init() -> void:
	GUARD.arm(self, "campaign_map_3633_check", 180.0)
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
	return {
		"hull": hull_path,
		"manifest": manifest_path,
		"missing_manifest": FIXTURE_DIR.path_join("no_such_manifest.json"),
	}


func _cleanup_fixture(fx: Dictionary) -> void:
	for key in ["hull", "manifest"]:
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
	root.add_child(ui)
	ui.map_quality = quality
	ui.bind(c)
	var chart: Control = ui.map3d
	chart.set_quality(quality)
	await process_frame
	chart.sync()
	var loaded := await _wait_map(chart)
	if loaded:
		chart._cancel_arrival_tween()
		chart._cam_focus = Vector3.ZERO
		chart._cam_zoom = 1.0
		chart._live_frame(0.1)
		chart.overlay.queue_redraw()
		await process_frame
		await process_frame
	return {"C": c, "ui": ui, "chart": chart, "loaded": loaded}


func _validate_array_mesh(mesh: Mesh, label: String) -> bool:
	if mesh == null or mesh is PrimitiveMesh or not (mesh is ArrayMesh):
		_check(false, label + ": expected non-primitive ArrayMesh")
		return false
	if mesh.get_surface_count() <= 0:
		_check(false, label + ": empty ArrayMesh surfaces")
		return false
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var aabb := mesh.get_aabb()
	var bad := 0
	for i in verts.size():
		if not verts[i].is_finite():
			bad += 1
		if i < norms.size():
			var n := norms[i]
			if not n.is_finite() or absf(n.length() - 1.0) > 0.08:
				bad += 1
	var ok := verts.size() >= 24 and norms.size() == verts.size() and bad == 0 and aabb.size.length() > 0.2
	_check(ok, "%s valid ArrayMesh (verts=%d, bad=%d, aabb=(%.2f,%.2f,%.2f))" % [
		label, verts.size(), bad, aabb.size.x, aabb.size.y, aabb.size.z])
	return ok


# Issue 4136: a dead map hull carries the shared cold wreck rule in its shader, which never writes any light.
func _is_cold(m: ShaderMaterial, fac: String, ceiling: float) -> bool:
	if not DEAD.is_dead_material(m) or m.shader == null:
		return false
	var code := m.shader.code
	var limits: Vector4 = m.get_shader_parameter(DEAD.LIMITS)
	return code.contains(DEAD.LIMITS) and not code.contains("EMISSION") \
		and is_equal_approx(limits.z, DEAD.metallic_cap(fac)) and limits.y <= ceiling + 1e-6


# A dead scrap keeps the plain rock shader (so the prebuilt shader bank has it) and is cold through its settings alone.
func _is_cold_scrap(m: ShaderMaterial, fac: String) -> bool:
	if not DEAD.is_dead_material(m) or m.shader != ShaderKeep.of(MapSH.ROCK):
		return false
	var metal := 0.0 if fac in ["chorus", "glasswrights"] else Map3D.COLD_ROCK_METAL
	return m.get_shader_parameter("metal") == metal and m.get_shader_parameter("ember") == 0.0 \
		and m.get_shader_parameter("rim_strength") == 0.0 \
		and DEAD.linear_luma(m.get_shader_parameter("tint")) * Map3D.ROCK_PEAK <= DEAD.SCRAP_BAND.y + 1e-4


func _check_jump_gates() -> void:
	for sector: int in [1, 2, 3]:
		var built := await _open_map(sector, "world", "high", 3633 + sector * 17)
		_check(not built.is_empty() and bool(built["loaded"]), "Sector %d campaign map loads cleanly" % sector)
		if built.is_empty():
			continue
		var c_sec: RefCounted = built["C"]
		var ui: CanvasLayer = built["ui"]
		var chart: Control = built["chart"]
		var last_col: Array = c_sec.RUN["map"]["cols"].back()
		var boss_id := str(last_col[0]["id"])
		var boss_d: Dictionary = chart._nodes[boss_id]
		var boss_pos: Vector3 = boss_d["pos"]
		var gate: Node3D = chart.root3.get_node_or_null("JumpGate")
		var spur: Node3D = chart.root3.get_node_or_null("GateExitSpur")

		if sector < 3:
			_check(gate != null and gate == chart._jump_gate and spur != null,
				"Sector %d builds JumpGate landmark and GateExitSpur at exit boss stop" % sector)
			if gate != null:
				var part_names := {}
				var prim_count := 0
				var noise_shader_count := 0
				var add_glow_count := 0
				for mi_node in gate.find_children("*", "MeshInstance3D", true, false):
					var mi := mi_node as MeshInstance3D
					part_names[mi.name] = true
					if mi.mesh is PrimitiveMesh:
						prim_count += 1
					_validate_array_mesh(mi.mesh, "Sector %d JumpGate/%s" % [sector, mi.name])
					if mi.material_override is BaseMaterial3D:
						var bm := mi.material_override as BaseMaterial3D
						if bm.blend_mode == BaseMaterial3D.BLEND_MODE_ADD or bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
							add_glow_count += 1
					if mi.material_override is ShaderMaterial and (mi.material_override as ShaderMaterial).shader != null:
						var scode := (mi.material_override as ShaderMaterial).shader.code
						if scode.contains("mfbm") or scode.contains("voronoi"):
							noise_shader_count += 1
						if scode.contains("blend_add"):
							add_glow_count += 1
				var mm_prim := 0
				for mm_node in gate.find_children("*", "MultiMeshInstance3D", true, false):
					var mmi := mm_node as MultiMeshInstance3D
					if mmi.multimesh != null and mmi.multimesh.mesh is PrimitiveMesh:
						mm_prim += 1
				_check(part_names.size() == 3
					and part_names.has("OuterRing") and part_names.has("Pylons")
					and part_names.has("WaveguideCollar") and not part_names.has("ApertureSheen")
					and add_glow_count == 0 and prim_count == 0 and mm_prim == 0 and noise_shader_count == 0,
					"Sector %d JumpGate has 3 architectural ArrayMesh parts, 0 ApertureSheen/additive glow, 0 PrimitiveMesh, 0 procedural noise shaders" % sector)
				if spur is MeshInstance3D:
					_check((spur as MeshInstance3D).mesh is ArrayMesh and not ((spur as MeshInstance3D).mesh is PrimitiveMesh),
						"Sector %d GateExitSpur uses non-primitive ArrayMesh" % sector)
				var boss_dist := gate.position.distance_to(boss_pos)
				var sun_disc_r := float(chart.sys.sun_core_radius(Map3D.SUN_R)) * float(chart.sys.approach["disc_outer"])
				var sun_pos: Vector3 = chart.sys.sun_pos
				var sun_margin := gate.position.distance_to(sun_pos) - sun_disc_r
				_check(boss_dist >= 6.0 and boss_dist <= 13.0 and sun_margin >= 4.0,
					"Sector %d JumpGate frames boss stop (dist=%.2f) and clears Hollow Sun disc (margin=%.2f)" % [
						sector, boss_dist, sun_margin])
				_check(bool(chart._exit_gate_marker_drawn) and str(chart._exit_gate_boss_id) == boss_id,
					"Sector %d draws exit jump gate portal cue on boss stop marker" % sector)
				# Verify subtle inner waveguide rotation respects reduce_motion.
				var inner: Node3D = chart._jump_gate_inner
				var z0 := inner.rotation.z if inner != null else 0.0
				chart._live_frame(0.5)
				var z1 := inner.rotation.z if inner != null else 0.0
				chart.set_accessibility(true, false)
				chart._live_frame(0.5)
				var z2 := inner.rotation.z if inner != null else 0.0
				chart.set_accessibility(false, false)
				_check(inner != null and not is_equal_approx(z0, z1) and is_equal_approx(z1, z2),
					"Sector %d JumpGate inner waveguide animates smoothly and freezes under reduce_motion" % sector)
		else:
			_check(gate == null and chart._jump_gate == null and spur == null and not bool(chart._exit_gate_marker_drawn),
				"Sector 3 omits JumpGate landmark and portal marker (finale stays Hollow Sun)")

		# Boss stop click/pick hit tests must remain unobstructed on Sectors 1, 2, and 3.
		chart.overlay.queue_redraw()
		await process_frame
		await process_frame
		var scale_k: float = ui.k
		var boss_rect: Rect2 = chart._body_rect(boss_id, scale_k)
		var hit_center: String = chart._node_at(boss_rect.get_center())
		var hit_edge: String = chart._node_at(Vector2(boss_rect.end.x - 3.0 * scale_k, boss_rect.get_center().y))
		var icon_box: Rect2 = chart._icon_hits.get(boss_id, Rect2())
		var hit_icon: String = chart._node_at(icon_box.get_center()) if icon_box.has_area() else ""
		_check(hit_center == boss_id and hit_edge == boss_id and hit_icon == boss_id and boss_rect.size.x < 260.0 * scale_k,
			"Sector %d boss stop click/pick unobstructed (center=%s, edge=%s, icon=%s, body_w=%.1f)" % [
				sector, hit_center, hit_edge, hit_icon, boss_rect.size.x])

		# Also verify Low quality rebuild on Sector 1 keeps clean JumpGate ArrayMesh.
		if sector == 1:
			await _check_hulls(chart)
			var low_gate: Node3D = chart.root3.get_node_or_null("JumpGate")
			var low_prims := 0
			if low_gate != null:
				for mi_l in low_gate.find_children("*", "MeshInstance3D", true, false):
					if (mi_l as MeshInstance3D).mesh is PrimitiveMesh:
						low_prims += 1
			_check(low_gate != null and low_prims == 0,
				"Sector 1 Low quality keeps non-primitive ArrayMesh JumpGate")

		ui.queue_free()
		await process_frame
		await process_frame


func _check_grave_materials(landmark: Node3D, sector_fac: String) -> void:
	var shapes := []
	for field in landmark.get_children():
		for body in field.get_children():
			if not body.has_meta("wreck"):
				continue
			var wreck: Dictionary = body.get_meta("wreck")
			var fac: String = wreck["fac"]
			var split: bool = wreck["split"]
			if fac == sector_fac:
				shapes.append(split)
			var nonmetal := fac in ["chorus", "glasswrights"]
			var kit := LIVING.faction_wreck_entries([fac]).map(func(entry): return entry["mesh"])
			if kit.is_empty():
				kit = LIVING.wreck_pieces_strict()
			var hulls := 0
			var chunks := 0
			var scraps := 0
			var ok := true
			for mi: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
				if mi.get_parent() == body:
					chunks += 1
					var chunk := mi.material_override as ShaderMaterial
					ok = ok and kit.has(mi.mesh) and chunk != null and _is_cold_scrap(chunk, fac)
					continue
				if not mi.visible or mi.mesh == null:
					continue
				for surface in mi.mesh.get_surface_count():
					hulls += 1
					var hull := mi.get_active_material(surface) as ShaderMaterial
					# Hull shaders have no ember channel and, since issue 4136, no sun rim.
					ok = ok and hull != null and hull.get_shader_parameter("metal") == (0.0 if nonmetal else 0.30) \
						and hull.get_shader_parameter("windows") == 0.0 and not hull.shader.code.contains("ember") \
						and not hull.shader.code.contains("rim_strength") and _is_cold(hull, fac, DEAD.hulk_band(fac).y)
			for batch in field.get_children():
				if batch is MultiMeshInstance3D:
					var scrap := batch.material_override as ShaderMaterial
					ok = ok and kit.has(batch.multimesh.mesh) and scrap != null and _is_cold_scrap(scrap, fac)
					scraps += 1
			_check(ok and hulls > 0 and chunks > 0 and scraps > 0,
				"%s %s uses cold faction materials on %d surfaces, %d chunks and %d scrap batches" % [
					fac, wreck["archetype"], hulls, chunks, scraps])
	_check(shapes.has(true) and shapes.has(false), "%s has both torn and intact wrecks" % sector_fac)


func _check_scrap_batches(system: System) -> void:
	var source := LIVING.wreck_pieces_strict()
	if source.is_empty():
		_check(false, "authored scrap fixture available")
		return
	var kit := []
	for i in 6:
		kit.append(source[i % source.size()].duplicate())
	var seen := {}
	for site in 7:
		var field := Node3D.new()
		field.name = "Grave%d" % site
		var n := 8 if site == 0 else 3
		var reference := RandomNumberGenerator.new()
		reference.seed = 3704
		for i in n * 11:
			reference.randf()
		system.rng.seed = 3704
		system.wreck_scraps(field, n, 3.0, Color.WHITE, kit)
		var meshes := []
		var total := 0
		for batch: MultiMeshInstance3D in field.get_children():
			var mm := batch.multimesh
			meshes.append(mm.mesh)
			total += mm.instance_count
			_check(mm.instance_count > 0, "scrap batches are never empty")
			if site > 0: seen[mm.mesh] = true
		_check(total == n and meshes.size() == mini(n, kit.size()) and system.rng.state == reference.state,
			"%s keeps the piece count and seeded scatter draws" % field.name)
		if site == 0: _check(meshes == kit, "large fields use all six authored meshes in kit order")
		field.free()
	_check(seen.size() == kit.size(), "small fields rotate through all six meshes")


func _check_boneyard_cold_wrecks(fx: Dictionary) -> void:
	var system := System.new()
	system.rng = RandomNumberGenerator.new()
	_check_scrap_batches(system)
	var field := Node3D.new()
	system.rng.seed = 3702
	system.wreck_scraps(field, 8, 3.0)
	var after_default: int = system.rng.state
	system.rng.seed = 3702
	system.wreck_scraps(field, 8, 3.0, Color.WHITE, null, "chorus")
	_check(system.rng.state == after_default and System.wreck_meshes("missing") == LIVING.wreck_pieces_strict(),
		"faction scrap preserves scatter draws and missing factions fall back to the authored kit")
	field.free()

	# 1. CRLF-safe shader output, no glowing sun rim on either dead_hull (issue 4136); ROCK keeps its rim for live scenery.
	var sh_src := FileAccess.get_file_as_string("res://ui/campaign/map3d_shaders.gd")
	var crlf_src := sh_src.replace("\r\n", "\n").replace("\n", "\r\n")
	var crlf_script := GDScript.new()
	crlf_script.source_code = crlf_src
	var crlf_err := crlf_script.reload()
	var dh_intact := MapSH.dead_hull(false)
	var dh_split := MapSH.dead_hull(true)
	var crlf_intact: String = str(crlf_script.call("dead_hull", false)) if crlf_err == OK else ""
	var crlf_split: String = str(crlf_script.call("dead_hull", true)) if crlf_err == OK else ""
	_check(crlf_err == OK
		and crlf_src.contains("\r\n")
		and not crlf_intact.contains("\r") and not crlf_split.contains("\r")
		and crlf_intact == dh_intact and crlf_split == dh_split
		and not dh_intact.contains("rim_col") and not dh_intact.contains("rim_strength") and not dh_intact.contains("sun_rim")
		and not dh_intact.contains("EMISSION") and dh_intact.contains(DEAD.LIMITS)
		and not dh_intact.contains("win_col * wmask")
		and not dh_split.contains("rim_col") and not dh_split.contains("rim_strength") and not dh_split.contains("sun_rim")
		and not dh_split.contains("EMISSION") and dh_split.contains(DEAD.LIMITS)
		and not dh_split.contains("hot_lip") and not dh_split.contains("ember_gain")
		and MapSH.ROCK.contains("sun_pos") and MapSH.ROCK.contains("rim_col") and MapSH.ROCK.contains("rim_strength")
		and MapSH.ROCK.contains("sun_rim"),
		"dead_hull(false/true) emit nothing, ROCK keeps its scenery rim, and the shader output stays CRLF-safe LF")
	_check(MapSH.ROCK.contains("transpose(inverse(mat3(MODEL_MATRIX))) * NORMAL")
		and not MapSH.ROCK.contains("MODEL_NORMAL_MATRIX")
		and not MapSH.ROCK.contains("MODEL_MATRIX * vec4(NORMAL")
		and not dh_intact.contains("MODEL_MATRIX * vec4(NORMAL") and not dh_split.contains("MODEL_MATRIX * vec4(NORMAL"),
		"ROCK uses explicit transpose(inverse(mat3(MODEL_MATRIX))) * NORMAL for MultiMesh instances and dead_hull never does it by hand")
	# Programmatically verify inverse-transpose normal accuracy on a non-uniformly scaled MultiMesh scrap instance
	# matching map3d_system.gd:456-458 (basis.scaled(aspect * sc)): 0 deg error vs ~35 deg error from raw basis.
	var scrap_rot := Basis.from_euler(Vector3(0.45, 1.10, -0.62))
	var scrap_aspect := Vector3(1.35, 0.70, 0.75)
	var scrap_sc := 0.40
	var scrap_basis := scrap_rot.scaled(scrap_aspect * scrap_sc)
	var scrap_xf := Transform3D(scrap_basis, Vector3(2.4, -0.3, 1.6))
	var scrap_mm := MultiMesh.new()
	scrap_mm.transform_format = MultiMesh.TRANSFORM_3D
	scrap_mm.instance_count = 1
	scrap_mm.set_instance_transform(0, scrap_xf)
	var mm_xf := scrap_mm.get_instance_transform(0)
	if mm_xf == Transform3D.IDENTITY:
		mm_xf = scrap_xf
	var parent_rot := Basis.from_euler(Vector3(-0.18, 0.52, 0.24))
	var model_m := parent_rot * mm_xf.basis
	var n_local := (scrap_rot.inverse() * Vector3(1.0, 1.0, 0.0).normalized()).normalized()
	var t1 := (scrap_rot.inverse() * Vector3(1.0, -1.0, 0.0).normalized()).normalized()
	var t2 := n_local.cross(t1).normalized()
	var n_true := (model_m * t1).cross(model_m * t2).normalized()
	if n_true.dot((model_m * n_local).normalized()) < 0.0:
		n_true = -n_true
	var n_inv_t := (model_m.inverse().transposed() * n_local).normalized()
	var n_raw := (model_m * n_local).normalized()
	var inv_t_err_deg := rad_to_deg(n_inv_t.angle_to(n_true))
	var raw_err_deg := rad_to_deg(n_raw.angle_to(n_true))
	_check(inv_t_err_deg < 0.01 and raw_err_deg >= 30.0,
		"Non-uniformly scaled MultiMesh scrap normal matches exact inverse-transpose (inv_t_err=%.4f deg, raw_basis_err=%.2f deg)" % [
			inv_t_err_deg, raw_err_deg])

	# 2. Live boneyard on Sectors 1 and 2: cold wrecks, no glowing rim, and an almost white edge light on the scenery layer.
	for sector: int in [1, 2]:
		var sector_fac := "chorus" if sector == 1 else "glasswrights"
		var built := await _open_map(sector, "boneyard", "high", 3633 + sector * 31, sector_fac)
		_check(not built.is_empty() and bool(built["loaded"]), "Boneyard Sector %d loads cleanly" % sector)
		if built.is_empty():
			continue
		var ui: CanvasLayer = built["ui"]
		var chart: Control = built["chart"]
		var landmark: Node3D = chart.region_scenery.get_node("Landmark")
		_check_grave_materials(landmark, sector_fac)
		var hull_mats_checked := 0
		var hull_cold := true
		var scrap_mats_checked := 0
		var scrap_cold := true
		var prim_hits := 0
		for mi_n in landmark.find_children("*", "MeshInstance3D", true, false):
			var mi := mi_n as MeshInstance3D
			if not mi.visible or mi.mesh == null:
				continue
			if mi.mesh is PrimitiveMesh:
				prim_hits += 1
			var ov := mi.material_override
			if ov is ShaderMaterial:
				var sm := ov as ShaderMaterial
				if sm.shader != null and sm.shader.code.contains("smoulder"):
					scrap_mats_checked += 1
					if not is_zero_approx(float(sm.get_shader_parameter("ember"))) or not DEAD.is_dead(mi) \
							or not is_zero_approx(float(sm.get_shader_parameter("rim_strength") if sm.get_shader_parameter("rim_strength") != null else 0.0)):
						scrap_cold = false
			for s in mi.mesh.get_surface_count():
				var sov := mi.get_surface_override_material(s)
				if sov is ShaderMaterial:
					var hsm := sov as ShaderMaterial
					hull_mats_checked += 1
					if not is_zero_approx(float(hsm.get_shader_parameter("windows"))) or not DEAD.is_dead(mi) or hsm.shader.code.contains("rim_col"):
						hull_cold = false
		for mm_n in landmark.find_children("*", "MultiMeshInstance3D", true, false):
			var mmi := mm_n as MultiMeshInstance3D
			if mmi.multimesh != null and mmi.multimesh.mesh is PrimitiveMesh:
				prim_hits += 1
			var msm := mmi.material_override as ShaderMaterial
			if msm != null:
				scrap_mats_checked += 1
				if not is_zero_approx(float(msm.get_shader_parameter("ember"))) or not is_zero_approx(float(msm.get_shader_parameter("rim_strength"))) \
						or not DEAD.is_dead(mmi):
					scrap_cold = false
		var sun_rim_dir_light := landmark.get_node_or_null("BoneyardSunRim") as DirectionalLight3D
		var light_ok := sun_rim_dir_light != null \
			and sun_rim_dir_light.light_cull_mask == Map3D.LAYER_SCENERY \
			and minf(sun_rim_dir_light.light_color.g, sun_rim_dir_light.light_color.b) >= 0.8 * sun_rim_dir_light.light_color.r
		_check(hull_mats_checked >= 9 and hull_cold and scrap_mats_checked >= 10 and scrap_cold and light_ok and prim_hits == 0,
			"Boneyard S%d keeps %d hull surfaces and %d scrap batches cold with no orange rim (prim=%d)" % [
				sector, hull_mats_checked, scrap_mats_checked, prim_hits])
		ui.queue_free()
		await process_frame
		await process_frame

	# 3. Bare missing-manifest boneyard + frontier region rebuilds keep PG.count == 0 cleanly.
	var bare_ctx := await _open_map(1, "boneyard", "high", 3633, "meridian")
	if not bare_ctx.is_empty():
		var bare_chart: Control = bare_ctx["chart"]
		var bare_ui: CanvasLayer = bare_ctx["ui"]
		_check_grave_materials(bare_chart.region_scenery.get_node("Landmark"), "meridian")
		var pg_before: int = PG.count
		_use_manifest(str(fx["missing_manifest"]))
		for reg_name in ["boneyard", "frontier"]:
			bare_chart.sys.region = reg_name
			if bare_chart.region_scenery != null:
				bare_chart.root3.remove_child(bare_chart.region_scenery)
				bare_chart.region_scenery.free()
				bare_chart.region_scenery = null
			bare_chart._build_region()
		_check(PG.count == pg_before, "Missing-manifest boneyard and frontier region builds keep PlaceholderGuard count unchanged (%d)" % PG.count)
		bare_ui.queue_free()
		await process_frame
		await process_frame
	_use_manifest(str(fx["manifest"]))


func _check_frontier_breakup() -> void:
	for cfg in [{"sector": 1, "quality": "high", "seed": 3633}, {"sector": 1, "quality": "low", "seed": 3633}, {"sector": 2, "quality": "high", "seed": 3699}]:
		var sector: int = int(cfg["sector"])
		var quality: String = str(cfg["quality"])
		var built := await _open_map(sector, "frontier", quality, int(cfg["seed"]), "hullbreakers")
		_check(not built.is_empty() and bool(built["loaded"]), "Frontier S%d (%s) loads cleanly" % [sector, quality])
		if built.is_empty():
			continue
		var ui: CanvasLayer = built["ui"]
		var chart: Control = built["chart"]
		var scenery: Node3D = chart.region_scenery
		var rock_positions: Array[Vector3] = []
		var rock_scales: Array[float] = []
		var rock_meshes := {}
		var rot_buckets := {}
		var non_uniform_rocks := 0
		var total_cluster_rocks := 0
		var rock_shader_ok := true
		var wreck_count := 0
		var rig_nodes := 0

		for nd in scenery.find_children("*", "Node3D", true, false):
			if nd.has_meta("wreck"):
				wreck_count += 1
			if nd.name.begins_with("FrontierCluster") or nd.name.begins_with("HeroMonolith"):
				for child in nd.get_children():
					if child is Node3D and child.get_child_count() >= 5 and child.find_children("*", "MeshInstance3D", true, false).any(func(x): return (x as MeshInstance3D).mesh is BoxMesh):
						rig_nodes += 1

		for mi_n in scenery.find_children("*", "MeshInstance3D", true, false):
			var mi := mi_n as MeshInstance3D
			if not mi.visible or mi.mesh == null:
				continue
			var sm := mi.material_override as ShaderMaterial
			if sm != null and sm.shader != null and sm.shader.code.contains("ridge_n"):
				rock_meshes[mi.mesh.get_instance_id()] = true
				var gxf := mi.global_transform
				var sc_v := gxf.basis.get_scale()
				var span := maxf(sc_v.x, maxf(sc_v.y, sc_v.z))
				rock_positions.append(gxf.origin)
				rock_scales.append(span)
				if not sm.shader.code.contains("EMISSION = vec3(0.0);"):
					rock_shader_ok = false
		for mm_n in scenery.find_children("*", "MultiMeshInstance3D", true, false):
			var mmi := mm_n as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm == null or mm.mesh == null:
				continue
			var sm_m := mmi.material_override as ShaderMaterial
			if sm_m == null or sm_m.shader == null or not sm_m.shader.code.contains("ridge_n"):
				continue
			if not sm_m.shader.code.contains("EMISSION = vec3(0.0);"):
				rock_shader_ok = false
			rock_meshes[mm.mesh.get_instance_id()] = true
			var parent_xf := mmi.global_transform
			var stored_xforms: Array = mmi.get_meta("scatter_xforms", [])
			for i in mm.instance_count:
				var local_xf := mm.get_instance_transform(i)
				if local_xf == Transform3D.IDENTITY and i < stored_xforms.size():
					local_xf = stored_xforms[i] as Transform3D
				var ixf := parent_xf * local_xf
				var sc_i := ixf.basis.get_scale()
				var s_max := maxf(sc_i.x, maxf(sc_i.y, sc_i.z))
				var s_min := minf(sc_i.x, minf(sc_i.y, sc_i.z))
				rock_positions.append(ixf.origin)
				rock_scales.append(s_max)
				total_cluster_rocks += 1
				if s_min > 0.001 and s_max / s_min >= 1.12:
					non_uniform_rocks += 1
				var eul := ixf.basis.orthonormalized().get_euler()
				var bkey := "%d_%d_%d" % [int(round(eul.x * 2.0)), int(round(eul.y * 2.0)), int(round(eul.z * 2.0))]
				rot_buckets[bkey] = true

		# 2D XZ covariance eigenvalues to prove genuine non-collinear spatial breakup (not a 1D fence row).
		var mean := Vector3.ZERO
		var min_y := INF
		var max_y := -INF
		for p in rock_positions:
			mean += p
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
		if not rock_positions.is_empty():
			mean /= float(rock_positions.size())
		var cxx := 0.0
		var czz := 0.0
		var cxz := 0.0
		for p in rock_positions:
			var dx := p.x - mean.x
			var dz := p.z - mean.z
			cxx += dx * dx
			czz += dz * dz
			cxz += dx * dz
		var inv_n := 1.0 / float(maxi(1, rock_positions.size()))
		cxx *= inv_n
		czz *= inv_n
		cxz *= inv_n
		var tr := cxx + czz
		var disc := sqrt(maxf(0.0, (cxx - czz) * (cxx - czz) + 4.0 * cxz * cxz))
		var lam_max := (tr + disc) * 0.5
		var lam_min := maxf(0.0, (tr - disc) * 0.5)
		var perp_std := sqrt(lam_min)
		var axis_ratio := sqrt(lam_min / maxf(lam_max, 1e-4))
		var y_span := max_y - min_y
		var min_sc := INF
		var max_sc := 0.0
		for sc_v in rock_scales:
			min_sc = minf(min_sc, sc_v)
			max_sc = maxf(max_sc, sc_v)
		var scale_ratio := max_sc / maxf(min_sc, 0.001)
		var non_uniform_frac := float(non_uniform_rocks) / float(maxi(1, total_cluster_rocks))
		var parts: Dictionary = chart._parts(scenery)
		var layers_ok: bool = parts["vis"].all(func(v): return v.layers == Map3D.LAYER_SCENERY)
		var tag := "Frontier S%d %s" % [sector, quality]

		_check(perp_std >= 12.0 and axis_ratio >= 0.30 and y_span >= 5.5,
			"%s non-collinear 3D scatter (perp_std=%.2f, axis_ratio=%.2f, y_span=%.2f, rocks=%d)" % [
				tag, perp_std, axis_ratio, y_span, rock_positions.size()])
		_check(max_sc >= 8.0 and min_sc <= 0.55 and scale_ratio >= 16.0,
			"%s dramatic scale contrast between hero monoliths and drift pebbles (max=%.2f, min=%.2f, ratio=%.1fx)" % [
				tag, max_sc, min_sc, scale_ratio])
		_check(rock_meshes.size() >= 8 and rot_buckets.size() >= 30 and non_uniform_frac >= 0.70 and rock_shader_ok,
			"%s varied rock variants (%d), 3D orientations (%d), non-uniform aspects (%.0f%%) and dark mineral ROCK_HI" % [
				tag, rock_meshes.size(), rot_buckets.size(), non_uniform_frac * 100.0])
		_check(wreck_count <= 1 and rig_nodes == 0 and layers_ok,
			"%s removes repeating linear wreck/rig row (wrecks=%d, cluster_rigs=%d, layers_ok=%s)" % [
				tag, wreck_count, rig_nodes, str(layers_ok)])

		ui.queue_free()
		await process_frame
		await process_frame


# Refs #3648. CPU-only checks for sector reuse, truss batching and live comfort settings.
class MapHost extends RefCounted:
	var C := {"RUN": {"sector": 1, "pos": "a"}}
	func px(value): return value


class SurfaceWorld extends Node3D:
	var calls := 0
	func surface_material(_direction: Vector3) -> ShaderMaterial:
		calls += 1
		return ShaderMaterial.new()


class CountingSystem extends System:
	var curves := 0
	func lane_curve(a: Vector3, b: Vector3) -> Curve3D:
		curves += 1
		return super.lane_curve(a, b)


func _check_map_performance() -> void:
	var chart := Map3D.new()
	chart.ui = MapHost.new()
	chart.backdrop = true
	root.add_child(chart)
	chart.set_process(false)
	chart.root3 = Node3D.new()
	chart.vp.add_child(chart.root3)
	var system := CountingSystem.new()
	system.rng = RandomNumberGenerator.new()
	system.set_sector(1)
	chart.sys = system
	var storm := Node3D.new()
	Props.new(system).storm_core(storm)
	var atmospheric := storm.get_child_count() > 0
	for node in storm.get_children():
		atmospheric = atmospheric and node.mesh is QuadMesh and node.material_override is ShaderMaterial
	_check(atmospheric, "storm core uses only diffuse glow cards")
	storm.free()
	var unique := {}
	for row in Map3D.FAR_DERELICTS:
		var code := HT.code_for(row[0], Map3D.WRECK_TIER_CLASSES[row[1]][0])
		if not code.is_empty():
			unique[code] = true
	_check(unique.size() == 3, "far derelicts use three distinct hulls")
	_check_shaders(chart, system)
	_check_routes(chart, system)
	for quality in [1.0, 0.0]:
		system.q = quality
		_check_gantry(chart, system)
		_check_shipyards(chart, system)
	_check_camera(chart)
	chart.free()


func _check_shaders(chart: Map3D, system: System) -> void:
	var a := system.mat("GLOW", {"gain": 1.0})
	var b := System.new().mat("GLOW", {"gain": 0.25})
	_check(a.shader == b.shader and a.shader == ShaderKeep.get_kept(System.SH.GLOW)
		and a != b and a.get_shader_parameter("gain") == 1.0, "shared code with private uniforms")
	for split in [false, true]:
		var shader := chart._dead_hull_shader(split)
		_check(shader == ShaderKeep.get_kept(shader.code) and (not split or shader.code.contains("METALLIC = min(metal, 0.08);")),
			"shared wreck shader respects faction metal on both faces")
	var world := SurfaceWorld.new()
	chart.root3.add_child(world)
	var reference := RandomNumberGenerator.new()
	reference.seed = 3648
	var seed_value := reference.randf() * 40.0
	var rotation := Vector3(deg_to_rad(reference.randf_range(-20, 20)), 0, deg_to_rad(reference.randf_range(-25, 25)))
	var cloud_seed := reference.randf() * 30.0
	for mode in 3:
		system.rng.seed = 3648
		system.sector_world = null if mode == 0 else world
		var surface := system.mat("BRIEFING_WORLD") if mode == 2 else null
		var body := system.planet(world, System.PLANETS[1], 3.0, Vector3.ZERO, true, surface)
		var mat: ShaderMaterial = body.get_node("spin").material_override
		if mode == 0:
			_check(is_equal_approx(mat.get_shader_parameter("seed"), seed_value), "first draw seeds the fallback surface")
			_check(mat.shader == ShaderKeep.get_kept(System.SH.PLANET), "fallback planet")
		elif mode == 1:
			_check(mat.shader == ShaderKeep.get_kept(mat.shader.code) and mat.shader.code.contains("map_floor")
				and mat.get_shader_parameter("map_floor") == system.approach["planet_floor"], "final floor shader")
		else:
			_check(mat == surface and world.calls == 1, "briefing skips the unused sector surface")
		var spin := body.get_node("spin") as MeshInstance3D
		_check(spin.rotation.is_equal_approx(rotation)
			and is_equal_approx(spin.get_node("clouds").material_override.get_shader_parameter("seed"), cloud_seed)
			and system.rng.state == reference.state, "planet rotation and clouds consume draws 2 to 4 in mode %d" % mode)


func _check_routes(chart: Map3D, system: CountingSystem) -> void:
	# Issue 4299: a caption keeps off every route on show, so each route's curve is walked once and only its screen line moves.
	chart._nodes = {"one": {"pos": Vector3(0, 0, 10)}, "two": {"pos": Vector3(20, 0, 12)}}
	chart._lanes = {"one>two": {"a": "one", "b": "two", "mi": Node3D.new()}, "two>one": {"a": "two", "b": "one", "mi": Node3D.new()}}
	chart._lanes["two>one"]["mi"].visible = false
	chart.cam.position = Vector3(10, 60, 60)
	chart.cam.look_at(Vector3(10, 0, 0))
	var shown := chart.lane_lines()
	_check(shown.size() == 1 and shown[0].size() == Map3D.LANE_STEPS + 1 and system.curves == 1, "a hidden route is not on the screen")
	chart.cam.position += Vector3.RIGHT * 4.0
	_check(chart.lane_lines()[0] != shown[0] and system.curves == 1, "camera changes reuse the walked curve")
	for lane in chart._lanes.values(): lane["mi"].free()
	chart._nodes = {}
	chart._lanes = {}
	_check(Map3D.crosses(PackedVector2Array([Vector2(0, 8), Vector2(12, -4)]), Rect2(0, 0, 40, 20))
		and not Map3D.crosses(PackedVector2Array([Vector2(-4, 6), Vector2(6, -4)]), Rect2(4, 4, 40, 20)),
		"a route that cuts a box's corner crosses it; one that passes the corner does not")
	var font := ThemeDB.fallback_font
	for px in [17, 21, 17]:
		_check(chart._text_width(font, px, "Stop") == font.get_string_size("Stop", HORIZONTAL_ALIGNMENT_LEFT, -1, px).x,
			"caption width follows font size")
	_check(chart._text_widths.size() == 2, "one cached width per size")


func _check_hulls(chart: Map3D) -> void:
	var code := chart._code_for("meridian", "Cruiser")
	var saved := ShipView.manifest()
	var path := "user://missing_3648_%d.res" % Time.get_ticks_usec()
	ShipView._manifest = {"hulls": {code: {"res": path}}}
	_check(not chart._wreck_hull_authored("meridian", "Cruiser"), "reject missing candidate")
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.take_over_path(path)
	_check(not chart._wreck_hull_authored("meridian", "Cruiser"), "negative result cached within sector")
	var fixture: Dictionary = ShipView._manifest
	ShipView._manifest = saved
	chart._caption_slot["stale"] = 1
	chart._text_widths["stale"] = 1.0
	chart.ui.map_quality = "low"
	chart.set_quality("low")
	chart.sync()
	var loaded := await _wait_map(chart)
	_check(loaded and not chart._caption_slot.has("stale") and not chart._text_widths.has("stale"),
		"production quality rebuild drops route and caption caches")
	ShipView._manifest = fixture
	_check(chart._wreck_asset("meridian", "Cruiser") == mesh, "next generation resolves the mesh")
	var primitive := BoxMesh.new()
	primitive.take_over_path(path + ".res")
	ShipView._manifest.hulls[code].res = primitive.resource_path
	_check(not chart._wreck_hull_authored("meridian", "Cruiser"), "new path revalidated and primitive rejected")
	ShipView._manifest = saved


func _check_gantry(chart: Map3D, system: System) -> void:
	var props := Props.new(system)
	chart.props = props
	var high := system.q > 0.5
	var gantry := props.gantry(chart.root3, 6.4, 3.0, 4.0, Color.GRAY, Color.WHITE)
	var batches := gantry.find_children("*", "MultiMeshInstance3D", true, false)
	_check(batches.size() == 1 and batches[0].multimesh.instance_count == (512 if high else 216),
		"one truss batch with every rail and diagonal at quality " + str(system.q))
	_check(batches[0].cast_shadow == (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if high else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		and gantry.find_children("*", "SpotLight3D", true, false).size() == 4, "shadow mode and four independent lamps")
	_check_truss_geometry(batches[0], high)
	props.sparks(gantry, Vector3.ZERO, 0.5, 6 if high else 3)
	for b in props.blinkers: b[0].material_override.set_meta("dimk", 0.4)
	chart._t = 1.3
	chart.set_accessibility(false, true)
	var dim := func(b): return is_equal_approx(b[0].material_override.get_shader_parameter("gain"), 0.1)
	_check(props.blinkers.all(dim), "immediate steady dim gain on running lights and welding sparks")
	chart._live_frame(0.31)
	_check(props.blinkers.all(dim), "steady through next cycle")
	var spark: Array = props.blinkers.back()
	chart._t = float(spark[2]) * 50.01 - float(spark[1])
	chart.set_accessibility(false, false)
	_check(float(spark[0].material_override.get_shader_parameter("gain")) > 0.5, "normal pulse resumes")


# The shared scrap fixture exercises loading but has no Cruiser proportions.
# Installed V16_37, H9_23, C15s_23, B21_11, D21_23 and I15_11 AABBs fitted
# to the map's 5.2 length, rounded outwards. Values are full height and beam.
const CRUISER_YZ := {
	"sunward": Vector2(1.29, 1.59), "meridian": Vector2(1.22, 1.50),
	"hullbreakers": Vector2(1.86, 2.36), "chorus": Vector2(2.64, 2.75),
	"eclipse": Vector2(0.99, 3.02), "glasswrights": Vector2(0.99, 2.28),
}


func _check_bay_parts(yard: Node3D, fac: String, high: bool, tag: String) -> Dictionary:
	var kit := Props.Podium._bay_kit(fac)
	var dims: Vector2 = CRUISER_YZ[fac]
	var size := Vector3(5.2, dims.x, dims.y)
	var berth := Transform3D(Basis.IDENTITY, Vector3(0, 1.8, 0))
	var pivot := yard.find_child("hull_pivot", true, false)
	if pivot != null:
		var view := pivot.get_parent() as ShipView
		_check(view != null, tag + " hull_pivot parent is ShipView")
		if view != null:
			var wrap := view.get_parent() as Node3D
			_check(wrap != null, tag + " ShipView parent is Node3D")
			if wrap != null:
				var fitted := wrap.transform * view.transform * Transform3D(Basis.from_scale(Vector3.ONE * view.L / 5.2), Vector3.ZERO)
				_check(fitted.is_equal_approx(berth), tag + " Cruiser centred at the fitted length")
				berth = fitted
	var hull := (berth * AABB(-size * 0.5, size)).grow(0.03)
	var hull_tight := berth * AABB(-size * 0.5, size)
	var cam_local := (yard.global_transform.basis.inverse() * Map3D.CAM_DIR).normalized()
	var hits := []
	var occluded := []
	var layout := {}
	var private_mats := true
	var shadows := true
	var emissions: Array = yard.get_meta("yard_emissions", [])
	for child in yard.get_children():
		if child is MeshInstance3D:
			_check(not child.mesh is BoxMesh, tag + " no procedural gantry boxes")
		if not child is MultiMeshInstance3D: continue
		var batch := child as MultiMeshInstance3D
		var key := String(batch.name).trim_suffix("_batch")
		var mesh := batch.multimesh.mesh
		var poses: Array = batch.get_meta("instance_transforms", [])
		_check(kit.has(key) and mesh is ArrayMesh and poses.size() == batch.multimesh.instance_count
			and not poses.is_empty(), tag + " authored batch " + key)
		if not kit.has(key): continue
		layout[key] = poses.size()
		shadows = shadows and batch.cast_shadow == (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if high else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		for xf: Transform3D in poses:
			var box := batch.transform * xf * mesh.get_aabb()
			if box.intersects(hull): hits.append([key, box])
			if key == "bay_service_module": _check(box.end.z < 0.0, tag + " aft workshop")
			var check_sightline := key in ["chorus_overhead_arch", "chorus_canopy_frond"] or (key == "bay_keel_rail" and box.position.y > 2.4)
			if check_sightline and _sightline_occluded(hull_tight, box, cam_local):
				occluded.append([key, box])
		for i in mesh.get_surface_count():
			var mat := mesh.surface_get_material(i) as BaseMaterial3D
			if mat == null or mat == kit[key]["mats"][i] or mat.emission_enabled != emissions.has(mat):
				private_mats = false
	_check(not layout.is_empty() and shadows, tag + " batched bay with quality shadows")
	_check(private_mats and not emissions.is_empty(), tag + " private kit materials and complete emission list")
	_check(hits.is_empty(), tag + " Cruiser clearance " + str(hits))
	_check(occluded.is_empty(), tag + " gameplay camera overhead sightline clear " + str(occluded))
	return layout


func _sightline_occluded(hull_box: AABB, blocker: AABB, cam_dir: Vector3) -> bool:
	for ix in 7:
		var fx := (ix + 0.5) / 7.0
		for iy in 3:
			var fy := (iy + 0.5) / 3.0
			for iz in 3:
				var fz := (iz + 0.5) / 3.0
				var p := hull_box.position + Vector3(hull_box.size.x * fx, hull_box.size.y * fy, hull_box.size.z * fz)
				if blocker.intersects_ray(p, cam_dir) != null:
					return true
	return false


func _check_tethers(yard: Node3D, beam: MultiMeshInstance3D, frame: String, tag: String) -> void:
	if beam == null:
		_check(false, tag + " missing tether beam")
		return
	var support := yard.get_node_or_null(frame + "_batch") as MultiMeshInstance3D
	if support == null:
		_check(false, tag + " missing support batch " + frame)
		return
	var anchors: Array = support.get_meta("instance_transforms", [])
	var guides: Array = beam.get_meta("instance_transforms", [])
	var faces := support.multimesh.mesh.get_faces()
	_check(guides.size() == 2 and anchors.size() == 4, tag + " paired tethers and frames")
	for xf: Transform3D in guides:
		var span := yard.global_transform * beam.transform * xf * beam.multimesh.mesh.get_aabb()
		var local := beam.transform * xf * beam.multimesh.mesh.get_aabb()
		var seated := 0
		for pose: Transform3D in anchors:
			var mount := support.transform * pose
			if signf(mount.origin.z) != signf(local.get_center().z): continue
			var bounds := yard.global_transform * mount * support.multimesh.mesh.get_aabb()
			var tip := local.get_center()
			tip.x = local.position.x if mount.origin.x < 0 else local.end.x
			# The X limits must clear the outer wall even after map yaw. The
			# centreline must enter the actual curved wall before its endpoint.
			var inside := span.position.x > bounds.position.x if mount.origin.x < 0 else span.end.x < bounds.end.x
			if not inside or absf(tip.x - mount.origin.x) > 0.01: continue
			var inv := mount.affine_inverse()
			for i in range(0, faces.size(), 3):
				if Geometry3D.segment_intersects_triangle(inv * local.get_center(), inv * tip,
						faces[i], faces[i + 1], faces[i + 2]) != null:
					seated += 1
					break
		_check(seated == 2, tag + " both ends inside the paired " + frame)


func _check_shipyards(chart: Map3D, system: System) -> void:
	var legacy := Props.new(system)
	var reference := Node3D.new()
	chart.root3.add_child(reference)
	system.rng.seed = 3710
	var steel := legacy.gantry(reference, Map3D.SHIPYARD_LEN, 2.8, 3.0, Color.GRAY, Color.WHITE)
	steel.position.y = 0.6
	steel.rotation_degrees.y = -25
	var welds := 6 if system.q > 0.5 else 3
	legacy.sparks(steel, Vector3(0, 1.5, 0), 1.8, welds)
	var expected_state := system.rng.state
	var footprint: AABB = chart._parts(reference)["aabb"]
	reference.free()
	var families := {"sunward": "industrial", "meridian": "industrial", "hullbreakers": "industrial",
		"chorus": "chorus", "glasswrights": "glasswright", "eclipse": "eclipse"}
	var frames := {"chorus": "chorus_cradle_rib", "glasswrights": "glass_kiln_arch", "eclipse": "eclipse_monolith_pillar"}
	var lamp_colors := {}
	var layouts := {}
	var frames_by_color := {}
	var beacons := {}
	for fac: String in families:
		var industrial: bool = families[fac] == "industrial"
		var ships: Dictionary = ShipView.manifest()["ships"]
		var code := HT.code_for(fac, "Cruiser")
		var saved: Dictionary = ships[code]
		for occupied in [false, true]:
			var tag := "%s quality %s occupied %s" % [fac, system.q, occupied]
			if not occupied: ships.erase(code)
			var parent := Node3D.new()
			chart.root3.add_child(parent)
			var props := Props.new(system)
			chart.props = props
			system.rng.seed = 3710
			var yard := chart._shipyard(parent, fac)
			ships[code] = saved
			_check(system.rng.state == expected_state, tag + " preserves gantry and welding draw order")
			_check(yard.get_meta("bay_kit_id") == families[fac] and
				(yard.find_child("hull_pivot", true, false) != null) == occupied, tag + " correct bay and berth")
			_check(yard.name == "MapShipyard" and yard.get_meta("yard_variant") == fac, tag + " faction variant")
			var layout := _check_bay_parts(yard, fac, system.q > 0.5, tag)
			props.update_blinkers(0.98, true)
			var steady := true
			for blinker in props.blinkers:
				steady = steady and is_equal_approx(blinker[0].material_override.get_shader_parameter("gain"), 0.25)
			var emissions: Array = yard.get_meta("yard_emissions", [])
			var gains := emissions.map(func(m): return m.emission_energy_multiplier)
			props.update_blinkers(2.5, true)
			steady = steady and gains == emissions.map(func(m): return m.emission_energy_multiplier)
			_check(steady, tag + " reduced flashing holds all running lights and emissions steady")
			if not occupied:
				var bounds: AABB = chart._parts(parent)["aabb"]
				_check(bounds.is_equal_approx(footprint), tag + " unchanged stop pick bounds " + str(bounds))
			if industrial:
				layouts[str(layout)] = true
				var signature := {"sunward": "bay_control_tower", "meridian": "bay_walkway_panel", "hullbreakers": "bay_welder_gantry"}
				_check(layout.has(signature[fac]) and layout.get("bay_floodlight") == 4
					and layout.get("bay_mooring_pylon") == 4, tag + " industrial fittings")
				for key: String in ["bay_beacon_amber", "bay_keel_rail"]:
					var batch := yard.get_node_or_null(key + "_batch") as MultiMeshInstance3D
					_check(batch != null, tag + " industrial batch present " + key)
					if batch == null: continue
					var mesh := batch.multimesh.mesh
					for i in mesh.get_surface_count():
						var mat := mesh.surface_get_material(i) as BaseMaterial3D
						if mat.resource_name.begins_with("bay_glow_amber") and key == "bay_beacon_amber":
							beacons[mat.emission] = true
						if key == "bay_keel_rail" and not mat.emission_enabled:
							frames_by_color[mat.albedo_color] = true
							break
				var lamps := yard.find_children("*", "SpotLight3D", true, false)
				_check(lamps.size() == 4 and props.blinkers.size() == 5 + (welds if occupied else 0),
					tag + " lit steel with welding only on a live hull")
				if not lamps.is_empty(): lamp_colors[lamps[0].light_color] = true
			else:
				var lights := yard.find_children("*", "OmniLight3D", false, false)
				var bounded := func(l): return l.light_energy > 0 and l.omni_range >= 12.0 and l.omni_range <= 16.0 and not l.shadow_enabled
				_check(lights.size() == 2 and lights.all(bounded), tag + " bounded key and rim")
				_check(lights.any(func(l): return l.position.z > 2.0) and lights.any(func(l): return l.position.z < -2.0),
					tag + " light from camera side and behind")
				_check(props.blinkers.is_empty() and yard.has_node(frames[fac] + "_batch")
					and not yard.get_meta("yard_emissions").is_empty(), tag + " authored lit cradle without welds")
				var clean := true
				for batch: MultiMeshInstance3D in yard.find_children("*", "MultiMeshInstance3D", true, false):
					var mesh := batch.multimesh.mesh
					if mesh is PrimitiveMesh: clean = false
					for i in mesh.get_surface_count():
						var mat := mesh.surface_get_material(i) as BaseMaterial3D
						if mat == null or (fac != "eclipse" and mat.metallic != 0.0): clean = false
				_check(clean, tag + " nonmetal growth and crystal, no steel trusses")
				if fac == "chorus":
					_check(layout.get("chorus_cradle_rib") == 6 and layout.has("chorus_spore_lantern")
						and layout.has("chorus_feeder_tendril"), tag + " rib pairs, lanterns and feeders")
					props.update_blinkers(0.98, false)
					var peak := props.growth[0].emission_energy_multiplier
					props.update_blinkers(0.98, true)
					_check(peak > props.growth[0].emission_energy_multiplier, tag + " gentle growth respects reduced flashing")
				else:
					var guide := "glass_filament_tether_batch" if fac == "glasswrights" else "eclipse_tether_emitter_batch"
					var beam := yard.get_node_or_null(guide) as MultiMeshInstance3D
					_check_tethers(yard, beam, frames[fac], tag)
					if beam != null:
						var mat := beam.multimesh.mesh.surface_get_material(0) as BaseMaterial3D
						_check(mat.emission_enabled and (mat.emission.r > mat.emission.b if fac == "glasswrights" else mat.emission.b > mat.emission.r),
							tag + " gold kiln guides or violet containment")
			parent.free()
	var missing_batches := {}
	legacy._tether({}, missing_batches, "glass_filament_tether", 2.94, 2.7, 1.28)
	legacy._tether({"eclipse_tether_emitter": {}}, missing_batches, "eclipse_tether_emitter", 2.94, 2.96, 1.87)
	_check(missing_batches.is_empty(), "missing kit tether entries fail closed without crashing")
	_check(lamp_colors.size() == 3, "Sunward, Meridian and Ashfall have distinct gantry lights")
	_check(layouts.size() == 3 and frames_by_color.size() == 3 and beacons.size() == 3,
		"three industrial layouts, metal tints and beacon palettes")


func _check_truss_geometry(batch: MultiMeshInstance3D, high: bool) -> void:
	var mm := batch.multimesh
	var stored: Array = batch.get_meta("truss_xforms", [])
	var bounds := AABB()
	var bars: Array[Transform3D] = []
	for i in mm.instance_count:
		var xf := mm.get_instance_transform(i)
		if xf == Transform3D.IDENTITY and i < stored.size(): xf = stored[i]
		bars.append(xf)
		var box := xf * mm.mesh.get_aabb()
		bounds = box if i == 0 else bounds.merge(box)
	# First upright at (-3.2, 0, -2), square section 0.28. Low uses one brace per face.
	var start := Vector3(-3.34, 0, -2.14)
	var end := Vector3(-3.06, 1 if high else 3, -2.14)
	_check((bars[0] * (Vector3.BACK * 0.5)).is_equal_approx(start)
		and (bars[0] * (Vector3.FORWARD * 0.5)).is_equal_approx(start + Vector3.UP * 3)
		and (bars[4] * (Vector3.BACK * 0.5)).is_equal_approx(start)
		and (bars[4] * (Vector3.FORWARD * 0.5)).is_equal_approx(end)
		and is_equal_approx(bars[0].basis.x.length(), 0.0448)
		and is_equal_approx(bars[4].basis.x.length(), 0.02688), "rail and brace endpoints and thickness match the slipway")
	var extent := Vector3(3.2, 0, 2) + Vector3.ONE * 0.1624
	_check(bounds.position.is_equal_approx(-extent) and bounds.end.is_equal_approx(extent + Vector3.UP * 3),
		"batched truss bounds match the unbatched slipway")


func _check_camera(chart: Map3D) -> void:
	chart._arrive(true)
	_check(chart._arrival_tween != null and chart._cam_zoom < 1.0, "normal arrival starts")
	chart.set_accessibility(true, false)
	_check(chart._arrival_tween == null and chart._cam_zoom == 1.0 and chart._cam_focus == Vector3.ZERO,
		"mid-arrival toggle settles immediately")
	chart._arrive(true)
	chart._live_frame(0.1)
	var settled := chart.cam.transform
	chart._live_frame(3.0)
	_check(chart._arrival_tween == null and chart.cam.transform.is_equal_approx(settled), "no arrival tween or idle drift")
	chart.zoom_by(0.8)
	chart.pan_by(Vector3.RIGHT)
	chart._live_frame(0.2)
	_check(chart._uz < 1.0 and chart._pan.x > 0.0 and chart.cam.transform != settled, "manual zoom and pan still work")


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var orig_manifest_path: String = ShipView.manifest_path
	var fx := _create_authored_fixture()
	_check(not fx.is_empty(), "authored Blender .glb hull fixture prepared cleanly")
	if fx.is_empty():
		quit(1)
		return

	var logger := ErrorCapture.new()
	OS.add_logger(logger)
	await process_frame

	_use_manifest(str(fx["manifest"]))
	_check_map_performance()
	await _check_jump_gates()
	await _check_boneyard_cold_wrecks(fx)
	await _check_frontier_breakup()

	OS.remove_logger(logger)
	_check(PG.count == 0, "PlaceholderGuard count stayed 0 across Sectors 1-3, boneyard and frontier (count=%d)" % PG.count)
	_check(logger.lines.is_empty(), "zero Godot engine, script, shader or placeholder errors (%d errors: %s)" % [
		logger.lines.size(), "; ".join(logger.lines.slice(0, 4))])

	_use_manifest(orig_manifest_path)
	_cleanup_fixture(fx)
	StaticCaches.clear_all()
	await process_frame
	print("Campaign map 3633: " + ("PASS" if _fails == 0 else "FAIL (%d)" % _fails) + " (%d checks)" % _checks)
	quit(0 if _fails == 0 else 1)
