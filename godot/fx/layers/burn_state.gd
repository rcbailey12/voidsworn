extends RefCounted
# P1-05 Still burning (Option 1A): rooted faction glowing-gas wisp on damage_vent_color.png cells 3..8, zero dots/embers.
const SH := preload("res://fx/fx_shaders.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const ATLAS := "res://fx/atlases/death_vfx/damage_vent/damage_vent_color.png"
const PROFILES := {"sunward": [Vector3(1.0, 0.58, 0.16), Vector3(0.78, 0.62, 0.42), Vector4(-0.08, 0.14, 0.105, 0.058)], "hullbreakers": [Vector3(1.0, 0.48, 0.12), Vector3(0.90, 0.42, 0.14), Vector4(-0.21, 0.09, 0.115, 0.064)], "meridian": [Vector3(0.46, 0.84, 1.0), Vector3(0.28, 0.64, 1.0), Vector4(0.0, 0.08, 0.072, 0.095)],
	"chorus": [Vector3(1.0, 0.64, 0.22), Vector3(0.76, 0.52, 0.20), Vector4(-0.14, 0.10, 0.118, 0.052)], "glasswrights": [Vector3(0.34, 0.98, 0.78), Vector3(0.84, 0.95, 0.94), Vector4(0.03, 0.10, 0.066, 0.128)], "eclipse": [Vector3(0.84, 0.60, 1.0), Vector3(0.60, 0.36, 0.94), Vector4(0.18, -0.13, 0.088, 0.068)]}
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + """
uniform sampler2D atlas : filter_linear, repeat_disable;
uniform vec3 axis_local = vec3(0.0, 1.0, 0.0); uniform vec3 glow_col = vec3(1.0, 0.58, 0.16); uniform vec3 tip_col = vec3(0.78, 0.62, 0.42); uniform vec4 shape = vec4(-0.08, 0.14, 0.105, 0.058);
uniform float hull_len = 20.0; uniform float seed = 0.0; uniform float born = 0.0; uniform float fade_dur = 0.18; uniform float anim_t = 0.0; uniform float calm_u = 0.0; uniform float gate = 1.0;
vec4 vent_cell(vec2 uv, float cell) { return texture(atlas, (vec2(mod(cell, 4.0), floor(cell / 4.0)) + clamp(uv, vec2(0.01), vec2(0.99))) * 0.25); }
void vertex() {
	vec3 root_v = MODELVIEW_MATRIX[3].xyz; float depth = max(-root_v.z, 0.01); float h = min(hull_len * 0.30, max(hull_len * 0.18, px_world(25.5, depth, PROJECTION_MATRIX)));
	vec3 ax_v = snorm(mat3(MODELVIEW_MATRIX) * axis_local); vec2 up2 = ax_v.xy; float ulen = length(up2); up2 = ulen > 0.001 ? up2 / ulen : vec2(0.0, 1.0);
	vec2 a2 = up2.y < 0.9848 ? vec2((up2.x >= 0.0 ? 1.0 : -1.0) * 0.1736, 0.9848) : up2; float s = VERTEX.y + 0.5;
	POSITION = PROJECTION_MATRIX * vec4(root_v + vec3(vec2(a2.y, -a2.x) * VERTEX.x * h * mix(0.96, 0.82, smoothstep(70.0, 160.0, depth)) + a2 * s * h, min(h * 0.05, 0.18) + s * max(ax_v.z, 0.0) * h * 0.12), 1.0);
}
void fragment() {
	float s = clamp(1.0 - UV.y, 0.0, 1.0); float x = UV.x - 0.5; float t = anim_t; float sr = smoothstep(0.06, 0.92, s); float drift = shape.x * sr * (0.55 + 0.45 * s); float phs = s * 6.8 - t * 2.1 + seed * 6.2832; float sep = shape.w * smoothstep(0.07, 0.52, s) * (0.82 + 0.32 * smoothstep(0.45, 0.95, s));
	float cA = drift - sep * 0.82 + sin(phs) * shape.y * sr * (0.62 + 0.38 * sin(s * 3.1 + 0.4)); float cB = drift + sep * 0.96 + sin(phs * 0.88 + 2.4) * shape.y * 0.92 * sr;
	float bloom = mix(0.84, 1.18, smoothstep(0.06, 0.30, s)) * (1.0 - 0.62 * smoothstep(0.36, 0.96, s)); float dA = abs(x - cA) / max(shape.z * bloom, 0.018); float dB = abs(x - cB) / max(shape.z * 0.80 * bloom, 0.018);
	float tp = t * 0.34 + seed; float ph = fract(tp); float ph2 = fract(tp + 0.5); float uTex = clamp(0.5 + (x - (cA + cB) * 0.5) * 0.55, 0.34, 0.66);
	vec4 g1 = vent_cell(vec2(uTex, clamp(mix(0.86, 0.16, s) + (ph - 0.5) * 0.28, 0.06, 0.94)), 3.0 + mod(floor(tp), 6.0)); vec4 g2 = vent_cell(vec2(uTex, clamp(mix(0.86, 0.16, s) + (ph2 - 0.5) * 0.28, 0.06, 0.94)), 3.0 + mod(floor(tp + 0.5), 6.0));
	vec4 gas = mix(g2, g1, 0.5 - 0.5 * cos(ph * 6.2831853)); float ribA = exp(-dA * dA * 1.9) * (1.0 - smoothstep(1.35, 2.35, dA)) * smoothstep(0.015, 0.095, s) * (1.0 - smoothstep(0.18, 0.96, s)); float ribB = exp(-dB * dB * 2.1) * (1.0 - smoothstep(1.30, 2.25, dB)) * smoothstep(0.025, 0.11, s) * (1.0 - smoothstep(0.16, 0.90, s)) * 0.84;
	float plume = max(ribA, ribB) + min(ribA, ribB) * 0.22; float dm = min(dA, dB); vec2 fd = vec2(x / max(shape.z * 1.32, 0.088), (s - 0.092) / 0.072); float foot = exp(-dot(fd, fd) * 2.0) * smoothstep(0.0, 0.070, s); float hot = clamp(exp(-s * 1.85) * exp(-dm * dm * 0.72) + foot * 0.52, 0.0, 1.0);
	ALBEDO = min((mix(tip_col, glow_col, hot) * (0.58 + 0.76 * gas.g + 0.24 * gas.a) + mix(glow_col, vec3(1.0), 0.35) * foot * smoothstep(0.28, 0.92, foot) * 0.36) * fx_gain, vec3(1.0)) * mix(1.0, 0.60, max(calm_u, fx_calm));
	ALPHA = clamp(max(foot * 0.92, plume * 0.72 * mix(0.76, 1.0, smoothstep(0.06, 0.74, gas.a))) * smoothstep(0.0, max(fade_dur, 0.01), max(scene_t - born, 0.0)) * gate, 0.0, 1.0);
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
	if _clk.w != rev:
		_site = ship._burn_site(_site); _clk.w = rev
		if _site.is_empty(): misses += 1
	if _site.is_empty(): hide(); return
	if not is_instance_valid(_node) or _node.is_queued_for_deletion() or _node.get_parent() != ship._dmg_root:
		_drop(_node, false); _mat = material(fx); var prof := profile(str(ship.faction))
		_mat.set_shader_parameter("glow_col", prof[0]); _mat.set_shader_parameter("tip_col", prof[1]); _mat.set_shader_parameter("shape", prof[2]); _mat.set_shader_parameter("hull_len", maxf(float(ship.hull.L), 1.0)); _mat.set_shader_parameter("seed", float(posmod(int(ship._seed), 997)) / 997.0)
		_node = MeshInstance3D.new(); _node.name = "fx_burn_state"; _node.mesh = fx.pictures().quad; _node.material_override = _mat; _node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; _node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED; _node.extra_cull_margin = maxf(float(ship.hull.L), 4.0); ship._dmg_root.add_child(_node)
	var site_p: Vector3 = _site["p"]; var site_n: Vector3 = _site["n"]; _node.position = site_p
	if not (cf or bool(fx.reduce_motion) or bool(ship._reduce_motion())) and dt > 0.0: _clk.z += dt
	_mat.set_shader_parameter("axis_local", (site_n + Vector3.UP * 0.55).normalized()); _mat.set_shader_parameter("born", _clk.x); _mat.set_shader_parameter("fade_dur", _clk.y); _mat.set_shader_parameter("anim_t", _clk.z); _mat.set_shader_parameter("calm_u", 1.0 if cf else 0.0); _mat.set_shader_parameter("gate", 1.0); _node.visible = true; _flags |= 2
