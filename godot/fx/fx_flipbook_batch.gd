extends RefCounted
# Issue 3063 (Neon moonshot section 7 item 5, Board Dec 6 after Neon's implementation block review): background weapon
# gas flipbooks drawn as one MultiMeshInstance3D per flipbook kind.
#
# A plain weapon gas flipbook (fx_weapons.gd _weapon_gas, the "wgas|<kind>" pictures) is a pooled MeshInstance3D with
# its own ShaderMaterial, one draw call each. Away from the key shot (fx_director.gd batch_gas) and with no flash booked,
# it is instead one instance in a fixed ring of a MultiMesh for its kind, drawn with the same weapon flipbook shader
# (fx_weapons._weapon_shader: same atlas, flow, thickness and soft edge), so the background's flipbooks of one kind are
# one draw call. The key shot and every booked flash piece keep their own pictures exactly as before, and so does a
# bench-only routed bake (fx_death.route_material). Per instance (the node sits at the origin, so MODEL_MATRIX is the
# instance's own matrix and its columns carry data; the shader writes POSITION itself, never through the basis):
#   origin   the picture's centre (world)          basis x  velocity     basis y  tear_normal (the axis)
#   basis z  weapon tint                           COLOR    intensity, directional, opacity, spin
#   CUSTOM   born, lifetime, extent, min_pixels
# Constant on the batch material, as every plain weapon gas sets them: plasma 1, hot 1, no soft flash.
# If the shader ever stops matching (exact lines, fx_instance_shader.gd), an error names the missing line, ok is false
# and every flipbook of that kind takes the picture path (godot/fx/test/fx_director_check.gd fails on it).

const INST := preload("res://fx/fx_instance_shader.gd")
const BIG := AABB(Vector3(-4000, -4000, -4000), Vector3(8000, 8000, 8000))
const DECLS := ["uniform float born = 0.0;", "uniform float lifetime = 0.4;", "uniform float extent = 1.0;",
	"uniform float intensity = 1.0;", "uniform vec3 velocity = vec3(0.0);", "uniform vec3 tear_normal = vec3(0.0, 1.0, 0.0);",
	"uniform float directional = 0.0;", "uniform float min_pixels = 0.0;", "uniform vec3 weapon_tint = vec3(0.9, 0.6, 0.3);",
	"uniform float opacity = 1.0;", "uniform float aspect = 1.0;", "uniform float spin = 0.0;"]
const ANCHOR := "varying float elapsed;"

var ok := false
var kind := ""
var cap := 0
var head := 0
var mm: MultiMesh
var node: MultiMeshInstance3D
var emitted := 0
var _ends := PackedFloat64Array()   # effect time each slot's flipbook ends (live counts)
var _held := 0                      # slots not parked; the node hides at 0, so an idle kind costs no draw call
var _next_expire := INF             # earliest end time across held slots for O(1) idle flush


# material: the kind's picture material (fx_weapons._weapon_gas_material or _weapon_burst_material),
# duplicated before shader assignment so the caller's template material is never mutated.
func _init(fx, flip_kind: String, capacity: int, src: String, material: ShaderMaterial, set_gas_defaults := true) -> void:
	kind = flip_kind
	if material == null or material.has_meta("route"):
		return
	var shader: Shader = _cached_shader(fx, src)
	if shader == null:
		return
	var batch_mat := material.duplicate() as ShaderMaterial
	if batch_mat == null:
		return
	cap = capacity
	mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = fx.pictures().quad
	mm.instance_count = cap
	mm.custom_aabb = BIG
	for i in cap:
		_park(i)
	_ends.resize(cap)
	_ends.fill(-1.0)
	_next_expire = INF
	batch_mat.shader = shader
	if set_gas_defaults:
		batch_mat.set_shader_parameter("plasma", 1.0)
		batch_mat.set_shader_parameter("hot", 1.0)
	node = MultiMeshInstance3D.new()
	node.name = "fx_flipbook_batch_" + kind.replace("|", "_")
	node.multimesh = mm
	node.material_override = batch_mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.extra_cull_margin = 16384.0
	node.visible = false
	fx.add_child(node)
	if fx.has_method("keep_stage_child"):
		fx.keep_stage_child(node)
	ok = true


static func _cached_shader(fx, src: String) -> Shader:
	if fx == null:
		return null
	var key := "weapon_flipbook_batch_shader"
	if "dstate" in fx and fx.dstate.has(key) and fx.dstate.get("weapon_flipbook_batch_src", "") == src:
		return fx.dstate[key] as Shader
	var code := batched_code(src)
	if code.is_empty():
		return null
	var sh: Shader = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "", "weapon flipbook batch").shader
	if "dstate" in fx:
		fx.dstate[key] = sh
		fx.dstate["weapon_flipbook_batch_src"] = src
	return sh


