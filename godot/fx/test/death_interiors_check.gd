extends SceneTree
# Refs #2866. Measure the input to the lit draw. Godot's headless dummy renderer has no pixels.
const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const V2_FIXTURE := "res://fx/test/fixtures/destruct_v2_fixture.glb.gz"

var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_interiors_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		push_error("DEATH_INTERIORS: " + what)


func _run() -> void:
	_check(not RUPTURE.SECTION.contains("fract(") and not RUPTURE.SECTION.contains("floor(")
		and not RUPTURE.SECTION.contains("fwidth(") and not RUPTURE.SECTION.contains("section_line"),
		"the shared finish no longer projects deck, frame or conduit tiles")
	_check(SH.INTERIOR.contains("if (open_f > 0.0 && wound_v2 == 3) {")
		and not SH.INTERIOR.contains("vec4 pat("), "only Chorus flesh gets the existing projected fibre")
	_check(SH.INTERIOR.contains("texture(base_orm, UV)")
		and SH.INTERIOR.contains("texture(base_normal, UV)")
		and SH.INTERIOR.contains("mix(1.0, stock_value, relief)"),
		"the exposed room samples its original AO, roughness and normal maps")
	var debris := ShaderMaterial.new()
	debris.shader = HULL.shared_shader(SH.hit_fragment_code(1), "interior proof fragments")
	FRAGMENTS.bind_interiors(debris)
	var fx := FX.new()
	fx.death_story = true
	var trim := _normal_fixture(false)
	var flat_trim := _normal_fixture(true)
	for faction: String in RUPTURE.INTERIOR_FACTIONS:
		if faction == "chorus":
			_check(RUPTURE.role_rgb(RUPTURE.interior_of(faction), "bone").is_equal_approx(Vector3(0.17, 0.15, 0.11)),
				"Chorus bone stays dark ochre")
			continue
		_measure_break(faction, debris, fx, trim, flat_trim)
	fx.free()
	_authored_bay()
	_generated_backing_clearance()
	_open_bay_uv()
	_cap_sliver_uv_precision()
	_open_bay_material()
	_lip_leaves_skin()
	_thick_petals()
	_chorus_tissue_import()
	_chorus_cap()
	_chorus_cap_chord()
	_chorus_cap_lobe_gap()
	_sunward_polish_2966()
	_sunward_open_bay_slab_fix_2966_r3()
	print("DEATH_INTERIORS failures=", failures)
	quit(1 if failures else 0)


# Issue 2966 r6: the black triangles on the r5 bow piece were the cut lip lying in the skin's own plane on a cut across
# the hull (the band ran from the skin along the cut normal, which is tangent to the plating). On an export with an
# authored skin thickness the band must cross the plate's thickness and leave the skin plane by at least 20 degrees.
func _lip_leaves_skin() -> void:
	var ring := PackedVector3Array()
	for i in 24:
		var a := TAU * i / 24.0
		ring.append(Vector3(0.0, cos(a) * 1.4, sin(a) * 1.1))
	var bounds := AABB(Vector3(0, -1.4, -1.1), Vector3(6, 2.8, 2.2))
	for skin in [0.0, 0.16]:
		var pc := {"authored": true, "L": 14.5, "cap_loops": 0, "cap_fallbacks": 0, "faction": "sunward"}
		if skin > 0.0: pc["wreck_skin"] = skin
		var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
		DEATH._cap_outline(cap, ring, bounds, 0.000001, pc)
		var flat := 0
		var lips := 0
		for t in range(0, cap.v.size(), 3):
			if not is_equal_approx(cap.c[t].r, DEATH.CAP_LIP.r) or cap.c[t].g < 0.99: continue   # the outline lip band only
			lips += 1
			var p: Vector3 = cap.v[t]
			var skin_n := Vector3(0.0, p.y / 1.96, p.z / 1.21).normalized()   # the elliptic ring's outward normal
			if absf(cap.n[t].dot(skin_n)) > cos(deg_to_rad(20.0)): flat += 1
		if skin > 0.0:
			_check(lips > 0 and flat == 0, "with a skin thickness no lip triangle lies in the skin plane (%d of %d)" % [flat, lips])
		else:
			_check(lips > 0 and flat > 0, "the fixture reproduces the r5 lip on the skin without a thickness (%d of %d)" % [flat, lips])


# Issue 2966 r6: Sunward petals are closed plates with the skin's thickness, never a single sheet ending in one spike.
func _thick_petals() -> void:
	var ring := PackedVector3Array()
	for i in 48:
		var a := TAU * i / 48.0
		ring.append(Vector3(0.05 * sin(a * 7.0), cos(a) * 1.4, sin(a) * 1.1))
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_petals(cap, ring, Vector3.ZERO, Vector3.RIGHT, 1.4, 0.000001, 14.5, 0.16)
	var sheet := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_petals(sheet, ring, Vector3.ZERO, Vector3.RIGHT, 1.4, 0.000001, 14.5, 0.0)
	# Issue 2966 r8: a creased plate with three teeth: 9 triangles a side and 11 edge quads (40)
	# Issue 2966 r11 (Neon look r10: the lower rim read as a sawtooth): thick petals are sparser and longer than the
	# sheet ones, so the counts no longer match one to one; every thick petal is still a whole 40 triangle plate.
	var thick: int = cap.v.size() / 3
	_check(sheet.v.size() > 0 and thick > 0 and thick % 40 == 0 and thick / 40 <= sheet.v.size() / 9,
		"each thick petal is a closed, creased plate of 40 triangles, no more of them than sheet petals (%d sheet petals, %d triangles)" % [sheet.v.size() / 9, thick])
	var open_edges := {}
	for t in range(0, cap.v.size(), 3):
		for k in 3:
			var a: Vector3 = cap.v[t + k]
			var b: Vector3 = cap.v[t + (k + 1) % 3]
			var key := [a.snapped(Vector3.ONE * 1e-5), b.snapped(Vector3.ONE * 1e-5)]
			key.sort()
			open_edges[str(key)] = int(open_edges.get(str(key), 0)) + 1
	var single := 0
	for k in open_edges:
		if open_edges[k] == 1: single += 1
	_check(single == 0, "thick petals are closed solids (%d open edges, %d petals)" % [single, sheet.v.size() / 9])
	_wreck_r8()


# Issue 2966 r8 (Neon look r7, FIX FIRST): the painted wreck copy keeps the back-face depth line, the torn plate is dull
# forged iron, and an inside wall along the break keeps its triangles on the tear.
func _wreck_r8() -> void:
	var live := HULL.damage_material(StandardMaterial3D.new(), Transform3D.IDENTITY, {}, 14.5)
	_check(not live.shader.code.contains("DEPTH = FRAGCOORD.z"), "a live hull keeps early depth")
	var copy := HULL.wreck_copy_shader(live.shader)
	_check(copy.code.contains("DEPTH = FRAGCOORD.z * (fx_back_face ? " + HULL.BACK_FACE_DEPTH),
		"the painted wreck copy pushes its back faces behind")
	_check(HULL.wreck_copy_shader(copy) == copy, "the wreck copy is made once")
	_check(SH.PLATE_FINISH.contains("q2 = q * 3.7") and SH.PLATE_FINISH.contains("rough = clamp(0.86"),
		"the torn plate has the finer hammer octave and the grain's own roughness")
	_check(DEATH.SLAG.contains("METALLIC = 0.6;") and DEATH.SLAG.contains("float scorch = lip"),
		"torn plates keep a forged metal read with scorch on the petals (run 9; run 8's 0.4 read as rubber)")
	var slag := DEATH._slag_material({"faction": "sunward"})
	var metal := DEATH._slag_material({"faction": "hullbreakers"})
	_check(slag.get_shader_parameter("plate_on") == true and metal.get_shader_parameter("plate_on") != true
		and slag.get_shader_parameter("plate_albedo") == preload("res://fx/atlases/death/sunward_torn_iron_surface.png")
		and slag.get_shader_parameter("plate_normal") == preload("res://fx/atlases/death/sunward_torn_iron_normal.png"),
		"only the Sunward iron cut binds the Blender-baked plate maps")
	_check(not DEATH.SLAG.contains("plate_forged") and DEATH.SLAG.contains("mix(0.78, 0.92, scorch)")
		and SH.HOLE.contains("part > 0.95 ? 0.78 : 0.55"), "split and breach lips keep a matte floor")
	_check(HULL.FIXTURE_FLOOR >= 0.7, "a wreck lamp keeps a glow that reads at camera 26")
	# a crosswise break at x = 0 and a bulkhead in its plane: the wall's triangle on the tear is kept, not blown away
	var plan := {"L": 10.0, "breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0,
		"waves": [[Vector3(0, 9.0, 0), 0.0, 0.05]]}], "bite": {}, "chips": {}, "n_main": 2}
	var calm := DEATH._calm_plan(plan)
	var wall := PackedVector3Array([Vector3(0.01, -0.2, 0.0), Vector3(0.01, 0.2, 0.0), Vector3(0.01, 0.0, 0.2)])
	var vp := PackedInt32Array([-9, -9, -9])
	_check(DEATH._torn(plan, wall, vp, 0, 1, 2), "the probe wall really straddles the wavy tear")
	vp = PackedInt32Array([-9, -9, -9])
	_check(DEATH._inside_piece(plan, calm, wall, vp, 0, 1, 2, true) >= 0, "a wall along the break keeps its torn triangles")
	var deck := PackedVector3Array([Vector3(-0.1, 0.01, 0.0), Vector3(0.1, 0.01, 0.0), Vector3(0.0, 0.01, 0.1)])
	vp = PackedInt32Array([-9, -9, -9])
	_check(DEATH._inside_piece(plan, calm, deck, vp, 0, 1, 2, true) < 0, "a deck across the break still loses its torn strip")


func _open_bay_material() -> void:
	var source := ORMMaterial3D.new()
	source.resource_name = "vigil_inside_fixture"
	var mesh := BoxMesh.new()
	mesh.material = source
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	HULL._mark_interior(inst, {"interior_kit": 3, "interior_materials": [source.resource_name],
		"interior_roles": {source.resource_name: "core"}})
	var wound := BREACH.wound_of("sunward")
	var liner := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wound, 14.5)
	_check(liner.get_shader_parameter("stock_trim") != true, "an untextured liner keeps the fallback finish")
	var map := ImageTexture.create_from_image(Image.create_empty(8, 8, true, Image.FORMAT_RGB8))
	source.albedo_texture = map
	source.normal_texture = map
	source.normal_enabled = true
	source.orm_texture = map
	source.emission_enabled = true
	source.emission = Color.WHITE
	source.emission_texture = map
	for faction in ["meridian", "hullbreakers", "glasswrights", "eclipse"]:
		var profile := BREACH.wound_of(faction)
		var cut: Dictionary = profile.interior.cut
		for open_wreck in [0.0, 1.0]:
			var bay := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, profile, 14.5, open_wreck)
			var light: Vector2 = bay.get_shader_parameter("cavity_light")
			_check(bay.shader.get_shader_uniform_list().any(func(u): return u.name == "cavity_light")
				and light.is_equal_approx(Vector2(cut.shadow_fill, cut.bounce))
				and light.x > 0.0 and light.x < 0.3 and light.y > 0.0 and light.y < 0.025,
				"%s live and wreck shaders bind restrained cavity light" % faction)
	for wreck in [0.0, 1.0]:
		var material := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wound, 14.5, wreck)
		_check(material.get_shader_parameter("stock_trim") == true
			and material.get_shader_parameter("base_tex") == source.albedo_texture
			and material.get_shader_parameter("base_normal") == source.normal_texture
			and material.get_shader_parameter("base_orm") == source.orm_texture
			and material.get_shader_parameter("base_em_tex") == source.emission_texture,
			"the live and wreck routes bind all four maps from the open-bay kit")
		# Issue 2966 r6: the modelled lens keeps a faint share of its own emission map on a dark wreck.
		_check(is_equal_approx(float(material.get_shader_parameter("fixture_floor")), HULL.FIXTURE_FLOOR),
			"an open-bay lamp or core lens keeps its residual wreck glow")
	# Issue 2966 r7 (Neon look r6): the real death route powers the room down through fx.dark_interior first (emission
	# off on the copy), then the wreck builds its v2 interior from that copy. The lens must still bind its map and floor.
	var fx_dark := FX.new()
	var dark: Material = fx_dark.dark_interior(source)
	_check(dark is BaseMaterial3D and not (dark as BaseMaterial3D).emission_enabled, "the power-down copy has its emission off")
	var dead_lens := HULL.interior_material_v2(dark, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	_check(dead_lens.get_shader_parameter("base_em_tex") == source.emission_texture
		and is_equal_approx(float(dead_lens.get_shader_parameter("fixture_floor")), HULL.FIXTURE_FLOOR),
		"a lens powered down by dark_interior keeps its emission map and wreck glow floor")
	fx_dark.free()
	# Issue 2966 r10b (Board on R556/R555): a lamp lens (open-bay kit, role wall, own emission map) is a small HDR light
	# like the core, so it reads as glowing under the battle key; the core keeps its own HDR band and no lamp scale.
	_check(dead_lens.get_shader_parameter("lamp_hdr") == null or float(dead_lens.get_shader_parameter("lamp_hdr")) == 1.0,
		"a core is not scaled as a lamp lens")
	var lamp_src := source.duplicate() as ORMMaterial3D
	lamp_src.resource_name = "vigil_inside_lamp"
	var lamp_inst := MeshInstance3D.new()
	var lamp_mesh := BoxMesh.new()
	lamp_mesh.material = lamp_src
	lamp_inst.mesh = lamp_mesh
	HULL._mark_interior(lamp_inst, {"interior_kit": 3, "interior_materials": [lamp_src.resource_name],
		"interior_roles": {lamp_src.resource_name: "wall"}})
	var lamp := HULL.interior_material_v2(lamp_src, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	_check(is_equal_approx(float(lamp.get_shader_parameter("fixture_floor")), HULL.FIXTURE_FLOOR)
		and is_equal_approx(float(lamp.get_shader_parameter("lamp_hdr")), HULL.LAMP_HDR) and HULL.LAMP_HDR > 1.0,
		"a wreck lamp lens is a small HDR light (lamp_hdr), not held at R420's 0.25")
	_check(SH.INTERIOR.contains("bool hdr_core = (role == 2 || lens > 0.0)"), "the lens joins the core's HDR band in the room shader")
	# The same powered-down source and bright map must stay cold on a bulkhead,
	# even if it shares the lens wall role. Use contract zones after export renames.
	var meridian := BREACH.wound_of("meridian")
	var power_down := FX.new()
	var white := Image.create_empty(4, 4, false, Image.FORMAT_RGB8)
	white.fill(Color.WHITE)
	for zone in ["directorate_lens", "bulkhead", "frame", "core"]:
		var panel := lamp_src.duplicate() as ORMMaterial3D
		panel.resource_name = "H7_23_inside_1"
		panel.emission_texture = ImageTexture.create_from_image(white)
		panel.emission_energy_multiplier = 0.82
		lamp_mesh.material = panel
		var panel_role: String = zone if zone in ["frame", "core"] else "wall"
		HULL._mark_interior(lamp_inst, {"interior_kit": 3, "interior_materials": [panel.resource_name],
			"interior_roles": {panel.resource_name: panel_role}, "interior_zones": {panel.resource_name: zone}})
		var dead := HULL.interior_material_v2(power_down.dark_interior(panel), Transform3D.IDENTITY, {}, meridian, 14.5, 1.0)
		var floor_value := float(dead.get_shader_parameter("fixture_floor"))
		_check(dead.get_shader_parameter("base_em_tex") == panel.emission_texture
			and dead.get_shader_parameter("wound_v2") == 1 and dead.get_shader_parameter("fx_wreck") == 1.0
			and is_equal_approx(floor_value, HULL.FIXTURE_FLOOR if zone == "directorate_lens" else 0.0),
			"Meridian wreck retains mapped fixture emission only on the service lens: " + zone)
	_check(SH.INTERIOR.contains("if (directorate_wreck) { em = vec3(0.0); }")
		and SH.INTERIOR.contains("else if (fixture_floor > 0.0 && role == 0 && trusted) {")
		and SH.INTERIOR.contains("bem = base_emission.rgb * base_emission_energy * texture(base_em_tex, UV).rgb * fixture_floor;"),
		"Meridian bulkheads stay cold and only the mapped lens contributes to the soft light")
	# Ordinary open-bay wall strips (Meridian bridge/corridor, Ashfall wall) never receive HDR lamp_hdr or wreck fixture_floor.
	var ashfall := BREACH.wound_of("hullbreakers")
	for pair in [["bridge", meridian], ["corridor", meridian], ["wall", ashfall]]:
		var strip_src := lamp_src.duplicate() as ORMMaterial3D
		strip_src.resource_name = "panel_strip_" + str(pair[0])
		strip_src.emission_texture = ImageTexture.create_from_image(white)
		strip_src.emission_energy_multiplier = 0.82
		lamp_mesh.material = strip_src
		HULL._mark_interior(lamp_inst, {"interior_kit": 3, "interior_materials": [strip_src.resource_name],
			"interior_roles": {strip_src.resource_name: "wall"}, "interior_zones": {strip_src.resource_name: str(pair[0])}})
		var live_wall := HULL.interior_material_v2(strip_src, Transform3D.IDENTITY, {}, pair[1], 14.5, 0.0)
		_check(is_equal_approx(float(live_wall.get_shader_parameter("lamp_hdr")), 1.0)
			and is_equal_approx(float(live_wall.get_shader_parameter("fixture_floor")), 0.0),
			"ordinary open-bay wall strip stays strictly non-HDR: " + str(pair[0]))
	power_down.free()
	lamp_inst.free()
	source.emission_enabled = false
	var wall := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	_check(wall.get_shader_parameter("fixture_floor") == null or float(wall.get_shader_parameter("fixture_floor")) == 0.0,
		"a wall with no emission map never glows on a wreck")
	# Issue 2966 r6: torn plate wears the hull finish only where the faction names its plate tone (Sunward this run).
	var slag := ShaderMaterial.new()
	_check(HULL.bind_plate(slag, "sunward") and slag.get_shader_parameter("plate_grain") != null, "Sunward torn plate binds the hull grain")
	# Issue 2966 r7 (Neon look r6, FIX FIRST 1): relief from the exterior's detail normal map, never a screen-derivative
	# bump on the grain's height, and no edge albedo lift on lips or breach rims.
	_check(slag.get_shader_parameter("plate_normal") != null and slag.get_shader_parameter("plate_has_normal") == true,
		"Sunward torn plate binds the exterior's detail normal map")
	var gm := float(slag.get_shader_parameter("plate_grain_mean"))
	_check(gm > 0.5 and gm <= 1.0, "the grain mean keeps the plate at the exterior's tone (%.3f)" % gm)
	_check(not SH.PLATE_FINISH.contains("dFdx(h)") and not SH.PLATE_FINISH.contains("dFdy(h)")
		and SH.PLATE_FINISH.contains("texture(plate_normal"), "the plate relief is mip-filtered, not screen-space static")
	_check(not DEATH.SLAG.contains("plate * 2.4"), "torn lips carry no edge albedo lift")
	_check(not SH.HOLE.contains("plate * 2.2"), "breach lips carry no edge albedo lift")
	# Issue 2966 r7 (Neon look r6, FIX FIRST 3): two-sided wreck and room faces put a back face behind a coplanar lit
	# face, so back-to-back plates no longer draw black bands.
	_check(not SH.INTERIOR.contains("DEPTH = FRAGCOORD.z") and SH.INTERIOR.contains(SH.WRECK_BACK_MARK), "the live room source keeps early depth")
	var wreck_room := HULL.interior_material_v2(null, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	var piece_room := HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": -1}, wound, 14.5)
	var live_room := HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": 1, "mouths": [Vector4.ZERO], "axes": [Vector4(0, 1, 0, 1)]}, wound, 14.5)
	_check(wreck_room.shader.code.contains("DEPTH = FRAGCOORD.z * (depth_back ? " + SH.BACK_FACE_DEPTH)
		and piece_room.shader.code.contains("DEPTH = FRAGCOORD.z"), "wreck room back faces lose the depth tie")
	_check(not live_room.shader.code.contains("DEPTH = FRAGCOORD.z"),
		"a live breach room writes no depth (early depth test kept)")
	var wreck_code: String = HULL._damage_code("shader_type spatial;\nvoid fragment() {\n\tALBEDO = vec3(1.0);\n}\n", false, true)
	var live_code: String = HULL._damage_code("shader_type spatial;\nvoid fragment() {\n\tALBEDO = vec3(0.9);\n}\n", false, false)
	_check(wreck_code.contains("DEPTH = FRAGCOORD.z * (fx_back_face ? " + SH.BACK_FACE_DEPTH), "wreck piece back faces lose the depth tie")
	_check(not live_code.contains("DEPTH = FRAGCOORD.z"), "a live hull keeps its early depth test")
	_check(float(SH.BACK_FACE_DEPTH) < 1.0 and float(SH.BACK_FACE_DEPTH) > 0.999, "the back-face push is a hair, not a gap")
	_check(not HULL.bind_plate(ShaderMaterial.new(), "meridian", {"kind": 1}), "a faction without wound.plate keeps its old torn plate")
	# Issue 4134: every metal hull wears its own plate tone on torn edges; forged iron never goes on glass, chitin or obsidian.
	for plated: String in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
		var plate_mat := ShaderMaterial.new()
		var metal: bool = plated in ["sunward", "meridian", "hullbreakers"]
		_check(HULL.bind_plate(plate_mat, plated) == metal and plate_mat.get_shader_parameter("plate_on") == metal,
			"%s torn edges %s" % [plated, "wear their own hull plate" if metal else "never take the forged iron finish"])
	var hull_mat := ShaderMaterial.new()
	HULL.set_v2(hull_mat, wound)
	_check(hull_mat.get_shader_parameter("plate_on") == true, "the Sunward wound profile carries the plate finish to the hull back faces")
	source.emission_enabled = true
	source.remove_meta("fx_open_bay_trim")
	var old := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	_check(old.get_shader_parameter("stock_trim") != true, "untagged ships keep the existing section finish")
	inst.free()


func _authored_bay() -> void:
	# Keep the authored end plate and rack. The seal must stay behind the rack,
	# even where the end plate is in front of it.
	var skin := []
	skin.resize(Mesh.ARRAY_MAX)
	skin[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, -2, -3), Vector3(0, 2, -3), Vector3(0, 2, 3), Vector3(0, -2, 3),
		Vector3(5, -2, -3), Vector3(5, 2, -3), Vector3(5, 2, 3), Vector3(5, -2, 3)])
	skin[Mesh.ARRAY_INDEX] = PackedInt32Array([4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
		1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7])
	var rack := BoxMesh.new()
	rack.size = Vector3(0.24, 2.25, 3.8)
	var rack_arrays := rack.get_mesh_arrays()
	rack_arrays[Mesh.ARRAY_VERTEX] = Transform3D(Basis.IDENTITY, Vector3(2.02, 0.0, 0.0)) * rack_arrays[Mesh.ARRAY_VERTEX]
	var mat := ORMMaterial3D.new()
	mat.orm_texture = ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGB8))
	mat.normal_texture = ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGB8))
	mat.normal_enabled = true
	mat.set_meta("interior_role", "machinery")
	var room_end := []
	room_end.resize(Mesh.ARRAY_MAX)
	room_end[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0.6, -1.5, -1.5), Vector3(0.6, 1.5, -1.5), Vector3(0.6, 0, 1.5)])
	room_end[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var pc := {"surfs": [{"arrays": skin, "skin": true},
		{"arrays": rack_arrays, "interior": true, "kit_detail": true, "mat": mat},
		{"arrays": room_end, "interior": true, "mat": mat}],
		"authored": true, "faction": "meridian", "L": 20.0, "cap_kind": DEATH.CAP_METAL}
	DEATH._seal_piece(pc)
	_check(pc.surfs.size() == 3 and pc.surfs[1].kit_detail
		and pc.surfs[2].arrays[Mesh.ARRAY_INDEX] == PackedInt32Array([0, 1, 2]),
		"fitting the generated cap preserves the modeled rack and untagged end plate")
	_check(pc.has("cap"), "the deeper authored bay still closes the tear")
	if not pc.has("cap"): return
	var cap := TriangleMesh.new()
	_check(cap.create_from_faces(pc.cap[Mesh.ARRAY_VERTEX]), "the cap is still ray-testable")
	var hit := cap.intersect_segment(Vector3(-1, 0, 0), Vector3(5, 0, 0))
	_check(not hit.is_empty() and hit.position.x > 2.14,
		"the tear stays open past the real rack, with no second rack or slab in front")
	var verts: PackedVector3Array = pc.cap[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = pc.cap[Mesh.ARRAY_NORMAL]
	var tags: PackedColorArray = pc.cap[Mesh.ARRAY_COLOR]
	var backing := 0
	for i in range(0, verts.size(), 3):
		if is_equal_approx(tags[i].b, 0.88):
			backing += 1
			_check(norms[i].dot(Vector3.LEFT) > 0.90, "the backing normal faces the opening for shadow bias")
	_check(backing > 0, "the authored bay has a physical backing")
	var slab := DEATH._slag_material(pc)
	var room := HULL.interior_material_v2(mat, Transform3D.IDENTITY, {}, BREACH.wound_of("meridian"), 20.0, 1.0)
	_check(slab.get_shader_parameter("section_normal") == mat.normal_texture
		and slab.get_shader_parameter("section_orm") == mat.orm_texture
		and room.get_shader_parameter("base_normal") == mat.normal_texture
		and room.get_shader_parameter("base_orm") == mat.orm_texture,
		"the fitted section and wreck room both get the kit's real map resources")
	print("DEATH_INTERIORS authored rack front=1.90 seal=", hit.get("position", Vector3.ZERO), " backing_faces=", backing)


func _generated_backing_clearance() -> void:
	# H10_23's backing can nearly share a plane with the outer skin. Move the
	# backing and its joined liner away without moving the mouth or the skin.
	var mouth := PackedVector3Array([Vector3(0, -2, -2), Vector3(0, 2, -2), Vector3(0, 0, 2)])
	var skin := Transform3D(Basis.IDENTITY, Vector3.RIGHT * 2.0) * mouth
	var back := skin.duplicate()
	var fit := DEATH.SectionFit.new()
	fit.inward = Vector3.RIGHT
	fit.bounds = AABB(Vector3(0, -2, -2), Vector3(3, 4, 4))
	fit.shell = TriangleMesh.new()
	_check(fit.shell.create_from_faces(skin), "backing clearance fixture has a shell plane")
	DEATH._section_clear_backing(fit, back, mouth, PackedInt32Array([0, 1, 2]), null)
	for i in back.size():
		_check(is_equal_approx(mouth[i].x, 0.0) and back[i].x < skin[i].x - 0.004 and back[i].x > 1.9,
			"only the generated backing moves off the skin, retaining room depth")


func _open_bay_uv() -> void:
	var cut := Vector3(0.8, 2.0, 3.0)
	var rim := PackedVector3Array([-cut, Vector3(-0.8, 2, -3), cut, Vector3(0.8, -2, 3)])
	var bounds := AABB(Vector3(-1, -2, -3), Vector3(7, 4, 6))
	var pc := {"authored": true, "L": 8.0, "wreck_skin": 0.09, "cap_loops": 0, "cap_fallbacks": 0}
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_outline(cap, rim, bounds, 0.000001, pc)
	# Issue 2966 r11: the open bay's lip is the forged lip (4 triangles a segment, the outline cut to half a skin),
	# still with no generated backing or liner: every triangle carries a lip colour.
	var lip_only: bool = cap.v.size() > 0 and (cap.v.size() / 3) % 4 == 0
	for c: Color in cap.c:
		if not is_equal_approx(c.r, DEATH.CAP_LIP.r) or c.g < 0.29: lip_only = false
	_check(lip_only, "the pilot keeps welded skin thickness without any generated backing or liner")
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = cap.v
	arrays[Mesh.ARRAY_NORMAL] = cap.n
	# The atlas has 960 px per hull unit. A 128 px repeating trim has to
	# tile at least 7.5 times per unit in both directions on every face.
	var floor_density := 960.0
	DEATH._section_cap_charts(arrays, 7.6, null, true)
	_check(_bad_cut_uv(arrays, 128.0, floor_density) == 0, "oblique lip has hull density and low UV stretch")
	DEATH._section_cap_charts(arrays, 3.8, null, true)
	_check(_bad_cut_uv(arrays, 128.0, floor_density) > 0, "half-density cut fails")
	DEATH._section_cap_charts(arrays, 7.6, null, true)
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	for i in uv.size(): uv[i].x *= 2.0
	arrays[Mesh.ARRAY_TEX_UV] = uv
	_check(_bad_cut_uv(arrays, 128.0, floor_density) > 0, "two-to-one stretch fails even at full density")


# Issue 3599: sub-micron cap slivers pass _cap_tri (n.length_squared() >= 1e-20) and used to suffer float32 UV
# quantization when _section_cap_charts / _section_room_charts added phase in [0, 1], breaking _bad_cut_uv even
# with an orthonormal projection. Fix the UV phase purely without dropping any sealing geometry.
func _cap_sliver_uv_precision() -> void:
	var scale := 1.05097
	var pixels := 1024.0
	var floor_density := 109.62
	var tight_density := scale * pixels / 1.02
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	# Base coordinates chosen so exact phase lands in ~0.55..0.99 where float32 ULP is largest.
	var base := Vector3(0.0, 0.75, 0.88)
	var base2 := Vector3(0.0, 0.94, 0.52)
	# Artoo's counterexample (0.0062-unit boundary triangle with altitude 4e-7) plus V16_37-like sub-micron and
	# high-aspect slivers must ALL be preserved by _cap_tri (zero dropped geometry).
	DEATH._cap_tri(cap, base, base + Vector3(0.0, 0.0062, 0.0), base + Vector3(0.0, 0.0031, 4e-7), DEATH.CAP_LIP_INSET)
	DEATH._cap_tri(cap, base, base + Vector3(0.0, 0.0062, 0.0), base + Vector3(0.0, 0.0031, 4e-8), DEATH.CAP_LIP_INSET)
	DEATH._cap_tri(cap, base, base + Vector3(0.0, 1.0e-5, 0.0), base + Vector3(0.0, 0.0062, 8e-5), DEATH.CAP_LIP_INSET)
	DEATH._cap_tri(cap, base2, base2 + Vector3(0.004, 0.004, 0.002), base2 + Vector3(0.002, 0.002, 0.001 + 1.2e-7), DEATH.CAP_LIP_INSET)
	DEATH._cap_tri(cap, base, base + Vector3(0.0, 3.0, 0.0), base + Vector3(0.0, 1.5, 1e-5), DEATH.CAP_LIP_INSET)
	_check((cap["v"] as PackedVector3Array).size() == 15,
		"zero sealing triangles are dropped by _cap_tri for narrow boundary slivers (%d verts)" % (cap["v"] as PackedVector3Array).size())
	# Narrow legal triangle (h_min = 9e-6, matching tapered/Chorus recess ears) plus coplanar neighbours and an oblique face.
	var p0 := base
	var p1 := base + Vector3(0.0, 0.18, 0.0)
	var p2 := base + Vector3(0.0, 0.05, 0.14)
	var p3 := base + Vector3(0.0, 0.22, 0.16)
	DEATH._cap_tri(cap, base, base + Vector3(0.0, 0.22, 0.0), base + Vector3(0.0, 0.11, 9e-6), DEATH.CAP_LIP)
	DEATH._cap_tri(cap, p0, p1, p2, DEATH.CAP_LIP)
	DEATH._cap_tri(cap, p1, p3, p2, DEATH.CAP_LIP)
	DEATH._cap_tri(cap, base2, base2 + Vector3(0.11, 0.14, 0.04), base2 + Vector3(-0.06, 0.09, 0.15), DEATH.CAP_LIP)
	var verts: PackedVector3Array = cap["v"]
	_check(verts.size() == 27, "all nine sliver and normal cap triangles survive _cap_tri intact (%d verts)" % verts.size())
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = cap["n"]
	DEATH._section_cap_charts(arrays, scale, null, true)
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	_check(uv.size() == verts.size() and tangents.size() == verts.size() * 4, "cap sliver regression emits complete UV and tangent streams")
	_check(_bad_cut_uv(arrays, pixels, floor_density) == 0, "preserved slivers and normal cap triangles pass _bad_cut_uv")
	_check(_bad_cut_uv(arrays, pixels, tight_density) == 0, "preserved slivers and normal cap triangles hold precision at a tight 1.02 density floor")
	var target_density := scale * pixels
	var v16_cap_f64 := _cut_uv_array_stats_double(arrays, pixels)
	_check(int(v16_cap_f64["checked"]) == 9
		and float(v16_cap_f64["max_stretch"]) <= 1.001
		and float(v16_cap_f64["min_s_min"]) >= target_density * 0.999
		and float(v16_cap_f64["max_s_max"]) <= target_density * 1.001,
		"V16_37-style boundary slivers and normal cap triangles hold scalar-double isometry (checked=%d/9 stretch=%.6f s_min=%.2f s_max=%.2f)" % [
			int(v16_cap_f64["checked"]), float(v16_cap_f64["max_stretch"]),
			float(v16_cap_f64["min_s_min"]), float(v16_cap_f64["max_s_max"])])
	# Normal cap triangles (tri 6: verts 18..20, tri 7: verts 21..23) keep real UV area and mod-1.0 continuity.
	var real_uv_area := absf((uv[19] - uv[18]).cross(uv[20] - uv[18]))
	_check(real_uv_area > 0.01, "real cap triangle keeps intact UV area (%.5f)" % real_uv_area)
	var du := absf(fposmod(uv[19].x - uv[21].x + 0.5, 1.0) - 0.5)
	var dv := absf(fposmod(uv[19].y - uv[21].y + 0.5, 1.0) - 0.5)
	_check(du < 1e-5 and dv < 1e-5, "coplanar cap neighbours keep seamless UV tiling mod 1.0 (du=%.6f dv=%.6f)" % [du, dv])
	# Verify _section_room_charts(..., exact=true) also stabilizes narrow boundary slivers without breaking coplanar tiling.
	var room_arr := []
	room_arr.resize(Mesh.ARRAY_MAX)
	room_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		base, base + Vector3(0.0, 0.0062, 0.0), base + Vector3(0.0, 0.0031, 4e-7),
		p0, p1, p2, p3])
	room_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 3, 4, 5, 4, 6, 5])
	DEATH._section_room_charts(room_arr, scale, true, null, true)
	_check(_bad_cut_uv(room_arr, pixels, tight_density) == 0,
		"exact room/joint charts pass strict _bad_cut_uv on a 0.0062x4e-7 sliver and normal neighbours")
	var v16_room_f64 := _cut_uv_array_stats_double(room_arr, pixels)
	_check(int(v16_room_f64["checked"]) == 3
		and float(v16_room_f64["max_stretch"]) <= 1.001
		and float(v16_room_f64["min_s_min"]) >= target_density * 0.999
		and float(v16_room_f64["max_s_max"]) <= target_density * 1.001,
		"exact room/joint charts hold scalar-double isometry on a 0.0062x4e-7 sliver (checked=%d/3 stretch=%.6f s_min=%.2f s_max=%.2f)" % [
			int(v16_room_f64["checked"]), float(v16_room_f64["max_stretch"]),
			float(v16_room_f64["min_s_min"]), float(v16_room_f64["max_s_max"])])
	var room_uv: PackedVector2Array = room_arr[Mesh.ARRAY_TEX_UV]
	var room_idx: PackedInt32Array = room_arr[Mesh.ARRAY_INDEX]
	var rdu := absf(fposmod(room_uv[room_idx[4]].x - room_uv[room_idx[6]].x + 0.5, 1.0) - 0.5)
	var rdv := absf(fposmod(room_uv[room_idx[4]].y - room_uv[room_idx[6]].y + 0.5, 1.0) - 0.5)
	_check(rdu < 1e-5 and rdv < 1e-5, "coplanar room/joint neighbours keep seamless UV tiling mod 1.0 (du=%.6f dv=%.6f)" % [rdu, rdv])
	# Also verify exact projection on a small-scale Battle-barge narrow triangle (h_min * scale < 1e-4).
	var low_scale := 0.5
	var low_arrays := []
	low_arrays.resize(Mesh.ARRAY_MAX)
	var low_cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var b3 := Vector3(0.0, 1.85, 1.92)
	DEATH._cap_tri(low_cap, b3, b3 + Vector3(0.0, 0.05, 0.0), b3 + Vector3(0.0, 0.025, 2e-5), DEATH.CAP_LIP)
	low_arrays[Mesh.ARRAY_VERTEX] = low_cap["v"]
	low_arrays[Mesh.ARRAY_NORMAL] = low_cap["n"]
	DEATH._section_cap_charts(low_arrays, low_scale, null, true)
	_check(_bad_cut_uv(low_arrays, pixels, low_scale * pixels / 1.02) == 0,
		"sub-texel narrow cap triangle keeps exact UV ratio at low scale and high phase")
	# Zigzagged forged-lip rim (including a 0.0062-unit / 4e-7-deflection micro-crease) preserves every rim segment
	# with exact vertex count, watertight interior edge sharing (zero cracks), and zero bad cap UVs.
	var zigzag := PackedVector3Array([
		Vector3(0.0, -1.5, -2.0), Vector3(0.0, 0.0, -2.0),
		Vector3(0.0, 0.0031, -2.0 + 4e-7), Vector3(0.0, 0.0062, -2.0),
		Vector3(0.0, 0.00622, -2.00001), Vector3(0.0, 0.00621, -2.00002),
		Vector3(0.0, 1.5, -2.0), Vector3(0.0, 1.5, 2.0), Vector3(0.0, -1.5, 2.0)])
	var lip_skin := 0.18
	var seg := maxf(lip_skin * 0.5, 0.0005)
	var expected_segs := 0
	for i in zigzag.size():
		expected_segs += clampi(ceili(zigzag[i].distance_to(zigzag[(i + 1) % zigzag.size()]) / seg), 1, 64)
	var lip_cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var lip_pc := {"authored": true, "L": 17.3, "wreck_skin": lip_skin, "cap_loops": 0, "cap_fallbacks": 0}
	DEATH._cap_outline(lip_cap, zigzag, AABB(Vector3(-4, -2, -2), Vector3(8, 4, 4)), 0.00001, lip_pc)
	var lip_v: PackedVector3Array = lip_cap["v"]
	_check(lip_v.size() == expected_segs * 4 * 3,
		"zigzag forged lip preserves every rim segment without dropping triangles (%d of %d verts)" % [lip_v.size(), expected_segs * 4 * 3])
	var lip_edges := _cap_edge_valences(lip_v)
	_check(int(lip_edges["open"]) == expected_segs * 2 and int(lip_edges["shared"]) == expected_segs * 5 and int(lip_edges["nonman"]) == 0,
		"zigzag forged lip stays fully closed with zero internal cracks (open=%d shared=%d nonman=%d segs=%d)" % [
			int(lip_edges["open"]), int(lip_edges["shared"]), int(lip_edges["nonman"]), expected_segs])
	var lip_arr := []
	lip_arr.resize(Mesh.ARRAY_MAX)
	lip_arr[Mesh.ARRAY_VERTEX] = lip_v
	lip_arr[Mesh.ARRAY_NORMAL] = lip_cap["n"]
	DEATH._section_cap_charts(lip_arr, scale, null, true)
	_check(_bad_cut_uv(lip_arr, pixels, floor_density) == 0,
		"zigzag forged lip rim passes strict _bad_cut_uv")
	# Legacy sealed cap with a 0.0062-unit / 4e-7-altitude ear keeps full inset-to-rim closure (zero dropped faces).
	var legacy_loop := PackedVector3Array([
		Vector3(0.0, -1.0, -1.0), Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 0.0031, -1.0 + 4e-7), Vector3(0.0, 0.0062, -1.0),
		Vector3(0.0, 1.0, -1.0), Vector3(0.0, 1.0, 1.0), Vector3(0.0, -1.0, 1.0)])
	var legacy_cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var legacy_pc := {"authored": false, "L": 10.0, "cap_loops": 0, "cap_fallbacks": 0}
	DEATH._cap_outline(legacy_cap, legacy_loop, AABB(Vector3(-4, -1, -1), Vector3(8, 2, 2)), 0.00001, legacy_pc)
	var legacy_v: PackedVector3Array = legacy_cap["v"]
	var expected_legacy_tris := (legacy_loop.size() - 2) + legacy_loop.size() * 2
	var legacy_edges := _cap_edge_valences(legacy_v)
	_check(legacy_v.size() == expected_legacy_tris * 3
		and int(legacy_edges["open"]) == legacy_loop.size() and int(legacy_edges["nonman"]) == 0,
		"legacy sealed cap keeps narrow 0.0062x4e-7 boundary ear closed (verts=%d/%d open=%d/%d nonman=%d)" % [
			legacy_v.size(), expected_legacy_tris * 3, int(legacy_edges["open"]), legacy_loop.size(), int(legacy_edges["nonman"])])
	# Codex sol regression: measure the stored positions and UVs independently in pure scalar 64-bit float
	# (zero float32 Vector2/Vector3 arithmetic) alongside untouched float32 _bad_cut_uv.
	var da := Vector3(0.0, 0.01, 0.01)
	var db := Vector3(0.0, 1.01, 1.01)
	var dc := Vector3(0.0, 0.51, 0.5100001)
	var ma := Vector3(0.0, 0.01, 0.01)
	var mb := Vector3(0.0, 1.01, 1.01)
	var mc := Vector3(0.0, 0.51, 0.510002)
	var rot_e1 := Vector3(1.0, 1.0, 1.0).normalized()
	var rot_n1 := Vector3(1.0, -1.0, 0.0).normalized()
	var rot_b1 := Vector3(0.73, -0.41, 0.89)
	var rot_e2 := Vector3(1.0, 0.0, 1.0).normalized()
	var rot_n2 := Vector3(-1.0, 0.0, 1.0).normalized()
	var rot_b2 := Vector3(-1.12, 0.64, 0.37)
	var rot_e3 := Vector3(1.0, 1.0, 0.0).normalized()
	var rot_n3 := Vector3(-1.0, 1.0, 0.0).normalized()
	var rot_b3 := Vector3(0.29, 1.31, -0.58)
	# All 4 float32-compatible orderings of Codex sol's 2^24:1 diagonal repro, all 4 rotated 3D diagonal
	# planes, and all 6 permutations of a 1e6:1 diagonal sliver must pass BOTH untouched _bad_cut_uv == 0
	# and scalar-double stretch <= 1.001 (density within 0.1%).
	var diag_tris: Array = [
		[da, db, dc],
		[db, da, dc],
		[db, dc, da],
		[dc, db, da],
		[rot_b1, rot_b1 + rot_e1 * 1.414, rot_b1 + rot_e1 * (1.414 * 0.37) + rot_n1 * 8e-8],
		[rot_b2, rot_b2 + rot_e2 * 2.5, rot_b2 + rot_e2 * (2.5 * 0.63) + rot_n2 * 1.2e-7],
		[rot_b3, rot_b3 + rot_e3 * 1.8, rot_b3 + rot_e3 * (1.8 * 0.23) + rot_n3 * 9e-8],
		[rot_b1, rot_b1 + rot_e1 * 20.0, rot_b1 + rot_e1 * (20.0 * 0.37) + rot_n1 * 1.5e-4],
		[ma, mb, mc],
		[ma, mc, mb],
		[mb, ma, mc],
		[mb, mc, ma],
		[mc, ma, mb],
		[mc, mb, ma],
	]
	var diag_cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	for tri: Array in diag_tris:
		DEATH._cap_tri(diag_cap, tri[0], tri[1], tri[2], DEATH.CAP_LIP_INSET)
	var diag_cap_v: PackedVector3Array = diag_cap["v"]
	_check(diag_cap_v.size() == diag_tris.size() * 3,
		"zero diagonal sliver triangles dropped by _cap_tri (%d of %d verts)" % [diag_cap_v.size(), diag_tris.size() * 3])
	var diag_cap_arr := []
	diag_cap_arr.resize(Mesh.ARRAY_MAX)
	diag_cap_arr[Mesh.ARRAY_VERTEX] = diag_cap_v
	diag_cap_arr[Mesh.ARRAY_NORMAL] = diag_cap["n"]
	DEATH._section_cap_charts(diag_cap_arr, scale, null, true)
	var cap_stats := _cut_uv_array_stats_double(diag_cap_arr, pixels)
	_check(_bad_cut_uv(diag_cap_arr, pixels, floor_density) == 0
		and int(cap_stats["checked"]) == diag_tris.size()
		and float(cap_stats["max_stretch"]) <= 1.001
		and float(cap_stats["min_s_min"]) >= target_density * 0.999
		and float(cap_stats["max_s_max"]) <= target_density * 1.001,
		"cap charts pass untouched _bad_cut_uv and scalar-double isometry on diagonal slivers and 3D planes (checked=%d/%d stretch=%.9f s_min=%.2f s_max=%.2f target=%.2f)" % [
			int(cap_stats["checked"]), diag_tris.size(), float(cap_stats["max_stretch"]),
			float(cap_stats["min_s_min"]), float(cap_stats["max_s_max"]), target_density])
	# Verify _section_room_charts on the same diagonal slivers plus a coplanar normal pair sharing vertices with (da, db).
	var diag_room_v := PackedVector3Array()
	var diag_room_i := PackedInt32Array()
	for tri: Array in diag_tris:
		var base_idx := diag_room_v.size()
		diag_room_v.append(tri[0])
		diag_room_v.append(tri[1])
		diag_room_v.append(tri[2])
		diag_room_i.append_array(PackedInt32Array([base_idx, base_idx + 1, base_idx + 2]))
	var nb_c := Vector3(0.0, 0.01, 1.01)
	var nb_d := Vector3(0.0, 1.01, 0.01)
	var nb_c_idx := diag_room_v.size()
	var nb_d_idx := nb_c_idx + 1
	diag_room_v.append(nb_c)
	diag_room_v.append(nb_d)
	# Two coplanar normal triangles sharing edge (0, 1) = (da, db) directly with Codex's diagonal sliver.
	diag_room_i.append_array(PackedInt32Array([0, 1, nb_c_idx, 0, nb_d_idx, 1]))
	var diag_room_arr := []
	diag_room_arr.resize(Mesh.ARRAY_MAX)
	diag_room_arr[Mesh.ARRAY_VERTEX] = diag_room_v
	diag_room_arr[Mesh.ARRAY_INDEX] = diag_room_i
	DEATH._section_room_charts(diag_room_arr, scale, true, null, true)
	var room_stats := _cut_uv_array_stats_double(diag_room_arr, pixels)
	var expected_room_tris := diag_tris.size() + 2
	_check(_bad_cut_uv(diag_room_arr, pixels, floor_density) == 0
		and (diag_room_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() == expected_room_tris * 3
		and int(room_stats["checked"]) == expected_room_tris
		and float(room_stats["max_stretch"]) <= 1.001
		and float(room_stats["min_s_min"]) >= target_density * 0.999
		and float(room_stats["max_s_max"]) <= target_density * 1.001,
		"room charts pass untouched _bad_cut_uv and scalar-double isometry on diagonal slivers, 3D planes, and shared-edge neighbours (checked=%d/%d stretch=%.9f s_min=%.2f s_max=%.2f)" % [
			int(room_stats["checked"]), expected_room_tris, float(room_stats["max_stretch"]),
			float(room_stats["min_s_min"]), float(room_stats["max_s_max"])])
	var diag_ruv: PackedVector2Array = diag_room_arr[Mesh.ARRAY_TEX_UV]
	var diag_ridx: PackedInt32Array = diag_room_arr[Mesh.ARRAY_INDEX]
	var t_nb0 := diag_tris.size() * 3
	var t_nb1 := (diag_tris.size() + 1) * 3
	var shared_du := absf(fposmod(diag_ruv[diag_ridx[t_nb0]].x - diag_ruv[diag_ridx[t_nb1]].x + 0.5, 1.0) - 0.5)
	var shared_dv := absf(fposmod(diag_ruv[diag_ridx[t_nb0]].y - diag_ruv[diag_ridx[t_nb1]].y + 0.5, 1.0) - 0.5)
	_check(shared_du < 1e-5 and shared_dv < 1e-5,
		"shared-edge normal room neighbours beside diagonal sliver keep mod-1.0 tiling (du=%.6f dv=%.6f)" % [shared_du, shared_dv])
	# Remaining two 2^24:1 1-ULP orderings [da, dc, db] and [dc, da, db]: even exact infinite-precision UVs
	# fail float32 _bad_cut_uv (3.12x / 1.63x) on those two 1-ULP orderings due to float32 Vector3 rounding
	# inside _bad_cut_uv (ac.dot(ab / run) / run). Verify exact scalar-double isometry (stretch <= 1.001,
	# density within 0.1%) in both _section_cap_charts and _section_room_charts without dropping geometry.
	var ulp1_tris: Array = [
		[da, dc, db],
		[dc, da, db],
	]
	var ulp1_cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	for tri: Array in ulp1_tris:
		DEATH._cap_tri(ulp1_cap, tri[0], tri[1], tri[2], DEATH.CAP_LIP_INSET)
	var ulp1_cap_v: PackedVector3Array = ulp1_cap["v"]
	_check(ulp1_cap_v.size() == ulp1_tris.size() * 3,
		"zero 1-ULP diagonal sliver triangles dropped by _cap_tri (%d of %d verts)" % [ulp1_cap_v.size(), ulp1_tris.size() * 3])
	var ulp1_cap_arr := []
	ulp1_cap_arr.resize(Mesh.ARRAY_MAX)
	ulp1_cap_arr[Mesh.ARRAY_VERTEX] = ulp1_cap_v
	ulp1_cap_arr[Mesh.ARRAY_NORMAL] = ulp1_cap["n"]
	DEATH._section_cap_charts(ulp1_cap_arr, scale, null, true)
	var ulp1_cap_stats := _cut_uv_array_stats_double(ulp1_cap_arr, pixels)
	_check(int(ulp1_cap_stats["checked"]) == ulp1_tris.size()
		and float(ulp1_cap_stats["max_stretch"]) <= 1.001
		and float(ulp1_cap_stats["min_s_min"]) >= target_density * 0.999
		and float(ulp1_cap_stats["max_s_max"]) <= target_density * 1.001,
		"cap charts hold scalar-double isometry on [da, dc, db] and [dc, da, db] (checked=%d/%d stretch=%.9f s_min=%.2f s_max=%.2f)" % [
			int(ulp1_cap_stats["checked"]), ulp1_tris.size(), float(ulp1_cap_stats["max_stretch"]),
			float(ulp1_cap_stats["min_s_min"]), float(ulp1_cap_stats["max_s_max"])])
	var ulp1_room_v := PackedVector3Array()
	var ulp1_room_i := PackedInt32Array()
	for tri: Array in ulp1_tris:
		var base_idx := ulp1_room_v.size()
		ulp1_room_v.append(tri[0])
		ulp1_room_v.append(tri[1])
		ulp1_room_v.append(tri[2])
		ulp1_room_i.append_array(PackedInt32Array([base_idx, base_idx + 1, base_idx + 2]))
	var ulp1_room_arr := []
	ulp1_room_arr.resize(Mesh.ARRAY_MAX)
	ulp1_room_arr[Mesh.ARRAY_VERTEX] = ulp1_room_v
	ulp1_room_arr[Mesh.ARRAY_INDEX] = ulp1_room_i
	DEATH._section_room_charts(ulp1_room_arr, scale, true, null, true)
	var ulp1_room_stats := _cut_uv_array_stats_double(ulp1_room_arr, pixels)
	_check((ulp1_room_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() == ulp1_tris.size() * 3
		and int(ulp1_room_stats["checked"]) == ulp1_tris.size()
		and float(ulp1_room_stats["max_stretch"]) <= 1.001
		and float(ulp1_room_stats["min_s_min"]) >= target_density * 0.999
		and float(ulp1_room_stats["max_s_max"]) <= target_density * 1.001,
		"room charts hold scalar-double isometry on [da, dc, db] and [dc, da, db] (checked=%d/%d stretch=%.9f s_min=%.2f s_max=%.2f)" % [
			int(ulp1_room_stats["checked"]), ulp1_tris.size(), float(ulp1_room_stats["max_stretch"]),
			float(ulp1_room_stats["min_s_min"]), float(ulp1_room_stats["max_s_max"])])


# Independent 2x2 UV-to-3D Jacobian singular values computed in pure 64-bit scalar float from stored
# PackedVector3Array positions and PackedVector2Array UVs (zero float32 Vector2/Vector3 arithmetic).
static func _cut_uv_stats_double(verts: PackedVector3Array, uvs: PackedVector2Array, i0: int, i1: int, i2: int, trim_px: float) -> Dictionary:
	var a: Vector3 = verts[i0]
	var b: Vector3 = verts[i1]
	var c: Vector3 = verts[i2]
	var ua: Vector2 = uvs[i0]
	var ub: Vector2 = uvs[i1]
	var uc: Vector2 = uvs[i2]
	var abx: float = float(b.x) - float(a.x)
	var aby: float = float(b.y) - float(a.y)
	var abz: float = float(b.z) - float(a.z)
	var acx: float = float(c.x) - float(a.x)
	var acy: float = float(c.y) - float(a.y)
	var acz: float = float(c.z) - float(a.z)
	var cx: float = aby * acz - abz * acy
	var cy: float = abz * acx - abx * acz
	var cz: float = abx * acy - aby * acx
	var area: float = sqrt(cx * cx + cy * cy + cz * cz)
	var run: float = sqrt(abx * abx + aby * aby + abz * abz)
	if area <= 1e-12 or run <= 1e-30:
		return {"valid": false, "s_min": 0.0, "s_max": 0.0, "stretch": INF}
	var rise: float = area / run
	var alpha: float = (acx * abx + acy * aby + acz * abz) / (run * run)
	var dubx: float = float(ub.x) - float(ua.x)
	var duby: float = float(ub.y) - float(ua.y)
	var ducx: float = float(uc.x) - float(ua.x)
	var ducy: float = float(uc.y) - float(ua.y)
	var sx: float = dubx * (trim_px / run)
	var sy: float = duby * (trim_px / run)
	var tx: float = (ducx - alpha * dubx) * (trim_px / rise)
	var ty: float = (ducy - alpha * duby) * (trim_px / rise)
	var det: float = absf(sx * ty - sy * tx)
	var sum_sq: float = sx * sx + sy * sy + tx * tx + ty * ty
	var best_sq: float = 0.5 * (sum_sq + sqrt(maxf(0.0, sum_sq * sum_sq - 4.0 * det * det)))
	var s_max: float = sqrt(maxf(best_sq, 0.0))
	var s_min: float = det / sqrt(maxf(best_sq, 1e-24))
	return {"valid": true, "s_min": s_min, "s_max": s_max, "stretch": s_max / maxf(s_min, 1e-24)}


static func _cut_uv_array_stats_double(arr: Array, trim_px: float) -> Dictionary:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size()))
	var checked := 0
	var max_stretch := 0.0
	var min_s_min := INF
	var max_s_max := 0.0
	for i in range(0, idx.size(), 3):
		var st := _cut_uv_stats_double(v, uv, idx[i], idx[i + 1], idx[i + 2], trim_px)
		if not bool(st["valid"]): continue
		checked += 1
		max_stretch = maxf(max_stretch, float(st["stretch"]))
		min_s_min = minf(min_s_min, float(st["s_min"]))
		max_s_max = maxf(max_s_max, float(st["s_max"]))
	return {"checked": checked, "max_stretch": max_stretch, "min_s_min": min_s_min, "max_s_max": max_s_max}


