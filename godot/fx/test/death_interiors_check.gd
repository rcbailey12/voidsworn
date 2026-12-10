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
	_chorus_cap()
	_chorus_cap_chord()
	_chorus_cap_lobe_gap()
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
		var pc := {"authored": true, "L": 14.5, "cap_loops": 0, "cap_fallbacks": 0, "faction": "voidsworn"}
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
	var slag := DEATH._slag_material({"faction": "voidsworn"})
	var metal := DEATH._slag_material({"faction": "corsair"})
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
	var wound := BREACH.wound_of("voidsworn")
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
	lamp_inst.free()
	source.emission_enabled = false
	var wall := HULL.interior_material_v2(source, Transform3D.IDENTITY, {}, wound, 14.5, 1.0)
	_check(wall.get_shader_parameter("fixture_floor") == null or float(wall.get_shader_parameter("fixture_floor")) == 0.0,
		"a wall with no emission map never glows on a wreck")
	# Issue 2966 r6: torn plate wears the hull finish only where the faction names its plate tone (Sunward this run).
	var slag := ShaderMaterial.new()
	_check(HULL.bind_plate(slag, "voidsworn") and slag.get_shader_parameter("plate_grain") != null, "Sunward torn plate binds the hull grain")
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
	_check(not HULL.bind_plate(ShaderMaterial.new(), "hegemony"), "a faction without wound.plate keeps its old torn plate")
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
		"authored": true, "faction": "hegemony", "L": 20.0, "cap_kind": DEATH.CAP_METAL}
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
	var room := HULL.interior_material_v2(mat, Transform3D.IDENTITY, {}, BREACH.wound_of("hegemony"), 20.0, 1.0)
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
		"cap_kind": DEATH.CAP_GLASS if faction == "ithar" else DEATH.CAP_METAL}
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
	if faction == "ithar":
		_check(open.front > 0.50 and open.front < 0.90, "glass panes cover most of the mouth without closing it")
	var solid_wall := _measure(_flat_wall(), plane, finish, false)
	_check(solid_wall.counts[0] == 0 and solid_wall.counts[4] == 0 and solid_wall.front == 0.0,
		faction + ": a painted flat cross-section cannot deliver the layer coverage")
	var tile := _tile_score(finish, false)
	if faction == "hegemony":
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