# The weapon flipbook shader with its per-picture uniforms read from the instance. Empty if it no longer matches.
static func batched_code(src: String, loud := true) -> String:
	var block := """// Issue 3063: one weapon gas flipbook per MultiMesh instance (fx/fx_flipbook_batch.gd)
varying flat vec4 f_clock;
varying flat vec4 f_look;
varying flat vec3 f_vel;
varying flat vec3 f_axis;
varying flat vec3 f_tint;
#define born f_clock.x
#define lifetime f_clock.y
#define extent f_clock.z
#define min_pixels f_clock.w
#define intensity f_look.x
#define directional min(f_look.y, 1.0)
#define aspect max(f_look.y, 1.0)
#define opacity f_look.z
#define spin f_look.w
#define velocity f_vel
#define tear_normal f_axis
#define weapon_tint f_tint
"""
	var prologue := """	f_clock = INSTANCE_CUSTOM;
	f_look = COLOR;
	f_vel = MODEL_MATRIX[0].xyz;
	f_axis = MODEL_MATRIX[1].xyz;
	f_tint = MODEL_MATRIX[2].xyz;
	COLOR = vec4(1.0);"""
	return INST.make(src, "weapon flipbook", DECLS, ANCHOR, block, prologue, loud)


# A dead slot: no size, born never, no life.
func _park(i: int) -> void:
	mm.set_instance_transform(i, Transform3D(Basis(), Vector3.ZERO))
	mm.set_instance_color(i, Color(0, 0, 0, 0))
	mm.set_instance_custom_data(i, Color(1e9, 0.0, 0.0, 0.0))


# One plain weapon gas or burst flipbook, with the values _weapon_gas / _burst sets on its picture. at: the centre (world).
func emit(at: Vector3, born: float, life: float, extent: float, min_px: float, intensity: float, directional: float,
		axis: Vector3, velocity: Vector3, tint: Color, opacity: float, spin: float, aspect := 1.0) -> void:
	if not is_instance_valid(node):
		return
	var i := head
	head = (head + 1) % cap
	emitted += 1
	if _ends[i] < 0.0:
		_held += 1
	node.visible = true
	var dir_aspect := maxf(aspect, 1.0) if directional >= 1.0 and aspect > 1.0 else directional
	mm.set_instance_transform(i, Transform3D(Basis(velocity, axis, Vector3(tint.r, tint.g, tint.b)), at))
	mm.set_instance_color(i, Color(intensity, dir_aspect, opacity, spin))
	mm.set_instance_custom_data(i, Color(born, life, extent, min_px))
	var end_t := born + life
	_ends[i] = end_t
	if end_t < _next_expire:
		_next_expire = end_t


# Once a frame: slots whose flipbook has ended are parked (a picture went back to its pool 0.1 s after its life).
func flush(now: float) -> void:
	if _held <= 0 or not is_instance_valid(node):
		return
	if now <= _next_expire + 0.1:
		return
	var next_t := INF
	for i in cap:
		var end_t := _ends[i]
		if end_t < 0.0:
			continue
		if now > end_t + 0.1:
			_park(i)
			_ends[i] = -1.0
			_held -= 1
		elif end_t < next_t:
			next_t = end_t
	_next_expire = next_t
	if _held <= 0 and node.visible:
		node.visible = false


# A kept stage's next battle: every slot parked at once.
func clear() -> void:
	for i in cap:
		_park(i)
		_ends[i] = -1.0
	head = 0
	_held = 0
	_next_expire = INF
	if is_instance_valid(node):
		node.visible = false


func live(now: float) -> int:
	var n := 0
	for i in cap:
		if _ends[i] >= 0.0 and now <= _ends[i]:
			n += 1
	return n