static func _cap_edge_valences(verts: PackedVector3Array) -> Dictionary:
	var counts := {}
	for i in range(0, verts.size(), 3):
		for e: Array in [[0, 1], [1, 2], [2, 0]]:
			var a := verts[i + int(e[0])]
			var b := verts[i + int(e[1])]
			var swap := a.x > b.x or (a.x == b.x and (a.y > b.y or (a.y == b.y and a.z > b.z)))
			var key := PackedVector3Array([b, a] if swap else [a, b]).to_byte_array().hex_encode()
			counts[key] = int(counts.get(key, 0)) + 1
	var open := 0
	var shared := 0
	var nonman := 0
	for c: int in counts.values():
		if c == 1: open += 1
		elif c == 2: shared += 1
		else: nonman += 1
	return {"open": open, "shared": shared, "nonman": nonman}


# The singular values of the local mapping are texels per unit along its
# best and worst directions. Area alone misses a chart stretched in one axis.
static func _bad_cut_uv(arr: Array, pixels: float, density: float) -> int:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	if not arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array: return 1
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	if uv.size() != v.size(): return 1
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size()))
	var failed := 0
	for i in range(0, idx.size(), 3):
		var a := idx[i]
		var b := idx[i + 1]
		var c := idx[i + 2]
		var ab := v[b] - v[a]
		var ac := v[c] - v[a]
		var area := ab.cross(ac).length()
		if area <= 1e-12: continue
		var run := ab.length()
		var rise := area / run
		var s := (uv[b] - uv[a]) * (pixels / run)
		var t := ((uv[c] - uv[a]) * pixels - s * ac.dot(ab / run)) / rise
		var det := absf(s.cross(t))
		var sum_sq := s.length_squared() + t.length_squared()
		var best_sq := 0.5 * (sum_sq + sqrt(maxf(0.0, sum_sq * sum_sq - 4.0 * det * det)))
		var worst := det / sqrt(maxf(best_sq, 1e-24))
		if not is_finite(worst) or worst <= 0.0 or worst < density or best_sq > worst * worst * 1.25 * 1.25:
			failed += 1
	return failed


func _chorus_tissue_import() -> void:
	var structures := {"septum": 1, "gland": 2, "vein": 3, "organ": 0, "bonefr": 0}
	for stripped in [false, true]:
		var ship := Node3D.new()
		var contract := {"version": 1, "interior_kit": 3, "interior_materials": [],
			"interior_roles": {}, "interior_zones": {}}
		var sources := {}
		for zone: String in structures:
			var mat := StandardMaterial3D.new()
			mat.resource_name = "B16_23_inside_%d" % (sources.size() + 1)
			contract.interior_materials.append(mat.resource_name)
			contract.interior_roles[mat.resource_name] = {"bonefr": "bone", "gland": "gland"}.get(zone, "organ")
			if stripped:
				contract.interior_zones[mat.resource_name] = zone
			else:
				mat.set_meta("extras", {"interior_zone": zone})
			sources[zone] = mat
			var part := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.material = mat
			part.mesh = mesh
			ship.add_child(part)
		ship.set_meta("extras", {"voidsworn_destruct": contract})
		HULL.separate_imported_rooms(ship)
		for zone: String in structures:
			var source: Material = sources[zone]
			_check(source.get_meta("interior_zone", "") == zone, "imported Chorus zone " + zone)
			for wreck in [0.0, 1.0]:
				var shader := HULL.interior_material_v2(source, Transform3D.IDENTITY, {},
					BREACH.wound_of("chorus"), 28.0, wreck)
				_check(shader.get_shader_parameter("rupture_structure") == structures[zone],
					"Chorus %s structure, stripped=%s wreck=%s" % [zone, stripped, wreck])
				_check(shader.get_shader_parameter("base_metal") == 0.0, "nonmetallic " + zone)
				if zone == "bonefr":
					_check(shader.get_shader_parameter("role") == 1, "dry Chorus bone")
		ship.free()
	print("DEATH_INTERIORS Chorus extras and contract checked for live and wreck materials")


func _chorus_cap() -> void:
	# A cut at the wide end of a taper. A slab moved straight inward would
	# cross the shell before getting far enough back to leave the room visible.
	var verts := PackedVector3Array()
	var faces := PackedInt32Array()
	var sides := 24
	for x: float in [0.0, 2.0]:
		for i in sides:
			var a := TAU * i / sides
			verts.append(Vector3(x, cos(a) * (2.0 - 0.74 * x), sin(a) * (2.0 - 0.74 * x)))
	for i in sides:
		var j := (i + 1) % sides
		faces.append_array(PackedInt32Array([i, j + sides, j, i, i + sides, j + sides]))
	for i in range(1, sides - 1):
		faces.append_array(PackedInt32Array([sides, sides + i + 1, sides + i]))
	var skin := []
	skin.resize(Mesh.ARRAY_MAX)
	skin[Mesh.ARRAY_VERTEX] = verts
	skin[Mesh.ARRAY_INDEX] = faces
	var flesh := ORMMaterial3D.new()
	flesh.albedo_color = Color(0.39, 0.25, 0.18)
	flesh.albedo_texture = _normal_fixture(true)
	flesh.normal_enabled = true
	flesh.normal_texture = _normal_fixture(false)
	flesh.orm_texture = _normal_fixture(true)
	flesh.set_meta("interior_role", "organ")
	var pc := {"surfs": [{"arrays": skin, "skin": true}, {"interior": true, "mat": flesh}],
		"authored": true, "faction": "chorus", "L": 8.0, "cap_kind": DEATH.CAP_FLESH, "ragged": true}
	# Match the clockwise export winding and the uncut envelope. The piece
	# has an open wide end, while the fit reference includes the other side.
	var whole := skin.duplicate()
	var closed_faces := faces.duplicate()
	for i in range(1, sides - 1):
		closed_faces.append_array(PackedInt32Array([0, i, i + 1]))
	whole[Mesh.ARRAY_INDEX] = closed_faces
	var envelope := DEATH._section_envelope([{"surfs": [{"arrays": whole, "skin": true}]}], null)
	# The trim stub is only a material source. It has no faces for the sealer.
	var empty := skin.duplicate()
	empty[Mesh.ARRAY_INDEX] = PackedInt32Array()
	pc.surfs[1]["arrays"] = empty
	DEATH._seal_piece(pc, null, envelope)
	_check(pc.has("cap"), "Chorus has a seal on the wide end of the taper")
	if not pc.has("cap"): return
	var arrays: Array = pc.cap
	var sealed: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var tags: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var deepest := 0.0
	var outside := 0
	var backing := 0
	for v in sealed:
		deepest = maxf(deepest, v.x)
		if v.x < -0.001 or Vector2(v.y, v.z).length() > 2.001 - 0.74 * v.x:
			outside += 1
	for tag in tags:
		if is_equal_approx(tag.b, 0.88): backing += 1
	_check(outside == 0 and backing > 0, "Chorus cap has a recessed backing without a slab or petals outside")
	_check((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == sealed.size()
		and (arrays[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == sealed.size() * 4,
		"Chorus cap has a UV and tangent for every vertex")
	var mat := DEATH._slag_material(pc)
	_check(mat.get_shader_parameter("section_albedo") == flesh.albedo_texture
		and mat.get_shader_parameter("section_albedo_tint") == flesh.albedo_color
		and mat.get_shader_parameter("section_normal") == flesh.normal_texture
		and mat.get_shader_parameter("section_orm") == flesh.orm_texture,
		"Chorus cap uses the three matching authored flesh maps and the organ's albedo tint")
	_check(mat.shader.code.contains("texture(section_albedo, UV).rgb * section_albedo_tint.rgb"),
		"the neutral trim is tinted before it contributes to the visible cap")
	print("DEATH_INTERIORS Chorus tapered cap outside=", outside, " depth=", deepest)


func _chorus_cap_chord() -> void:
	# The recessed flank is bridged only above the sample triangle. All corners
	# fit, but the edge midpoint and face span the open notch.
	var box := BoxMesh.new()
	var shell := PackedVector3Array()
	for offset: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.UP * 0.75]:
		for p: Vector3 in box.get_faces(): shell.append(p + offset)
	var hull := DEATH._section_trimesh(shell)
	_check(hull != null, "the Chorus chord test has hull faces")
	if hull == null: return
	var fit := DEATH.FleshCapFit.new(hull, 3.0)
	var a := Vector3.LEFT
	var b := Vector3.RIGHT
	var c := Vector3(1.0, 0.2, 0.35)
	_check(fit.inside(a) and fit.inside(b) and fit.inside(c), "all Chorus chord vertices are inside")
	_check(not fit.face_inside(a, b, c), "the cap triangle fails when its chord crosses the flank")
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var color := DEATH.CAP_LIP_INSET
	DEATH._cap_tri(cap, a, b, c, color)
	DEATH._section_trim_flesh(cap, hull, 3.0, null)
	var trimmed: PackedVector3Array = cap["v"]
	_check(trimmed.size() > 3, "trimming retains the valid parts of the cap triangle")
	for i in range(0, trimmed.size(), 3):
		_check(fit.face_inside(trimmed[i], trimmed[i + 1], trimmed[i + 2]), "the trimmed Chorus cap stays inside")


func _chorus_cap_lobe_gap() -> void:
	# Tilt two closed lobes so opposing X and Y rays hit both, but every first
	# hit enters a lobe from the gap rather than leaving one.
	var box := BoxMesh.new()
	box.size = Vector3(3.0, 1.0, 1.0)
	var tilt := Basis(Vector3.BACK, PI / 4.0)
	var shell := PackedVector3Array()
	for offset: Vector3 in [Vector3.DOWN, Vector3.UP]:
		for p: Vector3 in box.get_faces(): shell.append(tilt * (p + offset))
	var hull := DEATH._section_trimesh(shell)
	_check(hull != null, "the Chorus lobe gap test has hull faces")
	if hull == null: return
	var fit := DEATH.FleshCapFit.new(hull, 3.0)
	var a := tilt * Vector3(-0.2, -0.2, -0.2)
	var b := tilt * Vector3(0.2, 0.2, -0.2)
	var c := tilt * Vector3(0.1, 0.1, 0.2)
	for dir: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT]:
		_check(not hull.intersect_ray(a, dir).is_empty(), "the gap point sees a lobe in direction %s" % dir)
	_check(fit.inside(tilt * Vector3.DOWN) and fit.inside(tilt * Vector3.UP), "both closed Chorus lobes have a valid interior")
	var weld := tilt * Vector3(0.1, 0.5, 0.2)
	var away := tilt * Vector3.DOWN * fit.weld_epsilon
	_check(fit.inside(weld) and fit.inside(weld + away * 0.5),
		"the Chorus weld keeps points on the skin within numerical tolerance")
	_check(not fit.inside(weld + away * 4.0),
		"the weld tolerance does not extend into the lobe gap")
	_check(not fit.inside(a), "a point between closed Chorus lobes is outside")
	_check(not fit.face_inside(a, b, c), "a cap triangle in the Chorus lobe gap is outside")
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_tri(cap, a, b, c, DEATH.CAP_LIP_INSET)
	DEATH._section_trim_flesh(cap, hull, 3.0, null)
	var trimmed: PackedVector3Array = cap["v"]
	_check(trimmed.is_empty(), "trimming drops the whole cap triangle in the Chorus lobe gap")
	print("DEATH_INTERIORS Chorus lobe gap retained_faces=", trimmed.size() / 3)


func _normal_fixture(flat: bool) -> ImageTexture:
	var image := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
	for y in image.get_height():
		for x in image.get_width():
			var d := 0.0 if flat else 0.25 * sin(float(x + 2 * y) * TAU / 32.0)
			image.set_pixel(x, y, Color(0.5 + d, 0.5 - d * 0.5, 1.0))
	return ImageTexture.create_from_image(image)


func _cut_room_trim(faction: String, fx, stock: ORMMaterial3D, flat_trim: ImageTexture) -> void:
	var rack := BoxMesh.new()
	rack.size = Vector3(0.30, 0.68, 0.91)
	var seeds := PackedVector3Array([Vector3.ZERO])
	for legacy in [false, true]:
		var arrays := rack.get_mesh_arrays()
		var mat := ORMMaterial3D.new() if legacy else stock
		if legacy:
			# Several older exports have a tangent stream despite every UV being zero.
			var collapsed: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			collapsed.fill(Vector2.ZERO)
			arrays[Mesh.ARRAY_TEX_UV] = collapsed
			arrays[Mesh.ARRAY_TANGENT] = null
		var piece := {"surfs": [], "n": 0, "pts": PackedVector3Array(), "edge": PackedVector3Array(),
			"faction": faction, "L": 8.0}
		var sd := {"arrays": arrays, "xf": Transform3D.IDENTITY, "mat": mat,
			"interior": true, "room_finish": legacy, "kit_detail": true}
		DEATH._cut_surface({"faction": faction, "L": 8.0}, sd, [piece], 1, {}, [], seeds, null)
		piece.surfs.append({"arrays": rack.get_mesh_arrays(), "mat": stock, "skin": true})
		var mesh := DEATH._piece_mesh(piece, false, fx)
		var room := mesh.surface_get_material(0) as ShaderMaterial
		_check_trim(faction + (" legacy rack" if legacy else " authored rack"), mesh.surface_get_arrays(0),
			room.get_shader_parameter("base_normal"), flat_trim)


func _check_trim(label: String, arrays: Array, normal: Texture2D, flat: Texture2D) -> void:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv = arrays[Mesh.ARRAY_TEX_UV]
	var tangents = arrays[Mesh.ARRAY_TANGENT]
	_check(uv is PackedVector2Array and uv.size() == verts.size(), label + ": UV stream is present")
	_check(tangents is PackedFloat32Array and tangents.size() == verts.size() * 4, label + ": tangent stream is present")
	_check(normal != null, label + ": the draw has the normal map to sample")
	if uv == null or tangents == null: return
	var ns: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(verts.size()))
	var mapped := 0
	var count := 0
	var varied := 0
	var flat_varied := 0
	var image := normal.get_image() if normal != null else null
	var flat_image := flat.get_image()
	for i in range(0, idx.size(), 3):
		var a := idx[i]
		var b := idx[i + 1]
		var c := idx[i + 2]
		if (verts[b] - verts[a]).cross(verts[c] - verts[a]).length_squared() < 1e-16: continue
		count += 1
		if absf((uv[b] - uv[a]).cross(uv[c] - uv[a])) <= 1e-10: continue
		var valid := true
		for j: int in [a, b, c]:
			var at := j * 4
			var t := Vector3(tangents[at], tangents[at + 1], tangents[at + 2])
			valid = (valid and t.is_finite() and absf(t.length_squared() - 1.0) < 0.02
				and absf(t.dot(ns[j])) < 0.02 and is_equal_approx(absf(tangents[at + 3]), 1.0))
		if not valid: continue
		mapped += 1
		var p: Vector2 = uv[a] * 0.64 + uv[b] * 0.21 + uv[c] * 0.15
		var q: Vector2 = uv[a] * 0.17 + uv[b] * 0.30 + uv[c] * 0.53
		var r: Vector2 = uv[a] * 0.27 + uv[b] * 0.62 + uv[c] * 0.11
		if image != null and _sample_varies(image, p, q, r): varied += 1
		if _sample_varies(flat_image, p, q, r): flat_varied += 1
	_check(count > 0 and mapped == count, label + ": every nondegenerate face has UV area and a valid tangent frame")
	_check(varied > 0 and varied * 10 >= mapped and flat_varied == 0,
		label + ": bound normal varies across faces and the flat trim is rejected")
	print("DEATH_INTERIORS %s mapped=%d/%d varying=%d flat=%d" % [label, mapped, count, varied, flat_varied])


