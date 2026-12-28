extends SceneTree
# Refs #4906. Exercise live overlays and both card banks. No renderer or imported scene is needed.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const VFX := preload("res://fx/fx_death_vfx.gd")
const CORE := preload("res://fx/layers/core.gd")
const LOOK := preload("res://fx/faction_look.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const FLEETS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
var failures := 0


# Run the shader math with a uniform mask. Any difference along the cut then comes from a travelling front.
class Probe extends "res://tools/ci/vertex_probe.gd":
	var samples := 0

	func _call(name: String, a: Array) -> Variant:
		match name:
			"dot": return a[0].dot(a[1])
			"textureLod":
				if a[0] == "seam" and a[2] == 2.0: samples += 1
				return Vector4.ONE
		return super(name, a)

	func line(point: Vector3, time: float) -> Variant:
		env["cut_p"] = point
		env["scene_t"] = time
		return _call("tear_line", [env.cut_at, env.cut_axis, env.open_a, 0.01])

	func expression(code: String, prefix: String) -> Variant:
		if not code.contains(prefix): return null
		return _value(_tokens(code.get_slice(prefix, 1).get_slice(";", 0)))


func _init() -> void:
	GUARD.arm(self, "pt10_global_death_fx_parity_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("ok " if ok else "FAIL ") + label)
	failures += int(not ok)


func _rgb(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


func _plan(m: ShaderMaterial) -> bool:
	var code := m.shader.code
	if code.contains("texture(seam_art") or not code.contains("textureLod(seam_art, uv, 2.0)"): return false
	var p := Probe.new(m, {"seam_art": "seam", "fx_calm": 0.0})
	var span: Vector2 = p.env.open_a
	var at: Vector3 = p.env.cut_at
	var side: Vector3 = p.env.grow * p.env.half_span * 0.85
	var edge: Vector3 = p.env.cut_axis * p.env.width * 4.0
	var mid := (span.x + span.y) * 0.5
	var left: Variant = p.line(at - side, mid)
	var right: Variant = p.line(at + side, mid)
	var full: Variant = p.line(at, span.y)
	return left is Vector3 and left == right and left.length() > 0.0 and full.length() > left.length() \
		and p.line(at, span.x) == Vector3.ZERO and p.line(at - edge, mid) == Vector3.ZERO \
		and p.line(at + edge, mid) == Vector3.ZERO and p.line(at + edge * 2.0, mid) == Vector3.ZERO \
		and p.samples == 3 and p.trouble.is_empty()


func _tell(fx: FX, s) -> void:
	var id: String = s.faction
	var tl := DEATH.DeathTimeline.new(true, 1, "cruiser")
	s.set_meta("death_timeline", tl)
	s.set_meta("death_start", fx.now)
	var seeds := PackedVector3Array([Vector3.LEFT, Vector3.RIGHT])
	if id != "chorus": DEATH._strain_begin(fx, s, fx.now, tl, seeds, [])
	DEATH._tell(fx, s, fx.now, tl, "blast", seeds)
	var plan := s.meshes[0].material_overlay as ShaderMaterial
	if id == "glasswrights":
		_check(plan == null and not s.has_meta("death_exact_tell"), "glass keeps its own pane web")
		return
	_check(plan != null and plan.get_shader_parameter("seam_art") == load(FX.SEAM_ART) and _plan(plan),
		id + " heats both ends in place at mip 2 and stops at four widths")
	var rim := MERIDIAN.TELL if id == "meridian" else DEATH.dcol(s, "rim", LOOK.core(id))
	var tip := MERIDIAN.TIP if id == "meridian" else LOOK.core(id).lerp(Color.WHITE, 0.58)
	_check(plan.get_shader_parameter("ember") == _rgb(rim) and plan.get_shader_parameter("tip") == _rgb(tip),
		id + " keeps its own rim and tip")
	if id not in ["sunward", "meridian"]: return
	var edges := PackedVector3Array([Vector3.FORWARD, Vector3.BACK])
	DEATH._show_exact_tell(fx, s, {"out": [{"tell_edges": edges}]})
	var strip := s.get_meta("death_tell_mesh", false) as MeshInstance3D
	var m := strip.material_override as ShaderMaterial
	_check(s.has_meta("death_exact_tell") and m.shader == fx.dstate.tear_mat.shader
		and plan.get_shader_parameter("fx_strain_k").x == 0.0
		and m.get_shader_parameter("edge_strip") == true and plan.get_shader_parameter("tear_gain") == 0.0
		and m.get_shader_parameter("open_a") == plan.get_shader_parameter("open_a")
		and m.get_shader_parameter("centre") == plan.get_shader_parameter("centre")
		and m.get_shader_parameter("tip_col") == _rgb(tip) and m.get_shader_parameter("pigment") == _rgb(rim)
		and (id != "meridian" or m.get_shader_parameter("lift_px") == MERIDIAN.TELL_LIFT_PX),
		id + " exact edge replaces the plan with the same ramp and colours")


func _entry(m: ShaderMaterial, flame: bool) -> bool:
	var code := m.shader.code
	var p := Probe.new(m, {})
	if p.expression(code, "bool smooth_fire = ") != flame: return false
	if flame and (p.env.flow_range_uv <= 0.0 or code.count("if (smooth_fire)") != 2
			or not code.contains("mix(fire_body(ua, a), fire_body(ub, b), blend)")
			or not code.contains("thick = mix(thick, body, 0.52)") or not code.contains("-dFdx(thick.r)")):
		return false
	var last := -1.0
	for i in 5:
		p.env.t = i * 0.015
		p.env.age = p.env.t / p.env.lifetime
		p.env.baked_palette = true
		var alpha: Variant = p.expression(code, "float fade_in = ")
		if not alpha is float or alpha <= last or (i == 0 and alpha != 0.0): return false
		p.env.baked_palette = false
		if p.expression(code, "float fade_in = ") != alpha: return false
		last = alpha
	return p.trouble.is_empty() and last == 1.0 and code.contains("ALPHA = clamp(alpha * fade_in, 0.0, 1.0)")


func _card(fx: FX, id: String) -> MeshInstance3D:
	var s = fx.ship(id)
	if id == "chorus":
		return VFX.emit_chorus_rupture(fx, s, Vector3.ZERO, Vector3.UP, fx.now, 2.0)
	return DEATH._seam_card(fx, s, Vector3.ZERO, Vector3.UP, "cruiser", 0.6, s.xf(), null, "seam_blast", 1, 0.5)


func _matches(m: ShaderMaterial, id: String) -> bool:
	var asset := VFX.asset_for_faction(id)
	var spec := VFX.spec(asset)
	var normal: Variant = load(VFX.tex_path(asset, "normal")) if spec.has_normal else null
	return spec.faction == id and m.get_shader_parameter("atlas") == load(VFX.tex_path(asset, "color")) \
		and m.get_shader_parameter("motion") == load(VFX.tex_path(asset, "flow")) \
		and m.get_shader_parameter("thickness") == load(VFX.tex_path(asset, "thickness")) \
		and m.get_shader_parameter("use_normal_map") == spec.has_normal and m.get_shader_parameter("normal_map") == normal \
		and m.get_shader_parameter("baked_palette") == true and m.get_shader_parameter("self_lit") == (id == "meridian") \
		and m.get_shader_parameter("organic_mode") == (1.0 if id == "chorus" else 0.0) \
		and m.get_shader_parameter("soft_flash") == 1.0 and m.get_shader_parameter("intensity") <= spec.calm_power \
		and m.get_shader_parameter("arc_core") == spec.get("arc_core", Vector3.ONE) \
		and m.get_shader_parameter("arc_corona") == spec.get("arc_corona", Vector3.ONE) \
		and (m.get_shader_parameter("sunward_fire") == true) == (id == "sunward") \
		and m.get_shader_parameter("flow_range_uv") == spec.flow_range_uv \
		and m.get_shader_parameter("mid_col") == (null if id == "chorus" else _rgb(LOOK.core(id))) \
		and m.get_shader_parameter("mode") == (null if id == "chorus" else CORE._mode(id, true))


func _pairs(fx: FX, id: String) -> void:
	for next: String in FLEETS:
		var a := _card(fx, id)
		var m := a.material_override as ShaderMaterial
		fx.free_picture(weakref(a), a.get_meta("pic_gen", 0))
		var b := _card(fx, next)
		_check(a == b and b.material_override == m and b.get_meta("pic_key", "") == "death_vfx" and _matches(m, next),
			id + " -> " + next + " reuses one clean card")
		fx.free_picture(weakref(b), b.get_meta("pic_gen", 0))


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "seed": 4906, "death_story": "strain"})
	var colours := {}
	for id: String in FLEETS:
		var hull := Node3D.new()
		world.add_child(hull)
		var skin := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(20, 3, 5)
		skin.mesh = box
		skin.set_surface_override_material(0, StandardMaterial3D.new())
		hull.add_child(skin)
		fx.add_ship(id, hull, {"faction": id, "cls": "Cruiser", "meshes": [skin], "cut_on_arrival": false})
		var s = fx.ship(id)
		_tell(fx, s)
		colours[LOOK.core(id)] = true
		var fire := id in ["sunward", "hullbreakers"]
		var card := _card(fx, id)
		var m := card.material_override as ShaderMaterial
		_check(_entry(m, fire), id + " smooth entry and only flowing fire gets broad relief")
		fx.free_picture(weakref(card), card.get_meta("pic_gen", 0))
		if id == "chorus": continue
		# Meridian hits and deaths draw the same atlas from the self-resetting core bank.
		var hit: MeshInstance3D
		if id == "meridian":
			CORE.hit_body(fx, s, Vector3.ZERO, Vector3.UP, fx.now, 0.3, 80.0, false, 2.0, Color.WHITE, false)
			hit = fx.get_node("fx_staged_body")
			_check(hit.material_override.get_shader_parameter("hit_card") == true, "impact keeps its own timing")
			fx.free_picture(weakref(hit), hit.get_meta("pic_gen", 0))
		CORE.death_body(fx, s, Vector3.ZERO, Vector3.UP, fx.now, "cruiser", true)
		var body := fx.get_node("fx_death_core") as MeshInstance3D
		m = body.material_override
		if hit: _check(body == hit and m.get_shader_parameter("hit_card") == false, "reuse clears impact timing")
		_check(_entry(m, fire) and m.get_shader_parameter("metal_fire") == fire
			and m.get_shader_parameter("soft_flash") == 1.0 and m.get_shader_parameter("intensity") <= 1.0
			and m.get_shader_parameter("heat_hold") <= 0.25 and m.get_shader_parameter("lifetime") <= 0.70,
			id + " core stays soft inside the flame limits")
		fx.free_picture(weakref(body), body.get_meta("pic_gen", 0))
	_check(colours.size() == FLEETS.size(), "six distinct damage colours")
	fx.reduce_flashing = true
	for id: String in FLEETS: _pairs(fx, id)
	fx.release()
	world.free()
	await process_frame
	print("PT10_GLOBAL_DEATH_FX_PARITY failures=%d" % failures)
	quit(mini(failures, 1))
