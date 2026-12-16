extends SceneTree
# Issue 4048 (Ryan, Dec 16 2026: Glasswright wounds "look very cheap and not coherent with the rest of the glasswright
# ship"): the Glasswright (ithar, Wounds V2 kind 4) wound reads as the ship's own blown glass.
#   1. fx_hull keeps the stained-glass emission and the clearcoat round a hole (no soot blackout, no chalk-matte circle),
#      and its coat write is dropped from sources that draw no coat.
#   2. _glass_mouth builds varied cleaved facets, bevelled crystal splinters and snapped canes, all under the skin.
#   3. HOLE and MARK give the glass a vitreous finish, no grey plastic and no grey chip discs.
#   4. The damage plume is thin luminous prism vapour, not opaque grey smoke; other factions are unchanged.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")

var failures := 0
var world: Node3D
var fx: FX


func _init() -> void:
	GUARD.arm(self, "glasswright_wounds_4048_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  PASS " if ok else "  FAIL ") + message)
	if not ok:
		failures += 1


# The text of one shader branch: from its opening line to the first of the given end markers after it.
func _branch(code: String, open: String, close: String) -> String:
	var a := code.find(open)
	if a < 0:
		return ""
	var b := code.find(close, a + open.length())
	return code.substr(a, (b if b >= 0 else code.length()) - a)


func _check_hull() -> void:
	var coat := StandardMaterial3D.new()
	coat.clearcoat_enabled = true
	var dm := HULL.damage_material(coat, Transform3D.IDENTITY, {"count": 0}, 24.0)
	var code: String = dm.shader.code
	_check(not dm.shader.get_shader_uniform_list().is_empty(), "the hull damage shader still parses")
	var glass := _branch(code, "} else if (fx_v2 == 4) {", "} else {")
	_check(not glass.is_empty() and not glass.contains("fx_matte") and not glass.contains("CLEARCOAT *=")
		and not glass.contains("0.82") and glass.contains("CLEARCOAT = max(CLEARCOAT"),
		"fx_v2 4 has its own glass branch: no matte soot, no 0.82 roughness, the coat kept and raised at the lip")
	var keep := code.find("vec3 fx_glass_em = EMISSION;")
	var apply := code.find("EMISSION *= (1.0 - fx_soot)")
	var restore := code.find("EMISSION = fx_glass_em * (1.0 - smoothstep(0.9, 1.0, fx_soot))")
	_check(keep >= 0 and apply > keep and restore > apply,
		"Glasswright stained-glass emission is restored after the soot multiply, kept up to the broken lip")
	_check(code.contains(PLUME_DEATH_TARGET), "the death power fade still finds its emission line")
	_check(code.contains("fx_gcraze = max(fx_gcraze") and code.contains("ALBEDO = mix(ALBEDO, vec3(0.78, 0.83, 0.80)"),
		"a crazed ivory-pearl web replaces the char ring round the hole")
	# The soot fall-off a non-glass faction still uses is untouched.
	_check(code.contains("float fx_matte = max(fx_soot, fx_buckle * 0.75);"), "other factions keep their matte soot round a hole")
	# Every StandardMaterial3D adapts to the one EXTERIOR shader, which draws a coat; the guard only drops the raise
	# from a hand-written source with no CLEARCOAT at all (a write would turn the coat pass on).
	_check(code.contains(HULL.GLASS_COAT_LINE) == HULL.EXTERIOR.contains("CLEARCOAT"),
		"the glass coat raise is written exactly where the source draws a coat")


const PLUME_DEATH_TARGET := "EMISSION *= (1.0 - fx_soot) * clamp(fx_power, 0.0, 1.0)"