func _sample_varies(image: Image, p: Vector2, q: Vector2, r: Vector2) -> bool:
	var a := _sample_normal(image, p)
	return (a.distance_squared_to(_sample_normal(image, q)) > 0.000016
		or a.distance_squared_to(_sample_normal(image, r)) > 0.000016)


func _sample_normal(image: Image, uv: Vector2) -> Vector2:
	# Match repeat sampling. Only X/Y are stored by Godot's compressed normal maps.
	var x := floori(fposmod(uv.x, 1.0) * image.get_width())
	var y := floori(fposmod(uv.y, 1.0) * image.get_height())
	var c := image.get_pixel(x, y)
	return Vector2(c.r, c.g)


# A torn test hull with a bounded room and no authored trim. Run the production cap and finish paths, not a test mesh of
# pre-coloured layers. The real asset checks cover crossings with authored trim and actual release nodes.
func _measure_break(faction: String, debris: ShaderMaterial, fx, trim: ImageTexture, flat_trim: ImageTexture) -> void:
	var skin := []
	skin.resize(Mesh.ARRAY_MAX)
	skin[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, -2, -3), Vector3(0, 2, -3), Vector3(0, 2, 3), Vector3(0, -2, 3),
		Vector3(3, -2, -3), Vector3(3, 2, -3), Vector3(3, 2, 3), Vector3(3, -2, 3)])
	skin[Mesh.ARRAY_INDEX] = PackedInt32Array([4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
		1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7])
	var stock := ORMMaterial3D.new()
	stock.normal_texture = trim
	stock.normal_enabled = true
	var pc := {"surfs": [{"arrays": skin, "skin": true, "mat": stock}], "authored": true, "faction": faction,
		"ragged": true, "L": 8.0, "section_scale": 3.0, "split_at": Vector3.ZERO, "split_axis": Vector3.RIGHT,
		"cap_kind": DEATH.CAP_GLASS if faction == "glasswrights" else DEATH.CAP_METAL}
	DEATH._seal_piece(pc)
	_check(pc.has("cap"), faction + ": the production cut emits a cap")
	if not pc.has("cap"): return
	var cap := DEATH._slag_material(pc)
	var plane := DEATH._rupture_depth_plane(pc, Vector3(1.5, 0, 0), PackedVector3Array(), 0, Vector3.ZERO, 8.0)
	var room := HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": 1,
		"mouths": [Vector4(0, 0, 0, 1)], "axes": [Vector4(-1, 0, 0, 1)]}, BREACH.wound_of(faction), 8.0)
	var wreck := HULL.interior_material_v2(null, Transform3D.IDENTITY, {}, BREACH.wound_of(faction), 8.0, 1.0)
	var roles: Basis = cap.get_shader_parameter("interior_roles")
	var cols: PackedVector3Array = debris.get_shader_parameter("fragment_roles")
	var row := RUPTURE.INTERIOR_FACTIONS.find(faction) * 3
	_check(cap.shader.code.contains(RUPTURE.SECTION) and room.shader.code.contains(RUPTURE.SECTION)
		and wreck.shader.code.contains(RUPTURE.SECTION) and debris.shader.code.contains(RUPTURE.SECTION)
		and room.get_shader_parameter("interior_roles") == roles and wreck.get_shader_parameter("interior_roles") == roles
		and cols[row] == roles.x and cols[row + 1] == roles.y and cols[row + 2] == roles.z,
		faction + ": break, live wound, wreck room and fragment share the bound role palette")
	var geom: Array = pc["cap"]
	_check_trim(faction + " cap", geom, cap.get_shader_parameter("section_normal"), flat_trim)
	_cut_room_trim(faction, fx, stock, flat_trim)
	var finish := {
		"roles": roles, "cut": cap.get_shader_parameter("interior_cut"),
		"hardware": cap.get_shader_parameter("interior_hardware"),
		"max_rgb": cap.get_shader_parameter("interior_wall_max"),
		"scale": cap.get_shader_parameter("section_scale"),
	}
	var open := _measure(geom, plane, finish, false)
	var flat := _measure(geom, plane, finish, true)
	_check(open.counts[0] > 10 and open.counts[1] > 10 and open.counts[2] > 20 and open.counts[3] > 0
		and open.counts[4] > 0 and open.counts[5] > 0
		and open.nearest[2] > maxf(open.nearest[0], open.nearest[1]) + 0.10
		and open.nearest[4] > open.nearest[0] + 0.08,
		faction + ": rays see the liner, open deck and frame fronts, collared core and deeper backing")
	_check(open.variance > 0.000016 and flat.variance < 0.00000001,
		faction + ": visible material and depth vary when the same geometry in flat paint does not")
	if faction == "glasswrights":
		_check(open.front > 0.50 and open.front < 0.90, "glass panes cover most of the mouth without closing it")
	var solid_wall := _measure(_flat_wall(), plane, finish, false)
	_check(solid_wall.counts[0] == 0 and solid_wall.counts[4] == 0 and solid_wall.front == 0.0,
		faction + ": a painted flat cross-section cannot deliver the layer coverage")
	var tile := _tile_score(finish, false)
	if faction == "meridian":
		var grid := _tile_score(finish, true)
		_check(grid > 0.002 and tile < grid * 0.20, "the run 3 Meridian tile fails with the same geometry and palette")
		print("DEATH_INTERIORS run3_grid_edge=%.6f live_edge=%.6f" % [grid, tile])
	_check(tile < 0.001, faction + ": no repeated perpendicular step on a single material at one depth")
	print("DEATH_INTERIORS %s hits=%s depths=%s rgb_var=%.7f flat_var=%.7f front=%.2f"
		% [faction, open.counts, open.nearest, open.variance, flat.variance, open.front])


func _layer(c: Color) -> int:
	if is_equal_approx(c.r, DEATH.CAP_DECK.r): return 0
	if is_equal_approx(c.r, DEATH.CAP_RIB.r): return 1
	if is_equal_approx(c.r, DEATH.CAP_MACHINERY.r): return 3
	if is_equal_approx(c.r, DEATH.CAP_CORE.r): return 4
	if is_equal_approx(c.r, DEATH.CAP_WALL.r): return 2 if c.b >= 0.87 else 5
	return -1


func _flat_wall() -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var a := Vector3(0.3, -2, -3)
	var b := Vector3(0.3, 2, -3)
	var c := Vector3(0.3, 2, 3)
	var d := Vector3(0.3, -2, 3)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([a, b, c, a, c, d])
	var colours := PackedColorArray()
	colours.resize(6)
	colours.fill(Color(DEATH.CAP_WALL.r, 0.0, 0.9))
	arr[Mesh.ARRAY_COLOR] = colours
	return arr


# Sample what rays actually reach rather than counting triangles hidden behind a backing slab.
func _measure(arr: Array, plane: Vector4, finish: Dictionary, flat: bool) -> Dictionary:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var paint: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var faces: Array[PackedVector3Array] = []
	for i in 6: faces.append(PackedVector3Array())
	for i in range(0, verts.size(), 3):
		var layer := _layer(paint[i])
		if layer >= 0: faces[layer].append_array(verts.slice(i, i + 3))
	var surfaces: Array[TriangleMesh] = []
	for group in faces:
		var mesh := TriangleMesh.new()
		surfaces.append(mesh if not group.is_empty() and mesh.create_from_faces(group) else null)
	var counts := [0, 0, 0, 0, 0, 0]
	var nearest := [INF, INF, INF, INF, INF, INF]
	var total := 0
	var sum := Vector3.ZERO
	var energy := 0.0
	var cut: Basis = finish.cut
	for v in 35:
		for u in 49:
			var start := Vector3(-1.0, lerpf(-1.92, 1.92, v / 34.0), lerpf(-2.92, 2.92, u / 48.0))
			var end := start + Vector3.RIGHT * 4.0
			var hit := Vector3(INF, start.y, start.z)
			var first := -1
			for i in surfaces.size():
				if surfaces[i] == null: continue
				var result := surfaces[i].intersect_segment(start, end)
				if not result.is_empty() and (result.position as Vector3).x < hit.x:
					hit = result.position
					first = i
			if first < 0: continue
			counts[first] += 1
			var measured := plane.dot(Vector4(hit.x, hit.y, hit.z, 1.0))
			nearest[first] = minf(nearest[first], measured)
			var depth := lerpf(float([0.32, 0.55, 0.90, 0.72, 0.65, 0.60][first]), clampf(measured, 0.0, 1.0), 0.26)
			# Variance is shift-invariant. Subtract the control colour before summing,
			# so its exactly zero variance isn't lost to float cancellation.
			var pigment := cut.z if flat else _colour_model(hit * (7.0 / float(finish.scale)), depth, first, finish)
			var c := pigment - cut.z
			total += 1
			sum += c
			energy += c.length_squared()
	var mean := sum / maxi(total, 1)
	var variance := maxf(0.0, energy / maxi(total, 1) - mean.length_squared())
	var front := float(total - counts[2] - counts[5]) / maxi(total - counts[5], 1)
	return {"counts": counts, "nearest": nearest, "variance": variance, "front": front}


# CPU reference for the shared pigment, without the renderer's highlights, fire, or reflections.
func _colour_model(p: Vector3, depth: float, layer: int, finish: Dictionary) -> Vector3:
	var rooms: Basis = finish.roles
	var cut: Basis = finish.cut
	var hw: Basis = finish.hardware
	var mottle := 0.5 + 0.5 * sin(p.dot(Vector3(0.47, 0.83, 0.62)) + depth * 1.7) * sin(p.dot(Vector3(-0.91, 0.38, 0.54)))
	var stock: Vector3 = [rooms.y, rooms.z, hw.z, hw.x, hw.y, hw.z][layer]
	var tint := (0.08 + 0.26 * mottle) * (1.0 - smoothstep(0.10, 0.75, depth))
	var occ := lerpf(1.0, 0.43, depth)
	var out := stock.lerp(cut.z, tint) * (0.88 + 0.20 * mottle) * lerpf(0.45, 1.0, occ)
	if layer == 2 or layer == 5: out *= 0.34
	var avg := (out.x + out.y + out.z) / 3.0
	return out * minf(1.0, float(finish.max_rgb) / maxf(avg, 0.00001))


# Sweep through the edges of multiple tiles on each axis, at fixed depth and material.
# The control freezes the run 3 Meridian pitch and shader; use the same palette and sampling for both.
func _tile_score(finish: Dictionary, control: bool) -> float:
	var pitch := Vector2(4.5, 4.1)
	var strength := Vector2.ZERO
	for axis in 2:
		for line in range(-8, 9):
			for offset in [-0.35, 0.27, 0.44]:
				var a := Vector2.ZERO
				a[axis] = (line + 0.08) / pitch[axis]
				a[1 - axis] = float(offset) / pitch[1 - axis]
				var b := a
				b[axis] += 0.10 / pitch[axis]
				var p := Vector3(0, a.x, a.y)
				var q := Vector3(0, b.x, b.y)
				var c := _run3_grid(p, finish) if control else _colour_model(p, 0.42, 0, finish)
				var d := _run3_grid(q, finish) if control else _colour_model(q, 0.42, 0, finish)
				strength[axis] += c.distance_to(d)
	return minf(strength.x, strength.y) / 51.0


func _run3_grid(p: Vector3, finish: Dictionary) -> Vector3:
	var depth := 0.42
	var rooms: Basis = finish.roles
	var cut: Basis = finish.cut
	var deck := _run3_line(p.y * 4.5, 0.12)
	var frame := _run3_line(p.z * 4.1, 0.10)
	var band := sin(p.dot(Vector3(1.7, 2.9, 3.4)) + depth * 5.3)
	var mottle := 0.5 + 0.5 * band * sin(p.dot(Vector3(3.1, -2.1, 0.7)))
	var occ := lerpf(0.98, 0.40, depth) * lerpf(0.52, 1.0, maxf(deck, frame))
	var pigment := rooms.y.lerp(cut.x, maxf(deck * 0.38, frame * 0.55) * (0.36 + 0.64 * mottle))
	pigment = pigment.lerp(cut.z, (1.0 - smoothstep(0.20, 0.82, depth)) * (0.12 + 0.53 * mottle))
	return pigment * (0.72 + 0.40 * mottle) * lerpf(0.46, 1.0, occ)


func _run3_line(at: float, width: float) -> float:
	return 1.0 - smoothstep(width, width + 0.005, absf(fposmod(at + 0.5, 1.0) - 0.5))


