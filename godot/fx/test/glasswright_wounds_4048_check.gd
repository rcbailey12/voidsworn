extends SceneTree
# Issue 4048: focused headless verification for the Glasswrights (ithar) blown-glass wound and breach overhaul.
# Verifies all five visual defect fixes without needing a GPU window:
# 1. fx_hull preserves stained-glass EMISSION and CLEARCOAT on fx_v2 == 4 (no matte soot blackout circle).
# 2. _glass_mouth builds asymmetric cleaved crystalline bays, snapped blown-glass cane stubs, silver cames,
#    two stepped luminous seam bands, and 3D beveled jewel shards below the plating with a clear centre.
# 3. HOLE and INTERIOR shaders give wound_v2 == 4 a vitreous glossy finish, warm ivory-pearl tones (respecting
#    wall_max = 0.45 and cavity light bounds), and Fresnel prism catch instead of matte 0.65 grey.
# 4. MARK shader wound_v2 == 4 draws branching/starred glass fracture webs with vitreous finish and zero grey discs.
# 5. DAMAGE_PLUME emits delicate low-density translucent prism vapour on substance == 2 while keeping fx_gas_batch intact
#    and compiling 0 late shaders after warmup.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const GAS_BATCH := preload("res://fx/fx_gas_batch.gd")
const LOOK := preload("res://fx/faction_look.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const SCORCH := preload("res://fx/layers/scorch.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "glasswright_wounds_4048_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		push_error("FAIL: " + msg)
	else:
		print("  ok: ", msg)


static func _box_hull(size: Vector3) -> HULL:
	var bm := BoxMesh.new()
	bm.size = size
	var arr: Array = bm.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var faces := PackedVector3Array()
	for i in idx:
		faces.append(v[i])
	var h := HULL.new()
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	h.tm = tm
	h.L = size.x
	return h


func _check_hull_edge() -> void:
	var src := StandardMaterial3D.new()
	src.clearcoat_enabled = true
	src.clearcoat = 1.0
	src.clearcoat_roughness = 0.04
	src.emission_enabled = true
	src.emission = Color(0.2, 0.8, 0.5)
	var dm := HULL.damage_material(src, Transform3D.IDENTITY, {"count": 0}, 24.0)
	var code := dm.shader.code
	var v2_at := code.find("} else if (fx_v2 == 4) {")
	var else_at := code.find("} else {\n\tfloat fx_matte", v2_at)
	var gw_block := code.substr(v2_at, else_at - v2_at) if v2_at >= 0 and else_at > v2_at else ""
	_check(v2_at >= 0 and not gw_block.is_empty(), "fx_hull has a dedicated fx_v2 == 4 blown-glass edge branch")
	_check(not gw_block.contains("CLEARCOAT") and not gw_block.contains("METALLIC *=") and not gw_block.contains("0.82"),
		"fx_hull fx_v2 == 4 preserves CLEARCOAT and METALLIC and avoids the 0.82 matte circle")
	_check(gw_block.contains("fx_gw_craze") and gw_block.contains("SPECULAR = mix(SPECULAR"),
		"fx_hull fx_v2 == 4 applies tight crazed ivory-pearl lip frost and vitreous edge specular")
	_check(code.contains("float fx_em_mask = fx_v2 == 4 ? (1.0 - smoothstep(0.90, 1.0, fx_soot) * 0.25) : (1.0 - fx_soot);")
		and code.contains("EMISSION *= fx_em_mask * clamp(fx_power, 0.0, 1.0) * fx_flick;"),
		"fx_hull preserves Glasswrights stained-glass emission right up to the cleaved lip while keeping other factions unchanged")
	_check(code.contains("fx_gw_prism") and code.contains("else if (fx_v2 == 5)"),
		"fx_hull adds prismatic Fresnel lip catch for Glasswrights while keeping Eclipse unchanged")
	# Ensure scorch layer patch still applies cleanly to our updated hull shader.
	var dm_plain := HULL.damage_material(StandardMaterial3D.new(), Transform3D.IDENTITY, {"count": 0}, 24.0)
	_check(dm_plain.shader.get_shader_uniform_list().any(func(u): return u["name"] == "fx_v2"),
		"fx_hull damage shader compiles cleanly without clearcoat on plain materials")


func _check_glass_mouth_and_hole_shader() -> void:
	var slab := _box_hull(Vector3(24, 6, 8))
	var eh := BREACH.place_hole(slab, Vector3(0, 3, 0), Vector3.UP, 1.0, 2.0, "ithar")
	var pt := BREACH.Part.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var ends := BREACH.dress(slab, pt, eh, rng)
	var wall_tris := 0
	var seam_upper := 0
	var seam_lower := 0
	var cane_tris := 0
	var came_tris := 0
	var primary_shard_tris := 0
	var body_shard_tris := 0
	var below_ok := true
	var clear_ok := true
	var normal_dirs := {}
	var shard_radii: Array[float] = []
	var depth: float = minf(eh.cut * 0.88, eh.R * 0.9)
	for k in range(0, pt.pos.size(), 3):
		var a: Vector3 = pt.pos[k]
		var b: Vector3 = pt.pos[k + 1]
		var c: Vector3 = pt.pos[k + 2]
		var col: Color = pt.col[k]
		var nrm: Vector3 = pt.nrm[k]
		for v in [a, b, c]:
			var dv: Vector3 = (v as Vector3) - eh.c
			var up_h: float = dv.dot(eh.n)
			var rr: float = (dv - eh.n * up_h).length()
			below_ok = below_ok and up_h <= 1e-3 and rr <= eh.R * 1.6
		var mid := (a + b + c) / 3.0
		var d := mid - eh.c
		var down := -d.dot(eh.n)
		var r_share := (d + eh.n * down).length() / eh.R
		for direction in [Vector3.ZERO, eh.t1, -eh.t1, eh.t2, -eh.t2]:
			var centre: Vector3 = eh.c + direction * eh.R * 0.22
			clear_ok = clear_ok and Geometry3D.segment_intersects_triangle(centre + eh.n * eh.R, centre - eh.n * eh.cut, a, b, c) == null
		normal_dirs[nrm.snapped(Vector3.ONE * 0.05)] = true
		if is_equal_approx(col.b, BREACH.GLASS_SEAM):
			if down < depth * 0.75:
				seam_upper += 1
			else:
				seam_lower += 1
		elif is_equal_approx(col.b, 0.75):
			if is_equal_approx(col.r, BREACH.PART_LIP):
				primary_shard_tris += 1
				shard_radii.append(r_share)
			else:
				body_shard_tris += 1
		elif is_equal_approx(col.b, 0.25):
			if col.g < 0.35:
				came_tris += 1
			else:
				cane_tris += 1
		else:
			wall_tris += 1
	var r_spread: float = (float(shard_radii.max()) - float(shard_radii.min())) if shard_radii.size() >= 2 else 0.0
	_check(below_ok and clear_ok, "4048 _glass_mouth stays strictly below plating and leaves the 0.22 R centre clear")
	_check(seam_upper >= eh.facets * 2 and seam_lower >= eh.facets * 2,
		"4048 _glass_mouth builds staggered upper and lower crystal filament seams (%d/%d tris)" % [seam_upper, seam_lower])
	_check(primary_shard_tris == eh.facets * 2 and body_shard_tris >= eh.facets * 8,
		"4048 _glass_mouth builds 3D beveled jewel shards (%d crest tris, %d beveled body tris)" % [primary_shard_tris, body_shard_tris])
	_check(cane_tris >= 12 and came_tris >= 12 and wall_tris >= eh.facets * 4,
		"4048 _glass_mouth builds snapped blown-glass cane stubs (%d), silver cames (%d) and cleaved wall bays (%d)" % [cane_tris, came_tris, wall_tris])
	_check(normal_dirs.size() >= 24 and r_spread > 0.015,
		"4048 _glass_mouth emits genuinely varied crystalline facet orientations (%d unique normals, %.3f shard reach spread)" % [normal_dirs.size(), r_spread])
	_check(ends is Array, "4048 _glass_mouth returns valid spark/glint end array")
	# Check HOLE shader compiles (plain and scorch-patched) and uses vitreous finish for wound_v2 == 4.
	var hole_sh := Shader.new()
	hole_sh.code = SH.HOLE
	_check(hole_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "HOLE shader parses cleanly")
	var hole_patched := Shader.new()
	hole_patched.code = SCORCH.patch_fx(SH.HOLE)
	_check(hole_patched.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "scorch-patched HOLE shader parses cleanly")
	var h_at := SH.HOLE.find("if (wound_v2 == 4) {")
	var h_chunk := SH.HOLE.substr(h_at, 2600) if h_at >= 0 else ""
	_check(not h_chunk.contains("rough = seam ? 0.25 : 0.65") and h_chunk.contains("gw_jewel") and h_chunk.contains("gw_ivory") and h_chunk.contains("gw_fr"),
		"HOLE wound_v2 == 4 uses vitreous jewel/ivory/Fresnel shading instead of matte 0.65 grey")


func _check_interior_and_mark() -> void:
	var ithar_int: Dictionary = LOOK.of("ithar")["interior"]
	var glass_rgb: Vector3 = RUPTURE.role_rgb(ithar_int, "glass")
	var sock_arr: Array = ithar_int["zone_tint"]["gw_in_socket"]
	var wall_max := float(ithar_int["wall_max"])
	_check(is_equal_approx(wall_max, 0.45), "ithar.interior preserves wall_max = 0.45")
	_check(glass_rgb.x > glass_rgb.z and glass_rgb.x >= 0.38 and glass_rgb[glass_rgb.max_axis_index()] <= wall_max,
		"ithar.interior.roles.glass is warm ivory-pearl within wall_max (%s)" % str(glass_rgb))
	_check(float(sock_arr[0]) >= 0.24 and float(sock_arr[1]) >= 0.24,
		"ithar.interior.zone_tint.gw_in_socket is warm silver-pearl instead of dull dark slate (%s)" % str(sock_arr))
	var int_sh := Shader.new()
	int_sh.code = SH.INTERIOR
	_check(int_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "INTERIOR shader parses cleanly")
	var mark_sh := Shader.new()
	mark_sh.code = SH.MARK
	_check(mark_sh.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "MARK shader parses cleanly")
	var mark_patched := Shader.new()
	mark_patched.code = SCORCH.patch_fx(SH.MARK)
	_check(mark_patched.get_shader_uniform_list().any(func(u): return u["name"] == "wound_v2"), "scorch-patched MARK shader parses cleanly")
	var m_at := SH.MARK.find("} else if (wound_v2 == 4) {")
	var m_end := SH.MARK.find("} else if (wound_v2 == 5) {", m_at)
	var m_chunk := SH.MARK.substr(m_at, m_end - m_at) if m_at >= 0 and m_end > m_at else ""
	_check(not m_chunk.contains("float gone =") and m_chunk.contains("fine_craze") and m_chunk.contains("micro_glint") and SH.MARK.contains("SPECULAR = 0.88;"),
		"MARK wound_v2 == 4 draws branching/starred glass fracture webs with vitreous specular and zero opaque grey polygon discs")


func _check_plumes_and_warmup() -> void:
	_check(not GAS_BATCH.batched_code(SH.DAMAGE_PLUME).is_empty(), "fx_gas_batch batched_code(DAMAGE_PLUME) still succeeds")
	var plume_sh := Shader.new()
	plume_sh.code = SH.DAMAGE_PLUME
	_check(plume_sh.get_shader_uniform_list().any(func(u): return u["name"] == "sheath_prism"), "DAMAGE_PLUME shader parses cleanly")
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0})
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(24, 5, 8)
	bm.subdivide_width = 17
	bm.subdivide_depth = 5
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	var ext_m := StandardMaterial3D.new()
	ext_m.clearcoat_enabled = true
	ext_m.clearcoat = 1.0
	am.surface_set_material(0, ext_m)
	var ib := BoxMesh.new()
	ib.size = Vector3(20, 0.3, 6)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ib.get_mesh_arrays())
	var im := StandardMaterial3D.new()
	im.resource_name = "gw_deck"
	im.set_meta("fx_authored_interior", true)
	im.set_meta("interior_role", "glass")
	am.surface_set_material(1, im)
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship("gw_ship", body, {"faction": "ithar", "cls": "Cruiser", "size": 0.8, "meshes": [mi], "shielded": false, "cut_on_arrival": false})
	var s = fx.ship("gw_ship")
	s.hull.authored = true
	for i in 3:
		s._anchors["a%d" % i] = {"p": Vector3((i - 1) * 7, 2.5, 0), "n": Vector3.UP, "t": {}}
	HULL.reset_late()
	await fx.warmup(cam, 0)
	_check(HULL.late_watch and HULL.late_shader_count() == 0, "warmup arms late watch cleanly with 0 late shaders")
	# Check DAMAGE_PLUME builds delicate low-density translucent prism vapour for ithar while leaving other factions untouched.
	var gw_wound := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 3.0, PLUME.Form.WOUND, LOOK.of("ithar"), 0.2, "gw_test_wound")
	var gw_dent := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 3.0, PLUME.Form.DENT, LOOK.of("ithar"), 0.2, "gw_test_dent")
	var sw_wound := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 3.0, PLUME.Form.WOUND, LOOK.of("voidsworn"), 0.2, "sw_test_wound")
	var gwm := gw_wound.material_override as ShaderMaterial
	var gdm := gw_dent.material_override as ShaderMaterial
	var swm := sw_wound.material_override as ShaderMaterial
	var gw_power := float(gwm.get_shader_parameter("core_power"))
	var gw_dens := float(gwm.get_shader_parameter("density"))
	var gw_prism := float(gwm.get_shader_parameter("sheath_prism"))
	var gw_dims: Vector2 = gwm.get_shader_parameter("dimensions")
	var sw_dims: Vector2 = swm.get_shader_parameter("dimensions")
	_check(gw_power > 0.0 and gw_power <= 0.45 and gw_dens <= 0.30 and gw_prism >= 0.80 and gw_dims.x < sw_dims.x * 0.75,
		"DAMAGE_PLUME ithar WOUND emits delicate low-density prism mist (power=%.3f dens=%.3f prism=%.2f width=%.2f vs %.2f)" % [gw_power, gw_dens, gw_prism, gw_dims.x, sw_dims.x])
	_check(is_zero_approx(float(gdm.get_shader_parameter("core_power"))) and float(gdm.get_shader_parameter("sheath_prism")) >= 0.80 and float(gdm.get_shader_parameter("density")) <= 0.28,
		"DAMAGE_PLUME ithar DENT emits cold low-density prism vapour")
	_check(is_equal_approx(float(swm.get_shader_parameter("density")), 0.75) and is_equal_approx(float(swm.get_shader_parameter("core_power")), 1.35)
		and swm.get_shader_parameter("sheath_prism") == null,
		"DAMAGE_PLUME non-Glasswrights (voidsworn) remains 100% untouched")
	# Trigger live stage 2 and stage 4 wounds + weapon marks on the warmed Glasswrights ship and confirm 0 late shaders.
	s.sync(fx, {"hp": 50.0, "maxHp": 100.0, "sec": {"eng": {"hp": 50, "max": 100}, "mid": {"hp": 50, "max": 100}, "prow": {"hp": 50, "max": 100}}})
	for _i in 4:
		if s._dmg_task >= 0:
			s.flush_damage(fx)
		fx.step(0.05)
	s.add_mark(fx, "macro", 2, Vector3(0, 2.5, 0), Vector3.UP, Vector3.DOWN)
	s.sync(fx, {"hp": 10.0, "maxHp": 100.0, "sec": {"eng": {"hp": 10, "max": 100}, "mid": {"hp": 10, "max": 100}, "prow": {"hp": 10, "max": 100}}})
	for _i in 4:
		if s._dmg_task >= 0:
			s.flush_damage(fx)
		fx.step(0.05)
	_check(HULL.late_shader_count() == 0, "Glasswrights wounds, marks, interiors and plumes create 0 late shaders (got %d: %s)" % [HULL.late_shader_count(), str(HULL.late_shader_names())])
	fx.release()
	world.queue_free()
	await process_frame
	FX.clear_static()


func _run() -> void:
	_check_hull_edge()
	_check_glass_mouth_and_hole_shader()
	_check_interior_and_mark()
	await _check_plumes_and_warmup()
	print("GLASSWRIGHT_WOUNDS_4048 failures=", failures)
	quit(1 if failures else 0)
