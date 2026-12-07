extends RefCounted
## Issue 3061 (R554, Ryan Dec 6 2026; RULEBOOK 6.11): the shield cage. The shield is a smoothed cage further out than the
## old fitted shell, clear at rest, lit only on the struck side when hit (a soft ripple from the impact with a depth
## edge, tighter and hotter as the shield weakens), and its clean collapse (1.225 s, R358) closes into the killing blow
## with one signature per faction. fx_ship.gd builds it; this file holds its settings, shape tuning and shader.
##
## Dev switches (the look bench shows control against the new look; the game reads neither):
##   VS_SHIELD_LOOK=fitted (or rendering/effects/shield_look) brings back the old tight shell and its shader (fx_shaders
##     SHIELD), with Rim and Gap at rest, as the control.
##   VS_SHIELD_REST=edge (or rendering/effects/shield_rest) is Neon's mid option: a thin edge on the live sides only while
##     the ship is hovered or selected, clear otherwise. The game look is "clear".
##   VS_SHIELD_QUALITY=low (or rendering/effects/shield_quality; always on the Compatibility renderer) drops the depth
##     edge and the 3D cell patterns for cheaper ones. Shape, timing and colours stay the same.

const SH := preload("res://fx/fx_shaders.gd")

# The cage stands this share of the hull's smaller cross span off the hull (Neon's moonshot: 18 to 25 percent; the old
# fitted shell used 8 percent). It is measured from the nearest hull face before smoothing; the blur and the mesh smoothing
# round the cage in at sharp outside corners by up to about a third of it, so the measured cage sits at about 15 percent
# at its closest, 22 percent typically and 27 at most (shield_cage_3061_check.gd prints the real numbers per hull).
const CLEARANCE := 0.23
# Grid cells across the clearance. The cage is smooth, so its grid is coarser than the old shell's.
const CELLS_PER_GAP := 3.0
# Passes of a [1 2 1] blur over the distance field: the offsets of separate parts merge into one rounded cage, so a waist
# or a gap between two parts never pinches in and nothing bulges at one spot (R303).
const BLUR_PASSES := 3
# Taubin smoothing passes on the meshed cage (shrink-free), so facets and grid steps never show in the light.
const SMOOTH_PASSES := 6
const TAUBIN_LAMBDA := 0.5
const TAUBIN_MU := -0.53

const LOOKS := ["cage", "fitted"]


static func _setting(env: String, key: String, fallback: String) -> String:
	var v := OS.get_environment(env)
	if v.is_empty():
		v = str(ProjectSettings.get_setting(key, fallback))
	return v


# true: the cage (the game look since R554); false: the old fitted shell, for the control row only.
static func on() -> bool:
	return _setting("VS_SHIELD_LOOK", "rendering/effects/shield_look", "cage") != "fitted"


# Neon's mid option for the sheet: a thin edge on hover or selection only.
static func rest_edge() -> bool:
	return _setting("VS_SHIELD_REST", "rendering/effects/shield_rest", "clear") == "edge"


static func low_quality(fx = null) -> bool:
	if fx != null and bool(fx.get("compat")):
		return true
	return _setting("VS_SHIELD_QUALITY", "rendering/effects/shield_quality", "high") == "low"


# Goes into every skin cache key (disk and session), so a skin baked with another shape is never reused.
static func shape_tag(cage := true) -> String:
	if not cage:
		return ""
	return "cage:c%.3f:g%.1f:b%d:s%d:%.2f:%.2f:f%.2f:u%d:%d" % [CLEARANCE, CELLS_PER_GAP, BLUR_PASSES, SMOOTH_PASSES, TAUBIN_LAMBDA,
		TAUBIN_MU, FLOOR, int(FOLD_DEG), UNFOLD_ROUNDS]


static func material(fx) -> ShaderMaterial:
	var low := low_quality(fx)
	return fx.mat(SHADER, 2, "#define CAGE_LOW\n" if low else "", "mat shield cage" + (" low" if low else ""))


# The grid step and the clearance for a hull box (hull units).
static func grid(box: AABB) -> Vector2:
	var axis := box.get_longest_axis_index()
	var length := maxf(box.size[axis], 0.1)
	# the smaller cross span of a long hull: the shorter of its two short sides
	var cross_span := maxf(minf(box.size[(axis + 1) % 3], box.size[(axis + 2) % 3]), 0.05)
	var gap := cross_span * CLEARANCE
	var step := clampf(gap / CELLS_PER_GAP, length / 160.0, length / 56.0)
	return Vector2(step, maxf(gap, step * 2.0))


