extends RefCounted
const SKEEP := preload("res://render/shader_keep.gd")
# Issue 1374 (Ryan, Nov 20 2026, R362; docs/playbooks/scale.md section 6): one line style for everything drawn as a line
# on or over the battle board. This file owns the width (by camera distance), the glow and the fade; callers name only a
# role, and the role's colour comes from ROLE below. Change a width or a glow here and every line follows.
#
# The rule, in plain words:
# - width: a line is CORE_W world units wide up close, and never thinner than CORE_PX screen pixels further out;
# - fade: when the pixel floor widens a line, it dims in step (WIDEN_DIM), so zooming out never makes lines heavier;
# - glow: a soft band GLOW_W wide on one side (edges) or both (path lines), starting at GLOW_K of the core's strength;
#   the grid and the target rings are core only (no glow), so the board stays quiet (RULEBOOK 10.1);
# - breath: terrain and hazard edges shimmer slowly (BREATH deep), everything the player acts on stays steady;
# - the quiet grid (issue 3067, R554; issue 3317 Option B): the plain hex grid of the normal view is a sharp neutral
#   silver hairline (GRID_W up close, GRID_PX floor further out, GRID_MAX_PX ceiling, grid_holo), so the ships win the
#   frame at camera 170; Z's tactical grid, the move hexes and the hovered hex keep the full CORE_W width;
# - the drop-line under a raised hull and its anchor dot show only while it is hovered, selected or in move planning,
#   never at rest (drop_k; issue 3067, R554, RULEBOOK 7.10), unless the player turns on "Always show height lines".

const SHADER_CACHE := preload("res://render/shader_cache.gd")
const CORE_W := 0.22
const CORE_PX := 1.15
# issue 2464 (RC9) and issue 3317 Option B: the pixel ceilings, so nothing on the board grows into a bar or a pillar
# when the camera is close. Every board line and band marker is at most CORE_MAX_PX wide on screen; the drop-line under
# a raised hull is thinner (DROP_MAX_PX) and its anchor dot is DOT_R world units in radius, never more than DOT_MAX_PX
# across, soft edge included. Hover widening and growth apply before the ceiling, so a hovered mark obeys it too.
const CORE_MAX_PX := 3.5
const DROP_MAX_PX := 3.0
const DOT_R := 0.55
const DOT_MAX_PX := 7.0
# issue 3067 (R554) and issue 3317 Option B: the plain grid's core width, pixel floor, pixel ceiling and analytical AA
# width factor (GRID_PX keeps hairlines intact zoomed out; GRID_MAX_PX caps close-up width)
const GRID_W := 0.15
const GRID_PX := 1.05
const GRID_MAX_PX := 2.2
const AA_K := 0.75
# issue 3067: below this eased hover strength the drop-line and its dot are hidden, not drawn at zero
const DROP_SHOW := 0.002
const GLOW_W := 1.0
const GLOW_K := 0.18
const WIDEN_DIM := 0.35
const BREATH := 0.18