func _check_mouth() -> void:
	# A plain box slab, as wounds_v2_check builds it: the hole sits on its top face.
	var bm := BoxMesh.new()
	bm.size = Vector3(24, 6, 8)
	var arr: Array = bm.get_mesh_arrays()
	var faces := PackedVector3Array()
	for i in (arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
		faces.append((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)[i])
	var slab = HULL.new()
	var tm := TriangleMesh.new()
	tm.create_from_faces(faces)
	slab.tm = tm
	slab.L = 24.0
	var total_ok := 0
	var seeds := [5, 11, 23, 37]
	for sd in seeds:
		var e = BREACH.place_hole(slab, Vector3(0, 3, 0), Vector3.UP, 1.0, float(sd), "ithar")
		if e.facets <= 2:
			_check(false, "seed %d: the Glasswright hole is a faceted pane cut" % sd)
			continue
		var pt = BREACH.Part.new()
		var r := RandomNumberGenerator.new()
		r.seed = sd
		BREACH.dress(slab, pt, e, r)
		var normals := {}
		var shard_tris := 0
		var cane_tris := 0
		var seam := 0
		var below := true
		var clear := true
		for k in range(0, pt.pos.size(), 3):
			var a: Vector3 = pt.pos[k]
			var b: Vector3 = pt.pos[k + 1]
			var c: Vector3 = pt.pos[k + 2]
			var col: Color = pt.col[k]
			for v in [a, b, c]:
				below = below and (v - e.c).dot(e.n) <= 1e-3 and Vector2(v.x - e.c.x, v.z - e.c.z).length() <= e.R * 1.6
			if is_equal_approx(col.b, BREACH.GLASS_SEAM):
				seam += 1
			elif is_equal_approx(col.b, 0.75) and is_equal_approx(col.r, BREACH.PART_LIP):
				shard_tris += 1
			elif is_equal_approx(col.b, BREACH.GLASS_CANE):
				cane_tris += 1
			elif col.b == 0.0:
				var nm: Vector3 = pt.nrm[k]
				normals[Vector3i(roundi(nm.x * 12.0), roundi(nm.y * 12.0), roundi(nm.z * 12.0))] = true
			for direction in [Vector3.ZERO, e.t1, -e.t1, e.t2, -e.t2]:
				var centre: Vector3 = e.c + direction * e.R * 0.22
				clear = clear and Geometry3D.segment_intersects_triangle(centre + e.n * e.R, centre - e.n * e.cut, a, b, c) == null
		# The old cone had one normal per facet and row (5 rows): cleaved facets turn far more ways.
		var varied: bool = normals.size() >= e.facets * 6
		var ok: bool = varied and shard_tris >= e.facets * 2 * 12 and cane_tris > 0 and seam >= e.facets * 4 and below and clear
		if ok:
			total_ok += 1
		print("    seed %d: facets %d, %d distinct wall normals, %d crystal tris, %d cane tris, %d seam tris, below %s, clear %s"
			% [sd, e.facets, normals.size(), shard_tris, cane_tris, seam, str(below), str(clear)])
	_check(total_ok == seeds.size(), "_glass_mouth builds varied cleaved facets, bevelled crystal splinters and snapped canes, under the skin with the centre clear")


func _check_shaders() -> void:
	var hole := _branch(SH.HOLE, "// Issue 4048 (Ryan, Dec 16 2026: \"very cheap", "em_hdr = vec3(0.0);")
	var vitreous := not hole.is_empty()
	var re := RegEx.create_from_string("rough = ([0-9.]+);")
	for m in re.search_all(hole):
		vitreous = vitreous and float(m.get_string(1)) <= 0.22
	var mix_re := RegEx.create_from_string("rough = mix\\(([0-9.]+), ([0-9.]+), vC.g\\);")
	var mm := mix_re.search(hole)
	vitreous = vitreous and mm != null and float(mm.get_string(1)) <= 0.22 and float(mm.get_string(2)) >= 0.06
	_check(vitreous and not hole.contains(": 0.65;") and hole.contains("vec3 pearl = vec3(0.78, 0.83, 0.80);")
		and hole.contains("bool cane = dress > 0.35 && dress < 0.4;") and hole.contains("gfres"),
		"HOLE glass: vitreous 0.06 to 0.22, ivory-pearl sections and canes, Fresnel prism facets, no 0.65 grey plastic")
	var mark := _branch(SH.MARK, "} else if (wound_v2 == 4) {", "} else if (wound_v2 == 5) {")
	_check(not mark.is_empty() and not mark.contains("v2_rim_metal * 0.55") and mark.contains("float fork = v2rays(")
		and mark.contains("float arc =") and mark.contains("hs = 0.0;") and mark.contains("vec2 vc = v2cells(q / R * 3.0 + seed);"),
		"MARK glass: branching craze rays and ring arcs in pale pearl, no grey chip discs, no soot")


func _ship(faction: String):
	var body := Node3D.new()
	world.add_child(body)
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	part.mesh = box
	part.material_override = StandardMaterial3D.new()
	body.add_child(part)
	fx.add_ship(faction, body, {"faction": faction, "cls": "Cruiser", "meshes": [part], "shielded": false})
	var ship = fx.ship(faction)
	ship.wounds_v2 = true
	return ship


func _check_plume() -> void:
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "death_story": "on", "shake": 0.0})
	var glass = _ship("ithar")
	var sun = _ship("voidsworn")
	for form in [PLUME.Form.WOUND, PLUME.Form.VENT, PLUME.Form.DENT]:
		var g := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 4.0, form, glass.fac, 0.0, "g%d" % form, glass._plume_glow(), glass._plume_profile())
		var v := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 4.0, form, sun.fac, 0.0, "v%d" % form, sun._plume_glow(), sun._plume_profile())
		var gm := g.material_override as ShaderMaterial
		var vm := v.material_override as ShaderMaterial
		var sheath: Vector3 = gm.get_shader_parameter("colour_sheath")
		var dims: Vector2 = gm.get_shader_parameter("dimensions")
		var vdims: Vector2 = vm.get_shader_parameter("dimensions")
		var gp = gm.get_shader_parameter("sheath_prism")
		var vp = vm.get_shader_parameter("sheath_prism")
		_check(float(gm.get_shader_parameter("density")) <= 0.31 and float(gp if gp != null else 0.0) > 0.3
			and minf(sheath.x, minf(sheath.y, sheath.z)) > 0.6 and sheath.z >= sheath.x
			and float(gm.get_shader_parameter("core_power")) == 0.0 and dims.x < vdims.x,
			"form %d: Glasswright vapour is thin (density %.2f), fine, luminous pearl %s with a prism shimmer, and never burns"
			% [form, float(gm.get_shader_parameter("density")), str(sheath)])
		_check(float(vp if vp != null else 0.0) == 0.0 and float(vm.get_shader_parameter("density")) >= 0.42,
			"form %d: the Sunward plume is unchanged (no prism, its own density)" % form)
		g.free()
		v.free()
	fx.release()
	world.free()


func _run() -> void:
	_check_hull()
	_check_mouth()
	_check_shaders()
	_check_plume()
	FX.clear_static()
	print("GLASSWRIGHT_WOUNDS_4048 failures=", failures)
	quit(1 if failures else 0)