# Thin parts the grid rays can slip between (masts, aerials, gun barrels) still push the cage out: every hull triangle is
# sampled at grid spacing (its corners, and points across it when it is bigger than a cell), each into its grid cell.
# Returns the sample points (grid units) whose cells were not sampled yet.
static func corner_samples(faces: PackedVector3Array, origin: Vector3, step: float, size: Vector3i, stride: Vector3i,
		sampled: PackedByteArray) -> PackedVector3Array:
	var out := PackedVector3Array()
	var top := size - Vector3i.ONE
	for t in range(0, faces.size(), 3):
		var a := (faces[t] - origin) / step
		var b := (faces[t + 1] - origin) / step
		var c := (faces[t + 2] - origin) / step
		var n := maxi(1, ceili(maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))))
		for i in n + 1:
			for j in n + 1 - i:
				var p := a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n)
				var cell := Vector3i(p).clamp(Vector3i.ZERO, top)
				var ci := cell.x + cell.y * stride.y + cell.z * stride.z
				if sampled[ci] == 0:
					sampled[ci] = 1
					out.append(p)
	return out


# Squared grid distances in, smoothed linear distances out (grid units), in place. Returns the raw linear distances.
static func smooth_field(field: PackedFloat32Array, size: Vector3i, stride: Vector3i) -> PackedFloat32Array:
	for i in field.size():
		field[i] = sqrt(field[i])
	var raw := field.duplicate()
	var tmp := PackedFloat32Array()
	tmp.resize(field.size())
	for _pass in BLUR_PASSES:
		for axis in 3:
			var st := stride[axis]
			var n := size[axis]
			for i in field.size():
				var c := (i / st) % n
				var a := field[i - st] if c > 0 else field[i]
				var b := field[i + st] if c < n - 1 else field[i]
				tmp[i] = (a + field[i] * 2.0 + b) * 0.25
			var swap := field
			field = tmp
			tmp = swap
	# Packed arrays are passed by reference and `field` is the caller's array; the swaps only rebind the local names, so
	# after an odd number of swaps the caller's buffer is `tmp`, and the blurred result is copied into it
	if BLUR_PASSES * 3 % 2 == 1:
		for i in field.size():
			tmp[i] = field[i]
	return raw


# The cage never comes closer to the hull than this share of its clearance: the blur and the smoothing round it in at thin
# parts and sharp outside corners, and push_out moves any point that came too close back out along the raw distance.
const FLOOR := 0.72


static func _sample(raw: PackedFloat32Array, size: Vector3i, stride: Vector3i, g: Vector3) -> float:
	var q := g.clamp(Vector3.ZERO, Vector3(size - Vector3i.ONE) - Vector3.ONE * 0.001)
	var c := Vector3i(q)
	var f := q - Vector3(c)
	var i := c.x + c.y * stride.y + c.z * stride.z
	var x0 := lerpf(lerpf(raw[i], raw[i + 1], f.x), lerpf(raw[i + stride.y], raw[i + stride.y + 1], f.x), f.y)
	var j := i + stride.z
	var x1 := lerpf(lerpf(raw[j], raw[j + 1], f.x), lerpf(raw[j + stride.y], raw[j + stride.y + 1], f.x), f.y)
	return lerpf(x0, x1, f.z)


# raw: the unsmoothed linear distance field (grid units). Moves cage points that sit closer than floor_cells to the hull
# out along the field's gradient, in place.
static func push_out(vertices: PackedVector3Array, raw: PackedFloat32Array, size: Vector3i, stride: Vector3i,
		origin: Vector3, step: float, floor_cells: float) -> int:
	var moved := 0
	for i in vertices.size():
		var g := (vertices[i] - origin) / step
		var d := _sample(raw, size, stride, g)
		if d >= floor_cells:
			continue
		moved += 1
		for _k in 4:
			var grad := Vector3(
				_sample(raw, size, stride, g + Vector3(0.5, 0, 0)) - _sample(raw, size, stride, g - Vector3(0.5, 0, 0)),
				_sample(raw, size, stride, g + Vector3(0, 0.5, 0)) - _sample(raw, size, stride, g - Vector3(0, 0.5, 0)),
				_sample(raw, size, stride, g + Vector3(0, 0, 0.5)) - _sample(raw, size, stride, g - Vector3(0, 0, 0.5)))
			if grad.length_squared() < 1e-8:
				break
			g += grad.normalized() * (floor_cells - d + 0.05)
			d = _sample(raw, size, stride, g)
			if d >= floor_cells:
				break
		vertices[i] = origin + g * step
	return moved


