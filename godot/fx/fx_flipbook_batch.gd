extends RefCounted
# Issue 3063 (Neon moonshot section 7 item 5, Board Dec 6 after Neon's implementation block review): background weapon
# gas flipbooks drawn as one MultiMeshInstance3D per flipbook kind.
#
# A plain weapon gas flipbook (fx_weapons.gd _weapon_gas, the "wgas|<kind>" pictures) is a pooled MeshInstance3D with
# its own ShaderMaterial, one draw call each. Away from the key shot (fx_director.gd batch_gas) and with no flash booked,
# it is instead one instance of a MultiMesh for its kind, drawn with the same weapon flipbook shader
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

const GRACE := 0.1   # a finished flipbook keeps its slot this long (a picture went back to its pool 0.1 s after its life)

var ok := false
var kind := ""
var cap := 0
var mm: MultiMesh
var node: MultiMeshInstance3D
var slots: Slots
var emitted: int:
	get: return slots.emitted if slots != null else 0


# Issue 4171: the living instances of one MultiMesh, packed into its first slots in the order they were born. Only those
# are drawn (visible_instance_count), so a batch sized for a full salvo costs the GPU and the CPU what is alive, not its
# capacity. An ending flipbook closes the gap and the rest keep their order: these are blended cards, and one that
# changed places with another would jump in front of or behind it mid-life.
class Slots extends RefCounted:
	const FLOATS := 20   # a MultiMesh row as RenderingServer.multimesh_set_buffer takes it: transform 12, colour 4, custom 4
	var mm: MultiMesh
	var node: MultiMeshInstance3D
	var cap := 0
	var count := 0
	var emitted := 0
	var rows := PackedFloat32Array()      # count * FLOATS, the same values the MultiMesh holds
	var ends := PackedFloat64Array()      # effect time each flipbook ends
	var next_end := INF
	var reload := false                   # the rows moved: the next flush sends them in one call
	# Issue 4308: rows a full batch has given up since the last flush. They leave the lists together then, not with a copy
	# of the whole batch for each emit (VS_LOSSLESS_PERF4=0 turns gather off).
	var gather := true
	var gone := 0

	func _init(batch: MultiMesh, holder: MultiMeshInstance3D) -> void:
		mm = batch
		node = holder
		cap = batch.instance_count
		# One write through the per-instance setters first: the renderer then keeps its own copy, so a later emit after a
		# whole-buffer upload never reads back from the GPU.
		mm.set_instance_transform(0, Transform3D(Basis(), Vector3.ZERO))
		mm.set_instance_color(0, Color(0, 0, 0, 0))
		mm.set_instance_custom_data(0, Color(1e9, 0.0, 0.0, 0.0))
		mm.visible_instance_count = 0
		node.visible = false

	func emit(xf: Transform3D, look: Color, clock: Color, end_t: float) -> void:
		if count >= cap:
			# full: the oldest gives way, as the ring this replaced did
			gone += 1
			if not gather:
				_close_gone()
			count -= 1
			reload = true
		var b := xf.basis
		var o := xf.origin
		rows.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z,
			look.r, look.g, look.b, look.a, clock.r, clock.g, clock.b, clock.a]))
		ends.append(end_t)
		next_end = minf(next_end, end_t)
		if not reload:
			mm.set_instance_transform(count, xf)
			mm.set_instance_color(count, look)
			mm.set_instance_custom_data(count, clock)
			mm.visible_instance_count = count + 1
		count += 1
		emitted += 1
		node.visible = true

	func _close_gone() -> void:
		if gone > 0:
			rows = rows.slice(gone * FLOATS)
			ends = ends.slice(gone)
			gone = 0

	func flush(now: float, grace: float) -> void:
		if count == 0 or not is_instance_valid(node):
			return
		_close_gone()
		if now > next_end + grace:
			_drop_ended(now - grace)
		if reload:
			_send()

	# Close up over the flipbooks that ended. The usual case, the oldest few ending together, is a single slice.
	func _drop_ended(before: float) -> void:
		var kept := PackedFloat32Array()
		var kept_ends := PackedFloat64Array()
		next_end = INF
		var i := 0
		while i < count:
			if ends[i] < before:
				i += 1
				continue
			var from := i
			while i < count and ends[i] >= before:
				next_end = minf(next_end, ends[i])
				i += 1
			kept.append_array(rows.slice(from * FLOATS, i * FLOATS))
			kept_ends.append_array(ends.slice(from, i))
		rows = kept
		ends = kept_ends
		count = ends.size()
		reload = true

	func _send() -> void:
		reload = false
		if count > 0:
			var all := rows.duplicate()
			all.resize(cap * FLOATS)
			mm.buffer = all
		mm.visible_instance_count = count
		node.visible = count > 0

	func clear() -> void:
		rows.clear()
		ends.clear()
		count = 0
		gone = 0
		next_end = INF
		reload = false
		if is_instance_valid(node):
			mm.visible_instance_count = 0
			node.visible = false

	func live(now: float) -> int:
		_close_gone()
		var n := 0
		for end_t in ends:
			if now <= end_t:
				n += 1
		return n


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
	slots = Slots.new(mm, node)
	slots.gather = fx.get("perf4") != false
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


# One plain weapon gas or burst flipbook, with the values _weapon_gas / _burst sets on its picture. at: the centre (world).
func emit(at: Vector3, born: float, life: float, extent: float, min_px: float, intensity: float, directional: float,
		axis: Vector3, velocity: Vector3, tint: Color, opacity: float, spin: float, aspect := 1.0) -> void:
	if not is_instance_valid(node):
		return
	var dir_aspect := maxf(aspect, 1.0) if directional >= 1.0 and aspect > 1.0 else directional
	slots.emit(Transform3D(Basis(velocity, axis, Vector3(tint.r, tint.g, tint.b)), at),
		Color(intensity, dir_aspect, opacity, spin), Color(born, life, extent, min_px), born + life)


# Once a frame: close up over the flipbooks that have ended.
func flush(now: float) -> void:
	if slots != null:
		slots.flush(now, GRACE)


# A kept stage's next battle: nothing left alive.
func clear() -> void:
	if slots != null:
		slots.clear()


func live(now: float) -> int:
	return slots.live(now) if slots != null else 0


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

	const COMBAT_GRACE := 0.05

	var ok := false
	var kind := ""
	var cap := 0
	var mm: MultiMesh
	var node: MultiMeshInstance3D
	var slots: Slots
	var emitted: int:
		get: return slots.emitted if slots != null else 0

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
		slots = Slots.new(mm, node)
		slots.gather = fx.get("perf4") != false
		fx.add_child(node)
		if fx.has_method("keep_stage_child"):
			fx.keep_stage_child(node)
		ok = true

	func emit(at: Vector3, born: float, life: float, extent: float, min_px: float, intensity: float,
			axis: Vector3, velocity: Vector3, tint: Color, opacity: float, spin: float, soft_flash: float) -> void:
		if not is_instance_valid(node):
			return
		slots.emit(Transform3D(Basis(velocity, axis, Vector3(tint.r, tint.g, tint.b)), at),
			Color(intensity, opacity, spin, soft_flash), Color(born, life, extent, min_px), born + life)

	func flush(now: float) -> void:
		if slots != null:
			slots.flush(now, COMBAT_GRACE)

	func clear() -> void:
		if slots != null:
			slots.clear()

	func live(now: float) -> int:
		return slots.live(now) if slots != null else 0
