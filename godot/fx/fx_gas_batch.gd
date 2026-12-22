extends RefCounted
# Issue 3063 (R554 item 3, Neon moonshot section 7 item 5): background gas puffs drawn as one MultiMeshInstance3D.
#
# A gas puff (fx_damage_plume.gd puff) used to be a pooled MeshInstance3D with its own ShaderMaterial, one draw call
# each. Away from the key shot (fx_director.gd batch_gas) a puff is instead one instance in a fixed ring of instances in a
# single MultiMesh, drawn with the same DAMAGE_PLUME shader (same atlas, curl, fade and soft depth edge), so a 20-ship
# brawl's background gas is one draw call. The key shot keeps its own pictures exactly as before.
# Per instance (MultiMesh transform, colour and custom data; the node sits at the origin, so MODEL_MATRIX is the
# instance's own matrix and its columns carry data, never a rotation):
#   origin       the puff's root (world)
#   basis x      its drift velocity (world units a second)
#   basis y      its axis (world direction)
#   basis z      its hot core colour (a heated hit puff)
#   COLOR        sheath tint rgb, density (negative: heated sheath)
#   CUSTOM       born, life, width, length
# The phase is worked out from the root exactly as the picture path does (fposmod(p . (0.13, 0.71, 0.29), 1)).
# The shader is made from fx_shaders.gd DAMAGE_PLUME by batched_code(): its per-puff uniforms become per-instance values.
# If the shader ever stops matching what batched_code() expects (exact lines, fx_instance_shader.gd), an error names the
# missing line, ok is false and every puff takes the picture path (godot/fx/test/fx_director_check.gd fails on it).

const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const LOOK := preload("res://fx/faction_look.gd")
const BIG := AABB(Vector3(-4000, -4000, -4000), Vector3(8000, 8000, 8000))
# The DAMAGE_PLUME uniforms a puff sets per card, now per instance.
const PER_INSTANCE := ["axis_local", "dimensions", "colour_core", "colour_sheath", "born", "phase", "life_s",
	"world_velocity", "heated_sheath", "density"]
const VERTEX_ROOT := "vec3 root = MODELVIEW_MATRIX[3].xyz"
const INST := preload("res://fx/fx_instance_shader.gd")
# Their exact declaration lines in DAMAGE_PLUME (each must be there once, or the batch is off and says why).
const DECLS := ["uniform vec3 axis_local = vec3(0.0, 1.0, 0.0);", "uniform vec2 dimensions = vec2(1.0);",
	"uniform vec3 colour_core = vec3(1.0);", "uniform vec3 colour_sheath = vec3(0.0);", "uniform float born = 0.0;",
	"uniform float phase = 0.0;", "uniform float life_s = 0.0;", "uniform vec3 world_velocity = vec3(0.0);",
	"uniform bool heated_sheath = false;", "uniform float density = 0.0;"]

var ok := false
var cap := 0
var head := 0
var mm: MultiMesh
var node: MultiMeshInstance3D
var emitted := 0
var _ends := PackedFloat64Array()   # effect time each slot's puff ends (live counts)
var _held := 0                      # slots not parked; the node hides at 0, so an idle batch costs no draw call or scan
var _dirty := false
var _early := true                  # issue 4308: false under VS_LOSSLESS_PERF4=0
var _next_end := INF                # no slot held ends before this (it may be early, never late)


func _init(fx, capacity: int) -> void:
	var code := batched_code(SH.DAMAGE_PLUME)
	if code.is_empty():
		return
	cap = capacity
	_early = fx.get("perf4") != false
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
	var m: ShaderMaterial = fx.mat(code, 1, "#define COMPAT\n" if fx.compat else "", "damage plume batch")
	m.set_shader_parameter("colour_atlas", load(PLUME.ATLAS + "color.png"))
	m.set_shader_parameter("heat_atlas", load(PLUME.ATLAS + "thickness.png"))
	node = MultiMeshInstance3D.new()
	node.name = "fx_gas_batch"
	node.multimesh = mm
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.extra_cull_margin = 16384.0
	node.visible = false
	fx.add_child(node)
	if fx.has_method("keep_stage_child"):
		fx.keep_stage_child(node)
	ok = true