# the colour list (rgb) and each role's strength (a). Picks kept as they were made: the neutral grid (F1), the move blue
# (F1: no terrain uses it), the hovered hex ember (issue 271, R191), bone for threat (R174), the hazard and terrain edge
# colours (issue 1267), the amber solid ground rim (issue 1359, R361), the storm corona cool cyan-white (issue 1269).
const ROLE := {
	# the hex grid, per board look ("grid" is the normal view's)
	"grid": Color(0.66, 0.70, 0.78, 0.075),
	"grid_holo": Color(0.76, 0.81, 0.88, 0.17),   # issue 3317 Option B: neutral F1 silver-slate hairline
	"grid_ghost": Color(0.74, 0.80, 0.88, 0.16),
	"grid_tactical": Color(0.74, 0.79, 0.86, 0.18),
	# a ship's move hexes and its path
	"move": Color(0.25, 0.55, 1.0, 0.22),
	"move_fill": Color(0.10, 0.45, 1.0, 0.36),
	"move_hot": Color(0.30, 0.70, 1.0, 0.55),
	"move_rim": Color(0.30, 0.62, 0.85, 1.0),
	"move_rim_hot": Color(0.64, 0.88, 1.0, 1.0),
	"move_edge": Color(0.45, 0.85, 1.0, 1.0),
	"path": Color(0.45, 0.78, 1.0, 0.55),
	"hover": Color(1.0, 0.541, 0.227, 0.9),
	"threat": Color(0.941, 0.918, 0.871, 1.0),
	# targets: in reach now (red), in reach from the planned hex (orange), the one picked (white-hot), boarding, abilities
	"target": Color(1.0, 0.25, 0.2, 0.95),
	"target_plan": Color(1.0, 0.62, 0.22, 0.9),
	"target_on": Color(1.0, 0.85, 0.75, 1.0),
	"board": Color(1.0, 0.75, 0.3, 1.0),
	"ability": Color(1.0, 1.0, 1.0, 0.85),
	# issue 1444 forecasts: the armed ram's run, the nova shell's blast, and a friendly ship that would be hit (fills are
	# the see-through hex tint under the edge)
	"ram": Color(1.0, 0.55, 0.2, 0.95),
	"ram_fill": Color(1.0, 0.45, 0.15, 0.28),
	"blast": Color(1.0, 0.82, 0.45, 0.9),
	"blast_fill": Color(1.0, 0.7, 0.3, 0.3),
	"danger": Color(1.0, 0.12, 0.18, 1.0),
	"blocker": Color(0.75, 0.27, 0.05, 1.0),   # issue 3111 (Ryan Dec 11): deeper burnt orange for hover blocker rims
	# terrain, hazard and objective edges, by kind
	"edge_neb": Color(0.93, 0.55, 0.65, 0.75),   # R353: rose, like the lit nebula
	"edge_storm": Color(1.0, 0.88, 0.45, 0.7),
	"edge_debris": Color(0.86, 0.77, 0.56, 0.6),
	"edge_rock": Color(0.72, 0.76, 0.84, 0.45),
	"edge_solid": Color(0.95, 0.56, 0.24, 0.8),
	"edge_exit": Color(0.49, 1.0, 0.61, 0.85),
	"edge_texit": Color(0.95, 0.5, 0.45, 0.85),
	"edge_guard": Color(0.95, 0.5, 0.45, 0.8),
	"edge_hold": Color(1.0, 0.78, 0.35, 0.9),
	"edge_rim": Color(0.8, 0.55, 1.0, 0.8),
	"edge_pull": Color(0.62, 0.48, 0.95, 0.45),
	# issue 1446: where the next reinforcements come in (enemy coral, yours mint, as their ship rings), and an inspected
	# enemy's gun arcs (bone, the threat colour, kept quiet under your own ship's fans)
	"edge_arrive_enemy": Color(1.0, 0.54, 0.42, 0.9),
	"edge_arrive_ally": Color(0.32, 0.94, 0.77, 0.9),
	"arc_enemy": Color(0.941, 0.918, 0.871, 0.42),
	"edge_reach_enemy": Color(0.941, 0.918, 0.871, 0.6),   # issue 1446: the outline of where an inspected enemy can reach next turn
	# issue 1582: the drop-line from an off-plane hull to its hex, in its footprint's colour (yours mint, the enemy's violet)
	"drop_ally": Color(0.32, 0.94, 0.77, 0.75),
	"drop_enemy": Color(0.62, 0.22, 1.0, 0.75),
	"drop_neutral": Color(0.8, 0.85, 0.9, 0.75),
	# issue 2464 (RC9): the mesh-built board markers take their colours here too. The footprint under every ship (yours a
	# mint ring, the enemy's a broken violet hex, the HUD's FRIEND mint per R149), and the move-planning ghost: its hull
	# tint (strength = its silhouette) and the ring under it
	"footprint_ally": Color(0.32, 0.94, 0.77, 0.85),
	# the ring under a ship: the one that is up (ember, issue 271, R191), an enemy taking its activation (lilac), and the
	# target of an enemy volley (glass_shell ALERT: danger, issue 1211)
	"select": Color(1.0, 0.541, 0.227, 1.0),
	"select_enemy": Color(0.79, 0.64, 1.0, 1.0),
	"aim": Color(1.0, 0.2667, 0.2, 1.0),
	"footprint_enemy": Color(0.62, 0.22, 1.0, 0.9),
	"ghost": Color(0.45, 0.78, 1.0, 0.6),
	"ghost_ring": Color(0.6, 0.85, 1.0, 1.0),
	# storm plasma filaments (issue 3129 S2; issue 1360 legacy bolts): saturated ice-cyan core (no flat white AgX clip),
	# deep electric sapphire-cyan skirt, cool ionized cyan corona (HDR values)
	"bolt_core": Color(0.68, 1.24, 1.42, 1.0),
	"bolt_skirt": Color(0.04, 0.62, 1.38, 1.0),
	"bolt_corona": Color(0.18, 0.56, 0.96, 1.0),
}

