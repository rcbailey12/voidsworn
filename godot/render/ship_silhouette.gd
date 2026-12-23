extends RefCounted
# Issue 4340 (Refs #4255): shadowless shared-mesh Godot 4.5+ stencil proxy for occluded
# ship silhouettes. Attaches on demand only to the active selected or targeted ship,
# never mutating the hull's own material_override, material_overlay, surface overrides,
# or next_pass (which fx_death.gd and fx_breach.gd own).
#
# Two-pass custom stencil_mode shaders sharing one stencil ref (MSAA 4x safe):
#   Pass 1 (writer, priority 120): normal depth test against planets, stations, and
#     asteroids, invisible (ALPHA = 0.0, blend_mix, depth_draw_never), stamping
#     STENCIL_REF on every visible ship pixel.
#   Pass 2 (reader, priority 121, linked as Pass 1 next_pass): depth_test_disabled,
#     stencil_mode read, write, compare_not_equal, STENCIL_REF. Draws only where Pass 1
#     failed depth (occluded behind a blocker) and stamps STENCIL_REF on pass so
#     overlapping multi-part hull sub-meshes never double-blend.
#
# Holds zero GPU statics: shaders are cached via shader_keep.gd (cleared by static_caches.gd).

const SKEEP := preload("res://render/shader_keep.gd")
const LINE_STYLE := preload("res://render/line_style.gd")
const STAGE_IN := preload("res://render/stage_in.gd")

const STENCIL_REF := 42
const PASS1_PRIORITY := 120
const PASS2_PRIORITY := 121
const PROXY_NAME := &"fx_silhouette_proxy"
const PROXY_META := &"fx_silhouette_proxy"
const BODY_ALPHA := 0.20
const RIM_ALPHA := 0.52
const PULSE_AMP := 0.08
const PULSE_SPEED := 1.6
const DEFAULT_SELECT_COLOR: Color = LINE_STYLE.ROLE["select"]
const DEFAULT_TARGET_COLOR: Color = LINE_STYLE.ROLE["target"]

const WRITER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
stencil_mode write, compare_always, 42;
void vertex() {
	// Perspective-invariant view-space depth bias eliminates 1-ULP Z-fighting against
	// the hull's own opaque depth pass without shifting projected screen pixels.
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	if (PROJECTION_MATRIX[3][3] < 0.5) {
		vp.xyz *= 0.9995;
	} else {
		vp.z += 0.01;
	}
	POSITION = PROJECTION_MATRIX * vp;
}
void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
"""

const READER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, depth_test_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
stencil_mode read, write, compare_not_equal, 42;
uniform vec3 tint : source_color = vec3(0.32, 0.94, 0.77);
uniform float body_alpha = 0.20;
uniform float rim_alpha = 0.52;
uniform float fade = 1.0;
uniform float pulse_amp = 0.0;
uniform float pulse_speed = 1.6;
void fragment() {
	float nlen = length(NORMAL);
	vec3 n = nlen > 0.0001 ? NORMAL / nlen : vec3(0.0, 0.0, 1.0);
	float vlen = length(VIEW);
	vec3 v = vlen > 0.0001 ? VIEW / vlen : vec3(0.0, 0.0, 1.0);
	float facing = abs(dot(n, v));
	float one_minus = clamp(1.0 - facing, 0.0, 1.0);
	float edge = one_minus * one_minus;
	float breath = 1.0 + pulse_amp * sin(TIME * pulse_speed);
	float alpha = clamp(mix(body_alpha, rim_alpha, edge) * breath * fade, 0.0, 1.0);
	ALBEDO = tint * mix(0.85, 1.18, edge);
	ALPHA = alpha;
}
"""

var _entries: Array[Dictionary] = []
var _by_src := {}
var _pass1_mat: ShaderMaterial = null
var _pass2_mat: ShaderMaterial = null
var _tint: Color = DEFAULT_SELECT_COLOR
var _fade := 1.0
var _reduce_motion := false
var _visible := true


static func writer_shader() -> Shader:
	return SKEEP.of(WRITER_SHADER, "ship_silhouette_writer")


static func reader_shader() -> Shader:
	return SKEEP.of(READER_SHADER, "ship_silhouette_reader")


static func warm_shaders() -> Array[Shader]:
	var out: Array[Shader] = [writer_shader(), reader_shader()]
	return out


static func tactical_tint(col: Color) -> Color:
	return Color(
		clampf(col.r, 0.0, 1.0),
		clampf(col.g, 0.0, 1.0),
		clampf(col.b, 0.0, 1.0),
		clampf(col.a, 0.0, 1.0)
	)