# DAMAGE_PLUME with its per-puff uniforms read from the instance (fx_instance_shader.gd: exact lines, loud when
# missing). Empty if the source no longer has what it replaces.
static func batched_code(src: String, loud := true) -> String:
	var block := """// Issue 3063: one puff per MultiMesh instance (fx/fx_gas_batch.gd)
varying flat vec4 b_clock;
varying flat vec4 b_sheath;
varying flat vec3 b_core;
varying flat vec2 b_dims;
#define born b_clock.x
#define life_s b_clock.y
#define phase b_clock.z
#define heated_sheath (b_clock.w > 0.5)
#define colour_sheath b_sheath.rgb
#define density b_sheath.a
#define colour_core b_core
#define dimensions b_dims
#define world_velocity MODEL_MATRIX[0].xyz
#define axis_local MODEL_MATRIX[1].xyz
#define MODELVIEW_MATRIX (VIEW_MATRIX * mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(MODEL_MATRIX[3].xyz, 1.0)))
"""
	var prologue := """	b_clock = vec4(INSTANCE_CUSTOM.x, INSTANCE_CUSTOM.y, fract(dot(MODEL_MATRIX[3].xyz, vec3(0.13, 0.71, 0.29))), COLOR.a < 0.0 ? 1.0 : 0.0);
	b_sheath = vec4(COLOR.rgb, abs(COLOR.a));
	b_core = MODEL_MATRIX[2].xyz;
	b_dims = INSTANCE_CUSTOM.zw;"""
	if src.count(VERTEX_ROOT) != 1:
		if loud:
			push_error("Issue 3063: damage plume batch is off, its shader no longer has exactly one of: " + VERTEX_ROOT)
		return ""
	return INST.make(src, "damage plume", DECLS, "vec4 vent_cell(", block, prologue, loud)


# A dead slot: no size, born never.
func _park(i: int) -> void:
	mm.set_instance_transform(i, Transform3D(Basis(), Vector3.ZERO))
	mm.set_instance_color(i, Color(0, 0, 0, 0))
	mm.set_instance_custom_data(i, Color(1e9, 0.0, 0.0, 0.0))


# One puff, as fx_damage_plume.gd puff draws an unattached one (its set_gas, plain loop, no core flash).
func emit(faction: String, p: Vector3, axis: Vector3, at: float, length: float, life: float, amount: float,
		velocity: Vector3, density: float, width: float, heated: bool) -> void:
	var tint := PLUME.gas(faction)
	var reach := PLUME.gas_size(length, amount)
	var dir := axis.normalized() if not axis.is_zero_approx() else Vector3.UP
	var glow := LOOK.core(faction) if heated else Color.BLACK
	var i := head
	head = (head + 1) % cap
	emitted += 1
	if _ends[i] < 0.0:
		_held += 1
	if is_instance_valid(node):
		node.visible = true
	mm.set_instance_transform(i, Transform3D(Basis(velocity, dir, Vector3(glow.r, glow.g, glow.b)), p))
	var d := density * amount
	mm.set_instance_color(i, Color(tint.r, tint.g, tint.b, -maxf(d, 1e-4) if heated else d))
	mm.set_instance_custom_data(i, Color(at, life, reach * width, reach))
	_ends[i] = at + life
	_next_end = minf(_next_end, _ends[i])
	_dirty = true


# Once a frame: slots whose puff has ended are parked, so a reused ring never redraws an old puff.
func flush(now: float) -> void:
	if _held <= 0 or (_early and now <= _next_end + 0.05):
		return
	_next_end = INF
	for i in cap:
		var ends := _ends[i]
		if ends < 0.0:
			continue
		if now > ends + 0.05:
			_park(i)
			_ends[i] = -1.0
			_held -= 1
		else:
			_next_end = minf(_next_end, ends)
	if _held <= 0 and is_instance_valid(node) and node.visible:
		node.visible = false


# A kept stage's next battle (with fx_director.reset): every slot parked at once.
func clear() -> void:
	for i in cap:
		_park(i)
		_ends[i] = -1.0
	head = 0
	_held = 0
	_next_end = INF
	if is_instance_valid(node):
		node.visible = false


func live(now: float) -> int:
	var n := 0
	for i in cap:
		if _ends[i] >= 0.0 and now <= _ends[i]:
			n += 1
	return n