# roles drawn as a core line only (no glow band)
const NO_GLOW := ["grid", "grid_holo", "grid_ghost", "grid_tactical", "target", "target_plan", "target_on", "board",
	"ability", "hover", "ram", "blast", "danger"]


static func col(role: String) -> Color:
	return ROLE.get(role, Color(1, 1, 1, 1))


static func glow(role: String) -> float:
	return 0.0 if NO_GLOW.has(role) else 1.0


# issue 3067 (R554, RULEBOOK 7.10): how much of the drop-line and anchor dot shows for a hull's eased hover strength
# (ship_view.gd drop_hot: 0 at rest, 1 hovered, selected or in move planning). 0 hides both, so ships never stand on
# flight pegs at rest; it eases in and out with the hover instead of popping.
# Neon's look on PR 3084 (Board, Dec 6): the player's "Always show height lines" setting (main.gd sets it from
# settings["height_lines_always"], off by default) brings back the faint resting line on every raised hull and wing.
static var always_drop := false


static func drop_k(hot: float) -> float:
	if always_drop:
		return 1.0
	return clampf(hot, 0.0, 1.0) if hot > DROP_SHOW else 0.0


# the shared shader code. d: distance into the line from its outer edge (world units); fw: how far d moves per screen
# pixel (fwidth(d)), so the pixel floor holds at any zoom; g: 1 for a glow band, 0 for core only
const GLSL := """
// render/line_style.gd (issue 1374, R362): one width, glow and fade for every board line
const float LS_CORE_W = %s;
const float LS_CORE_PX = %s;
const float LS_CORE_MAX_PX = %s;
const float LS_GLOW_W = %s;
const float LS_GLOW_K = %s;
const float LS_WIDEN_DIM = %s;
const float LS_BREATH = %s;
// issue 2464: the shared stroke carries the pixel ceiling too (LS_CORE_MAX_PX), so every line drawn through it (move
// rims, paths, terrain and hazard edges, the grid, the drop-line) stays a line up close; a line the ceiling narrows is
// never brightened (ls_dim holds at 1 below CORE_W)
float ls_core_w(float fw) { return min(max(LS_CORE_W, LS_CORE_PX * fw), max(LS_CORE_MAX_PX, LS_CORE_PX) * fw); }
float ls_dim(float w) { return mix(1.0, LS_CORE_W / max(w, LS_CORE_W), LS_WIDEN_DIM); }
// issue 3067 (R554) and issue 3317 Option B: the quiet plain grid with its own pixel floor, ceiling and AA factor
const float LS_GRID_W = %s;
const float LS_GRID_PX = %s;
const float LS_GRID_MAX_PX = %s;
const float LS_AA_K = %s;
float ls_grid_w(float fw) { return min(max(LS_GRID_W, LS_GRID_PX * fw), max(LS_GRID_MAX_PX, LS_GRID_PX) * fw); }
float ls_grid_dim(float w) { return mix(1.0, LS_GRID_W / max(w, LS_GRID_W), LS_WIDEN_DIM); }
// issue 2464 (Codex sol round 3): a width is set from the true screen gradient (ls_px: world units per pixel across the
// line, Euclidean), which fwidth overstates by up to 1.41 on a diagonal; fwidth stays for the antialiased edge only
float ls_px(float v) { return max(length(vec2(dFdx(v), dFdy(v))), 0.0001); }
float ls_line2(float d, float px, float fw, float g) {
	float w = ls_core_w(px);
	float aa = min(fw, LS_AA_K * px);
	// Codex sol round 4: the outer fade is centred on the width, so the core still overlaps the glow's start (no dark seam)
	float core = smoothstep(-aa, 0.0, d) * (1.0 - smoothstep(w - 0.5 * aa, w + 0.5 * aa, d));
	float gl = g * LS_GLOW_K * clamp(1.0 - (d - w) / LS_GLOW_W, 0.0, 1.0) * step(w, d);
	return max(core, gl) * ls_dim(w);
}
float ls_line(float d, float fw, float g) { return ls_line2(d, fw, fw, g); }
float ls_breath(vec3 wp, float t) { return 1.0 - LS_BREATH + LS_BREATH * sin(t * 1.3 + wp.x * 0.05 + wp.z * 0.04); }
const vec3 LS_MOVE_RIM = vec3(%s, %s, %s);
const vec3 LS_MOVE_RIM_HOT = vec3(%s, %s, %s);
const vec3 LS_THREAT = vec3(%s, %s, %s);
const vec3 LS_BOLT_CORE = vec3(%s, %s, %s);
const vec3 LS_BOLT_SKIRT = vec3(%s, %s, %s);
const vec3 LS_BOLT_CORONA = vec3(%s, %s, %s);
""" % [CORE_W, CORE_PX, CORE_MAX_PX, GLOW_W, GLOW_K, WIDEN_DIM, BREATH, GRID_W, GRID_PX, GRID_MAX_PX, AA_K,
	ROLE["move_rim"].r, ROLE["move_rim"].g, ROLE["move_rim"].b,
	ROLE["move_rim_hot"].r, ROLE["move_rim_hot"].g, ROLE["move_rim_hot"].b,
	ROLE["threat"].r, ROLE["threat"].g, ROLE["threat"].b,
	ROLE["bolt_core"].r, ROLE["bolt_core"].g, ROLE["bolt_core"].b,
	ROLE["bolt_skirt"].r, ROLE["bolt_skirt"].g, ROLE["bolt_skirt"].b,
	ROLE["bolt_corona"].r, ROLE["bolt_corona"].g, ROLE["bolt_corona"].b]

