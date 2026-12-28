extends SceneTree
# Refs #4881. Follow a real cut from the planned tear to the exact edge, then through card retirement.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const VFX := preload("res://fx/fx_death_vfx.gd")
var failures := 0
var materials: Array[WeakRef] = []


func _init() -> void:
	GUARD.arm(self, "pt10_sunward_death_024_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("ok " if ok else "FAIL ") + label)
	failures += int(not ok)


# Sample the live shader's two colour mixes across the whole heat range, including both knees.
func _thermal_curve(mat: ShaderMaterial) -> bool:
	var code := mat.shader.code
	if not code.contains("vec3 flame = ") or not code.contains("flame = mix(flame,"): return false
	var body := code.get_slice("vec3 flame = ", 1).get_slice(";", 0)
	var core := code.get_slice("flame = mix(flame,", 1).get_slice(";", 0)
	var expr := Expression.new()
	var curve := ("mix(" + body + "," + core).replace("mix(", "lerp(").replace("vec3(", "Vector3(")
	if expr.parse(curve, ["heat", "mid_col"]) != OK: return false
	var mid: Vector3 = mat.get_shader_parameter("mid_col")
	var prev := Vector3.ZERO
	for i in 101:
		var c: Vector3 = expr.execute([i / 100.0, mid])
		if i == 0 and not (c.x > c.y * 2.0 and c.y > c.z): return false
		if i > 0 and (c.y < prev.y or c.z < prev.z or c.distance_to(prev) > 0.07): return false
		prev = c
	return prev.min_axis_index() == Vector3.AXIS_Z and prev.z > 0.8


func _check_mask(code: String) -> void:
	var band := code.get_slice("if (molten) {", 1).get_slice("float wig", 0)
	var cutoff := band.find("if (abs(across) >= 0.5) { return vec3(0.0); }")
	_check(band.contains("float across = dot(cut_p - at, axis) / (w * 8.0);")
		and cutoff >= 0 and cutoff < band.find("return molten_seam("), "planned heat stops four widths from the cut")
	_check(code.get_slice("float seam_u(", 1).get_slice("}", 0).contains("2.0 * max(half_span, 0.001)"),
		"a zero span cannot divide the mask coordinates by zero")
	# At camera 170 a 6.1 unit beam occupies about 47 px. Six repeats would select mip 7, one row tall.
	var mask := Image.load_from_file(ProjectSettings.globalize_path(FX.SEAM_ART))
	var clear_edges := true
	for x in mask.get_width():
		for y in 4: # mip 2 combines four source rows per texel
			if mask.get_pixel(x, y).a > 0.0 or mask.get_pixel(x, mask.get_height() - 1 - y).a > 0.0:
				clear_edges = false
	_check(clear_edges and mask.get_height() / 4.0 >= 32.0
		and code.get_slice("vec3 molten_seam(", 1).get_slice("}", 0).contains("textureLod(seam_art, uv, 2.0)"),
		"molten sampling retains at least 32 rows and transparent edges at battle distance")


func _check_reuse(fx, s) -> void:
	var fire := DEATH._seam_card(fx, s, Vector3.ZERO, Vector3.UP, "cruiser", 0.5, Transform3D.IDENTITY,
		null, "seam_secondary", 0, 0.4)
	var mat := fire.material_override as ShaderMaterial
	_check(mat.get_shader_parameter("sunward_fire") == true, "Sunward seam card carries heat before release")
	fx.free_picture(weakref(fire), fire.get_meta("pic_gen", 0))
	var arc := VFX.emit_meridian_blast(fx, null, Vector3.ZERO, Vector3.RIGHT, fx.now, 1.0, 12.0, 1.0, true)
	_check(arc == fire and arc.material_override == mat and arc.get_meta("death_vfx_asset", "") == "death_meridian_arc_blast"
		and mat.get_shader_parameter("sunward_fire") != true, "Meridian takes the same card without Sunward heat")
	fx.free_picture(weakref(arc), arc.get_meta("pic_gen", 0))


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "seed": 4881, "death_story": "strain"})
	fx.kill_slowmo = false
	var hull := Node3D.new()
	world.add_child(hull)
	var skin := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	box.subdivide_width = 23
	skin.mesh = box
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = ImageTexture.create_from_image(Image.create_empty(8, 8, false, Image.FORMAT_RGBA8))
	skin.set_surface_override_material(0, paint)
	hull.add_child(skin)
	hull.set_meta("voidsworn_destruct", {"version": 1, "seams": [{"p": [2, 0, 0], "n": [1, 0, 0]}]})
	fx.add_ship("test", hull, {"faction": "sunward", "cls": "Cruiser", "size": 1.0, "shielded": false})
	var s = fx.ship("test")
	while not s.get_meta("cut_job", {}).get("built", false):
		fx.step(1.0 / 60.0)
		await process_frame
	var piece: Dictionary = s.get_meta("cut_job", {}).out[0]
	s.set_meta("breakup_force", "two")
	fx.death("test", "blast")
	var plan := skin.material_overlay as ShaderMaterial
	_check(plan.get_shader_parameter("molten") == true and plan.shader.code.contains("!molten")
		and plan.shader.code.contains("return molten_seam(uv, open)"),
		"planned tear heats in place without strain hairlines")
	# Withhold the cutter output until the planned glow is live, then release the real edges.
	var edges: PackedVector3Array = piece["tell_edges"]
	piece.erase("tell_edges")
	for i in 22: fx.step(1.0 / 60.0)
	var span: Vector2 = plan.get_shader_parameter("open_a")
	_check(fx.now > span.x and fx.now < span.y and skin.material_overlay == plan and not s.has_meta("death_tell_mesh")
		and plan.get_shader_parameter("tear_gain") != 0.0, "planned tear stays active while waiting for the cut")
	_check_mask(plan.shader.code)
	piece["tell_edges"] = edges
	var cached: ShaderMaterial = fx.dstate.tear_mat
	fx.dstate.erase("tear_mat")
	fx.step(1.0 / 60.0)
	_check(not s.has_meta("death_tell_mesh") and skin.material_overlay == plan
		and plan.get_shader_parameter("tear_gain") != 0.0, "missing strip material leaves the planned tear visible")
	fx.dstate.tear_mat = cached
	fx.step(1.0 / 60.0)
	var tell := s.get_meta("death_tell_mesh", false) as MeshInstance3D
	var seam := tell.material_override as ShaderMaterial
	_check(seam.shader.code.contains("if (!edge_strip && open_b.x >= 0.0)"), "exact strip cannot draw a second plan")
	_check(tell.mesh == piece.get("tell_mesh") and tell.global_transform.is_equal_approx(s.xf())
		and plan.get_shader_parameter("tear_gain") == 0.0, "cutter mesh follows hull and replaces plan")
	_check(seam.shader == fx.dstate.tear_mat.shader and seam.get_shader_parameter("edge_strip") == true
		and seam.get_shader_parameter("open_a") == plan.get_shader_parameter("open_a")
		and seam.get_shader_parameter("centre") == plan.get_shader_parameter("centre")
		and seam.shader.code.contains("seam_u(VERTEX)") and plan.shader.code.contains("seam_u(cut_p)")
		and not seam.shader.code.get_slice("float seam_u(", 1).get_slice("}", 0).contains("scene_t")
		and seam.shader.code.contains("smoothstep(span.x, max(span.y, span.x + 0.001), scene_t)")
		and seam.shader.code.contains("edge_strip ? molten_seam(UV, open_a)") and seam.get_shader_parameter("seam_art") != null,
		"exact seam shares heat ramp without a travelling front")
	materials.assign([weakref(plan), weakref(seam)])
	plan = null
	seam = null
	var seen := {}
	var anchored := 0
	var slipped := false
	var rng := RandomNumberGenerator.new()
	rng.seed = 4881
	for i in 240:
		if is_instance_valid(tell):
			hull.rotate_y(rng.randf_range(-0.02, 0.02))
			hull.position += Vector3.RIGHT * rng.randf_range(-0.1, 0.1)
		fx.step(rng.randf_range(0.01, 0.025))
		await process_frame
		if is_instance_valid(tell):
			if tell.mesh != piece.get("tell_mesh") or not tell.global_transform.is_equal_approx(s.xf()): slipped = true
			anchored += 1
		for card in fx.find_children("*", "MeshInstance3D", true, false):
			var role: String = card.get_meta("death_vfx_role", "")
			if role not in ["tell_seam_pop", "magazine_pop", "seam_break_blast"] or seen.has(role): continue
			var m := card.material_override as ShaderMaterial
			if seen.is_empty(): _check(_thermal_curve(m), "smooth orange to amber to white thermal ramp")
			materials.append(weakref(m))
			seen[role] = [card, card.get_meta("pic_gen", 0)]
			_check(m.get_shader_parameter("sunward_fire") == true and m.get_shader_parameter("flow_range_uv") > 0.0
				and m.get_shader_parameter("baked_palette") == true
				and (role != "tell_seam_pop" or is_equal_approx(m.get_shader_parameter("lifetime"), 0.24))
				and m.shader.code.contains("mix(fire_body(ua, a), fire_body(ub, b), blend)") and m.shader.code.contains("flame * gain")
				and m.shader.code.contains("max(min(0.06, lifetime * 0.24), 0.001)") and m.get_shader_parameter("heat_hold") <= 0.25
				and m.get_shader_parameter("lifetime") <= 0.7, role + " uses flowing thermal fire within flame limits")
	_check(anchored > 30 and not slipped, "seam stays on the same edges across %d changing poses" % anchored)
	_check(seen.size() == 3 and not is_instance_valid(tell) and skin.material_overlay == null, "split retires both tells")
	for row: Array in seen.values():
		_check(not is_instance_valid(row[0]) or not row[0].get_meta("pic_live", true)
			or row[0].get_meta("pic_gen", 0) != row[1], "flame freed or returned to pool")
		if is_instance_valid(row[0]) and not row[0].get_meta("pic_live", true):
			_check(row[0].material_override.get_shader_parameter("sunward_fire") != true, "pool clears Sunward heat")
	_check_reuse(fx, s)
	fx.release()
	world.free()
	await process_frame
	_check(materials.all(func(ref): return ref.get_ref() == null), "no retained tell or flame materials")
	quit(mini(failures, 1))
