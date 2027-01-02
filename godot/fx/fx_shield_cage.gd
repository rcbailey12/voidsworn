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
##     edge and the refraction pass. Shape, timing and colours stay the same.
##
## Issue 4149: the cage draws from baked distance fields (tools/blender/vfx/bake_shields.py --kinds phase2d), so its cell
## lines stay one clean pixel edge at every camera. A hit sends one continuous wave out cell by cell, with a faint glow
## over the struck half only; REFRACT bends what is behind that wave for the heaviest hits and is hidden otherwise.

const SH := preload("res://fx/fx_shaders.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const PATH_SUNWARD := "res://fx/atlases/shields/shield_sunward_surface.png"
const PATH_MERIDIAN := "res://fx/atlases/shields/shield_meridian_surface.png"
const PATH_HULLBREAKER := "res://fx/atlases/shields/shield_hullbreaker_surface.png"
const PATH_GLASSWRIGHT := "res://fx/atlases/shields/shield_glasswright_surface.png"
const PATH_RIPPLE := "res://fx/atlases/shields/shield_ripple_atlas.png"
const PATH_EVENTS := "res://fx/atlases/shields/shield_events_atlas.png"
# The heat channel (b) of the retired ripple quad's bake, drawn on the cage itself as the contact splash.
const PATH_HEAT := "res://fx/atlases/combat/shield_impact_ripple/shield_impact_ripple_thickness.png"

# Issue 4149: one field, detail and wave map per shielded faction, in shield_style order.
const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights"]
const MAPS := ["field", "detail", "wave"]
const FIELD_RANGE := [0.135, 0.072, 0.165, 0.125]   # tiles at field.r = 1 (pack_shields.py PHASE2D_RANGE)
const S_FREQ := [0.080, 0.0962, 0.100, 0.095]       # tiles per hull unit: the cell size at the battle camera
const QUANT := [0.15, 0.65, 0.50, 0.35]             # how far a wave steps cell by cell instead of sliding
const CELL_TILE := [0.250, 0.1429, 0.250, 0.2236]   # mean cell width in tiles
const LINE_W := [0.060, 0.052, 0.075, 0.048]        # half width of a cell line, hull units
const FRONT_SHARE := 0.92                           # how much of its spread a wave crosses in its life
const CREST_V := 0.72                               # where the crest sits across the baked wave strip
const BAND_SHARE := 0.50                            # the strip's depth as a share of the spread
const SPLASH_T := 0.30                              # seconds the contact splash lasts
const SPLASH_SHARE := 0.35                          # its radius as a share of the spread
const HEMI_GAIN := 0.11                             # the struck half's faint glow
const CONTACT_GAIN := 0.95                          # the contact splash's heat (3.0, the old sprite's, burns to a white disc)

# Issue 4352 (Pilot C): a hit's wave in two tones, [its crest, the wake it leaves, how far the crest stands out of its own
# wash (1 is the bake)]. Eclipse and the Chorus carry no shield today (faction_looks.json); their rows wait for one.
const RING_TONES := {
	"sunward": [Color(1.0, 0.72, 0.30), Color(1.0, 0.42, 0.10), 1.25],
	"meridian": [Color(0.62, 0.92, 1.0), Color(0.20, 0.55, 0.95), 1.70],
	"hullbreakers": [Color(1.0, 0.46, 0.14), Color(0.85, 0.14, 0.06), 1.10],
	"glasswrights": [Color(0.40, 0.95, 0.84), Color(1.0, 0.80, 0.42), 1.45],
	"eclipse": [Color(0.86, 0.34, 1.0), Color(0.42, 0.10, 0.80), 1.55],
	"chorus": [Color(0.52, 1.0, 0.40), Color(0.12, 0.70, 0.34), 1.15],
}

# The refraction pass: which hits bend the view, for how long, and on how many ships at once.
const REFRACT_PRIORITY := -20
const REFRACT_MIN := 1.3 - 1e-4   # a hair under: a hit's strength is kept in 32 bits, where 1.3 reads back as 1.29999995
const REFRACT_T := 0.55
const REFRACT_SHIPS := 4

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


static func _tex(fx, path: String) -> Texture2D:
	var cache = fx.get("_shield_textures") if fx != null else null
	if cache is Dictionary and (cache as Dictionary).has(path):
		return cache[path] as Texture2D
	var t := load(path) as Texture2D
	if cache is Dictionary:
		cache[path] = t
	return t


# A faction's maps come from the session atlas stock, so the battle load streams them in and a later battle reuses them.
static func map_path(style: int, map: String) -> String:
	return "res://fx/atlases/shields/shield_%s_%s.png" % [FACTIONS[style if style >= 0 and style < 4 else 0], map]


static func _map(style: int, map: String) -> Texture2D:
	return ATLAS_STOCK.fetch(map_path(style, map), FACTIONS[style if style >= 0 and style < 4 else 0])


# {path: bucket} for the battle load's threaded prefetch: only the factions on the board, or all four when unscoped.
static func warm_paths_for(factions: Array = [], scoped := false) -> Dictionary:
	var out := {}
	if not on():
		return out
	for i in FACTIONS.size():
		if not scoped or factions.has(FACTIONS[i]):
			out[PATH_HEAT] = ATLAS_STOCK.COMMON_BUCKET
			for map in MAPS:
				out[map_path(i, map)] = FACTIONS[i]
	return out


# Where a wave's crest is `age` seconds after the hit (hull units): the same curve the shader draws.
static func wave_front(age: float, life: float, spread: float) -> float:
	return sqrt(clampf(age / maxf(life, 0.001), 0.0, 1.0)) * spread * FRONT_SHARE


static func surface_texture(style: int, fx = null) -> Texture2D:
	match style:
		1: return _tex(fx, PATH_MERIDIAN)
		2: return _tex(fx, PATH_HULLBREAKER)
		3: return _tex(fx, PATH_GLASSWRIGHT)
		_: return _tex(fx, PATH_SUNWARD)


# A style below zero binds no faction maps: the warm-up wants the pipeline even when no shielded faction is on the board.
static func material(fx, style := 0) -> ShaderMaterial:
	var low := low_quality(fx)
	var mat: ShaderMaterial = fx.mat(SHADER, 2, "#define CAGE_LOW\n" if low else "", "mat shield cage" + (" low" if low else ""))
	if style < 0:
		return mat
	for map in MAPS:
		mat.set_shader_parameter("shield_" + map, _map(style, map))
	mat.set_shader_parameter("shield_heat", ATLAS_STOCK.fetch(PATH_HEAT))
	mat.set_shader_parameter("shield_events", _tex(fx, PATH_EVENTS))
	if fx != null and fx.get("visual_pilot_c") == true:
		ring_tone(mat, FACTIONS[style if style < 4 else 0])
	return mat


# Both tones go in at unit length: the shader gives them the brightness of the shield's own colour.
static func ring_tone(mat: ShaderMaterial, faction: String) -> void:
	var row: Array = RING_TONES[faction]
	var crest: Color = row[0]
	var wake: Color = row[1]
	mat.set_shader_parameter("punch", 1.0)
	mat.set_shader_parameter("ring_crest", Vector3(crest.r, crest.g, crest.b).normalized())
	mat.set_shader_parameter("ring_wake", Vector3(wake.r, wake.g, wake.b).normalized())
	mat.set_shader_parameter("ring_power", row[2])


# The refraction pass needs the screen and depth copies, so only the top setting on the real renderer gets one.
static func refract_on(fx) -> bool:
	return fx != null and on() and str(fx.get("quality")) == "max" and not low_quality(fx) and not bool(fx.get("reduce_motion"))


static func refract_material(fx, style := 0) -> ShaderMaterial:
	var mat: ShaderMaterial = fx.mat(REFRACT, REFRACT_PRIORITY, "", "mat shield refract")
	for map in (["field", "wave"] if style >= 0 else []):
		mat.set_shader_parameter("shield_" + map, _map(style, map))
	return mat


static func fitted_material(fx, style := 0) -> ShaderMaterial:
	var mat: ShaderMaterial = fx.mat(SH.SHIELD, 2)
	mat.set_shader_parameter("shield_surface", surface_texture(style, fx))
	mat.set_shader_parameter("shield_ripple", _tex(fx, PATH_RIPPLE))
	mat.set_shader_parameter("shield_events", _tex(fx, PATH_EVENTS))
	return mat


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

# Issue 4149: what the cage and its refraction pass must agree on (the hit slots, the cells, the travelling wave), so the
# bent light always sits under the drawn wave. Use const vec4 (not global const float[4] arrays) so Godot 4.7.2's
# ShaderLanguage does not leave 5 unclaimed StringNames at exit (issue 5387).
const WAVE_LIB := ("const vec4 FIELD_RANGE = vec4(%.4f, %.4f, %.4f, %.4f);\n" % FIELD_RANGE) \
	+ ("const vec4 S_FREQ = vec4(%.4f, %.4f, %.4f, %.4f);\n" % S_FREQ) \
	+ ("const vec4 QUANT = vec4(%.4f, %.4f, %.4f, %.4f);\n" % QUANT) \
	+ ("const vec4 CELL_TILE = vec4(%.4f, %.4f, %.4f, %.4f);\n" % CELL_TILE) \
	+ ("const vec4 LINE_W = vec4(%.4f, %.4f, %.4f, %.4f);\n" % LINE_W) \
	+ ("const float FRONT_SHARE = %.3f;\nconst float CREST_V = %.3f;\nconst float BAND_SHARE = %.3f;\n" % [FRONT_SHARE, CREST_V, BAND_SHARE]) + """
uniform sampler2D shield_field : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D shield_wave : filter_linear_mipmap, repeat_enable;
uniform vec3 rad = vec3(1.0);
uniform bool fitted_shape = false;
uniform int style = 0;
uniform vec4 hits[6];
uniform vec4 hitw[6];
// issue 3061: how much shield was left when each hit struck (1 full, 0 empty): the ripple tightens and runs hotter
uniform float hitk[6];
varying vec3 vP;
varying vec3 vL;
varying vec3 vNL;
// Triplanar planes: x takes yz, y takes zx, z takes xy. plane_up puts a plane vector back into the hull frame.
vec2 plane(int a, vec3 v) { return a == 0 ? v.yz : (a == 1 ? v.zx : v.xy); }
vec3 plane_up(int a, vec2 v) { return a == 0 ? vec3(0.0, v.x, v.y) : (a == 1 ? vec3(v.y, 0.0, v.x) : vec3(v.x, v.y, 0.0)); }
vec2 plane_uv(int a, vec3 p) {
	return plane(a, p) * S_FREQ[style] + (a == 0 ? vec2(0.0) : (a == 1 ? vec2(0.31, 0.17) : vec2(0.53, 0.29)));
}
// Plane weights with the faint planes cut to exactly zero, so they cost no fetch and leave without a step.
vec3 plane_w(vec3 n) {
	vec3 w = pow(abs(n), vec3(10.0));
	w = max(w / max(w.x + w.y + w.z, 1e-5) - 0.02, 0.0);
	return w / max(w.x + w.y + w.z, 1e-5);
}
// A cell's ID (x) and the way to its centre (yz, in tiles), the same from every pixel of the cell. Read straight off the
// full-size bake: a filter or a mip would average neighbours into an ID and a centre that belong to no cell. The stored way
// is 8 bits, a texel out either side, which would let a cell go in stripes; but the texels round a centre all point at it,
// so one more step and a last look end on the same texel corner from anywhere in the cell.
vec3 cell_at(vec2 uv) {
	ivec2 size = textureSize(shield_field, 0);
	vec2 at = fract(uv) * vec2(size);
	ivec2 px = min(ivec2(at), size - ivec2(1));
	vec4 f = texelFetch(shield_field, px, 0);
	px += ivec2(round((f.ba - 0.5) * 0.5 * vec2(size)));
	f = texelFetch(shield_field, (px + size) % size, 0);
	px += ivec2(step(vec2(0.5), f.ba)) * 2 - ivec2(1);
	f = texelFetch(shield_field, (px + size) % size, 0);
	return vec3(f.g, (vec2(px) + step(vec2(0.5), f.ba) - at) / vec2(size));
}
// How far cells are drawn one by one: all the way at 8 pixels across, not at all at 4. fp is one real pixel on the surface.
float cell_lod(float fp) { return smoothstep(4.0, 8.0, CELL_TILE[style] / (S_FREQ[style] * fp)); }
// The wave a hit sends out. d: this pixel's distance from the contact; dq: the same, stepped towards its cell's centre.
// px, py: the hull position's screen derivatives, so the cell step never reaches the mip choice. Returns the strip
// (crest, slope as 0.5 + 0.5 s, filaments, wash); outside the strip there is nothing. Two fetches along the tangents
// share the turn around the contact, so there is no angle to wrap and no seam.
vec4 read_wave(vec3 rel, float d, float dq, float front, float band, vec3 t1, vec3 t2, vec3 px, vec3 py) {
	float v = (dq - front) / band + CREST_V;
	if (v <= 0.0 || v >= 1.0) { return vec4(0.0, 0.5, 0.0, 0.0); }
	vec3 rd = rel / max(d, 1e-4);
	float slide = (1.0 - QUANT[style]) / band;
	vec2 gv = vec2(dot(rd, px), dot(rd, py)) * slide;
	vec2 tang = vec2(dot(rel, t1), dot(rel, t2));
	vec2 w = tang * tang / max(dot(tang, tang), 1e-8);
	float ul = 0.5 / band;
	vec4 a = textureGrad(shield_wave, vec2(tang.y * ul, v), vec2(dot(px, t2) * ul, gv.x), vec2(dot(py, t2) * ul, gv.y));
	vec4 b = textureGrad(shield_wave, vec2(tang.x * ul + 0.37, v), vec2(dot(px, t1) * ul, gv.x), vec2(dot(py, t1) * ul, gv.y));
	return a * w.x + b * w.y;
}
"""


# One cage per shielded ship. Clear at rest: nothing draws until a hit, a break, an ion arc or a regen plays (the mesh is
# hidden then too). Up to 6 hits at once, each lighting only the struck side; the cells live in triplanar space in the
# hull frame, so nothing pinches at the bow or stern.
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + SH.COMMON + ("const float GLASS_KNEE = %.3f;\nconst float GLASS_CEIL = %.3f;\nconst float GLASS_SAT = %.3f;\n" % [GLASS_KNEE, GLASS_CEIL, GLASS_SAT]) \
	+ ("const float SPLASH_T = %.3f;\nconst float SPLASH_SHARE = %.3f;\nconst float HEMI_GAIN = %.3f;\nconst float CONTACT_GAIN = %.3f;\n" % [SPLASH_T, SPLASH_SHARE, HEMI_GAIN, CONTACT_GAIN]) + """
#ifndef CAGE_LOW
uniform sampler2D cage_depth : hint_depth_texture, filter_nearest;
#endif
// Issues 3323 and 4149 (RULEBOOK 6.9a): Blender Cycles baked maps only (no code-drawn cells, ripples or lines)
""" + WAVE_LIB + """
uniform sampler2D shield_detail : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D shield_heat : filter_linear, repeat_disable;
uniform sampler2D shield_events : filter_linear, repeat_disable;
uniform vec3 col = vec3(1.0);
uniform vec3 contact_col = vec3(1.0);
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
uniform vec3 route_dirs[4];
// Neon's mid option (dev only): the live sides' thin edge while hovered or selected; 0 in the game
uniform vec4 rest_sides = vec4(0.0);
uniform float rest_edge = 0.0;
// Issue 4352: hits punch by their weapon's tier, in two tones of the faction's colour (RING_TONES). 0: the older look
uniform float punch = 0.0;
uniform vec3 ring_crest = vec3(0.577);
uniform vec3 ring_wake = vec3(0.577);
uniform float ring_power = 1.0;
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
vec4 flip4(sampler2D atlas, vec2 uv, float u) {
	float f = clamp(u, 0.0, 0.999) * 15.0;
	float f0 = floor(f);
	float f1 = min(f0 + 1.0, 15.0);
	vec2 c0 = vec2(mod(f0, 4.0), floor(f0 * 0.25));
	vec2 c1 = vec2(mod(f1, 4.0), floor(f1 * 0.25));
	vec2 suv = clamp(uv, vec2(0.01), vec2(0.99));
	return mix(texture(atlas, (c0 + suv) * 0.25), texture(atlas, (c1 + suv) * 0.25), fract(f));
}
vec3 rainbow(float h) {
	return clamp(abs(fract(h + vec3(0.0, 0.333, 0.667)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}
struct Cell {
	float line;     // coverage of the cell's edge line, already as sharp as a pixel allows
	float halo;     // the soft light beside that line
	float fill;     // baked panel fill
	float fine;     // baked filigree, welds or glints
	float id;       // one value per cell; every cell's is 0.5 where cells are too small to draw
	float key;      // the same value, never faded: for what hashes it or cuts at a step, with lod on the result
	float lod;      // 1 where cells are drawn one by one, 0 where they are too small to
	vec3 centre;    // the cell's centre on the cage, hull units
	vec3 lean;      // the relief's tilt away from the cage normal, hull frame
};
// Every plane turns its own distance into coverage first and only the coverage blends: distances from two planes never
// mix, so no false line runs where they meet. The ID and centre come from the strongest plane alone, unfiltered.
Cell read_cells(vec3 lp, vec3 n, vec3 px, vec3 py, float fp) {
	Cell c = Cell(0.0, 0.0, 0.0, 0.0, 0.5, 0.5, cell_lod(fp), lp, vec3(0.0));
	vec3 w = plane_w(n);
	float sf = S_FREQ[style];
	float range = FIELD_RANGE[style] / sf;
	float hw = LINE_W[style];
	// a line narrower than the screen can hold is drawn a pixel wide and paid for in brightness
	float hp = max(hw, 0.6 * fp);
	float keep = hw / hp;
	float best = 0.0;
	for (int a = 0; a < 3; a++) {
		float wa = w[a];
		if (wa <= 0.0) { continue; }
		vec2 uv = plane_uv(a, lp);
		vec2 gx = plane(a, px) * sf;
		vec2 gy = plane(a, py) * sf;
		vec4 f = textureGrad(shield_field, uv, gx, gy);
		vec4 t = textureGrad(shield_detail, uv, gx, gy);
		float de = f.r * range;
		c.line += wa * (1.0 - smoothstep(hp - 0.7 * fp, hp + 0.7 * fp, de)) * keep;
		c.halo += wa * exp(-de / (hw * 3.5));
		c.fill += wa * t.r;
		c.fine += wa * t.g;
		c.lean += wa * plane_up(a, t.ba * 2.0 - 1.0);
		if (wa > best) {
			best = wa;
			vec3 own = cell_at(uv);
			c.key = own.x;
			c.centre = lp + plane_up(a, own.yz / sf);
		}
	}
	// Past the size a cell can be drawn at, the line becomes the share of the cell it covers, so nothing crawls.
	float cells = CELL_TILE[style] / sf;
	float open = 1.0 - 2.0 * hw / cells;
	c.line = mix(1.0 - open * open, c.line, c.lod);
	c.halo = mix(0.30, c.halo, c.lod);
	// and what each cell does on its own gives way to one even sheet
	c.id = mix(0.5, c.key, c.lod);
	c.centre = mix(lp, c.centre, c.lod);
	return c;
}
// The contact splash, off the old ripple picture's heat channel. That bake has Meridian's hexes in it, so it is read eight
// times, each turned, scaled and shifted a little: the round heat adds up and the hexes wash out, on every faction.
// Helper function avoids a global const vec2[8] array whose StringName leaks in Godot 4.7.2 ShaderLanguage (issue 5387).
vec2 heat_turn(int i) {
	if (i == 0) { return vec2(0.900, 0.000); }
	if (i == 1) { return vec2(0.479, 0.901); }
	if (i == 2) { return vec2(0.171, 1.077); }
	if (i == 3) { return vec2(-0.796, 0.537); }
	if (i == 4) { return vec2(-1.014, 0.272); }
	if (i == 5) { return vec2(-0.585, -0.723); }
	if (i == 6) { return vec2(0.401, -1.046); }
	return vec2(0.649, -0.747);
}
float heat_at(vec2 c, float u) {
	float sum = 0.0;
	for (int i = 0; i < 8; i++) {
		vec2 t = heat_turn(i);
		sum += flip4(shield_heat, vec2(c.x * t.x - c.y * t.y, c.x * t.y + c.y * t.x) * 0.5 + 0.5 + t * 0.028, u).b;
	}
	return sum * 0.125;
}
void fragment() {
	vec3 lp = vP;
	vec3 un = snorm(vL);
	vec3 nl = snorm(vNL);
	vec3 lpx = dFdx(lp);
	vec3 lpy = dFdy(lp);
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
	// The size of one real pixel here (not the 1080-line one), so lines are as fine as the screen allows at 1440p and 4K.
	float fp = frame_world(1.0, -VERTEX.z, PROJECTION_MATRIX, VIEWPORT_SIZE.y) / max(ndv, 0.25);
	Cell cell = read_cells(lp, nl, lpx, lpy, fp);

	// ---- hits: only the struck side lights. One continuous wave per hit, stepped cell by cell as far as the faction asks
	float I = 0.0;
	float contact = 0.0;
	float strain = 0.0;
	float lit = 0.0;
	float weak_most = 0.0;
	float hemi = 0.0;
	float splash_hot = 0.0;
	float live = punch * (1.0 - fx_calm);
	float crest = 0.0;
	float pinch = 0.0;
	for (int i = 0; i < 6; i++) {
		vec4 h = hits[i];
		float age = scene_t - h.w;
		float life = max(hitw[i].y, 1e-3);
		if (age < 0.0 || age > life) { continue; }
		vec3 hn = snorm(h.xyz / rad);
		float face = dot(un, hn);
		if (face <= 0.0) { continue; }   // the far half of the cage stays at exactly nothing
		float f = age / life;
		float S = hitw[i].x;
		float s_cap = min(S, 1.8);
		float weak = 1.0 - clamp(hitk[i], 0.0, 1.0);
		float fade = (1.0 - f) * (1.0 - f) * smoothstep(0.0, 0.025, age);
		// the strongest hit's glow only: six hits on one face are as bright as the biggest of them
		hemi = max(hemi, smoothstep(0.0, 0.85, face) * fade * s_cap / 1.8);
		// the struck side: the half of the cage facing the contact, nothing past its edge
		float side = smoothstep(0.0, 0.3, face);
		float spread = clamp(hitw[i].z * mix(1.0, 0.55, weak), wpx * 12.0, maxR * 0.6);
		vec3 rel = lp - h.xyz;
		float d = length(rel);
		float m = side * (1.0 - smoothstep(spread * 0.5, spread, d));
		if (m <= 0.0) { continue; }
		float heat = mix(1.0, 1.8, weak);
		vec3 t1 = snorm(cross(abs(hn.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), hn));
		vec3 t2 = cross(hn, t1);
		float front = sqrt(f) * spread * FRONT_SHARE;
		float band = max(spread * BAND_SHARE, wpx * 9.0);
		float dq = mix(d, length(cell.centre - h.xyz), QUANT[style]);
		vec4 wv = read_wave(rel, d, dq, front, band, t1, t2, lpx, lpy);
		// relief that faces the incoming wave catches it first
		float face_in = clamp(1.0 - 1.5 * dot(cell.lean, rel / max(d, 1e-3)), 0.25, 2.2);
		float ring = wv.r * (1.0 + 0.5 * (wv.g * 2.0 - 1.0)) * face_in + wv.b * 0.55;
		float tier = 0.0;
		if (live > 0.0) {
			// The tier is read off the hit: flak and light guns 0, a heavy battery about half, and a lance or a torpedo
			// (stronger, and longer) all of it.
			tier = 0.55 * smoothstep(0.80, 1.45, S) + 0.45 * smoothstep(1.70, 1.79, S) * smoothstep(0.68, 0.80, life);
			ring *= mix(1.0, spow(clamp(ring, 0.0, 1.0), ring_power - 1.0) * mix(0.90, 1.60, tier), live);
			crest = max(crest, wv.r * m * fade);
		}
		I += (ring * 1.3 + wv.a * 0.30) * m * fade * s_cap * heat;
		if (age < SPLASH_T) {
			float cscale = max(spread * SPLASH_SHARE, wpx * 7.0);
			vec2 tang = vec2(dot(rel, t1), dot(rel, t2));
			vec2 cuv = tang * (d / max(length(tang), 1e-4)) / cscale;
			if (dot(cuv, cuv) < 1.0) {
				// white at its heart, the faction's colour at its rim; the strongest splash only, as with the glow
				float core = 1.0 - smoothstep(0.0, 0.62, length(cuv));
				// the bake's first frames only (a solid hot spot spreading); it cools by fading, not by the bake's grainy burn-out
				float splash = heat_at(cuv, 0.30 * smoothstep(0.0, SPLASH_T * 0.5, age)) * (1.0 - smoothstep(0.06, SPLASH_T, age));
				contact = max(contact, splash * splash * (0.40 + 0.95 * core) * CONTACT_GAIN * s_cap * heat * side * mix(1.0, 0.25, fx_calm));
				splash_hot = max(splash_hot, splash * core);
				if (live > 0.0) {
					// a white pinch on the very point of the blow, wider and hotter by tier, gone in a seventh of a second
					float pin = 1.0 - smoothstep(0.0, mix(0.16, 0.34, tier), length(cuv));
					pinch = max(pinch, splash * pin * mix(0.25, 3.2, tier) * (1.0 - smoothstep(0.03, 0.15, age)) * side * live);
				}
			}
		}
		lit = max(lit, m * fade);
		weak_most = max(weak_most, weak * m);
		if (hitw[i].w > 0.5) {
			float beat = 0.3 + 0.7 * pow(0.5 + 0.5 * cos(age * 16.0), 2.0);   // 2.5 a second, under WCAG 2.3.1's three (issue 4283)
			strain = max(strain, m * fade * mix(beat, 0.55, fx_calm));
		}
	}
	// the depth edge: where the lit cage meets anything behind it, a thin bright line
	I += near_geo * lit * 1.6;
	I += strain * (0.25 + 2.0 * fres);
	I = I <= 2.0 ? I : 2.0 + 2.0 * (1.0 - exp(-(I - 2.0) * 0.5));   // focused fire crowds the cage, it never whites it out

	// regen: wide softly feathered Blender energy veil sweeps stern to bow (issue 3323 r2)
	float ra = scene_t - regen_t;
	if (ra > 0.0 && ra < 1.0) {
		float rx = ((vL.x * 0.5 + 0.5) - ra * 1.25 + 0.12) * 1.25 + 0.5;
		if (rx > 0.0 && rx < 1.0) {
			float ry = fract((lp.z + lp.y) * 0.05 + ra * 0.25);
			float rwave = flip4(shield_events, vec2(rx, ry), ra).b;
			float edge_feath = sin(rx * 3.14159265);
			float r_env = smoothstep(0.0, 0.14, ra) * (1.0 - smoothstep(0.68, 1.0, ra));
			I += rwave * edge_feath * r_env * 0.48;
		}
	}

	// ---- the faction's baked cells (they only ever multiply light that is already there)
	float pat = 1.0;
	if (style == 0) {
		pat = 0.26 + 0.60 * cell.fill + 0.95 * cell.line + 0.20 * cell.halo + 0.65 * cell.fine;
	} else if (style == 1) {
		pat = 0.14 + 0.40 * cell.fill + 1.55 * cell.line + 0.30 * cell.halo + 0.45 * cell.fine;
	} else if (style == 2) {
		float fl = mix(0.8, step(0.3, fract(cell.key * 7.3 + floor(scene_t * 6.0) * 0.37)), cell.lod * (1.0 - fx_calm));
		pat = mix(0.5, 1.0, fl) * (0.20 + 0.80 * cell.fill + 0.75 * cell.line + 0.20 * cell.halo + 0.60 * cell.fine);
	} else {
		pat = 0.22 + 0.70 * cell.fill + 0.95 * cell.line + 0.25 * cell.halo + 0.85 * cell.fine;
	}
	pat = mix(pat, 1.0, 0.25 * weak_most);
	contact *= 0.45 + 0.55 * min(pat, 1.5);   // the splash burns along the cells it landed on

	vec3 C = col;
	if (style == 3) {
		C = mix(col, rainbow(fract(ndv * 1.8 + dot(nl, vec3(0.3, 0.5, 0.2)) * 0.6 + cell.fill * 0.35 + scene_t * 0.05)) * length(col) * 0.75, 0.55);
	}
	if (edge_mode == 1) {
		C = mix(C, edge_col * length(col) * 0.577, smoothstep(0.1, 0.6, fres));
	} else if (edge_mode == 2) {
		float eh = fract(dot(nl, vec3(0.5, 0.3, 0.7)) * 1.5 + fres * 0.8);
		C = mix(C, rainbow(eh) * length(col) * 0.7, smoothstep(0.15, 0.7, fres));
	}
	if (live > 0.0) {
		vec3 tone = mix(ring_wake, ring_crest, smoothstep(0.10, 0.55, crest)) * length(col);
		C = mix(C, tone, live * (style == 3 ? 0.42 : 0.62) * smoothstep(0.01, 0.12, lit));
	}
	// The struck half's faint glow rides the same pattern, strongest at the silhouette, and never adds up across hits.
	float total = I * pat * (0.75 + 1.1 * fres) + hemi * HEMI_GAIN * pat * (0.35 + fres);

	// ---- dev only (Neon's mid option): a thin edge on the live sides while hovered or selected
	if (rest_edge > 0.001) {
		float s = 0.0;
		for (int q = 0; q < 4; q++) {
			s = max(s, rest_sides[q] * smoothstep(0.35, 0.8, dot(un, route_dirs[q])));
		}
		float g = 1.0 - ndv;
		float gpx = fwidth(g) * 2.0;
		float rim = smoothstep(0.74 - gpx, 0.95, g);
		total += s * rim * rest_edge * 0.35 * (0.65 + 0.35 * pat);
	}

	// ---- the clean collapse (R340, R358): closes from far side into the breach in brk_close seconds (1.225 s),
	// driven by each faction's Blender-baked fracture/lattice/facet atlas and Blender wave/knot flipbook.
	float hot = 0.0;
	float ba = scene_t - brk_t;
	bool breaking = ba > 0.0 && ba < brk_win;
	if (breaking) {
		float facing = dot(un, snorm(brk_dir));
		float dist = (1.0 - facing) * 0.5;
		// Whole cells let go at once: the same measure taken at the cell's centre, so it is one value per cell.
		float cdist = (1.0 - dot(snorm(cell.centre / rad), snorm(brk_dir))) * 0.5;
		float life = 1.0 - ba / brk_win;
		float calm = mix(1.0, 0.3, fx_calm);
		float gw = style == 3 ? 1.0 : 0.0;
		float bp = 1.0 - clamp((ba - 0.08) / max(brk_close - 0.08, 0.05), 0.0, 1.0);
		float env = smoothstep(0.06, 0.18, ba) * step(0.001, bp) * mix(1.0, 0.6, fx_calm);
		env *= 1.0 + 0.30 * live;
		float bw = 0.032 + 0.022 * bp;
		vec3 kd = snorm(rad * snorm(brk_dir));
		vec3 kt1 = snorm(cross(abs(kd.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), kd));
		vec3 kt2 = cross(kd, kt1);
		float ka = dot(lp, kd);
		vec3 kperp = lp - kd * ka;
		float kspan = max(0.28 * maxR, wpx * 10.0);
		vec2 kuv = vec2(dot(kperp, kt1), dot(kperp, kt2)) / kspan * 0.5 + 0.5;
		bool k_in = ka > 0.0 && kuv.x > 0.0 && kuv.x < 1.0 && kuv.y > 0.0 && kuv.y < 1.0;
		float open_burst = k_in && ba < 0.32 ? flip4(shield_events, kuv, clamp(ba / 0.32, 0.0, 1.0)).a : 0.0;
		float add2 = 0.0;
		float add = open_burst * 1.45 * calm * (0.45 + 0.55 * pat) * (0.4 + 0.6 * fres);
		if (live > 0.0) {
			// the shield gives way with a flare at the breach: white in the burst's own heart
			add *= 1.0 + 0.6 * live;
			hot += 0.55 * open_burst * live;
			pinch = max(pinch, 1.6 * open_burst * open_burst * (1.0 - smoothstep(0.04, 0.22, ba)) * live);
		}
		float seam = clamp(cell.line + 0.35 * cell.halo, 0.0, 1.0);
		float alive = 1.0 - smoothstep(bp - bw * 0.85, bp + bw * 0.85, cdist);
		float wx = (dist - bp) / (bw * 4.2) + 0.5;
		float wy = fract(dot(lp, vec3(0.05, 0.07, 0.06)) + ba * 0.35);
		float wave_s = (wx > 0.0 && wx < 1.0) ? flip4(shield_events, vec2(wx, wy), clamp(ba / max(brk_close, 0.1), 0.0, 1.0)).b : 0.0;
		float band = wave_s * 1.9 * env;
		float rim_tear = wave_s * (0.5 + 0.9 * seam) * 1.15 * env;
		float passed = cdist - bp;
		if (style == 1) {
			// Meridian: the lattice lights ahead of the wave, then each hex fills bright and pops as one piece
			float cp = passed + (cell.id - 0.5) * 0.08;
			float ahead = seam * exp(-max(-cp, 0.0) / 0.12) * step(cp, 0.0) * 1.85 * env;
			float pop = smoothstep(-0.04, 0.0, cp) * (1.0 - smoothstep(0.0, 0.05, cp)) * 2.2 * calm * env;
			alive = step(cp, 0.0);
			add += ahead + pop * (0.65 + 0.45 * seam) + rim_tear * 0.35;
			hot += pop * 0.32;
		} else if (style == 3) {
			// Glasswrights: the crystal's own ridges split the wave into three hues, facet by facet
			float fr = cell.id;
			float fd = cdist + (fr - 0.5) * bw * 2.2;
			float o = bw * 1.2;
			float dr = (fd - bp + o) / bw;
			float dg = (fd - bp) / bw;
			float db = (fd - bp - o) / bw;
			float br = exp(-dr * dr) * (0.55 + 0.45 * wave_s);
			float bg = exp(-dg * dg) * (0.55 + 0.45 * wave_s);
			float bb = exp(-db * db) * (0.55 + 0.45 * wave_s);
			float ridge = seam;
			float face = 0.15 + 0.35 * fr;
			float glint = smoothstep(0.0, 0.02, passed) * exp(-max(passed - fr * 0.06, 0.0) / 0.05)
				* max(max(ridge, cell.fine * 0.9), step(0.8, cell.key) * cell.lod * 0.4) * 0.75 * calm;
			float hs = br + bg + bb;
			vec3 hue = vec3(1.0, 0.16, 0.22) * br + vec3(0.18, 1.0, 0.42) * bg + vec3(0.22, 0.38, 1.0) * bb;
			vec3 gc = rainbow(fr);
			add += hs * face * env;
			float hold = mix(0.65, 1.0 / max(life, 0.45), 1.0 - smoothstep(0.30, 0.65, bp));
			add2 += (hs * 2.5 * ridge + glint * 1.6) * env * hold;
			add2 = add2 <= GLASS_KNEE ? add2 : GLASS_KNEE + (GLASS_CEIL - GLASS_KNEE) * (1.0 - exp(-(add2 - GLASS_KNEE) / (GLASS_CEIL - GLASS_KNEE)));
			vec3 hn = hue / max(hs, 1e-3);
			hn = max(mix(vec3(dot(hn, vec3(0.333))), hn, GLASS_SAT), vec3(0.0));
			C = mix(C, (hn * hs + gc * glint) / max(hs + glint, 1e-3) * length(col) * 1.05,
				clamp(hs + glint, 0.0, 1.0) * (1.0 - 0.6 * fx_calm));
			alive = 1.0 - smoothstep(bp - bw, bp + bw * 0.5, cdist);
		} else if (style == 0) {
			// Sunward: the plate seams run white-gold ahead of the wave, then each gilded plate flares and peels whole
			float crack = seam * exp(-max(-passed, 0.0) / 0.11) * step(passed, 0.02) * 1.9 * env;
			float peel = passed - cell.id * 0.04;
			float sheet = smoothstep(-0.01, 0.0, peel) * exp(-max(peel, 0.0) / 0.045) * 0.95 * calm * env;
			add += crack + sheet * pat + band * 0.6 + rim_tear * 0.5;
			hot += crack * 0.4;
		} else {
			// Hullbreakers: cobbled patches stutter and tear loose one at a time ahead of the closing wave
			float stut = mix(0.8, mix(0.08, 1.0, step(0.45, fract(cell.key * 11.7 + floor(scene_t * 4.5) * 0.43))), cell.lod * (1.0 - fx_calm));
			float pdie = passed + cell.id * 0.07;
			alive = 1.0 - smoothstep(-0.02, 0.02, pdie);
			float holding = step(pdie, 0.02);
			float pwx = (dist - bp + cell.id * 0.07) / (bw * 3.8) + 0.5;
			float pwave = (pwx > 0.0 && pwx < 1.0) ? flip4(shield_events, vec2(pwx, wy), clamp(ba / max(brk_close, 0.1), 0.0, 1.0)).b : 0.0;
			float plate_zone = smoothstep(-0.24, -0.01, pdie) * holding;
			float plate_fill = (0.55 + 0.55 * cell.fill) * (0.45 + 0.55 * mix(0.5, fract(cell.key * 3.7), cell.lod)) * plate_zone * 1.75 * env;
			float weld = seam * exp(-max(-pdie, 0.0) / 0.10) * holding * 1.65 * env;
			add += (plate_fill + pwave * 0.95 * env + weld + cell.fine * holding * 0.60 * env) * stut;
		}
		// Closing knot burst from Blender events atlas, finishing cleanly with the 1.225 s collapse
		float kt = ba - brk_close;
		float knot_burst = k_in && kt > 0.0 && kt < 0.22 ? flip4(shield_events, kuv, clamp(kt / 0.22, 0.0, 1.0)).a : 0.0;
		add += knot_burst * 1.6 * calm * (1.0 + 0.6 * live);
		hot += 0.5 * knot_burst * live;
		add += alive * exp(-max(bp - cdist, 0.0) / 0.1) * mix(0.3, 0.1, gw) * pat * env;
		float endf = 1.0 - smoothstep(brk_close + 0.05, brk_close + 0.24, ba);
		total = total * alive + (add * mix(0.6 + 0.4 * fres, 0.25 + 0.75 * fres, gw) + add2 * (0.55 + 0.45 * fres)) * life * endf;
		contact *= alive;
		pinch *= alive;
		hot += (band * 0.25 + rim_tear * 0.3) * (1.0 - gw);
	}

	// Ion-lock arc: fine contact-sized Blender lightning hugging the camera-facing flank (issue 3323 r3)
	float ion = 0.0;
	float ion_core = 0.0;
	float ia = scene_t - ion_arc.x;
	if (!breaking && ia >= 0.0 && ia < 0.45) {
		vec3 iax = snorm(vec3(cos(ion_arc.y), 0.42, sin(ion_arc.y)));
		vec3 anchor = iax * rad;
		vec3 t0 = snorm(cross(vec3(0.0, 1.0, 0.0), iax));
		vec3 u0 = cross(iax, t0);
		float tilt = (fract(ion_arc.x * 1.73 + ion_arc.y * 0.61) - 0.5) * 0.48;
		float ct = cos(tilt);
		float st = sin(tilt);
		vec3 t_side = t0 * ct + u0 * st;
		vec3 t_up = -t0 * st + u0 * ct;
		vec3 irel = lp - anchor;
		float idist = length(irel);
		float far_i = smoothstep(0.08, 0.32, wpx);
		float iscale = max(clamp(min(rad.x * 0.34, max(rad.y, rad.z) * 0.95), 1.8, 4.4), wpx * 13.0);
		float front = smoothstep(0.28, 0.65, dot(un, iax)) * smoothstep(0.15, 0.48, dot(nl, iax));
		vec2 tang = vec2(dot(irel, t_side), dot(irel, t_up));
		float tlen = length(tang);
		float rmask = 1.0 - smoothstep(iscale * 0.78, iscale * 1.02, tlen);
		if (front > 0.001 && rmask > 0.001) {
			float wrap = clamp(idist / max(tlen, 1e-4), 1.0, 1.28);
			vec2 iuv = (tang * wrap) / iscale * 0.5 + 0.5;
			if (iuv.x > 0.0 && iuv.x < 1.0 && iuv.y > 0.0 && iuv.y < 1.0) {
				float iu = clamp(ia / 0.45, 0.0, 0.999);
				float fi = floor(mix(iu, 0.25, fx_calm) * 16.0);
				vec2 icell = vec2(mod(fi, 4.0), floor(fi * 0.25));
				vec2 suv = clamp(iuv, vec2(0.01), vec2(0.99));
				vec4 iarc = texture(shield_events, (icell + suv) * 0.25);
				if (far_i > 0.05) {
					float e = min(wpx / max(2.0 * iscale, 1e-3) * 0.45, 0.018);
					vec2 d1 = clamp(iuv + vec2(e, 0.0), vec2(0.01), vec2(0.99));
					vec2 d2 = clamp(iuv - vec2(e, 0.0), vec2(0.01), vec2(0.99));
					vec2 d3 = clamp(iuv + vec2(0.0, e), vec2(0.01), vec2(0.99));
					vec2 d4 = clamp(iuv - vec2(0.0, e), vec2(0.01), vec2(0.99));
					vec4 s1 = texture(shield_events, (icell + d1) * 0.25);
					vec4 s2 = texture(shield_events, (icell + d2) * 0.25);
					vec4 s3 = texture(shield_events, (icell + d3) * 0.25);
					vec4 s4 = texture(shield_events, (icell + d4) * 0.25);
					float r_hi = max(iarc.r, max(max(s1.r, s2.r), max(s3.r, s4.r)));
					float g_avg = (iarc.g + s1.g + s2.g + s3.g + s4.g) * 0.2;
					iarc.r = mix(iarc.r, r_hi * 0.72, far_i);
					iarc.g = mix(iarc.g, max(iarc.g, g_avg * 1.15), far_i);
				}
				float i_env = front * rmask * smoothstep(0.0, 0.04, ia) * (1.0 - smoothstep(0.32, 0.45, ia));
				ion_core = iarc.r * mix(1.35, 1.95, far_i) * i_env;
				ion = iarc.g * mix(0.42, 0.85, far_i) * i_env;
			}
		}
	}
	if (total + contact + ion + ion_core + pinch < 0.002) { discard; }
	C = mix(C, vec3(length(col)) * 0.62, clamp(hot, 0.0, 0.75));
	vec3 splash_col = mix(C, contact_col, smoothstep(0.10, 0.75, splash_hot));
	vec3 shine = C * total + splash_col * contact + vec3(0.76, 0.92, 1.0) * ion_core + vec3(0.30, 0.62, 1.0) * ion;
	if (pinch > 0.0) { shine += mix(splash_col, vec3(1.0), 0.8) * pinch; }
	ALBEDO = clamp(shine * fx_gain, 0.0, 512.0);
}
"""

# Issue 4149 (part of 4125): the heaviest hits bend what is behind the cage, once, under the drawn wave. It is its own mesh
# on the cage's shape (never a next_pass, and the cage itself never reads the screen), because any visible reader makes
# the renderer copy the whole frame: fx_ship.gd shows it only while such a hit is crossing the cage, so it costs nothing
# the rest of the time. It adds the bent picture and takes the straight one away; drawn before every other transparent
# effect, so beams and flashes that come after stay where they are.
const REFRACT := ("""
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
""" + SH.COMMON + ("const float REFRACT_MIN = %.4f;\nconst float REFRACT_T = %.3f;\n" % [REFRACT_MIN, REFRACT_T]) + WAVE_LIB + """
uniform sampler2D scr : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D refract_depth : hint_depth_texture, filter_nearest;
void vertex() {
	vP = fitted_shape ? VERTEX : VERTEX * rad;
	vL = vP / rad;
	vNL = fitted_shape ? NORMAL : snorm(NORMAL / rad);
}
float view_z_at(vec2 uv, mat4 inv_p) {
	vec4 v = inv_p * vec4(uv * 2.0 - 1.0, texture(refract_depth, uv).r, 1.0);
	return v.z / v.w;
}
void fragment() {
	vec3 lp = vP;
	vec3 un = snorm(vL);
	vec3 lpx = dFdx(lp);
	vec3 lpy = dFdy(lp);
	float maxR = length(rad);
	float wpx = px_world(1.0, -VERTEX.z, PROJECTION_MATRIX);
	// the cell centre, as the cage reads it: the bend steps with the drawn wave
	vec3 w = plane_w(snorm(vNL));
	int top = w.x >= w.y && w.x >= w.z ? 0 : (w.y >= w.z ? 1 : 2);
	float fp = frame_world(1.0, -VERTEX.z, PROJECTION_MATRIX, VIEWPORT_SIZE.y) / max(abs(dot(normalize(NORMAL), VIEW)), 0.25);
	vec3 centre = lp + plane_up(top, cell_at(plane_uv(top, lp)).yz / S_FREQ[style]) * cell_lod(fp);
	vec3 push = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		vec4 h = hits[i];
		float age = scene_t - h.w;
		float life = max(hitw[i].y, 1e-3);
		if (hitw[i].x < REFRACT_MIN || age < 0.0 || age >= min(life, REFRACT_T)) { continue; }
		vec3 hn = snorm(h.xyz / rad);
		float side = smoothstep(0.0, 0.3, dot(un, hn));
		float spread = clamp(hitw[i].z * mix(1.0, 0.55, 1.0 - clamp(hitk[i], 0.0, 1.0)), wpx * 12.0, maxR * 0.6);
		vec3 rel = lp - h.xyz;
		float d = length(rel);
		float m = side * (1.0 - smoothstep(spread * 0.5, spread, d));
		if (m <= 0.0) { continue; }
		vec3 t1 = snorm(cross(abs(hn.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), hn));
		vec4 wv = read_wave(rel, d, mix(d, length(centre - h.xyz), QUANT[style]), sqrt(age / life) * spread * FRONT_SHARE,
			max(spread * BAND_SHARE, wpx * 9.0), t1, cross(hn, t1), lpx, lpy);
		float u = age / min(life, REFRACT_T);
		float env = smoothstep(0.0, 0.03, age) * (1.0 - u) * (1.0 - u);
		push += rel / max(d, 1e-3) * (wv.g * 2.0 - 1.0) * m * env * min(hitw[i].x, 2.4) * spread * 0.16;
	}
	if (dot(push, push) < 1e-8) { discard; }
	vec4 at = PROJECTION_MATRIX * vec4(VERTEX + (VIEW_MATRIX * MODEL_MATRIX * vec4(push, 0.0)).xyz, 1.0);
	if (at.w <= 1e-4) { discard; }   // a camera inside the cage: the bent point lies at or behind the lens
	vec2 off = at.xy / at.w * 0.5 + 0.5 - SCREEN_UV;
	float far = length(off);
	off *= min(1.0, 0.018 / max(far, 1e-6));
	vec2 uv = SCREEN_UV + off;
	// never pull something that stands in front of the shield, or the screen's edge, into the bend
	if (far < 1e-5 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) { discard; }
	if (view_z_at(uv, INV_PROJECTION_MATRIX) > VERTEX.z) { discard; }
	ALBEDO = textureLod(scr, uv, 0.0).rgb - textureLod(scr, SCREEN_UV, 0.0).rgb;
}
""")