# the shared line material for strips built by strip_into(): COLOR is the role's colour and strength, UV.x the distance
# into the line, UV.y 1 for a glow band (plus 2 for one half of a centred line, which starts at the line's middle); gain is how strong the whole mesh shows (the board look's edge gains), breath 1
# for the slow shimmer of terrain and hazard edges
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform float gain = 1.0;
uniform float cut_overlay_alpha = 1.0;
uniform float breath = 0.0;
""" + GLSL + """
varying vec4 vcol;
varying vec3 wp;
varying float vg;
varying float vc;
void vertex() { vcol = COLOR; vc = step(1.5, UV.y); vg = UV.y - 2.0 * vc; wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float fw = max(fwidth(UV.x), 0.0001);
	float px = ls_px(UV.x);
	float d = UV.x + vc * 0.5 * ls_core_w(px);
	float l = ls_line2(d, px, fw, vg);
	float sh = mix(1.0, ls_breath(wp, TIME), breath);
	ALBEDO = vcol.rgb * vcol.a * gain * sh * l * cut_overlay_alpha;
}
"""

# issue 1582: a straight line drawn on its own quad (the drop-line under an off-plane hull). UV.x runs across the quad,
# qw world units wide; the line sits in the middle at the shared core width with its pixel floor and widen-dim, so it
# never breaks up when zoomed out. col is the role's colour and strength, wide a hover widening (1 = normal). max_px caps
# the core's width on screen (issue 2464: zoomed in on a raised Chorus hull the drop-line read as a tall violet pillar).
const QUAD_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col = vec4(1.0);
uniform float qw = 3.0;
uniform float wide = 1.0;
uniform float max_px = 0.0;   // issue 2464: a screen-width ceiling in pixels (0 = none), after the hover widening
""" + GLSL + """
void fragment() {
	float x = abs(UV.x - 0.5) * qw;
	float fw = max(fwidth(UV.x) * qw, 0.0001);   // issue 2464: before the abs, so the middle of the line has no kink (dark dots)
	float px = ls_px(UV.x) * qw;   // Codex sol round 3: the width takes the true screen gradient; fwidth only softens the edge
	float w0 = ls_core_w(px);
	float w = w0 * wide;
	if (max_px > 0.0) { w = min(w, max(max_px, LS_CORE_PX) * px); w0 = min(w0, w); }
	float aa = min(fw, LS_AA_K * px);
	float l = (1.0 - smoothstep(0.5 * w - 0.5 * aa, 0.5 * w + 0.5 * aa, x)) * ls_dim(max(w0, LS_CORE_W));
	ALBEDO = col.rgb * col.a * l;
}
"""