# Issue 2966 polish pass (Dec 10 Ryan showcase feedback):
# 1. Dark forged-iron Sunward open-bay interior shading (no 2.07x LOOK.hull lift, break-edge char, low shadow fill).
# 2. Detached bite/chip fragments carry zero floating room boxes or wall slivers; main pieces clip protrusions,
#    cull tiny floating orphan shards, keep lamp lenses, and fracture/bend break-plane edges strictly inward.
# 3. Sunward mid-hull breach rim uses finer tessellation, progressive heavy curl, 3-strip hammered bevel lip,
#    and tip-scorched curled plate underside, with zero regression on Meridian (hegemony) modular breaches.
func _sunward_polish_2966() -> void:
	# 1. LOOK.hull preserves Sunward open-bay interior authored linear albedo and avoids full exterior rim glare.
	var in_mat := ORMMaterial3D.new()
	in_mat.resource_name = "V16_37_inside_3"
	in_mat.albedo_color = Color(0.088, 0.078, 0.070).linear_to_srgb()
	in_mat.set_meta("fx_authored_interior", true)
	in_mat.set_meta("fx_open_bay_trim", true)
	var looked_in := RENDER_LOOK.hull(in_mat, "sunward", true) as BaseMaterial3D
	_check(looked_in != null
		and looked_in.albedo_color.srgb_to_linear().is_equal_approx(in_mat.albedo_color.srgb_to_linear())
		and bool(looked_in.get_meta("look_rim_soft", false))
		and not looked_in.rim_enabled and looked_in.metallic_specular <= 0.35,
		"Sunward open-bay interior keeps authored dark albedo without double lift or full exterior rim")
	# Exterior Sunward authored hull still receives its normal V2 read lift unchanged.
	var ext_mat := ORMMaterial3D.new()
	ext_mat.resource_name = "V16_37_hull"
	ext_mat.albedo_color = Color(0.5, 0.5, 0.5).linear_to_srgb()
	ext_mat.set_meta("extras", {"authored_look": 1, "rim_soft": 1})
	var looked_ext := RENDER_LOOK.hull(ext_mat, "sunward", true) as BaseMaterial3D
	_check(looked_ext != null and looked_ext.albedo_color.srgb_to_linear().r > 0.65,
		"Sunward exterior authored hull keeps its Run 3B V2 read response unchanged")
	_check(SH.INTERIOR.contains("WRECK_SHADOW_FILL = 0.22")
		and SH.INTERIOR.contains("tear_char =")
		and SH.INTERIOR.contains("warm_bounce =")
		and SH.INTERIOR.contains("warm_cavity =")
		and SH.INTERIOR.contains("rib_boost =")
		and SH.INTERIOR.contains("lamp_hdr > 1.5")
		and SH.INTERIOR.contains("vec3 in_dn = fwidth(NORMAL);"),
		"Sunward interior shader applies break-edge charring, forged-iron specular AA, metallic rib contrast, and readable warm cavity fill")
	var sw_in_tbl: Dictionary = RUPTURE.interior_of("sunward")
	var sw_roles: Dictionary = sw_in_tbl.get("roles", {})
	var sw_mach: Array = sw_roles.get("machinery", [1.0, 1.0, 1.0])
	var sw_wall: Array = sw_roles.get("wall", [1.0, 1.0, 1.0])
	var sw_frame: Array = sw_roles.get("frame", [0.0, 0.0, 0.0])
	var sw_mach_mean: float = (float(sw_mach[0]) + float(sw_mach[1]) + float(sw_mach[2])) / 3.0
	var sw_wall_mean: float = (float(sw_wall[0]) + float(sw_wall[1]) + float(sw_wall[2])) / 3.0
	var sw_frame_mean: float = (float(sw_frame[0]) + float(sw_frame[1]) + float(sw_frame[2])) / 3.0
	var sw_wound: Dictionary = BREACH.wound_of("sunward")
	var sw_soot: float = float(sw_wound.get("wreck_soot", 1.0))
	_check(sw_mach_mean >= 0.025 and sw_mach_mean <= 0.045
		and sw_frame_mean > sw_wall_mean and sw_soot <= 0.55,
		"Sunward roles stay dark forged iron with readable frame/wall contrast and non-crushed wreck_soot (mach=%.4f frame=%.4f wall=%.4f soot=%.2f)" % [
			sw_mach_mean, sw_frame_mean, sw_wall_mean, sw_soot])

	# 2. Sunward open-bay cut keeps fragments interior-free, clips protruding slivers, culls floating orphan shards,
	# preserves lamp lenses, and bends break-plane interior edges strictly inward.
	var hull_box := BoxMesh.new()
	hull_box.size = Vector3(12.0, 2.4, 3.0)
	hull_box.subdivide_width = 12
	hull_box.subdivide_height = 4
	hull_box.subdivide_depth = 4
	var room_box := BoxMesh.new()
	room_box.size = Vector3(10.0, 1.4, 2.0)
	room_box.subdivide_width = 16
	room_box.subdivide_height = 4
	room_box.subdivide_depth = 4
	# Add a protruding horizontal sliver outside the hull + a tiny floating orphan shard to the room mesh.
	var r_arr := room_box.get_mesh_arrays()
	var rv: PackedVector3Array = (r_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var rn: PackedVector3Array = (r_arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
	var ruv: PackedVector2Array = (r_arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
	var ri: PackedInt32Array = (r_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).duplicate()
	var base_idx := rv.size()
	# Protruding horizontal blade sticking far past hull Z = 1.5 (at Z = 2.5..3.2).
	rv.append_array(PackedVector3Array([Vector3(-2.0, 0.0, 2.5), Vector3(-1.5, 0.0, 2.5), Vector3(-1.5, 0.0, 3.2)]))
	rn.append_array(PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP]))
	ruv.append_array(PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE]))
	ri.append_array(PackedInt32Array([base_idx, base_idx + 1, base_idx + 2]))
	# Tiny floating orphan wall sliver inside hull AABB but detached (2 tris, ~0.0005 area).
	var o_idx := rv.size()
	rv.append_array(PackedVector3Array([Vector3(-3.0, 0.9, 0.0), Vector3(-2.96, 0.9, 0.0), Vector3(-2.96, 0.9, 0.02)]))
	rn.append_array(PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP]))
	ruv.append_array(PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE]))
	ri.append_array(PackedInt32Array([o_idx, o_idx + 1, o_idx + 2]))
	r_arr[Mesh.ARRAY_VERTEX] = rv
	r_arr[Mesh.ARRAY_NORMAL] = rn
	r_arr[Mesh.ARRAY_TEX_UV] = ruv
	r_arr[Mesh.ARRAY_INDEX] = ri

	# Small lamp lens inside the room (marked fixture_lens so orphan culling preserves glowing accents).
	var lens_box := BoxMesh.new()
	lens_box.size = Vector3(0.08, 0.04, 0.04)
	var l_arr := lens_box.get_mesh_arrays()
	var lv: PackedVector3Array = l_arr[Mesh.ARRAY_VERTEX]
	for k in lv.size():
		lv[k] += Vector3(-2.0, 0.65, 0.0)
	l_arr[Mesh.ARRAY_VERTEX] = lv

	var plan := {
		"L": 12.0, "authored": true, "n_main": 2, "n_frag": 3, "scorch": [],
		"breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.BACK, "zk": 0.0, "k": 0.0,
			"waves": [[Vector3(0.0, 3.0, 0.0), 0.0, 0.04]]}],
		"bite": {"c": Vector3(0.5, 0.0, -1.5), "out": Vector3(0.0, 0.0, -1.0), "rx": 1.6, "ry": 1.8,
			"drill": 1.4, "waves": [], "subs": PackedVector3Array([Vector3(0.2, 0.2, -1.3), Vector3(0.8, -0.2, -1.3)]),
			"first": 2},
		"chips": {"band": 0.9, "per": 1, "reach": 1.4, "seeds": PackedVector3Array([Vector3(0.0, 1.0, 0.8)]), "first": 4},
	}
	var job := {
		"seeds": PackedVector3Array([Vector3(-3.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0)]),
		"plan": plan, "authored": true, "faction": "sunward", "L": 12.0, "wreck_skin": 0.16,
		"cap_kind": DEATH.CAP_METAL, "organic": false, "ragged": true, "warp": [],
		"surfs": [
			{"arrays": hull_box.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": ext_mat, "interior": false, "skin": true, "fmt": 0},
			{"arrays": r_arr, "xf": Transform3D.IDENTITY, "mat": in_mat, "interior": true, "skin": false, "fmt": 0},
			{"arrays": l_arr, "xf": Transform3D.IDENTITY, "mat": in_mat, "interior": true, "skin": false, "fixture_lens": true, "fmt": 0},
		],
	}
	var pieces := DEATH._cut(job, null)
	var frag_in_tris := 0
	var main_in_tris := 0
	var lens_tris := 0
	var max_z_in := -INF
	var saw_orphan := false
	for pi in pieces.size():
		var pc: Dictionary = pieces[pi]
		for sd: Dictionary in pc["surfs"]:
			if not bool(sd.get("interior", false)): continue
			var idx_a: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
			var vs_a: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			if bool(pc.get("frag", false)):
				frag_in_tris += idx_a.size() / 3
			else:
				main_in_tris += idx_a.size() / 3
				if bool(sd.get("fixture_lens", false)):
					lens_tris += idx_a.size() / 3
				for v: Vector3 in vs_a:
					max_z_in = maxf(max_z_in, absf(v.z))
					if v.distance_to(Vector3(-3.0, 0.9, 0.0)) < 0.01:
						saw_orphan = true
	_check(frag_in_tris == 0, "Sunward detached bite and chip fragments carry zero floating room boxes or wall shards (%d)" % frag_in_tris)
	_check(main_in_tris > 0 and lens_tris > 0, "main pieces keep modeled bays and fixture lenses (main=%d lens=%d)" % [main_in_tris, lens_tris])
	_check(max_z_in <= 1.56, "protruding exterior interior slivers are clipped inside the hull envelope (max_z=%.3f)" % max_z_in)
	_check(not saw_orphan, "tiny detached floating interior sliver shard is culled")
	var near_pt := Vector3(-0.08, 0.5, 0.8)
	var bend_box := AABB(Vector3(-6.0, -1.2, -1.5), Vector3(6.2, 2.4, 3.0))
	var bend_slices := {"nbins": 1, "x0": -6.0, "inv_dx": 0.1, "cnt": PackedInt32Array([1]),
		"ylo": PackedFloat32Array([-1.2]), "yhi": PackedFloat32Array([1.2]),
		"zlo": PackedFloat32Array([-1.5]), "zhi": PackedFloat32Array([1.5])}
	var bent := DEATH._open_bay_bend_vertex(plan, near_pt, bend_box, bend_slices, null, 12.0)
	_check(bent.x < near_pt.x - 0.05 and absf(bent.z) <= absf(near_pt.z),
		"break-plane interior edge fractures and steps strictly inward (%.3f -> %.3f)" % [near_pt.x, bent.x])
	# Bent break-plane deck strips keep non-flipped orientation and unstretched repeating trim UVs.
	var deck_arr := []
	deck_arr.resize(Mesh.ARRAY_MAX)
	deck_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.08, 0.4, -0.6), Vector3(-0.08, 0.4, 0.6),
		Vector3(-0.75, 0.4, 0.6), Vector3(-0.75, 0.4, -0.6)])
	deck_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	deck_arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([
		Vector2(-0.08, -0.6), Vector2(-0.08, 0.6), Vector2(-0.75, 0.6), Vector2(-0.75, -0.6)])
	deck_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var bent_deck := DEATH._open_bay_compact_surface(deck_arr, PackedInt32Array([0, 1, 2, 0, 2, 3]),
		plan, bend_box, bend_slices, null, 12.0, true, true)
	var bd_v: PackedVector3Array = bent_deck[Mesh.ARRAY_VERTEX]
	_check(bd_v[0].x < -0.13 and bd_v[1].x < -0.13 and _bad_cut_uv(bent_deck, 1024.0, 900.0) == 0,
		"bent break-plane interior deck steps inward while keeping repeating trim UVs unstretched")

	# Artoo regression on PR 3604: a shell piece whose ONLY interior surface(s) have every triangle rejected
	# outside the hull/slice envelope (nw == 0) must still drop those interior surfaces and recompute pc["n"].
	var shell_only_hull := BoxMesh.new()
	shell_only_hull.size = Vector3(12.0, 2.4, 3.0)
	shell_only_hull.subdivide_width = 8
	shell_only_hull.subdivide_height = 2
	shell_only_hull.subdivide_depth = 2
	var shell_arr := shell_only_hull.get_mesh_arrays()
	var hull_verts: int = (shell_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var strip_arr := []
	strip_arr.resize(Mesh.ARRAY_MAX)
	strip_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-2.5, 0.0, 2.6), Vector3(-1.5, 0.0, 2.6), Vector3(-1.5, 0.0, 3.3),
		Vector3(1.5, 0.0, 2.6), Vector3(2.5, 0.0, 2.6), Vector3(2.5, 0.0, 3.3)])
	strip_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([
		Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	strip_arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([
		Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE])
	strip_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 3, 4, 5])
	var direct_pc := {
		"surfs": [
			{"arrays": shell_arr, "mat": ext_mat, "interior": false, "skin": true, "fmt": 0},
			{"arrays": strip_arr, "mat": in_mat, "interior": true, "skin": false, "fmt": 0},
		],
		"n": hull_verts + 6,
		"pts": PackedVector3Array([Vector3.ZERO, Vector3(-2.0, 0.0, 3.0)]),
		"L": 12.0, "authored": true, "faction": "sunward", "frag": false,
	}
	DEATH._polish_open_bay_piece(direct_pc, plan, null, null)
	var direct_in_surfs := 0
	for sd: Dictionary in direct_pc["surfs"]:
		if bool(sd.get("interior", false)):
			direct_in_surfs += 1
	var direct_pts_ok := true
	for p: Vector3 in (direct_pc["pts"] as PackedVector3Array):
		if absf(p.z) > 1.55:
			direct_pts_ok = false
	_check((direct_pc["surfs"] as Array).size() == 1 and direct_in_surfs == 0 and int(direct_pc["n"]) == hull_verts and direct_pts_ok,
		"direct _polish_open_bay_piece removes all-rejected interior surface and recomputes n=%d (got surfs=%d in=%d n=%d)" % [
			hull_verts, (direct_pc["surfs"] as Array).size(), direct_in_surfs, int(direct_pc["n"])])
	var strip_job := {
		"seeds": PackedVector3Array([Vector3(-3.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0)]),
		"plan": plan, "authored": true, "faction": "sunward", "L": 12.0, "wreck_skin": 0.16,
		"cap_kind": DEATH.CAP_METAL, "organic": false, "ragged": true, "warp": [],
		"surfs": [
			{"arrays": hull_box.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": ext_mat, "interior": false, "skin": true, "fmt": 0},
			{"arrays": strip_arr, "xf": Transform3D.IDENTITY, "mat": in_mat, "interior": true, "skin": false, "fmt": 0},
		],
	}
	var strip_pieces := DEATH._cut(strip_job, null)
	var strip_in_surfs := 0
	var strip_in_tris := 0
	var strip_n_ok := true
	for spc: Dictionary in strip_pieces:
		var expected_n := 0
		for sd: Dictionary in spc["surfs"]:
			expected_n += (sd["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			if bool(sd.get("interior", false)):
				strip_in_surfs += 1
				strip_in_tris += (sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		if int(spc["n"]) != expected_n:
			strip_n_ok = false
	_check(strip_pieces.size() >= 2 and strip_in_surfs == 0 and strip_in_tris == 0 and strip_n_ok,
		"cut pipeline removes shell-only all-rejected interior strip completely (in_surfs=%d in_tris=%d n_ok=%s)" % [
			strip_in_surfs, strip_in_tris, str(strip_n_ok)])

	# Artoo blocking regression on PR 3604: two adjacent interior surfaces with different materials sharing seam
	# vertices A and B near a planar x = 0 break must solve bend and fold-relaxation on one shared welded table
	# so both copies of A and B stay strictly coincident with zero flipped or collapsed triangles.
	var seam_a := Vector3(-0.08, 0.4, -0.65)
	var seam_b := Vector3(-0.73, 0.4, 0.62)
	var seam_c1 := Vector3(-0.405, 0.4, -0.013)
	var seam_c2 := Vector3(-0.9, 0.4, -0.65)
	var seam_mat_b := ORMMaterial3D.new()
	seam_mat_b.resource_name = "V16_37_inside_4"
	var seam_s1 := []
	seam_s1.resize(Mesh.ARRAY_MAX)
	seam_s1[Mesh.ARRAY_VERTEX] = PackedVector3Array([seam_a, seam_b, seam_c1])
	seam_s1[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	seam_s1[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(seam_a.x, seam_a.z), Vector2(seam_b.x, seam_b.z), Vector2(seam_c1.x, seam_c1.z)])
	seam_s1[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var seam_s2 := []
	seam_s2.resize(Mesh.ARRAY_MAX)
	seam_s2[Mesh.ARRAY_VERTEX] = PackedVector3Array([seam_b, seam_a, seam_c2])
	seam_s2[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	seam_s2[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(seam_b.x, seam_b.z), Vector2(seam_a.x, seam_a.z), Vector2(seam_c2.x, seam_c2.z)])
	seam_s2[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var seam_plan := {
		"L": 12.0, "authored": true, "n_main": 2, "n_frag": 0, "scorch": [],
		"breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.BACK, "zk": 0.0, "k": 0.0, "waves": []}],
		"bite": {}, "chips": {},
	}
	var seam_pc := {
		"surfs": [
			{"arrays": shell_arr, "mat": ext_mat, "interior": false, "skin": true, "fmt": 0},
			{"arrays": seam_s1, "mat": in_mat, "interior": true, "skin": false, "fmt": 0},
			{"arrays": seam_s2, "mat": seam_mat_b, "interior": true, "skin": false, "fmt": 0},
		],
		"n": hull_verts + 6,
		"pts": PackedVector3Array([Vector3.ZERO]),
		"L": 12.0, "authored": true, "faction": "sunward", "frag": false,
	}
	var seam_slices := DEATH._open_bay_hull_slices(seam_pc, null)
	var raw_bent_a := DEATH._open_bay_bend_vertex(seam_plan, seam_a, seam_slices["box"], seam_slices, null, 12.0)
	_check(raw_bent_a.distance_to(seam_a) > 0.05,
		"two-material seam repro raw bend moves A significantly (dist=%.4f)" % raw_bent_a.distance_to(seam_a))
	DEATH._polish_open_bay_piece(seam_pc, seam_plan, null, null)
	var seam_surfs: Array = seam_pc["surfs"]
	_check(seam_surfs.size() == 3, "two-material seam repro retains both interior surfaces (%d)" % seam_surfs.size())
	if seam_surfs.size() == 3:
		var out_s1: Array = (seam_surfs[1] as Dictionary)["arrays"]
		var out_s2: Array = (seam_surfs[2] as Dictionary)["arrays"]
		var v1: PackedVector3Array = out_s1[Mesh.ARRAY_VERTEX]
		var i1: PackedInt32Array = out_s1[Mesh.ARRAY_INDEX]
		var v2: PackedVector3Array = out_s2[Mesh.ARRAY_VERTEX]
		var i2: PackedInt32Array = out_s2[Mesh.ARRAY_INDEX]
		_check(i1.size() == 3 and i2.size() == 3, "both two-material seam triangles survive (%d, %d)" % [i1.size(), i2.size()])
		if i1.size() == 3 and i2.size() == 3:
			var a1: Vector3 = v1[i1[0]]
			var b1: Vector3 = v1[i1[1]]
			var c1_out: Vector3 = v1[i1[2]]
			var b2: Vector3 = v2[i2[0]]
			var a2: Vector3 = v2[i2[1]]
			var c2_out: Vector3 = v2[i2[2]]
			var gap_a: float = a1.distance_to(a2)
			var gap_b: float = b1.distance_to(b2)
			_check(gap_a < 1e-6 and gap_b < 1e-6,
				"two-material seam vertices stay coincident across materials (gap_a=%.7f gap_b=%.7f)" % [gap_a, gap_b])
			_check(a2.distance_to(raw_bent_a) > 0.05,
				"adjacent surface inherits fold relaxation instead of splitting at full bend (diff=%.4f)" % a2.distance_to(raw_bent_a))
			var n1_0: Vector3 = (seam_b - seam_a).cross(seam_c1 - seam_a)
			var n1_1: Vector3 = (b1 - a1).cross(c1_out - a1)
			var n2_0: Vector3 = (seam_a - seam_b).cross(seam_c2 - seam_b)
			var n2_1: Vector3 = (a2 - b2).cross(c2_out - b2)
			var ok1: bool = n1_1.length_squared() >= n1_0.length_squared() * 0.09 and n1_0.dot(n1_1) >= sqrt(n1_0.length_squared() * n1_1.length_squared()) * 0.86
			var ok2: bool = n2_1.length_squared() >= n2_0.length_squared() * 0.09 and n2_0.dot(n2_1) >= sqrt(n2_0.length_squared() * n2_1.length_squared()) * 0.86
			_check(ok1 and ok2, "two-material seam triangles keep valid non-flipped non-collapsed orientation")

	# 3. Sunward mid-hull breach rim polish + zero regression on Meridian modular breaches.
	var slab := HULL.new()
	var sb := BoxMesh.new()
	sb.size = Vector3(14.5, 3.0, 4.0)
	var smi := MeshInstance3D.new()
	smi.mesh = sb
	var sroot := Node3D.new()
	sroot.add_child(smi)
	root.add_child(sroot)
	slab.analyse(sroot, [smi], 11)
	var sw_hole := BREACH.place_hole(slab, Vector3(0.0, 1.5, 0.0), Vector3.UP, 0.55, 7.0, "sunward")
	var hg_hole := BREACH.place_hole(slab, Vector3(0.0, 1.5, 0.0), Vector3.UP, 0.55, 7.0, "meridian")
	_check(sw_hole.has_cut() and sw_hole.tess <= sw_hole.R * 0.15 and sw_hole.th >= 0.12 and sw_hole.w >= sw_hole.R * 0.54,
		"Sunward breach rim uses fine tessellation (%.3f) and heavy forged plate thickness (%.3f)" % [sw_hole.tess, sw_hole.th])
	# Issue 4134: the Directorate's flat square is gone; its broken bay has an outline table and short peeled lips.
	_check(hg_hole.has_cut() and hg_hole.panes.size() > BREACH.Ent.PANE and hg_hole.bend > 0.3 and hg_hole.w < hg_hole.R * 0.3
		and is_equal_approx(hg_hole.buckle, 0.02),
		"Meridian modular breach is a stepped bay with short peeled lips on flat plating")
	var peel_near := BREACH.peel_at(sw_hole.c + sw_hole.t1 * (sw_hole.R * 1.05), [sw_hole])
	var peel_hinge := BREACH.peel_at(sw_hole.c + sw_hole.t1 * (sw_hole.R * 1.48), [sw_hole])
	_check(peel_near.dot(sw_hole.n) > peel_hinge.dot(sw_hole.n) and peel_near.length() > 0.02,
		"Sunward breach curl rises progressively from hinge to sheared lip")
	var b_arr := sb.get_mesh_arrays()
	var b_out := BREACH.compute({"surfs": [{"arrays": b_arr, "xf": Transform3D.IDENTITY, "aabb": sb.get_aabb(), "mid": 0, "n": 1, "fmt": 0, "mat": ext_mat, "interior": false}],
		"ents": [sw_hole], "q": 0.002, "cell": 1.0, "hull": slab, "mesh_on_worker": false})
	var b_pt: BREACH.Part = b_out["parts"][0]
	var lip_shades := {}
	var skin_min := 1.0
	var skin_max := 0.0
	for k in b_pt.col.size():
		var col: Color = b_pt.col[k]
		if col.r > 0.95:
			lip_shades[roundi(col.g * 10.0)] = true
		elif col.r > 0.2 and col.r < 0.3:
			skin_min = minf(skin_min, col.g)
			skin_max = maxf(skin_max, col.g)
	_check(lip_shades.size() >= 2 and skin_max > skin_min + 0.15,
		"Sunward breach emits 3-strip forged bevel lip shades (%d bands) and tip-to-hinge scorch gradient (%.2f..%.2f)" % [lip_shades.size(), skin_min, skin_max])
	_check(SH.HOLE.contains("float tip_scorch =") and SH.HOLE.contains("part > 0.95 ? 0.78 : 0.55")
		and HULL._damage_code("shader_type spatial;\nvoid fragment() {\n\tALBEDO = vec3(1.0);\n}\n", false, false).contains("fx_bend_hinge"),
		"Sunward breach shaders shade charred tear tips with bent-metal hinge sheen while keeping the matte lip floor")

	# PR 3604 regression (Codex sol): on the authored slab at a 0.00001 position weld, adjacent Sunward 3-strip
	# bevel rims must share welded (hi, lo) endpoints across every shared rim corner so all interior bevel seams
	# and vertical joints have incidence 2 with zero open non-boundary cracks, while non-Sunward factions stay
	# untouched.
	slab.authored = true
	var sw_auth_out := BREACH.compute({"surfs": [{"arrays": b_arr, "xf": Transform3D.IDENTITY, "aabb": sb.get_aabb(),
		"mid": 0, "n": 1, "fmt": 0, "mat": ext_mat, "interior": false, "authored": true}],
		"ents": [sw_hole], "q": 0.002, "cell": 1.0, "hull": slab, "mesh_on_worker": false})
	var sw_stats := _rim_edge_incidence(sw_auth_out, 0.00001)
	var sw_rim_edges: int = int(sw_stats["lip_tris"]) / 6
	_check(int(sw_stats["lip_tris"]) > 0 and int(sw_stats["lip_tris"]) % 6 == 0
		and int(sw_stats["degen"]) == 0 and int(sw_stats["non_finite"]) == 0,
		"Sunward authored slab rim emits valid non-degenerate 3-strip quads (tris=%d degen=%d non_finite=%d)" % [
			int(sw_stats["lip_tris"]), int(sw_stats["degen"]), int(sw_stats["non_finite"])])
	_check(int(sw_stats["open_non_boundary"]) == 0
		and int(sw_stats["open_bevel"]) == 0
		and int(sw_stats["odd_inner_verts"]) == 0
		and int(sw_stats["bad_winding"]) == 0
		and int(sw_stats["over_inc"]) == 0
		and int(sw_stats["over_inc_join"]) == 0
		and int(sw_stats["skin_over_inc"]) == 0
		and int(sw_stats["bad_signed_edge"]) == 0
		and int(sw_stats["bad_skin_join_winding"]) == 0
		and int(sw_stats["skin_bad_internal"]) == 0
		and int(sw_stats["open_outer"]) == sw_rim_edges
		and int(sw_stats["open_inner"]) == sw_rim_edges
		and int(sw_stats["inc_two"]) == sw_rim_edges * 8,
		"Sunward authored slab rim welds every shared bevel corner at 0.00001 with exact 2-face opposite joins (open_nb=%d open_bevel=%d odd_in=%d bad_w=%d over_inc=%d over_join=%d skin_over=%d bad_signed=%d bad_join=%d skin_int=%d outer=%d/%d inner=%d/%d inc2=%d/%d)" % [
			int(sw_stats["open_non_boundary"]), int(sw_stats["open_bevel"]), int(sw_stats["odd_inner_verts"]),
			int(sw_stats["bad_winding"]), int(sw_stats["over_inc"]), int(sw_stats["over_inc_join"]),
			int(sw_stats["skin_over_inc"]), int(sw_stats["bad_signed_edge"]),
			int(sw_stats["bad_skin_join_winding"]), int(sw_stats["skin_bad_internal"]),
			int(sw_stats["open_outer"]), sw_rim_edges, int(sw_stats["open_inner"]), sw_rim_edges,
			int(sw_stats["inc_two"]), sw_rim_edges * 8])
	print("DEATH_INTERIORS sunward_rim_weld lip_tris=%d rim_edges=%d open_total=%d open_outer=%d open_inner=%d open_non_boundary=%d open_bevel=%d over_inc=%d over_join=%d inc2=%d bad_signed=%d bad_skin_join=%d skin_int=%d" % [
		int(sw_stats["lip_tris"]), sw_rim_edges, int(sw_stats["open_total"]),
		int(sw_stats["open_outer"]), int(sw_stats["open_inner"]),
		int(sw_stats["open_non_boundary"]), int(sw_stats["open_bevel"]),
		int(sw_stats["over_inc"]), int(sw_stats["over_inc_join"]), int(sw_stats["inc_two"]),
		int(sw_stats["bad_signed_edge"]), int(sw_stats["bad_skin_join_winding"]),
		int(sw_stats["skin_bad_internal"])])

	# PR 3604 negative control (Codex sol Run 5): duplicate one kept outer triangle bordering the flat slab rim
	# so its rim-to-hull join has 3 faces (n=3) and verify _rim_edge_incidence catches the over-incidence cleanly.
	var sw_hull_arr: Array = sw_auth_out["surfs"][0]
	var sw_hv: PackedVector3Array = sw_hull_arr[Mesh.ARRAY_VERTEX]
	var sw_hi: PackedInt32Array = sw_hull_arr[Mesh.ARRAY_INDEX]
	var sw_lip_outer_set: Dictionary = sw_stats["open_outer_keys"]
	var dup_tri_base := -1
	var dup_tri_edge := 0
	for ti: int in range(0, sw_hi.size(), 3):
		var a0: int = sw_hi[ti]
		var a1: int = sw_hi[ti + 1]
		var a2: int = sw_hi[ti + 2]
		if a0 == a1 or a1 == a2 or a2 == a0:
			continue
		var ks := [_rim_vkey(sw_hv[a0], 0.00001), _rim_vkey(sw_hv[a1], 0.00001), _rim_vkey(sw_hv[a2], 0.00001)]
		for e3: int in 3:
			var u: Vector3i = ks[e3]
			var v: Vector3i = ks[(e3 + 1) % 3]
			var ek: Array = [u, v] if u < v else [v, u]
			if sw_lip_outer_set.has(ek):
				dup_tri_base = ti
				dup_tri_edge = e3
				break
		if dup_tri_base >= 0:
			break
	_check(dup_tri_base >= 0, "negative control located a kept outer hull triangle on the flat slab rim")
	if dup_tri_base >= 0:
		var dup_arr := sw_hull_arr.duplicate()
		var dup_hi := sw_hi.duplicate()
		dup_hi.append(sw_hi[dup_tri_base])
		dup_hi.append(sw_hi[dup_tri_base + 1])
		dup_hi.append(sw_hi[dup_tri_base + 2])
		dup_arr[Mesh.ARRAY_INDEX] = dup_hi
		var dup_out := {"parts": sw_auth_out["parts"], "surfs": [dup_arr]}
		var dup_stats := _rim_edge_incidence(dup_out, 0.00001)
		_check(int(dup_stats["over_inc_join"]) >= 1 and int(dup_stats["bad_outer_join_winding"]) >= 1,
			"negative control catches 3-face duplicated rim-to-hull join (over_join=%d bad_outer_join=%d)" % [
				int(dup_stats["over_inc_join"]), int(dup_stats["bad_outer_join_winding"])])

		# PR 3604 negative control (Codex sol Run 7): 1 lip + 1 exact outer-hull face + 1 second outer-hull face
		# shifted 0.0000002 units across a 0.00001 quantization boundary must still be caught as over_inc_join >= 1.
		var p_ref: Vector3 = sw_hv[sw_hi[dup_tri_base + dup_tri_edge]]
		var target_x: float = (floorf(p_ref.x / 0.00001) + 0.49) * 0.00001
		var align_shift := Vector3(target_x - p_ref.x, 0.0, 0.0)
		var drift_step := Vector3(0.0000002, 0.0, 0.0)
		var aligned_ref: Vector3 = p_ref + align_shift
		var aligned_p0: Vector3 = sw_hv[sw_hi[dup_tri_base]] + align_shift
		var aligned_p1: Vector3 = sw_hv[sw_hi[dup_tri_base + 1]] + align_shift
		var aligned_p2: Vector3 = sw_hv[sw_hi[dup_tri_base + 2]] + align_shift
		_check(_rim_vkey(aligned_ref, 0.00001) != _rim_vkey(aligned_ref + drift_step, 0.00001),
			"negative control 0.0000002 outer-hull drift genuinely crosses a 0.00001 quantization boundary")
		var drift_hv := PackedVector3Array()
		drift_hv.resize(sw_hv.size() + 3)
		for vi: int in sw_hv.size():
			drift_hv[vi] = sw_hv[vi] + align_shift
		var base_vi: int = sw_hv.size()
		drift_hv[base_vi] = aligned_p0 + drift_step
		drift_hv[base_vi + 1] = aligned_p1 + drift_step
		drift_hv[base_vi + 2] = aligned_p2 + drift_step
		var drift_hi := sw_hi.duplicate()
		drift_hi.append(base_vi)
		drift_hi.append(base_vi + 1)
		drift_hi.append(base_vi + 2)
		var drift_arr := sw_hull_arr.duplicate()
		drift_arr[Mesh.ARRAY_VERTEX] = drift_hv
		drift_arr[Mesh.ARRAY_INDEX] = drift_hi
		var sw_pt_src: BREACH.Part = sw_auth_out["parts"][0]
		var drift_pt := BREACH.Part.new()
		drift_pt.pos = PackedVector3Array()
		drift_pt.pos.resize(sw_pt_src.pos.size())
		for pi_d: int in sw_pt_src.pos.size():
			drift_pt.pos[pi_d] = sw_pt_src.pos[pi_d] + align_shift
		drift_pt.nrm = sw_pt_src.nrm.duplicate()
		drift_pt.col = sw_pt_src.col.duplicate()
		var drift_out := {"parts": [drift_pt], "surfs": [drift_arr]}
		var drift_stats := _rim_edge_incidence(drift_out, 0.00001, [{"xf": Transform3D.IDENTITY}])
		var drift_stats_no_xf := _rim_edge_incidence(drift_out, 0.00001)
		_check(int(drift_stats["over_inc_join"]) >= 1 and int(drift_stats["bad_outer_join_winding"]) >= 1
			and int(drift_stats_no_xf["over_inc_join"]) >= 1 and int(drift_stats_no_xf["bad_outer_join_winding"]) >= 1,
			"negative control catches 3-face exact+drifted (0.0000002) rim-to-hull join (xf over=%d bad=%d no_xf over=%d bad=%d)" % [
				int(drift_stats["over_inc_join"]), int(drift_stats["bad_outer_join_winding"]),
				int(drift_stats_no_xf["over_inc_join"]), int(drift_stats_no_xf["bad_outer_join_winding"])])

	# PR 3604 negative control (Codex sol Run 7): 1 lip + 1 exact PART_SKIN face + 1 second PART_SKIN face
	# shifted 0.0000002 units across a 0.00001 quantization boundary must also be caught as over_inc_join >= 1.
	var sw_lip_inner_set: Dictionary = sw_stats["open_inner_keys"]
	var sw_pt_skin_src: BREACH.Part = sw_auth_out["parts"][0]
	var dup_skin_base := -1
	var dup_skin_edge := 0
	for st_i: int in range(0, sw_pt_skin_src.pos.size(), 3):
		var sc0: Color = sw_pt_skin_src.col[st_i]
		if not (sc0.r > 0.2 and sc0.r < 0.3):
			continue
		var sks := [
			_rim_vkey(sw_pt_skin_src.pos[st_i], 0.00001),
			_rim_vkey(sw_pt_skin_src.pos[st_i + 1], 0.00001),
			_rim_vkey(sw_pt_skin_src.pos[st_i + 2], 0.00001),
		]
		for e3: int in 3:
			var u: Vector3i = sks[e3]
			var v: Vector3i = sks[(e3 + 1) % 3]
			var ek: Array = [u, v] if u < v else [v, u]
			if sw_lip_inner_set.has(ek):
				dup_skin_base = st_i
				dup_skin_edge = e3
				break
		if dup_skin_base >= 0:
			break
	_check(dup_skin_base >= 0, "negative control located a PART_SKIN triangle on the flat slab inner rim")
	if dup_skin_base >= 0:
		var sp_ref: Vector3 = sw_pt_skin_src.pos[dup_skin_base + dup_skin_edge]
		var starget_x: float = (floorf(sp_ref.x / 0.00001) + 0.49) * 0.00001
		var salign_shift := Vector3(starget_x - sp_ref.x, 0.0, 0.0)
		var sdrift_step := Vector3(0.0000002, 0.0, 0.0)
		var saligned_ref: Vector3 = sp_ref + salign_shift
		_check(_rim_vkey(saligned_ref, 0.00001) != _rim_vkey(saligned_ref + sdrift_step, 0.00001),
			"negative control 0.0000002 PART_SKIN drift genuinely crosses a 0.00001 quantization boundary")
		var sdrift_hv := PackedVector3Array()
		sdrift_hv.resize(sw_hv.size())
		for vi: int in sw_hv.size():
			sdrift_hv[vi] = sw_hv[vi] + salign_shift
		var sdrift_arr := sw_hull_arr.duplicate()
		sdrift_arr[Mesh.ARRAY_VERTEX] = sdrift_hv
		var sdrift_pt := BREACH.Part.new()
		sdrift_pt.pos = PackedVector3Array()
		sdrift_pt.pos.resize(sw_pt_skin_src.pos.size() + 3)
		for pi_s: int in sw_pt_skin_src.pos.size():
			sdrift_pt.pos[pi_s] = sw_pt_skin_src.pos[pi_s] + salign_shift
		var sbase: int = sw_pt_skin_src.pos.size()
		sdrift_pt.nrm = sw_pt_skin_src.nrm.duplicate()
		sdrift_pt.col = sw_pt_skin_src.col.duplicate()
		for k3: int in 3:
			sdrift_pt.pos[sbase + k3] = sw_pt_skin_src.pos[dup_skin_base + k3] + salign_shift + sdrift_step
			sdrift_pt.nrm.append(sw_pt_skin_src.nrm[dup_skin_base + k3])
			sdrift_pt.col.append(sw_pt_skin_src.col[dup_skin_base + k3])
		var sdrift_stats := _rim_edge_incidence({"parts": [sdrift_pt], "surfs": [sdrift_arr]}, 0.00001)
		_check(int(sdrift_stats["over_inc_join"]) >= 1 and int(sdrift_stats["bad_inner_join_winding"]) >= 1,
			"negative control catches 3-face exact+drifted (0.0000002) rim-to-skin join (over_join=%d bad_inner_join=%d)" % [
				int(sdrift_stats["over_inc_join"]), int(sdrift_stats["bad_inner_join_winding"])])

	# PR 3604 negative control (Codex sol Run 6): append 1 PART_SKIN triangle onto a clean internal 2-lip edge
	# of the flat slab (total_faces == 3: 2 lip + 1 skin) and verify _rim_edge_incidence catches over_inc_join >= 1.
	var sw_inc2_pts: Array = sw_stats["sample_inc2_pts"]
	_check(sw_inc2_pts.size() == 2, "negative control located an internal 2-lip edge on the flat slab")
	if sw_inc2_pts.size() == 2:
		var sw_pt0: BREACH.Part = sw_auth_out["parts"][0]
		var mix_pt := BREACH.Part.new()
		mix_pt.pos = sw_pt0.pos.duplicate()
		mix_pt.nrm = sw_pt0.nrm.duplicate()
		mix_pt.col = sw_pt0.col.duplicate()
		var ma: Vector3 = sw_inc2_pts[0]
		var mb: Vector3 = sw_inc2_pts[1]
		var mc: Vector3 = (ma + mb) * 0.5 + Vector3(0.0, 0.05, 0.05)
		mix_pt.pos.append(ma)
		mix_pt.pos.append(mb)
		mix_pt.pos.append(mc)
		mix_pt.nrm.append(Vector3.DOWN)
		mix_pt.nrm.append(Vector3.DOWN)
		mix_pt.nrm.append(Vector3.DOWN)
		var scol := Color(BREACH.PART_SKIN, 0.5, 0.0, 1.0)
		mix_pt.col.append(scol)
		mix_pt.col.append(scol)
		mix_pt.col.append(scol)
		var mix_stats := _rim_edge_incidence({"parts": [mix_pt], "surfs": sw_auth_out["surfs"]}, 0.00001)
		_check(int(mix_stats["over_inc_join"]) >= 1,
			"negative control catches 3-face mixed (2-lip + 1-skin) edge (over_join=%d)" % int(mix_stats["over_inc_join"]))

	# PR 3604 negative control (Codex sol Run 8): a lone nondegenerate lip triangle with a 0.0000002-long edge
	# (both straddling a 0.00001 rounding boundary and inside one rounding cell) must report 3 open edges and
	# inc_two == 0 (never self-closing or matching one stored half-edge in both directions).
	var lone_a := Vector3(0.0000049, 0.0, 0.0)
	var lone_b := Vector3(0.0000051, 0.0, 0.0)
	var lone_c := Vector3(0.0000050, 0.0, 10.0)
	_check(_rim_vkey(lone_a, 0.00001) != _rim_vkey(lone_b, 0.00001) and lone_a.distance_to(lone_b) <= 0.00001,
		"lone-triangle negative control short edge is sub-weld with distinct rounded keys")
	var lone_pt := BREACH.Part.new()
	var lcol := Color(BREACH.PART_LIP, 0.25, 0.0, 1.0)
	lone_pt.pos = PackedVector3Array([lone_a, lone_b, lone_c])
	lone_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	lone_pt.col = PackedColorArray([lcol, lcol, lcol])
	var lone_stats := _rim_edge_incidence({"parts": [lone_pt], "surfs": []}, 0.00001)
	_check(int(lone_stats["lip_tris"]) == 1
		and int(lone_stats["degen"]) == 0
		and int(lone_stats["bad_winding"]) == 0
		and int(lone_stats["open_total"]) == 3
		and int(lone_stats["inc_two"]) == 0
		and int(lone_stats["over_inc"]) == 0,
		"negative control lone nondegenerate lip triangle with 0.0000002 edge reports 3 open edges and 0 inc_two (open=%d inc2=%d degen=%d bad_w=%d over=%d)" % [
			int(lone_stats["open_total"]), int(lone_stats["inc_two"]), int(lone_stats["degen"]),
			int(lone_stats["bad_winding"]), int(lone_stats["over_inc"])])
	var lone_same_pt := BREACH.Part.new()
	lone_same_pt.pos = PackedVector3Array([Vector3(0.0, 0.0, 0.0), Vector3(0.0000002, 0.0, 0.0), Vector3(0.0, 0.0, 10.0)])
	lone_same_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	lone_same_pt.col = PackedColorArray([lcol, lcol, lcol])
	var lone_same_stats := _rim_edge_incidence({"parts": [lone_same_pt], "surfs": []}, 0.00001)
	_check(int(lone_same_stats["lip_tris"]) == 1
		and int(lone_same_stats["degen"]) == 0
		and int(lone_same_stats["open_total"]) == 3
		and int(lone_same_stats["inc_two"]) == 0
		and int(lone_same_stats["over_inc"]) == 0,
		"negative control lone nondegenerate lip triangle with same-cell 0.0000002 edge reports 3 open edges and 0 inc_two (open=%d inc2=%d degen=%d over=%d)" % [
			int(lone_same_stats["open_total"]), int(lone_same_stats["inc_two"]),
			int(lone_same_stats["degen"]), int(lone_same_stats["over_inc"])])

	# PR 3604 positive control (Codex sol Run 8): two opposite lip faces shifted 0.0000002 across a 0.00001
	# rounding boundary share ONE welded seam (inc_two == 1) and 4 outer boundary edges (open_total == 4).
	var sh_drift := Vector3(0.0000002, 0.0, 0.0)
	var sh_a := Vector3(0.0000049, 0.0, 0.0)
	var sh_b := Vector3(0.0000049, 0.0, 1.0)
	var sh_c := Vector3(0.0000049 - 1.0, 0.0, 0.5)
	var sh_d := Vector3(0.0000049 + 1.0, 0.0, 0.5)
	_check(_rim_vkey(sh_a, 0.00001) != _rim_vkey(sh_a + sh_drift, 0.00001)
		and _rim_vkey(sh_b, 0.00001) != _rim_vkey(sh_b + sh_drift, 0.00001),
		"shifted-seam positive control 0.0000002 shift crosses a 0.00001 rounding boundary on both seam endpoints")
	var sh_pt := BREACH.Part.new()
	sh_pt.pos = PackedVector3Array([sh_a, sh_b, sh_c, sh_b + sh_drift, sh_a + sh_drift, sh_d])
	sh_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	sh_pt.col = PackedColorArray([lcol, lcol, lcol, lcol, lcol, lcol])
	var sh_stats := _rim_edge_incidence({"parts": [sh_pt], "surfs": []}, 0.00001)
	_check(int(sh_stats["lip_tris"]) == 2
		and int(sh_stats["degen"]) == 0
		and int(sh_stats["bad_winding"]) == 0
		and int(sh_stats["inc_two"]) == 1
		and int(sh_stats["open_total"]) == 4
		and int(sh_stats["bad_signed_edge"]) == 0
		and int(sh_stats["over_inc"]) == 0
		and int(sh_stats["over_inc_join"]) == 0,
		"positive control two opposite lip faces shifted 0.0000002 across rounding boundary count 1 welded seam and 4 open edges (inc2=%d open=%d bad_signed=%d over=%d over_join=%d degen=%d bad_w=%d)" % [
			int(sh_stats["inc_two"]), int(sh_stats["open_total"]), int(sh_stats["bad_signed_edge"]),
			int(sh_stats["over_inc"]), int(sh_stats["over_inc_join"]), int(sh_stats["degen"]),
			int(sh_stats["bad_winding"])])

	# PR 3604 positive control (Codex sol Run 9): [A, B, C] joined along exact A-C by [A, C, (-1, 0, 5)] with
	# A=(0,0,0), B=(0.0000002,0,0), C=(0,0,10) must never let a 2nd-hop pull B-C into the same seam and must
	# deterministically pair exact A-C across all triangle and vertex orders (inc2=1, open=4, over=0, bad_signed=0).
	var jn_a := Vector3(0.0, 0.0, 0.0)
	var jn_b := Vector3(0.0000002, 0.0, 0.0)
	var jn_c := Vector3(0.0, 0.0, 10.0)
	var jn_d := Vector3(-1.0, 0.0, 5.0)
	var jn_orders: Array = [
		PackedVector3Array([jn_a, jn_b, jn_c, jn_a, jn_c, jn_d]),
		PackedVector3Array([jn_a, jn_c, jn_d, jn_a, jn_b, jn_c]),
		PackedVector3Array([jn_b, jn_c, jn_a, jn_a, jn_c, jn_d]),
	]
	for jo_i: int in jn_orders.size():
		var jn_pt := BREACH.Part.new()
		jn_pt.pos = jn_orders[jo_i]
		jn_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
		jn_pt.col = PackedColorArray([lcol, lcol, lcol, lcol, lcol, lcol])
		var jn_stats := _rim_edge_incidence({"parts": [jn_pt], "surfs": []}, 0.00001)
		_check(int(jn_stats["lip_tris"]) == 2
			and int(jn_stats["degen"]) == 0
			and int(jn_stats["bad_winding"]) == 0
			and int(jn_stats["inc_two"]) == 1
			and int(jn_stats["open_total"]) == 4
			and int(jn_stats["over_inc"]) == 0
			and int(jn_stats["over_inc_join"]) == 0
			and int(jn_stats["bad_signed_edge"]) == 0,
			"positive control joined sliver order %d pairs exact A-C without 2nd-hop B-C pull-in (inc2=%d open=%d over=%d bad_signed=%d degen=%d bad_w=%d)" % [
				jo_i, int(jn_stats["inc_two"]), int(jn_stats["open_total"]),
				int(jn_stats["over_inc"]), int(jn_stats["bad_signed_edge"]),
				int(jn_stats["degen"]), int(jn_stats["bad_winding"])])

	# PR 3604 regression (Codex sol Run 10): equal-distance midpoint sliver [A,B,C] + [M,C,D] (M=(A+B)*0.5) must
	# break ties purely geometrically (outward normal dot, winding-independent) so all 18 cyclic rotations and
	# triangle orders yield identical inc2=1, open=4, over=0, bad_signed=0, while all 18 flipped [A,C,B] + [M,C,D]
	# permutations still catch bad_signed_edge == 1.
	var jn_m: Vector3 = (jn_a + jn_b) * 0.5
	var eq_t1_rots: Array = [
		[jn_a, jn_b, jn_c],
		[jn_b, jn_c, jn_a],
		[jn_c, jn_a, jn_b],
	]
	var eq_t2_rots: Array = [
		[jn_m, jn_c, jn_d],
		[jn_c, jn_d, jn_m],
		[jn_d, jn_m, jn_c],
	]
	var eq_ok_count := 0
	for r1_i: int in 3:
		var t1: Array = eq_t1_rots[r1_i]
		for r2_i: int in 3:
			var t2: Array = eq_t2_rots[r2_i]
			for swap_o: int in 2:
				var eq_pt := BREACH.Part.new()
				if swap_o == 0:
					eq_pt.pos = PackedVector3Array([t1[0], t1[1], t1[2], t2[0], t2[1], t2[2]])
				else:
					eq_pt.pos = PackedVector3Array([t2[0], t2[1], t2[2], t1[0], t1[1], t1[2]])
				eq_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
				eq_pt.col = PackedColorArray([lcol, lcol, lcol, lcol, lcol, lcol])
				var eq_stats := _rim_edge_incidence({"parts": [eq_pt], "surfs": []}, 0.00001)
				if int(eq_stats["inc_two"]) == 1 and int(eq_stats["open_total"]) == 4 and int(eq_stats["over_inc"]) == 0 and int(eq_stats["over_inc_join"]) == 0 and int(eq_stats["bad_signed_edge"]) == 0 and int(eq_stats["degen"]) == 0 and int(eq_stats["bad_winding"]) == 0:
					eq_ok_count += 1
	_check(eq_ok_count == 18,
		"equal-distance midpoint sliver [A,B,C]+[M,C,D] passes all 18 cyclic rotations and triangle orders (%d/18)" % eq_ok_count)

	var eq_flip_rots: Array = [
		[jn_a, jn_c, jn_b],
		[jn_c, jn_b, jn_a],
		[jn_b, jn_a, jn_c],
	]
	var eq_flip_caught := 0
	for r1_i: int in 3:
		var ft1: Array = eq_flip_rots[r1_i]
		for r2_i: int in 3:
			var ft2: Array = eq_t2_rots[r2_i]
			for swap_o: int in 2:
				var fp_pt := BREACH.Part.new()
				if swap_o == 0:
					fp_pt.pos = PackedVector3Array([ft1[0], ft1[1], ft1[2], ft2[0], ft2[1], ft2[2]])
					fp_pt.nrm = PackedVector3Array([Vector3.DOWN, Vector3.DOWN, Vector3.DOWN, Vector3.UP, Vector3.UP, Vector3.UP])
				else:
					fp_pt.pos = PackedVector3Array([ft2[0], ft2[1], ft2[2], ft1[0], ft1[1], ft1[2]])
					fp_pt.nrm = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.DOWN, Vector3.DOWN, Vector3.DOWN])
				fp_pt.col = PackedColorArray([lcol, lcol, lcol, lcol, lcol, lcol])
				var fp_stats := _rim_edge_incidence({"parts": [fp_pt], "surfs": []}, 0.00001)
				if int(fp_stats["inc_two"]) == 1 and int(fp_stats["open_total"]) == 4 and int(fp_stats["over_inc"]) == 0 and int(fp_stats["bad_signed_edge"]) == 1 and int(fp_stats["degen"]) == 0 and int(fp_stats["bad_winding"]) == 0:
					eq_flip_caught += 1
	_check(eq_flip_caught == 18,
		"negative control flipped midpoint sliver [A,C,B]+[M,C,D] catches bad_signed_edge=1 on all 18 rotations/orders (%d/18)" % eq_flip_caught)

	# PR 3604 regression (Codex sol Run 5): synthetic degree-6 pinch vertex with 6 directed edges at P=ZERO must
	# separate every sibling sector into distinct welded (hi, lo) slots with zero n>2 over-incident lip edges.
	var p6_ent := BREACH.Ent.new()
	p6_ent.R = 1.0
	p6_ent.th = 0.125
	p6_ent.v2 = 0
	var p6_pt := BREACH.Part.new()
	var p6_edges: Array[Dictionary] = []
	for p6_i: int in [-3, -2, -1, 1, 2, 3]:
		var remote := Vector3((2.0 / 11.0) * (float(p6_i) * PI - 1.7 * sin(0.3)), 0.0, 0.00003 * float(p6_i * p6_i))
		var ea: Vector3 = remote if p6_i < 0 else Vector3.ZERO
		var eb: Vector3 = Vector3.ZERO if p6_i < 0 else remote
		var mid := (ea + eb) * 0.5
		p6_edges.append({
			"own": 0, "a": ea, "b": eb, "na": Vector3.UP, "nb": Vector3.UP,
			"kc": mid + Vector3(0.0, 0.0, 0.1),
		})
	BREACH._emit_sunward_rim(p6_edges, [p6_ent], [p6_pt])
	var p6_stats := _rim_edge_incidence({"parts": [p6_pt], "surfs": []}, 0.00001)
	_check(int(p6_stats["lip_tris"]) == 36
		and int(p6_stats["over_inc"]) == 0
		and int(p6_stats["inc_two"]) == 39
		and int(p6_stats["bad_signed_edge"]) == 0
		and int(p6_stats["bad_winding"]) == 0
		and int(p6_stats["degen"]) == 0
		and int(p6_stats["non_finite"]) == 0,
		"Sunward degree-6 pinch separates all 3 sibling sectors cleanly with zero over-incidence (tris=%d over_inc=%d inc2=%d bad_signed=%d bad_w=%d degen=%d)" % [
			int(p6_stats["lip_tris"]), int(p6_stats["over_inc"]), int(p6_stats["inc_two"]),
			int(p6_stats["bad_signed_edge"]), int(p6_stats["bad_winding"]), int(p6_stats["degen"])])
	print("DEATH_INTERIORS sunward_deg6_pinch lip_tris=%d over_inc=%d inc2=%d bad_signed=%d bad_w=%d degen=%d" % [
		int(p6_stats["lip_tris"]), int(p6_stats["over_inc"]), int(p6_stats["inc_two"]),
		int(p6_stats["bad_signed_edge"]), int(p6_stats["bad_winding"]), int(p6_stats["degen"])])

	# PR 3604 regression (Codex sol Run 6): pre-occupy all 24 tangent-plane search slots (rings 1..6 x 4 cardinal
	# directions at 4*0.00001) around a degree-4 pinch at Vector3.ZERO so separation must walk past ring 6 with
	# zero over-incident lip edges.
	var pc_pt := BREACH.Part.new()
	var pc_edges: Array[Dictionary] = []
	var pc_zero_mid_x: float = (1.0 / 11.0) * (4.0 * PI - 1.7 * sin(0.3))
	var pc_dirs: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]
	for ring_i: int in range(1, 7):
		var rad: float = float(ring_i) * 4.0 * 0.00001
		for d_vec: Vector3 in pc_dirs:
			var ba: Vector3 = d_vec * rad
			var bb := Vector3(2.0 * pc_zero_mid_x - ba.x, 0.0, ba.z)
			var bmid := (ba + bb) * 0.5
			pc_edges.append({
				"own": 0, "a": ba, "b": bb, "na": Vector3.UP, "nb": Vector3.UP,
				"kc": bmid + Vector3(0.0, 0.0, 0.1),
			})
	for pc_i: int in [-2, -1, 1, 2]:
		var premote := Vector3((2.0 / 11.0) * (float(pc_i) * PI - 1.7 * sin(0.3)), 0.0, 0.0)
		var pa: Vector3 = premote if pc_i < 0 else Vector3.ZERO
		var pb: Vector3 = Vector3.ZERO if pc_i < 0 else premote
		var pmid := (pa + pb) * 0.5
		pc_edges.append({
			"own": 0, "a": pa, "b": pb, "na": Vector3.UP, "nb": Vector3.UP,
			"kc": pmid + Vector3(0.0, 0.0, 0.1),
		})
	BREACH._emit_sunward_rim(pc_edges, [p6_ent], [pc_pt])
	var pc_stats := _rim_edge_incidence({"parts": [pc_pt], "surfs": []}, 0.00001)
	_check(int(pc_stats["lip_tris"]) == 28 * 6
		and int(pc_stats["over_inc"]) == 0
		and int(pc_stats["over_inc_join"]) == 0
		and int(pc_stats["inc_two"]) == 146
		and int(pc_stats["bad_signed_edge"]) == 0
		and int(pc_stats["bad_winding"]) == 0
		and int(pc_stats["degen"]) == 0
		and int(pc_stats["non_finite"]) == 0,
		"Sunward 24-occupied-slot crowded pinch walks past ring 6 with zero over-incidence (tris=%d over_inc=%d over_join=%d inc2=%d bad_signed=%d bad_w=%d degen=%d)" % [
			int(pc_stats["lip_tris"]), int(pc_stats["over_inc"]), int(pc_stats["over_inc_join"]),
			int(pc_stats["inc_two"]), int(pc_stats["bad_signed_edge"]),
			int(pc_stats["bad_winding"]), int(pc_stats["degen"])])
	print("DEATH_INTERIORS sunward_crowded_pinch lip_tris=%d over_inc=%d over_join=%d inc2=%d bad_signed=%d bad_w=%d degen=%d" % [
		int(pc_stats["lip_tris"]), int(pc_stats["over_inc"]), int(pc_stats["over_inc_join"]),
		int(pc_stats["inc_two"]), int(pc_stats["bad_signed_edge"]),
		int(pc_stats["bad_winding"]), int(pc_stats["degen"])])

	var crease_hole := BREACH.place_hole(slab, Vector3(0.0, 1.5, 1.8), Vector3(0.0, 0.8, 0.6).normalized(), 0.55, 7.0, "sunward")
	var crease_out := BREACH.compute({"surfs": [{"arrays": b_arr, "xf": Transform3D.IDENTITY, "aabb": sb.get_aabb(),
		"mid": 0, "n": 1, "fmt": 0, "mat": ext_mat, "interior": false, "authored": true}],
		"ents": [crease_hole], "q": 0.002, "cell": 1.0, "hull": slab, "mesh_on_worker": false})
	var crease_stats := _rim_edge_incidence(crease_out, 0.00001)
	var crease_rim_edges: int = int(crease_stats["open_outer"])
	var crease_miters: int = int(crease_stats["lip_tris"]) - crease_rim_edges * 6
	_check(crease_miters > 0
		and int(crease_stats["open_outer"]) == crease_rim_edges
		and int(crease_stats["open_inner"]) == crease_rim_edges
		and int(crease_stats["open_non_boundary"]) == crease_miters
		and int(crease_stats["open_miter_base"]) == crease_miters
		and int(crease_stats["open_bevel"]) == 0
		and int(crease_stats["open_non_skin_inner"]) == 0
		and int(crease_stats["odd_inner_verts"]) == 0
		and int(crease_stats["bad_winding"]) == 0
		and int(crease_stats["over_inc"]) == 0
		and int(crease_stats["over_inc_join"]) == 0
		and int(crease_stats["skin_over_inc"]) == 0
		and int(crease_stats["bad_signed_edge"]) == 0
		and int(crease_stats["bad_skin_join_winding"]) == 0
		and int(crease_stats["skin_bad_internal"]) == 0
		and int(crease_stats["miter_repaired_ok"]) == crease_miters * 2
		and int(crease_stats["degen"]) == 0
		and int(crease_stats["non_finite"]) == 0,
		"Sunward crease-crossing breach closes every bevel and inner-skin join with exact 2-face opposite winding (tris=%d rim=%d miters=%d miter_ok=%d/%d miter_base=%d/%d open_bevel=%d open_nb=%d non_skin=%d odd_in=%d bad_w=%d over_inc=%d over_join=%d skin_over=%d bad_signed=%d bad_join=%d skin_int=%d inner=%d/%d degen=%d)" % [
			int(crease_stats["lip_tris"]), crease_rim_edges, crease_miters,
			int(crease_stats["miter_repaired_ok"]), crease_miters * 2,
			int(crease_stats["open_miter_base"]), crease_miters,
			int(crease_stats["open_bevel"]), int(crease_stats["open_non_boundary"]),
			int(crease_stats["open_non_skin_inner"]), int(crease_stats["odd_inner_verts"]),
			int(crease_stats["bad_winding"]), int(crease_stats["over_inc"]),
			int(crease_stats["over_inc_join"]), int(crease_stats["skin_over_inc"]),
			int(crease_stats["bad_signed_edge"]), int(crease_stats["bad_skin_join_winding"]),
			int(crease_stats["skin_bad_internal"]), int(crease_stats["open_inner"]), crease_rim_edges,
			int(crease_stats["degen"])])
	print("DEATH_INTERIORS sunward_crease_weld lip_tris=%d rim_edges=%d miters=%d miter_ok=%d open_total=%d open_outer=%d open_inner=%d open_non_boundary=%d open_miter_base=%d open_bevel=%d odd_inner_verts=%d over_inc=%d over_join=%d inc2=%d bad_signed=%d bad_skin_join=%d skin_int=%d" % [
		int(crease_stats["lip_tris"]), crease_rim_edges, crease_miters, int(crease_stats["miter_repaired_ok"]),
		int(crease_stats["open_total"]), int(crease_stats["open_outer"]), int(crease_stats["open_inner"]),
		int(crease_stats["open_non_boundary"]), int(crease_stats["open_miter_base"]),
		int(crease_stats["open_bevel"]), int(crease_stats["odd_inner_verts"]),
		int(crease_stats["over_inc"]), int(crease_stats["over_inc_join"]), int(crease_stats["inc_two"]),
		int(crease_stats["bad_signed_edge"]), int(crease_stats["bad_skin_join_winding"]),
		int(crease_stats["skin_bad_internal"])])

	# PR 3604 regression (Codex sol Run 4): verify wk_cross_joint (multi-surface V2 fixture) at 0.00001 weld
	# has zero over-incident lip edges, zero bad internal signed edges, and zero same-direction skin joins.
	var wk_world := Node3D.new()
	root.add_child(wk_world)
	var wk_fx := FX.new()
	wk_world.add_child(wk_fx)
	wk_fx.manual = true
	wk_fx.setup({"quality": "high", "shake": 0.0, "reduce_flashing": false, "seed": 35502126})
	var wk_doc := GLTFDocument.new()
	var wk_state := GLTFState.new()
	var wk_raw := FileAccess.get_file_as_bytes(V2_FIXTURE)
	var wk_bytes := wk_raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var wk_err := wk_doc.append_from_buffer(wk_bytes, V2_FIXTURE.get_base_dir(), wk_state)
	var wk_scene := wk_doc.generate_scene(wk_state) as Node3D if wk_err == OK else null
	_check(wk_scene != null, "wk_cross_joint V2 fixture loads for Sunward rim join winding check")
	if wk_scene != null:
		HULL.separate_imported_rooms(wk_scene)
		var wk_holder := ROOT.hold(wk_world, wk_scene, 20.0)
		wk_fx.add_ship("wk_cross_joint_rim", wk_holder, {"faction": "sunward", "cls": "Cruiser", "size": 1.0, "cut_on_arrival": false})
		var wk_s = wk_fx.ship("wk_cross_joint_rim")
		for _wi in 2:
			wk_fx.step(1.0 / 60.0)
		var wk_j0: Dictionary = wk_s.hull.seams[0]
		var wk_p: Vector3 = wk_j0["at"]
		wk_p.z += wk_s.hull.W * 0.25
		wk_p.x = DEATH._break_x(wk_j0, wk_p.z)
		var wk_hit: Dictionary = wk_s.hull.ray(wk_p + Vector3.UP * 30.0, Vector3.DOWN)
		var wk_orig := BREACH.gather(wk_s)
		var wk_hole := BREACH.place_hole(wk_s.hull, wk_hit["p"], wk_hit["n"], wk_s.hull.L * 0.09, wk_fx.now + 1.0, "sunward")
		var wk_out := BREACH.compute({
			"surfs": wk_orig, "ents": [wk_hole], "q": wk_s.hull.L * 2e-4, "cell": wk_s.hull.L / 16.0,
			"ovl": wk_s.hull.L * 0.0006, "hull": wk_s.hull, "organic": false, "wound_kind": 0, "flat": false, "mesh_on_worker": false
		})
		var wk_stats := _rim_edge_incidence(wk_out, 0.00001, wk_orig)
		var wk_rim_edges: int = int(wk_stats["lip_tris"]) / 6
		_check(int(wk_stats["lip_tris"]) > 0
			and int(wk_stats["open_outer"]) == wk_rim_edges
			and int(wk_stats["open_inner"]) == wk_rim_edges
			and int(wk_stats["open_non_boundary"]) == 0
			and int(wk_stats["open_bevel"]) == 0
			and int(wk_stats["over_inc"]) == 0
			and int(wk_stats["over_inc_join"]) == 0
			and int(wk_stats["skin_over_inc"]) == 0
			and int(wk_stats["bad_signed_edge"]) == 0
			and int(wk_stats["bad_skin_join_winding"]) == 0
			and int(wk_stats["skin_bad_internal"]) == 0
			and int(wk_stats["bad_winding"]) == 0
			and int(wk_stats["degen"]) == 0
			and int(wk_stats["non_finite"]) == 0,
			"Sunward wk_cross_joint breach has exact 2-face opposite joins across lip, outer hull, and inner skin (tris=%d outer=%d/%d inner=%d/%d open_nb=%d open_bevel=%d over_inc=%d over_join=%d skin_over=%d inc2=%d bad_signed=%d bad_outer_join=%d bad_inner_join=%d skin_int=%d bad_w=%d degen=%d)" % [
				int(wk_stats["lip_tris"]), int(wk_stats["open_outer"]), wk_rim_edges,
				int(wk_stats["open_inner"]), wk_rim_edges, int(wk_stats["open_non_boundary"]),
				int(wk_stats["open_bevel"]), int(wk_stats["over_inc"]), int(wk_stats["over_inc_join"]),
				int(wk_stats["skin_over_inc"]), int(wk_stats["inc_two"]),
				int(wk_stats["bad_signed_edge"]), int(wk_stats["bad_outer_join_winding"]),
				int(wk_stats["bad_inner_join_winding"]), int(wk_stats["skin_bad_internal"]),
				int(wk_stats["bad_winding"]), int(wk_stats["degen"])])
		print("DEATH_INTERIORS sunward_wk_cross_joint_weld lip_tris=%d open_outer=%d open_inner=%d open_non_boundary=%d open_bevel=%d over_inc=%d over_join=%d inc2=%d bad_signed=%d bad_outer_join=%d bad_inner_join=%d bad_skin_join=%d skin_int=%d" % [
			int(wk_stats["lip_tris"]), int(wk_stats["open_outer"]), int(wk_stats["open_inner"]),
			int(wk_stats["open_non_boundary"]), int(wk_stats["open_bevel"]), int(wk_stats["over_inc"]),
			int(wk_stats["over_inc_join"]), int(wk_stats["inc_two"]), int(wk_stats["bad_signed_edge"]),
			int(wk_stats["bad_outer_join_winding"]), int(wk_stats["bad_inner_join_winding"]),
			int(wk_stats["bad_skin_join_winding"]), int(wk_stats["skin_bad_internal"])])
	wk_fx.release(true)
	root.remove_child(wk_world)
	wk_world.free()

	# Issue 4048 rebuilt the Glasswright mouth on purpose (cleaved facets, crystal splinters, snapped canes with ivory
	# cross-section rings and came collars): 128 to 572. Issue 4134 gave the Directorate, Glasswrights and Eclipse real
	# outlines (stepped bay, star crack, fissure) and the Chorus and Eclipse real bevels: 176 to 184, 572 to 868, 176 to
	# 204 and 156 to 312. The Hullbreakers keep their count: only their plate is thicker.
	var other_expected := {"meridian": 184, "hullbreakers": 192, "glasswrights": 868, "eclipse": 204, "chorus": 312}
	for fac: String in other_expected:
		var oh := BREACH.place_hole(slab, Vector3(0.0, 1.5, 0.0), Vector3.UP, 0.55, 7.0, fac)
		var o_out := BREACH.compute({"surfs": [{"arrays": b_arr, "xf": Transform3D.IDENTITY, "aabb": sb.get_aabb(),
			"mid": 0, "n": 1, "fmt": 0, "mat": ext_mat, "interior": false, "authored": true}],
			"ents": [oh], "q": 0.002, "cell": 1.0, "hull": slab, "mesh_on_worker": false})
		var o_stats := _rim_edge_incidence(o_out, 0.00001)
		_check(oh.v2 != 0 and int(o_stats["lip_tris"]) == int(other_expected[fac]),
			"non-Sunward faction %s keeps its own ruled breach rim geometry (v2=%d lip_tris=%d expected=%d)" % [
				fac, oh.v2, int(o_stats["lip_tris"]), int(other_expected[fac])])
	root.remove_child(sroot)
	sroot.free()
	_sunward_jagged_open_bay_and_vigil_2966_r2()


# Issue 2966 r2 regression (Ryan Dec 11 visual notes):
# 1. Jagged uneven dorsal tear profile & asymmetric torn armor overhangs on Sunward peel splits (non-Sunward untouched).
# 2. Violently blasted internal structure: blown-out upper deck craters, snapped upper rib gaps, and non-uniform girder
#    displacement strictly inside hull bounds while lower sub-decks stay intact underneath.
# 3. Vigil-class open-bay interior mesh density and readable interior lighting/emissive separation (HDR lamp lenses vs
#    restrained non-HDR machinery conduit strips inside R420's 0.25 cap).
func _sunward_jagged_open_bay_and_vigil_2966_r2() -> void:
	# Build a deterministic labelled hull with a flat horizontal dorsal peel seam at y = 0.65 (span x in [-4, 4]):
	# seg 0 = main hull (y <= 0.65), seg 1 = dorsal roof cap (y >= 0.65, x in [-4, 4]).
	var peel_y: float = 0.65
	var L_ship: float = 14.0
	var skin_ext := ORMMaterial3D.new()
	skin_ext.resource_name = "V17_test_hull"
	var in_deck_mat := ORMMaterial3D.new()
	in_deck_mat.resource_name = "V17_test_deck"
	in_deck_mat.set_meta("interior_role", "deck")
	var in_rib_mat := ORMMaterial3D.new()
	in_rib_mat.resource_name = "V17_test_frame"
	in_rib_mat.set_meta("interior_role", "frame")

	# Base hull box (14 x 1.75 x 4.0 -> y in [-1.10, 0.65]) labelled seg 0.
	var base_box := BoxMesh.new()
	base_box.size = Vector3(14.0, 1.75, 4.0)
	base_box.subdivide_width = 20
	base_box.subdivide_height = 4
	base_box.subdivide_depth = 8
	var base_arr := _label_box_arrays(base_box, Vector3(0.0, -0.225, 0.0), 0.0)

	# Dorsal roof cap box (8.0 x 0.48 x 4.0 -> x in [-4, 4], y in [0.65, 1.13]) labelled seg 1.
	var cap_box := BoxMesh.new()
	cap_box.size = Vector3(8.0, 0.48, 4.0)
	cap_box.subdivide_width = 16
	cap_box.subdivide_height = 2
	cap_box.subdivide_depth = 10
	var cap_arr := _label_box_arrays(cap_box, Vector3(0.0, 0.89, 0.0), 1.0)

	# Flat rectangular joint_face strip along y = 0.65 around the open bay perimeter.
	var jf_arr := _flat_peel_joint_strip(-4.0, 4.0, peel_y, 1.95, 16)

	# Interior upper deck (y = 0.35), lower deck (y = -0.35), and 4 parallel vertical transverse ribs inside seg 0.
	var up_deck_box := BoxMesh.new()
	up_deck_box.size = Vector3(7.6, 0.06, 3.2)
	up_deck_box.subdivide_width = 12
	up_deck_box.subdivide_height = 1
	up_deck_box.subdivide_depth = 8
	var up_deck_arr := _label_box_arrays(up_deck_box, Vector3(0.0, 0.35, 0.0), 0.0)

	var lo_deck_box := BoxMesh.new()
	lo_deck_box.size = Vector3(7.6, 0.06, 3.2)
	lo_deck_box.subdivide_width = 10
	lo_deck_box.subdivide_height = 1
	lo_deck_box.subdivide_depth = 6
	var lo_deck_arr := _label_box_arrays(lo_deck_box, Vector3(0.0, -0.35, 0.0), 0.0)

	var rib_box := BoxMesh.new()
	rib_box.size = Vector3(0.10, 1.10, 3.4)
	rib_box.subdivide_width = 1
	rib_box.subdivide_height = 6
	rib_box.subdivide_depth = 10
	var rib_surfs: Array = []
	for rx: float in [-3.0, -1.0, 1.0, 3.0]:
		rib_surfs.append(_label_box_arrays(rib_box, Vector3(rx, 0.05, 0.0), 0.0))

	var orig_up_area: float = _mesh_surface_area(up_deck_arr, Vector3.UP, 0.6)
	var orig_lo_area: float = _mesh_surface_area(lo_deck_arr, Vector3.UP, 0.6)
	var orig_rib_area: float = 0.0
	for ra: Array in rib_surfs:
		orig_rib_area += _mesh_surface_area(ra, Vector3.RIGHT, 0.6)

	var fmt_lbl: int = Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var make_peel_job := func(fac: String) -> Dictionary:
		var surfs: Array = [
			{"arrays": base_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true, "fmt": fmt_lbl},
			{"arrays": cap_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true, "fmt": fmt_lbl},
			{"arrays": up_deck_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": in_deck_mat, "interior": true, "skin": false, "fmt": fmt_lbl},
			{"arrays": lo_deck_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": in_deck_mat, "interior": true, "skin": false, "fmt": fmt_lbl},
		]
		for ra: Array in rib_surfs:
			surfs.append({"arrays": ra.duplicate(true), "xf": Transform3D.IDENTITY, "mat": in_rib_mat, "interior": true, "skin": false, "fmt": fmt_lbl})
		var plan := {
			"L": L_ship, "n_main": 2, "n_frag": 0, "scorch": [], "authored": true, "bite": {}, "chips": {},
			"breaks": [{
				"at": Vector3(0.0, peel_y, 0.0), "n": Vector3.UP, "span": [-4.0, 4.0],
				"label_joint": 0, "label_pairs": [Vector2i(0, 1)],
			}],
		}
		return {
			"faction": fac, "L": L_ship, "authored": true, "organic": false, "ragged": true, "cap_kind": DEATH.CAP_METAL,
			"surfs": surfs,
			"labels": {
				"plan": plan,
				"seeds": PackedVector3Array([Vector3(0.0, -0.2, 0.0), Vector3(0.0, 0.9, 0.0)]),
				"piece": PackedInt32Array([0, 1]),
				"groups": [[0], [1]],
				"faces": [
					{"arrays": jf_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": in_rib_mat, "interior": true, "fmt": 0,
						"whole_piece": 0, "joint_face": "joint_0_s0_s1", "joint": 0, "other_piece": 1},
					{"arrays": jf_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": in_rib_mat, "interior": true, "fmt": 0,
						"whole_piece": 1, "joint_face": "joint_0_s1_s0", "joint": 0, "other_piece": 0},
				],
				"wounds": [], "rooms": [], "scorch_r": 0.4,
			},
		}

	# Non-Sunward controls (all 5 non-Sunward factions): must keep exact bit-for-bit before/after raw vertex and index
	# parity across BOTH pieces' exterior skin, joint_face, and interior deck/rib surfaces (zero overhangs or damage).
	var exp_p0_raw: Array = [
		_compact_vi_baseline(base_arr),
		_compact_vi_baseline(up_deck_arr),
		_compact_vi_baseline(lo_deck_arr),
		_compact_vi_baseline(rib_surfs[0]),
		_compact_vi_baseline(rib_surfs[1]),
		_compact_vi_baseline(rib_surfs[2]),
		_compact_vi_baseline(rib_surfs[3]),
		_compact_vi_baseline(jf_arr),
	]
	var exp_p1_raw: Array = [
		_compact_vi_baseline(cap_arr),
		_compact_vi_baseline(jf_arr),
	]
	var jf_raw_tris: PackedByteArray = _expanded_tri_bytes(jf_arr)
	var ctrl_factions: Array[String] = ["meridian", "eclipse", "hullbreakers", "glasswrights", "chorus"]
	for fac: String in ctrl_factions:
		var ctrl_job: Dictionary = make_peel_job.call(fac)
		# Capture exact pre-damage label-split surfaces directly from _label_surface (before any Sunward post-pass).
		var lbl_ctrl: Dictionary = ctrl_job["labels"]
		var plan_ctrl: Dictionary = lbl_ctrl["plan"]
		var before_pieces: Array = DEATH._blank_pieces(ctrl_job, plan_ctrl, 2, 2)
		var all_surfs: Array = (ctrl_job["surfs"] as Array) + (lbl_ctrl["faces"] as Array)
		var before_ok := true
		for sd_in: Dictionary in all_surfs:
			if not DEATH._label_surface(ctrl_job, sd_in, before_pieces, lbl_ctrl["piece"], lbl_ctrl["seeds"], null, Callable()):
				before_ok = false
				break
		var ctrl_pieces := DEATH._split_labels(make_peel_job.call(fac), null)
		var exact_ok := before_ok and ctrl_pieces.size() == 2
		var mismatch_detail := ""
		if exact_ok:
			var p0_surfs: Array = ctrl_pieces[0]["surfs"]
			var p1_surfs: Array = ctrl_pieces[1]["surfs"]
			if p0_surfs.size() != exp_p0_raw.size() or p1_surfs.size() != exp_p1_raw.size():
				exact_ok = false
				mismatch_detail = "surf_counts=(%d,%d) want=(%d,%d)" % [p0_surfs.size(), p1_surfs.size(), exp_p0_raw.size(), exp_p1_raw.size()]
			else:
				for pi_chk: int in 2:
					var got_list: Array = p0_surfs if pi_chk == 0 else p1_surfs
					var bef_list: Array = before_pieces[pi_chk]["surfs"]
					var raw_list: Array = exp_p0_raw if pi_chk == 0 else exp_p1_raw
					if got_list.size() != bef_list.size():
						exact_ok = false
						mismatch_detail = "piece=%d len=(%d vs before %d)" % [pi_chk, got_list.size(), bef_list.size()]
						break
					for si_chk: int in got_list.size():
						var sd_got: Dictionary = got_list[si_chk]
						var got_arr: Array = sd_got["arrays"]
						var got_v: PackedVector3Array = got_arr[Mesh.ARRAY_VERTEX]
						var got_i: PackedInt32Array = got_arr[Mesh.ARRAY_INDEX]
						var bef_arr: Array = (bef_list[si_chk] as Dictionary)["arrays"]
						var bef_v: PackedVector3Array = bef_arr[Mesh.ARRAY_VERTEX]
						var bef_i: PackedInt32Array = bef_arr[Mesh.ARRAY_INDEX]
						# 1. Exact bit-for-bit raw vertex & index parity vs pre-damage label split on every surface (incl. joint_face).
						if got_v.to_byte_array() != bef_v.to_byte_array() or got_i.to_byte_array() != bef_i.to_byte_array():
							exact_ok = false
							mismatch_detail = "before_diff piece=%d surf=%d v=(%d vs %d) i=(%d vs %d)" % [
								pi_chk, si_chk, got_v.size(), bef_v.size(), got_i.size(), bef_i.size()]
							break
						# 2. Exact bit-for-bit parity vs raw pre-split input geometry: exterior + interior decks/ribs match
						#    raw vertex & index arrays directly; joint_face keeps identical raw triangle vertex bytes.
						if sd_got.has("joint_face"):
							if _expanded_tri_bytes(got_arr) != jf_raw_tris:
								exact_ok = false
								mismatch_detail = "jf_tris_diff piece=%d surf=%d" % [pi_chk, si_chk]
								break
						else:
							var raw_row: Dictionary = raw_list[si_chk]
							var raw_v: PackedVector3Array = raw_row["v"]
							var raw_i: PackedInt32Array = raw_row["i"]
							if got_v.to_byte_array() != raw_v.to_byte_array() or got_i.to_byte_array() != raw_i.to_byte_array():
								exact_ok = false
								mismatch_detail = "raw_diff piece=%d surf=%d v=(%d vs %d) i=(%d vs %d)" % [
									pi_chk, si_chk, got_v.size(), raw_v.size(), got_i.size(), raw_i.size()]
								break
					if not exact_ok:
						break
		_check(exact_ok,
			"non-Sunward peel control (%s) keeps bit-for-bit raw vertex/index parity on both pieces (%s)" % [fac, mismatch_detail])

	# Sunward peel split: must produce asymmetric jagged dorsal overhangs, undulating rim, blown-out upper deck craters,
	# snapped upper ribs, and buckled/tilted surviving interior vertices.
	var sw_pieces := DEATH._split_labels(make_peel_job.call("sunward"), null)
	var sw_pieces_2 := DEATH._split_labels(make_peel_job.call("sunward"), null)
	_check(sw_pieces.size() == 2 and sw_pieces_2.size() == 2, "Sunward peel split returns 2 pieces (%d)" % sw_pieces.size())
	if sw_pieces.size() == 2:
		var base_pc: Dictionary = sw_pieces[0]
		var cap_pc: Dictionary = sw_pieces[1]
		_check(base_pc["lip"] == sw_pieces_2[0]["lip"] and int(base_pc["n"]) == int(sw_pieces_2[0]["n"]),
			"Sunward jagged peel split is deterministic across repeated runs")
		var port_overhang := 0
		var stbd_overhang := 0
		var cap_skin_tris := 0
		var max_overhang_y := -INF
		var n_xbins := 12
		var port_bin_max_y := PackedFloat32Array(); port_bin_max_y.resize(n_xbins); port_bin_max_y.fill(peel_y)
		var stbd_bin_max_y := PackedFloat32Array(); stbd_bin_max_y.resize(n_xbins); stbd_bin_max_y.fill(peel_y)
		var port_bin_min_z := PackedFloat32Array(); port_bin_min_z.resize(n_xbins); port_bin_min_z.fill(2.0)
		var stbd_bin_max_z := PackedFloat32Array(); stbd_bin_max_z.resize(n_xbins); stbd_bin_max_z.fill(-2.0)
		var sw_jf_min_y := INF
		var sw_jf_max_y := -INF
		for sd: Dictionary in base_pc["surfs"]:
			if bool(sd.get("skin", false)):
				var vs: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
				var ix: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
				for t: int in range(0, ix.size(), 3):
					var c: Vector3 = (vs[ix[t]] + vs[ix[t + 1]] + vs[ix[t + 2]]) / 3.0
					if c.y > peel_y + 0.22 and c.x >= -4.0 and c.x <= 4.0:
						max_overhang_y = maxf(max_overhang_y, maxf(vs[ix[t]].y, maxf(vs[ix[t + 1]].y, vs[ix[t + 2]].y)))
						var bi: int = clampi(int(floor((c.x + 4.0) / 8.0 * float(n_xbins))), 0, n_xbins - 1)
						if c.z >= 0.0:
							port_overhang += 1
							port_bin_max_y[bi] = maxf(port_bin_max_y[bi], c.y)
							port_bin_min_z[bi] = minf(port_bin_min_z[bi], c.z)
						else:
							stbd_overhang += 1
							stbd_bin_max_y[bi] = maxf(stbd_bin_max_y[bi], c.y)
							stbd_bin_max_z[bi] = maxf(stbd_bin_max_z[bi], c.z)
			elif sd.has("joint_face"):
				for v: Vector3 in (sd["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array):
					sw_jf_min_y = minf(sw_jf_min_y, v.y)
					sw_jf_max_y = maxf(sw_jf_max_y, v.y)
		for sd: Dictionary in cap_pc["surfs"]:
			if bool(sd.get("skin", false)):
				cap_skin_tris += (sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		# Measure overhang asymmetry & jagged rim variation across X bins (excluding end caps).
		var asym_diff := 0.0
		var port_z_lo := INF
		var port_z_hi := -INF
		for bi: int in range(2, n_xbins - 2):
			var p_reach: float = 2.0 - port_bin_min_z[bi]
			var s_reach: float = 2.0 + stbd_bin_max_z[bi]
			asym_diff = maxf(asym_diff, absf(p_reach - s_reach))
			port_z_lo = minf(port_z_lo, p_reach)
			port_z_hi = maxf(port_z_hi, p_reach)
		var rim_h_span: float = max_overhang_y - peel_y
		var reach_var: float = port_z_hi - port_z_lo
		var jf_spread: float = sw_jf_max_y - sw_jf_min_y
		_check(port_overhang >= 12 and stbd_overhang >= 12 and cap_skin_tris >= 24
			and rim_h_span > 0.35 and max_overhang_y > 1.14
			and reach_var > 0.35 and asym_diff > 0.25 and jf_spread > 0.04 and not (base_pc["lip"] as PackedVector3Array).is_empty(),
			"Sunward peel split builds asymmetric jagged curled dorsal overhangs instead of flat roof lift (port=%d stbd=%d cap=%d h_span=%.3f max_y=%.3f reach_var=%.3f asym=%.3f jf_dy=%.3f)" % [
				port_overhang, stbd_overhang, cap_skin_tris, rim_h_span, max_overhang_y, reach_var, asym_diff, jf_spread])

		# 2. Measure interior blast damage: blown-out upper deck craters, snapped upper ribs, intact lower deck, and
		# non-uniform rib/deck displacement inside hull bounds.
		var after_up_area := 0.0
		var after_lo_area := 0.0
		var after_rib_area := 0.0
		var up_y_min := INF
		var up_y_max := -INF
		var rib_x_spread := 0.0
		var out_of_bounds := 0
		var base_hull_box := AABB(Vector3(-7.08, -1.16, -2.08), Vector3(14.16, 2.50, 4.16))
		for sd: Dictionary in base_pc["surfs"]:
			if not bool(sd.get("interior", false)) or sd.has("joint_face"):
				continue
			var arr_i: Array = sd["arrays"]
			var vs_i: PackedVector3Array = arr_i[Mesh.ARRAY_VERTEX]
			var ix_i: PackedInt32Array = arr_i[Mesh.ARRAY_INDEX]
			for v: Vector3 in vs_i:
				if not v.is_finite() or not base_hull_box.has_point(v):
					out_of_bounds += 1
			var role_i: String = str((sd["mat"] as Material).get_meta("interior_role", ""))
			if role_i == "deck":
				var cy_sum := 0.0
				for v: Vector3 in vs_i: cy_sum += v.y
				var avg_y: float = cy_sum / maxf(float(vs_i.size()), 1.0)
				if avg_y > 0.0:
					after_up_area += _mesh_surface_area(arr_i, Vector3.UP, 0.5)
					for v: Vector3 in vs_i:
						up_y_min = minf(up_y_min, v.y)
						up_y_max = maxf(up_y_max, v.y)
				else:
					after_lo_area += _mesh_surface_area(arr_i, Vector3.UP, 0.5)
			elif role_i == "frame":
				after_rib_area += _mesh_surface_area(arr_i, Vector3.RIGHT, 0.5)
				var rx_lo := INF
				var rx_hi := -INF
				for v: Vector3 in vs_i:
					rx_lo = minf(rx_lo, v.x)
					rx_hi = maxf(rx_hi, v.x)
				rib_x_spread = maxf(rib_x_spread, rx_hi - rx_lo)
		var up_ratio: float = after_up_area / maxf(orig_up_area, 1e-4)
		var lo_ratio: float = after_lo_area / maxf(orig_lo_area, 1e-4)
		var rib_ratio: float = after_rib_area / maxf(orig_rib_area, 1e-4)
		var up_y_disp: float = (up_y_max - up_y_min) - 0.06
		var rib_bend_disp: float = rib_x_spread - 0.10
		_check(up_ratio < 0.88 and up_ratio > 0.30 and lo_ratio > 0.92
			and rib_ratio < 0.90 and rib_ratio > 0.35
			and up_y_disp > 0.05 and rib_bend_disp > 0.04 and out_of_bounds == 0,
			"Sunward exposed interior blows jagged craters in upper deck, snaps upper ribs, keeps lower deck, and buckles girders inside bounds (up=%.2f lo=%.2f rib=%.2f up_dy=%.3f rib_dx=%.3f oob=%d)" % [
				up_ratio, lo_ratio, rib_ratio, up_y_disp, rib_bend_disp, out_of_bounds])
		print("DEATH_INTERIORS sunward_peel_2966_r2 port_oh=%d stbd_oh=%d rim_h=%.3f reach_var=%.3f asym=%.3f jf_dy=%.3f up_deck=%.2f lo_deck=%.2f ribs=%.2f up_dy=%.3f rib_dx=%.3f oob=%d" % [
			port_overhang, stbd_overhang, rim_h_span, reach_var, asym_diff, jf_spread,
			up_ratio, lo_ratio, rib_ratio, up_y_disp, rib_bend_disp, out_of_bounds])

	# 3. Vigil-class open-bay interior lighting/emissive separation & mesh density check.
	var em_img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	em_img.fill(Color(1.0, 0.35, 0.08))
	var em_tex := ImageTexture.create_from_image(em_img)
	var lamp_src := ORMMaterial3D.new()
	lamp_src.resource_name = "V16_37_inside_lamp"
	lamp_src.albedo_texture = em_tex
	lamp_src.emission_enabled = true
	lamp_src.emission = Color(1.0, 0.30, 0.06)
	lamp_src.emission_energy_multiplier = 0.34
	lamp_src.emission_texture = em_tex
	lamp_src.set_meta("fx_authored_interior", true)
	lamp_src.set_meta("fx_open_bay_trim", true)
	lamp_src.set_meta("interior_role", "wall")
	var mach_src := ORMMaterial3D.new()
	mach_src.resource_name = "V16_37_inside_mach"
	mach_src.albedo_texture = em_tex
	mach_src.emission_enabled = true
	mach_src.emission = Color(1.0, 0.30, 0.06)
	mach_src.emission_energy_multiplier = 0.42
	mach_src.emission_texture = em_tex
	mach_src.set_meta("fx_authored_interior", true)
	mach_src.set_meta("fx_open_bay_trim", true)
	mach_src.set_meta("interior_role", "machinery")
	var sw_wv: Dictionary = BREACH.wound_of("sunward")
	var lamp_v2 := HULL.interior_material_v2(lamp_src, Transform3D.IDENTITY, {"count": -1}, sw_wv, 14.5, 1.0)
	var mach_v2 := HULL.interior_material_v2(mach_src, Transform3D.IDENTITY, {"count": -1}, sw_wv, 14.5, 1.0)
	var lf_floor: float = float(lamp_v2.get_shader_parameter("fixture_floor"))
	var lf_hdr: float = float(lamp_v2.get_shader_parameter("lamp_hdr"))
	var mf_floor: float = float(mach_v2.get_shader_parameter("fixture_floor"))
	var mf_hdr: float = float(mach_v2.get_shader_parameter("lamp_hdr"))
	var mf_energy: float = float(mach_v2.get_shader_parameter("base_emission_energy"))
	var mf_srole: int = int(mach_v2.get_shader_parameter("section_role"))
	var mf_peak: float = mf_energy * mf_floor
	_check(bool(lamp_v2.get_shader_parameter("stock_trim")) and is_equal_approx(lf_floor, HULL.FIXTURE_FLOOR) and is_equal_approx(lf_hdr, HULL.LAMP_HDR),
		"Vigil lamp sconce keeps HDR fixture lighting on open-bay wreck (floor=%.2f hdr=%.2f)" % [lf_floor, lf_hdr])
	_check(bool(mach_v2.get_shader_parameter("stock_trim")) and mf_srole == 4 and mf_floor >= 0.25 and mf_floor <= 0.45
		and is_equal_approx(mf_hdr, 1.0) and mf_peak <= 0.25,
		"Vigil machinery conduit strips stay strictly non-HDR and <= 0.25 (srole=%d floor=%.2f hdr=%.2f peak=%.3f)" % [mf_srole, mf_floor, mf_hdr, mf_peak])
	# SH.INTERIOR ordering: wreck fill folds into soft, no EMISSION += after the output line, and the HDR lamp lens
	# branch stays separately gated by lamp_hdr > 1.5 (R555: the 0.25 soft guide is no longer a clamp).
	var idx_hdr_gate: int = SH.INTERIOR.find("if (role == 0 && fixture_floor > 0.0 && lamp_hdr > 1.5)")
	var idx_fill_bounce: int = SH.INTERIOR.find("soft += min(shadow_fill + warm_bounce, vec3(0.065)) * w_clamp;")
	var idx_fill_cavity: int = SH.INTERIOR.find("soft += min(warm_cavity, vec3(0.048)) * w_clamp * open_f;")
	var idx_reflection := SH.INTERIOR.find("soft += (fill + v2_interior_accent * bounce) * open_f;")
	var idx_emit_out: int = SH.INTERIOR.find("EMISSION = (bone || (organic && (role == 4 || fx_wreck > 0.0))) ? vec3(0.0) : soft + (hdr_core ? bem : vec3(0.0));")
	var post_emit_tail: String = SH.INTERIOR.substr(idx_emit_out) if idx_emit_out >= 0 else ""
	_check(idx_hdr_gate > 0 and idx_fill_bounce > idx_hdr_gate and idx_fill_cavity > idx_fill_bounce
		and idx_reflection > idx_fill_cavity and idx_emit_out > idx_reflection
		and not post_emit_tail.contains("EMISSION +="),
		"SH.INTERIOR adds Sunward wreck fill to soft light and keeps the HDR lamp/core strictly separate")
	print("DEATH_INTERIORS vigil_lighting_2966_r2 lamp_floor=%.2f lamp_hdr=%.2f mach_floor=%.2f mach_hdr=%.2f mach_peak=%.3f" % [
		lf_floor, lf_hdr, mf_floor, mf_hdr, mf_peak])

	# 4. Negative-control worker safety check: raw surfaces containing out-of-range indices (-1, nv + 99) and NaN vertices
	# must never crash or propagate invalid indices / non-finite vertices through any _sunward_* worker helper.
	var dirty_v := PackedVector3Array([
		Vector3(-2.5, 0.80, 1.85), Vector3(-2.0, 0.80, 1.85), Vector3(-2.25, 0.80, 1.55),
		Vector3(NAN, 0.80, 0.0), Vector3(0.0, 0.80, 0.0), Vector3(0.4, 0.80, 0.3),
		Vector3(2.0, 0.35, -1.5), Vector3(2.4, 0.35, -1.5), Vector3(2.2, 0.35, -1.2),
	])
	var dirty_n := PackedVector3Array()
	dirty_n.resize(dirty_v.size()); dirty_n.fill(Vector3.UP)
	var dirty_i := PackedInt32Array([
		0, 1, 2,         # valid overhang tri
		3, 4, 5,         # NaN vertex tri
		-1, 0, 1,        # negative index tri
		0, 1, 999,       # out-of-range index tri
		6, 7, 8,         # valid deck tri
	])
	var dirty_arr: Array = []
	dirty_arr.resize(Mesh.ARRAY_MAX)
	dirty_arr[Mesh.ARRAY_VERTEX] = dirty_v
	dirty_arr[Mesh.ARRAY_NORMAL] = dirty_n
	dirty_arr[Mesh.ARRAY_INDEX] = dirty_i
	var neg_peel := {
		"at": Vector3(0.0, peel_y, 0.0), "n_peel": Vector3.UP, "n_in": Vector3.DOWN,
		"x0": -4.0, "x1": 4.0, "half_beam": 2.0, "cap_h": 0.48, "bay_depth": 1.6,
		"joint_id": 0, "base_pi": 0, "cap_pi": 1,
	}
	var neg_plan := {"L": L_ship, "breaks": [{"at": Vector3(0.0, peel_y, 0.0), "n": Vector3.UP, "span": [-4.0, 4.0]}]}
	var neg_box := AABB(Vector3(-7.0, -1.1, -2.0), Vector3(14.0, 2.2, 4.0))
	var tr_res: Dictionary = DEATH._sunward_peel_transfer_skin(dirty_arr, neg_peel, L_ship, null)
	var tr_base_arr: Array = DEATH._sunward_compact_raw(tr_res.get("arr", dirty_arr), tr_res.get("base_idx", PackedInt32Array()))
	var tr_cap_arr: Array = DEATH._sunward_compact_raw(tr_res.get("arr", dirty_arr), tr_res.get("cap_idx", PackedInt32Array()))
	var comp_arr: Array = DEATH._sunward_compact_raw(dirty_arr, dirty_i)
	var carve_arr: Array = DEATH._sunward_carve_interior_surface(dirty_arr, neg_plan, [neg_peel], neg_box, L_ship, false, null)
	var jf_pc := {"surfs": [{"arrays": dirty_arr.duplicate(true), "joint_face": "joint_0", "joint": 0, "interior": true, "skin": false}]}
	DEATH._sunward_jagged_joint_face(jf_pc, neg_peel, L_ship)
	# Test _sunward_curl_peel_rim directly on raw dirty_arr (NOT pre-compacted) in BOTH moved > 0 and moved == 0 paths.
	var curl_dirty_moved_pc := {"surfs": [{"arrays": dirty_arr.duplicate(true), "skin": true, "interior": false}]}
	DEATH._sunward_curl_peel_rim(curl_dirty_moved_pc, neg_peel, false, L_ship, null)
	var far_peel: Dictionary = neg_peel.duplicate()
	far_peel["x0"] = 20.0
	far_peel["x1"] = 28.0
	var curl_dirty_unmoved_pc := {"surfs": [{"arrays": dirty_arr.duplicate(true), "skin": true, "interior": false}]}
	DEATH._sunward_curl_peel_rim(curl_dirty_unmoved_pc, far_peel, false, L_ship, null)
	var curl_moved_arr: Array = (curl_dirty_moved_pc["surfs"][0] as Dictionary)["arrays"]
	var curl_unmoved_arr: Array = (curl_dirty_unmoved_pc["surfs"][0] as Dictionary)["arrays"]
	var jf_out_arr: Array = (jf_pc["surfs"][0] as Dictionary)["arrays"]
	var curl_moved_v: PackedVector3Array = curl_moved_arr[Mesh.ARRAY_VERTEX]
	var curl_unmoved_v: PackedVector3Array = curl_unmoved_arr[Mesh.ARRAY_VERTEX]
	var curl_moved_delta := 0.0
	for vi_m: int in mini(curl_moved_v.size(), curl_unmoved_v.size()):
		curl_moved_delta = maxf(curl_moved_delta, curl_moved_v[vi_m].distance_to(curl_unmoved_v[vi_m]))
	var neg_ok := true
	var neg_bad := ""
	var neg_checks: Array = [
		["transfer_base", tr_base_arr],
		["transfer_cap", tr_cap_arr],
		["compact_raw", comp_arr],
		["carve_interior", carve_arr],
		["joint_face_dirty", jf_out_arr],
		["curl_rim_dirty_moved", curl_moved_arr],
		["curl_rim_dirty_unmoved", curl_unmoved_arr],
	]
	for entry: Array in neg_checks:
		var tag: String = entry[0]
		var out_a: Array = entry[1]
		var ov: PackedVector3Array = out_a[Mesh.ARRAY_VERTEX]
		var oi: PackedInt32Array = out_a[Mesh.ARRAY_INDEX]
		for v: Vector3 in ov:
			if not v.is_finite():
				neg_ok = false; neg_bad = "%s non-finite vertex" % tag; break
		for idx_v: int in oi:
			if idx_v < 0 or idx_v >= ov.size():
				neg_ok = false; neg_bad = "%s oob index %d/%d" % [tag, idx_v, ov.size()]; break
		if not neg_ok:
			break
	var comp_idx_n: int = (comp_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	var carve_idx_n: int = (carve_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	var jf_idx_n: int = (jf_out_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	var cm_idx_n: int = (curl_moved_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	var cu_idx_n: int = (curl_unmoved_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	_check(neg_ok and comp_idx_n == 6 and carve_idx_n >= 3 and jf_idx_n >= 3
		and cm_idx_n == 6 and cu_idx_n == 6 and curl_moved_v.size() == 6 and curl_unmoved_v.size() == 6
		and curl_moved_delta > 1e-4,
		"Sunward worker helpers strip out-of-range indices and NaN vertices directly from dirty outputs (ok=%s bad=%s comp=%d carve=%d jf=%d cm=%d cu=%d moved_d=%.4f)" % [
			str(neg_ok), neg_bad, comp_idx_n, carve_idx_n, jf_idx_n, cm_idx_n, cu_idx_n, curl_moved_delta])

	# 5. Regression for v2 label-split transverse breaks with no "k" / "side" / "zk" / "waves" keys
	# (both plain planar seams and raw h.seams path seams without _cut wave metadata).
	var v2_trans_plan := {
		"L": L_ship, "n_main": 2, "n_frag": 0, "scorch": [], "authored": true, "bite": {}, "chips": {},
		"breaks": [
			{"at": Vector3(0.0, 0.0, 0.0), "n": Vector3.RIGHT, "label_joint": 0, "label_pairs": [Vector2i(0, 1)]},
			{"at": Vector3(-3.0, 0.0, 0.0), "n": Vector3.RIGHT,
				"path": PackedVector2Array([Vector2(-3.1, -2.0), Vector2(-2.9, 0.0), Vector2(-3.1, 2.0)]),
				"label_joint": 1, "label_pairs": [Vector2i(0, 1)]},
		],
	}
	var sdf_plane: float = DEATH._sunward_break_blast_sdf(Vector3(0.05, 0.35, 0.4), v2_trans_plan, L_ship, false)
	var sdf_path: float = DEATH._sunward_break_blast_sdf(Vector3(-2.92, 0.35, 0.1), v2_trans_plan, L_ship, true)
	var v2_job: Dictionary = make_peel_job.call("sunward")
	(v2_job["labels"] as Dictionary)["plan"] = v2_trans_plan
	var v2_pieces: Array = DEATH._split_labels(v2_job, null)
	_check(is_finite(sdf_plane) and is_finite(sdf_path) and v2_pieces.size() == 2,
		"Sunward v2 label-split transverse breaks without 'k'/'waves' keys evaluate and split cleanly (sdf_plane=%.3f sdf_path=%.3f pieces=%d)" % [
			sdf_plane, sdf_path, v2_pieces.size()])


# Issue 2966 r3: regression tests for both Sunward open-bay interior slab bugs caught in the r2 RTX 5080 captures:
# (A) V17_37-style destruct-v2 ship with wreck_skin_ratio == 0 + solid horizontal peel joint_face (joint_3_s2_s1) +
#     solid transverse joint_face + authored rooms + inside_skin ceiling + interior_kit == 2 textured room material;
# (B) V16_37-style cut-plane split with inside_skin + dorsal bite + live pre-breach + bulkheads on BOTH split planes +
#     thrown fragment.
func _sunward_open_bay_slab_fix_2966_r3() -> void:
	var L17 := 20.0
	var peel_y := 0.62
	var skin_ext := StandardMaterial3D.new()
	skin_ext.resource_name = "V17_37_hull"
	var liner_mat := StandardMaterial3D.new()
	liner_mat.resource_name = "V17_37_inside_skin"
	liner_mat.set_meta("fx_authored_interior", true)
	liner_mat.set_meta("interior_role", "wall")
	var room_deck_mat := StandardMaterial3D.new()
	room_deck_mat.resource_name = "V17_37_inside_6"
	room_deck_mat.set_meta("fx_authored_interior", true)
	room_deck_mat.set_meta("interior_role", "deck")
	var room_rib_mat := StandardMaterial3D.new()
	room_rib_mat.resource_name = "V17_37_inside_5"
	room_rib_mat.set_meta("fx_authored_interior", true)
	room_rib_mat.set_meta("interior_role", "frame")
	var room_mach_mat := StandardMaterial3D.new()
	room_mach_mat.resource_name = "V17_37_inside_3"
	room_mach_mat.set_meta("fx_authored_interior", true)
	room_mach_mat.set_meta("interior_role", "machinery")

	# --- Scenario A: V17_37-style destruct-v2 hull with wreck_skin_ratio == 0 and solid central joint_face tarps ---
	var base_box := BoxMesh.new()
	base_box.size = Vector3(16.0, 1.72, 4.4)
	base_box.subdivide_width = 16; base_box.subdivide_height = 6; base_box.subdivide_depth = 8
	var base_arr := _label_box_arrays(base_box, Vector3(0.0, peel_y - 0.86, 0.0), 0.0)
	# Open the base hull's dorsal roof inside the peel span [-4, +4] (just like a Stage 7 destruct-v2 hull where
	# only joint_3_s2_s1 sat across the peeled roof opening).
	var b_vs: PackedVector3Array = base_arr[Mesh.ARRAY_VERTEX]
	var b_ix: PackedInt32Array = base_arr[Mesh.ARRAY_INDEX]
	var b_open := PackedInt32Array()
	for bt: int in range(0, b_ix.size(), 3):
		var bc: Vector3 = (b_vs[b_ix[bt]] + b_vs[b_ix[bt + 1]] + b_vs[b_ix[bt + 2]]) / 3.0
		if bc.y > peel_y - 0.02 and bc.x > -4.0 and bc.x < 4.0:
			continue
		b_open.append(b_ix[bt]); b_open.append(b_ix[bt + 1]); b_open.append(b_ix[bt + 2])
	base_arr[Mesh.ARRAY_INDEX] = b_open

	var cap_box := BoxMesh.new()
	cap_box.size = Vector3(8.0, 0.56, 4.4)
	cap_box.subdivide_width = 16; cap_box.subdivide_height = 4; cap_box.subdivide_depth = 10
	var cap_arr := _label_box_arrays(cap_box, Vector3(0.0, peel_y + 0.28, 0.0), 1.0)
	var c_vs: PackedVector3Array = cap_arr[Mesh.ARRAY_VERTEX]
	var c_ix: PackedInt32Array = cap_arr[Mesh.ARRAY_INDEX]
	var c_open := PackedInt32Array()
	for ct: int in range(0, c_ix.size(), 3):
		var cc: Vector3 = (c_vs[c_ix[ct]] + c_vs[c_ix[ct + 1]] + c_vs[c_ix[ct + 2]]) / 3.0
		if cc.y < peel_y + 0.02:
			continue
		c_open.append(c_ix[ct]); c_open.append(c_ix[ct + 1]); c_open.append(c_ix[ct + 2])
	cap_arr[Mesh.ARRAY_INDEX] = c_open

	# Closed inner liner ceiling inside the peel bay (y = +0.56) that must be cleared out in the open bay.
	var ceil_box := BoxMesh.new()
	ceil_box.size = Vector3(12.0, 0.04, 3.8)
	ceil_box.subdivide_width = 14; ceil_box.subdivide_depth = 8
	var ceil_arr := _label_box_arrays(ceil_box, Vector3(0.0, 0.56, 0.0), 0.0)

	# Giant coarse upper deck slab (4 tris across the bay, like V17_37_inside_6) + intact lower sub-deck + machinery + ribs.
	var up_deck_box := BoxMesh.new()
	up_deck_box.size = Vector3(7.4, 0.04, 3.0)
	var up_deck_arr := _label_box_arrays(up_deck_box, Vector3(0.0, 0.40, 0.0), 0.0)

	var lo_deck_box := BoxMesh.new()
	lo_deck_box.size = Vector3(7.6, 0.06, 3.4)
	lo_deck_box.subdivide_width = 10; lo_deck_box.subdivide_depth = 6
	var lo_deck_arr := _label_box_arrays(lo_deck_box, Vector3(0.0, -0.45, 0.0), 0.0)

	var mach_box := BoxMesh.new()
	mach_box.size = Vector3(4.6, 0.42, 1.4)
	mach_box.subdivide_width = 6; mach_box.subdivide_height = 2; mach_box.subdivide_depth = 4
	var mach_arr := _label_box_arrays(mach_box, Vector3(0.0, -0.18, 0.0), 0.0)

	var rib_box := BoxMesh.new()
	rib_box.size = Vector3(0.12, 1.05, 3.4)
	rib_box.subdivide_height = 4; rib_box.subdivide_depth = 8
	var rib_arr_a := _label_box_arrays(rib_box, Vector3(-1.8, 0.0, 0.0), 0.0)
	var rib_arr_b := _label_box_arrays(rib_box, Vector3(1.8, 0.0, 0.0), 0.0)

	# SOLID full-width horizontal peel joint_face (joint_3_s2_s1) covering the entire midship roof opening.
	var jf_peel_solid := _solid_plane_grid_xz(-4.0, 4.0, -2.2, 2.2, peel_y, 12, 10)
	# SOLID transverse joint_face (joint_1_s0_s2) covering the cross-section in front of rooms.
	var jf_trans_solid := _solid_plane_grid_yz(-4.0, -0.85, 0.55, -2.0, 2.0, 8, 10)

	var fmt_lbl: int = Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var make_v17_job := func(fac: String) -> Dictionary:
		var surfs: Array = [
			{"arrays": base_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true, "fmt": fmt_lbl},
			{"arrays": cap_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true, "fmt": fmt_lbl},
			{"arrays": ceil_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": liner_mat, "interior": true, "room_finish": true, "skin": false, "fmt": fmt_lbl},
			{"arrays": up_deck_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_deck_mat, "interior": true, "room_finish": false, "skin": false, "fmt": fmt_lbl},
			{"arrays": lo_deck_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_deck_mat, "interior": true, "room_finish": false, "skin": false, "fmt": fmt_lbl},
			{"arrays": mach_arr.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_mach_mat, "interior": true, "room_finish": false, "skin": false, "fmt": fmt_lbl},
			{"arrays": rib_arr_a.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_rib_mat, "interior": true, "room_finish": false, "skin": false, "fmt": fmt_lbl},
			{"arrays": rib_arr_b.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_rib_mat, "interior": true, "room_finish": false, "skin": false, "fmt": fmt_lbl},
		]
		var plan := {
			"L": L17, "n_main": 2, "n_frag": 0, "scorch": [], "authored": true, "bite": {}, "chips": {},
			"breaks": [
				{"at": Vector3(0.0, peel_y, 0.0), "n": Vector3.UP, "span": [-4.0, 4.0],
					"label_joint": 0, "label_pairs": [Vector2i(0, 1)]},
				{"at": Vector3(-4.0, 0.0, 0.0), "n": Vector3.RIGHT,
					"label_joint": 1, "label_pairs": [Vector2i(0, 1)]},
			],
		}
		# Deliberately omit "wreck_skin" (wreck_skin_ratio == 0.0 in V17_37.glb contract).
		return {
			"faction": fac, "L": L17, "authored": true, "organic": false, "ragged": true, "cap_kind": DEATH.CAP_METAL,
			"surfs": surfs,
			"labels": {
				"plan": plan,
				"seeds": PackedVector3Array([Vector3(0.0, -0.2, 0.0), Vector3(0.0, 0.95, 0.0)]),
				"piece": PackedInt32Array([0, 1]),
				"groups": [[0], [1]],
				"faces": [
					{"arrays": jf_peel_solid.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_rib_mat, "interior": true, "fmt": 0,
						"whole_piece": 0, "joint_face": "joint_3_s2_s1", "joint": 0, "other_piece": 1},
					{"arrays": jf_trans_solid.duplicate(true), "xf": Transform3D.IDENTITY, "mat": room_rib_mat, "interior": true, "fmt": 0,
						"whole_piece": 0, "joint_face": "joint_1_s0_s2", "joint": 1, "other_piece": 1},
				],
				"wounds": [], "rooms": [], "scorch_r": 0.4,
			},
		}

	var v17_pcs: Array = DEATH._split_labels(make_v17_job.call("sunward"), null)
	_check(v17_pcs.size() == 2, "V17-style wreck_skin_ratio==0 split returns 2 pieces (%d)" % v17_pcs.size())
	if v17_pcs.size() == 2:
		var base_pc: Dictionary = v17_pcs[0]
		var fallback_skin: float = float(base_pc.get("wreck_skin", 0.0))
		_check(fallback_skin > 0.0,
			"V17-style Sunward authored-interior ship activates open-bay wreck_skin fallback when wreck_skin_ratio==0 (skin=%.4f)" % fallback_skin)
		var peel_jf_center := 0
		var peel_jf_rim := 0
		var trans_jf_center := 0
		var trans_jf_rim := 0
		var liner_ceil_bay := 0
		var v17_lo_deck_tris := 0
		var v17_up_outer_deck_tris := 0
		var v17_perim_rib_tris := 0
		for sd: Dictionary in base_pc["surfs"]:
			var arr: Array = sd["arrays"]
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
			var n_tri: int = ix.size() / 3 if not ix.is_empty() else vs.size() / 3
			var jfn: String = String(sd.get("joint_face", ""))
			var m_role: String = String((sd["mat"] as Material).get_meta("interior_role", "")) if sd.get("mat") is Material else ""
			for t: int in n_tri:
				var a: Vector3 = vs[ix[t * 3]] if not ix.is_empty() else vs[t * 3]
				var b: Vector3 = vs[ix[t * 3 + 1]] if not ix.is_empty() else vs[t * 3 + 1]
				var c: Vector3 = vs[ix[t * 3 + 2]] if not ix.is_empty() else vs[t * 3 + 2]
				var ctr: Vector3 = (a + b + c) / 3.0
				if jfn == "joint_3_s2_s1":
					if ctr.x > -2.6 and ctr.x < 2.6 and absf(ctr.z) < 1.2:
						peel_jf_center += 1
					else:
						peel_jf_rim += 1
				elif jfn == "joint_1_s0_s2":
					if absf(ctr.y + 0.15) < 0.30 and absf(ctr.z) < 0.90:
						trans_jf_center += 1
					else:
						trans_jf_rim += 1
				elif bool(sd.get("room_finish", false)) and ctr.x > -2.6 and ctr.x < 2.6 and absf(ctr.z) < 1.2 and ctr.y > 0.45:
					liner_ceil_bay += 1
				elif bool(sd.get("interior", false)) and not bool(sd.get("room_finish", false)) and jfn == "":
					if m_role == "deck":
						if ctr.y < -0.25:
							v17_lo_deck_tris += 1
						elif ctr.y > 0.25 and (absf(ctr.z) >= 1.05 or absf(ctr.x) >= 3.0):
							v17_up_outer_deck_tris += 1
					elif m_role == "frame" and (absf(ctr.z) >= 1.15 or ctr.y < -0.10):
						v17_perim_rib_tris += 1
		_check(peel_jf_center == 0 and peel_jf_rim > 0,
			"V17-style Sunward peel joint_3_s2_s1 hollows out central tarp while keeping outer forged rim (center=%d rim=%d)" % [peel_jf_center, peel_jf_rim])
		_check(trans_jf_center == 0 and trans_jf_rim > 0,
			"V17-style Sunward transverse joint_face in front of authored rooms hollows out its central bay while keeping perimeter rim (center=%d rim=%d)" % [trans_jf_center, trans_jf_rim])
		_check(liner_ceil_bay == 0,
			"V17-style Sunward inside_skin ceiling in peel bay is cleared (ceil=%d)" % liner_ceil_bay)
		_check(v17_lo_deck_tris >= 24 and v17_up_outer_deck_tris > 0 and v17_perim_rib_tris >= 16,
			"V17-style Sunward open bay retains lower deck, outer upper deck rim, and perimeter frame ribs (lo_deck=%d up_outer=%d perim_ribs=%d)" % [
				v17_lo_deck_tris, v17_up_outer_deck_tris, v17_perim_rib_tris])

		# +Y dorsal raycast grid straight down into the peeled midship bay must hit real authored rooms, NOT joint_face or inside_skin!
		var tgs17 := _build_piece_ray_tgs(base_pc["surfs"])
		var r17_room := 0
		var r17_slag := 0
		var r17_liner := 0
		var r17_deep := 0
		for ix_r: int in 5:
			var rx: float = lerpf(-2.4, 2.4, float(ix_r) / 4.0)
			for iz_r: int in 5:
				var rz: float = lerpf(-1.0, 1.0, float(iz_r) / 4.0)
				var hit := _raycast_piece_tgs(tgs17, Vector3(rx, 5.0, rz), Vector3.DOWN)
				if not hit.is_empty():
					var k: String = String(hit["kind"])
					if k == "room":
						r17_room += 1
						if (hit["p"] as Vector3).y < 0.30:
							r17_deep += 1
					elif k == "slag": r17_slag += 1
					elif k == "inside_skin": r17_liner += 1
		_check(r17_room >= 20 and r17_deep >= 8 and r17_slag == 0 and r17_liner == 0,
			"V17-style +Y dorsal bay raycasts hit real authored rooms and deep decks/machinery beneath blown upper lid (room=%d deep=%d slag=%d liner=%d)" % [
				r17_room, r17_deep, r17_slag, r17_liner])
		# Perimeter rib & lower deck ray probes directly on V17 frame/deck surfaces prove outer structural ribs and lower deck remain intact.
		var tgs17_rib := _build_piece_ray_tgs((base_pc["surfs"] as Array).filter(func(s_d: Dictionary) -> bool:
			return s_d.get("mat") is Material and String((s_d["mat"] as Material).get_meta("interior_role", "")) == "frame"))
		var r17_perim_rib_hits := 0
		for rx_rib: float in [-1.8, 1.8]:
			for rz_rib: float in [-1.45, 1.45]:
				var h_rib := _raycast_piece_tgs(tgs17_rib, Vector3(rx_rib - 0.8, -0.15, rz_rib), Vector3.RIGHT)
				if not h_rib.is_empty() and absf((h_rib["p"] as Vector3).x - rx_rib) < 0.25:
					r17_perim_rib_hits += 1
		_check(r17_perim_rib_hits == 4,
			"V17-style perimeter frame ribs remain solidly retained around the blown-out bay (hits=%d/4)" % r17_perim_rib_hits)

	# Verify _wreck_room activates stock_trim and clamps base_albedo <= 1.0 on Sunward interior_kit == 2 textured rooms
	# (fx_open_bay_trim NOT set), while keeping room_finish inside_skin untextured.
	var fx_r3 := FX.new()
	fx_r3.death_story = true
	var trim_img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	trim_img.fill(Color(0.5, 0.5, 0.5))
	var trim_tex := ImageTexture.create_from_image(trim_img)
	var kit2_mat := ORMMaterial3D.new()
	kit2_mat.resource_name = "V17_37_inside_3"
	kit2_mat.albedo_color = Color(2.07, 1.85, 1.60, 1.0)
	kit2_mat.albedo_texture = trim_tex
	kit2_mat.normal_enabled = true
	kit2_mat.normal_texture = trim_tex
	kit2_mat.orm_texture = trim_tex
	kit2_mat.set_meta("fx_authored_interior", true)
	kit2_mat.set_meta("interior_role", "machinery")
	var w_pc := {"faction": "sunward", "L": L17}
	var kit2_wreck: Material = DEATH._wreck_room(fx_r3, {"mat": kit2_mat, "room_finish": false}, w_pc)
	var liner_wreck: Material = DEATH._wreck_room(fx_r3, {"mat": liner_mat, "room_finish": true}, w_pc)
	var kit2_sm := kit2_wreck as ShaderMaterial
	var liner_sm := liner_wreck as ShaderMaterial
	var kit2_st_v: Variant = kit2_sm.get_shader_parameter("stock_trim") if kit2_sm != null else null
	var kit2_alb_v: Variant = kit2_sm.get_shader_parameter("base_albedo") if kit2_sm != null else null
	var liner_st_v: Variant = liner_sm.get_shader_parameter("stock_trim") if liner_sm != null else null
	var kit2_alb_ok: bool = kit2_alb_v is Color and (kit2_alb_v as Color).r <= 1.001 and (kit2_alb_v as Color).g <= 1.001 and (kit2_alb_v as Color).b <= 1.001
	_check(kit2_st_v is bool and bool(kit2_st_v) and kit2_alb_ok and not (liner_st_v is bool and bool(liner_st_v)),
		"Sunward _wreck_room enables stock_trim and clamps base_albedo<=1.0 on interior_kit==2 textured rooms while leaving inside_skin untextured (st=%s alb=%s liner_st=%s)" % [
			str(kit2_st_v), str(kit2_alb_v), str(liner_st_v)])
	fx_r3.free()

	# Non-Sunward control with wreck_skin_ratio == 0 must keep solid joint_face intact and wreck_skin == 0.
	var ctrl_v17: Array = DEATH._split_labels(make_v17_job.call("meridian"), null)
	var ctrl_jf_center := 0
	var ctrl_skin := 0.0
	if ctrl_v17.size() == 2:
		ctrl_skin = float(ctrl_v17[0].get("wreck_skin", 0.0))
		for sd: Dictionary in ctrl_v17[0]["surfs"]:
			if String(sd.get("joint_face", "")) == "joint_3_s2_s1":
				var vs: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
				var ix: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
				for t: int in range(0, ix.size(), 3):
					var ctr: Vector3 = (vs[ix[t]] + vs[ix[t + 1]] + vs[ix[t + 2]]) / 3.0
					if ctr.x > -2.6 and ctr.x < 2.6 and absf(ctr.z) < 1.2:
						ctrl_jf_center += 1
	_check(ctrl_skin == 0.0 and ctrl_jf_center > 20,
		"non-Sunward control keeps wreck_skin==0 and untouched solid joint_face (skin=%.3f center=%d)" % [ctrl_skin, ctrl_jf_center])

	# Forced _cut fallback on wreck_skin_ratio == 0 Sunward authored hull must open cleanly (zero r>0.85 flat cap verts).
	var v17_cut_hull := BoxMesh.new()
	v17_cut_hull.size = Vector3(14.0, 2.2, 4.0)
	v17_cut_hull.subdivide_width = 14; v17_cut_hull.subdivide_height = 6; v17_cut_hull.subdivide_depth = 8
	var v17_cut_deck := BoxMesh.new()
	v17_cut_deck.size = Vector3(12.0, 0.08, 3.0)
	v17_cut_deck.subdivide_width = 12; v17_cut_deck.subdivide_depth = 4
	var v17_cut_plan := {
		"L": L17, "n_main": 2, "n_frag": 0, "scorch": [], "authored": true, "bite": {}, "chips": {},
		"breaks": [{"at": Vector3(0.0, 0.0, 0.0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": []}],
	}
	var v17_cut_job := {
		"faction": "sunward", "L": L17, "authored": true, "organic": false, "ragged": true, "sites": true,
		"cap_kind": DEATH.CAP_METAL, "plan": v17_cut_plan, "warp": [],
		"seeds": PackedVector3Array([Vector3(-3.5, 0.0, 0.0), Vector3(3.5, 0.0, 0.0)]),
		"surfs": [
			{"arrays": v17_cut_hull.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true},
			{"arrays": v17_cut_deck.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": room_deck_mat, "interior": true, "room_finish": false, "skin": false},
		],
	}
	var v17_cut_pcs: Array = DEATH._cut(v17_cut_job)
	var v17_cut_r09 := 0
	var v17_cut_skin := 0.0
	for pc: Dictionary in v17_cut_pcs:
		v17_cut_skin = maxf(v17_cut_skin, float(pc.get("wreck_skin", 0.0)))
		for sd: Dictionary in pc["surfs"]:
			if bool(sd.get("cap", false)):
				var cols: Variant = sd["arrays"][Mesh.ARRAY_COLOR]
				if cols is PackedColorArray:
					for ci: int in (cols as PackedColorArray).size():
						if (cols as PackedColorArray)[ci].r > 0.85:
							v17_cut_r09 += 1
	_check(v17_cut_skin > 0.0 and v17_cut_r09 == 0,
		"V17-style forced _cut fallback without wreck_skin still opens cleanly with zero flat r>0.85 caps (skin=%.4f r09=%d)" % [v17_cut_skin, v17_cut_r09])

	# --- Scenario B: V16_37-style Sunward cut-plane split with inside_skin, bite, live pre-breach, and split-plane bulkheads ---
	var L16 := 14.5
	var v16_hull_box := BoxMesh.new()
	v16_hull_box.size = Vector3(14.0, 2.0, 3.6)
	v16_hull_box.subdivide_width = 20; v16_hull_box.subdivide_height = 6; v16_hull_box.subdivide_depth = 8
	var v16_liner_box := BoxMesh.new()
	# Closed inner liner sitting 0.26u below dorsal hull (deeper than live wound.cut == 0.14).
	v16_liner_box.size = Vector3(13.2, 1.48, 3.0)
	v16_liner_box.subdivide_width = 20; v16_liner_box.subdivide_height = 6; v16_liner_box.subdivide_depth = 8
	var v16_deck_box := BoxMesh.new()
	v16_deck_box.size = Vector3(12.8, 0.08, 2.6)
	v16_deck_box.subdivide_width = 18; v16_deck_box.subdivide_depth = 6
	var v16_bulk_box := BoxMesh.new()
	v16_bulk_box.size = Vector3(0.08, 1.35, 2.6)
	v16_bulk_box.subdivide_height = 8; v16_bulk_box.subdivide_depth = 10
	var v16_deep_rib := BoxMesh.new()
	v16_deep_rib.size = Vector3(0.14, 1.30, 2.5)
	v16_deep_rib.subdivide_height = 4; v16_deep_rib.subdivide_depth = 6
	var v16_breach := BREACH.hole(null, Vector3(0.6, 1.0, 0.0), Vector3.UP, 0.78, 0.0, 0.0, 0.42)
	v16_breach.cut = 0.14
	var v16_plan := {
		"L": L16, "n_main": 3, "n_frag": 3, "scorch": [], "authored": true,
		"bite": {
			"c": Vector3(-1.4, 1.0, 0.0), "rx": 1.05, "ry": 0.95,
			"drill": 0.85, "out": Vector3.UP, "waves": [],
			"subs": PackedVector3Array([Vector3(-1.4, 1.0, 0.0)]), "first": 3,
		},
		"chips": {
			"band": 0.42, "per": 1, "reach": 0.48, "first": 4,
			"seeds": PackedVector3Array([Vector3(-3.0, 0.90, 0.45), Vector3(2.2, 0.90, -0.45)]),
		},
		"breaks": [
			{"at": Vector3(-3.0, 0.0, 0.0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": []},
			{"at": Vector3(2.2, 0.0, 0.0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": []},
		],
	}
	var v16_job := {
		"faction": "sunward", "L": L16, "wreck_skin": 0.16, "authored": true, "organic": false,
		"ragged": true, "sites": true, "cap_kind": DEATH.CAP_METAL, "plan": v16_plan, "warp": [],
		"open_wounds": [v16_breach],
		"seeds": PackedVector3Array([Vector3(-5.0, 0.0, 0.0), Vector3(-0.4, 0.0, 0.0), Vector3(4.5, 0.0, 0.0)]),
		"surfs": [
			{"arrays": v16_hull_box.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": skin_ext, "interior": false, "skin": true},
			{"arrays": v16_liner_box.get_mesh_arrays(), "xf": Transform3D.IDENTITY, "mat": liner_mat, "interior": true, "room_finish": true, "skin": false},
			{"arrays": v16_deck_box.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(0.0, -0.35, 0.0)), "mat": room_deck_mat, "interior": true, "room_finish": false, "skin": false},
			# Two solid transverse bulkheads sitting directly on BOTH split planes (-3.05 and +2.15), plus deep interior ribs behind them.
			{"arrays": v16_bulk_box.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(-3.05, 0.0, 0.0)), "mat": room_rib_mat, "interior": true, "room_finish": false, "skin": false},
			{"arrays": v16_bulk_box.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(2.15, 0.0, 0.0)), "mat": room_rib_mat, "interior": true, "room_finish": false, "skin": false},
			{"arrays": v16_deep_rib.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(-4.8, 0.0, 0.0)), "mat": room_mach_mat, "interior": true, "room_finish": false, "skin": false},
			{"arrays": v16_deep_rib.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(-0.5, 0.0, 0.0)), "mat": room_mach_mat, "interior": true, "room_finish": false, "skin": false},
			{"arrays": v16_deep_rib.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(4.2, 0.0, 0.0)), "mat": room_mach_mat, "interior": true, "room_finish": false, "skin": false},
		],
	}
	var v16_pcs: Array = DEATH._cut(v16_job)
	_check(v16_pcs.size() == 6, "V16-style cut split returns 3 main pieces + 1 bite frag + 2 chip frags (%d)" % v16_pcs.size())
	if v16_pcs.size() == 6:
		var v16_r09 := 0
		var v16_frag_liner := 0
		var v16_chip_skin := [0, 0]
		var v16_main_decks := [0, 0, 0]
		var v16_perim_bulk_tris := [0, 0]
		for pi: int in v16_pcs.size():
			var pc: Dictionary = v16_pcs[pi]
			for sd: Dictionary in pc["surfs"]:
				var ix_f: Variant = sd["arrays"][Mesh.ARRAY_INDEX]
				var vs_f: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
				var tri_n: int = ((ix_f as PackedInt32Array).size() / 3) if ix_f is PackedInt32Array else (vs_f.size() / 3)
				if bool(sd.get("cap", false)):
					var cols: Variant = sd["arrays"][Mesh.ARRAY_COLOR]
					if cols is PackedColorArray:
						for ci: int in (cols as PackedColorArray).size():
							if (cols as PackedColorArray)[ci].r > 0.85:
								v16_r09 += 1
				if pi >= 3 and bool(sd.get("room_finish", false)):
					v16_frag_liner += tri_n
				if pi >= 4 and bool(sd.get("skin", false)):
					v16_chip_skin[pi - 4] = int(v16_chip_skin[pi - 4]) + tri_n
				if pi < 3 and bool(sd.get("interior", false)) and not bool(sd.get("room_finish", false)) and sd.get("mat") is Material:
					var m_r: String = String((sd["mat"] as Material).get_meta("interior_role", ""))
					if m_r == "deck":
						v16_main_decks[pi] = int(v16_main_decks[pi]) + tri_n
					elif m_r == "frame" and (pi == 0 or pi == 1):
						var target_bx: float = -3.05 if pi == 0 else 2.15
						var ixa: PackedInt32Array = ix_f if ix_f is PackedInt32Array else PackedInt32Array()
						for t_b: int in tri_n:
							var pa: Vector3 = vs_f[ixa[t_b * 3]] if not ixa.is_empty() else vs_f[t_b * 3]
							var pb: Vector3 = vs_f[ixa[t_b * 3 + 1]] if not ixa.is_empty() else vs_f[t_b * 3 + 1]
							var pc_v: Vector3 = vs_f[ixa[t_b * 3 + 2]] if not ixa.is_empty() else vs_f[t_b * 3 + 2]
							var ctr_b: Vector3 = (pa + pb + pc_v) / 3.0
							if absf(ctr_b.x - target_bx) < 0.20 and absf(ctr_b.z) >= 0.95:
								v16_perim_bulk_tris[pi] = int(v16_perim_bulk_tris[pi]) + 1
		_check(v16_r09 == 0 and v16_frag_liner == 0 and int(v16_chip_skin[0]) > 0 and int(v16_chip_skin[1]) > 0,
			"V16-style cut split produces zero flat brown r>0.85 caps, cuts real hull chips, and strips inside_skin from bite and chip fragments (r09=%d frag_liner=%d chips=%s)" % [
				v16_r09, v16_frag_liner, str(v16_chip_skin)])
		_check(int(v16_main_decks[0]) > 0 and int(v16_main_decks[1]) > 0 and int(v16_main_decks[2]) > 0
			and int(v16_perim_bulk_tris[0]) > 0 and int(v16_perim_bulk_tris[1]) > 0,
			"V16-style split retains lower decks on all 3 main pieces and perimeter bulkhead rings on both split planes (decks=%s perim_bulk=%s)" % [
				str(v16_main_decks), str(v16_perim_bulk_tris)])

		var tgs_p0 := _build_piece_ray_tgs(v16_pcs[0]["surfs"])
		var tgs_p1 := _build_piece_ray_tgs(v16_pcs[1]["surfs"])
		var tgs_p2 := _build_piece_ray_tgs(v16_pcs[2]["surfs"])

		# Dorsal raycasts straight into Piece 1's bite crater, chip pockets, and live pre-breach hole must hit real rooms (NOT inside_skin),
		# while an intact dorsal location away from all openings still retains inside_skin.
		var bite_hit := _raycast_piece_tgs(tgs_p1, Vector3(-1.4, 3.0, 0.0), Vector3.DOWN)
		_check(not bite_hit.is_empty() and String(bite_hit["kind"]) == "room",
			"V16-style Piece 1 bite crater dorsal ray hits real authored interior room, not inside_skin (%s)" % str(bite_hit))
		var p1_int_tgs := _build_piece_ray_tgs((v16_pcs[1]["surfs"] as Array).filter(func(s_d: Dictionary) -> bool: return bool(s_d.get("interior", false))))
		var breach_int_hit := _raycast_piece_tgs(p1_int_tgs, Vector3(0.6, 3.0, 0.0), Vector3.DOWN)
		_check(not breach_int_hit.is_empty() and String(breach_int_hit["kind"]) == "room",
			"V16-style Piece 1 live pre-breach hole clears inside_skin blanket so ray hits authored room (%s)" % str(breach_int_hit))
		var chip0_hit := _raycast_piece_tgs(p1_int_tgs, Vector3(-2.82, 3.0, 0.45), Vector3.DOWN)
		var chip1_hit := _raycast_piece_tgs(p1_int_tgs, Vector3(2.02, 3.0, -0.45), Vector3.DOWN)
		var intact_liner_hit := _raycast_piece_tgs(p1_int_tgs, Vector3(0.6, 3.0, 1.15), Vector3.DOWN)
		# Also verify _cut_surface directly (before _polish_open_bay_piece) cuts inside_skin through bite and both chips.
		var raw_liner_pcs: Array = DEATH._blank_pieces(v16_job, v16_plan, 6, 3)
		DEATH._cut_surface(v16_job, v16_job["surfs"][1], raw_liner_pcs, 6, v16_plan, [], v16_job["seeds"], null)
		var raw_liner_frag_tris := 0
		for rpi: int in range(3, 6):
			for rsd: Dictionary in raw_liner_pcs[rpi]["surfs"]:
				var rix: Variant = rsd["arrays"][Mesh.ARRAY_INDEX]
				raw_liner_frag_tris += ((rix as PackedInt32Array).size() / 3) if rix is PackedInt32Array else ((rsd["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
		var raw_p1_liner_tgs := _build_piece_ray_tgs(raw_liner_pcs[1]["surfs"])
		var raw_chip0 := _raycast_piece_tgs(raw_p1_liner_tgs, Vector3(-2.82, 3.0, 0.45), Vector3.DOWN)
		var raw_chip1 := _raycast_piece_tgs(raw_p1_liner_tgs, Vector3(2.02, 3.0, -0.45), Vector3.DOWN)
		var raw_bite := _raycast_piece_tgs(raw_p1_liner_tgs, Vector3(-1.4, 3.0, 0.0), Vector3.DOWN)
		var raw_intact := _raycast_piece_tgs(raw_p1_liner_tgs, Vector3(0.6, 3.0, 1.15), Vector3.DOWN)
		var c0_ceil_open: bool = raw_chip0.is_empty() or (raw_chip0["p"] as Vector3).y < 0.0
		var c1_ceil_open: bool = raw_chip1.is_empty() or (raw_chip1["p"] as Vector3).y < 0.0
		var bite_ceil_open: bool = raw_bite.is_empty() or (raw_bite["p"] as Vector3).y < 0.0
		var intact_ceil_present: bool = not raw_intact.is_empty() and (raw_intact["p"] as Vector3).y > 0.5
		_check(String(chip0_hit.get("kind", "")) != "inside_skin"
			and String(chip1_hit.get("kind", "")) != "inside_skin"
			and not intact_liner_hit.is_empty() and String(intact_liner_hit["kind"]) == "inside_skin"
			and raw_liner_frag_tris == 0 and c0_ceil_open and c1_ceil_open
			and bite_ceil_open and intact_ceil_present,
			"V16-style inside_skin cuts cleanly through bite and both chips in _cut_surface and _cut while staying intact away from openings (chip0=%s chip1=%s intact=%s raw_frag=%d c0_open=%s c1_open=%s bite_open=%s intact_ceil=%s)" % [
				str(chip0_hit.get("kind", "open")), str(chip1_hit.get("kind", "open")), str(intact_liner_hit.get("kind", "miss")),
				raw_liner_frag_tris, str(c0_ceil_open), str(c1_ceil_open), str(bite_ceil_open), str(intact_ceil_present)])

		# Axial raycasts along BOTH split normals across BOTH split planes must penetrate past blasted bulkheads into deep rooms,
		# while outer perimeter bulkhead rays hit the retained perimeter bulkhead ring!
		var axial_ok := true
		var axial_log := ""
		for probe: Dictionary in [
			{"tag": "P0_fore(-X)", "tgs": tgs_p0, "orig": Vector3(-1.5, 0.0, 0.0), "dir": Vector3.LEFT, "deep_x": -3.5},
			{"tag": "P1_aft(+X)", "tgs": tgs_p1, "orig": Vector3(-4.5, 0.0, 0.0), "dir": Vector3.RIGHT, "deep_x": -2.5},
			{"tag": "P1_fore(-X)", "tgs": tgs_p1, "orig": Vector3(3.5, 0.0, 0.0), "dir": Vector3.LEFT, "deep_x": 1.7},
			{"tag": "P2_aft(+X)", "tgs": tgs_p2, "orig": Vector3(0.8, 0.0, 0.0), "dir": Vector3.RIGHT, "deep_x": 2.7},
		]:
			var deep_hits := 0
			var slag_hits := 0
			var liner_hits := 0
			for iy: int in 3:
				var ry: float = lerpf(-0.22, 0.22, float(iy) / 2.0)
				for iz: int in 3:
					var rz: float = lerpf(-0.35, 0.35, float(iz) / 2.0)
					var o: Vector3 = (probe["orig"] as Vector3) + Vector3(0.0, ry, rz)
					var d: Vector3 = probe["dir"]
					var h := _raycast_piece_tgs(probe["tgs"], o, d)
					if h.is_empty(): continue
					var k: String = String(h["kind"])
					if k == "slag": slag_hits += 1
					elif k == "inside_skin": liner_hits += 1
					elif k == "room":
						var hx: float = (h["p"] as Vector3).x
						if (d.x < 0.0 and hx < float(probe["deep_x"])) or (d.x > 0.0 and hx > float(probe["deep_x"])):
							deep_hits += 1
			axial_log += "%s(deep=%d,slag=%d,liner=%d) " % [String(probe["tag"]), deep_hits, slag_hits, liner_hits]
			if deep_hits < 3 or slag_hits > 0 or liner_hits > 0:
				axial_ok = false
		_check(axial_ok, "V16-style BOTH split cross-sections are genuinely open past split-plane bulkheads into deep rooms (%s)" % axial_log.strip_edges())
		var perim_ring_pts: Array[Vector2] = [
			Vector2(-0.55, -1.15), Vector2(-0.20, -1.15), Vector2(0.20, -1.15), Vector2(0.55, -1.15),
			Vector2(-0.55, 1.15), Vector2(-0.20, 1.15), Vector2(0.20, 1.15), Vector2(0.55, 1.15),
			Vector2(-0.58, -0.50), Vector2(-0.58, 0.50), Vector2(0.58, -0.50), Vector2(0.58, 0.50),
		]
		var perim_bulk_p0 := 0
		var perim_bulk_p1 := 0
		for pt_yz: Vector2 in perim_ring_pts:
			var hp0 := _raycast_piece_tgs(tgs_p0, Vector3(-1.5, pt_yz.x, pt_yz.y), Vector3.LEFT)
			if not hp0.is_empty() and String(hp0["kind"]) == "room" and absf((hp0["p"] as Vector3).x - (-3.05)) < 0.20:
				perim_bulk_p0 += 1
			var hp1 := _raycast_piece_tgs(tgs_p1, Vector3(3.5, pt_yz.x, pt_yz.y), Vector3.LEFT)
			if not hp1.is_empty() and String(hp1["kind"]) == "room" and absf((hp1["p"] as Vector3).x - 2.15) < 0.20:
				perim_bulk_p1 += 1
		_check(perim_bulk_p0 >= 4 and perim_bulk_p1 >= 4,
			"V16-style outer perimeter bulkhead frames stay solidly retained around both blasted split apertures (p0=%d/12 p1=%d/12)" % [perim_bulk_p0, perim_bulk_p1])

		# --- Scenario C: Live DEATH.precompute() path for wreck_skin_ratio == 0.0 Sunward fallback + live open_wounds handoff ---
		var pre_world := Node3D.new()
		root.add_child(pre_world)
		var fx_pre := FX.new()
		pre_world.add_child(fx_pre)
		fx_pre.manual = true
		fx_pre.setup({"death_story": "off", "quality": "low", "camera": null, "shake": 0.0})
		var make_pre_ship := func(tag: String, ratio = null) -> Node3D:
			var ship_n := Node3D.new()
			ship_n.name = tag
			var mi_n := MeshInstance3D.new()
			var am_n := ArrayMesh.new()
			var h_bm := BoxMesh.new()
			h_bm.size = Vector3(14.0, 2.2, 4.0)
			h_bm.subdivide_width = 16; h_bm.subdivide_height = 6; h_bm.subdivide_depth = 8
			am_n.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, h_bm.get_mesh_arrays())
			var h_mat := StandardMaterial3D.new()
			h_mat.resource_name = tag + "_hull"
			am_n.surface_set_material(0, h_mat)
			var l_bm := BoxMesh.new()
			l_bm.size = Vector3(13.2, 1.56, 3.2)
			l_bm.subdivide_width = 18; l_bm.subdivide_height = 6; l_bm.subdivide_depth = 8
			am_n.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, l_bm.get_mesh_arrays())
			var l_mat := StandardMaterial3D.new()
			l_mat.resource_name = tag + "_inside_skin"
			am_n.surface_set_material(1, l_mat)
			var d_bm := BoxMesh.new()
			d_bm.size = Vector3(12.6, 0.08, 2.6)
			d_bm.subdivide_width = 14; d_bm.subdivide_depth = 4
			var d_arr := d_bm.get_mesh_arrays()
			var d_vs: PackedVector3Array = (d_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
			for di: int in d_vs.size():
				d_vs[di] = d_vs[di] + Vector3(0.0, -0.35, 0.0)
			d_arr[Mesh.ARRAY_VERTEX] = d_vs
			am_n.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d_arr)
			var d_mat := ORMMaterial3D.new()
			d_mat.resource_name = tag + "_inside_1"
			d_mat.albedo_texture = trim_tex
			d_mat.normal_enabled = true
			d_mat.normal_texture = trim_tex
			d_mat.orm_texture = trim_tex
			am_n.surface_set_material(2, d_mat)
			mi_n.mesh = am_n
			ship_n.add_child(mi_n)
			var contract := {
				"version": 1,
				"interior_kit": 2,
				"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
				"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
				"seams": [{"p": [-3.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}, {"p": [2.2, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}],
			}
			if ratio != null:
				contract["wreck_skin_ratio"] = ratio
			ship_n.set_meta("voidsworn_destruct", contract)
			HULL.separate_imported_rooms(ship_n)
			pre_world.add_child(ship_n)
			return ship_n
		var pre_sw_root: Node3D = make_pre_ship.call("pre_sw")
		var pre_ctrl_root: Node3D = make_pre_ship.call("pre_ctrl")
		var bastion_ratio := 0.18 / 21.0
		var pre_bastion: Node3D = make_pre_ship.call("pre_bastion", bastion_ratio)
		pre_bastion.position = Vector3(0.0, 0.0, -20.0)
		fx_pre.add_ship("pre_bastion", pre_bastion, {"faction": "sunward", "cls": "Battleship", "size": 1.0})
		var s_bastion = fx_pre.ship("pre_bastion")
		pre_ctrl_root.position = Vector3(0.0, 0.0, 20.0)
		fx_pre.add_ship("pre_sw", pre_sw_root, {"faction": "sunward", "cls": "Cruiser", "size": 1.0})
		fx_pre.add_ship("pre_ctrl", pre_ctrl_root, {"faction": "meridian", "cls": "Cruiser", "size": 1.0})
		var s_sw = fx_pre.ship("pre_sw")
		var s_ctrl = fx_pre.ship("pre_ctrl")
		var live_w_sw := BREACH.hole(s_sw.hull, Vector3(0.5, s_sw.hull.H * 0.5, 0.0), Vector3.UP, 0.78, 0.0, 0.0, 0.42)
		live_w_sw.cut = 0.14
		s_sw._dmg_job["ents"] = [live_w_sw]
		var live_w_ctrl := BREACH.hole(s_ctrl.hull, Vector3(0.5, s_ctrl.hull.H * 0.5, 0.0), Vector3.UP, 0.78, 0.0, 0.0, 0.42)
		live_w_ctrl.cut = 0.14
		s_ctrl._dmg_job["ents"] = [live_w_ctrl]
		DEATH.precompute(fx_pre, s_sw, "blast")
		DEATH.precompute(fx_pre, s_ctrl, "blast")
		DEATH.precompute(fx_pre, s_bastion, "blast")
		for s_wait in [s_sw, s_ctrl, s_bastion]:
			if s_wait.has_meta("cut_task"):
				var tid: int = int(s_wait.get_meta("cut_task"))
				while not WorkerThreadPool.is_task_completed(tid):
					OS.delay_msec(5)
				DEATH._prebuild(fx_pre, s_wait)
		var sw_job: Dictionary = s_sw.get_meta("cut_job", {})
		var ctrl_job: Dictionary = s_ctrl.get_meta("cut_job", {})
		var bastion_job: Dictionary = s_bastion.get_meta("cut_job", {})
		var cut_skin := float(bastion_job.get("wreck_skin", 0.0))
		_check(is_equal_approx(s_bastion.hull.wreck_skin_ratio, bastion_ratio)
			and is_equal_approx(cut_skin, bastion_ratio * s_bastion.hull.L),
			"kit-2 Bastion exports 0.18 / 21 through hull import and cut job (skin=%.6f)" % cut_skin)
		print("DEATH_INTERIORS kit2_ratio=%.9f L=%.4f cut_skin=%.6f" % [
			s_bastion.hull.wreck_skin_ratio, s_bastion.hull.L, cut_skin])
		var sw_out: Array = sw_job.get("out", []) if sw_job.get("out") is Array else []
		var pre_sw_r09 := 0
		var pre_sw_int_surfs: Array = []
		for pc_pre: Dictionary in sw_out:
			for sd_pre: Dictionary in pc_pre["surfs"]:
				if bool(sd_pre.get("cap", false)):
					var cols_p: Variant = sd_pre["arrays"][Mesh.ARRAY_COLOR]
					if cols_p is PackedColorArray:
						for ci_p: int in (cols_p as PackedColorArray).size():
							if (cols_p as PackedColorArray)[ci_p].r > 0.85:
								pre_sw_r09 += 1
				elif bool(sd_pre.get("interior", false)):
					pre_sw_int_surfs.append(sd_pre)
		var pre_wound_hit := _raycast_piece_tgs(_build_piece_ray_tgs(pre_sw_int_surfs), Vector3(0.5, 3.0, 0.0), Vector3.DOWN)
		_check(s_sw.hull.wreck_skin_ratio == 0.0
			and sw_job.has("wreck_skin") and is_equal_approx(float(sw_job["wreck_skin"]), 0.011 * s_sw.hull.L)
			and sw_job.has("cut_texel_maps")
			and sw_job.has("open_wounds") and (sw_job["open_wounds"] as Array).size() == 1
			and sw_out.size() >= 2 and pre_sw_r09 == 0
			and not pre_wound_hit.is_empty() and String(pre_wound_hit["kind"]) == "room",
			"live DEATH.precompute() activates Sunward wreck_skin fallback (skin=%.4f), hands off open_wounds (%d), opens caps (r09=%d), and clears inside_skin over live wound (%s)" % [
				float(sw_job.get("wreck_skin", 0.0)), (sw_job.get("open_wounds", []) as Array).size(), pre_sw_r09, str(pre_wound_hit.get("kind", "miss"))])
		_check(s_ctrl.hull.wreck_skin_ratio == 0.0 and not ctrl_job.has("wreck_skin") and not ctrl_job.has("open_wounds"),
			"live DEATH.precompute() leaves non-Sunward control without wreck_skin fallback or open_wounds override")
		fx_pre.remove_ship("pre_sw")
		fx_pre.remove_ship("pre_bastion")
		fx_pre.remove_ship("pre_ctrl")
		fx_pre.release()
		fx_pre.free()
		pre_world.free()

		print("DEATH_INTERIORS sunward_2966_r3 v17_skin=%.4f pre_skin=%.4f v16_r09=%d v16_frag_liner=%d chips=%s perim_bulk=%d,%d/12 axial=%s" % [
			float(v17_pcs[0].get("wreck_skin", 0.0)) if v17_pcs.size() == 2 else 0.0,
			float(sw_job.get("wreck_skin", 0.0)),
			v16_r09, v16_frag_liner, str(v16_chip_skin), perim_bulk_p0, perim_bulk_p1, axial_log.strip_edges()])


static func _solid_plane_grid_xz(x0: float, x1: float, z0: float, z1: float, y: float, nx: int, nz: int) -> Array:
	var vs := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	for iz: int in nz + 1:
		var vz: float = lerpf(z0, z1, float(iz) / float(nz))
		for ix: int in nx + 1:
			var vx: float = lerpf(x0, x1, float(ix) / float(nx))
			vs.append(Vector3(vx, y, vz))
			nrm.append(Vector3.UP)
			uv.append(Vector2(vx, vz))
			var on_rim: bool = ix == 0 or ix == nx or iz == 0 or iz == nz
			col.append(Color(0.5, 1.0 if on_rim else 0.0, 0.0, 1.0))
	var stride: int = nx + 1
	for iz: int in nz:
		for ix: int in nx:
			var a: int = iz * stride + ix
			idx.append_array(PackedInt32Array([a, a + 1, a + stride + 1, a, a + stride + 1, a + stride]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _solid_plane_grid_yz(x: float, y0: float, y1: float, z0: float, z1: float, ny: int, nz: int) -> Array:
	var vs := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	for iz: int in nz + 1:
		var vz: float = lerpf(z0, z1, float(iz) / float(nz))
		for iy: int in ny + 1:
			var vy: float = lerpf(y0, y1, float(iy) / float(ny))
			vs.append(Vector3(x, vy, vz))
			nrm.append(Vector3.RIGHT)
			uv.append(Vector2(vz, vy))
			var on_rim: bool = iy == 0 or iy == ny or iz == 0 or iz == nz
			col.append(Color(0.5, 1.0 if on_rim else 0.0, 0.0, 1.0))
	var stride: int = ny + 1
	for iz: int in nz:
		for iy: int in ny:
			var a: int = iz * stride + iy
			idx.append_array(PackedInt32Array([a, a + 1, a + stride + 1, a, a + stride + 1, a + stride]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _build_piece_ray_tgs(surfs: Array) -> Array:
	var tgs: Array = []
	for sd: Dictionary in surfs:
		var arr: Array = sd["arrays"]
		if arr.is_empty() or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if vs.size() < 3:
			continue
		var ix_v: Variant = arr[Mesh.ARRAY_INDEX]
		var faces := PackedVector3Array()
		if ix_v is PackedInt32Array and not (ix_v as PackedInt32Array).is_empty():
			var ix: PackedInt32Array = ix_v
			faces.resize(ix.size())
			for k: int in ix.size():
				faces[k] = vs[ix[k]]
		else:
			faces = vs
		var kind := "hull"
		if sd.has("joint_face") or bool(sd.get("cap", false)):
			kind = "slag"
		elif bool(sd.get("room_finish", false)):
			kind = "inside_skin"
		elif bool(sd.get("interior", false)):
			kind = "room"
		var tm_f := TriangleMesh.new()
		if tm_f.create_from_faces(faces):
			tgs.append({"tm": tm_f, "kind": kind})
		var bf := PackedVector3Array()
		bf.resize(faces.size())
		for t: int in range(0, faces.size() - 2, 3):
			bf[t] = faces[t]
			bf[t + 1] = faces[t + 2]
			bf[t + 2] = faces[t + 1]
		var tm_b := TriangleMesh.new()
		if tm_b.create_from_faces(bf):
			tgs.append({"tm": tm_b, "kind": kind})
	return tgs


static func _raycast_piece_tgs(tgs: Array, orig: Vector3, dir: Vector3) -> Dictionary:
	var best_t := INF
	var best := {}
	for tg: Dictionary in tgs:
		var res: Dictionary = (tg["tm"] as TriangleMesh).intersect_ray(orig, dir)
		if res.is_empty():
			continue
		var p: Vector3 = res["position"]
		var t: float = (p - orig).dot(dir)
		if t > 1e-4 and t < best_t:
			best_t = t
			best = {"t": t, "p": p, "kind": tg["kind"]}
	return best


static func _compact_vi_baseline(arr: Array) -> Dictionary:
	var old_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var old_i: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var remap := PackedInt32Array()
	remap.resize(old_v.size())
	remap.fill(-1)
	var out_v := PackedVector3Array()
	var out_i := PackedInt32Array()
	out_i.resize(old_i.size())
	for k: int in old_i.size():
		var o: int = old_i[k]
		var m: int = remap[o]
		if m < 0:
			m = out_v.size()
			remap[o] = m
			out_v.append(old_v[o])
		out_i[k] = m
	return {"v": out_v, "i": out_i}


static func _expanded_tri_bytes(arr: Array) -> PackedByteArray:
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var flat := PackedVector3Array()
	flat.resize(ix.size())
	for k: int in ix.size():
		flat[k] = vs[ix[k]]
	return flat.to_byte_array()


static func _label_box_arrays(bm: BoxMesh, offset: Vector3, seg_id: float) -> Array:
	var arr := bm.get_mesh_arrays()
	var vs: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	for i: int in vs.size():
		vs[i] = vs[i] + offset
	arr[Mesh.ARRAY_VERTEX] = vs
	var lbl := PackedFloat32Array()
	lbl.resize(vs.size() * 2)
	for i: int in vs.size():
		lbl[i * 2] = seg_id
		lbl[i * 2 + 1] = 0.0
	arr[Mesh.ARRAY_CUSTOM0] = lbl
	return arr


static func _flat_peel_joint_strip(x0: float, x1: float, y: float, half_z: float, n_steps: int) -> Array:
	var vs := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	var w: float = 0.14
	for side: float in [-1.0, 1.0]:
		var base_i: int = vs.size()
		for k: int in n_steps + 1:
			var x: float = lerpf(x0, x1, float(k) / float(n_steps))
			var z_out: float = side * half_z
			var z_in: float = side * (half_z - w)
			vs.append(Vector3(x, y, z_out))
			vs.append(Vector3(x, y, z_in))
			nrm.append(Vector3.UP); nrm.append(Vector3.UP)
			uv.append(Vector2(x, z_out)); uv.append(Vector2(x, z_in))
			col.append(Color(0.5, 1.0, 0.0, 1.0)); col.append(Color(0.5, 0.2, 0.0, 1.0))
		for k: int in n_steps:
			var a: int = base_i + k * 2
			idx.append_array(PackedInt32Array([a, a + 2, a + 3, a, a + 3, a + 1]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _mesh_surface_area(arr: Array, ref_axis: Vector3, min_dot: float) -> float:
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var area := 0.0
	for t: int in range(0, ix.size() - 2, 3):
		var cr: Vector3 = (vs[ix[t + 1]] - vs[ix[t]]).cross(vs[ix[t + 2]] - vs[ix[t]])
		var len2: float = cr.length_squared()
		if len2 <= 1e-22:
			continue
		var ln: float = sqrt(len2)
		if absf((cr / ln).dot(ref_axis)) >= min_dot:
			area += ln * 0.5
	return area


static func _rim_vkey(p: Vector3, weld: float) -> Vector3i:
	return Vector3i(roundi(p.x / weld), roundi(p.y / weld), roundi(p.z / weld))


static func _rim_cell(p: Vector3, cell: float) -> Vector3i:
	return Vector3i(floori(p.x / cell), floori(p.y / cell), floori(p.z / cell))


static func _rim_vec3_cmp(a: Vector3, b: Vector3) -> int:
	if a.x != b.x:
		return -1 if a.x < b.x else 1
	if a.y != b.y:
		return -1 if a.y < b.y else 1
	if a.z != b.z:
		return -1 if a.z < b.z else 1
	return 0


static func _rim_gk_cmp(a: Array, b: Array) -> int:
	for i: int in 3:
		var c: int = _rim_vec3_cmp(a[i], b[i])
		if c != 0:
			return c
	return 0


static func _rim_dist2(a: Vector3, b: Vector3) -> float:
	var dx: float = float(a.x) - float(b.x)
	var dy: float = float(a.y) - float(b.y)
	var dz: float = float(a.z) - float(b.z)
	return dx * dx + dy * dy + dz * dz


static func _rim_edge_out_dir(c_lo: Vector3, c_hi: Vector3, opp: Vector3) -> Vector3:
	# Pure geometric outward half-edge normal in the triangle plane from canonical endpoints (c_lo, c_hi) and
	# opposite vertex opp: invariant under edge reversal, cyclic vertex rotation, and triangle winding.
	var ex: float = float(c_hi.x) - float(c_lo.x)
	var ey: float = float(c_hi.y) - float(c_lo.y)
	var ez: float = float(c_hi.z) - float(c_lo.z)
	var el2: float = ex * ex + ey * ey + ez * ez
	if el2 <= 1e-24:
		return Vector3.ZERO
	var inv_el: float = 1.0 / sqrt(el2)
	ex *= inv_el
	ey *= inv_el
	ez *= inv_el
	var ox: float = float(opp.x) - float(c_lo.x)
	var oy: float = float(opp.y) - float(c_lo.y)
	var oz: float = float(opp.z) - float(c_lo.z)
	var proj: float = ox * ex + oy * ey + oz * ez
	var ix: float = ox - ex * proj
	var iy: float = oy - ey * proj
	var iz: float = oz - ez * proj
	var il2: float = ix * ix + iy * iy + iz * iz
	if il2 <= 1e-24:
		return Vector3.ZERO
	var inv_il: float = -1.0 / sqrt(il2)
	return Vector3(ix * inv_il, iy * inv_il, iz * inv_il)


static func _rim_add_adj_edge(eid: int, fid: int, kind: int, pa: Vector3, pb: Vector3, opp: Vector3, ka: Vector3i, kb: Vector3i, cell: float, adj_out: Dictionary, adj_in: Dictionary) -> Array:
	var pa_first: bool = _rim_vec3_cmp(pa, pb) <= 0
	var c_lo: Vector3 = pa if pa_first else pb
	var c_hi: Vector3 = pb if pa_first else pa
	var out_dir: Vector3 = _rim_edge_out_dir(c_lo, c_hi, opp)
	var geom_key: Array = [c_lo, c_hi, opp]
	var rec: Array = [eid, fid, kind, pa, pb, ka, kb, out_dir, geom_key]
	var ca := _rim_cell(pa, cell)
	if not adj_out.has(ca):
		adj_out[ca] = [rec]
	else:
		(adj_out[ca] as Array).append(rec)
	var cb := _rim_cell(pb, cell)
	if not adj_in.has(cb):
		adj_in[cb] = [rec]
	else:
		(adj_in[cb] as Array).append(rec)
	return rec


static func _rim_edge_match(u: Vector3, v: Vector3, ku: Vector3i, kv: Vector3i, p: Vector3, q: Vector3, kp: Vector3i, kq: Vector3i, w2: float) -> Array:
	var d_pu: float = _rim_dist2(p, u)
	var d_qv: float = _rim_dist2(q, v)
	var d_qu: float = _rim_dist2(q, u)
	var d_pv: float = _rim_dist2(p, v)
	var m_fwd: bool = (kp == ku or d_pu <= w2) and (kq == kv or d_qv <= w2)
	var m_rev: bool = (kq == ku or d_qu <= w2) and (kp == kv or d_pv <= w2)
	if not m_fwd and not m_rev:
		return [0, 0.0]
	if m_fwd and not m_rev:
		return [1, d_pu + d_qv]
	if m_rev and not m_fwd:
		return [-1, d_qu + d_pv]
	var d_fwd: float = d_pu + d_qv
	var d_rev: float = d_qu + d_pv
	if d_fwd <= d_rev:
		return [1, d_fwd]
	return [-1, d_rev]


static func _rim_collect_pairs(rec: Array, same_group: bool, w2: float, cell: float, adj_out: Dictionary, adj_in: Dictionary, seen_pair: Dictionary, exact_pairs: Array, near_pairs: Array) -> void:
	var eid: int = rec[0]
	var fid: int = rec[1]
	var u: Vector3 = rec[3]
	var v: Vector3 = rec[4]
	var ku: Vector3i = rec[5]
	var kv: Vector3i = rec[6]
	var out_a: Vector3 = rec[7]
	var gk_a: Array = rec[8]
	var inv_w2: float = 1.0 / maxf(w2, 1e-30)
	var cu0 := _rim_cell(u, cell)
	for dx: int in [-1, 0, 1]:
		for dy: int in [-1, 0, 1]:
			for dz: int in [-1, 0, 1]:
				var cu: Vector3i = cu0 + Vector3i(dx, dy, dz)
				if adj_out.has(cu):
					var out_list: Array = adj_out[cu]
					for cand: Array in out_list:
						var ceid: int = cand[0]
						if (same_group and ceid <= eid) or int(cand[1]) == fid or seen_pair.has(ceid):
							continue
						var m: Array = _rim_edge_match(u, v, ku, kv, cand[3], cand[4], cand[5], cand[6], w2)
						var rel: int = m[0]
						if rel != 0:
							seen_pair[ceid] = true
							var cost: float = m[1]
							if cost == 0.0:
								exact_pairs.append([eid, ceid, rel])
							else:
								var cost_q: int = roundi(cost * inv_w2 * 1e13)
								var dot_q: int = roundi(out_a.dot(cand[7] as Vector3) * 1e8)
								var gk_b: Array = cand[8]
								var pair_gk: Array = [gk_a, gk_b] if _rim_gk_cmp(gk_a, gk_b) <= 0 else [gk_b, gk_a]
								near_pairs.append([cost_q, dot_q, pair_gk, mini(eid, ceid), maxi(eid, ceid), rel])
				if adj_in.has(cu):
					var in_list: Array = adj_in[cu]
					for cand: Array in in_list:
						var ceid: int = cand[0]
						if (same_group and ceid <= eid) or int(cand[1]) == fid or seen_pair.has(ceid):
							continue
						var m: Array = _rim_edge_match(u, v, ku, kv, cand[3], cand[4], cand[5], cand[6], w2)
						var rel: int = m[0]
						if rel != 0:
							seen_pair[ceid] = true
							var cost: float = m[1]
							if cost == 0.0:
								exact_pairs.append([eid, ceid, rel])
							else:
								var cost_q: int = roundi(cost * inv_w2 * 1e13)
								var dot_q: int = roundi(out_a.dot(cand[7] as Vector3) * 1e8)
								var gk_b: Array = cand[8]
								var pair_gk: Array = [gk_a, gk_b] if _rim_gk_cmp(gk_a, gk_b) <= 0 else [gk_b, gk_a]
								near_pairs.append([cost_q, dot_q, pair_gk, mini(eid, ceid), maxi(eid, ceid), rel])


static func _rim_pair_less(a: Array, b: Array) -> bool:
	var ca: int = a[0]
	var cb: int = b[0]
	if ca != cb:
		return ca < cb
	var da: int = a[1]
	var db: int = b[1]
	if da != db:
		return da < db
	var ga: Array = a[2]
	var gb: Array = b[2]
	var c0: int = _rim_gk_cmp(ga[0], gb[0])
	if c0 != 0:
		return c0 < 0
	var c1: int = _rim_gk_cmp(ga[1], gb[1])
	if c1 != 0:
		return c1 < 0
	if int(a[3]) != int(b[3]):
		return int(a[3]) < int(b[3])
	return int(a[4]) < int(b[4])


static func _rim_try_union(eid1: int, eid2: int, rel: int, parent: PackedInt32Array, dir_to_root: PackedInt32Array, edge_fid: PackedInt32Array, comp_members: Dictionary, comp_fids: Dictionary) -> void:
	# Merge two welded seam components only if their face-ID sets are completely disjoint, preventing any
	# single face from contributing two of its own edges to the same seam across any multi-hop chain.
	var r1: int = parent[eid1]
	var r2: int = parent[eid2]
	if r1 == r2:
		return
	if not comp_members.has(r1):
		comp_members[r1] = [r1]
		comp_fids[r1] = {edge_fid[r1]: true}
	if not comp_members.has(r2):
		comp_members[r2] = [r2]
		comp_fids[r2] = {edge_fid[r2]: true}
	var f1: Dictionary = comp_fids[r1]
	var f2: Dictionary = comp_fids[r2]
	var small_f: Dictionary = f1 if f1.size() <= f2.size() else f2
	var big_f: Dictionary = f2 if f1.size() <= f2.size() else f1
	for fid_key in small_f:
		if big_f.has(fid_key):
			return
	var m1: Array = comp_members[r1]
	var m2: Array = comp_members[r2]
	if m1.size() < m2.size():
		var tr: int = r1
		r1 = r2
		r2 = tr
		var te: int = eid1
		eid1 = eid2
		eid2 = te
		var tm: Array = m1
		m1 = m2
		m2 = tm
		var tf: Dictionary = f1
		f1 = f2
		f2 = tf
	var flip: int = dir_to_root[eid1] * rel * dir_to_root[eid2]
	for meid: int in m2:
		parent[meid] = r1
		dir_to_root[meid] = dir_to_root[meid] * flip
		m1.append(meid)
	for fid_key in f2:
		f1[fid_key] = true
	comp_members.erase(r2)
	comp_fids.erase(r2)


static func _rim_edge_incidence(out: Dictionary, weld: float, orig_surfs: Array = []) -> Dictionary:
	const KIND_OUTER := 0
	const KIND_SKIN := 1
	const KIND_LIP := 2
	var pt: BREACH.Part = out["parts"][0]
	var out_surfs: Array = out["surfs"]
	var cell: float = weld * 1.001
	var w2: float = weld * weld
	var next_fid := 0
	var next_eid := 0
	var all_edges: Array = []
	var edge_fid := PackedInt32Array()
	var outer_adj_out := {}
	var outer_adj_in := {}
	var outer_verts := {}
	for si: int in out_surfs.size():
		if out_surfs[si] == null:
			continue
		var hull_arr: Array = out_surfs[si]
		var hull_v: PackedVector3Array = hull_arr[Mesh.ARRAY_VERTEX]
		if not orig_surfs.is_empty():
			var xf: Transform3D = (orig_surfs[si] as Dictionary)["xf"]
			hull_v = xf * hull_v
		var hull_i: PackedInt32Array = hull_arr[Mesh.ARRAY_INDEX]
		for t: int in range(0, hull_i.size(), 3):
			var i0: int = hull_i[t]
			var i1: int = hull_i[t + 1]
			var i2: int = hull_i[t + 2]
			if i0 == i1 or i1 == i2 or i2 == i0:
				continue
			var fid: int = next_fid
			next_fid += 1
			var p0: Vector3 = hull_v[i0]
			var p1: Vector3 = hull_v[i1]
			var p2: Vector3 = hull_v[i2]
			var k0 := _rim_vkey(p0, weld)
			var k1 := _rim_vkey(p1, weld)
			var k2 := _rim_vkey(p2, weld)
			outer_verts[k0] = true
			outer_verts[k1] = true
			outer_verts[k2] = true
			var tri_p: Array[Vector3] = [p0, p1, p2]
			var tri_k: Array[Vector3i] = [k0, k1, k2]
			for e3: int in 3:
				var rec: Array = _rim_add_adj_edge(next_eid, fid, KIND_OUTER, tri_p[e3], tri_p[(e3 + 1) % 3], tri_p[(e3 + 2) % 3], tri_k[e3], tri_k[(e3 + 1) % 3], cell, outer_adj_out, outer_adj_in)
				all_edges.append(rec)
				edge_fid.append(fid)
				next_eid += 1
	var skin_adj_out := {}
	var skin_adj_in := {}
	var skin_edges: Array = []
	var skin_verts := {}
	var bevel_verts := {}
	var lip_adj_out := {}
	var lip_adj_in := {}
	var lip_edges: Array = []
	var lip_tri_keys: Array = []
	var lip_tri_eids: Array = []
	var lip_tris := 0
	var degen := 0
	var non_finite := 0
	var bad_winding := 0
	for t: int in range(0, pt.pos.size(), 3):
		var c: Color = pt.col[t]
		var a: Vector3 = pt.pos[t]
		var b: Vector3 = pt.pos[t + 1]
		var d: Vector3 = pt.pos[t + 2]
		if c.r > 0.2 and c.r < 0.3:
			var fid: int = next_fid
			next_fid += 1
			var ka := _rim_vkey(a, weld)
			var kb := _rim_vkey(b, weld)
			var kd := _rim_vkey(d, weld)
			skin_verts[ka] = true
			skin_verts[kb] = true
			skin_verts[kd] = true
			var s_pts: Array[Vector3] = [a, b, d]
			var s_ks: Array[Vector3i] = [ka, kb, kd]
			for e3: int in 3:
				var rec: Array = _rim_add_adj_edge(next_eid, fid, KIND_SKIN, s_pts[e3], s_pts[(e3 + 1) % 3], s_pts[(e3 + 2) % 3], s_ks[e3], s_ks[(e3 + 1) % 3], cell, skin_adj_out, skin_adj_in)
				all_edges.append(rec)
				edge_fid.append(fid)
				skin_edges.append(rec)
				next_eid += 1
		elif c.r > 0.95:
			lip_tris += 1
			var fid: int = next_fid
			next_fid += 1
			if not a.is_finite() or not b.is_finite() or not d.is_finite():
				non_finite += 1
			var gn: Vector3 = (d - a).cross(b - a)
			if gn.length_squared() < 1e-12:
				degen += 1
			elif gn.dot(pt.nrm[t]) <= 0.0:
				bad_winding += 1
			var ka := _rim_vkey(a, weld)
			var kb := _rim_vkey(b, weld)
			var kd := _rim_vkey(d, weld)
			if c.g >= 0.55:
				bevel_verts[ka] = true
				bevel_verts[kb] = true
				bevel_verts[kd] = true
			lip_tri_keys.append([ka, kb, kd])
			var tri_pts: Array[Vector3] = [a, b, d]
			var tri_ks: Array[Vector3i] = [ka, kb, kd]
			var tri_eids: Array[int] = [0, 0, 0]
			for e3: int in 3:
				var eid: int = next_eid
				next_eid += 1
				var rec: Array = _rim_add_adj_edge(eid, fid, KIND_LIP, tri_pts[e3], tri_pts[(e3 + 1) % 3], tri_pts[(e3 + 2) % 3], tri_ks[e3], tri_ks[(e3 + 1) % 3], cell, lip_adj_out, lip_adj_in)
				all_edges.append(rec)
				edge_fid.append(fid)
				lip_edges.append(rec)
				tri_eids[e3] = eid
			lip_tri_eids.append(tri_eids)
	var exact_pairs: Array = []
	var near_pairs: Array = []
	for lrec: Array in lip_edges:
		var seen_pair := {}
		_rim_collect_pairs(lrec, true, w2, cell, lip_adj_out, lip_adj_in, seen_pair, exact_pairs, near_pairs)
		_rim_collect_pairs(lrec, false, w2, cell, outer_adj_out, outer_adj_in, seen_pair, exact_pairs, near_pairs)
		_rim_collect_pairs(lrec, false, w2, cell, skin_adj_out, skin_adj_in, seen_pair, exact_pairs, near_pairs)
	for srec: Array in skin_edges:
		var seen_pair := {}
		_rim_collect_pairs(srec, true, w2, cell, skin_adj_out, skin_adj_in, seen_pair, exact_pairs, near_pairs)
	if near_pairs.size() > 1:
		near_pairs.sort_custom(_rim_pair_less)
	var parent := PackedInt32Array()
	var dir_to_root := PackedInt32Array()
	parent.resize(next_eid)
	dir_to_root.resize(next_eid)
	for ei: int in next_eid:
		parent[ei] = ei
		dir_to_root[ei] = 1
	var comp_members := {}
	var comp_fids := {}
	for ep: Array in exact_pairs:
		_rim_try_union(int(ep[0]), int(ep[1]), int(ep[2]), parent, dir_to_root, edge_fid, comp_members, comp_fids)
	for np: Array in near_pairs:
		_rim_try_union(int(np[3]), int(np[4]), int(np[5]), parent, dir_to_root, edge_fid, comp_members, comp_fids)
	var open_total := 0
	var open_outer := 0
	var open_inner := 0
	var open_non_boundary := 0
	var open_bevel := 0
	var open_miter_base := 0
	var open_non_skin_inner := 0
	var open_outer_keys := {}
	var open_inner_keys := {}
	var open_unmatched_keys: Array = []
	var inner_deg := {}
	var over_inc := 0
	var over_inc_join := 0
	var skin_over_inc := 0
	var inc_two := 0
	var bad_signed_edge := 0
	var bad_outer_join_winding := 0
	var bad_inner_join_winding := 0
	var skin_bad_internal := 0
	var sample_inc2_pts: Array = []
	var lip_eid_counts := {}
	var visited_roots := {}
	for group_edges: Array in [lip_edges, skin_edges]:
		for grecord: Array in group_edges:
			var r: int = parent[int(grecord[0])]
			if visited_roots.has(r):
				continue
			visited_roots[r] = true
			var members: Array = comp_members.get(r, [r])
			var lf := 0
			var lr := 0
			var of := 0
			var orv := 0
			var sf := 0
			var srv := 0
			var lip_seed: Array = []
			for meid: int in members:
				var mrec: Array = all_edges[meid]
				var mkind: int = mrec[2]
				var mdir: int = dir_to_root[meid]
				if mkind == KIND_LIP:
					if lip_seed.is_empty():
						lip_seed = mrec
					if mdir > 0:
						lf += 1
					else:
						lr += 1
				elif mkind == KIND_OUTER:
					if mdir > 0:
						of += 1
					else:
						orv += 1
				else:
					if mdir > 0:
						sf += 1
					else:
						srv += 1
			var s_tot: int = sf + srv
			if s_tot > 2:
				skin_over_inc += 1
			elif s_tot == 2 and (sf != 1 or srv != 1):
				skin_bad_internal += 1
			var n: int = lf + lr
			if n == 0:
				continue
			var counts := [lf, lr]
			for meid: int in members:
				if int((all_edges[meid] as Array)[2]) == KIND_LIP:
					lip_eid_counts[meid] = counts
			var ka: Vector3i = lip_seed[5]
			var kb: Vector3i = lip_seed[6]
			var ek: Array = [ka, kb] if ka < kb else [kb, ka]
			var o_tot: int = of + orv
			var total_faces: int = n + o_tot + s_tot
			if n > 2:
				over_inc += 1
			if total_faces > 2:
				over_inc_join += 1
			if n == 2:
				inc_two += 1
				if sample_inc2_pts.is_empty():
					sample_inc2_pts = [lip_seed[3], lip_seed[4]]
				if lf != 1 or lr != 1:
					bad_signed_edge += 1
			elif n == 1:
				open_total += 1
				var touches_bevel: bool = bevel_verts.has(ka) or bevel_verts.has(kb)
				if touches_bevel:
					open_bevel += 1
				if o_tot > 0:
					open_outer += 1
					open_outer_keys[ek] = true
					if lf + of != 1 or lr + orv != 1 or s_tot != 0:
						bad_outer_join_winding += 1
				else:
					inner_deg[ka] = int(inner_deg.get(ka, 0)) + 1
					inner_deg[kb] = int(inner_deg.get(kb, 0)) + 1
					if s_tot > 0:
						open_inner += 1
						open_inner_keys[ek] = true
						if lf + sf != 1 or lr + srv != 1:
							bad_inner_join_winding += 1
					else:
						open_non_boundary += 1
						open_unmatched_keys.append(ek)
	var miter_repaired_ok := 0
	var miter_base_keys := {}
	var base_strip_tris: int = open_outer * 6
	for ti: int in range(base_strip_tris, lip_tri_keys.size()):
		var ks: Array = lip_tri_keys[ti]
		var eids: Array = lip_tri_eids[ti]
		for e: int in 3:
			var u: Vector3i = ks[e]
			var v: Vector3i = ks[(e + 1) % 3]
			var ek: Array = [u, v] if u < v else [v, u]
			if bevel_verts.has(u) or bevel_verts.has(v):
				var mc: Array = lip_eid_counts[int(eids[e])]
				if int(mc[0]) == 1 and int(mc[1]) == 1:
					miter_repaired_ok += 1
			elif skin_verts.has(u) and skin_verts.has(v) and not outer_verts.has(u) and not outer_verts.has(v):
				miter_base_keys[ek] = true
	for ek in open_unmatched_keys:
		if miter_base_keys.has(ek):
			open_miter_base += 1
		else:
			open_non_skin_inner += 1
	var odd_inner_verts := 0
	for vk in inner_deg:
		if (int(inner_deg[vk]) & 1) == 1:
			odd_inner_verts += 1
	return {
		"lip_tris": lip_tris,
		"open_total": open_total,
		"open_outer": open_outer,
		"open_inner": open_inner,
		"open_non_boundary": open_non_boundary,
		"open_bevel": open_bevel,
		"open_miter_base": open_miter_base,
		"open_non_skin_inner": open_non_skin_inner,
		"open_outer_keys": open_outer_keys,
		"open_inner_keys": open_inner_keys,
		"sample_inc2_pts": sample_inc2_pts,
		"odd_inner_verts": odd_inner_verts,
		"over_inc": over_inc,
		"over_inc_join": over_inc_join,
		"skin_over_inc": skin_over_inc,
		"inc_two": inc_two,
		"bad_signed_edge": bad_signed_edge,
		"bad_outer_join_winding": bad_outer_join_winding,
		"bad_inner_join_winding": bad_inner_join_winding,
		"bad_skin_join_winding": bad_outer_join_winding + bad_inner_join_winding,
		"skin_bad_internal": skin_bad_internal,
		"miter_repaired_ok": miter_repaired_ok,
		"degen": degen,
		"non_finite": non_finite,
		"bad_winding": bad_winding,
	}
