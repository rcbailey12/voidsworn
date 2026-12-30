extends RefCounted
# P1-05 Still burning (Option 1A): rooted faction glowing-gas wisp on damage_vent_color.png cells 3..8, zero dots/embers.
const SH := preload("res://fx/fx_shaders.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const ATLAS := "res://fx/atlases/death_vfx/damage_vent/damage_vent_color.png"
const PROFILES := {
	"sunward": [Vector3(1.0, 0.50, 0.14), Vector3(0.56, 0.45, 0.35), Vector4(-0.16, 0.13, 0.23, 0.0)], "hullbreakers": [Vector3(1.0, 0.30, 0.07), Vector3(0.42, 0.19, 0.11), Vector4(-0.24, 0.08, 0.27, 0.0)], "meridian": [Vector3(0.48, 0.78, 1.0), Vector3(0.32, 0.62, 0.96), Vector4(0.0, 0.06, 0.18, 0.13)],
	"chorus": [Vector3(0.84, 0.56, 0.16), Vector3(0.48, 0.34, 0.13), Vector4(-0.14, 0.09, 0.26, 0.0)], "glasswrights": [Vector3(0.46, 0.95, 0.84), Vector3(0.84, 0.92, 0.96), Vector4(0.04, 0.08, 0.17, 0.16)], "eclipse": [Vector3(0.72, 0.48, 1.0), Vector3(0.46, 0.28, 0.78), Vector4(0.20, -0.15, 0.19, 0.0)],
}
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + """
uniform sampler2D atlas : filter_linear, repeat_disable;
uniform vec3 axis_local = vec3(0.0, 1.0, 0.0); uniform vec3 glow_col = vec3(1.0, 0.5, 0.14); uniform vec3 tip_col = vec3(0.56, 0.45, 0.35); uniform vec4 shape = vec4(-0.16, 0.13, 0.23, 0.0);
uniform float hull_len = 20.0; uniform float seed = 0.0; uniform float born = 0.0; uniform float fade_dur = 0.18; uniform float anim_t = 0.0; uniform float calm_u = 0.0; uniform float gate = 1.0;
vec4 vent_cell(vec2 uv, float cell) { return texture(atlas, (vec2(mod(cell, 4.0), floor(cell / 4.0)) + clamp(uv, vec2(0.01), vec2(0.99))) * 0.25); }
void vertex() {
	vec3 root_v = MODELVIEW_MATRIX[3].xyz; float depth = max(-root_v.z, 0.01); float h = min(hull_len * 0.30, max(hull_len * 0.18, px_world(25.5, depth, PROJECTION_MATRIX)));
	vec3 ax_v = snorm(mat3(MODELVIEW_MATRIX) * axis_local); vec2 up2 = ax_v.xy; float ulen = length(up2); up2 = ulen > 0.001 ? up2 / ulen : vec2(0.0, 1.0);
	vec2 a2 = up2.y < 0.9848 ? vec2((up2.x >= 0.0 ? 1.0 : -1.0) * 0.1736, 0.9848) : up2; float s = VERTEX.y + 0.5;
	POSITION = PROJECTION_MATRIX * vec4(root_v + vec3(vec2(a2.y, -a2.x) * VERTEX.x * h * mix(0.82, 0.70, smoothstep(70.0, 160.0, depth)) + a2 * s * h, min(h * 0.05, 0.18) + s * max(ax_v.z, 0.0) * h * 0.12), 1.0);
}
void fragment() {
	float s = clamp(1.0 - UV.y, 0.0, 1.0); float x = UV.x - 0.5; float t = anim_t; float cx = shape.x * s + sin(s * 4.2 - t * 1.6 + seed * 6.2832) * s * s * shape.y;
	float w = shape.z * mix(0.62, 1.04, smoothstep(0.0, 0.28, s)) * (1.0 - 0.62 * smoothstep(0.32, 1.0, s)); float sep = shape.w * smoothstep(0.14, 0.85, s);
	float d = (shape.w > 0.001 ? min(abs(x - (cx - sep)), abs(x - (cx + sep))) : abs(x - cx)) / max(w, 0.03);
	float ph = fract(t * 0.36 + seed); float u6 = ph * 6.0; float f0 = floor(u6); float ph2 = fract(ph + 0.5); float u6b = ph2 * 6.0; float f2 = floor(u6b);
	vec2 uv = vec2(clamp(0.5 + (x - cx) * 0.72, 0.22, 0.78), clamp(mix(0.90, 0.18, s) + sin(t * 2.1 + seed * 6.2832) * 0.02, 0.12, 0.94));
	vec4 gas = mix(mix(vent_cell(uv, 3.0 + f0), vent_cell(uv, 3.0 + mod(f0 + 1.0, 6.0)), fract(u6)), mix(vent_cell(uv, 3.0 + f2), vent_cell(uv, 3.0 + mod(f2 + 1.0, 6.0)), fract(u6b)), sin(ph * 3.14159265));
	float body = exp(-d * d * 2.15) * smoothstep(0.0, 0.06, s) * (1.0 - smoothstep(0.52, 1.0, s)) * (1.0 - smoothstep(0.76, 1.0, d));
	ALBEDO = min(mix(tip_col, glow_col, exp(-s * 3.2) * exp(-d * d * 1.4)) * (0.68 + 0.44 * gas.g) * fx_gain, vec3(1.0)) * mix(1.0, 0.60, max(calm_u, fx_calm));
	ALPHA = clamp(body * (0.42 + 0.58 * clamp(gas.a, 0.0, 1.0)) * smoothstep(0.0, max(fade_dur, 0.01), max(scene_t - born, 0.0)) * gate, 0.0, 1.0);
}
"""
var _node: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _site: Dictionary = {}
var _clk := Vector4(0.0, 0.18, 0.0, -1.0)
var _flags := 0
var misses := 0
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE: _drop(_node, true)
static func _drop(raw: Variant, exiting: bool) -> void: SILHOUETTE._free_proxy(raw, exiting)
static func material(fx) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(SHADER, 1, "", "burn state")
	m.set_shader_parameter("atlas", ATLAS_STOCK.fetch(ATLAS, ATLAS_STOCK.COMMON_BUCKET))
	return m
static func warm_mat(fx) -> ShaderMaterial: var m := material(fx); m.set_meta("burn_state_warm", true); m.set_shader_parameter("gate", 0.01); return m
static func profile(faction: String) -> Array: var k := FactionIds.canon(faction); return PROFILES[k] if PROFILES.has(k) else PROFILES["sunward"]
func shown() -> bool: return (_flags & 2) != 0 and is_instance_valid(_node) and _node.visible
func hide() -> void:
	_flags &= ~2
	if is_instance_valid(_node): _node.visible = false
func retire() -> void: _flags = 0; _site.clear(); _clk.w = -1.0; _drop(_node, false); _node = null; _mat = null
func apply(fx, ship, on: bool, dt: float) -> void:
	var elig: int = ship._burn_eligible(fx)
	if elig == 0: retire(); return
	if not on: _flags &= ~1; hide(); return
	var cf := bool(fx.reduce_flashing)
	if (_flags & 1) == 0: _flags |= 1; _clk = Vector4(float(fx.now), 0.32 if cf else 0.18, 0.0, _clk.w)
	if elig == 1 or not ship._burn_spare_slot(fx): hide(); return
	var rev := float(int(ship.damage_revision))
	if _site.is_empty() or _clk.w != rev:
		_site = ship._burn_site(_site); _clk.w = rev
		if _site.is_empty(): misses += 1; hide(); return
	if not is_instance_valid(_node) or _node.is_queued_for_deletion() or _node.get_parent() != ship._dmg_root:
		_drop(_node, false); _mat = material(fx); var prof := profile(str(ship.faction))
		_mat.set_shader_parameter("glow_col", prof[0]); _mat.set_shader_parameter("tip_col", prof[1]); _mat.set_shader_parameter("shape", prof[2]); _mat.set_shader_parameter("hull_len", maxf(float(ship.hull.L), 1.0)); _mat.set_shader_parameter("seed", float(posmod(int(ship._seed), 997)) / 997.0)
		_node = MeshInstance3D.new(); _node.name = "fx_burn_state"; _node.mesh = fx.pictures().quad; _node.material_override = _mat; _node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; _node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED; _node.extra_cull_margin = maxf(float(ship.hull.L), 4.0); ship._dmg_root.add_child(_node)
	var site_p: Vector3 = _site["p"]; var site_n: Vector3 = _site["n"]; _node.position = site_p
	if not (cf or bool(fx.reduce_motion) or bool(ship._reduce_motion())) and dt > 0.0: _clk.z += dt
	_mat.set_shader_parameter("axis_local", (site_n + Vector3.UP * 0.55).normalized()); _mat.set_shader_parameter("born", _clk.x); _mat.set_shader_parameter("fade_dur", _clk.y); _mat.set_shader_parameter("anim_t", _clk.z); _mat.set_shader_parameter("calm_u", 1.0 if cf else 0.0); _mat.set_shader_parameter("gate", 1.0); _node.visible = true; _flags |= 2