# issue 2464 (RC9): the flat band markers on the board (the footprint ring or broken hex under a ship, its selection ring,
# the ring under the plan ghost). One law with the lines: MARK_W world units wide up close, never thinner than CORE_PX
# screen pixels further out and dimmed in step when the floor widens it (WIDEN_DIM), never wider than CORE_MAX_PX up close.
# The band's mesh carries UV.x 0 to 1 across a band qw wide (mark_band_into); col is the colour and strength (alpha
# blended, as the markers always were), fade the board-mark and cut-overlay fades.
const MARK_W := 0.5
const MARK_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col = vec4(1.0);
uniform float qw = 1.0;
uniform float fade = 1.0;
""" + GLSL + """
const float MARK_W = %s;
void fragment() {
	float x = abs(UV.x - 0.5) * qw;
	float fw = max(fwidth(UV.x) * qw, 0.0001);   // issue 2464: before the abs, so the middle of the line has no kink (dark dots)
	float px = ls_px(UV.x) * qw;   // Codex sol round 3: the width takes the true screen gradient; fwidth only softens the edge
	float w = min(max(MARK_W, LS_CORE_PX * px), max(LS_CORE_MAX_PX, LS_CORE_PX) * px);
	float aa = min(fw, LS_AA_K * px);
	float l = 1.0 - smoothstep(0.5 * w - 0.5 * aa, 0.5 * w + 0.5 * aa, x);
	ALBEDO = col.rgb;
	ALPHA = col.a * fade * l * mix(1.0, MARK_W / max(w, MARK_W), LS_WIDEN_DIM);
}
""" % [MARK_W]

# the room a band mesh gives its line: MARK_W plus the anti-aliased edge and the pixel floor at the battle camera (kept
# narrow: a band mesh counts in the bounds the campaign map measures fleets by)
const MARK_QW := 1.2


static func mark_material(c: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SKEEP.of(MARK_SHADER)
	m.set_shader_parameter("qw", MARK_QW)
	m.set_shader_parameter("col", c)
	return m


# issue 2464 (RC9): the anchor dot on the plane under a raised hull (the drop-line's foot). A flat quad DOT_QW across;
# the disc is DOT_R times grow (the hover growth) in world units, then held to DOT_MAX_PX across on screen and to the pixel floor,
# so the ceiling holds when hovered too. Additive, as the drop-line it ends.
const DOT_QW := 2.0
const DOT_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 col = vec4(1.0);
uniform float grow = 1.0;
""" + GLSL + """
const float DOT_R = %s;
const float DOT_MAX_PX = %s;
const float DOT_QW = %s;
void fragment() {
	vec2 p = (UV - vec2(0.5)) * DOT_QW;
	// Codex sol round 2: the cap holds on the whole projected disc, at any orbit tilt. J maps a screen pixel to world
	// units on the plane; its smallest stretch (smin) is the most a world unit can grow on screen, along the least
	// foreshortened axis, so a radius of 0.5 * DOT_MAX_PX * smin never spans more than DOT_MAX_PX pixels across in any direction.
	vec2 jx = dFdx(p);
	vec2 jy = dFdy(p);
	float aa = dot(jx, jx), bb = dot(jy, jy), ab = dot(jx, jy);
	float tr = aa + bb;
	float smin = sqrt(max(0.5 * (tr - sqrt(max(tr * tr - 4.0 * (aa * bb - ab * ab), 0.0))), 1e-10));
	float fw = max(fwidth(length(p)), 0.0001);
	// Codex sol round 3: DOT_MAX_PX is the whole disc's width on screen (soft edge included), so the radius is half of it
	float r = max(min(DOT_R * grow, 0.5 * DOT_MAX_PX * smin), 0.5 * LS_CORE_PX * smin);
	float l = 1.0 - smoothstep(r - fw, r, length(p));   // the soft edge sits inside r, so the cap includes it
	ALBEDO = col.rgb * col.a * l;
}
""" % [DOT_R, DOT_MAX_PX, DOT_QW]