# Issue 4109 (Wave 6A): GPU-instanced MultiMesh batch for non-conformal, unattached Stage 2 combat VFX billboards
# (fx_combat_vfx.gd SHADER_VOLUMETRIC and SHADER_EMISSIVE). Per-asset spec uniforms stay constant on the batch material;
# per-shot data travels in MODEL_MATRIX (velocity, axis_world, tint, centre), COLOR (intensity, opacity, spin, soft_flash),
# and INSTANCE_CUSTOM (born, lifetime, extent, min_pixels).
class CombatBatch extends RefCounted:
	const COMBAT_DECLS := [
		"uniform float born = 0.0;",
		"uniform float lifetime = 0.45;",
		"uniform float extent = 1.0;",
		"uniform float min_pixels = 0.0;",
		"uniform float intensity = 1.0;",
		"uniform float opacity = 1.0;",
		"uniform float spin = 0.0;",
		"uniform float soft_flash = 0.0;",
		"uniform float calm_intensity = 0.65;",
		"uniform vec3 axis_world = vec3(0.0, 1.0, 0.0);",
		"uniform vec3 velocity = vec3(0.0);",
		"uniform vec3 tint = vec3(1.0);",
	]
	const COMBAT_ANCHOR := "varying float elapsed;"

	var ok := false
	var kind := ""
	var cap := 0
	var head := 0
	var mm: MultiMesh
	var node: MultiMeshInstance3D
	var emitted := 0
	var _ends := PackedFloat64Array()
	var _held := 0
	var _next_expire := INF

	static func batched_code(src: String, blend_mode: String, loud := true) -> String:
		var block := """// Issue 4109: one combat VFX flipbook per MultiMesh instance (fx/fx_flipbook_batch.gd)
varying flat vec4 f_clock;
varying flat vec4 f_look;
varying flat vec3 f_vel;
varying flat vec3 f_axis;
varying flat vec3 f_tint;
#define born f_clock.x
#define lifetime f_clock.y
#define extent f_clock.z
#define min_pixels f_clock.w
#define intensity f_look.x
#define opacity f_look.y
#define spin f_look.z
#define soft_flash f_look.w
#define calm_intensity min(f_look.x, 0.75)
#define velocity f_vel
#define axis_world f_axis
#define tint f_tint
"""
		var prologue := """	f_clock = INSTANCE_CUSTOM;
	f_look = COLOR;
	f_vel = MODEL_MATRIX[0].xyz;
	f_axis = MODEL_MATRIX[1].xyz;
	f_tint = MODEL_MATRIX[2].xyz;
	COLOR = vec4(1.0);"""
		return INST.make(src, "combat vfx " + blend_mode, COMBAT_DECLS, COMBAT_ANCHOR, block, prologue, loud)

	static func _cached_shader(fx, src: String, blend_mode: String) -> Shader:
		if fx == null:
			return null
		var key := "combat_vfx_batch_shader_" + blend_mode
		if "dstate" in fx and fx.dstate.has(key):
			return fx.dstate[key] as Shader
		var code := batched_code(src, blend_mode)
		if code.is_empty():
			return null
		var sh: Shader = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "", "combat vfx batch " + blend_mode).shader
		if "dstate" in fx:
			fx.dstate[key] = sh
		return sh

	func _init(fx, asset_id: String, capacity: int, src: String, blend_mode: String, material: ShaderMaterial) -> void:
		kind = asset_id
		if material == null or material.has_meta("route"):
			return
		var shader := _cached_shader(fx, src, blend_mode)
		if shader == null:
			return
		var batch_mat := material.duplicate() as ShaderMaterial
		if batch_mat == null:
			return
		cap = capacity
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = fx.pictures().quad
		mm.instance_count = cap
		mm.custom_aabb = BIG
		for i in cap:
			_park(i)
		_ends.resize(cap)
		_ends.fill(-1.0)
		_next_expire = INF
		batch_mat.shader = shader
		batch_mat.set_shader_parameter("surface_mode", 0.0)
		batch_mat.set_shader_parameter("dome_curve", Vector2.ZERO)
		batch_mat.set_shader_parameter("max_extent", 0.0)
		node = MultiMeshInstance3D.new()
		node.name = "fx_combat_batch_" + asset_id
		node.multimesh = mm
		node.material_override = batch_mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.extra_cull_margin = 16384.0
		node.visible = false
		fx.add_child(node)
		if fx.has_method("keep_stage_child"):
			fx.keep_stage_child(node)
		ok = true

	func _park(i: int) -> void:
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3.ZERO))
		mm.set_instance_color(i, Color(0, 0, 0, 0))
		mm.set_instance_custom_data(i, Color(1e9, 0.0, 0.0, 0.0))

	func emit(at: Vector3, born: float, life: float, extent: float, min_px: float, intensity: float,
			axis: Vector3, velocity: Vector3, tint: Color, opacity: float, spin: float, soft_flash: float) -> void:
		if not is_instance_valid(node):
			return
		var i := head
		head = (head + 1) % cap
		emitted += 1
		if _ends[i] < 0.0:
			_held += 1
		node.visible = true
		mm.set_instance_transform(i, Transform3D(Basis(velocity, axis, Vector3(tint.r, tint.g, tint.b)), at))
		mm.set_instance_color(i, Color(intensity, opacity, spin, soft_flash))
		mm.set_instance_custom_data(i, Color(born, life, extent, min_px))
		var end_t := born + life
		_ends[i] = end_t
		if end_t < _next_expire:
			_next_expire = end_t

	func flush(now: float) -> void:
		if _held <= 0 or not is_instance_valid(node):
			return
		if now <= _next_expire + 0.05:
			return
		var next_t := INF
		for i in cap:
			var end_t := _ends[i]
			if end_t < 0.0:
				continue
			if now > end_t + 0.05:
				_park(i)
				_ends[i] = -1.0
				_held -= 1
			elif end_t < next_t:
				next_t = end_t
		_next_expire = next_t
		if _held <= 0 and node.visible:
			node.visible = false

	func clear() -> void:
		for i in cap:
			_park(i)
			_ends[i] = -1.0
		head = 0
		_held = 0
		_next_expire = INF
		if is_instance_valid(node):
			node.visible = false

	func live(now: float) -> int:
		var n := 0
		for i in cap:
			if _ends[i] >= 0.0 and now <= _ends[i]:
				n += 1
		return n