static func make_materials(col := DEFAULT_SELECT_COLOR, reduce_motion := false, alpha := 1.0) -> Array[ShaderMaterial]:
	var c := tactical_tint(col)
	var pass2 := ShaderMaterial.new()
	pass2.resource_name = "ship_silhouette_reader"
	pass2.shader = reader_shader()
	pass2.render_priority = PASS2_PRIORITY
	pass2.set_shader_parameter("tint", Vector3(c.r, c.g, c.b))
	pass2.set_shader_parameter("body_alpha", BODY_ALPHA)
	pass2.set_shader_parameter("rim_alpha", RIM_ALPHA)
	pass2.set_shader_parameter("fade", clampf(alpha, 0.0, 1.0))
	pass2.set_shader_parameter("pulse_amp", 0.0 if reduce_motion else PULSE_AMP)
	pass2.set_shader_parameter("pulse_speed", PULSE_SPEED)

	var pass1 := ShaderMaterial.new()
	pass1.resource_name = "ship_silhouette_writer"
	pass1.shader = writer_shader()
	pass1.render_priority = PASS1_PRIORITY
	pass1.next_pass = pass2

	var out: Array[ShaderMaterial] = [pass1, pass2]
	return out


static func make_warm_proxy(mesh: Mesh = null) -> MeshInstance3D:
	var mats := make_materials(DEFAULT_SELECT_COLOR, true, 1.0)
	var warm := MeshInstance3D.new()
	warm.name = "fx_silhouette_warm"
	warm.mesh = mesh if mesh != null else STAGE_IN._triangle(Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL)
	warm.material_override = mats[0]
	warm.material_overlay = null
	warm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	warm.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	warm.layers = STAGE_IN.BIT
	warm.set_meta(&"pipeline_warm", true)
	warm.set_meta(PROXY_META, true)
	return warm


# Skip fx_* helpers, breach cutaways, damage overlays, sealed interior rooms, and invalid nodes.
static func is_eligible_mesh(raw: Variant) -> bool:
	if not (raw is MeshInstance3D) or not is_instance_valid(raw):
		return false
	var mi := raw as MeshInstance3D
	if mi.is_queued_for_deletion() or mi.mesh == null:
		return false
	var n := String(mi.name)
	if n.begins_with("fx_") or n == "interior_rooms":
		return false
	if mi.has_meta(PROXY_META) or mi.has_meta("fx_sealed_interior") or mi.has_meta("fx_breach_cutaway") \
			or mi.has_meta("fx_damage_inside") or mi.has_meta("fx_damage_marks"):
		return false
	return true


func attach(source_meshes: Array, col := DEFAULT_SELECT_COLOR, reduce_motion := false, alpha := 1.0, shown := true) -> void:
	_tint = tactical_tint(col)
	_reduce_motion = reduce_motion
	_fade = clampf(alpha, 0.0, 1.0)
	_visible = shown
	if _pass1_mat == null or _pass2_mat == null:
		var mats := make_materials(_tint, _reduce_motion, _fade)
		_pass1_mat = mats[0]
		_pass2_mat = mats[1]
	else:
		_apply_uniforms(true)
	sync(source_meshes, _visible, _fade, _reduce_motion)


func sync(source_meshes: Array, shown := true, alpha := 1.0, reduce_motion := false) -> void:
	if _pass1_mat == null or _pass2_mat == null:
		return
	var next_fade := clampf(alpha, 0.0, 1.0)
	var changed_uniforms := false
	if not is_equal_approx(_fade, next_fade):
		_fade = next_fade
		changed_uniforms = true
	if _reduce_motion != reduce_motion:
		_reduce_motion = reduce_motion
		changed_uniforms = true
	_visible = shown and _fade > 0.001
	if changed_uniforms:
		_apply_uniforms(false)

	var wanted := {}
	for raw in source_meshes:
		if not is_eligible_mesh(raw):
			continue
		var src := raw as MeshInstance3D
		wanted[src.get_instance_id()] = src

	for i in range(_entries.size() - 1, -1, -1):
		var entry: Dictionary = _entries[i]
		var src_id := int(entry["src_id"])
		var proxy: MeshInstance3D = entry["proxy"] as MeshInstance3D
		if not wanted.has(src_id):
			_free_proxy(proxy, false)
			_by_src.erase(src_id)
			_entries.remove_at(i)
			continue
		var src: MeshInstance3D = wanted[src_id]
		if not is_instance_valid(proxy) or proxy.is_queued_for_deletion() or proxy.get_parent() != src:
			_free_proxy(proxy, false)
			_by_src.erase(src_id)
			_entries.remove_at(i)
			continue
		if proxy.mesh != src.mesh:
			proxy.mesh = src.mesh
		var want_vis := _visible and src.visible
		if proxy.visible != want_vis:
			proxy.visible = want_vis

	for src_id in wanted:
		if _by_src.has(src_id):
			continue
		var src: MeshInstance3D = wanted[src_id]
		var proxy := _spawn_proxy(src)
		var entry := {"src_id": src_id, "src": src, "proxy": proxy}
		_entries.append(entry)
		_by_src[src_id] = entry