static func _links(n: int, indices: PackedInt32Array) -> Array[PackedInt32Array]:
	var links: Array[PackedInt32Array] = []
	links.resize(n)
	for t in range(0, indices.size(), 3):
		for e in 3:
			var a := indices[t + e]
			var b := indices[t + (e + 1) % 3]
			if not links[a].has(b):
				links[a].append(b)
			if not links[b].has(a):
				links[b].append(a)
	return links


# Shrink-free Taubin smoothing of the meshed cage, then unfold (below).
static func smooth_mesh(vertices: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var n := vertices.size()
	var links := _links(n, indices)
	var v := vertices
	for k in SMOOTH_PASSES * 2:
		var f := TAUBIN_LAMBDA if k % 2 == 0 else TAUBIN_MU
		var next := PackedVector3Array()
		next.resize(n)
		for i in n:
			var l := links[i]
			if l.is_empty():
				next[i] = v[i]
				continue
			var mean := Vector3.ZERO
			for j in l:
				mean += v[j]
			mean /= float(l.size())
			next[i] = v[i] + (mean - v[i]) * f
		v = next
	return unfold(v, indices, links)


# Taubin's inflating step can fold the cage over itself where two hull parts meet across a slot (between fins, a deck
# gap): the field's crease there is sharp, and neighbours overshoot past each other (171 deg on the PC's I15_11, issue
# 3061 run 1). A fold draws as a dark or bright speck under cull_back. Every vertex of a face pair bent past FOLD_DEG,
# and its ring, gets plain Laplacian steps (which never fold) until no pair is bent that far, at most UNFOLD_ROUNDS.
const FOLD_DEG := 100.0
const UNFOLD_ROUNDS := 8


static func folded(v: PackedVector3Array, indices: PackedInt32Array) -> PackedInt32Array:
	var normals := PackedVector3Array()
	normals.resize(indices.size() / 3)
	for t in range(0, indices.size(), 3):
		var nn := (v[indices[t + 2]] - v[indices[t]]).cross(v[indices[t + 1]] - v[indices[t]])
		normals[t / 3] = nn.normalized() if nn.length_squared() > 1e-24 else Vector3.ZERO
	var limit := cos(deg_to_rad(FOLD_DEG))
	var edges := {}
	var bad := {}
	for t in range(0, indices.size(), 3):
		for e in 3:
			var a := indices[t + e]
			var b := indices[t + (e + 1) % 3]
			var key := Vector2i(mini(a, b), maxi(a, b))
			var other = edges.get(key)
			if other == null:
				edges[key] = t / 3
				continue
			var na := normals[t / 3]
			var nb := normals[int(other)]
			if na != Vector3.ZERO and nb != Vector3.ZERO and na.dot(nb) < limit:
				for k in 3:
					bad[indices[t + k]] = true
					bad[indices[int(other) * 3 + k]] = true
	return PackedInt32Array(bad.keys())


static func unfold(v: PackedVector3Array, indices: PackedInt32Array, links: Array[PackedInt32Array]) -> PackedVector3Array:
	for _round in UNFOLD_ROUNDS:
		var bad := folded(v, indices)
		if bad.is_empty():
			break
		var region := {}
		for i in bad:
			region[i] = true
			for j in links[i]:
				region[j] = true
		for _k in 2:
			var next := v.duplicate()
			for i in region:
				var l := links[i]
				if l.is_empty():
					continue
				var mean := Vector3.ZERO
				for j in l:
					mean += v[j]
				next[i] = v[i] + (mean / float(l.size()) - v[i]) * 0.5
			v = next
	return v


# ---------------------------------------------------------------- shader
# Glasswright collapse light (issue 3061 run 6, Neon r5): the glass ridges and glints pass unchanged up to GLASS_KNEE and
# bend softly toward GLASS_CEIL above it, so the cascade keeps its read at the battle camera but never stacks past white
# at the close camera; GLASS_SAT pushes overlapping hue bands back toward their colour. Reason for the ceiling: the
# blown white bulb on the I15_11 bow at cam 26 (legibility, R556).
const GLASS_KNEE := 0.8
const GLASS_CEIL := 1.7
const GLASS_SAT := 1.3

static func glass_soft(x: float) -> float:
	if x <= GLASS_KNEE:
		return x
	return GLASS_KNEE + (GLASS_CEIL - GLASS_KNEE) * (1.0 - exp(-(x - GLASS_KNEE) / (GLASS_CEIL - GLASS_KNEE)))

# One cage per shielded ship. Clear at rest: nothing draws until a hit, a break, an ion arc or a regen plays (the mesh is
# hidden then too). Up to 6 hits at once, each lighting only the struck side; faction patterns live in triplanar or 3D
# cell space in the hull frame, so nothing pinches at the bow or stern.
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + SH.COMMON + ("const float GLASS_KNEE = %.3f;\nconst float GLASS_CEIL = %.3f;\nconst float GLASS_SAT = %.3f;\n" % [GLASS_KNEE, GLASS_CEIL, GLASS_SAT]) + """
#ifndef CAGE_LOW
uniform sampler2D cage_depth : hint_depth_texture, filter_nearest;
#endif
uniform vec3 col = vec3(1.0);
uniform vec3 contact_col = vec3(1.0);
uniform vec3 rad = vec3(1.0);
uniform bool fitted_shape = false;
uniform int style = 0;
uniform vec4 hits[6];
uniform vec4 hitw[6];
// issue 3061: how much shield was left when each hit struck (1 full, 0 empty): the ripple tightens and runs hotter
uniform float hitk[6];
uniform vec2 ion_arc = vec2(-100.0, 0.0);
uniform float brk_t = -100.0;
uniform vec3 brk_dir = vec3(1.0, 0.0, 0.0);
uniform float regen_t = -100.0;
uniform int brk_look = 2;
uniform bool brk_low = false;
uniform float brk_close = 1.225;
uniform float brk_win = 1.6;
uniform int edge_mode = 0;
uniform vec3 edge_col = vec3(1.0);
uniform vec4 route_on = vec4(0.0);
uniform vec3 route_dirs[4];
// Neon's mid option (dev only): the live sides' thin edge while hovered or selected; 0 in the game
uniform vec4 rest_sides = vec4(0.0);
uniform float rest_edge = 0.0;
varying vec3 vP;
varying vec3 vL;
varying vec3 vNL;
varying vec3 vW;
varying vec3 vN;
void vertex() {
	// The fitted cage is in hull units; the egg keeps unit-sphere coordinates, scaled by rad on its node.
	vP = fitted_shape ? VERTEX : VERTEX * rad;
	vL = vP / rad;
	vNL = fitted_shape ? NORMAL : snorm(NORMAL / rad);
	vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vN = snorm(MODEL_NORMAL_MATRIX * NORMAL);
}
vec3 h33(vec3 p) { p = fract(p * vec3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }
// 3D cells: x = distance to the nearest cell border, y = the cell's id, zw unused; c = the cell's centre
vec2 vor3(vec3 x, out vec3 c) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	c = i;
	for (int a = -1; a <= 1; a++) {
		for (int b = -1; b <= 1; b++) {
			for (int k = -1; k <= 1; k++) {
				vec3 g = vec3(float(a), float(b), float(k));
				vec3 o = h33(i + g);
				vec3 r = g + o - f;
				float d = dot(r, r);
				if (d < d1) { d2 = d1; d1 = d; id = o.x; c = i + g + o; } else if (d < d2) { d2 = d; }
			}
		}
	}
	return vec2(sqrt(d2) - sqrt(d1), id);
}
vec3 tri_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 1e-5);
}
float tri_fbm(vec3 p, vec3 w, vec2 t) {
	return fbm(p.yz + t) * w.x + fbm(p.zx + t + vec2(5.2, 1.3)) * w.y + fbm(p.xy + t + vec2(2.8, 7.1)) * w.z;
}
// one hex lattice plane: x = distance to the nearest edge (0 on it, 0.5 at the centre), yz = the cell centre
vec3 hex2(vec2 hp) {
	const vec2 hs = vec2(1.0, 1.7320508);
	vec4 hcc = floor(vec4(hp, hp - vec2(0.5, 1.0)) / hs.xyxy) + 0.5;
	vec4 hh = vec4(hp - hcc.xy * hs, hp - (hcc.zw + 0.5) * hs);
	bool first = dot(hh.xy, hh.xy) < dot(hh.zw, hh.zw);
	vec2 hq = abs(first ? hh.xy : hh.zw);
	vec2 centre = first ? hcc.xy * hs : (hcc.zw + 0.5) * hs;
	return vec3(0.5 - max(dot(hq, hs * 0.5), hq.x), centre);
}
// the triplanar hex lattice in the hull frame: x = edge distance (blended), yzw = the dominant plane's cell centre (3D)
vec4 tri_hex(vec3 p, vec3 w, float cell) {
	vec3 a = hex2(p.yz / cell);
	vec3 b = hex2(p.zx / cell + vec2(0.31, 0.17));
	vec3 c = hex2(p.xy / cell + vec2(0.53, 0.29));
	float e = a.x * w.x + b.x * w.y + c.x * w.z;
	vec3 centre;
	if (w.x >= w.y && w.x >= w.z) {
		centre = vec3(p.x, a.yz * cell);
	} else if (w.y >= w.z) {
		vec2 q = (b.yz - vec2(0.31, 0.17)) * cell;
		centre = vec3(q.y, p.y, q.x);
	} else {
		vec2 q = (c.yz - vec2(0.53, 0.29)) * cell;
		centre = vec3(q.x, q.y, p.z);
	}
	return vec4(e, centre);
}
vec3 rainbow(float h) {
	return clamp(abs(fract(h + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}
void fragment() {
	vec3 lp = vP;
	vec3 un = snorm(vL);
	vec3 nl = snorm(vNL);
	vec3 w3 = tri_w(nl);
	float maxR = length(rad);
	float wpx = px_world(1.0, -VERTEX.z, PROJECTION_MATRIX);
	vec3 V = normalize(CAMERA_POSITION_WORLD - vW);
	float ndv = abs(dot(snorm(vN), V));
	float fres = spow(1.0 - ndv, 3.0);
	// how close the cage passes in front of (or through) whatever is behind it: a hull, a rock, another ship
	float near_geo = 0.0;
#ifndef CAGE_LOW
	float sd = texture(cage_depth, SCREEN_UV).r;
	vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, sd, 1.0);
	float scene_z = -sv.z / sv.w;
	near_geo = 1.0 - smoothstep(0.0, max(maxR * 0.05, wpx * 3.0), scene_z + VERTEX.z);
#endif

	// ---- hits: only the struck side lights
	float I = 0.0;
	float contact = 0.0;
	float strain = 0.0;
	float lit = 0.0;
	float weak_most = 0.0;
	for (int i = 0; i < 6; i++) {
		vec4 h = hits[i];
		float age = scene_t - h.w;
		float life = max(hitw[i].y, 1e-3);
		if (age < 0.0 || age > life) { continue; }
		float f = age / life;
		float S = hitw[i].x;
		float s_cap = min(S, 1.8);
		float weak = 1.0 - clamp(hitk[i], 0.0, 1.0);
		// the struck side: the half of the cage facing the contact, nothing past its edge
		float side = smoothstep(0.0, 0.3, dot(un, snorm(h.xyz / rad)));
		float spread = clamp(hitw[i].z * mix(1.0, 0.55, weak), wpx * 12.0, maxR * 0.6);
		float d = length(lp - h.xyz);
		float m = side * (1.0 - smoothstep(spread * 0.5, spread, d));
		if (m <= 0.0) { continue; }
		float heat = mix(1.0, 1.8, weak);
		float fade = (1.0 - f) * (1.0 - f) * smoothstep(0.0, 0.025, age);
		// thin rings from the impact, closer together and thinner on a weak shield (cloud sheet r1: rings a tenth of the
		// spread wide merged into one bright cloud at camera 26)
		float rw = max((0.16 + age * 0.25) * mix(1.0, 0.7, weak), wpx * 1.2);
		float rg = 0.0;
		for (int j = 0; j < 3; j++) {
			float aj = age - float(j) * mix(0.09, 0.055, weak);
			if (aj > 0.0) {
				float fr = sqrt(aj / life) * spread * 0.92;
				float rd = (d - fr) / rw;
				rg += exp(-rd * rd) * (j == 0 ? 1.0 : (j == 1 ? 0.55 : 0.3));
			}
		}
		// a soft lit patch round the contact, gone in the first third of the ripple
		float pd = d / max(spread * 0.18, wpx * 4.0);
		float patch = exp(-pd * pd) * (1.0 - smoothstep(0.0, 0.3, f));
		float hd = d / max((0.5 + s_cap * 0.2) * mix(1.0, 0.75, weak), wpx * 3.0);
		contact += exp(-hd * hd) * 3.0 * (1.0 - smoothstep(0.06, 0.16, age)) * s_cap * heat * side * mix(1.0, 0.25, fx_calm);
		I += (rg * 1.3 + patch * 0.3) * m * fade * s_cap * heat;
		lit = max(lit, m * fade);
		weak_most = max(weak_most, weak * m);
		if (hitw[i].w > 0.5) {
			// a strained shield crackles round the contact (slow breathing under reduce flashing)
			float beat = 0.3 + 0.7 * pow(0.5 + 0.5 * cos(age * 28.0), 2.0);
			strain = max(strain, m * fade * mix(beat, 0.55, fx_calm));
		}
	}
	// the depth edge: where the lit cage meets anything behind it, a thin bright line
	I += near_geo * lit * 1.6;
	I += strain * (0.25 + 2.0 * fres);

	// regen: one thin band sweeps stern to bow
	float ra = scene_t - regen_t;
	if (ra > 0.0 && ra < 1.0) {
		float band = (vL.x * 0.5 + 0.5) - ra * 1.3 + 0.15;
		I += exp(-band * band * 140.0) * 0.35 * (1.0 - ra);
	}

	// ---- the faction's pattern (only ever multiplies light that is already there)
	float pat = 1.0;
	vec4 hx = vec4(0.5, 0.0, 0.0, 0.0);
	if (style == 0) {
		float cr = spow(1.0 - abs(tri_fbm(lp * 0.45, w3, vec2(scene_t * 0.4)) * 2.0 - 1.0), 8.0);
		pat = 0.55 + 1.5 * cr;
	} else if (style == 1) {
		hx = tri_hex(lp, w3, 1.5);
		pat = 0.35 + 1.8 * smoothstep(0.07, 0.0, hx.x);
	} else if (style == 2) {
		float fl = mix(step(0.3, vnoise(vec2(scene_t * 28.0, 3.0))), 0.8, fx_calm);
		float pa = smoothstep(0.35, 0.65, tri_fbm(lp * 0.3, w3, vec2(scene_t * 0.7)));
		pat = mix(0.5, 1.0, fl) * mix(0.35, 1.2, pa);
	} else {
		pat = 0.75 + 0.45 * sin(dot(lp, vec3(0.8, 0.6, 0.5)) + scene_t * 1.4);
	}
	pat = mix(pat, 1.0, 0.25 * weak_most);   // a nearly empty shield runs hot and even near the contact

	vec3 C = col;
	if (style == 3) {
		// thin glass film: the hue turns with the view, not with a wrapped angle
		C = mix(col, rainbow(fract(ndv * 1.6 + dot(nl, vec3(0.3, 0.5, 0.2)) * 0.5 + scene_t * 0.05)) * length(col) * 0.6, 0.35);
	}
	if (edge_mode == 1) {
		C = mix(C, edge_col * length(col) * 0.577, smoothstep(0.1, 0.6, fres));
	} else if (edge_mode == 2) {
		float eh = fract(dot(nl, vec3(0.5, 0.3, 0.7)) * 1.5 + fres * 0.8);
		C = mix(C, rainbow(eh) * length(col) * 0.7, smoothstep(0.15, 0.7, fres));
	}
	float total = I * pat * (0.75 + 1.1 * fres);

	// ---- dev only (Neon's mid option): a thin edge on the live sides while hovered or selected
	if (rest_edge > 0.001) {
		float s = 0.0;
		for (int q = 0; q < 4; q++) {
			s = max(s, rest_sides[q] * smoothstep(0.35, 0.8, dot(un, route_dirs[q])));
		}
		// a soft grazing band at least a couple of pixels wide, so it reads as one clean line at camera 170 (Neon r1)
		float g = 1.0 - ndv;
		float gpx = fwidth(g) * 2.0;
		float rim = smoothstep(0.74 - gpx, 0.95, g);
		total += s * rim * rest_edge * 0.35;
	}

	// ---- the clean collapse (R340, R358): it gives way at the killing blow, one band closes from the far side into the
	// breach in brk_close seconds, and the field is gone behind it. Each faction breaks its own way inside that band.
	float hot = 0.0;
	float ba = scene_t - brk_t;
	bool breaking = ba > 0.0 && ba < brk_win;
	if (breaking) {
		float facing = dot(un, snorm(brk_dir));
		float dist = (1.0 - facing) * 0.5;            // 0 at the breach, 1 on the far side
		float life = 1.0 - ba / brk_win;
		float calm = mix(1.0, 0.3, fx_calm);
		float gw = style == 3 ? 1.0 : 0.0;
		float bp = 1.0 - clamp((ba - 0.08) / max(brk_close - 0.08, 0.05), 0.0, 1.0);
		float env = smoothstep(0.06, 0.18, ba) * step(0.001, bp) * mix(1.0, 0.6, fx_calm);
		float bw = 0.028 + 0.022 * bp;
		// the breach line in hull space: how far a point sits across the hull from it (in tenths of the radius), and
		// whether it is on the breach side. The flare and the closing knot use it, never the ellipsoid dist, which
		// squeezes a long broadside to almost one value and paints it as a slab (Neon r1 and r2).
		vec3 kd = snorm(rad * snorm(brk_dir));
		float ka = dot(lp, kd);
		float kr = length(lp - kd * ka) / (0.1 * maxR);
		// the flare where it gave way: a local burst at the breach, broken up by the field's own pattern
		float add2 = 0.0;   // light that keeps its strength face-on (glass ridges and glints), see the end of the break
		float add = ka > 0.0 ? exp(-ba * 9.0) * exp(-kr * kr / 3.0) * 1.5 * calm * (0.45 + 0.55 * pat) * (0.4 + 0.6 * fres) : 0.0;
		float alive = 1.0 - smoothstep(bp - bw * 0.85, bp + bw * 0.85, dist);
		float bd = (dist - bp) / bw;
		float band = exp(-bd * bd) * 2.0 * env;
		float rim_tear = exp(-bd * bd * 4.5) * 1.1 * env;
		// how long ago the band passed this point (<0: not yet)
		float passed = (dist - bp);
		if (style == 1) {
			// Meridian: the hex lattice lights ahead of the band, then each whole cell fills bright for an instant and pops
			vec3 cc = hx.yzw;
			float cdist = (1.0 - dot(snorm(cc / rad), snorm(brk_dir))) * 0.5;
			float jit = (h21(cc.xy * 0.37 + cc.z * 0.11) - 0.5) * 0.05;
			float cp = cdist - bp + jit;
			float edge = smoothstep(0.08, 0.0, hx.x);
			float ahead = edge * exp(-max(-cp, 0.0) / 0.12) * step(cp, 0.0) * 1.6 * env;
			float pop = exp(-cp * cp / 0.0009) * 2.2 * calm * env;
			alive = step(cp, 0.0);
			add += ahead + pop * (0.6 + 0.4 * edge) + rim_tear * 0.3;
			hot += pop * 0.35;
		} else if (style == 3) {
			// Glasswrights: a prism cascade, built from glass facets: each facet takes the band at its own moment (so the
			// band breaks into plates, not a smooth sleeve), its ridges catch bright, its face stays mostly clear, and it
			// carries the hue of the part of the band it sits in. Kept well under white per layer (Neon r1, r2).
			vec3 fc;
			vec2 fv = vor3(lp * 0.42 + vec3(3.1, 7.7, 1.9), fc);
			float fr = h21(fc.xy * 0.71 + fc.z * 0.13);
			float fd = dist + (fr - 0.5) * bw * 2.2;
			float o = bw * 1.2;
			float dr = (fd - bp + o) / bw;
			float dg = (fd - bp) / bw;
			float db = (fd - bp - o) / bw;
			float br = exp(-dr * dr);
			float bg = exp(-dg * dg);
			float bb = exp(-db * db);
			// at least about 2 px wide, and never wider than a quarter cell: on a grazing bow spire at the close camera
			// fwidth grows until the ridge filled the whole spire cap and it bloomed to a white bulb (Neon r5)
			float ridge = smoothstep(clamp(wpx * 0.42 * 2.2, 0.14, 0.25), 0.0, fv.x);
			float face = 0.15 + 0.35 * fr;
			// one facet in five flashes whole as it sheds (a bevel catching the light), the rest along their ridges
			float glint = smoothstep(0.0, 0.02, passed) * exp(-max(passed - fv.y * 0.06, 0.0) / 0.05)
				* max(ridge, step(0.8, fr) * 0.4) * 0.7 * calm;
			float hs = br + bg + bb;
			vec3 hue = vec3(1.0, 0.16, 0.22) * br + vec3(0.18, 1.0, 0.42) * bg + vec3(0.22, 0.38, 1.0) * bb;
			vec3 gc = rainbow(fr);
			// the faces stay faint and grazing-lit; the ridges and glints keep most of their light face-on, so the cascade
			// still reads at the battle camera and over a pale hull (Neon r3)
			add += hs * face * env;
			// the band fades with life as it sweeps; glass holds its weight to the close so the late sweep over a pale
			// pod still reads at the battle camera (Neon r4)
			// It only ramps in over the second half of the sweep, so the bright early sweep keeps r4's crisp facets (Neon r5).
			float hold = mix(0.65, 1.0 / max(life, 0.45), smoothstep(0.65, 0.30, bp));
			add2 += (hs * 2.5 * ridge + glint * 1.6) * env * hold;
			// a soft ceiling on the glass light: faint ridges and glints pass unchanged (they carry the read at the battle
			// camera), the peaks bend toward GLASS_CEIL so overlapping hue bands never stack past white and bloom (Neon r5)
			add2 = add2 <= GLASS_KNEE ? add2 : GLASS_KNEE + (GLASS_CEIL - GLASS_KNEE) * (1.0 - exp(-(add2 - GLASS_KNEE) / (GLASS_CEIL - GLASS_KNEE)));
			// where the three hue bands overlap their sum turns grey-white; push it back toward its hue so the facets
			// stay coloured glass, not a white headlight
			vec3 hn = hue / max(hs, 1e-3);
			hn = max(mix(vec3(dot(hn, vec3(0.333))), hn, GLASS_SAT), vec3(0.0));
			C = mix(C, (hn * hs + gc * glint) / max(hs + glint, 1e-3) * length(col) * 0.8,
				clamp(hs + glint, 0.0, 1.0) * (1.0 - 0.6 * fx_calm));
			alive = 1.0 - smoothstep(bp - bw, bp + bw * 0.5, dist);
		} else if (style == 0) {
			// Sunward: the gold veil cracks into sheets; cracks run white-gold just ahead of the band, each sheet flares as
			// the band frees it, then is gone
			vec3 sc;
			vec2 cv = vor3(lp * 0.32 + vec3(7.1, 3.3, 1.9), sc);
			float crack = smoothstep(0.07, 0.0, cv.x) * exp(-max(-passed, 0.0) / 0.1) * step(passed, 0.02) * 1.8 * env;
			float sheet = smoothstep(-0.01, 0.0, passed - cv.y * 0.03) * exp(-max(passed - cv.y * 0.03, 0.0) / 0.04) * 0.9 * calm * env;
			add += crack + sheet * pat + band * 0.6 + rim_tear * 0.5;
			hot += crack * 0.4;
		} else {
			// Hullbreakers: the field sputters out in patches. Each patch dies at its own moment, stutters as it goes (slow
			// breathing under reduce flashing) and is dark once dead; only patches still holding show their seams (Neon r3:
			// the seams stayed lit behind the band and after the close)
			vec3 pc;
			vec2 pv = vor3(lp * 0.4 + vec3(2.3, 5.1, 0.7), pc);
			float stut = mix(mix(0.05, 1.0, step(0.45, h21(vec2(pv.y * 31.0, floor(scene_t * 4.5))))), 0.8, fx_calm);
			float pdie = passed + pv.y * 0.07;
			alive = 1.0 - smoothstep(-0.02, 0.02, pdie);
			float holding = step(pdie, 0.02);
			float pd = pdie / bw;
			float pband = exp(-pd * pd) * 2.0 * env;
			float seam = smoothstep(0.06, 0.0, pv.x) * exp(-max(-pdie, 0.0) / 0.06) * holding * 0.9 * env;
			add += (pband * 0.8 + seam + exp(-pd * pd * 4.5) * 0.66 * env) * stut;
		}
		// the knot where the field closes into the breach: measured across the hull from the breach line, so a long
		// broadside never turns into a slab, and gone a few tenths of a second after the close (Neon r1)
		float kt = ba - brk_close;
		add += kt > 0.0 && ka > 0.0 ? exp(-kr * kr) * exp(-kt * 14.0) * 2.0 * calm : 0.0;
		// what is left glows faintly only next to the band, never as a whole-cage fill
		add += alive * exp(-max(bp - dist, 0.0) / 0.1) * mix(0.3, 0.1, gw) * pat * env;
		// and the whole break ends clean shortly after the close; glass keeps its light at the grazing edges, not on
		// the faces turned to the camera
		float endf = 1.0 - smoothstep(brk_close + 0.1, brk_close + 0.35, ba);
		total = total * alive + (add * mix(0.6 + 0.4 * fres, 0.25 + 0.75 * fres, gw) + add2 * (0.55 + 0.45 * fres)) * life * endf;
		contact *= alive;
		hot += (band * 0.25 + rim_tear * 0.3) * (1.0 - gw);
	}

	float ion = 0.0;
	float ia = scene_t - ion_arc.x;
	if (!breaking && ia >= 0.0 && ia < 0.45) {
		vec2 axis = vec2(cos(ion_arc.y), sin(ion_arc.y));
		float along = dot(un.xz, vec2(-axis.y, axis.x));
		float jag = vnoise(vec2(along * 21.0, ion_arc.x + floor(ia * mix(8.0, 0.0, fx_calm))));
		float line = un.y - (0.48 + along * 0.20 + (jag - 0.5) * 0.20);
		float width = max(fwidth(line), 0.018);
		ion = (1.0 - smoothstep(0.0, width * 1.5, abs(line))) * smoothstep(0.50, 0.76, dot(un.xz, axis));
		ion *= smoothstep(0.0, 0.07, ia) * (1.0 - smoothstep(0.23, 0.45, ia)) * 0.85;
	}
	if (total + contact + ion < 0.002) { discard; }
	C = mix(C, vec3(length(col)) * 0.62, clamp(hot, 0.0, 0.75));
	ALBEDO = clamp((C * total + contact_col * contact + vec3(0.52, 0.73, 1.0) * ion) * fx_gain, 0.0, 512.0);
}
"""