static func dot_material(c: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SKEEP.of(DOT_SHADER)
	m.set_shader_parameter("col", c)
	return m


static func dot_mesh() -> PlaneMesh:
	var p := PlaneMesh.new()
	p.size = Vector2(DOT_QW, DOT_QW)
	return p


# the colour and strength a marker material shows now (col times its fade), for the HUD code and the checks
static func mark_col(m: Material) -> Color:
	if m is ShaderMaterial:
		var c: Color = (m as ShaderMaterial).get_shader_parameter("col")
		var f = (m as ShaderMaterial).get_shader_parameter("fade")
		return Color(c, c.a * (1.0 if f == null else float(f)))
	if m is BaseMaterial3D:
		return (m as BaseMaterial3D).albedo_color
	return Color(1, 1, 1, 1)


# one band segment from a to b (the line's middle, in the board plane) into a SurfaceTool, MARK_QW wide, UV.x across it
static func mark_band_into(st: SurfaceTool, a: Vector3, b: Vector3) -> void:
	var side := (b - a).cross(Vector3.UP).normalized() * (MARK_QW * 0.5)
	_mark_band_quad(st, a, b, side, side)


# A closed band around a flat loop with distinct neighbours and no reversals. Both pieces at a join use the same
# cross-section. Its offset projects to half the band width along either edge normal, so the UV slope stays the same.
static func mark_closed_band(pts: PackedVector3Array) -> ArrayMesh:
	var joins := PackedVector3Array()
	var prev := (pts[0] - pts[-1]).cross(Vector3.UP).normalized()
	for i in pts.size():
		var next := (pts[(i + 1) % pts.size()] - pts[i]).cross(Vector3.UP).normalized()
		joins.append((prev + next) * (MARK_QW * 0.5 / (1.0 + prev.dot(next))))
		prev = next
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in pts.size():
		var j := (i + 1) % pts.size()
		_mark_band_quad(st, pts[i], pts[j], joins[i], joins[j])
	return st.commit()


static func _mark_band_quad(st: SurfaceTool, a: Vector3, b: Vector3, side_a: Vector3, side_b: Vector3) -> void:
	var p := [a - side_a, b - side_b, b + side_b, a + side_a]
	var u := [0.0, 0.0, 1.0, 1.0]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_uv(Vector2(u[i], 0.0))
		st.add_vertex(p[i])


# a closed ring of radius r (the band's middle) as a band mesh
static func mark_ring(r: float, segs := 64) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segs:
		var a0 := TAU * i / float(segs)
		var a1 := TAU * (i + 1) / float(segs)
		_mark_arc(st, r, a0, a1)
	return st.commit()


# a ring band piece between two angles: the quad's inner and outer edges follow the circle, so the ring has no seams
static func _mark_arc(st: SurfaceTool, r: float, a0: float, a1: float) -> void:
	var h := MARK_QW * 0.5
	var d0 := Vector3(cos(a0), 0, sin(a0))
	var d1 := Vector3(cos(a1), 0, sin(a1))
	var p := [d0 * (r - h), d1 * (r - h), d1 * (r + h), d0 * (r + h)]
	var u := [0.0, 0.0, 1.0, 1.0]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_uv(Vector2(u[i], 0.0))
		st.add_vertex(p[i])


# the enemy footprint: a hex of corner radius r with each side broken in the middle, as a band mesh
static func mark_broken_hex(r: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 6:
		var a := Vector3(cos(deg_to_rad(60.0 * i + 30.0)), 0, sin(deg_to_rad(60.0 * i + 30.0))) * r
		var b := Vector3(cos(deg_to_rad(60.0 * (i + 1) + 30.0)), 0, sin(deg_to_rad(60.0 * (i + 1) + 30.0))) * r
		for seg in [[0.0, 0.38], [0.62, 1.0]]:
			mark_band_into(st, a.lerp(b, seg[0]), a.lerp(b, seg[1]))
	return st.commit()


static func quad_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SKEEP.of(QUAD_SHADER)   # issue 1780: one compiled quad shader per session
	return m


# how far past the outer edge a strip starts (room for the anti-aliased edge) and how deep it runs (the widest core the
# pixel floor gives when zoomed far out, plus the glow band)
const STRIP_OUT := 0.25
const STRIP_IN := 4.4


static func material(breath := false) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER_CACHE.for_code(SHADER)
	m.set_shader_parameter("breath", 1.0 if breath else 0.0)
	return m


# one line segment into a SurfaceTool (PRIMITIVE_TRIANGLES): a0 to b0 is the line's outer edge, inward points from it
# toward the glow side, in the board plane, scaled so one unit along it is one unit away from the line. c overrides the
# role's colour (a terrain kind's edge, a faction tint). centred: a0 to b0 is the middle of a line seen from both sides
# (a path); call it once per side, with opposite inward directions.
static func strip_into(st: SurfaceTool, a0: Vector3, b0: Vector3, inward_a: Vector3, inward_b: Vector3, role: String, c := Color(0, 0, 0, -1), centred := false) -> void:
	var cc: Color = col(role) if c.a < 0.0 else c
	var g := glow(role)
	var depth := STRIP_IN if g > 0.0 else 1.6
	var out := 0.0 if centred else STRIP_OUT
	var p0 := a0 - inward_a * out
	var p1 := b0 - inward_b * out
	var p2 := b0 + inward_b * depth
	var p3 := a0 + inward_a * depth
	var u := g + (2.0 if centred else 0.0)
	for v in [[p0, -out], [p1, -out], [p2, depth], [p0, -out], [p2, depth], [p3, depth]]:
		st.set_color(cc)
		st.set_uv(Vector2(v[1], u))
		st.add_vertex(v[0])