func set_tint(col: Color) -> void:
	var c := tactical_tint(col)
	if c == _tint:
		return
	_tint = c
	if _pass2_mat != null:
		_pass2_mat.set_shader_parameter("tint", Vector3(_tint.r, _tint.g, _tint.b))


func set_fade(alpha: float) -> void:
	var next_fade := clampf(alpha, 0.0, 1.0)
	if not is_equal_approx(_fade, next_fade):
		_fade = next_fade
		if _pass2_mat != null:
			_pass2_mat.set_shader_parameter("fade", _fade)
	set_visible(_fade > 0.001)


func set_reduce_motion(on: bool) -> void:
	if _reduce_motion == on:
		return
	_reduce_motion = on
	if _pass2_mat != null:
		_pass2_mat.set_shader_parameter("pulse_amp", 0.0 if _reduce_motion else PULSE_AMP)


func set_visible(shown: bool) -> void:
	var next_vis := shown and _fade > 0.001
	if _visible == next_vis:
		return
	_visible = next_vis
	for entry in _entries:
		var proxy: MeshInstance3D = entry["proxy"] as MeshInstance3D
		var src: MeshInstance3D = entry["src"] as MeshInstance3D
		if is_instance_valid(proxy) and is_instance_valid(src):
			proxy.visible = _visible and src.visible


func detach(exiting := false) -> void:
	for entry in _entries:
		_free_proxy(entry["proxy"] as MeshInstance3D, exiting)
	_entries.clear()
	_by_src.clear()
	if _pass1_mat != null:
		_pass1_mat.next_pass = null
	_pass1_mat = null
	_pass2_mat = null


func proxy_count() -> int:
	var n := 0
	for entry in _entries:
		var proxy: MeshInstance3D = entry["proxy"] as MeshInstance3D
		if is_instance_valid(proxy) and not proxy.is_queued_for_deletion():
			n += 1
	return n


func proxies() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for entry in _entries:
		var proxy: MeshInstance3D = entry["proxy"] as MeshInstance3D
		if is_instance_valid(proxy) and not proxy.is_queued_for_deletion():
			out.append(proxy)
	return out


func pass1_material() -> ShaderMaterial:
	return _pass1_mat


func pass2_material() -> ShaderMaterial:
	return _pass2_mat


func is_attached() -> bool:
	return _pass1_mat != null and _pass2_mat != null


func _apply_uniforms(include_tint: bool) -> void:
	if _pass2_mat == null:
		return
	if include_tint:
		_pass2_mat.set_shader_parameter("tint", Vector3(_tint.r, _tint.g, _tint.b))
	_pass2_mat.set_shader_parameter("fade", _fade)
	_pass2_mat.set_shader_parameter("pulse_amp", 0.0 if _reduce_motion else PULSE_AMP)


func _spawn_proxy(src: MeshInstance3D) -> MeshInstance3D:
	var proxy := MeshInstance3D.new()
	proxy.name = PROXY_NAME
	proxy.mesh = src.mesh
	proxy.material_override = _pass1_mat
	proxy.material_overlay = null
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	proxy.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	proxy.layers = 1
	proxy.transform = Transform3D.IDENTITY
	proxy.visible = _visible and src.visible
	proxy.set_meta(PROXY_META, true)
	src.add_child(proxy)
	return proxy


static func _free_proxy(proxy: MeshInstance3D, exiting: bool) -> void:
	if proxy == null or not is_instance_valid(proxy):
		return
	proxy.visible = false
	proxy.material_override = null
	proxy.material_overlay = null
	proxy.mesh = null
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() == "dummy":
		proxy.set_base(RID())
	var parent := proxy.get_parent()
	if exiting:
		if parent == null:
			proxy.free()
		elif not proxy.is_queued_for_deletion():
			proxy.queue_free()
		return
	if parent != null:
		parent.remove_child(proxy)
	if not proxy.is_queued_for_deletion():
		proxy.free()
