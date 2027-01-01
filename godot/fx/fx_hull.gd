extends RefCounted
const SHD := preload("res://fx/fx_shaders.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const FX_LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419
const RUPTURE := preload("res://fx/layers/rupture.gd")
const HT := preload("res://render/hull_table.gd")
const LOOK := preload("res://render/look.gd")   # issue 3020 r3: ao_floor_mask
const SURFACE := preload("res://render/look_hull_surface.gd")   # issue 4355
# Where effects sit on a hull, found from the hull's own triangles (in the ship root's frame: bow +X, up +Y, port +Z).
#
# The triangles go into a TriangleMesh (Godot's native BVH), so a ray against the real hull costs microseconds:
#   - visible surface samples: rays from outside at random toward the hull; each hit is a point anyone could see and
#     hit, with its outward normal and its section (eng aft third, mid, prow fore third);
#   - mounts: the outermost hull point on a side at four stations along the length (broadside guns), on the top
#     (turrets) and at the bow (lances, torpedo tubes);
#   - nozzles: the stern face, clustered into 1 to 3 engine bells;
#   - impact points: a ray from the attacker toward a sample in the struck section lands on the real surface;
#   - the attach point service (issue 370, at the end of this file): where an effect starts on the ship, from the
#     authored hard points first (docs/ship_pipeline/HARDPOINTS.md), else a surface ray, else nowhere (skipped, counted).

const SH := preload("res://fx/fx_shaders.gd")

const SEC_ENG := 0
const SEC_MID := 1
const SEC_PROW := 2
const SEC_NAMES := {"eng": 0, "mid": 1, "prow": 2}

var tm: TriangleMesh
# Issue 3499: analysis workers can reach different branches on their first hull.
# Keep arithmetic on these fields statically typed, including sample and mount fallbacks.
var box := AABB()
var L := 1.0
var fx_class := ""
var W := 1.0
var H := 1.0
var c := Vector3.ZERO
var sp := PackedVector3Array()      # sample points
var sn := PackedVector3Array()      # sample normals
var ssec := PackedInt32Array()      # sample sections
var _sample_dirs := PackedVector3Array()  # direction from which each point was first visible
var _section_samples: Array = []
var nozzles: Array = []             # {p, r, d}: exit point, bell radius, plume direction (all in the root frame)
var nozzles_from_kit = false        # true when the nozzles came from A4's hp_eng_* hard points
var bow = Vector3.ZERO
var mounts = {}                    # "port", "stb", "top" -> Array of {p, n}
var tri_count = 0
var bvh_ranges: Array = []         # The BVH's face ranges, with original geometry and paint for hit fragments.
var authored := false
var wreck_skin_ratio := 0.0  # opt-in from the export with open, modeled bays
var seams: Array = []             # version 1, transformed into this hull analysis frame
var machines: Array = []          # issue 600: {name, kind, box (AABB)} from the export, in this hull analysis frame
var destruct_v2 := {}             # nested stage 7 label contract, empty on legacy or unreadable hulls
var destruct_node: Node3D         # the origin of the segment extents and authored joint faces
var destruct_faces := {}          # exported node name -> hidden MeshInstance3D, resolved during analysis
var _rng := RandomNumberGenerator.new()
var _contact_rng := RandomNumberGenerator.new()  # secondary contacts do not advance the weapon aim stream
# Issue 2966 r11: wound sites draw from their own stream, so a change in how many shots were aimed before a section
# opened (the weapons work merged between runs 9 and 10) never moves where its second hole tears.
var _site_rng := RandomNumberGenerator.new()
var _site_seed := 0
var stb_z := 1.0                   # +1: root +Z is starboard (G2), -1: +Z is port
# the attach point service (issue 370)
var code := ""                     # the hull's code (ShipView.code), for the log lines
var formation := false             # a squadron's wing of craft: no hull of its own, so no core to miss
var cache_geometry := false         # FxShip opts in. Standalone analysers do not keep installed meshes alive.
var points := {}                   # point type -> Array of {name, p, n (+Y), f (-Z), i, and for guns slot, weapon, arc}
var core := Vector3.ZERO           # hp_core; else the triangles' centre of volume (a load error, logged); see _find_core
var core_authored := false
var rcs_mouths_authored := false   # issue 3140: true when any hp_rcs_* carries modeled extras.mouths (fresh export)
var attach_counts := {}            # point type -> {"hp", "ray", "centre", "skip"}: what every request was answered with
var _attach_logged := {}
var _gun_turn := {}                # per slot: the rotating first point (HARDPOINTS.md "When shots outnumber points" 2)

# LOAD38: share seed-free geometry and immutable sample sets across loads. Mesh
# references keep key identities alive. Both caches are bounded.
const GEO_LIMIT := 64
const SAMPLE_SEED_LIMIT := 8
# Issue 3499: main sets this after joining a complete geometry build including its sample set.
# Until then the first execution of untyped operators runs alone. The bytecode stays primed across battles.
static var analysis_primed := false   # not GPU: process-local flag
static var _hull_geometry := {}
static var _render_partitions := {}


static func kept_hull_counts() -> Dictionary:
	prune_dead()
	return {"hull_geometry": _hull_geometry.size(), "hull_room_partitions": _render_partitions.size()}


static func _geo_resources_alive(geo: Dictionary) -> bool:
	var refs: Array = geo.get("resources", [])
	for r in refs:
		if r is WeakRef:
			if (r as WeakRef).get_ref() == null:
				return false
		elif r == null:
			return false
	return true


static func _live_partition(src: ArrayMesh) -> Array:
	var id := src.get_instance_id()
	var entry: Variant = _render_partitions.get(id)
	if entry is Array and entry.size() == 3:
		var ref: WeakRef = entry[0] as WeakRef if entry[0] is WeakRef else null
		if ref != null and ref.get_ref() == src:
			_render_partitions.erase(id)
			_render_partitions[id] = entry
			return entry
		_render_partitions.erase(id)
	return []


# Issue 3055: drop geometry and room-partition entries whose source meshes are no longer referenced
# (e.g. a retired title backdrop or evicted campaign hull), so dead 4K textures and buffers leave VRAM.
static func prune_dead() -> int:
	var dropped := 0
	for id in _render_partitions.keys():
		var entry: Variant = _render_partitions[id]
		var ref: WeakRef = entry[0] as WeakRef if entry is Array and entry.size() >= 3 and entry[0] is WeakRef else null
		if ref == null or ref.get_ref() == null:
			_render_partitions.erase(id)
			dropped += 1
	for key in _hull_geometry.keys():
		var geo: Variant = _hull_geometry[key]
		if not (geo is Dictionary) or not _geo_resources_alive(geo):
			_hull_geometry.erase(key)
			dropped += 1
	return dropped


# The worker owns its snapshot. Leave only sets this flag and hands the task to ShipView to join.
class GeometryCancel:
	extends RefCounted
	var _mutex := Mutex.new()
	var _cancelled := false

	func stop() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()

	func stopped() -> bool:
		_mutex.lock()
		var answer := _cancelled
		_mutex.unlock()
		return answer


static func clear_static() -> void:
	_hull_geometry.clear()
	_render_partitions.clear()
	_sss_configured = false


# Shared by live hulls, wreck backs and slag. Stable embers, never lit compartments.
const SCORCH_GRAIN := """
float burnt_hash(vec3 p) { return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453); }
"""

const MOUTHS := 64
const EXTERIOR := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 hull_albedo : source_color = vec4(1.0);
uniform sampler2D hull_color : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_orm : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_rough : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_metal : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_ao : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D hull_emission : source_color, hint_default_black, filter_linear_mipmap_anisotropic;
uniform vec3 hull_uv_scale = vec3(1.0);
uniform vec3 hull_uv_offset = vec3(0.0);
uniform vec4 hull_emission_color : source_color = vec4(0.0);
uniform float hull_emission_energy = 1.0;
uniform vec4 hull_rough_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 hull_metal_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 hull_ao_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform float hull_roughness = 1.0;
uniform float hull_metallic = 0.0;
uniform float hull_specular = 0.5;
uniform float hull_normal_scale = 1.0;
uniform float hull_rim = 0.0;
uniform float hull_rim_tint = 0.0;
uniform float hull_ao_light = 0.0;
uniform bool hull_has_normal = false;
uniform bool hull_has_orm = false;
uniform bool hull_vertex_color = false;
uniform bool hull_emission_multiply = false;
// Issue 1777 (Ship Look V2): the faction micro-detail layer, the same object-space triplanar sum, multiply grain and
// normal mix as Godot's own detail layer on the undamaged hull (render/look.gd _detail_layer), so a first hit never pops it off
uniform bool hull_detail = false;
uniform mat4 wreck_to_part;
uniform mat3 wreck_normal_to_part;
uniform bool wreck_part_space = false;
uniform sampler2D hull_detail_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D hull_detail_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 hull_detail_scale = vec3(1.0);
uniform float hull_detail_sharpness = 4.0;
// Issue 1777: the V2 faction material channels (render/look.gd V2 "pbr"), zero when the hull has none (zero adds nothing)
uniform float hull_aniso = 0.0;
uniform float hull_coat = 0.0;
uniform float hull_coat_rough = 0.3;
uniform vec4 hull_back : source_color = vec4(0.0);
varying vec4 hull_color_v;
varying vec3 hull_tp_pos;
varying vec3 hull_tp_w;
// Issue 4396 (Refs 4366). hull_packed: roughness, metal and AO share one texture, so one read serves all three. hull_hybrid: the
// faction's micro-materials (render/look_hull_surface.gd hybrid), one array layer per vertex, named by COLOR_0 alpha.
uniform bool hull_packed = false;
uniform bool hull_hybrid = false;
uniform sampler2DArray micro_a : filter_linear_mipmap_anisotropic, repeat_enable;   // linear: rgb = tint / 2, a = 0.5 + roughness delta * 2
uniform sampler2DArray micro_n : filter_linear_mipmap_anisotropic, repeat_enable;   // rg = tangent normal, b = cavity
varying flat float hull_slot;   // layer 0 to 4; 7 is the legacy grain
varying vec3 hull_tp_n;   // the part's own normal, tangent and binormal: the frame its maps and its tiles share
varying vec3 hull_tp_t;
varying vec3 hull_tp_b;
""" + SURFACE.SURFACE_GLSL + """
vec4 hull_triplanar(sampler2D s, vec3 w, vec3 p) {
	return texture(s, p.xy) * w.z + texture(s, p.xz) * w.y + texture(s, p.zy * vec2(-1.0, 1.0)) * w.x;
}
vec2 hull_slope(vec2 c) {
	vec2 m = c * 2.0 - vec2(1.0);
	return m / sqrt(max(1.0 - dot(m, m), 0.04));
}
vec3 hull_unit(vec3 v) { return v / max(length(v), 1e-6); }   // a mesh without tangents stays at zero, never NaN
// Issue 4908: a collapsed face can leave a tangent parallel to its normal, and the auto LODs reuse that vertex on faces you can
// see. This shader has Godot's anisotropic light in it even at hull_aniso 0, which then writes NaN, and glow spreads it into a
// white flash. Asked as "is it good", because the binormal is NaN by now and no "<" is ever true of NaN. The cross product is
// written out so that the checks can run this text on the CPU.
vec3 hull_cross(vec3 a, vec3 b) { return vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
bool hull_frame_lost(vec3 n, vec3 t, vec3 b) {
	vec3 side = hull_cross(n, t);   // where a sound binormal points, either way: one more than 60 degrees off is lost too
	float sine = dot(side, side); float along = dot(side, b); float size = dot(n, n) + dot(t, t) + dot(b, b);
	return !(sine >= 1e-8 && dot(t, t) >= 1e-6 && dot(b, b) >= 1e-6 && size <= 1e4 && along * along >= 0.25 * sine * dot(b, b));
}
void vertex() {
	UV = UV * hull_uv_scale.xy + hull_uv_offset.xy; hull_color_v = COLOR;
	if (hull_frame_lost(NORMAL, TANGENT, BINORMAL)) {   // the one place this shader writes them: a sound frame is never touched
		vec3 frame_n = dot(NORMAL, NORMAL) >= 1e-8 && dot(NORMAL, NORMAL) <= 1e4 ? normalize(NORMAL) : vec3(0.0, 1.0, 0.0);
		TANGENT = normalize(hull_cross(abs(frame_n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), frame_n));
		BINORMAL = hull_cross(frame_n, TANGENT);
	}
	vec3 detail_normal = NORMAL;
	vec3 detail_pos = VERTEX;
	hull_tp_t = TANGENT;   // the mesh's own frame, never a triplanar one (render/look_hull_surface.gd)
	hull_tp_b = BINORMAL;
	if (wreck_part_space) {
		detail_normal = normalize(wreck_normal_to_part * NORMAL);
		if (dot(NORMAL, NORMAL) < 1e-8) { detail_normal = vec3(0.0, 1.0, 0.0); }   // a collapsed vertex has none to turn
		detail_pos = (wreck_to_part * vec4(VERTEX, 1.0)).xyz;
		hull_tp_t = hull_unit(wreck_normal_to_part * TANGENT);
		hull_tp_b = hull_unit(wreck_normal_to_part * BINORMAL);
	}
	hull_tp_n = detail_normal;
	hull_slot = 7.0;
	if (hull_hybrid) { hull_slot = floor(COLOR.a * 255.0 / 32.0); }
	hull_tp_w = pow(abs(detail_normal), vec3(hull_detail_sharpness));
	hull_tp_w /= max(dot(hull_tp_w, vec3(1.0)), 0.0001);
	hull_tp_pos = detail_pos * hull_detail_scale * vec3(1.0, -1.0, 1.0);
}
void fragment() {
	ALBEDO = hull_albedo.rgb * texture(hull_color, UV).rgb;
	if (hull_vertex_color) { ALBEDO *= hull_color_v.rgb; }
	if (hull_has_orm) { vec3 orm = texture(hull_orm, UV).rgb; AO = orm.r; ROUGHNESS = orm.g; METALLIC = orm.b; }
	else if (hull_packed) {
		vec4 o = texture(hull_rough, UV);
		ROUGHNESS = hull_roughness * dot(o, hull_rough_channel);
		METALLIC = hull_metallic * dot(o, hull_metal_channel);
		AO = dot(o, hull_ao_channel);
	} else {
		ROUGHNESS = hull_roughness * dot(texture(hull_rough, UV), hull_rough_channel);
		METALLIC = hull_metallic * dot(texture(hull_metal, UV), hull_metal_channel);
		AO = dot(texture(hull_ao, UV), hull_ao_channel);
	}
	SPECULAR = hull_specular;
	AO_LIGHT_AFFECT = hull_ao_light;
	// hull_hook_rim
	if (hull_has_normal) { NORMAL_MAP = texture(hull_normal, UV).rgb; NORMAL_MAP_DEPTH = hull_normal_scale; }
	float hull_dev = 0.0;
	if (hull_hybrid && hull_slot < 7.0) {
		// Each plane's tile normal becomes a slope of the part's own surface, so the three add up whatever way the face looks,
		// and a wreck or a popped plate reads the same. A slope has no size: never multiply it by hull_detail_scale. textureGrad,
		// because which planes are skipped changes from pixel to pixel.
		vec3 p = hull_tp_pos;
		// Under 0.02 a plane is not read. When none is over it (a very sharp blend on a corner, or no normal at all) the largest
		// counts as 1 and the others keep their share of it, so there is always a tile and never a division by zero.
		vec3 w = hull_tp_w;
		float most = max(w.x, max(w.y, w.z));
		if (!(most > 0.02)) {
			w = vec3(0.0, 1.0, 0.0);
			if (most > 0.0) { w = hull_tp_w / most; }
		}
		vec3 dx = dFdx(p);
		vec3 dy = dFdy(p);
		vec4 a = vec4(0.0);
		vec3 g = vec3(0.0);
		float cav = 0.0;
		float sum = 0.0;
		if (w.z > 0.02) {
			vec3 q = vec3(p.xy, hull_slot);
			vec4 n = textureGrad(micro_n, q, dx.xy, dy.xy);
			vec2 s = hull_slope(n.rg);
			a += w.z * textureGrad(micro_a, q, dx.xy, dy.xy);
			g += w.z * vec3(-s.x, -s.y, 0.0);
			cav += w.z * n.b;
			sum += w.z;
		}
		if (w.y > 0.02) {
			vec3 q = vec3(p.xz, hull_slot);
			vec4 n = textureGrad(micro_n, q, dx.xz, dy.xz);
			vec2 s = hull_slope(n.rg);
			a += w.y * textureGrad(micro_a, q, dx.xz, dy.xz);
			g += w.y * vec3(-s.x, 0.0, s.y);
			cav += w.y * n.b;
			sum += w.y;
		}
		if (w.x > 0.02) {
			vec2 flip = vec2(-1.0, 1.0);
			vec3 q = vec3(p.zy * flip, hull_slot);
			vec4 n = textureGrad(micro_n, q, dx.zy * flip, dy.zy * flip);
			vec2 s = hull_slope(n.rg);
			a += w.x * textureGrad(micro_a, q, dx.zy * flip, dy.zy * flip);
			g += w.x * vec3(0.0, -s.y, s.x);
			cav += w.x * n.b;
			sum += w.x;
		}
		a /= sum;
		g /= sum;
		cav /= sum;
		vec3 N = vec3(0.0, 1.0, 0.0);
		if (dot(hull_tp_n, hull_tp_n) > 1e-8) { N = normalize(hull_tp_n); }   // opposed vertex normals meet at zero
		g -= N * dot(N, g);
		vec2 baked = vec2(0.0);
		if (hull_has_normal) { baked = hull_slope(NORMAL_MAP.xy) * hull_normal_scale; }
		vec2 sl = baked - vec2(dot(g, hull_tp_t), dot(g, hull_tp_b));
		NORMAL_MAP = vec3(sl, 1.0) / sqrt(1.0 + dot(sl, sl)) * 0.5 + vec3(0.5);
		NORMAL_MAP_DEPTH = 1.0;
		ALBEDO *= a.rgb * 2.0;
		ROUGHNESS = clamp(ROUGHNESS + (a.a - 0.5) * 0.5, 0.08, 0.98);
		AO *= cav;
	} else if (hull_detail) {
		vec4 dt = hull_triplanar(hull_detail_albedo, hull_tp_w, hull_tp_pos);
		vec3 dn = hull_triplanar(hull_detail_normal, hull_tp_w, hull_tp_pos).rgb;
		ALBEDO = mix(ALBEDO, ALBEDO * dt.rgb, dt.a);
		NORMAL_MAP = mix(hull_has_normal ? NORMAL_MAP : vec3(0.5, 0.5, 1.0), dn, dt.a);
		NORMAL_MAP_DEPTH = hull_normal_scale;
		if (hull_hybrid) { NORMAL_MAP_DEPTH /= max(1.0 - dt.a, 0.2); }   // a legacy face on a hybrid hull: put back the lift hybrid_params took off
		hull_dev = hull_grain_dev(dt.rgb);
	}
	float hull_coat_here = hull_coat;
	if (hull_pilot > 0.5) {
		hull_coat_here *= hull_coat_mask(ROUGHNESS, AO, METALLIC, hull_dev);
		ROUGHNESS = hull_micro_rough(ROUGHNESS, METALLIC, hull_dev);
	}
	// hull_hook_aniso
	// hull_hook_coat
	// hull_hook_back
	// hull_hook_living
	vec3 em = texture(hull_emission, UV).rgb;
	EMISSION = (hull_emission_multiply ? hull_emission_color.rgb * em : hull_emission_color.rgb + em) * hull_emission_energy;
}
"""

# Issue 2966 r7: reversed-Z depth scale for a back face on a two-sided wreck or interior surface, so a coplanar front
# face always wins the depth tie (fx_shaders.gd INTERIOR uses the same number).
const BACK_FACE_DEPTH := SHD.BACK_FACE_DEPTH

# Issue 2966 r6: the hull finish for torn plate (fx_shaders.gd PLATE_FINISH, bound by bind_plate below).
const PLATE_FINISH := SHD.PLATE_FINISH


const DAMAGE_UNIFORMS := """
uniform float fx_weather = 0.0;
uniform mat4 fx_hull_frame;
uniform int fx_mouth_count = 0;
uniform int fx_bowl_count = 0; // issue 3019 run 2: the first mouths are heavy-wound bowls (every face cut, torn lip)
uniform vec4 fx_mouths[64]; // centre, radius
uniform vec4 fx_axes[64]; // outward normal, cut depth
uniform vec4 fx_tangents[64]; // tangent, slot half-length
uniform vec4 fx_shapes[64]; // round/square/slot, phases 0, 1, 2
uniform vec4 fx_tears[64]; // square rotation, phase 3, phase 4, unused
uniform vec3 fx_burnt_cell = vec3(1.0);
uniform float fx_power = 1.0;
uniform bool fx_organic = false;
uniform int fx_scorch_count = 0;
uniform vec4 fx_scorch[8]; // issue 484: a death's wound (centre, reach) on a wreck piece
uniform float fx_scorch_heat = 0.0;
uniform vec3 fx_scorch_col = vec3(1.0, 0.30, 0.05);   // R367: the scorch heat in the faction's death colour
uniform int fx_v2 = -1;   // R416 Wounds V2: the faction's wound kind (0 Sunward .. 5 Eclipse); -1 off
uniform float fx_v2_soot = 1.0;
varying vec3 fx_hull_p;
varying vec3 fx_hull_n;
float fx_scorch_at(vec3 p) {
	float s = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= fx_scorch_count) { break; }
		float R = max(fx_scorch[i].w, 0.0001);
		vec3 d = p - fx_scorch[i].xyz;
		// The three wobble terms can move the stain out by at most 0.37 R.
		if (dot(d, d) >= (1.38 * R) * (1.38 * R)) { continue; }
		vec3 q = d / R;
		// Issue 3047: the third wobble is smooth (it was a hash of a 3D grid, which stepped the soot edge in blocks)
		float wob = 0.20 * sin(dot(q, vec3(7.1, 3.3, 5.9))) + 0.12 * sin(dot(q, vec3(-4.3, 13.7, 9.1))) + 0.05 * sin(dot(q, vec3(11.3, -6.1, 15.7)) + 1.3);
		s = max(s, 1.0 - smoothstep(0.2, 1.0, length(q) + wob));
	}
	return s;
}
float fx_mouth_edge(int i, float x, float y, float R) {
	vec4 s = fx_shapes[i];
	if (s.x > 3.5) {
		// R416: a straight-edged glass pane (fx_tears.w sides, turned by fx_tears.x), as fx_breach Ent.edge
		float seg = 6.2831853 / max(fx_tears[i].w, 3.0);
		float a = length(vec2(x, y)) > 0.00001 ? atan(y, x) : 0.0;
		float a2 = mod(a - fx_tears[i].x, seg) - seg * 0.5;
		return length(vec2(x, y)) * cos(a2) - R * cos(seg * 0.5);
	}
	if (s.x > 2.5) {
		float a = length(vec2(x, y)) > 0.00001 ? atan(y, x) : 0.0;
		return length(vec2(x, y)) - R * (1.0 + 0.2 * sin(a * 5.0 + s.w));
	}
	if (s.x > 1.5) {
		float hl = max(fx_tangents[i].w, 0.0001);
		float al = clamp(x, -hl, hl);
		float taper = 1.0 - 0.7 * pow(clamp(abs(al) / hl, 0.0, 1.0), 4.0);
		return length(vec2(x - al, y)) - R * taper * (1.0 + 0.25 * sin(al * 7.0 / R + s.y) + 0.12 * sin(al * 19.0 / R + s.z));
	}
	if (s.x > 0.5) {
		float ca = cos(fx_tears[i].x), sa = sin(fx_tears[i].x);
		vec2 uv = vec2(x * ca + y * sa, -x * sa + y * ca);
		return max(abs(uv.x), abs(uv.y)) - R * (1.0 + 0.05 * sin(uv.x * 9.0 / R + s.y) + 0.05 * sin(uv.y * 7.0 / R + s.z));
	}
	float a = length(vec2(x, y)) > 0.00001 ? atan(y, x) : 0.0;
	return length(vec2(x, y)) - R * (1.0 + 0.16 * sin(3.0 * a + s.y) + 0.09 * sin(5.0 * a + s.z) + 0.05 * sin(9.0 * a + s.w));
}
// Issue 3019 run 7: the carapace round a heavy Chorus wound is broken armour, and every break is real (Neon look r6: no
// paper-thin cut, no ink cracks). Run 8: the skin is cut on run 5's curved mouth less small seeded inward bites (two per plate,
// fx_tears.x plates); the wound mesh stands the plate's own thickness on that same outline (wound_mesh.gd, which
// evaluates these same functions). Cracks are real splits: the skin is cut along them and a V groove in the wound mesh
// shows below. Each crack was marched along the hull on the CPU and stops where the skin turns, steps or leaves the plate
// (never over a raised fin); its stop and branch are packed in fx_tears.zw and fx_tangents.w, two cracks to a float.
float fx_sh(float x) { return 0.5 + 0.5 * sin(x * 7.13 + 2.0 * sin(x * 3.31)); }
vec2 fx_dir(float a) { return vec2(cos(a), sin(a)); }
// Run 8: run 5's curved mouth less small inward bites (two per plate) and a fine jag (wound_mesh.gd bite, outline_r).
float fx_bite(int i, float a, float cells) {
	float nc = cells * 2.0;
	float u = mod(a + 3.14159265, 6.2831853) / 6.2831853 * nc;
	float c = floor(u);
	float f = u - c;
	float d = fx_sh(mod(c, nc) * 1.37 + fx_shapes[i].y * 2.11);
	return 0.06 * d * d * (1.0 - abs(2.0 * f - 1.0)) + 0.008 * (0.5 + 0.5 * sin(a * 29.0 + fx_shapes[i].z * 3.0));
}
float fx_outline_r(int i, float a, float cells, float R) {
	vec4 s = fx_shapes[i];
	float f = 1.0 + 0.16 * sin(3.0 * a + s.y) + 0.09 * sin(5.0 * a + s.z) + 0.05 * sin(9.0 * a + s.w);
	return R * (f - 0.035 - fx_bite(i, a, cells));
}
vec2 fx_seg(vec2 p, vec2 a, vec2 b) {
	vec2 e = b - a;
	float t = clamp(dot(p - a, e) / max(dot(e, e), 1e-10), 0.0, 1.0);
	return vec2(length(p - a - e * t), t);
}
float fx_crack_w(float s, float stop, float R) { return R * (0.030 * pow(max(1.0 - s / max(stop, 1e-5), 0.0), 0.8) + 0.004); }
// One crack run: cut the skin inside its open width; the plates on both sides bend down into it. Run 8 (Neon look r7:
// "1 px pitch-black pixel staircases"): the skin is cut only where the split is wider than about a pixel (px, the hull's
// size of one pixel here); a thinner split stays a soft shaded chipped bevel with no hard cut edge.
void fx_crack_run(vec2 p, vec2 a, vec2 b, float s0, float len, float stop, float R, float scale, float px,
		inout float crack, inout vec2 tilt, inout bool gone) {
	vec2 d = fx_seg(p, a, b);
	float s = s0 + d.y * len;
	if (s > stop) { return; }
	float w = scale * fx_crack_w(s, stop, R);
	if (d.x < w - px * 0.75) { gone = true; }
	float band = 1.0 - smoothstep(max(w - px, 0.0), w * 2.6 + px * 1.5, d.x);
	// Run 9 (Neon look r8: cracks near invisible at native size): about halfway back toward run 7's contrast, still a
	// soft chipped bevel: a darker core a pixel or so wide inside the shaded band, never a hard black line.
	float core = 1.0 - smoothstep(max(w * 0.5 - px * 0.5, 0.0), w + px * 1.25, d.x);
	crack = max(crack, min(band * 0.62 + core * 0.30, 1.0));
	vec2 e = normalize(b - a);
	vec2 across = vec2(-e.y, e.x);
	tilt -= across * sign(dot(p - a, across)) * 0.22 * band;
}
// Returns the signed distance to the broken outline less the cut margin (the skin is cut where it is under -0.035 R).
float fx_armour(int i, float x, float y, float R, float px, inout float crack, inout vec2 tilt, out bool gone) {
	gone = false;
	vec2 p = vec2(x, y);
	float cells = max(fx_tears[i].x, 3.0);
	float sd = fx_shapes[i].y;
	float a = length(p) > 0.00001 ? atan(p.y, p.x) : 0.0;
	float plate = length(p) - fx_outline_r(i, a, cells, R);
	float count = min(fx_tears[i].y, 6.0);
	for (int k = 0; k < 6; k++) {
		float fk = float(k);
		if (fk >= count) { break; }
		float code = k < 2 ? fx_tears[i].z : (k < 4 ? fx_tears[i].w : fx_tangents[i].w);
		float c = (k % 2 == 0) ? mod(code, 512.0) : mod(floor(code / 512.0), 512.0);
		float stop = mod(c, 128.0) / 60.0 * R;
		if (stop <= 0.0) { continue; }
		float L = R * (0.55 + 1.0 * fx_sh(fk * 4.3 + sd * 0.37));
		float hk = fx_sh(fk * 2.71 + sd * 1.93);
		float ak = mod(sd + (fk + 0.2 + 0.6 * hk) / count * 6.2831853 + 3.14159265, 6.2831853) - 3.14159265;
		vec2 q0 = fx_dir(ak) * fx_outline_r(i, ak, cells, R) * 0.985;
		if (length(p - q0) > stop + R * 0.12) { continue; }
		float t0 = ak + (fx_sh(fk * 3.1 + sd * 0.7) - 0.5) * 0.9;
		float t1 = ak + (fx_sh(fk * 5.3 + sd * 1.1) - 0.5) * 1.2;
		float t2 = ak + (fx_sh(fk * 7.7 + sd * 1.7) - 0.5) * 1.2;
		vec2 q1 = q0 + fx_dir(t0) * L * 0.30;
		vec2 q2 = q1 + fx_dir(t1) * L * 0.35;
		vec2 q3 = q2 + fx_dir(t2) * L * 0.35;
		fx_crack_run(p, q0, q1, 0.0, L * 0.30, stop, R, 1.0, px, crack, tilt, gone);
		fx_crack_run(p, q1, q2, L * 0.30, L * 0.35, stop, R, 1.0, px, crack, tilt, gone);
		fx_crack_run(p, q2, q3, L * 0.65, L * 0.35, stop, R, 1.0, px, crack, tilt, gone);
		float bq = floor(c / 128.0);
		if (bq > 0.0) {
			float tb = t0 + (hk > 0.5 ? 1.0 : -1.0) * (0.55 + 0.4 * fx_sh(fk * 9.1 + sd));
			float bl = L * 0.42;
			fx_crack_run(p, q1, q1 + fx_dir(tb) * bl, 0.0, bl, bl * bq / 3.0, R, 0.6, px, crack, tilt, gone);
		}
	}
	return plate - 0.035 * R;
}
"""

# Preserve hull textures, ORM, normals and faction rim in the actual surface pass.
# Godot does not expose BaseMaterial3D's generated shader to runtime GDScript.
# A surface overlay cannot discard the opaque skin underneath it.
# Weak cache: identical generated PBR shaders reuse the pipelines warmed by fx.
# Materials keep their own textures/uniforms. No static GPU resource survives shutdown.
static var _shader_refs := {}   # not GPU: weak refs only, nothing is kept alive

# Issue 569: a see-through hull surface (the Glasswright sail membranes, GLB alpha blend, which
# Godot imports as TRANSPARENCY_ALPHA_DEPTH_PRE_PASS) carries its alpha through the damage path
# too. A spatial shader that writes ALPHA is drawn transparent, so the opaque fleet keeps the
# plain EXTERIOR code and only a see-through source gets this variant. The damage shader is
# derived from this code, so it keeps the alpha.
static func exterior_alpha_code() -> String:
	if not _ext_codes.has("exterior_alpha"):
		_ext_codes["exterior_alpha"] = SH.patch(EXTERIOR, "ALBEDO = hull_albedo.rgb * texture(hull_color, UV).rgb;",
			"ALBEDO = hull_albedo.rgb * texture(hull_color, UV).rgb;\n\tALPHA = hull_albedo.a * texture(hull_color, UV).a;")
	return _ext_codes["exterior_alpha"]


# Issue 4341 (Refs #4255): optional Godot 4.5+ tangent-space bent normal map exterior variant.
# Writing BENT_NORMAL_MAP anywhere in a spatial shader defines BENT_NORMAL_MAP_USED in Forward+,
# activating cone-based specular occlusion even when a runtime flag is false. Keeping plain EXTERIOR
# and exterior_alpha_code() untouched preserves bit-identical shaders and bank hashes for all hulls
# without a bent normal map, while bent-normal hulls route here so first damage never pops.
static func exterior_bent_normal_code(see_through := false) -> String:
	var key := "exterior_alpha_bent_normal" if see_through else "exterior_bent_normal"
	if not _ext_codes.has(key):
		var base := exterior_alpha_code() if see_through else EXTERIOR
		var patched := SH.patch(base,
			"uniform sampler2D hull_normal : hint_normal, filter_linear_mipmap_anisotropic;",
			"uniform sampler2D hull_normal : hint_normal, filter_linear_mipmap_anisotropic;\nuniform sampler2D hull_bent_normal : hint_normal, filter_linear_mipmap_anisotropic;")
		patched = SH.patch(patched,
			"uniform bool hull_has_normal = false;",
			"uniform bool hull_has_normal = false;\nuniform bool hull_has_bent_normal = false;")
		patched = SH.patch(patched,
			"if (hull_has_normal) { NORMAL_MAP = texture(hull_normal, UV).rgb; NORMAL_MAP_DEPTH = hull_normal_scale; }",
			"if (hull_has_normal) { NORMAL_MAP = texture(hull_normal, UV).rgb; NORMAL_MAP_DEPTH = hull_normal_scale; }\n\tBENT_NORMAL_MAP = hull_has_bent_normal ? texture(hull_bent_normal, UV).rgb : vec3(0.5, 0.5, 1.0);")
		_ext_codes[key] = patched
	return _ext_codes[key]

# Issue 376: the shader warm-up list is hand kept, so after it ends any shader first built later names itself here, once
# per name, with the frame and the time. A name in this list is a miss in the warm-up list. The flag is off during a
# warm-up (a bench may warm more than once), and logging is once per name so a hot path cannot flood the log.
static var late_watch := false
static var late_stacks := false   # issue 1434: bench/load_1434.gd turns it on, so each late shader names its caller
static var _late := {}   # not GPU: shader names -> frame and time
static var _late_lines: Array = []   # not GPU: log lines


static func start_late_watch() -> void:
	late_watch = true


static func pause_late_watch() -> void:
	late_watch = false


static func reset_late() -> void:
	late_watch = false
	_late.clear()
	_late_lines.clear()


static func late_shader_count() -> int:
	return _late.size()


static func late_shader_names() -> Array:
	return _late_lines.duplicate()


static func note_late(name: String) -> void:
	if not late_watch or _late.has(name):
		return
	var frame := Engine.get_process_frames()
	var ms := Time.get_ticks_usec() / 1000.0
	_late[name] = [frame, ms]
	var line := "%s frame %d %.1f ms" % [name, frame, ms]
	if late_stacks:
		# issue 1434: name the caller (a debug build has the stack; an export prints nothing more)
		var at := PackedStringArray()
		for fr in get_stack().slice(1, 7):
			at.append("%s:%d %s" % [str(fr["source"]).get_file(), int(fr["line"]), str(fr["function"])])
		if not at.is_empty():
			line += " from " + " < ".join(at)
	_late_lines.append(line)
	print("[fx] late shader: " + line)


static func shared_shader(code: String, label := "") -> Shader:
	var shader: Shader = _shader_refs[code].get_ref() if _shader_refs.has(code) else null
	if shader != null:
		return shader
	# Capture kept state before SKEEP.of() so note_late() still triggers on first runtime use after start_late_watch().
	var was_kept := SKEEP.has(code)
	shader = SKEEP.of(code, label)
	_shader_refs[code] = weakref(shader)
	if not was_kept:
		note_late(label if label != "" else "hull shader " + str(code.hash()))
	return shader


static func clear_shader_cache() -> void:
	_shader_refs.clear()
	_dmg_code.clear()
	_uniform_names.clear()
	_ext_codes.clear()


static func damage_material(src: Material, frame: Transform3D, mouths: Dictionary, L: float, organic := false, fixed_wreck := false) -> ShaderMaterial:
	if src != null and src.has_meta("fx_hull_source"):
		src = src.get_meta("fx_hull_source")
	if src == null:
		src = StandardMaterial3D.new()
	var base: ShaderMaterial = src if src is ShaderMaterial else _exterior(src, false, not fixed_wreck)
	var mat := ShaderMaterial.new()
	# The fog policy has already marked the painted source by the time this
	# adapter is drawn. Compile with that mode on the first assignment.
	var base_code: String = _apply_features(base.shader.code, _param_mask(base))
	var dmg := _damage_code(base_code, src is BaseMaterial3D and src.disable_fog, fixed_wreck)
	mat.shader = shared_shader(dmg, "damage " + str(dmg.hash()))
	for param in _uniforms_of(base.shader):
		var value = base.get_shader_parameter(param)
		if value != null:
			mat.set_shader_parameter(param, value)
	mat.set_meta("fx_hull_source", src)
	mat.set_shader_parameter("fx_organic", organic)
	RUPTURE.bind_interior(mat, RUPTURE.interior_of("chorus" if organic else "sunward"))
	mat.set_shader_parameter("fx_burnt_cell", Vector3.ONE * maxf(L * 0.05, 0.001))
	if not fixed_wreck:
		set_damage_pose(mat, frame, mouths)
	return mat


# The same hull substance drives contact effects and live wear (R402).
static func target_substance(faction: String) -> String:
	match faction:
		"glasswrights": return "glass"
		"chorus": return "bio"
		"eclipse": return "obsidian"
	return "metal"


# Issue 4048: the Glasswright lip's clearcoat line, dropped where the source draws no coat (a write turns the pass on).
const GLASS_COAT_LINE := "\tCLEARCOAT = max(CLEARCOAT, 0.5 * max(fx_frost, fx_gcraze));   // issue 4048: only where the source draws a coat\n"

# Issue 4355: the impact glow goes in just above this line, so a hull's dark back faces still clear it.
const INSIDE_BACK_FACE := "// Mirrored ship models reverse raster winding; keep their outside as the outside.\n"

# Every hull's lights dim as it wears. Metal surfaces also darken and collect soot at their hits.
const WEAR_WEATHER := 0.45   # fx_weather at full wear
const WEAR_POWER := 0.65     # the share of the hull's light lost at full wear
# fx_power is the wear's steady value (and the death fade's); a hit's brownout rides on fx_flick (fx_ship hit_power).
static func set_power(mat: ShaderMaterial, wear: float) -> void:
	mat.set_shader_parameter("fx_power", 1.0 - WEAR_POWER * wear)


static func set_wear(mat: ShaderMaterial, wear: float, patches: Array) -> void:
	mat.set_shader_parameter("fx_weather", wear * WEAR_WEATHER if mat.get_meta("fx_metal_wear", true) else 0.0)
	set_power(mat, wear)
	var n := mini(patches.size(), 8)
	mat.set_shader_parameter("fx_scorch_count", n)
	if n > 0:
		var arr: Array = patches.slice(0, 8)
		while arr.size() < 8:
			arr.append(Vector4.ZERO)
		mat.set_shader_parameter("fx_scorch", arr)
	mat.set_shader_parameter("fx_scorch_heat", 0.0)


# R416 (issue 1741): the faction's Wounds V2 profile on a hull damage surface; an empty profile turns it off.
static var v2_bind_count: int = 0
static var plate_bind_count: int = 0


static func _plate_tone_vec(wv: Dictionary) -> Vector3:
	var iron := int(wv.get("kind", 0)) <= 2
	var tone = wv.get("plate")
	if iron and tone is Array and (tone as Array).size() >= 3:
		return Vector3(float(tone[0]), float(tone[1]), float(tone[2]))
	return Vector3.INF


static func v2_cache_key(wv: Dictionary) -> Array:
	if wv.is_empty():
		return ["off"]
	return [wv.hash(), _plate_tone_vec(wv), float(LOOK.v2_of("tiles")), LOOK.MM_TRIAL.enabled()]


static func set_v2(mat: ShaderMaterial, wv: Dictionary, key: Array = []) -> void:
	var base_key: Array = key if not key.is_empty() else v2_cache_key(wv)
	var sid: int = mat.shader.get_instance_id() if mat.shader != null else 0
	var full_key: Array = [sid, base_key]
	if mat.has_meta("fx_v2_key") and mat.get_meta("fx_v2_key") == full_key:
		return
	v2_bind_count += 1
	if wv.is_empty():
		mat.set_shader_parameter("fx_v2", -1)
		mat.set_shader_parameter("fx_v2_soot", 1.0)
		mat.set_meta("fx_v2_key", full_key)
		return
	mat.set_shader_parameter("fx_v2", int(wv.get("kind", 0)))
	mat.set_shader_parameter("fx_v2_soot", float(wv.get("soot_weight", 1.0)))
	RUPTURE.bind_interior(mat, wv.get("interior", {}))
	if wv.has("faction"):
		bind_plate(mat, String(wv["faction"]), wv)
	mat.set_meta("fx_v2_key", full_key)


# Issue 2966 r6: bind the hull finish (PLATE_FINISH) for a faction. Off, and unchanged, for a faction with no wound.plate.
# Issue 4134: every faction now has a plate tone, but the finish itself is forged iron (hammer scale, metal 0.6, a scorched
# lip). Glass, chitin and obsidian never take it: they keep their own wound shading, whatever their row says.
static func bind_plate(mat: ShaderMaterial, faction: String, wv: Dictionary = {}) -> bool:
	if wv.is_empty():
		wv = (load("res://fx/faction_look.gd").of(faction) as Dictionary).get("wound", {})
	var tone_v := _plate_tone_vec(wv)
	var has_tone := tone_v.is_finite()
	var sid: int = mat.shader.get_instance_id() if mat.shader != null else 0
	var tiles := float(LOOK.v2_of("tiles"))
	var trial := LOOK.MM_TRIAL.enabled()
	var plate_key := [sid, faction, has_tone, tone_v, tiles, trial]
	if mat.has_meta("fx_plate_key") and mat.get_meta("fx_plate_key") == plate_key:
		return bool(mat.get_meta("fx_plate_on", false))
	plate_bind_count += 1
	# Cross-invalidate fx_v2_key whenever plate uniforms change so a subsequent set_v2() with an older cached profile
	# cannot skip restoring plate_on / plate_tone.
	if mat.has_meta("fx_v2_key"):
		mat.remove_meta("fx_v2_key")
	if not has_tone:
		mat.set_shader_parameter("plate_on", false)
		mat.set_meta("fx_plate_key", plate_key)
		mat.set_meta("fx_plate_on", false)
		return false
	var maps: Array = LOOK.detail_maps(faction)
	if maps.is_empty():
		mat.set_shader_parameter("plate_on", false)
		mat.set_meta("fx_plate_key", plate_key)
		mat.set_meta("fx_plate_on", false)
		return false
	mat.set_shader_parameter("plate_on", true)
	mat.set_shader_parameter("plate_tone", tone_v)
	mat.set_shader_parameter("plate_grain", maps[0])
	mat.set_shader_parameter("plate_tiles", tiles)
	# Issue 2966 r7: the exterior's own detail normal map carries the relief (no screen-derivative bump on the grain),
	# and the grain is divided by its own mean so the plate keeps the exterior's tone instead of a fixed 1.35 lift.
	mat.set_shader_parameter("plate_normal", maps[1])
	mat.set_shader_parameter("plate_has_normal", maps[1] != null)
	mat.set_shader_parameter("plate_grain_mean", grain_mean(maps[0] as Texture2D, float(maps[2])))
	mat.set_meta("fx_plate_key", plate_key)
	mat.set_meta("fx_plate_on", true)
	return true


# Issue 2966 r7: the mean the grain layer multiplies a surface by (mix(1, linear grain, its alpha)).
# Issue 4174: reading a map back from the card, unpacking it and shrinking it cost the first hull of a faction a stall in
# the middle of a fight. The shipped maps' means are worked out ahead here; an unknown map (a bench tile) is still
# measured once and counted in grain_readbacks. shader_arrival_prewarm_4174_check.gd measures every shipped map again,
# so a re-imported tile with a stale row fails there and prints the new number. Take it from a fresh import: an old import
# cache gives the old picture, and the PNG itself reads up to 0.004 off what the card gets.
const GRAIN_MEANS := {
	"res://assets/ships/detail/voidsworn_grain.png": 0.788712,
	"res://assets/ships/detail/hegemony_grain.png": 0.911882,
	"res://assets/ships/detail/corsair_grain.png": 0.801593,
	"res://assets/ships/detail/chorus_grain.png": 0.766654,
	"res://assets/ships/detail/ithar_grain.png": 0.979887,
	"res://assets/ships/detail/deathless_grain.png": 0.927745,
	"res://assets/ships/detail/mm_trial/voidsworn_grain.png": 0.861338,
	"res://assets/ships/detail/mm_trial/hegemony_grain.png": 0.885248,
	"res://assets/ships/detail/mm_trial/corsair_grain.png": 0.768837,
	"res://assets/ships/detail/mm_trial/chorus_grain.png": 0.862140,
	"res://assets/ships/detail/mm_trial/ithar_grain.png": 0.900581,
	"res://assets/ships/detail/mm_trial/deathless_grain.png": 0.803574,
}
static var _grain_means := {}   # not GPU: path (or texture id) -> measured linear mean, unknown maps only
static var grain_readbacks := 0


static func grain_mean(t: Texture2D, a: float) -> float:
	if t == null:
		return 1.0
	var path := t.resource_path
	if not GRAIN_MEANS.has(path) and not _grain_means.has(_grain_key(t)):
		grain_readbacks += 1
		_grain_means[_grain_key(t)] = measure_grain(t)
	var mean := float(GRAIN_MEANS[path]) if GRAIN_MEANS.has(path) else float(_grain_means[_grain_key(t)])
	return clampf(lerpf(1.0, mean, clampf(a, 0.0, 1.0)), 0.2, 1.0)


static func _grain_key(t: Texture2D):
	return t.resource_path if t.resource_path != "" else t.get_instance_id()


# The map's linear mean from a 16 x 16 copy. A blocking read of the texture: for the check and unknown maps only.
static func measure_grain(t: Texture2D) -> float:
	var img := t.get_image() if t != null else null
	if img == null:
		return 1.0
	if img.is_compressed():
		img.decompress()
	var small := img.duplicate() as Image
	small.resize(16, 16, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 16:
		for x in 16:
			var c := small.get_pixel(x, y).srgb_to_linear()
			sum += (c.r + c.g + c.b) / 3.0
	return sum / 256.0


static func set_damage_pose(mat: ShaderMaterial, frame: Transform3D, mouths: Dictionary) -> void:
	mat.set_shader_parameter("fx_hull_frame", frame)
	mat.set_shader_parameter("fx_mouth_count", int(mouths.get("count", 0)))
	mat.set_shader_parameter("fx_bowl_count", int(mouths.get("bowls", 0)))
	for key in ["mouths", "axes", "tangents", "shapes", "tears"]:
		if mouths.has(key):
			mat.set_shader_parameter("fx_" + key, mouths[key])


# Issue 220: the damage shader's source is a pure function of the hull shader's source, so it is worked out once per
# hull shader and kept (the regex and the character walk in _inject cost about a millisecond per surface, and every
# hull rebuild, death and death piece made one per surface on the main thread). Same code out, same shader.
static var _dmg_code := {}   # not GPU: shader source text
static var _uniform_names := {}   # not GPU: uniform name lists
static var _ext_codes := {}   # not GPU: shader source text


static func _uniforms_of(shader: Shader) -> Array:
	var key := shader.code
	if not _uniform_names.has(key):
		var names: Array = []
		for param in shader.get_shader_uniform_list():
			names.append(param["name"])
		_uniform_names[key] = names
	return _uniform_names[key]


static func _damage_code(source: String, disable_fog := false, fixed_wreck := false) -> String:
	var key := [source, disable_fog, fixed_wreck]
	if _dmg_code.has(key):
		return _dmg_code[key]
	var code: String = source
	var cull := RegEx.new()
	cull.compile("cull_(back|front|disabled)")
	code = cull.sub(code, "cull_disabled", true)
	if not code.contains("cull_disabled"):
		code = code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode cull_disabled;")
	var heated := not fixed_wreck and source.contains("uniform float hull_pilot")   # issue 4355: only EXTERIOR's plating can glow
	# Issue 2199: the live flicker rides on the mesh, so it does not dirty the damage material's mouth arrays.
	var power_uniform := "uniform bool cold_debris = false;\n" if fixed_wreck else "instance uniform float fx_flick = 1.0;\n"
	var dmg_uniforms: String = DAMAGE_UNIFORMS.replace(STAGE_POWER, "") if source.contains(STAGE_POWER) else DAMAGE_UNIFORMS
	code = code.replace("shader_type spatial;", "shader_type spatial;\n" + SCORCH_GRAIN + RUPTURE.SECTION + RUPTURE.SECTION_UNIFORMS + RUPTURE.SECTION_DEPTH + dmg_uniforms + (SURFACE.HEAT_UNIFORMS if heated else "") + PLATE_FINISH + power_uniform)
	# Board chunks are already cut and never get mouths. Keeping the discard in their shader
	# makes Forward+ compile material-specific depth and shadow shaders for a path that cannot run.
	var hull_pos := "VERTEX" if fixed_wreck else "(fx_hull_frame * vec4(VERTEX, 1.0)).xyz"
	code = _inject(code, "vertex", "", "\nfx_hull_p = %s;\nfx_hull_n = mat3(fx_hull_frame) * NORMAL;\n" % hull_pos)
	var soot := """
float fx_soot = 0.0;
float fx_lip = 0.0;   // issue 3019 run 2: the hull's own skin at a heavy wound's torn edge
float fx_buckle = 0.0;   // issue 2966 r12: the buckled plating round a hole (fx_breach buckle_at reaches 1.4 R)
float fx_crack = 0.0;   // issue 3019 run 6: cracks and fragment seams in the broken armour round a heavy wound
vec3 fx_tilt = vec3(0.0);   // run 6: hull-frame lean of the broken plates round a heavy wound
float fx_near = 0.0;
float fx_inner_depth = 0.78;   // R416: how close this pixel is to an open mouth (the V2 back-face look stays at the wounds)
// cull_disabled flips back-facing normals in the renderer, including mirrored exteriors.
bool fx_mirrored = determinant(mat3(MODEL_MATRIX)) < 0.0;
bool fx_back_face = FRONT_FACING == fx_mirrored;
if (fx_mirrored) { NORMAL = -NORMAL; }
// Issue 3019 run 8: the hull's size of one pixel here (taken before any branch), so thin crack splits shade, not alias.
float fx_px = length(fwidth(fx_hull_p));
float fx_wound_back = 0.0;   // run 8: the hull's inside seen through a heavy wound stays dark (B21_11 pale pod bulge)
float fx_lip_wide = 0.0;     // run 8: a wider band round a heavy wound where grazing sheen is held off (white speckle)
float fx_kept = 0.0;         // run 11: skin kept at a heavy wound's edge where it curves off (matte, no sheen, rim or coat)
float fx_gcraze = 0.0;       // issue 4048: the Glasswright craze web round a broken lip (fx_v2 4 only)
"""
	if fixed_wreck:
		# Issue 2966 r7 (Neon look r6, FIX FIRST 3): a wreck piece draws both sides, and the Vigil's layered plates touch
		# back to back (wreck_overlap_probe: hundreds of opposite-facing pairs at gap 0). The back face (painted dark
		# below) then tied the lit face in depth and won on whole triangles: the black bands on the bow plate. A back
		# face now sits a hair behind (0.015 percent of its distance, about 3 mm at camera 26), so a front face always
		# wins a tie and nothing else moves.
		soot += "DEPTH = FRAGCOORD.z * (fx_back_face ? %s : 1.0);\n" % BACK_FACE_DEPTH
	if not fixed_wreck:
		soot += """vec3 fx_hn = fx_hull_n * inversesqrt(max(dot(fx_hull_n, fx_hull_n), 1e-12));
for (int i = 0; i < 64; i++) {
	if (i >= fx_mouth_count) { break; }
	vec3 d = fx_hull_p - fx_mouths[i].xyz;
	float R = max(fx_mouths[i].w, 0.0001);
	float d2 = dot(d, d);
	if (fx_v2 >= 0 && fx_back_face && d2 < (3.0 * R) * (3.0 * R)) {
		float near_mouth = 1.0 - smoothstep(R * 1.2, R * 3.0, sqrt(d2));
		if (near_mouth > fx_near) { fx_inner_depth = clamp(-dot(d, fx_axes[i].xyz) / R, 0.0, 1.0); }
		fx_near = max(fx_near, near_mouth);
	}
	float h = dot(d, fx_axes[i].xyz);
	if (i < fx_bowl_count && fx_back_face) {
		// Issue 3019 run 8 (Neon look r7: a bright pale bulge in B21_11's pod at 7:30): any inner face of the hull seen
		// through a heavy wound's mouth is the body's own dark inside, never a lit pale surface.
		vec3 fx_pd = d - fx_axes[i].xyz * h;
		if (dot(fx_pd, fx_pd) < (R * 1.4) * (R * 1.4) && h < R * 0.5) { fx_wound_back = 1.0; }
	}
	// Issue 3019 run 3: a heavy wound's bowl cuts everything standing over its mouth up to 1.6 R (a raised rib or shelf
	// above the hit was left as a straight glossy bar across the top of the wound in run 2, Neon look r2).
	bool fx_bowl = i < fx_bowl_count;
	if (h < -fx_axes[i].w || h > R * (fx_bowl ? 1.6 : 0.8)) { continue; }
	float x = dot(d, fx_tangents[i].xyz);
	float y = dot(d, cross(fx_axes[i].xyz, fx_tangents[i].xyz));
	float plane2 = x * x + y * y;
	// Even the square corners are within sqrt(2) * (1.10 + 0.65) R, including the soot rim.
	// A slot can extend its half-length beyond that. Far plating needs none of the cut's trig.
	// Issue 3019 run 7: a bowl's cracks run out past 3 R.
	float reach = (fx_bowl ? 3.4 : 2.5) * R + (fx_shapes[i].x == 2.0 ? fx_tangents[i].w : 0.0);
	if (plane2 >= reach * reach) { continue; }
	// R416 4.2: only plating facing along the cut (or straight against it: the inner liner) is cut, never a wall at
	// right angles or a face standing above the hole. The facing test holds only out past 0.6 R from the centre, so the
	// side faces of raised plates inside the mouth are cut with it, not left as strips across it (Fable review M3)
	vec3 plane_d = d - fx_axes[i].xyz * h;
	// Issue 3019 run 2: a heavy wound's bowl lies under its mouth, so every face inside the mouth down to the cut depth
	// goes, rib sides and walls included; a wall left standing crossed the bowl and z-fought with it.
	float edge = fx_mouth_edge(i, x, y, R);
	// Issue 2966 r12c (PILOT2966R12 and R12B: the glare boxes unchanged by the r12 matte): the buckle ring was only
	// reached below the facing test, which skips faces at right angles to the cut out past 0.6 R. Steeply buckled
	// apron plating and the side of the deck box beside the hole are exactly those faces, so they kept the hull's
	// polished bare-iron roughness (0.16) and mirrored the sky. The matte buckle term now covers every face round the
	// hole; the cut and the soot keep the facing test.
	fx_buckle = max(fx_buckle, 1.0 - smoothstep(R * 0.9, R * 1.6, max(edge, 0.0)));
	if (fx_v2 >= 0 && (h > R * (fx_bowl ? 1.6 : 0.45) || (!fx_bowl && dot(plane_d, plane_d) > (R * 0.6) * (R * 0.6) && abs(dot(fx_hn, fx_axes[i].xyz)) < 0.25))) { continue; }
	// Issue 3019 run 9 (Neon look r8: B21_11's pale pod bulge at 7:30): where the skin falls well below the hit plane and
	// turns away from it (a tight pod curving off), the wound mesh finds no skin and draws no bowl, so the cut there only
	// opened a hole onto the pale surface behind. That skin stays; the bowl's edge is the hull there. Only the outer skin
	// round the mouth's edge: inside it the bowl covers everything, and walls there are still cut (run 2's z-fight).
	// Run 10 (Neon look r9: white blades on B16_23's rib walls): only skin curving outward, away from the wound centre (a
	// silhouette falling off), never a rib's side wall, and the kept skin still gets the lip's matte, no-sheen finish below.
	// Run 11 (Neon look r10: one white bar left across B16_23 wound 1 at 12:00, an upward rib ledge inside the mouth that
	// passed that test): only a thin band just inside the outline is kept, and it is fully matte with no sheen, rim or coat
	// (fx_kept below), so a ledge left there reads as the dark torn lip, never a lit bar. The rest is cut.
	// Run 11b (Artoo on PR 3045): the cut is decided in hull space only (no view term), so skin never pops in and out as the
	// camera turns: the kept skin must curve off the wound's plane (its normal between the plane and the axis, mostly
	// outward along the plane), not stand as a wall facing back across it.
	float fx_ax = dot(fx_hn, fx_axes[i].xyz);
	vec3 fx_pd_n = plane_d * inversesqrt(max(dot(plane_d, plane_d), 1e-12));
	bool fx_keep_skin = fx_bowl && !fx_back_face && h < -R * 0.3 && plane2 > (R * 0.7) * (R * 0.7)
			&& fx_ax < 0.2 && fx_ax > -0.2 && dot(fx_hn, fx_pd_n) > 0.75
			&& edge > -R * 0.12 && edge < -R * 0.035;
	// Run 12 (Neon look r11: dark stripes on the intact back above B16_23 wound 3): only skin the cut would otherwise take
	// is kept; healthy skin outside the outline never gets the kept lip's dark matte.
	if (fx_keep_skin) { fx_kept = 1.0; }
	if (fx_bowl && !fx_keep_skin && h > -R * 0.5 && h < R * 0.5) {
		// Issue 3019 run 6/7: broken armour round the wound (the broken plate outline and its cracks, real cuts).
		bool fx_gone;
		vec2 fx_lean = vec2(0.0);
		float fx_seam = 0.0;
		edge = fx_armour(i, x, y, R, fx_px, fx_seam, fx_lean, fx_gone);
		// A crack splits plating that faces out along the wound, never a wall standing across it.
		if (fx_gone && abs(dot(fx_hn, fx_axes[i].xyz)) > 0.35) { discard; }
		fx_crack = max(fx_crack, fx_seam);
		fx_tilt += fx_tangents[i].xyz * fx_lean.x + cross(fx_axes[i].xyz, fx_tangents[i].xyz) * fx_lean.y;
	}
	if (edge < -R * 0.035 && !fx_keep_skin) { discard; }
	if (fx_bowl) {
		fx_lip = max(fx_lip, 1.0 - smoothstep(0.0, R * 0.16, max(edge + R * 0.035, 0.0)));
		fx_lip_wide = max(fx_lip_wide, 1.0 - smoothstep(R * 0.1, R * 0.5, max(edge + R * 0.035, 0.0)));
	}
	fx_soot = max(fx_soot, 1.0 - smoothstep(0.0, R * 0.65, max(edge, 0.0)));
	if (fx_v2 == 4) {
		// Issue 4048: blown glass breaks in a starred craze, not a char ring. Straight rays run out from the broken lip
		// at uneven lengths, with a few broken ring arcs between them, all in hull space so nothing swims with the view.
		float fx_ge = max(edge, 0.0) / R;
		float fx_gseed = fract(fx_mouths[i].w * 7.31 + float(i) * 0.618);
		float fx_gk = (atan(y, x) / 6.2831853 + 0.5) * 11.0 + fx_gseed * 3.0;
		float fx_gid = floor(fx_gk);
		float fx_gr = sqrt(plane2);
		float fx_gw = R * 0.03 + fx_px;
		float fx_gray = 1.0 - smoothstep(fx_gw * 0.4, fx_gw, abs(fract(fx_gk) - 0.5) * 0.5712 * fx_gr);
		float fx_glen = 0.28 + 0.6 * burnt_hash(vec3(fx_gid, fx_gseed, 1.7));
		fx_gray *= 1.0 - smoothstep(fx_glen * 0.6, fx_glen, fx_ge);
		float fx_grr = 0.16 + 0.22 * burnt_hash(vec3(fx_gid, fx_gseed, 4.3));
		float fx_garc = (1.0 - smoothstep(fx_gw * 0.4, fx_gw, abs(fx_ge - fx_grr) * R)) * step(0.48, burnt_hash(vec3(fx_gid, fx_gseed, 8.9)));
		fx_gcraze = max(fx_gcraze, max(fx_gray, fx_garc * 0.8) * (1.0 - smoothstep(0.55, 0.9, fx_ge)));
	}
}
"""
	var inside := """
float fx_surface_tone = 1.0 - fx_soot * 0.94 * clamp(fx_v2_soot, 0.0, 1.0);
// Issue 3019 run 2: the torn lip of a heavy wound is the ship's own skin, its grain and finish kept, darker and wet
// where it broke. No patch is laid over it.
// Run 8: only a little darker (r7's 0.45 drew a dark band, and with the plate's dark top a double black outline).
fx_surface_tone *= 1.0 - 0.15 * fx_lip;
// Run 3: matte, not glossy (a glossy lip caught the sun as a white bar, Neon look r2).
// Issue 4391: broken glass is never matte, so a Glasswright lip keeps its own gloss (its branch below frosts it).
if (fx_v2 != 4) { ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.7), fx_lip); }
// Issue 2966 r12 (Neon look r11, FIX FIRST 1: wet-mercury smears and an aliased white triangle on the bevel, apron
// and deck box round a breach). fx_breach buckles the plating out to 1.4 R and gives it fast-turning normals, while
// only a heavy wound's bowl lip went matte: the soot round a plain hole kept the hull's own gloss and metal, so its
// near-black buckled faces mirrored the sky and caught the key as white scanline glints. Burnt, buckled plate is dull:
// soot and buckle push it toward rough, less metallic iron, and geometric specular antialiasing (roughness rises where
// the normal turns within a pixel) covers the buckled ring. Plating away from a wound is unchanged (both terms 0).
vec3 fx_dn = fwidth(NORMAL);
if (fx_v2 == 0) {
	// Issue 2966 polish: Sunward torn tear lips char dark matte soot while the bent armor hinge keeps controlled
	// forged-iron metallic sheen (still widened by geometric specular AA so curved edges never sparkle white).
	float fx_bend_hinge = clamp(fx_buckle * (1.0 - fx_soot * 0.85), 0.0, 1.0);
	float fx_lip_char = smoothstep(0.18, 0.85, fx_soot);
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.62), fx_bend_hinge);
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.86), fx_lip_char);
	METALLIC = mix(METALLIC, max(METALLIC, 0.68), fx_bend_hinge * 0.65);
	METALLIC *= 1.0 - 0.72 * fx_lip_char;
	CLEARCOAT *= 1.0 - max(fx_soot, fx_buckle * 0.75);
	ROUGHNESS = mix(ROUGHNESS, sqrt(clamp(ROUGHNESS * ROUGHNESS + min(2.0 * dot(fx_dn, fx_dn), 0.35), 0.0, 1.0)), max(fx_buckle, fx_lip_char));
} else if (fx_v2 == 1) {
	// Issue 4391 (Playtest 8 note 008): the Directorate leaves no soot, so the shared matte below only bleached its navy
	// plate to chalky grey out to 1.6 R. Its bent plate stays metal with a satin sheen, and the torn collar darkens to
	// cool heat-blistered gunmetal instead.
	float fx_mer_lip = smoothstep(0.32, 1.0, fx_soot);
	float fx_mer_bend = clamp(fx_buckle * (1.0 - fx_mer_lip * 0.5), 0.0, 1.0);
	fx_surface_tone *= 1.0 - 0.52 * fx_mer_lip;
	ROUGHNESS = mix(ROUGHNESS, clamp(max(ROUGHNESS, 0.36), 0.36, 0.56), max(fx_mer_lip, fx_mer_bend * 0.65));
	METALLIC = mix(METALLIC, max(METALLIC, 0.58), fx_mer_bend * 0.45);
	METALLIC *= 1.0 - 0.18 * fx_mer_lip;
	CLEARCOAT *= 1.0 - 0.65 * fx_mer_lip;
	ROUGHNESS = mix(ROUGHNESS, sqrt(clamp(ROUGHNESS * ROUGHNESS + min(2.0 * dot(fx_dn, fx_dn), 0.35), 0.0, 1.0)), max(fx_buckle, fx_mer_lip));
} else if (fx_v2 == 4) {
	// Issue 4048 (Ryan, Dec 16 2026: the wounds "dont even look like it's related to the ship"): glass does not char.
	// Round a Glasswright hole the plating keeps its gloss, clearcoat and stained-glass light up to the broken lip.
	// Only a thin frosted stress band at the lip and the craze web change: vitreous, never chalk-matte.
	float fx_frost = smoothstep(0.62, 1.0, fx_soot);
	ROUGHNESS = mix(ROUGHNESS, clamp(ROUGHNESS, 0.16, 0.30), fx_frost);
	ROUGHNESS = mix(ROUGHNESS, 0.08, fx_gcraze * 0.7);
	METALLIC *= 1.0 - 0.6 * max(fx_frost, fx_gcraze);
	CLEARCOAT = max(CLEARCOAT, 0.5 * max(fx_frost, fx_gcraze));   // issue 4048: only where the source draws a coat
	// Geometric specular antialiasing still covers fast-turning buckled faces, so a facet never sparkles white.
	ROUGHNESS = mix(ROUGHNESS, sqrt(clamp(ROUGHNESS * ROUGHNESS + min(2.0 * dot(fx_dn, fx_dn), 0.35), 0.0, 1.0)), max(fx_buckle, fx_frost));
} else {
	float fx_matte = max(fx_soot, fx_buckle * 0.75);
	// Issue 4391: the heavy matte belongs to soot. Hullbreaker and older wounds (soot 1) are unchanged; the Chorus and
	// Eclipse (soot 0) keep their finish on the bent plate and only get a tight dark satin edge at the break.
	float fx_soot_k = clamp(fx_v2_soot, 0.0, 1.0);
	float fx_clean_lip = smoothstep(0.55, 1.0, fx_soot) * (1.0 - fx_soot_k);
	fx_surface_tone *= 1.0 - 0.38 * fx_clean_lip;
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.82), smoothstep(0.0, 0.5, fx_matte) * fx_soot_k);
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.52), fx_clean_lip);
	METALLIC *= 1.0 - (0.6 * fx_matte * fx_soot_k + 0.15 * fx_clean_lip);
	CLEARCOAT *= 1.0 - fx_matte;   // r12c: a lacquer coat would keep the mirror the matte took away
	ROUGHNESS = mix(ROUGHNESS, sqrt(clamp(ROUGHNESS * ROUGHNESS + min(2.0 * dot(fx_dn, fx_dn), 0.35), 0.0, 1.0)), fx_buckle);
}
// Run 7: no sheen right at the broken edge either (white 1 px speckle at grazing view on B21_11, Neon look r6).
SPECULAR *= 1.0 - 0.8 * fx_lip;
// Run 8: the curved skin round a heavy wound (B21_11's pod rim) loses its sheen at grazing view, where one pixel's
// normal swings past the sun and sparkled white (Neon look r7).
SPECULAR *= mix(1.0, smoothstep(0.06, 0.32, abs(dot(NORMAL, VIEW))), fx_lip_wide);
if (fx_kept > 0.0) {
	// Issue 3019 run 11: kept edge skin is the dark matte torn lip, never a lit ledge.
	ALBEDO *= 0.45;
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
	RIM = 0.0;
	CLEARCOAT = 0.0;
}
if (fx_wound_back > 0.0) {
	ALBEDO *= 0.22;
	SPECULAR = 0.0;
	ROUGHNESS = max(ROUGHNESS, 0.85);
}
// Run 6: the broken armour round it: dark open seams, and each loose plate leaning its own way, so the shell catches the
// light as broken fragments. The skin's own normal is bent, nothing is painted on.
if (!fx_back_face && (fx_crack > 0.0 || dot(fx_tilt, fx_tilt) > 0.0)) {
	// Run 8: a shaded chipped bevel, not ink (r7's 0.85 made every crack a pitch-black line).
	// Run 9: halfway back (r8's 0.55 times its 0.45 cap left about 25%, near invisible, Neon look r8).
	fx_surface_tone *= 1.0 - 0.72 * fx_crack;
	// A seam is a shadowed gap: no sheen in it (a rough seam spread the light and read as a pale outline).
	SPECULAR *= 1.0 - 0.9 * fx_crack;
	vec3 fx_lean_view = mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * (inverse(mat3(fx_hull_frame)) * fx_tilt));
	NORMAL = normalize(NORMAL + fx_lean_view);
	// Run 10 (Neon look r9: a white dashed seam above B21_11 wound 3): a leaning plate keeps the lip's grazing-sheen hold,
	// so a bent normal never swings a glossy seam into the sun.
	SPECULAR *= mix(1.0, smoothstep(0.06, 0.32, abs(dot(NORMAL, VIEW))), clamp(length(fx_tilt) / 0.08, 0.0, 1.0));
}
if (fx_weather > 0.0 && fx_v2 != 1) { fx_surface_tone *= 1.0 - fx_weather * (0.25 + 0.65 * burnt_hash(fx_hull_p * 1.7)); }
ALBEDO *= fx_surface_tone;
vec3 fx_glass_em = EMISSION;
EMISSION *= (1.0 - fx_soot) * clamp(fx_power, 0.0, 1.0) * fx_flick;
if (fx_v2 == 4 && !fx_back_face) {
	// Issue 4048: the stained glass keeps glowing right up to the fractured lip (no blackout circle round the hole).
	float fx_lipband = smoothstep(0.62, 1.0, fx_soot);
	EMISSION = fx_glass_em * (1.0 - smoothstep(0.9, 1.0, fx_soot)) * clamp(fx_power, 0.0, 1.0) * fx_flick;
	// Crazed ivory-pearl cross sections catch the light; a soft prism catch rides the broken edge at grazing view.
	// Issue 4048 R3 (Ryan, Order 18B: the wound "reads much brighter than the rest of the ship"): the craze is the
	// hull's own dim pearl and only partly covers the glass, and its prism catch is faint, never a white halo.
	ALBEDO = mix(ALBEDO, vec3(0.34, 0.37, 0.36), clamp(fx_gcraze * 0.42 + fx_lipband * 0.14, 0.0, 0.45) * (1.0 - fx_kept));
	float fx_gfres = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.0);
	vec3 fx_gprism = 0.5 + 0.5 * cos(6.2831853 * (vec3(0.0, 0.33, 0.67) + fx_gfres * 1.3 + fx_gcraze * 0.21));
	EMISSION += mix(interior_light, fx_gprism, 0.65) * max(fx_gcraze, fx_lipband * 0.5) * (0.004 + 0.025 * fx_gfres) * (1.0 - fx_kept) * mix(0.15, 1.0, clamp(fx_power, 0.0, 1.0));
}
if (fx_v2 == 4 || fx_v2 == 5) {
	// Colour stays on the cut lip. A broad sheen makes a pearl opening read flat and obsidian read lilac.
	// Issue 4048 R3: the Glasswright lip glow is a faint thread (Order 18B); Eclipse keeps its 0.12.
	// Issue 4557: on the hull's power like its lamps, so a dead piece keeps no lit lip.
	EMISSION += interior_light * smoothstep(0.83, 1.0, fx_soot) * (fx_v2 == 5 ? 0.12 : 0.015) * clamp(fx_power, 0.0, 1.0);
}
if (fx_scorch_count > 0) {
	// issue 484: soot black at the wound, heat-stained bronze further out, embers that cool with the torn faces
	float fx_sc = fx_scorch_at(fx_hull_p);
	// bench round 1: a strong bronze ring read as brown cardboard on a white hull; keep the stain faint and the soot dark
	// R416 / R420 (Wounds V2): the stain and soot follow the faction's soot weight (none on Chorus, Glasswrights, Eclipse)
	float fx_sw = clamp(fx_v2_soot, 0.0, 1.0);
	ALBEDO *= mix(vec3(1.0), vec3(0.80, 0.72, 0.70), smoothstep(0.0, 0.35, fx_sc) * fx_sw) * (1.0 - 0.9 * smoothstep(0.25, 0.75, fx_sc) * fx_sw);
	ROUGHNESS = mix(ROUGHNESS, 1.0, fx_sc * fx_sw);
	// Issue 4125: thin non-emissive straw -> purple -> blue heat-temper ring at fx_scorch_at 0.10..0.30, mixed toward
	// 0.10..0.20 linear weighted by METALLIC (never multiplied on dark F0=0.01 steel) with roughness capped at 0.45.
	float fx_tm_in = smoothstep(0.08, 0.14, fx_sc) * (1.0 - smoothstep(0.26, 0.34, fx_sc));
	float fx_tm_t = clamp((fx_sc - 0.10) / 0.20, 0.0, 1.0);
	vec3 fx_tm_col = fx_tm_t < 0.5
		? mix(vec3(0.20, 0.16, 0.10), vec3(0.16, 0.10, 0.17), fx_tm_t * 2.0)
		: mix(vec3(0.16, 0.10, 0.17), vec3(0.10, 0.13, 0.19), (fx_tm_t - 0.5) * 2.0);
	// Issue 4391: a Directorate wound leaves no soot, but its bare metal still tempers with the heat.
	float fx_tm_w = fx_v2 == 1 ? 0.85 : fx_sw;
	float fx_tm_m = fx_tm_in * fx_tm_w * clamp(METALLIC, 0.0, 1.0);
	ALBEDO = mix(ALBEDO, fx_tm_col, fx_tm_m * 0.75);
	ROUGHNESS = mix(ROUGHNESS, min(ROUGHNESS, 0.45), fx_tm_m);
	// Issue 3047: the plating itself never glows. Its old embers lit whole cubes of a 3D hash grid in flat rim colour,
	// cut by the hull into blocky orange patches (sin hash clusters on big coordinates). The heat lives on the real torn
	// faces (fx_death SLAG lip), so the plating keeps only its soot and heat stain round the wound.
}
// Mirrored ship models reverse raster winding; keep their outside as the outside.
if (fx_back_face) {
	ALBEDO = vec3(0.0); METALLIC = 0.0; SPECULAR = 0.0; ROUGHNESS = 1.0;
	RIM = 0.0; CLEARCOAT = 0.0; SSS_STRENGTH = 0.0; BENT_NORMAL_MAP = vec3(0.5, 0.5, 1.0); BACKLIGHT = vec3(0.0);
	vec3 section = fx_hull_p / max(fx_burnt_cell, vec3(0.001));
	float depth = section_depth(rupture_depth_plane, fx_hull_p, fx_inner_depth);
	vec4 finish;
	mat3 roles = mat3(interior_hardware[2], interior_roles[1], interior_roles[2]);
	vec3 pigment = section_colour(section, depth, 0, roles, interior_cut, interior_light_depth, interior_wall_max, finish);
	float opening = max(fx_near, step(0.00001, dot(rupture_depth_plane.xyz, rupture_depth_plane.xyz)));
	ALBEDO = pigment * mix(0.26, 1.0, opening);
	ROUGHNESS = mix(0.95, interior_roughness, finish.y * opening);
	METALLIC = (fx_organic || fx_v2 == 4) ? 0.0 : 0.38 * opening;
	SPECULAR = 0.36 * finish.x * opening;
	AO = finish.x;
	EMISSION = vec3(0.0);
	if (fx_organic) {
		// Keep the Chorus liner's dry rib and umber fibre finish, sourced from the same kit palette.
		float rib = 1.0 - smoothstep(0.02, 0.065, abs(fract(section.y * 0.65) - 0.5));
		float beam = 1.0 - smoothstep(0.015, 0.045, abs(fract(section.z * 0.5) - 0.5));
		float fibre = pow(abs(sin(section.x * 6.0 + sin(section.y * 3.0))), 8.0);
		vec3 liner = mix(mix(interior_cut[2], interior_cut[0], fibre), interior_cut[1], rib * 0.7);
		float live = fx_v2 >= 0 ? fx_near : 0.0;
		ALBEDO = interior_roles[0] * (0.45 + 0.55 * max(rib, beam)) * live;
		ROUGHNESS = mix(1.0, 0.25, live);
		SPECULAR = 0.4 * live;
		AO = 1.0;
		EMISSION = mix(liner, interior_roles[0] * 0.03 + interior_light * 0.01, live);
	} else if (fx_v2 == 0 || fx_v2 == 2) {
		if (plate_on) {
			// Issue 2966 r6: the back of a torn plate is the same iron as its face, not a painted section layer; it
			// darkens into the opening's depth and keeps no glowing cells.
			vec3 fx_bn = NORMAL;
			float fx_pr = 0.8;
			ALBEDO = plate_forged(fx_hull_p, fx_hull_n, VERTEX, fx_bn, fx_pr) * mix(0.55, 1.0, 1.0 - depth * 0.6);
			NORMAL = fx_bn;
			// Issue 2966 r8: dull forged iron, like the torn lip (fx_shaders.gd plate_forged)
			ROUGHNESS = fx_pr;
			METALLIC = 0.4;
			SPECULAR = 0.35;
			AO = mix(1.0, 0.6, depth);
		} else {
			float ember = smoothstep(0.982, 1.0, burnt_hash(floor(section * 23.0)));
			EMISSION += section_light(interior_light, ember, 0.055) * clamp(fx_power, 0.0, 1.0);
		}
	} else if (fx_v2 == 4) {
		// Issue 4048: inner face of broken blown glass keeps a clean vitreous pearl-glass sheen instead of matte grey.
		float fx_gw_bfr = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.5);
		ALBEDO = mix(ALBEDO, interior_roles[0] * mix(0.62, 0.92, finish.x), 0.45 * opening);
		ROUGHNESS = mix(0.32, 0.14, opening);
		SPECULAR = (0.58 + 0.24 * fx_gw_bfr) * finish.x * opening;
		EMISSION += interior_light * fx_gw_bfr * 0.025 * opening * mix(0.15, 1.0, clamp(fx_power, 0.0, 1.0));   // R3 (Order 18B): faint
	}
}
"""
	# A write of zero still flags SSS in the renderer, multiplying the PSOs for every
	# already-instanced mesh. Only zero the back face when the source actually writes SSS.
	if not source.contains("SSS_STRENGTH"):
		inside = inside.replace(" SSS_STRENGTH = 0.0;", "")
	# Issue 4341: only reset BENT_NORMAL_MAP on back faces when the source uses bent normals,
	# so non-bent-normal hulls never define BENT_NORMAL_MAP_USED in Forward+.
	if not source.contains("BENT_NORMAL_MAP"):
		inside = inside.replace(" BENT_NORMAL_MAP = vec3(0.5, 0.5, 1.0);", "")
	# Issue 2966 r12c / 4979: only emit clearcoat, backlight and rim damage modifiers/resets when the source writes them.
	if not source.contains("CLEARCOAT"):
		inside = inside.replace("\tCLEARCOAT *= 1.0 - max(fx_soot, fx_buckle * 0.75);\n", "")
		inside = inside.replace("\tCLEARCOAT *= 1.0 - 0.65 * fx_mer_lip;\n", "")
		inside = inside.replace(GLASS_COAT_LINE, "")
		inside = inside.replace("\tCLEARCOAT *= 1.0 - fx_matte;   // r12c: a lacquer coat would keep the mirror the matte took away\n", "")
		inside = inside.replace("\tCLEARCOAT = 0.0;\n", "")
		inside = inside.replace(" CLEARCOAT = 0.0;", "")
	if not source.contains("BACKLIGHT"):
		inside = inside.replace(" BACKLIGHT = vec3(0.0);", "")
	if not (source.contains("RIM =") or source.contains("RIM +=") or source.contains("RIM *=")):
		inside = inside.replace("\tRIM = 0.0;\n", "")
		inside = inside.replace("RIM = 0.0; ", "")
		inside = inside.replace("RIM = 0.0;", "")
	if fixed_wreck:
		inside = inside.replace(" * fx_flick", "")
	if source.contains("stage_stone"):   # issue 4843: the trial's dead glass keeps no lit craze either
		inside = SHD.patch(inside, "mix(0.15, 1.0, clamp(fx_power, 0.0, 1.0))", "clamp(fx_power, 0.0, 1.0)")
	if heated:
		inside = SHD.patch(inside, INSIDE_BACK_FACE, SURFACE.HEAT_APPLY.strip_edges() + "\n" + INSIDE_BACK_FACE)   # issue 4355
	var LYS = FX_LAYERS.mod("scorch")
	if LYS != null:   # issue 2419 scorch layer (off: unchanged)
		inside = LYS.hull_inside(inside)
		code = LYS.hull_funcs(code)
	if fixed_wreck:
		# Last write on both sides, including the Chorus back-face liner.
		inside += "\nif (cold_debris) { EMISSION = vec3(0.0); }\n"
	code = _inject(code, "fragment", soot, inside)
	if disable_fog and not code.contains("fog_disabled"):
		code = code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode fog_disabled;")
	_dmg_code[key] = code
	return code


# Issue 2966 r8 (Neon look r7, FIX FIRST 1): a painted Sunward or Glasswright wreck keeps the live plating's shader
# (fx_death.gd _prepare_wreck_surface), which never carried the fixed wreck's back-face depth line, so back-to-back
# plates still drew black bands on the bow. The same live shader with that one line, shared per source shader.
const _BACK_FACE_MARK := "bool fx_back_face = FRONT_FACING == fx_mirrored;\n"
static var _wreck_copy := {}   # not GPU: live shader code -> its wreck copy's code
static func wreck_copy_shader(shader: Shader) -> Shader:
	if shader == null: return shader
	var code := shader.code
	if not code.contains(_BACK_FACE_MARK) or code.contains("DEPTH = FRAGCOORD.z"): return shader
	if not _wreck_copy.has(code):
		_wreck_copy[code] = code.replace(_BACK_FACE_MARK, _BACK_FACE_MARK + "DEPTH = FRAGCOORD.z * (fx_back_face ? %s : 1.0);\n" % BACK_FACE_DEPTH)
	return shared_shader(_wreck_copy[code], "wreck paint copy " + str(code.hash()))


# Issue 4979: opt-in hull lighting feature bitmask (0 omits RIM, CLEARCOAT, BACKLIGHT and ANISOTROPY writes).
const FEAT_NONE := 0
const FEAT_RIM := 1
const FEAT_COAT := 2
const FEAT_BACK := 4
const FEAT_ANISO := 8
const PROD_FEATURES := [FEAT_NONE, FEAT_RIM, FEAT_COAT, FEAT_RIM | FEAT_COAT, FEAT_RIM | FEAT_BACK, FEAT_RIM | FEAT_COAT | FEAT_BACK]
const RIM_MARK := "\t// hull_hook_rim\n"
const ANISO_MARK := "\t// hull_hook_aniso\n"
const COAT_MARK := "\t// hull_hook_coat\n"
const BACK_MARK := "\t// hull_hook_back\n"
const STAGE_MARK := "\t// hull_hook_living\n"
const FEAT_HOOKS := [
	[FEAT_RIM, "RIM =", RIM_MARK, "\tRIM = hull_rim; RIM_TINT = hull_rim_tint;\n"],
	[FEAT_ANISO, "ANISOTROPY =", ANISO_MARK, "\tif (hull_aniso > 0.0) { ANISOTROPY = hull_aniso; ANISOTROPY_FLOW = vec2(1.0, 0.0); }\n"],
	[FEAT_COAT, "CLEARCOAT =", COAT_MARK, "\tif (hull_coat > 0.0) { CLEARCOAT = hull_coat_here; CLEARCOAT_ROUGHNESS = hull_coat_rough; }\n"],
	[FEAT_BACK, "BACKLIGHT =", BACK_MARK, "\tBACKLIGHT = hull_back.rgb;\n"],
]


static func _has_color(c: Color) -> bool:
	return c.r > 0.0 or c.g > 0.0 or c.b > 0.0


static func feature_suffix(mask: int) -> String:
	var s := ("r" if (mask & FEAT_RIM) != 0 else "") + ("c" if (mask & FEAT_COAT) != 0 else "") + ("b" if (mask & FEAT_BACK) != 0 else "") + ("a" if (mask & FEAT_ANISO) != 0 else "")
	return "" if s.is_empty() else "_" + s


static func _effective_rim(m: BaseMaterial3D, allow_live := true) -> Vector2:
	if m == null:
		return Vector2.ZERO
	var rim := m.rim if m.rim_enabled else 0.0
	var tint := m.rim_tint
	if allow_live:
		var floor_pair := SURFACE.rim_floor_for(m)
		if floor_pair.size() >= 2:
			rim = maxf(rim, float(floor_pair[0]))
			tint = maxf(tint, float(floor_pair[1]))
	return Vector2(rim, tint)


static func feature_mask(m: BaseMaterial3D, living := {}, allow_live := true) -> int:
	if m == null: return FEAT_NONE
	var coat: float = float(living["hull_coat"]) if living.has("hull_coat") else (m.clearcoat if m.clearcoat_enabled else 0.0)
	var eff_rim := _effective_rim(m, allow_live).x
	return (FEAT_RIM if eff_rim > 0.0 else 0) | (FEAT_COAT if coat > 0.0 else 0) \
		| (FEAT_BACK if m.backlight_enabled and _has_color(m.backlight) else 0) | (FEAT_ANISO if m.anisotropy_enabled and m.anisotropy > 0.0 else 0)


static func _param_mask(mat: ShaderMaterial) -> int:
	var rim: Variant = mat.get_shader_parameter("hull_rim")
	var coat: Variant = mat.get_shader_parameter("hull_coat")
	var back: Variant = mat.get_shader_parameter("hull_back")
	var aniso: Variant = mat.get_shader_parameter("hull_aniso")
	return (FEAT_RIM if (rim is float or rim is int) and float(rim) > 0.0 else 0) \
		| (FEAT_COAT if (coat is float or coat is int) and float(coat) > 0.0 else 0) \
		| (FEAT_BACK if back is Color and _has_color(back as Color) else 0) \
		| (FEAT_ANISO if (aniso is float or aniso is int) and float(aniso) > 0.0 else 0)


static func _apply_features(code: String, mask: int) -> String:
	for row in FEAT_HOOKS:
		if (mask & int(row[0])) != 0 and not code.contains(str(row[1])) and code.contains(str(row[2])):
			code = SHD.patch(code, str(row[2]), str(row[3]) + str(row[2]))
	return code


static func exterior_code(see_through := false, bent := false, feat := FEAT_NONE) -> String:
	var base := exterior_bent_normal_code(see_through) if bent else (exterior_alpha_code() if see_through else EXTERIOR)
	if feat == FEAT_NONE: return base
	var key := "ext_%d_%d_%d" % [int(see_through), int(bent), feat]
	if not _ext_codes.has(key): _ext_codes[key] = _apply_features(base, feat)
	return _ext_codes[key]


# Issue 4355: the intact hull drawn by the damaged hull's own shader text (render/look_hull_surface.gd wrap): the fog mode of
# the material it stands in for, and the damage shader's correction for a hull fitted with a mirrored scale.
static func intact_code(bent: bool, feat := FEAT_NONE) -> String:
	var code := SHD.patch(exterior_code(false, bent, feat), "render_mode cull_disabled;", "render_mode cull_disabled, fog_disabled;")
	return SHD.patch(code, "void fragment() {", "void fragment() {\n\tif (determinant(mat3(MODEL_MATRIX)) < 0.0) { NORMAL = -NORMAL; }")


# Issue 4843 (VS_STAGE1_LIGHT=1, off by default): the living surfaces of render/look_hull_surface.gd STAGE, laid into EXTERIOR's text.
# An intact skin also takes fx_power, as the damage shader does for hull and parts alike, so the copy a wreck piece wears goes dark
# (fx_death.gd _wreck_power_off looks for that uniform). Any other surface, and every surface with the trial off, gets its text back.
const STAGE_POWER := "uniform float fx_power = 1.0;\n"
static var _sss_configured: bool = false   # not GPU: process-local flag


static func _ensure_sss_settings() -> void:
	if _sss_configured:
		return
	_sss_configured = true
	if DisplayServer.get_name() == "headless":
		return
	if RenderingServer.get_current_rendering_method() != "forward_plus":
		return
	RenderingServer.sub_surface_scattering_set_quality(RenderingServer.SUB_SURFACE_SCATTERING_QUALITY_HIGH)
	RenderingServer.sub_surface_scattering_set_scale(0.35, 0.01)


static func _masked_sss_code(code: String, faction: String, intact: bool) -> String:
	var body: String = str(SURFACE.SSS_GLSL.get(faction, ""))
	if body.is_empty():
		return code
	var need_power := not code.contains(STAGE_POWER)
	code = SHD.patch(code, SURFACE.SURFACE_GLSL, SURFACE.SURFACE_GLSL + SURFACE.SSS_UNIFORM + (STAGE_POWER if need_power else ""))
	code = SHD.patch(code, STAGE_MARK, STAGE_MARK + body)
	var em_power := "\tEMISSION *= clamp(fx_power, 0.0, 1.0);\n"
	if intact and not code.contains(em_power):
		code = SHD.patch(code, "* hull_emission_energy;\n", "* hull_emission_energy;\n" + em_power)
	return code


static func _stage_code(code: String, m: BaseMaterial3D, intact: bool) -> String:
	if not (SURFACE.stage1() and SURFACE.enabled() and SURFACE.qualifies(m)):
		return code
	var own: Array = SURFACE.STAGE.get(m.get_meta("look_hull", ""), ["", "", ""])
	code = SHD.patch(code, SURFACE.SURFACE_GLSL, SURFACE.SURFACE_GLSL + str(own[0]) + (STAGE_POWER if intact else ""))
	code = SHD.patch(code, STAGE_MARK, STAGE_MARK + str(own[1]))
	return SHD.patch(code, "* hull_emission_energy;\n", "* hull_emission_energy;\n" + str(own[2]) + ("\tEMISSION *= clamp(fx_power, 0.0, 1.0);\n" if intact else ""))


static func intact_material(src: BaseMaterial3D) -> ShaderMaterial:
	return _exterior(src, true)


# Issue 4396: read a loose piece's grain and micro-materials in the frame of the part it came from, so a wreck section or a popped
# plate wears the very tiles it wore on the hull. to_part takes the piece's own mesh space to the part's. normal_to_part does the
# same for its normals: the transpose of the basis that took the part to the piece. The shader takes the tangents back with it
# too, which is exact for any turn, mirror and even scale.
static func set_part_space(mat: ShaderMaterial, to_part: Transform3D, normal_to_part: Basis) -> void:
	mat.set_shader_parameter("wreck_part_space", true)
	mat.set_shader_parameter("wreck_to_part", to_part)
	mat.set_shader_parameter("wreck_normal_to_part", normal_to_part)


# Issue 4396: true when roughness, metal and AO all read one texture (every ship glb packs them so), which EXTERIOR then reads once.
static func _packed(m: BaseMaterial3D) -> bool:
	if m is ORMMaterial3D or not m.ao_enabled or m.roughness_texture == null:
		return false
	return m.roughness_texture == m.metallic_texture and m.roughness_texture == m.ao_texture


static func _exterior(src: Material, intact := false, allow_live := true) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	var m := src as BaseMaterial3D
	# The glTF importer gives an alphaMode BLEND material TRANSPARENCY_ALPHA_DEPTH_PRE_PASS,
	# so every transparency mode except DISABLED must carry its alpha into the damage shader.
	var see_through := m != null and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	var has_bent_normal := m != null and m.bent_normal_enabled and m.bent_normal_texture != null
	# Issue 4355 / 4979: compute living surface params first so effective hull_coat drives compile-time feature selection.
	var detail_mean: float = float(GRAIN_MEANS.get(m.detail_albedo.resource_path, -1.0)) if m != null and m.detail_albedo != null else -1.0
	var living: Dictionary = SURFACE.params(m, detail_mean) if m != null else {}
	var feat := feature_mask(m, living, allow_live)
	var ext_code := intact_code(has_bent_normal, feat) if intact else exterior_code(see_through, has_bent_normal, feat)
	var ext_label := ("hull_surface_intact_bent" if has_bent_normal else "hull_surface_intact") if intact else (
		("exterior_alpha_bent_normal" if see_through else "exterior_bent_normal") if has_bent_normal else (
		"exterior_alpha" if see_through else "exterior"))
	ext_label += feature_suffix(feat)
	# Issue 5370: standalone Forward+ masked PBR-SSS for Chorus and Glasswrights ONLY, decoupled from VS_STAGE1_LIGHT.
	var sss_fac := SURFACE.sss_faction(m) if allow_live else ""
	var sss_path := SURFACE.sss_mask_path(m) if not sss_fac.is_empty() else ""
	var sss_tex: Texture2D = SURFACE.load_sss_mask(sss_path) if not sss_path.is_empty() else null
	if not (sss_tex != null and sss_fac == "chorus"):
		var staged := _stage_code(ext_code, m, intact)   # issue 4843
		if staged != ext_code:
			ext_code = staged
			ext_label += "_stage1_" + str(m.get_meta("look_hull", ""))
	if sss_tex != null:
		ext_code = _masked_sss_code(ext_code, sss_fac, intact)
		ext_label += "_sss_" + sss_fac
		_ensure_sss_settings()
	mat.shader = shared_shader(ext_code, ext_label)
	if sss_tex != null:
		mat.set_shader_parameter("sss_mask", sss_tex)
	if m == null: return mat
	var eff_rim := _effective_rim(m, allow_live)
	for pair in [["albedo", m.albedo_color], ["uv_scale", m.uv1_scale], ["uv_offset", m.uv1_offset],
		["roughness", m.roughness], ["metallic", m.metallic], ["specular", m.metallic_specular],
		["normal_scale", m.normal_scale], ["has_normal", m.normal_enabled], ["has_orm", m is ORMMaterial3D],
		["vertex_color", m.vertex_color_use_as_albedo], ["rim", eff_rim.x], ["rim_tint", eff_rim.y],
		["ao_light", m.ao_light_affect], ["emission_multiply", m.emission_operator == BaseMaterial3D.EMISSION_OP_MULTIPLY]]:
		mat.set_shader_parameter("hull_" + pair[0], pair[1])
	mat.set_shader_parameter("hull_emission_color", m.emission if m.emission_enabled else Color.BLACK)
	if m.detail_enabled and m.uv2_triplanar and m.detail_albedo != null and m.detail_normal != null:   # issue 1777
		mat.set_shader_parameter("hull_detail", true)
		mat.set_shader_parameter("hull_detail_albedo", m.detail_albedo)
		mat.set_shader_parameter("hull_detail_normal", m.detail_normal)
		mat.set_shader_parameter("hull_detail_scale", m.uv2_scale)
		mat.set_shader_parameter("hull_detail_sharpness", m.uv2_triplanar_sharpness)
	if m.anisotropy_enabled: mat.set_shader_parameter("hull_aniso", m.anisotropy)
	if m.clearcoat_enabled:
		mat.set_shader_parameter("hull_coat", m.clearcoat)
		mat.set_shader_parameter("hull_coat_rough", m.clearcoat_roughness)
	living.merge(SURFACE.hybrid_params(m))   # issue 4396: the faction's micro-materials, on a hull that opts in (empty otherwise)
	for key in living:
		mat.set_shader_parameter(key, living[key])
	# subsurface scattering is not mirrored (small at 0.25, and the burnt pass sets its own); a wounded Chorus keeps its
	# backlight and coat
	if m.backlight_enabled: mat.set_shader_parameter("hull_back", m.backlight)
	mat.set_shader_parameter("hull_emission_energy", m.emission_energy_multiplier)
	var textures := {"color": BaseMaterial3D.TEXTURE_ALBEDO, "normal": BaseMaterial3D.TEXTURE_NORMAL,
		"orm": BaseMaterial3D.TEXTURE_ORM, "rough": BaseMaterial3D.TEXTURE_ROUGHNESS,
		"metal": BaseMaterial3D.TEXTURE_METALLIC}
	if m.ao_enabled: textures["ao"] = BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION
	if m.emission_enabled: textures["emission"] = BaseMaterial3D.TEXTURE_EMISSION
	for key in textures:
		var tex := m.get_texture(textures[key])
		if tex != null: mat.set_shader_parameter("hull_" + key, tex)
	if _packed(m): mat.set_shader_parameter("hull_packed", true)
	for pair in [["rough", m.roughness_texture_channel], ["metal", m.metallic_texture_channel], ["ao", m.ao_texture_channel]]:
		var channel := Vector4.ZERO
		if int(pair[1]) < 4: channel[int(pair[1])] = 1.0
		else: channel = Vector4(0.333333, 0.333333, 0.333333, 0.0)
		mat.set_shader_parameter("hull_" + pair[0] + "_channel", channel)
	if has_bent_normal:
		mat.set_shader_parameter("hull_has_bent_normal", true)
		mat.set_shader_parameter("hull_bent_normal", m.bent_normal_texture)
	# issue 3020 r3: a wounded hull keeps LOOK.ao_floor's floor under its baked AO (the same channel mask trick)
	if m.ao_enabled and m.has_meta("look_ao_floor"):
		mat.set_shader_parameter("hull_ao_channel", LOOK.ao_floor_mask(m.ao_texture_channel, float(m.get_meta("look_ao_floor"))))
	return mat


static func _inject(code: String, method: String, start: String, finish: String) -> String:
	var re := RegEx.new()
	re.compile("void\\s+" + method + "\\s*\\(\\s*\\)\\s*\\{")
	var found := re.search(code)
	if found == null:
		return code + "\nvoid " + method + "() {\n" + start + finish + "\n}\n"
	var a := found.get_end()
	var b := a
	var depth := 1
	while b < code.length() and depth > 0:
		if code[b] == "{": depth += 1
		elif code[b] == "}": depth -= 1
		b += 1
	return code.substr(0, a) + start + code.substr(a, b - a - 1) + finish + code.substr(b - 1)


static func interior_material(mat: Material) -> bool:
	if mat != null and mat.has_meta("fx_hull_source"): mat = mat.get_meta("fx_hull_source")
	return mat != null and bool(mat.get_meta("fx_authored_interior", false))


# Stage 7's glTF packs AO, roughness and metal in R, G and B, respectively.
static func interior_orm(m: BaseMaterial3D) -> Texture2D:
	if m is ORMMaterial3D:
		return m.orm_texture
	if m.roughness_texture != null: return m.roughness_texture
	if m.metallic_texture != null: return m.metallic_texture
	return m.ao_texture if m.ao_enabled else null


# R416 5.3 (issue 1741, Wounds V2): the shared interior shader (fx_shaders INTERIOR) for one authored inside surface,
# with the source's own colour and glow kept underneath. It keeps the source as fx_hull_source, so interior_material()
# still knows it for an inside surface. wreck 1: a dead hull's piece (every surface open, settled into the wreck look).
# Issue 2966 r7: the INTERIOR source for a live room, or for a wreck room with the back-face depth line.
static func interior_code(wreck_room: bool) -> String:
	return SHD.INTERIOR.replace(SHD.WRECK_BACK_MARK, SHD.WRECK_BACK_LINES) if wreck_room else SHD.INTERIOR


static func interior_material_v2(src: Material, frame: Transform3D, mouths: Dictionary, wv: Dictionary, L: float, wreck := 0.0) -> ShaderMaterial:
	# Issue 2966 r7 (Neon look r6, FIX FIRST 2): the death power-down hands the wreck fx.dark_interior's copy (emission
	# off), so the lamp lenses never bound base_em_tex or fixture_floor. Read the lit source; the shader does the dimming.
	if src != null and src.has_meta("fx_lit_source"):
		src = src.get_meta("fx_lit_source")
	if src != null and src.has_meta("fx_hull_source"):
		src = src.get_meta("fx_hull_source")
	var m := ShaderMaterial.new()
	# Issue 2966 r7 (Artoo on PR 3028): only a wreck room (wreck > 0, or a wreck piece with no mouths) pushes its back
	# faces behind in depth; a live breach room keeps early depth (no DEPTH write in its shader).
	var wreck_room := wreck > 0.0 or int(mouths.get("count", 0)) < 0
	m.shader = shared_shader(interior_code(wreck_room), "interior v2 wreck" if wreck_room else "interior v2")
	var rl := interior_role(src)
	m.set_shader_parameter("role", int(rl[0]))
	m.set_shader_parameter("trusted", bool(rl[1]))
	m.set_shader_parameter("section_role", _section_role(src))
	if src != null and int(wv.get("kind", 0)) == 3:
		# The role table groups several organic parts under "organ". Keep the authored zone for their finish.
		var zone := _interior_zone(src).to_lower()
		var structure := 0
		if "septum" in zone or "membrane" in zone:
			structure = 1
		elif "gland" in zone or "vat" in zone or "brood" in zone or "sac" in zone:
			structure = 2
		elif "vein" in zone or "vessel" in zone:
			structure = 3
		m.set_shader_parameter("rupture_structure", structure)
	if src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		# Issue 4108: an offline LOOK.hull()-baked interior keeps its raw pre-bake albedo, metallic and
		# emission multiplier in meta "look_raw" so breach interior shading matches unbaked scenes identically.
		var raw_meta: Variant = b.get_meta("look_raw") if b.has_meta("look_raw") else {}
		var raw: Dictionary = raw_meta if raw_meta is Dictionary else {}
		m.set_shader_parameter("base_albedo", raw.get("ac", b.albedo_color))
		if b.albedo_texture != null:
			m.set_shader_parameter("base_tex", b.albedo_texture)
			m.set_shader_parameter("stock_trim", bool(rl[1]) and b.has_meta("fx_open_bay_trim") and bool(b.get_meta("fx_open_bay_trim")))
		m.set_shader_parameter("base_rough", b.roughness)
		m.set_shader_parameter("base_metal", float(raw.get("me", b.metallic)))
		# Fable review B3: the trim's own maps are read, not dropped (glTF packs occlusion, roughness, metal in one map)
		if bool(raw.get("ne", b.normal_enabled)) and b.normal_texture != null:
			m.set_shader_parameter("base_normal", b.normal_texture)
			m.set_shader_parameter("has_normal", true)
		var orm := interior_orm(b)
		if orm != null:
			m.set_shader_parameter("base_orm", orm)
			m.set_shader_parameter("has_orm", true)
		if b.emission_enabled:
			m.set_shader_parameter("base_emission", b.emission)
			m.set_shader_parameter("base_emission_energy", float(raw.get("ee", b.emission_energy_multiplier)))
			if b.emission_texture != null:
				m.set_shader_parameter("base_em_tex", b.emission_texture)
				# Issue 2966 r6/r2: an open-bay kit keeps HDR glow on its modelled lamp lenses (section_role 0) and core
				# (role 2), while machinery/console conduit strips (section_role 4) keep a subtle non-HDR emergency floor
				# (0.35, lamp_hdr 1.0) so consoles and power trunks read warmly without neon washout. R420's 0.25 cap no
				# longer binds interior strip glow (R555, issue 3097 removed the interior brightness clamps); the floor is a
				# look value chosen by eye, not a cap.
				if bool(rl[1]) and bool(b.get_meta("fx_open_bay_trim", false)) and int(rl[0]) in [0, 2]:
					var srole := _section_role(src)
					var zone := _interior_zone(src)
					if wreck > 0.0 and int(wv.get("kind", 0)) == 1:
						# Only a mapped kit lens can relight on a Meridian wreck.
						var lens := zone == "directorate_lens" and int(rl[0]) == 0 and srole == 0
						m.set_shader_parameter("fixture_floor", FIXTURE_FLOOR if lens else 0.0)
						m.set_shader_parameter("lamp_hdr", 1.0)
					elif int(rl[0]) == 2:
						m.set_shader_parameter("fixture_floor", FIXTURE_FLOOR)
					elif srole == 0:
						var service := zone in ["directorate_lens", "gw_in_light", "work_lamp", "violet_bus"]
						var hdr_lamp := not service and (zone == "vigil_lamp" or zone.ends_with("_inside_lamp"))
						if hdr_lamp:
							m.set_shader_parameter("fixture_floor", FIXTURE_FLOOR)
							m.set_shader_parameter("lamp_hdr", LAMP_HDR)
						elif service:
							m.set_shader_parameter("fixture_floor", FIXTURE_FLOOR)
							m.set_shader_parameter("lamp_hdr", 1.0)
						else:
							m.set_shader_parameter("fixture_floor", 0.0)
							m.set_shader_parameter("lamp_hdr", 1.0)
					elif srole == 4:
						m.set_shader_parameter("fixture_floor", 0.35)
						m.set_shader_parameter("lamp_hdr", 1.0)
	m.set_shader_parameter("tri_scale", 1.0 / maxf(L * 0.012, 1e-3))
	m.set_shader_parameter("wound_v2", int(wv.get("kind", 0)))
	for key in ["scorch_col", "rim_metal"]:
		var v = wv.get(key)
		if v is Array and (v as Array).size() >= 3:
			m.set_shader_parameter("v2_" + key, Vector3(float(v[0]), float(v[1]), float(v[2])))
	var profile: Dictionary = wv.get("interior", {})
	RUPTURE.bind_interior(m, profile)
	RUPTURE.bind_tissue(m, RUPTURE.palette(profile) if RUPTURE.enabled() else {}, "v2_")
	m.set_shader_parameter("v2_bone", RUPTURE.role_rgb(profile, "bone"))
	m.set_shader_parameter("v2_organ", RUPTURE.role_rgb(profile, "tendon"))
	m.set_shader_parameter("v2_interior_lift", RUPTURE.role_rgb(profile, "deck" if int(wv.get("kind", 0)) == 4 else "wall"))
	m.set_shader_parameter("v2_interior_accent", RUPTURE.light_rgb(profile))
	var cut: Dictionary = profile.get("cut", {})
	m.set_shader_parameter("v2_rough", float(cut.get("roughness", 0.6)))
	m.set_shader_parameter("cavity_light", Vector2(float(cut.get("shadow_fill", 0.0)), float(cut.get("bounce", 0.0))))
	m.set_shader_parameter("v2_soot", float(wv.get("soot_weight", 1.0)))
	m.set_shader_parameter("v2_wreck_soot", float(wv.get("wreck_soot", 0.3)))
	m.set_shader_parameter("v2_wall_max", float(profile.get("wall_max", 0.11)))
	m.set_shader_parameter("fx_wreck", wreck)
	if wreck > 0.0:
		mouths = {"count": -1}
	set_interior_pose(m, frame, mouths)
	if src != null:
		m.set_meta("fx_hull_source", src)
	return m


# Fable review B3: an inside surface's role for the interior shader, [role, trusted]: 0 wall (deck, frame, machinery),
# 1 bone, 2 core, 3 glass, 4 organ or gland. A surface from the Interior Kit V2 (PR 1763) names its role in the glTF
# material extras (interior_role), and its colour came from the faction role table, so it is trusted and kept; an older
# surface is read from its name and light, and only its texture's light and dark are kept. Godot does not import glTF
# material extras, so _authored copies the role from the hull contract's interior_roles {material name: role} as meta.
# Issue 2966 r6: share of a modelled lamp lens or core's own emission kept on a powered-down wreck.
# Issue 2966 r8 (Neon look r7: lamps still dark): 0.22 of the lamp's 0.34 was 0.075, under what reads at camera 26; 0.45
# keeps it faint (0.15, inside R420's 0.25 for a non-core light) but seen, now that the lens stands proud of its bezel.
# Issue 2966 r9 (Neon look r8: still no lamp reads on the wreck): 0.72 of the lamp's 0.34 is 0.245, at R420's 0.25 cap
# for a non-core light, and the kit now also hangs lamps on the bay walls, facing across the room.
const FIXTURE_FLOOR := 0.72
# Issue 2966 r10b (Board, Dec 6: R420's 0.25 does not bind the wreck lamps under R556/R555; flash comfort still holds):
# the r10 lens under the battle key read lit tan (sRGB 211, 173, 151), not lit. A lamp lens is now a small steady HDR
# light like the core: this scales its own emission (0.34 x 0.72 floor on a wreck), no pulse, so nothing flashes.
const LAMP_HDR := 6.0
const INTERIOR_ROLES := {"bone": 1, "core": 2, "glass": 3, "glass_strut": 3, "organ": 4, "gland": 4}


static func _interior_zone(src: Material) -> String:
	var extras = src.get_meta("extras", {})
	var fallback = extras.get("interior_zone", src.resource_name) if extras is Dictionary else src.resource_name
	return str(src.get_meta("interior_zone", fallback))


static func interior_role(src: Material) -> Array:
	if src == null:
		return [0, false]
	var ex = src.get_meta("extras", {})
	var named := str(src.get_meta("interior_role", ex.get("interior_role", "") if ex is Dictionary else ""))
	if named != "":
		return [int(INTERIOR_ROLES.get(named, 0)), true]
	var nm := src.resource_name.to_lower()
	if nm.contains("bone") or nm.contains("rib"):
		return [1, false]
	if nm.contains("core") or nm.contains("reactor"):
		return [2, false]
	if src is BaseMaterial3D:
		var b := src as BaseMaterial3D
		var raw_meta: Variant = b.get_meta("look_raw") if b.has_meta("look_raw") else {}
		var ee := float((raw_meta as Dictionary).get("ee", b.emission_energy_multiplier)) if raw_meta is Dictionary else b.emission_energy_multiplier
		var e := b.emission * ee
		if b.emission_enabled and maxf(e.r, maxf(e.g, e.b)) >= 1.0:
			return [2, false]
	if nm.contains("vat") or nm.contains("organ") or nm.contains("gland"):
		return [4, false]
	if nm.contains("glass") or nm.contains("gw_in"):
		return [3, false]
	return [0, false]


static func _section_role(src: Material) -> int:
	if src == null: return 0
	var name := str(src.get_meta("interior_role", src.resource_name)).to_lower()
	if "frame" in name or "rib" in name or "strut" in name: return 2
	if "deck" in name or "glass" in name: return 1
	if "machinery" in name or "rack" in name or "turbine" in name: return 4
	if "core" in name or "reactor" in name: return 5
	return 0


static func set_interior_pose(m: ShaderMaterial, frame: Transform3D, mouths: Dictionary) -> void:
	m.set_shader_parameter("fx_hull_frame", frame)
	m.set_shader_parameter("fx_mouth_count", int(mouths.get("count", 0)))
	m.set_shader_parameter("fx_bowl_count", int(mouths.get("bowls", 0)))
	for key in ["mouths", "axes"] + (["tangents", "shapes"] if int(mouths.get("bowls", 0)) > 0 else []):
		if mouths.has(key):
			m.set_shader_parameter("fx_" + key, mouths[key])


static func _mark_interior(part: MeshInstance3D, contract: Dictionary) -> void:
	for si in part.mesh.get_surface_count():
		var mat: Material = part.mesh.surface_get_material(si)
		if mat == null or mat.resource_name not in contract.get("interior_materials", []):
			continue
		mat.set_meta("fx_authored_interior", true)
		if int(contract.get("interior_kit", 0)) == 3:
			mat.set_meta("fx_open_bay_trim", true)
		# Some import paths discard material extras. The hull carries the same keys.
		var zones = contract.get("interior_zones", {})
		if zones is Dictionary and zones.has(mat.resource_name):
			mat.set_meta("interior_zone", str(zones[mat.resource_name]))
		elif _interior_zone(mat) != mat.resource_name:
			mat.set_meta("interior_zone", _interior_zone(mat))
		var roles = contract.get("interior_roles", {})
		if roles is Dictionary and roles.has(mat.resource_name):
			mat.set_meta("interior_role", str(roles[mat.resource_name]))


# Issue 4108: an offline-baked A4 scene already has its rooms split and interior metas stamped.
static func rooms_already_separated(root: Node3D) -> bool:
	if root == null:
		return false
	if root.has_meta("fx_rooms_separated") and bool(root.get_meta("fx_rooms_separated")):
		return true
	if root.get_child_count() == 1:
		var child := root.get_child(0)
		return child.has_meta("fx_rooms_separated") and bool(child.get_meta("fx_rooms_separated"))
	return false


# One node's room split: {contract, parts}, or {} when it is already split or carries no version 1 contract. The callers
# take one node at a time and test each part's mesh as they reach it, because splitting a part changes its mesh.
static func _room_job(nd: Node3D) -> Dictionary:
	if nd.has_meta("fx_rooms_separated") and bool(nd.get_meta("fx_rooms_separated")):
		return {}
	var contract = nd.get_meta("voidsworn_destruct", nd.get_meta("extras", {}).get("voidsworn_destruct", {}))
	if not contract is Dictionary or int(contract.get("version", 0)) != 1:
		return {}
	var parts: Array = [nd]
	parts.append_array(nd.find_children("*", "MeshInstance3D", true, false))
	return {"contract": contract, "parts": parts}


# Built hulls can pack armor and rooms into one draw instance. Separate the
# actual render surfaces before the view takes its poses or FX reads surface IDs.
static func separate_imported_rooms(root: Node3D) -> void:
	if rooms_already_separated(root):
		return
	var nodes: Array = [root]
	nodes.append_array(root.find_children("*", "Node3D", true, false))
	for nd in nodes:
		var job := _room_job(nd)
		for part in job.get("parts", []):
			if part is MeshInstance3D and part.mesh != null:
				_mark_interior(part, job["contract"])
				_partition_rooms(part)


# Issue 2466 / 2655 run 6: sliced room partition for battle loads. Reads raw surface
# dicts on the main thread, decodes interior LOD index buffers on a worker thread,
# and checks the slice budget between surfaces via checkpoint(force_yield, last_step).
# Returns false if cancelled via checkpoint.
static func separate_imported_rooms_sliced(root: Node3D, checkpoint := Callable(), on_worker := Callable()) -> bool:
	if rooms_already_separated(root):
		return true
	var nodes: Array = [root]
	nodes.append_array(root.find_children("*", "Node3D", true, false))
	for nd in nodes:
		var job := _room_job(nd)
		for part in job.get("parts", []):
			if part is MeshInstance3D and part.mesh != null:
				_mark_interior(part, job["contract"])
				if not await _partition_rooms_sliced(part, checkpoint, on_worker):
					return false
	return true


static func _decode_surface_lods(surf: Dictionary) -> Dictionary:
	var raw_lods: Array = surf.get("lods", [])
	if raw_lods.is_empty():
		return {"ok": true, "lods": {}}
	var vertex_count := int(surf.get("vertex_count", 0))
	if vertex_count <= 0:
		return {"ok": false, "lods": {}}
	# Godot packs 16-bit indices when max vertex index fits in u16 (vertex_count <= 65536), else u32.
	var stride := 2 if vertex_count <= 65536 else 4
	var index_count := int(surf.get("index_count", 0))
	var index_bytes: PackedByteArray = surf.get("index_data", PackedByteArray()) if surf.get("index_data") is PackedByteArray else PackedByteArray()
	if index_count > 0 and index_bytes.size() != index_count * stride:
		return {"ok": false, "lods": {}}
	var primitive := int(surf.get("primitive", Mesh.PRIMITIVE_TRIANGLES))
	var out := {}
	for lod in raw_lods:
		if not (lod is Dictionary):
			return {"ok": false, "lods": {}}
		var raw_data = lod.get("index_data")
		if not (raw_data is PackedByteArray):
			return {"ok": false, "lods": {}}
		var data: PackedByteArray = raw_data
		if data.is_empty() or data.size() % stride != 0:
			return {"ok": false, "lods": {}}
		var n := data.size() / stride
		if index_count > 0 and n >= index_count:
			return {"ok": false, "lods": {}}
		if primitive == Mesh.PRIMITIVE_TRIANGLES and (n < 3 or n % 3 != 0):
			return {"ok": false, "lods": {}}
		var indices := _decode_raw_indices({"index_count": n, "index_data": data})
		for idx in indices:
			if idx < 0 or idx >= vertex_count:
				return {"ok": false, "lods": {}}
		if primitive == Mesh.PRIMITIVE_TRIANGLES:
			var has_tri := false
			for t in range(0, n, 3):
				if indices[t] != indices[t + 1] and indices[t + 1] != indices[t + 2] and indices[t] != indices[t + 2]:
					has_tri = true
					break
			if not has_tri:
				return {"ok": false, "lods": {}}
		var edge := float(lod.get("edge_length", 0.0))
		if out.has(edge):
			return {"ok": false, "lods": {}}
		out[edge] = indices
	return {"ok": out.size() == raw_lods.size(), "lods": out}


static func _surface_lods(src: ArrayMesh, si: int) -> Dictionary:
	return _decode_surface_lods(RenderingServer.mesh_get_surface(src.get_rid(), si))


static func _apply_room_partition(mi: MeshInstance3D, src: ArrayMesh, inside: PackedInt32Array, outside: PackedInt32Array, part: Array) -> void:
	var room := MeshInstance3D.new()
	room.name = "interior_rooms"
	room.set_meta("interior_partition", true)
	room.mesh = part[2]
	room.layers = mi.layers
	room.lod_bias = mi.lod_bias
	room.gi_mode = mi.gi_mode
	room.material_override = mi.material_override
	room.material_overlay = mi.material_overlay
	room.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var overrides := []
	for si in src.get_surface_count():
		overrides.append(mi.get_surface_override_material(si))
	mi.mesh = part[1]
	for j in outside.size():
		mi.set_surface_override_material(j, overrides[outside[j]])
	for j in inside.size():
		room.set_surface_override_material(j, overrides[inside[j]])
	mi.add_child(room)
	# Rendering is split, but collision still sees the original mixed mesh's
	# bounds and unsnapped exterior arrays.
	mi.set_meta("room_partition_bounds", src.get_aabb())


static func _paired_shadow_mesh(src: ArrayMesh) -> ArrayMesh:
	var shadow := src.shadow_mesh as ArrayMesh
	if shadow == null or shadow.get_surface_count() != src.get_surface_count():
		return null
	for si in src.get_surface_count():
		if shadow.surface_get_primitive_type(si) != src.surface_get_primitive_type(si) \
				or shadow.surface_get_array_len(si) != src.surface_get_array_len(si):
			return null
	return shadow.duplicate() as ArrayMesh


static func _store_room_partition(src: ArrayMesh, skin: ArrayMesh, rooms: ArrayMesh) -> Array:
	var id := src.get_instance_id()
	_render_partitions.erase(id)
	if _render_partitions.size() >= GEO_LIMIT:
		prune_dead()
	if _render_partitions.size() >= GEO_LIMIT:
		_render_partitions.erase(_render_partitions.keys()[0])
	var entry := [weakref(src), skin, rooms]
	_render_partitions[id] = entry
	return entry


# Rebuilding a surface needs the source custom channel encodings, including
# the float pair in CUSTOM0 that carries Stage 7 destruction labels.
const ROOM_SURFACE_FLAGS := Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)


static func _partition_rooms(mi: MeshInstance3D) -> void:
	var src := mi.mesh as ArrayMesh
	if src == null or mi.skin != null or src.get_blend_shape_count() > 0:
		return
	var inside := PackedInt32Array()
	var outside := PackedInt32Array()
	for si in src.get_surface_count():
		if interior_material(src.surface_get_material(si)):
			inside.append(si)
		else:
			outside.append(si)
	if inside.is_empty() or outside.is_empty():
		return
	var part := _live_partition(src)
	if part.is_empty():
		var skin := src.duplicate() as ArrayMesh
		# Build rooms from only the interior surfaces (preserving their LODs) instead of
		# duplicating the full exterior mesh and removing every exterior surface one by one.
		var rooms := ArrayMesh.new()
		for si in inside:
			var arrays := src.surface_get_arrays(si)
			if arrays.is_empty():
				break
			var lod_info := _surface_lods(src, si)
			if not bool(lod_info["ok"]):
				break
			var flags := src.surface_get_format(si) & ROOM_SURFACE_FLAGS
			rooms.add_surface_from_arrays(src.surface_get_primitive_type(si), arrays, [], lod_info["lods"], flags)
			var dst := rooms.get_surface_count() - 1
			rooms.surface_set_material(dst, src.surface_get_material(si))
			rooms.surface_set_name(dst, src.surface_get_name(si))
		if rooms.get_surface_count() != inside.size():
			rooms = src.duplicate() as ArrayMesh
			rooms.shadow_mesh = null
			for j in range(outside.size() - 1, -1, -1):
				rooms.surface_remove(outside[j])
		# An imported shadow mesh can still include the room triangles. Its
		# vertex layout must match the visible surfaces, so only split a
		# paired shadow mesh. Otherwise cast from the remaining skin itself.
		var skin_shadow := _paired_shadow_mesh(src)
		skin.shadow_mesh = null
		# Remove in reverse to keep the surviving surface IDs in order.
		for j in range(inside.size() - 1, -1, -1):
			skin.surface_remove(inside[j])
			if skin_shadow != null:
				skin_shadow.surface_remove(inside[j])
		skin.shadow_mesh = skin_shadow
		part = _store_room_partition(src, skin, rooms)
	_apply_room_partition(mi, src, inside, outside, part)


static func _partition_rooms_sliced(mi: MeshInstance3D, checkpoint: Callable, on_worker: Callable) -> bool:
	var src := mi.mesh as ArrayMesh
	if src == null or mi.skin != null or src.get_blend_shape_count() > 0:
		return true
	var inside := PackedInt32Array()
	var outside := PackedInt32Array()
	for si in src.get_surface_count():
		if interior_material(src.surface_get_material(si)):
			inside.append(si)
		else:
			outside.append(si)
	if inside.is_empty() or outside.is_empty():
		return true
	var part := _live_partition(src)
	if part.is_empty():
		var raw_surfs: Array[Dictionary] = []
		var any_lods := false
		for si in inside:
			var raw := RenderingServer.mesh_get_surface(src.get_rid(), si)
			raw_surfs.append(raw)
			if not (raw.get("lods", []) as Array).is_empty():
				any_lods = true
			if checkpoint.is_valid():
				if not await checkpoint.call(false, "read interior surface"):
					return false
		var decoded_lods: Array = []
		if any_lods:
			var out: Array = []
			out.resize(raw_surfs.size())
			var tid := WorkerThreadPool.add_task(func() -> void:
				for k in raw_surfs.size():
					out[k] = _decode_surface_lods(raw_surfs[k]), true, "room LOD decode")
			if on_worker.is_valid():
				on_worker.call(tid)
			while not WorkerThreadPool.is_task_completed(tid):
				if checkpoint.is_valid():
					if not await checkpoint.call(true, "poll room LOD worker"):
						return false
				else:
					OS.delay_msec(1)
			WorkerThreadPool.wait_for_task_completion(tid)
			if on_worker.is_valid():
				on_worker.call(-1)
			decoded_lods = out
		else:
			for _k in raw_surfs.size():
				decoded_lods.append({"ok": true, "lods": {}})
		if checkpoint.is_valid():
			if not await checkpoint.call(false, "prepare room surface copies"):
				return false
		var rooms := ArrayMesh.new()
		for k in inside.size():
			var si := inside[k]
			var arrays := src.surface_get_arrays(si)
			if arrays.is_empty():
				break
			var lod_info: Dictionary = decoded_lods[k]
			if not bool(lod_info["ok"]):
				break
			var flags := src.surface_get_format(si) & ROOM_SURFACE_FLAGS
			rooms.add_surface_from_arrays(src.surface_get_primitive_type(si), arrays, [], lod_info["lods"], flags)
			var dst := rooms.get_surface_count() - 1
			rooms.surface_set_material(dst, src.surface_get_material(si))
			rooms.surface_set_name(dst, src.surface_get_name(si))
			if checkpoint.is_valid():
				if not await checkpoint.call(false, "copy interior surface"):
					return false
		if rooms.get_surface_count() != inside.size():
			if checkpoint.is_valid():
				if not await checkpoint.call(false, "read fallback room surface"):
					return false
			rooms = src.duplicate() as ArrayMesh
			rooms.shadow_mesh = null
			for j in range(outside.size() - 1, -1, -1):
				rooms.surface_remove(outside[j])
			if checkpoint.is_valid():
				if not await checkpoint.call(false, "build fallback room mesh"):
					return false
		var skin := src.duplicate() as ArrayMesh
		var skin_shadow := _paired_shadow_mesh(src)
		if checkpoint.is_valid():
			if not await checkpoint.call(false, "duplicate skin and shadow mesh"):
				return false
		skin.shadow_mesh = null
		for j in range(inside.size() - 1, -1, -1):
			skin.surface_remove(inside[j])
			if skin_shadow != null:
				skin_shadow.surface_remove(inside[j])
		skin.shadow_mesh = skin_shadow
		part = _store_room_partition(src, skin, rooms)
	_apply_room_partition(mi, src, inside, outside, part)
	return true


func _authored(root: Node3D) -> void:
	authored = false
	wreck_skin_ratio = 0.0
	seams.clear()
	machines.clear()
	destruct_v2 = {}
	destruct_node = null
	destruct_faces.clear()
	var nodes: Array = [root]
	nodes.append_array(root.find_children("*", "Node3D", true, false))
	for nd in nodes:
		var extras = nd.get_meta("extras", {})
		var contract = nd.get_meta("voidsworn_destruct", extras.get("voidsworn_destruct", {}))
		if not contract is Dictionary or int(contract.get("version", 0)) != 1: continue
		var parts: Array = [nd]
		parts.append_array(nd.find_children("*", "MeshInstance3D", true, false))
		for part in parts:
			if not part is MeshInstance3D or part.mesh == null: continue
			_mark_interior(part, contract)
		var xf := Transform3D.IDENTITY
		if nd.is_inside_tree():
			xf = root.global_transform.affine_inverse() * nd.global_transform
		else:
			# Imported scenes can be read before being added to a viewport.
			var part: Node = nd
			while part != root:
				if part is Node3D:
					xf = part.transform * xf
				part = part.get_parent()
		for seam in contract.get("seams", []):
			var p: Array = seam["p"]
			var n: Array = seam["n"]
			var row := {"at": xf * Vector3(p[0], p[1], p[2]),
				"n": (xf.basis.inverse().transposed() * Vector3(n[0], n[1], n[2])).normalized()}
			if seam.has("span"):
				row["span"] = [ (xf * Vector3(seam["span"][0], 0, 0)).x, (xf * Vector3(seam["span"][1], 0, 0)).x ]
			# issue 600 (R226): a transverse seam's plan path, [x, z] points in the GLB ship frame; the death cut follows it
			var path = seam.get("path", [])
			if path is Array and path.size() >= 2 and not seam.has("span"):
				var pp := PackedVector2Array()
				for q in path:
					var w: Vector3 = xf * Vector3(float(q[0]), 0.0, float(q[1]))
					pp.append(Vector2(w.x, w.z))
				if pp[pp.size() - 1].y < pp[0].y: pp.reverse()   # always from -z to +z
				row["path"] = pp
			seams.append(row)
		# issue 600 (R226, RULEBOOK 5.17): each machine's box (gun, turret ring, engine, claw, mast...), so the death rides it
		# whole with one piece. Boxes go through the node transform as eight corners.
		for m in contract.get("machines", []):
			var lo: Array = m.get("lo", [])
			var hi: Array = m.get("hi", [])
			if lo.size() != 3 or hi.size() != 3: continue
			var bb := AABB()
			for k in 8:
				var p := Vector3(float(hi[0] if k & 1 else lo[0]), float(hi[1] if k & 2 else lo[1]), float(hi[2] if k & 4 else lo[2]))
				bb = AABB(xf * p, Vector3.ZERO) if k == 0 else bb.expand(xf * p)
			machines.append({"name": str(m.get("name", "")), "kind": str(m.get("kind", "")), "box": bb})
		authored = not seams.is_empty()
		if authored and int(contract.get("interior_kit", 0)) >= 2:
			var ratio = contract.get("wreck_skin_ratio")
			if (ratio is float or ratio is int) and is_finite(ratio) and ratio > 0.0:
				wreck_skin_ratio = clampf(ratio, 0.0, 0.03)
		var labels := preload("res://fx/fx_destruct_labels.gd")
		destruct_v2 = labels.read(contract, seams.size())
		if not destruct_v2.is_empty():
			destruct_node = nd
			for part in parts:
				if not part is MeshInstance3D: continue
				var part_extras = part.get_meta("extras", {})
				if part_extras is Dictionary and part_extras.get("kind") == "joint_face":
					destruct_faces[String(part.name)] = part
		return


static func faces_of(root: Node3D, meshes: Array, ranges: Variant = null, frames := {}, array_reader := Callable()) -> PackedVector3Array:
	var faces = PackedVector3Array()
	var inv := root.global_transform.affine_inverse() if root != null and root.is_inside_tree() else Transform3D.IDENTITY
	var use_reader := array_reader.is_valid() and cold_load4()
	for m in meshes:
		if not is_instance_valid(m): continue
		var mi = m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mesh: Mesh = mi.mesh
		var array_mesh := mesh as ArrayMesh
		var record_ranges := ranges != null and array_mesh != null
		var xf: Transform3D = frames[mi] if frames.has(mi) else (inv * mi.global_transform)
		var identity := xf.is_equal_approx(Transform3D.IDENTITY)
		var f := PackedVector3Array()
		var has_inside := mi.has_meta("room_partition_bounds")
		for si in mesh.get_surface_count():
			if interior_material(mesh.surface_get_material(si)):
				has_inside = true
				break
		var read_surfaces := has_inside or (use_reader and array_mesh != null)
		if not read_surfaces:
			f = mesh.get_faces() # Keep #167's native extraction for older assets.
		if read_surfaces or record_ranges:
			var start: int = faces.size() / 3
			var to_part := xf.affine_inverse() if record_ranges and not identity else Transform3D.IDENTITY
			for si in mesh.get_surface_count():
				var mat := mesh.surface_get_material(si)
				var primitive := array_mesh.surface_get_primitive_type(si) if array_mesh != null else Mesh.PRIMITIVE_TRIANGLES
				var strip := primitive == Mesh.PRIMITIVE_TRIANGLE_STRIP
				if interior_material(mat) or (primitive != Mesh.PRIMITIVE_TRIANGLES and not strip):
					continue
				var corners: int
				if read_surfaces:
					# The outside BVH never lands an impact on a deck inside the hull.
					# Issue 4051: reuse shared surface arrays instead of repeating GPU readbacks.
					var arr: Array = array_reader.call(mesh, si) if use_reader else mesh.surface_get_arrays(si)
					if arr.is_empty() or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
						continue
					var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					if not has_inside:
						# Match Mesh.get_faces() mesh-space snapping bit-for-bit without mutating cached arrays.
						var snapped_v := PackedVector3Array()
						snapped_v.resize(v.size())
						for j in v.size():
							snapped_v[j] = v[j].snappedf(0.0001)
						v = snapped_v
					var idx = arr[Mesh.ARRAY_INDEX]
					var indexed: bool = idx != null and not idx.is_empty()
					corners = idx.size() if indexed else v.size()
					var tri_count_surf: int = maxi(corners - 2, 0) if strip else corners / 3
					if tri_count_surf > 0 and (strip or corners % 3 == 0):
						if not indexed and not strip:
							f.append_array(v)
						else:
							var offset := f.size()
							f.resize(offset + tri_count_surf * 3)
							if strip:
								for tri in tri_count_surf:
									var ids := face_corners(tri, true)
									f[offset] = v[idx[ids.x] if indexed else ids.x]
									f[offset + 1] = v[idx[ids.y] if indexed else ids.y]
									f[offset + 2] = v[idx[ids.z] if indexed else ids.z]
									offset += 3
							else:
								for j in corners:
									f[offset + j] = v[idx[j]]
				else:
					# Native extraction visits triangles and strips in surface order.
					var indices := array_mesh.surface_get_array_index_len(si)
					corners = indices if indices > 0 else array_mesh.surface_get_array_len(si)
				var count: int = maxi(corners - 2, 0) if strip else corners / 3
				if record_ranges and count > 0:
					var paint := SURFACE.source_of(mi.get_active_material(si)) as BaseMaterial3D
					if paint == null:
						paint = mat as BaseMaterial3D
					ranges.append({"mi": mi, "surface": si, "mesh": array_mesh, "start": start, "count": count,
						"to_part": to_part, "paint": paint, "strip": strip})
				start += count
		if identity:
			faces.append_array(f)
		else:
			faces.append_array(xf * f)
	return faces


# The positions in the source vertex or index array, in the order used by Mesh.get_faces().
static func face_corners(triangle: int, strip: bool) -> Vector3i:
	var first := triangle if strip else triangle * 3
	if strip and (triangle & 1) != 0:
		return Vector3i(first, first + 2, first + 1)
	return Vector3i(first, first + 1, first + 2)


func analyse(root: Node3D, meshes: Array, seed_v: int, build := {}) -> void:
	var pending := call("begin_geometry", root, meshes, seed_v, false) if build.is_empty() else build
	var geo := _join_geometry(pending)
	var samples: Dictionary = geo["sample_sets"][seed_v]
	_rng.seed = seed_v
	_rng.state = samples["aim_state"]
	_contact_rng.seed = seed_v
	_site_seed = seed_v
	tm = geo["tm"]
	tri_count = (geo["faces"] as PackedVector3Array).size() / 3
	bvh_ranges.clear()
	for r in geo["ranges"]:
		var mi := meshes[int(r["mi_index"])] as MeshInstance3D
		var si := int(r["surface"])
		var e: Dictionary = r.duplicate()
		e.erase("mi_index")
		e["mi"] = mi
		e["mesh"] = mi.mesh
		var paint := SURFACE.source_of(mi.get_active_material(si)) as BaseMaterial3D
		e["paint"] = paint if paint != null else mi.mesh.surface_get_material(si) as BaseMaterial3D
		bvh_ranges.append(e)
	sp = samples["points"]
	sn = samples["normals"]
	ssec = samples["sections"]
	_sample_dirs = samples["dirs"]
	_section_samples = samples["section_samples"]
	bow = samples["bow"]
	mounts = (samples["mounts"] as Dictionary).duplicate(true)
	nozzles = (geo["nozzles"] as Array).duplicate(true)
	_kit_nozzles(root)
	# Legacy pre-3140 H10_23 / C14s_23 exports lacked authored open-bell recess and placed seats behind
	# their bells. Keep the bore raycast only for those legacy nozzles; modern/Stage-2 exports with
	# authored recess already sit on the stern exit plane and apply recess once in fx_ship.gd.
	if code in ["H10_23", "C14s_23"]:
		for nozzle: Dictionary in nozzles:
			if bool(nozzle.get("recess_authored", false)):
				continue
			var p: Vector3 = nozzle["p"]
			var d: Vector3 = nozzle["d"]
			var hit := ray(p + d * 0.01 * L, -d)
			if not hit.is_empty() and p.distance_to(hit["p"]) <= float(nozzle["r"]) * 1.1:
				nozzle["p"] = hit["p"]
	_find_core(geo["faces"], geo)
	for k in turrets.size():
		(turrets[k] as Dictionary).merge((geo["turrets"][k] as Dictionary).duplicate(true), true)


func fx_band(fallback_length := -1.0) -> String:
	return HT.fx_band(fx_class, float(L) if fallback_length < 0.0 else fallback_length)


# Only the main thread sees the ship or its resources. On a cache miss, read
# the surfaces in slices before handing detached arrays and mount poses to a worker.
func begin_geometry(root: Node3D, meshes: Array, seed_v: int, threaded := true, checkpoint := Callable(), array_reader := Callable(), part_batch := Callable()) -> Dictionary:
	if code == "" and root.get("code") != null:
		code = str(root.get("code"))
	_authored(root)   # mark interior materials before taking the outside geometry
	var inv = root.global_transform.affine_inverse()
	var first = true
	for m in meshes:
		if not is_instance_valid(m): continue
		var mi = m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if mi.has_meta("interior_partition") and meshes.has(mi.get_parent()):
			continue
		var bb = (inv * mi.global_transform) * mi.get_meta("room_partition_bounds", mi.mesh.get_aabb())
		box = bb if first else box.merge(bb)
		first = false
	if first:
		box = AABB(Vector3(-6, -1.5, -1.5), Vector3(12, 3, 3))
	L = maxf(box.size.x, 0.1)
	W = maxf(box.size.z, 0.05)
	H = maxf(box.size.y, 0.05)
	c = box.get_center()
	_read_turrets(root)
	_read_doors(root)
	_read_points(root)
	var key := _geo_key(root, meshes)
	if _hull_geometry.has(key):
		var cached: Dictionary = _hull_geometry[key]
		if not _geo_resources_alive(cached):
			_hull_geometry.erase(key)
		else:
			var core_ready: bool = not points["core"].is_empty() or cached.has("fallback_core") or (cached["faces"] as PackedVector3Array).is_empty()
			if (cached["turrets"] as Array).size() == turrets.size() and core_ready:
				_hull_geometry.erase(key)
				_hull_geometry[key] = cached
				if cached["sample_sets"].has(seed_v):
					return {"geo": cached, "tid": -1}
				# Reuse the expensive BVH, but each ship id gets its original
				# sample cloud, gun fallbacks and post-sampling RNG position.
				var work := {"geo": cached, "seed": seed_v, "tid": -1}
				var bounds: AABB = box
				var collider: TriangleMesh = cached["tm"]
				var result := [{}]
				work["samples"] = result
				if threaded:
					var cancel := GeometryCancel.new()
					work["cancel"] = cancel
					work["tid"] = _queue_samples(bounds, collider, seed_v, result, cancel)
				else:
					result[0] = _build_sample_set(bounds, collider, seed_v)
				return work
	var resources: Array[Mesh] = []
	var reads: Array = []
	var input := _geometry_input(root, meshes, inv, resources, reads)
	for read in reads:
		if checkpoint.is_valid() and not await checkpoint.call():
			return {}   # the build left the tree during readback
		_read_geometry_surface(read, array_reader)
	input["sample_seed"] = seed_v
	var build := {"key": key, "resources": resources, "tid": -1}
	if threaded:
		var cancel := GeometryCancel.new()
		var out := [{}]
		build["cancel"] = cancel
		build["result"] = out
		build["tid"] = _queue_geometry(input, out, cancel, part_batch)
	else:
		build["geo"] = _build_geometry(input)
	return build


func _join_geometry(build: Dictionary) -> Dictionary:
	var tid := int(build["tid"])
	if tid >= 0:
		WorkerThreadPool.wait_for_task_completion(tid)   # the sliced caller has already polled for completion
	if build.has("samples"):
		var cached: Dictionary = build["geo"]
		var sets: Dictionary = cached["sample_sets"]
		if not sets.has(build["seed"]) and sets.size() >= SAMPLE_SEED_LIMIT:
			sets.erase(sets.keys()[0])
		sets[build["seed"]] = build["samples"][0]
		return cached
	var geo: Dictionary = build["result"][0] if tid >= 0 else build["geo"]
	if not analysis_primed and geo.get("tm") != null and not (geo.get("sample_sets", {}) as Dictionary).is_empty():
		analysis_primed = true
	var key: Array = build.get("key", [])
	if key.is_empty():
		return geo
	_hull_geometry.erase(key)
	if _hull_geometry.size() >= GEO_LIMIT:
		prune_dead()
	if _hull_geometry.size() >= GEO_LIMIT:
		_hull_geometry.erase(_hull_geometry.keys()[0])
	var refs: Array = []
	for m in build["resources"]:
		refs.append(weakref(m))
	geo["resources"] = refs   # weak refs validate key identity without pinning retired hulls in VRAM
	_hull_geometry[key] = geo
	return geo


func _geometry_input(root: Node3D, meshes: Array, inv: Transform3D, resources: Array[Mesh], reads: Array) -> Dictionary:
	var parts: Array = []
	var has_turning_mesh := false
	for i in meshes.size():
		if not is_instance_valid(meshes[i]):
			continue
		var mi := meshes[i] as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mesh := mi.mesh
		var xf := inv * mi.global_transform
		var turning := not turrets.is_empty() and _turret_above(mi, root) >= 0
		has_turning_mesh = has_turning_mesh or turning
		var surfaces: Array = []
		var was_mixed := mi.has_meta("room_partition_bounds")
		_plan_geometry_reads(mesh, surfaces, reads, was_mixed)
		parts.append([i, xf, surfaces, turning, [mesh.get_instance_id(), was_mixed]])
		resources.append(mesh)
	var mounts_at_rest: Array = []
	for t in turrets:
		mounts_at_rest.append({"xf": t["xf"], "lo": t["lo"], "hi": t["hi"], "name": t["name"], "id": t["id"],
			"blocked": [], "skin_yaw": t.get("skin_yaw", 0.0)})
	var muzzles: Array = []
	for p in points["gun"]:
		if p.has("tur"):
			muzzles.append({"tur": p["tur"], "lp": p["lp"], "lf": p["lf"], "ex": {"radius": (p["ex"] as Dictionary).get("radius", 0.0)}})
	return {"parts": parts, "box": box, "turrets": mounts_at_rest, "muzzles": muzzles,
		"need_fixed_bvh": has_turning_mesh, "need_core": points["core"].is_empty(), "code": code, "stb_z": stb_z}


static func _plan_geometry_reads(mesh: Mesh, surfaces: Array, reads: Array, was_mixed: bool) -> void:
	var array_mesh := mesh as ArrayMesh
	var inside := {}
	for si in mesh.get_surface_count():
		if interior_material(mesh.surface_get_material(si)):
			inside[si] = true
	if array_mesh == null and not mesh is PrimitiveMesh and inside.is_empty():
		# For other Mesh subclasses only the native call knows the primitive types.
		reads.append([mesh, surfaces, -1, -1, false, false])
		return
	for si in mesh.get_surface_count():
		var primitive := array_mesh.surface_get_primitive_type(si) if array_mesh != null else Mesh.PRIMITIVE_TRIANGLES
		if inside.has(si) or (primitive != Mesh.PRIMITIVE_TRIANGLES and primitive != Mesh.PRIMITIVE_TRIANGLE_STRIP):
			continue
		reads.append([mesh, surfaces, si, si if array_mesh != null else -1, primitive == Mesh.PRIMITIVE_TRIANGLE_STRIP, inside.is_empty() and not was_mixed])


static func _read_geometry_surface(read: Array, reader := Callable()) -> void:
	var mesh: Mesh = read[0]
	var surfaces: Array = read[1]
	if read[2] == -1:
		surfaces.append([-1, mesh.get_faces(), PackedInt32Array(), false, false])
		return
	var array_mesh := mesh as ArrayMesh
	var shared := array_mesh != null and reader.is_valid() and cold_load4()
	# Compressed native surface arrays round through float32 before the
	# AABB transform. Keep the raw worker's exact double arithmetic for them.
	if array_mesh != null and array_mesh.get_blend_shape_count() == 0 and (not shared \
			or (array_mesh.surface_get_format(read[2]) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0):
		var raw := RenderingServer.mesh_get_surface(array_mesh.get_rid(), read[2])
		var packed := _pack_raw_geometry_surface(raw)
		if not packed.is_empty():
			surfaces.append([read[3], packed, PackedInt32Array(), read[4], read[5]])
			return
	var arrays: Array = reader.call(array_mesh, read[2]) if shared else mesh.surface_get_arrays(read[2])
	if not arrays.is_empty() and arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		surfaces.append([read[3], arrays[Mesh.ARRAY_VERTEX], indices, read[4], read[5]])


# Whitelist of surface attribute bits supported by the raw position/index worker decode.
# Any unsupported flag (2D vertices, dynamic update, empty vertex array, skinning/bones,
# or unknown future flags) fails the check and falls back to surface_get_arrays.
const RAW_GEO_SUPPORTED_ATTRS := (
	Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT
	| Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2
	| Mesh.ARRAY_FORMAT_CUSTOM0 | Mesh.ARRAY_FORMAT_CUSTOM1 | Mesh.ARRAY_FORMAT_CUSTOM2 | Mesh.ARRAY_FORMAT_CUSTOM3
	| Mesh.ARRAY_FORMAT_INDEX
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
	| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
)


# Pull only packed position and index bytes on the main thread so large hulls
# decode vertices on the worker thread instead of unpacking unused attributes.
static func _pack_raw_geometry_surface(raw: Dictionary) -> Dictionary:
	if raw.is_empty():
		return {}
	var fmt := int(raw.get("format", 0))
	if (fmt & Mesh.ARRAY_FORMAT_VERTEX) == 0:
		return {}
	var ver_mask := RenderingServer.ARRAY_FLAG_FORMAT_VERSION_MASK << RenderingServer.ARRAY_FLAG_FORMAT_VERSION_SHIFT
	if (fmt & ver_mask) != RenderingServer.ARRAY_FLAG_FORMAT_CURRENT_VERSION:
		return {}
	var allowed_mask := RAW_GEO_SUPPORTED_ATTRS | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES | ver_mask
	if (fmt & ~allowed_mask) != 0:
		return {}
	var vcnt := int(raw.get("vertex_count", 0))
	if vcnt <= 0:
		return {}
	var compressed := (fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0
	if compressed and (fmt & Mesh.ARRAY_FORMAT_NORMAL) == 0:
		return {}
	var pos_stride := 8 if compressed else 12
	if RenderingServer.mesh_surface_get_format_offset(fmt, vcnt, Mesh.ARRAY_VERTEX) != 0:
		return {}
	if RenderingServer.mesh_surface_get_format_vertex_stride(fmt, vcnt) != pos_stride:
		return {}
	var nt_stride := RenderingServer.mesh_surface_get_format_normal_tangent_stride(fmt, vcnt)
	var vb = raw.get("vertex_data")
	if not (vb is PackedByteArray) or (vb as PackedByteArray).size() != vcnt * (pos_stride + nt_stride):
		return {}
	var icnt := int(raw.get("index_count", 0))
	var ib: PackedByteArray = raw.get("index_data", PackedByteArray()) if raw.get("index_data") is PackedByteArray else PackedByteArray()
	var expected_istride := 2 if vcnt <= 65536 else 4
	if icnt > 0 and ib.size() != icnt * expected_istride:
		return {}
	var aabb = raw.get("aabb")
	if compressed and not (aabb is AABB):
		return {}
	return {
		"vertex_data": vb,
		"index_data": ib if icnt > 0 else PackedByteArray(),
		"vertex_count": vcnt,
		"index_count": icnt,
		"compressed": compressed,
		"aabb": aabb if aabb is AABB else AABB(),
	}


static func cold_load4() -> bool:
	return OS.get_environment("VS_COLD_LOAD4") != "0"


static func _decode_raw_vertices(packed: Dictionary, cancel: GeometryCancel = null) -> PackedVector3Array:
	var vb: PackedByteArray = packed["vertex_data"]
	var vcnt: int = packed["vertex_count"]
	var has_cancel := not is_same(cancel, null)
	var bulk := cold_load4()
	if bool(packed["compressed"]):
		var out := PackedVector3Array()
		out.resize(vcnt)
		var aabb: AABB = packed["aabb"]
		var px := aabb.position.x
		var py := aabb.position.y
		var pz := aabb.position.z
		var sx := aabb.size.x / 65535.0
		var sy := aabb.size.y / 65535.0
		var sz := aabb.size.z / 65535.0
		if not bulk:
			for i in vcnt:
				if has_cancel and (i & 4095) == 0 and cancel.stopped():
					return PackedVector3Array()
				var o := i * 8
				out[i] = Vector3(float(vb.decode_u16(o)) * sx + px, float(vb.decode_u16(o + 2)) * sy + py, float(vb.decode_u16(o + 4)) * sz + pz)
			return out
		var pos_len := vcnt * 8
		var pos_bytes := vb if vb.size() == pos_len else vb.slice(0, pos_len)
		var words := pos_bytes.to_int32_array()
		for i in vcnt:
			if has_cancel and (i & 4095) == 0 and cancel.stopped():
				return PackedVector3Array()
			var wi := i << 1
			var w0 := words[wi]
			var w1 := words[wi + 1]
			out[i] = Vector3(float(w0 & 0xFFFF) * sx + px, float((w0 >> 16) & 0xFFFF) * sy + py, float(w1 & 0xFFFF) * sz + pz)
		return out
	if bulk:
		var raw_len := vcnt * 12
		return (vb if vb.size() == raw_len else vb.slice(0, raw_len)).to_vector3_array()
	var out := PackedVector3Array()
	out.resize(vcnt)
	for i in vcnt:
		if has_cancel and (i & 4095) == 0 and cancel.stopped():
			return PackedVector3Array()
		var o := i * 12
		out[i] = Vector3(vb.decode_float(o), vb.decode_float(o + 4), vb.decode_float(o + 8))
	return out


static func _decode_raw_indices(packed: Dictionary, cancel: GeometryCancel = null) -> PackedInt32Array:
	var icnt: int = packed["index_count"]
	if icnt <= 0:
		return PackedInt32Array()
	var ib: PackedByteArray = packed["index_data"]
	var has_cancel := not is_same(cancel, null)
	if not cold_load4() and (ib.size() == icnt * 4 or ib.size() == icnt * 2):
		var wide := ib.size() == icnt * 4
		var out := PackedInt32Array()
		out.resize(icnt)
		for i in icnt:
			if has_cancel and (i & 8191) == 0 and cancel.stopped():
				return PackedInt32Array()
			out[i] = ib.decode_u32(i * 4) if wide else ib.decode_u16(i * 2)
		return out
	if ib.size() == icnt * 4:
		return ib.to_int32_array()
	if ib.size() == icnt * 2:
		var out := PackedInt32Array()
		out.resize(icnt)
		var pairs := icnt >> 1
		if pairs > 0:
			var word_bytes := ib if (icnt & 1) == 0 else ib.slice(0, pairs * 4)
			var words := word_bytes.to_int32_array()
			for k in pairs:
				if has_cancel and (k & 4095) == 0 and cancel.stopped():
					return PackedInt32Array()
				var w := words[k]
				var j := k << 1
				out[j] = w & 0xFFFF
				out[j + 1] = (w >> 16) & 0xFFFF
		if (icnt & 1) != 0:
			out[icnt - 1] = ib.decode_u16((icnt - 1) * 2)
		return out
	return PackedInt32Array()


static func _queue_geometry(input: Dictionary, out: Array, cancel: GeometryCancel, part_batch: Callable) -> int:
	var fast := cold_load4()
	return WorkerThreadPool.add_task(func() -> void: out[0] = _build_geometry(input, cancel, part_batch), fast, "hull geometry")


static func _queue_samples(bounds: AABB, collider: TriangleMesh, seed_v: int, out: Array, cancel: GeometryCancel) -> int:
	# The battle can abandon the registration while this runs. The task must not hold its analyser or scene.
	return WorkerThreadPool.add_task(func() -> void: out[0] = _build_sample_set(bounds, collider, seed_v, cancel),
		cold_load4(), "hull samples")


static func _expand_geometry_surfaces(surfs: Array, cancel: GeometryCancel) -> Dictionary:
	var has_cancel := not is_same(cancel, null)
	if has_cancel and cancel.stopped():
		return {}
	var local_faces := PackedVector3Array()
	var local_ranges: Array[Dictionary] = []
	for surf: Array in surfs:
		if has_cancel and cancel.stopped():
			return {}
		var local_start: int = local_faces.size() / 3
		var v: PackedVector3Array
		var idx: PackedInt32Array
		var surf_data: Variant = surf[1]
		if surf_data is Dictionary:
			var packed: Dictionary = surf_data
			v = _decode_raw_vertices(packed, cancel)
			if has_cancel and cancel.stopped():
				return {}
			idx = _decode_raw_indices(packed, cancel)
			if has_cancel and cancel.stopped():
				return {}
		else:
			v = surf_data
			idx = surf[2]
		var strip: bool = surf[3]
		# Mesh.get_faces() goes through a native TriangleMesh, which snaps in
		# mesh space first. The authored-interior path used raw outside arrays.
		if bool(surf[4]):
			var snapped_v := PackedVector3Array()
			snapped_v.resize(v.size())
			for j in v.size():
				snapped_v[j] = v[j].snappedf(0.0001)
			v = snapped_v
		var indexed := not idx.is_empty()
		var corners := idx.size() if indexed else v.size()
		var count: int = maxi(corners - 2, 0) if strip else corners / 3
		if count == 0 or (not strip and corners % 3 != 0):
			continue
		if not indexed and not strip:
			local_faces.append_array(v)
		else:
			var offset := local_faces.size()
			local_faces.resize(offset + count * 3)
			if strip:
				for tri in count:
					var ids := face_corners(tri, true)
					local_faces[offset] = v[idx[ids.x] if indexed else ids.x]
					local_faces[offset + 1] = v[idx[ids.y] if indexed else ids.y]
					local_faces[offset + 2] = v[idx[ids.z] if indexed else ids.z]
					offset += 3
			else:
				for j in corners:
					local_faces[offset + j] = v[idx[j]]
		var surf_idx: int = surf[0]
		if surf_idx >= 0:
			local_ranges.append({"surface": surf_idx, "local_start": local_start, "count": count, "strip": strip})
	return {"faces": local_faces, "ranges": local_ranges}


static func _finish_geometry_part(part: Array, local: Dictionary) -> Dictionary:
	var mi_index: int = part[0]
	var xf: Transform3D = part[1]
	var turning: bool = part[3]
	var identity := xf.is_equal_approx(Transform3D.IDENTITY)
	var to_part := Transform3D.IDENTITY if identity else xf.affine_inverse()
	var local_faces: PackedVector3Array = local["faces"]
	var part_faces := local_faces if identity else xf * local_faces
	var part_ranges: Array[Dictionary] = []
	for r: Dictionary in local["ranges"]:
		part_ranges.append({"mi_index": mi_index, "surface": r["surface"], "local_start": r["local_start"],
			"count": r["count"], "to_part": to_part, "strip": r["strip"]})
	return {"faces": part_faces, "ranges": part_ranges, "turning": turning}


static func _expand_geometry_part(part: Array, cancel: GeometryCancel) -> Dictionary:
	var local := _expand_geometry_surfaces(part[2], cancel)
	if local.is_empty():
		return {}
	return _finish_geometry_part(part, local)


static func _build_geometry(input: Dictionary, cancel: GeometryCancel = null, part_batch := Callable()) -> Dictionary:
	var has_cancel := not is_same(cancel, null)
	var faces := PackedVector3Array()
	var fixed_faces := PackedVector3Array()
	var ranges: Array = []
	var need_fixed_bvh: bool = input["need_fixed_bvh"]
	var parts: Array = input["parts"]
	var part_count := parts.size()
	var part_results: Array[Dictionary] = []
	part_results.resize(part_count)
	var unique_keys := {}
	var has_shared_mesh := false
	if part_count > 1:
		for p_idx in part_count:
			var part_item: Array = parts[p_idx]
			if part_item.size() < 5:
				has_shared_mesh = false
				break
			var mk: Variant = part_item[4]
			if unique_keys.has(mk):
				has_shared_mesh = true
			else:
				unique_keys[mk] = p_idx
	if has_shared_mesh:
		# Squadron formations and repeated mesh instances share the same ArrayMesh:
		# decode, snap and unindex each unique mesh once, then transform per instance.
		var rep_indices: Array = unique_keys.values()
		var unique_locals: Array[Dictionary] = []
		unique_locals.resize(rep_indices.size())
		var decode_unique := func(u_idx: int) -> void:
			var rep_part: Array = parts[int(rep_indices[u_idx])]
			unique_locals[u_idx] = _expand_geometry_surfaces(rep_part[2], cancel)
		if part_batch.is_valid() and rep_indices.size() > 1 and WorkerThreadPool.get_caller_task_id() >= 0:
			part_batch.call(decode_unique, rep_indices.size(), "hull geometry meshes")
		else:
			for u_idx in rep_indices.size():
				if has_cancel and cancel.stopped():
					return {}
				decode_unique.call(u_idx)
		if has_cancel and cancel.stopped():
			return {}
		var local_by_key := {}
		var key_list: Array = unique_keys.keys()
		for u_idx in key_list.size():
			if unique_locals[u_idx].is_empty():
				return {}
			local_by_key[key_list[u_idx]] = unique_locals[u_idx]
		var xform_part := func(p_idx: int) -> void:
			if has_cancel and cancel.stopped():
				return
			var part_item: Array = parts[p_idx]
			part_results[p_idx] = _finish_geometry_part(part_item, local_by_key[part_item[4]])
		if part_batch.is_valid() and part_count > 1 and WorkerThreadPool.get_caller_task_id() >= 0:
			part_batch.call(xform_part, part_count, "hull geometry parts")
		else:
			for p_idx in part_count:
				if has_cancel and cancel.stopped():
					return {}
				xform_part.call(p_idx)
	else:
		var expand := func(p_idx: int) -> void:
			var part_item: Array = parts[p_idx]
			part_results[p_idx] = _expand_geometry_part(part_item, cancel)
		if part_batch.is_valid() and part_count > 1 and WorkerThreadPool.get_caller_task_id() >= 0:
			part_batch.call(expand, part_count, "hull geometry parts")
		else:
			for p_idx in part_count:
				if has_cancel and cancel.stopped():
					return {}
				expand.call(p_idx)
	if has_cancel and cancel.stopped():
		return {}
	for p_idx in part_count:
		var res: Dictionary = part_results[p_idx]
		if res.is_empty():
			return {}
		var base_tri: int = faces.size() / 3
		var part_faces: PackedVector3Array = res["faces"]
		var part_ranges: Array[Dictionary] = res["ranges"]
		for r: Dictionary in part_ranges:
			ranges.append({"mi_index": r["mi_index"], "surface": r["surface"], "start": base_tri + int(r["local_start"]),
				"count": r["count"], "to_part": r["to_part"], "strip": r["strip"]})
		faces.append_array(part_faces)
		if need_fixed_bvh and not bool(res["turning"]):
			fixed_faces.append_array(part_faces)
	if has_cancel and cancel.stopped():
		return {}
	# A scratch analyser never owns live nodes or per-ship state.
	var scratch = new()
	scratch.code = input["code"]
	scratch.stb_z = input["stb_z"]
	scratch.box = input["box"]
	scratch.c = scratch.box.get_center()
	scratch.L = maxf(scratch.box.size.x, 0.1)
	scratch.W = maxf(scratch.box.size.z, 0.05)
	scratch.H = maxf(scratch.box.size.y, 0.05)
	scratch.tm = _make_bvh(faces)
	if not is_same(cancel, null) and cancel.stopped():
		return {}
	var sample_seed: int = input["sample_seed"]
	var samples := _build_sample_set(scratch.box, scratch.tm, sample_seed, cancel)
	if not is_same(cancel, null) and cancel.stopped():
		return {}
	scratch._find_nozzles()
	var mounts_at_rest: Array = input["turrets"]
	scratch.turrets = mounts_at_rest
	scratch.points = {"gun": input["muzzles"]}
	var reach: Array = []
	if not mounts_at_rest.is_empty():
		scratch._turret_clearance(_make_bvh(fixed_faces) if need_fixed_bvh else scratch.tm, cancel)
		for t: Dictionary in mounts_at_rest:
			reach.append({"full": t.get("full"), "ymin": t.get("ymin"), "ymax": t.get("ymax"), "blocked": t["blocked"]})
	if not is_same(cancel, null) and cancel.stopped():
		return {}
	var geo := {"faces": faces, "tm": scratch.tm, "ranges": ranges, "nozzles": scratch.nozzles, "turrets": reach}
	geo["sample_sets"] = {sample_seed: samples}
	if bool(input["need_core"]) and faces.size() >= 3:
		geo["fallback_core"] = scratch._volume_center(faces)
	return geo


static func _build_sample_set(bounds: AABB, collider: TriangleMesh, seed_v: int, cancel: GeometryCancel = null) -> Dictionary:
	var scratch = new()
	scratch.box = bounds
	scratch.c = bounds.get_center()
	scratch.L = maxf(bounds.size.x, 0.1)
	scratch.H = maxf(bounds.size.y, 0.05)
	scratch.W = maxf(bounds.size.z, 0.05)
	scratch.tm = collider
	scratch._rng.seed = seed_v
	scratch._samples(900, cancel)
	if not is_same(cancel, null) and cancel.stopped():
		return {}
	scratch._find_bow()
	for side in ["port", "stb", "top"]:
		scratch.mounts[side] = scratch._mount_row(side)
	return {"points": scratch.sp, "normals": scratch.sn, "sections": scratch.ssec, "dirs": scratch._sample_dirs,
		"section_samples": scratch._section_samples, "bow": scratch.bow, "mounts": scratch.mounts,
		"aim_state": scratch._rng.state}


static func _make_bvh(faces: PackedVector3Array) -> TriangleMesh:
	if faces.size() < 3:
		return null
	var bvh := TriangleMesh.new()
	bvh.create_from_faces(faces)
	return bvh


# Only installed hulls have a stable kit contract. The local frames keep world
# position and facing out of the key, but a different mesh set or pose misses.
func _geo_key(root: Node3D, meshes: Array) -> Array:
	var path = root.get("hull_res")
	if not cache_geometry or code.is_empty() or formation or not path is String or path.is_empty():
		return []
	var parts: Array = [code, path, stb_z]
	for m in meshes:
		if not is_instance_valid(m):
			parts.append(null)
			continue
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			parts.append(null)
			continue
		var frame := Transform3D.IDENTITY
		var part: Node3D = mi
		while part != null and part != root:
			if part.top_level:
				return []   # placed in the world, not under the ship: no sharing
			frame = part.transform * frame
			part = part.get_parent_node_3d()
		if part != root:
			return []
		parts.append(mi.mesh.get_instance_id())
		parts.append(frame)
	return parts


func section_of(x: float) -> int:
	var u := (x - box.position.x) / L
	return SEC_ENG if u < 1.0 / 3.0 else (SEC_PROW if u > 2.0 / 3.0 else SEC_MID)


func ray(from: Vector3, dir: Vector3) -> Dictionary:
	if is_same(tm, null):
		return {}
	var h: Dictionary = tm.intersect_ray(from, dir.normalized())
	if h.is_empty():
		return {}
	var n: Vector3 = h["normal"]
	if n.dot(dir) > 0.0:
		n = -n
	return {"p": h["position"], "n": n.normalized()}


# Resolve a contact or tear hint in hull-local space. Short casts keep a hit on its own panel
# rather than replacing it with the first tower along a long ray. The wider cast is for holes or
# approximate contacts. No box point is ever returned. Torpedo and rocket FX can use this too.
func contact_surface(point: Vector3, outward: Vector3, allow_other_panel := false) -> Dictionary:
	if tm == null or not point.is_finite(): return {}
	var normal := outward.normalized() if outward.is_finite() and not outward.is_zero_approx() else Vector3.UP
	var near := maxf(float(L) * 0.025, 0.005)
	var exact := maxf(float(L) * 0.000001, 0.000001)
	var hit := ray(point + normal * near, -normal)
	var best: Dictionary = {}
	var distance := near
	if not hit.is_empty():
		var d := point.distance_to(hit.p)
		if d <= exact: return {"p": point, "n": hit.n}
		if d <= distance:
			best = hit
			distance = d
	# A tear hint has no exact normal, and the first direction can be tangent to its face.
	for axis in [Vector3.UP, Vector3.RIGHT, Vector3.BACK]:
		for side in [-1.0, 1.0]:
			var dir: Vector3 = axis * side
			hit = ray(point + dir * near, -dir)
			if hit.is_empty(): continue
			var d := point.distance_to(hit.p)
			if d <= exact: return {"p": point, "n": hit.n}
			if d <= distance:
				best = hit
				distance = d
	if not best.is_empty(): return best
	var diag: float = box.size.length() + point.distance_to(c) + 0.01
	hit = ray(point + normal * diag, -normal)
	if not hit.is_empty(): return hit
	if not allow_other_panel: return {}
	# A tear can land between hull parts. Find real exterior plating near that tear, not the volume centre.
	var nearest := INF
	for i in sp.size():
		var d := point.distance_squared_to(sp[i])
		if d < nearest:
			nearest = d
			hit = {"p": sp[i], "n": sn[i]}
	return hit


func _samples(n: int, cancel: GeometryCancel = null) -> void:
	var diag := box.size.length() * 1.5 + 2.0
	var tries := 0
	while sp.size() < n and tries < n * 3:
		if (tries & 63) == 0 and not is_same(cancel, null) and cancel.stopped():
			return
		tries += 1
		var tgt := c + Vector3((_rng.randf() - 0.5) * box.size.x * 0.9, (_rng.randf() - 0.5) * box.size.y * 0.8, (_rng.randf() - 0.5) * box.size.z * 0.8)
		var d := _rdir()
		var h := ray(tgt - d * diag, d)
		if h.is_empty():
			continue
		sp.append(h["p"])
		sn.append(h["n"])
		ssec.append(section_of((h["p"] as Vector3).x))
		_sample_dirs.append(-d)
	if sp.is_empty():
		# no triangles: a box's faces
		for k in 60:
			var d := _rdir()
			var p := c + d * box.size * 0.5
			sp.append(p)
			sn.append(d)
			ssec.append(section_of(p.x))
			_sample_dirs.append(d)
	var sections := [[], [], []]
	for i in ssec.size():
		sections[ssec[i]].append(i)
	_section_samples = [PackedInt32Array(sections[0]), PackedInt32Array(sections[1]), PackedInt32Array(sections[2])]


func _find_bow() -> void:
	# Sweep a vertical band along the centerline so a low or high bow cannon/prow
	# (e.g. a bow lance below box.get_center().y) is never missed by a single c.y ray.
	var best_x := -1e9
	var best_p := Vector3.ZERO
	var found := false
	for iy in 7:
		var y: float = box.position.y + (float(iy) + 0.5) / 7.0 * box.size.y
		var h: Dictionary = ray(Vector3(box.end.x + 5.0, y, c.z), Vector3(-1, 0, 0))
		if not h.is_empty():
			var hp: Vector3 = h["p"]
			if not found or hp.x > best_x:
				best_x = hp.x
				best_p = hp
				found = true
	if found:
		bow = best_p
	else:
		var best := -1e9
		for p: Vector3 in sp:
			if p.x > best:
				best = p.x
				bow = p
		if best < -1e8:
			bow = Vector3(box.end.x, c.y, c.z)


func _find_nozzles() -> void:
	# rays from behind on a grid over the stern cross-section; hits near the aftmost point are the stern face
	var pts: Array[Vector3] = []
	var minx := 1e9
	var hits: Array = []
	for iy in 12:
		for iz in 12:
			var y := box.position.y + (iy + 0.5) / 12.0 * box.size.y
			var z := box.position.z + (iz + 0.5) / 12.0 * box.size.z
			var h := ray(Vector3(box.position.x - 5.0, y, z), Vector3(1, 0, 0))
			if h.is_empty():
				continue
			hits.append(h)
			minx = minf(minx, (h["p"] as Vector3).x)
	for h in hits:
		if (h["p"] as Vector3).x <= minx + 0.08 * L:
			pts.append(h["p"])
	if pts.size() < 2:
		nozzles = [{"p": Vector3(box.position.x - 0.1, c.y, c.z), "r": clampf(0.18 * minf(W, H), 0.3, 3.0), "d": Vector3(-1, 0, 0)}]
		return
	var K := 3 if W > 0.45 * L else 2
	if pts.size() < 6:
		K = 1
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.z < b.z)
	var cen: Array[Vector2] = []
	for k in K:
		var q: Vector3 = pts[int((k + 0.5) / K * pts.size())]
		cen.append(Vector2(q.y, q.z))
	var asg := PackedInt32Array()
	asg.resize(pts.size())
	for it in 10:
		for i in pts.size():
			var bd := 1e9
			for k in K:
				var dd := Vector2(pts[i].y, pts[i].z).distance_squared_to(cen[k])
				if dd < bd:
					bd = dd
					asg[i] = k
		for k in K:
			var m := Vector2.ZERO
			var cnt := 0
			for i in pts.size():
				if asg[i] == k:
					m += Vector2(pts[i].y, pts[i].z)
					cnt += 1
			if cnt > 0:
				cen[k] = m / cnt
	nozzles = []
	var cell := maxf(box.size.y, box.size.z) / 12.0
	for k in K:
		var mx := 1e9
		var cnt := 0
		for i in pts.size():
			if asg[i] == k:
				mx = minf(mx, pts[i].x)
				cnt += 1
		if cnt == 0:
			continue
		var r := clampf(sqrt(float(cnt)) * cell * 0.45, 0.12 * minf(W, H), 0.3 * minf(W, H))
		nozzles.append({"p": Vector3(mx - 0.05, cen[k].x, cen[k].y), "r": r, "d": Vector3(-1, 0, 0)})


const VALID_NOZZLE_SHAPES := ["circle", "rect", "ring", "optic", "vent"]


static func _nozzle_float(ex: Dictionary, n3: Node3D, key: String, fallback: float) -> float:
	var raw: Variant = ex.get(key)
	if raw is float or raw is int:
		var fv := float(raw)
		if is_finite(fv) and absf(fv) <= 1e30:
			return fv
	raw = n3.get_meta(key, fallback)
	if raw is float or raw is int:
		var mv := float(raw)
		if is_finite(mv) and absf(mv) <= 1e30:
			return mv
	return fallback


# A4's kit ships carry an empty node per engine exit, hp_eng_<n> (tools/blender/a4/K1_DECISIONS.md: -Z points out of the
# bell along the plume, extras.radius is the bell radius; issue 3140 adds optional shape, width, height, aspect, recess,
# inner_r across all six factions with backwards-compatible inference for already-installed GLBs that only carry radius or aperture).
func _kit_nozzles(root: Node3D) -> void:
	var inv: Transform3D = root.global_transform.affine_inverse()
	if not inv.is_finite():
		return
	var found: Array = []
	for nd in root.find_children("hp_eng*", "Node3D", true, false):
		var n3: Node3D = nd as Node3D
		if n3 == null or String(n3.name).begins_with("fx_"):
			continue
		var xf: Transform3D = inv * n3.global_transform
		if not xf.is_finite():
			continue
		var d: Vector3 = -(xf.basis.z)
		var k: float = d.length()
		if not is_finite(k) or k < 1e-6 or k > 1e30:
			continue
		d /= k
		if not d.is_finite():
			continue
		var ex_raw: Variant = n3.get_meta("extras", {})
		var ex: Dictionary = ex_raw as Dictionary if ex_raw is Dictionary else {}
		var r: float = _nozzle_float(ex, n3, "radius", 0.0) * k
		if not is_finite(r) or r <= 0.0 or r > 1e30:
			r = clampf(0.12 * minf(W, H), 0.05, 3.0)
		var ap_w: float = 0.0
		var ap_h: float = 0.0
		var ap_raw: Variant = ex.get("aperture")
		if not (ap_raw is Array):
			ap_raw = n3.get_meta("aperture", [])
		if ap_raw is Array and (ap_raw as Array).size() >= 2:
			var ap_arr: Array = ap_raw as Array
			if (ap_arr[0] is float or ap_arr[0] is int) and (ap_arr[1] is float or ap_arr[1] is int):
				var aw := float(ap_arr[0]) * k
				var ah := float(ap_arr[1]) * k
				if is_finite(aw) and is_finite(ah) and aw > 0.0 and ah > 0.0 and aw <= 1e30 and ah <= 1e30:
					ap_w = aw
					ap_h = ah
		var raw_shape: Variant = ex.get("shape")
		if not (raw_shape is String or raw_shape is StringName):
			raw_shape = n3.get_meta("shape", "")
		var shape: String = String(raw_shape).strip_edges().to_lower() if (raw_shape is String or raw_shape is StringName) else ""
		if not VALID_NOZZLE_SHAPES.has(shape):
			shape = "rect" if (ap_w > 0.0 and ap_h > 0.0) else "circle"
		var width: float = _nozzle_float(ex, n3, "width", 0.0) * k
		if not is_finite(width) or width <= 0.0 or width > 1e30:
			width = ap_w if ap_w > 0.0 else r * 2.0
		var height: float = _nozzle_float(ex, n3, "height", 0.0) * k
		if not is_finite(height) or height <= 0.0 or height > 1e30:
			height = ap_h if ap_h > 0.0 else r * 2.0
		var aspect: float = _nozzle_float(ex, n3, "aspect", 0.0)
		if not is_finite(aspect) or aspect <= 0.0 or aspect > 1e30:
			aspect = width / maxf(height, 1e-4)
		var recess_raw: float = _nozzle_float(ex, n3, "recess", -1.0)
		var recess_authored: bool = is_finite(recess_raw) and recess_raw >= 0.0 and recess_raw <= 1e30
		var recess: float = recess_raw * k if recess_authored else -1.0
		if not is_finite(recess) or recess < 0.0 or recess > 1e30:
			recess = r * (0.25 if (shape == "optic" or shape == "vent") else 0.44)
			recess_authored = false
		var inner_r: float = _nozzle_float(ex, n3, "inner_r", 0.0) * k
		if not is_finite(inner_r) or inner_r <= 0.0 or inner_r > 1e30:
			inner_r = minf(width, height) * 0.45 if shape == "rect" else r * 0.50
		var entry: Dictionary = {
			"p": xf.origin, "r": r, "d": d, "shape": shape,
			"width": width, "height": height, "aspect": aspect,
			"recess": recess, "recess_authored": recess_authored, "inner_r": inner_r,
		}
		if ap_w > 0.0 and ap_h > 0.0:
			entry["aperture"] = Vector2(ap_w, ap_h)
		found.append(entry)
	if not found.is_empty():
		nozzles = found
		nozzles_from_kit = true


func _mount_row(side: String) -> Array:
	var out: Array = []
	var dir := Vector3(0, 0, -1) if side == "port" else (Vector3(0, 0, 1) if side == "stb" else Vector3(0, -1, 0))
	for f: float in [0.28, 0.1, -0.08, -0.26]:
		var x := c.x + f * L
		var from: Vector3
		if side == "top":
			from = Vector3(x, box.end.y + 5.0, c.z)
		else:
			from = Vector3(x, c.y + 0.15 * H, c.z - dir.z * (W + 5.0))
		var h := ray(from, dir)
		# issue 370: a station whose ray misses (a spire, a ring's hole) used to fall back to a point on the bounding box,
		# which on a hull that does not fill its box is empty space. Now it takes the seen surface sample (a ray hit)
		# nearest the station whose plating faces that side, or is left out when no plating faces that side at all.
		if h.is_empty():
			var bd := INF
			for i in sp.size():
				if sn[i].dot(-dir) < 0.25:
					continue
				var dd := absf(sp[i].x - x)
				if dd < bd:
					bd = dd
					h = {"p": sp[i], "n": sn[i]}
		if not h.is_empty():
			out.append(h)
	return out


# The guns that can bear on a point (ship frame), never firing backward: a target to the side gets the broadside on
# that side, a target ahead gets the bow and the forward top mounts, a target behind gets the top turrets.
# These are surface ray stations, the fallback for a hull with no authored gun points; effects ask guns() below.
# Returns [] when no station on that side found plating.
func mounts_for(target_local: Vector3, n: int) -> Array:
	var d = (target_local - c)
	d = d.normalized() if d.length() > 1e-4 else Vector3(1, 0, 0)
	var row: Array
	if d.x > 0.75:
		row = [{"p": bow, "n": Vector3(1, 0, 0)}]
		for m in mounts["top"]:
			if (m["p"] as Vector3).x > c.x:
				row.append(m)
	elif d.x < -0.6:
		row = mounts["top"]
	else:
		row = mounts["port"] if d.z >= 0.0 else mounts["stb"]
	var out: Array = []
	if row.is_empty():
		return out
	for i in n:
		out.append(row[i % row.size()])
	return out


# A point on the struck section, on the side facing `from` (ship frame).
# view (ship frame, optional): the direction toward the camera. F3: a hit also favours plating the camera can see, so a
# blast never goes off wholly behind the hull (d2: a torpedo on the underside of the Eclipse Tomb-ark's ring, facing
# down and away from the battle camera, was hidden by the ring itself).
func hit_point(from: Vector3, sec: int, quad: int = -1, view := Vector3.ZERO) -> Dictionary:
	var want = (from - c).normalized()
	if quad >= 0:
		want = quad_dir(quad)
	var best = -1
	var bs = -1e9
	for k in 24:
		var i = _rng.randi() % sp.size()
		var s = sn[i].dot(want) + _rng.randf() * 0.5 + maxf(sn[i].dot(view), -0.2) * 0.6
		if sec >= 0 and ssec[i] != sec:
			s -= 2.0
		if s > bs:
			bs = s
			best = i
	var p = sp[best]
	# the shot strikes the first plating on its line (F3: before, a point more than a quarter of the length behind other
	# hull was kept, so on a ring hull such as the Eclipse Tomb-ark a torpedo's whole blast went off hidden behind the rim)
	var h = ray(from, p - from)
	if not h.is_empty():
		return h
	return {"p": p, "n": sn[best]}


# Routine fire chooses real plating from the cached section. Prefer points first seen
# from the approach side and keep close shots in the same patch of plating.
func sampled_hit(from: Vector3, sec: int, quad: int = -1, view := Vector3.ZERO, near := Vector3.INF,
		volley_aim := false, hero := false, avoid := PackedVector3Array()) -> Dictionary:
	if sp.is_empty():
		return {"p": c, "n": (from - c).normalized()}
	var section := PackedInt32Array()
	if sec >= 0 and sec < _section_samples.size():
		section = _section_samples[sec]
	var whole_cloud := hero or section.is_empty()
	var count: int = sp.size() if whole_cloud else section.size()
	var incoming: Vector3 = (from - c).normalized()
	var want := quad_dir(quad) if quad >= 0 else incoming
	var best := 0
	var score := -INF
	var reach := maxf(box.size.dot(incoming.abs()) * 0.5, 0.001)
	var clustered := near.is_finite()
	var patch_radius_sq := maxf(L * L * 0.01, 0.001)
	# A primary hit uses the same 24 pairs of aim draws as hit_point().
	# PD, needle crawl and gun fallback never shift that sequence.
	var rng := _rng if volley_aim else _contact_rng
	for k in 24:
		var j := int(rng.randi() % count)
		var i := j if whole_cloud else section[j]
		var p: Vector3 = sp[i]
		var n: Vector3 = sn[i]
		var approach := (from - p).normalized()
		var entry: Vector3 = _sample_dirs[i] if i < _sample_dirs.size() else n
		var s := n.dot(want) + rng.randf() * 0.5 + maxf(n.dot(view), -0.2) * 0.6
		if hero:
			# Keep the old heavy shot's aim bias. Pushing these few shots
			# to the closest rim can put the full flash behind the ship.
			if sec >= 0 and ssec[i] != sec:
				s -= 2.0
		else:
			s += n.dot(incoming) * 0.65 + (p - c).dot(incoming) / reach + entry.dot(approach) * 0.8
		if clustered:
			s -= minf(p.distance_squared_to(near) / patch_radius_sq, 4.0)
		# Issue 3019 run 9 (Neon look r8: two of B21_11's three heavy hits on its aft ventral pod): a heavy hit keeps
		# clear of the ship's earlier heavy wounds, so each tears its own place. Scores only; the draws are unchanged.
		for q: Vector3 in avoid:
			s -= 3.0 * maxf(1.0 - p.distance_squared_to(q) / (L * L * 0.03), 0.0)
		# A sample shot from the other side of a hollow hull can be hidden by
		# its near rim. Prefer first-entry samples from this approach before
		# taking view, clumping or the rolled facing into account.
		if n.dot(approach) <= 0.0 or entry.dot(approach) <= 0.0:
			s -= 16.0
		if s > score:
			score = s
			best = i
	return {"p": sp[best], "n": sn[best], "sample": best}


# The facing quad's outward direction in the ship frame: 0 prow, 1 starboard, 2 rear, 3 port.
func quad_dir(quad: int) -> Vector3:
	return [Vector3(1, 0, 0), Vector3(0, 0, stb_z), Vector3(-1, 0, 0), Vector3(0, 0, -stb_z)][posmod(quad, 4)]


func random_sample(sec: int, up_bias := 0.0) -> Dictionary:
	var best = 0
	var bs = -1e9
	for k in 16:
		var i = _rng.randi() % sp.size()
		var s = _rng.randf() + sn[i].y * up_bias
		if sec >= 0 and ssec[i] != sec:
			s -= 3.0
		if s > bs:
			bs = s
			best = i
	return {"p": sp[best], "n": sn[best]}


# Issue 2966 r11: a seen plating sample of a section for a wound site, from a stream seeded by the hull and the site
# alone (the same site on the same hull every battle, whatever was fired before), facing part way up (ny range).
func site_sample(sec: int, key: int, ny := Vector2(-2.0, 2.0), up_bias := 0.0) -> Dictionary:
	if tm == null or sp.is_empty():
		return {}
	_site_rng.seed = hash([_site_seed, sec, key])
	var best := -1
	var bs := -1e9
	for k in 48:
		var i: int = _site_rng.randi() % sp.size()
		if sec >= 0 and ssec[i] != sec:
			continue
		var y: float = sn[i].y
		var s: float = _site_rng.randf() + y * up_bias - (0.0 if (y > ny.x and y < ny.y) else 2.0)
		if s > bs:
			bs = s
			best = i
	if best < 0:
		return {}
	_took("breach", "ray")
	return {"p": sp[best], "n": sn[best], "f": sn[best], "src": "ray"}


func shield_radii() -> Vector3:
	# issue 370: the bubble is centred on the core (shield_centre); it grows by the core's offset from the box centre so
	# it still covers the whole hull (its shape is issue 371's: a skin on the hull, HARDPOINTS.md "The shield surface")
	var o: Vector3 = (core - c).abs()
	return Vector3(L * 0.5 * 1.1 + 0.3 + o.x, H * 0.5 * 1.35 + 0.5 + o.y, W * 0.5 * 1.3 + 0.5 + o.z)


func shield_centre() -> Vector3:
	return core


func _rdir() -> Vector3:
	var z := _rng.randf() * 2.0 - 1.0
	var an := _rng.randf() * TAU
	var r := sqrt(1.0 - z * z)
	return Vector3(r * cos(an), r * sin(an), z)


# ---------------------------------------------------------------- the attach point service (issue 370)
# Every effect that starts on the ship asks here where it starts (RULEBOOK 6.7, "effects start on the ship"; the contract
# is docs/ship_pipeline/HARDPOINTS.md). The order of trust, for every point type:
#   1. the authored hard point for that weapon slot, bay, core, breach anchor, or braking jet;
#   2. else a surface ray onto the hull's own triangles (the hit and its outward normal);
#   3. else nothing: the effect is skipped, one line is logged per hull and point type, and the skip is counted.
# No path returns a point on the bounding box or a fraction of it. The box only aims the fallback rays; what a request
# gets back is either an authored point or a point a ray found on the plating. All in the root's frame, like the rest of
# this file. A request returns {"p", "n" (away from the hull), "f" (the effect's forward), "src"}, or {} for a skip.
# The engines read their hp_eng_* points in _kit_nozzles above (they already did before this job).

const HP_RE := {
	"gun": "^hp_w(\\d+)_([A-Za-z0-9_]+)_([FTPS])_(\\d+)$",
	"engine": "^hp_eng_(\\d+)$",
	"bay": "^hp_bay_(\\d+)$",
	"breach": "^hp_breach_(\\d+)$",
	"core": "^hp_core$",
	"rcs": "^hp_rcs_(\\d+)$",
	"board": "^hp_board_(\\d+)$",
}


# Issue 4811: the weapon slot a gun node serves, from its extras. The Daybreak's model files both deck turrets under slot 2, but
# the second (T2) is a gun of its own, slot 4, so losing one gun would jam both turrets or neither. A model that already says 4
# is left as it is. The battle's turrets and muzzles and the Shipyard's pins (shipyard_portrait.gd) all ask here.
static func gun_slot(hull_code: String, extras: Variant, slot: int) -> int:
	var second := hull_code == "V1b_r_23" and slot == 2 and extras is Dictionary and str(extras.get("socket", "")) == "T2"
	return 4 if second else slot


func _read_points(root: Node3D) -> void:
	points = {}
	rcs_mouths_authored = false
	for k in HP_RE:
		points[k] = []
	var inv := root.global_transform.affine_inverse()
	var res := {}
	for k in HP_RE:
		var re := RegEx.new()
		re.compile(HP_RE[k])
		res[k] = re
	for nd in root.find_children("hp_*", "Node3D", true, false):
		var n3 := nd as Node3D
		var nm := String(n3.name)
		for k in res:
			var m: RegExMatch = (res[k] as RegEx).search(nm)
			if m == null:
				continue
			var ex = n3.get_meta("extras", {})
			if not ex is Dictionary:
				ex = {}
			# Issue 3140: detect authored mouths/mouth_dir/mouth_dirs BEFORE the zero-axis guard so a broken/zero-scale modern
			# hp_rcs_* node still marks rcs_mouths_authored = true and skips cleanly instead of falling back to legacy.
			if k == "rcs" and (ex.has("mouths") or n3.has_meta("mouths") or ex.has("mouth_dir") or n3.has_meta("mouth_dir") or ex.has("mouth_dirs") or n3.has_meta("mouth_dirs")):
				rcs_mouths_authored = true
			var xf: Transform3D = inv * n3.global_transform
			var f: Vector3 = -xf.basis.z
			var u: Vector3 = xf.basis.y
			if not xf.is_finite() or f.length() < 1e-6 or u.length() < 1e-6:
				break   # a point with no axes is a broken point (HARDPOINTS.md "The frame and the node axes")
			var row := {"name": nm, "p": xf.origin, "n": u.normalized(), "f": f.normalized(), "ex": ex, "i": 0}
			# Issue 2292: extras.radius is in the glb's own units; "r" is it in this frame, like "p" (the ship is scaled
			# to its game length under the root, so a 1.6-long craft drawn 23 long has a bore radius 15 times its extras)
			var r_raw: Variant = ex.get("radius")
			var r_base: float = float(r_raw) if (r_raw is float or r_raw is int) else 0.0
			var r_scale: float = xf.basis.get_scale().x
			var r_scaled: float = r_base * r_scale if (is_finite(r_base) and r_base >= 0.0 and r_base <= 1e30 and is_finite(r_scale)) else 0.0
			row["r"] = r_scaled if (is_finite(r_scaled) and r_scaled >= 0.0 and r_scaled <= 1e30) else 0.0
			if k == "gun":
				row["slot"] = gun_slot(code, ex, int(ex.get("slot", m.get_string(1))))
				row["weapon"] = str(ex.get("weapon", m.get_string(2)))
				row["arc"] = str(ex.get("arc", m.get_string(3)))
				row["i"] = int(m.get_string(4))
				# Earlier Bladeback exports grouped both bow throats under bile spray.
				if code == "B21_11" and row["slot"] == 1 and row["weapon"] == "bioplasma" and row["arc"] == "F":
					if row["i"] == 0: row["weapon"] = "tendril"
					else: row["slot"] = 2
				if ex.has("iris") and ex.has("iris_exit"):
					var blades := root.find_child(str(ex["iris"]), true, false) as MeshInstance3D
					var exit_: Array = ex["iris_exit"]
					if blades != null and blades.find_blend_shape_by_name(&"IrisOpen") >= 0 and exit_.size() == 3:
						row["iris"] = blades
						row["iris_p"] = inv * blades.global_transform * Vector3(exit_[0], exit_[1], exit_[2])
				# issue 560: a muzzle under a turret node turns with it; keep it in the turret's own frame (at rest)
				var tk := _turret_above(n3, root)
				if tk >= 0:
					var ti: Transform3D = (turrets[tk]["xf"] as Transform3D).affine_inverse()
					row["tur"] = tk
					row["lp"] = ti * xf.origin
					row["lf"] = (ti.basis * f).normalized()
					row["ln"] = (ti.basis * u).normalized()
					if tk in flank_sacs:
						# Chorus mouths are posed attachment nodes. Glasswright
						# authoring points stay fixed and muzzle_at poses their FX.
						(turrets[tk]["mouth_nodes"] as Array).append([n3, n3.transform])
					(turrets[tk]["muzzles"] as Array).append(nm)
			elif k != "core":
				row["i"] = int(m.get_string(1))
				if k == "rcs":
					# Issue 3140: preserve exact modeled twin-bore RCS mouth origins/direction when exported on hp_rcs_*.
					# rcs_mouths_authored was already set above (before the zero-axis guard) whenever mouths or mouth_dir
					# is present, so any malformed or non-finite mount skips cleanly instead of falling back to legacy.
					var rcs_radius_ok := true
					for rk in ["radius", "bore_radius"]:
						if ex.has(rk):
							var rv: Variant = ex[rk]
							if not (rv is float or rv is int):
								rcs_radius_ok = false
							else:
								var rf := float(rv)
								var r_sc := rf * xf.basis.get_scale().x
								if not is_finite(rf) or rf < 0.0 or rf > 1e30 or not is_finite(r_sc) or r_sc > 1e30:
									rcs_radius_ok = false
					if not rcs_radius_ok and rcs_mouths_authored:
						break
					var raw_mouths: Variant = ex.get("mouths")
					if raw_mouths == null and n3.has_meta("mouths"):
						raw_mouths = n3.get_meta("mouths")
					if raw_mouths is Array and not (raw_mouths as Array).is_empty():
						var parsed_mouths: Array[Vector3] = []
						var mouths_valid := true
						for raw_m in (raw_mouths as Array):
							if raw_m is Array and (raw_m as Array).size() == 3:
								var ma := raw_m as Array
								if (ma[0] is float or ma[0] is int) and (ma[1] is float or ma[1] is int) and (ma[2] is float or ma[2] is int):
									var mv_x := float(ma[0])
									var mv_y := float(ma[1])
									var mv_z := float(ma[2])
									if is_finite(mv_x) and is_finite(mv_y) and is_finite(mv_z) and absf(mv_x) <= 1e30 and absf(mv_y) <= 1e30 and absf(mv_z) <= 1e30:
										var local_m := Vector3(mv_x, mv_y, mv_z)
										var xform_m: Vector3 = xf * local_m
										if local_m.is_finite() and xform_m.is_finite() and absf(xform_m.x) <= 1e30 and absf(xform_m.y) <= 1e30 and absf(xform_m.z) <= 1e30:
											parsed_mouths.append(xform_m)
										else:
											mouths_valid = false
											break
									else:
										mouths_valid = false
										break
								else:
									mouths_valid = false
									break
							elif raw_m is Vector3:
								var mv3 := raw_m as Vector3
								var xform_m3: Vector3 = xf * mv3
								if mv3.is_finite() and xform_m3.is_finite() and absf(xform_m3.x) <= 1e30 and absf(xform_m3.y) <= 1e30 and absf(xform_m3.z) <= 1e30:
									parsed_mouths.append(xform_m3)
								else:
									mouths_valid = false
									break
							else:
								mouths_valid = false
								break
						if mouths_valid and not parsed_mouths.is_empty():
							row["mouths"] = parsed_mouths
					var raw_mdir: Variant = ex.get("mouth_dir")
					if raw_mdir == null and n3.has_meta("mouth_dir"):
						raw_mdir = n3.get_meta("mouth_dir")
					if raw_mdir is Array and (raw_mdir as Array).size() == 3:
						var da := raw_mdir as Array
						if (da[0] is float or da[0] is int) and (da[1] is float or da[1] is int) and (da[2] is float or da[2] is int):
							var dx := float(da[0])
							var dy := float(da[1])
							var dz := float(da[2])
							if is_finite(dx) and is_finite(dy) and is_finite(dz) and absf(dx) <= 1e30 and absf(dy) <= 1e30 and absf(dz) <= 1e30:
								var local_d := Vector3(dx, dy, dz)
								var mv: Vector3 = xf.basis * local_d
								if local_d.is_finite() and mv.is_finite():
									var mlen := mv.length()
									if is_finite(mlen) and mlen > 1e-6:
										var mn := mv / mlen
										if mn.is_finite():
											row["mouth_dir"] = mn
					elif raw_mdir is Vector3:
						var dv3 := raw_mdir as Vector3
						var mv2: Vector3 = xf.basis * dv3
						if dv3.is_finite() and mv2.is_finite():
							var mlen2 := mv2.length()
							if is_finite(mlen2) and mlen2 > 1e-6:
								var mn2 := mv2 / mlen2
								if mn2.is_finite():
									row["mouth_dir"] = mn2
					var raw_mdirs: Variant = ex.get("mouth_dirs")
					if raw_mdirs == null and n3.has_meta("mouth_dirs"):
						raw_mdirs = n3.get_meta("mouth_dirs")
					if raw_mdirs is Array and row.has("mouths") and (raw_mdirs as Array).size() == (row["mouths"] as Array).size():
						var parsed_mdirs: Array[Vector3] = []
						var any_valid_mdir := false
						for raw_bd in (raw_mdirs as Array):
							var bd_n := Vector3.ZERO
							if raw_bd is Array and (raw_bd as Array).size() == 3:
								var bda := raw_bd as Array
								if (bda[0] is float or bda[0] is int) and (bda[1] is float or bda[1] is int) and (bda[2] is float or bda[2] is int):
									var bdx := float(bda[0])
									var bdy := float(bda[1])
									var bdz := float(bda[2])
									if is_finite(bdx) and is_finite(bdy) and is_finite(bdz) and absf(bdx) <= 1e30 and absf(bdy) <= 1e30 and absf(bdz) <= 1e30:
										var lbd := Vector3(bdx, bdy, bdz)
										var xbd: Vector3 = xf.basis * lbd
										if lbd.is_finite() and xbd.is_finite():
											var xbl := xbd.length()
											if is_finite(xbl) and xbl > 1e-6:
												var xbn := xbd / xbl
												if xbn.is_finite():
													bd_n = xbn
													any_valid_mdir = true
							elif raw_bd is Vector3:
								var bdv3 := raw_bd as Vector3
								var xbd2: Vector3 = xf.basis * bdv3
								if bdv3.is_finite() and xbd2.is_finite():
									var xbl2 := xbd2.length()
									if is_finite(xbl2) and xbl2 > 1e-6:
										var xbn2 := xbd2 / xbl2
										if xbn2.is_finite():
											bd_n = xbn2
											any_valid_mdir = true
							parsed_mdirs.append(bd_n)
						if any_valid_mdir:
							row["mouth_dirs"] = parsed_mdirs
			(points[k] as Array).append(row)
			break
	for k in points:
		(points[k] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a.get("slot", 0)) * 10000 + int(a["i"]) < int(b.get("slot", 0)) * 10000 + int(b["i"]))


# The core: hp_core when the hull has one. The contract gives the core no ray fallback (the death explosion has to start
# inside the hull) and calls a missing core a load error; an old hull without one still plays, from the centre of volume
# of its own triangles (never the box centre), and says so once.
func _find_core(faces: PackedVector3Array, geo: Dictionary) -> void:
	var pts: Array = points.get("core", [])
	core_authored = not pts.is_empty()
	if core_authored:
		core = pts[0]["p"]
		return
	core = c
	if faces.size() < 3:
		return
	if geo.has("fallback_core"):
		core = geo["fallback_core"]
	else:
		core = _volume_center(faces)
		if not geo.is_empty():
			geo["fallback_core"] = core
	if not formation:
		_attach_note("core", "load", "hp_core missing on %s (a load error, HARDPOINTS.md); the effects use the centre of volume of its triangles" % _who())


func _volume_center(faces: PackedVector3Array) -> Vector3:
	var vol := 0.0
	var acc := Vector3.ZERO
	var area := 0.0
	var aacc := Vector3.ZERO
	var i := 0
	while i + 2 < faces.size():
		var a: Vector3 = faces[i] - c
		var b: Vector3 = faces[i + 1] - c
		var d: Vector3 = faces[i + 2] - c
		var v := a.dot(b.cross(d)) / 6.0
		vol += v
		acc += (a + b + d) * (v * 0.25)
		var ar := (b - a).cross(d - a).length() * 0.5
		area += ar
		aacc += (a + b + d) * (ar / 3.0)
		i += 3
	if absf(vol) > 1e-6 * maxf(L * W * H, 1e-6):
		return c + acc / vol
	return c + aacc / area if area > 0.0 else c


func _who() -> String:
	return code if code != "" else "this hull"


# One count per request; one log line per hull, point type and outcome (a fallback, a skip) per battle.
func _took(kind: String, how: String) -> void:
	var row: Dictionary = attach_counts.get(kind, {"hp": 0, "ray": 0, "centre": 0, "skip": 0})
	row[how] = int(row.get(how, 0)) + 1
	attach_counts[kind] = row
	if how == "ray":
		if not HP_RE.has(kind):
			_attach_note(kind, how, "%s on %s: placed on the plating (a surface sample; not a hard point type)" % [kind, _who()])
		elif not (points.get(kind, []) as Array).is_empty():
			_attach_note(kind, how, "hp_%s on %s: no authored point fits this request; using the surface ray" % [_kind_name(kind), _who()])
		else:
			_attach_note(kind, how, "hp_%s missing on %s; using the surface ray" % [_kind_name(kind), _who()])
	elif how == "skip" and kind == "rcs" and rcs_mouths_authored:
		_attach_note(kind, how, "hp_rcs on %s: no matching authored vent, effect skipped" % _who())
	elif how == "skip":
		_attach_note(kind, how, "hp_%s on %s: no authored point and the surface ray missed; effect skipped" % [_kind_name(kind), _who()])


func _attach_note(kind: String, how: String, line: String) -> void:
	var key := kind + "|" + how
	if _attach_logged.has(key):
		return
	_attach_logged[key] = true
	print("[attach] " + line)


static func _kind_name(kind: String) -> String:
	return {"gun": "w", "engine": "eng"}.get(kind, kind)


# Every skip this hull made (the per-battle report, fx.gd attach_report).
func skipped() -> int:
	var n := 0
	for k in attach_counts:
		n += int(attach_counts[k].get("skip", 0))
	return n


# The plating a ray finds on the line through `through`, coming in from the `out` side: {p, n} or {}.
func surface(through: Vector3, out: Vector3) -> Dictionary:
	if out.length() < 1e-6:
		return {}
	var d := out.normalized()
	return ray(through + d * (box.size.length() + 5.0), -d)


func _hp(pt: Dictionary) -> Dictionary:
	return {"p": pt["p"], "n": pt["n"], "f": pt["f"], "src": "hp", "r": float(pt.get("r", 0.0))}


# Gun muzzles for one volley: n entries, one per shot (HARDPOINTS.md "When shots outnumber points"). slot is the weapon's
# index in the ship's data.js list (the rules' fire event "weapon"; -1 when unknown), weapon its id. bow_first: a heavy
# forward weapon (lance, torpedo) with a target ahead, which on a hull with no authored point fires from the bow.
# With neither a point nor plating that bears the effects are skipped, except a known jammed battery uses the hull.
func guns(slot: int, weapon: String, target_local: Vector3, n: int, bow_first := false, exact := false) -> Array:
	n = maxi(n, 1)
	var d := target_local - core
	d = d.normalized() if d.length() > 1e-4 else Vector3(1, 0, 0)
	var pts := _gun_points(slot, weapon, target_local, d)
	var out: Array = []
	var had_mounts := not pts.is_empty()
	var had_fitted := pts.any(func(item: Dictionary) -> bool: return int(item.get("tur", -1)) >= 0 and bool(turrets[int(item["tur"])].get("fitted_weapon", false)))
	pts = _unjammed_points(pts)
	if not pts.is_empty():
		var key := "%d|%s" % [slot, weapon]
		var off: int = int(_gun_turn.get(key, posmod(hash(code + key), pts.size())))
		var aims := {}     # issue 560: each turret this volley uses turns once, toward the target, before its shots
		for i in n:
			var pt: Dictionary = pts[posmod(off + i, pts.size())]
			if pt.has("tur"):
				var tk: int = int(pt["tur"])
				if not aims.has(tk):
					aims[tk] = turret_aim(tk, target_local, turret_clock)
				out.append(_turned(pt, aims[tk]))
			else:
				var muzzle := _hp(pt)
				if pt.has("iris"):
					muzzle["p"] = pt["iris_p"]
					muzzle["iris"] = pt["iris"]
				out.append(muzzle)
			_took("gun", "hp")
		_gun_turn[key] = off + 1
		return out
	var flex_blocked := (not flank_sacs.is_empty() and (_uses_flank_sac(weapon) or not _has_fixed_weapon(weapon))) \
		or uses_fitted_weapon(slot, weapon) or had_fitted
	if flex_blocked:
		# A missing or jammed flexing muzzle must not turn into a gun on the skin.
		_attach_note("gun", "skip", "hp_w on %s: no authored flex-skin muzzle bears; no surface ray" % _who())
		for i in n:
			out.append({})
			_took("gun", "skip")
		return out
	# no usable authored point: the plating found by the station rays (cast once at analyse, the same each shot)
	# (the bow is a ray hit too: _find_bow's ray from ahead, or the foremost surface sample when that ray finds a hole)
	var from_bow := bow_first and d.x > 0.5
	var src := "bow" if from_bow else "ray"
	var row: Array = []
	if tm != null:
		row = [{"p": bow, "n": Vector3(1, 0, 0)}] if from_bow else mounts_for(target_local, n)
	# A visual jam can freeze every barrel for a rules-approved volley. Keep the shot on the hull without moving
	# those barrels, even if the model has no station facing the target.
	if had_mounts and row.is_empty():
		if tm != null:
			var plate := surface(core, d) if exact else sampled_hit(target_local, -1)
			row = [plate if not plate.is_empty() else hit_point(target_local, -1)]
			src = "ray"
		else:
			row = [{"p": core, "n": d}]
			src = "centre"
	for i in n:
		if row.is_empty():
			out.append({})
			_took("gun", "skip")
		else:
			var m: Dictionary = row[i % row.size()]
			out.append({"p": m["p"], "n": m["n"], "f": d, "src": src})
			_took("gun", "centre" if src == "centre" else "ray")
	return out


func _unjammed_points(pts: Array) -> Array:
	return pts.filter(func(pt: Dictionary) -> bool: return not (pt.has("tur") and turret_jammed(int(pt["tur"]))))


func uses_fitted_weapon(slot: int, weapon: String) -> bool:
	for t in turrets:
		if t.get("fitted_weapon", false) and (t["slot"] == slot if slot >= 0 else t["weapon"] == weapon):
			return true
	return false


func _uses_flank_sac(weapon: String) -> bool:
	if weapon.is_empty():
		return false
	for pt in points.get("gun", []):
		if int(pt.get("tur", -1)) in flank_sacs and str(pt["weapon"]) == weapon:
			return true
	return false


func _has_fixed_weapon(weapon: String) -> bool:
	if weapon.is_empty():
		return false
	for pt in points.get("gun", []):
		if int(pt.get("tur", -1)) not in flank_sacs and str(pt["weapon"]) == weapon:
			return true
	return false


func _has_slot_fixed_weapon(slot: int, weapon: String) -> bool:
	if slot < 0 or weapon.is_empty():
		return false
	for pt in points.get("gun", []):
		if int(pt["slot"]) == slot and int(pt.get("tur", -1)) not in flank_sacs and str(pt["weapon"]) == weapon:
			return true
	return false


static func _weapon_family(weapon: String) -> String:
	match weapon:
		"battery", "hbattery", "autocannon", "scatter":
			return "shell"
		"turbo", "hturbo", "laser", "turret", "shard":
			return "energy"
		"gauss":
			return "gauss"
		"torp", "htorp", "startorp":
			return "ordnance"
		"lance", "ion", "pulsar", "nlance", "doom":
			return "beam"
		"flak", "gsentry", "spores":
			return "flak"
		"bioplasma", "tendril":
			return "bio"
		"guns", "bombs", "sporeb":
			return "craft"
	return ""


# Every tier checks bearing and reach. The exact slot and weapon win among usable muzzles, followed by the weapon on
# another slot, another weapon on the requested slot, then a compatible weapon-family mount on this hull (e.g. hbattery
# onto battery broadside barrels, hturbo onto turbo turrets, htorp onto torp tubes) before any plating fallback.
func _gun_points(slot: int, weapon: String, target_local: Vector3, d: Vector3) -> Array:
	var same: Array = []
	var by_weapon: Array = []
	var by_slot: Array = []
	var by_family: Array = []
	var by_flex: Array = []
	var want_family := _weapon_family(weapon)
	var fitted := uses_fitted_weapon(slot, weapon)
	var slot_has_fixed := _has_slot_fixed_weapon(slot, weapon)
	for pt in points.get("gun", []):
		var pt_weapon := str(pt["weapon"])
		var ws: bool = weapon != "" and pt_weapon == weapon
		var matches_slot: bool = slot >= 0 and int(pt["slot"]) == slot
		var matches_family: bool = want_family != "" and _weapon_family(pt_weapon) == want_family
		var k := int(pt.get("tur", -1))
		var weapon_skin: bool = k >= 0 and turrets[k].get("fitted_weapon", false)
		if fitted and (not weapon_skin or k not in flex_mounts):
			continue
		# A fixed iris, flank sac or fitted socket belongs only to its authored weapon.
		if weapon_skin or k in flank_sacs or pt.has("iris"):
			if not ws or (slot >= 0 and not matches_slot):
				# Lowest-priority fallback for shared variants whose slot shifted (i_song_w slot 1
				# turret T -> I15_11 slot 2 turret_0) or widened a fixed same-weapon slot (b_razor_s
				# slot 1 tendril T -> B21_11 slot 0 flank sacs). Never overrides by_slot/by_family
				# or jammed fitted mounts on their own slot.
				if ws and slot >= 0 and not matches_slot and _bears(pt, target_local, d):
					if (weapon_skin and not fitted and k in flex_mounts) or (k in flank_sacs and slot_has_fixed):
						by_flex.append(pt)
				continue
		if not flank_sacs.is_empty() and pt_weapon == "tendril" and k not in flank_sacs:
			# Only the forward slot owns the fixed bow throat. Ignore obsolete deck points.
			if pt.get("arc") != "F" or not matches_slot or not ws: continue
		if not (ws or matches_slot or matches_family) or not _bears(pt, target_local, d):
			continue
		if matches_slot:
			by_slot.append(pt)
			if ws:
				same.append(pt)
		if ws:
			by_weapon.append(pt)
		if matches_family:
			by_family.append(pt)
	if not same.is_empty():
		return same
	if not by_weapon.is_empty():
		return by_weapon
	if not by_slot.is_empty():
		return by_slot
	if not by_family.is_empty():
		return by_family
	return by_flex


func _bears(pt: Dictionary, target_local: Vector3, d: Vector3) -> bool:
	if pt.has("tur"):
		var k: int = pt["tur"]
		if k in flank_sacs:
			var side: float = (pt["p"] as Vector3).z - core.z
			# A rules-approved shot can use either flank on the centreline. The sac
			# clamps its visual aim, even outside the idle tracking cone.
			return side * d.z >= -0.001
		# Rules measure the bow arc from ship centre. The Dominion's core sits farther
		# forward, so keep the slot's own muzzle and let turret_aim enforce clearance.
		if turrets[k].get("dominion_bow", false):
			return true
		return turret_reaches(k, target_local)
	return maxf((pt["f"] as Vector3).dot(d), (pt["n"] as Vector3).dot(d)) > 0.2


# A wing launch: the i-th hangar mouth; else the plating facing up and toward the target, on the line through the core.
func bay(i: int, toward_local: Vector3) -> Dictionary:
	var pts: Array = points.get("bay", [])
	if not pts.is_empty():
		_took("bay", "hp")
		var pt: Dictionary = pts[posmod(i, pts.size())]
		var r := _hp(pt)
		r["bay"] = int(pt["i"])   # issue 1543: which hp_bay_<n>, so launch() opens that mouth's door
		return r
	var d := toward_local - core
	d.y = 0.0
	var out := (d.normalized() + Vector3.UP).normalized() if d.length() > 1e-4 else Vector3.UP
	var h := surface(core, out)
	if h.is_empty():
		h = surface(core, Vector3.UP)   # a ring's hole or a wing's gaps: the deck seen from straight above
	if h.is_empty() and tm != null:
		var bs := -INF
		for j in sp.size():   # the seen sample (a ray hit) that faces most up and toward the craft's way
			var sc: float = sn[j].dot(out)
			if sc > bs:
				bs = sc
				h = {"p": sp[j], "n": sn[j]}
	if h.is_empty():
		_took("bay", "skip")
		return {}
	_took("bay", "ray")
	return {"p": h["p"], "n": h["n"], "f": h["n"], "src": "ray"}


# The core: launches aim at it, the shield centres on it, the ship's own pulses and jump flash start there.
func core_point() -> Dictionary:
	if core_authored:
		_took("core", "hp")
		return {"p": core, "n": Vector3.UP, "f": Vector3(1, 0, 0), "src": "hp"}
	if tm == null:
		_took("core", "skip")
		return {}
	_took("core", "centre")
	return {"p": core, "n": Vector3.UP, "f": Vector3(1, 0, 0), "src": "centre"}


const BREACH_CENTRE_WIDTH := 0.01


# A fork's inner wall can face the shooter across the centreline. Trust a lateral normal there.
# On a deck both flanks face up, so use position outside a small band of centreline noise.
func breach_side(p: Vector3, n: Vector3, hit: Dictionary) -> bool:
	var outward: Vector3 = hit.n
	var facing := n.dot(outward)
	if absf(outward.z) > 0.5 and absf(n.z) > 0.05:
		return facing > 0.0 and n.z * outward.z > 0.0
	var epsilon := W * BREACH_CENTRE_WIDTH
	if absf(p.z) <= epsilon or absf(hit.p.z) <= epsilon:
		return facing > 0.0
	return facing >= 0.0 and p.z * hit.p.z > 0.0


# A single authored site often serves only the far flank. Try the actual contact, then the nearest
# clear triangle sample in this section, without drawing from the weapon aim stream.
func breach_surface(sec: int, hit: Dictionary, clear: Callable) -> Dictionary:
	if tm == null:
		return {}
	var best := {}
	if section_of(hit.p.x) == sec:
		var contact := contact_surface(hit.p, hit.n)
		if not contact.is_empty() and section_of(contact.p.x) == sec and breach_side(contact.p, contact.n, hit) \
				and (not clear.is_valid() or clear.call(contact.p)):
			best = contact
	if best.is_empty() and sec >= 0 and sec < _section_samples.size():
		var nearest := INF
		for j in _section_samples[sec]:
			var distance := sp[j].distance_squared_to(hit.p)
			if distance >= nearest or not breach_side(sp[j], sn[j], hit):
				continue
			if clear.is_valid() and not clear.call(sp[j]):
				continue
			best = {"p": sp[j], "n": sn[j]}
			nearest = distance
	if best.is_empty():
		return {}
	_took("breach", "ray")
	return {"p": best.p, "n": best.n, "f": best.n, "src": "ray"}


# Saved views keep authored order. A live hit prefers clear plating on its flank. The upper-edge
# filter applies in both cases, and a slid first breach reserves both its original and final sites.
func breach_point(sec: int, nth: int, ny := Vector2(-2.0, 2.0), hit := {}, claimed := Vector3.INF,
		clear := Callable(), raw_claimed := Vector3.INF) -> Dictionary:
	var index := -1
	var best := {}
	var best_rank := 5
	var nearest := INF
	# Use the same centreline tolerance for distance ties between mirrored sites.
	var target: Vector3 = hit.get("p", Vector3.ZERO)
	if absf(target.z) <= W * BREACH_CENTRE_WIDTH:
		target.z = 0.0
	for pt in points.get("breach", []):
		var p: Vector3 = pt["p"]
		var s := int(SEC_NAMES.get(str((pt["ex"] as Dictionary).get("section", "")), section_of(p.x)))
		if s != sec:
			continue
		index += 1
		if p.is_equal_approx(claimed) or p.is_equal_approx(raw_claimed):
			continue
		var n: Vector3 = pt["n"]
		if n.y <= ny.x or n.y >= ny.y:
			continue
		if hit.is_empty():
			if index >= nth:
				best = pt
				break
			continue
		var rank := 0 if breach_side(p, n, hit) else 2
		if clear.is_valid() and not clear.call(p):
			rank += 1
		var distance := p.distance_squared_to(target)
		if rank < best_rank or (rank == best_rank and distance < nearest):
			best = pt
			best_rank = rank
			nearest = distance
	if not hit.is_empty() and nth == 0 and best_rank >= 2:
		var surface := breach_surface(sec, hit, clear)
		if not surface.is_empty():
			return surface
	if best.is_empty():
		return {}
	_took("breach", "hp")
	return _hp(best)


# A seen point of a section from the visible surface samples (each one a ray hit on the plating), for wounds where the
# hull has no anchor left; {} on a hull with no triangles, whose samples are box faces.
func surface_sample(sec: int, up_bias := 0.0, kind := "breach") -> Dictionary:
	if tm == null:
		_took(kind, "skip")
		return {}
	_took(kind, "ray")
	var h := random_sample(sec, up_bias)
	return {"p": h["p"], "n": h["n"], "f": h["n"], "src": "ray"}


# Issue 3140: a fresh export's vent may fire only when it carries both modeled mouths and a bore direction. Returns that
# unit direction, or ZERO for a malformed vent, which must never fire.
static func _valid_rcs_dir(pt: Dictionary) -> Vector3:
	var raw_mouths: Variant = pt.get("mouths")
	if not (raw_mouths is Array) or (raw_mouths as Array).is_empty():
		return Vector3.ZERO
	for raw_m in (raw_mouths as Array):
		if not (raw_m is Vector3) or not (raw_m as Vector3).is_finite():
			return Vector3.ZERO
	var raw_mdir: Variant = pt.get("mouth_dir")
	if not (raw_mdir is Vector3):
		return Vector3.ZERO
	var mdir := raw_mdir as Vector3
	var mlen := mdir.length()
	if not mdir.is_finite() or not is_finite(mlen) or mlen <= 1e-5:
		return Vector3.ZERO
	var mn := mdir / mlen
	return mn if mn.is_finite() else Vector3.ZERO


# Probe without counting a skip until all allowed authored mounts have been tried.
func _rcs_mount(near: Vector3, out: Vector3, dir_check: Vector3, any_end: bool) -> Dictionary:
	var best := {}
	var bd := INF
	for pt in points.get("rcs", []):
		var p: Vector3 = pt["p"]
		var mn := Vector3.ZERO
		if rcs_mouths_authored:
			mn = _valid_rcs_dir(pt)
			if mn == Vector3.ZERO:
				continue
		# Issue 4391: the Glasswrights (I11_37, I16_11) seat every vent level with the core, so no vent is above or below it.
		# For a lift, a vent at that height counts on whichever side its own bore points to.
		var waterline := mn != Vector3.ZERO and absf(out.y) > 0.99 and absf(p.y - core.y) <= 0.02 * L and mn.dot(out) > 0.20
		if not waterline and (p - core).dot(out) <= 0.0:
			continue
		if not any_end and signf(p.x - core.x) != signf(near.x - core.x) and absf(p.x - near.x) > 0.25 * L:
			continue
		if mn != Vector3.ZERO and dir_check != Vector3.ZERO and mn.dot(dir_check) <= 0.25:
			continue
		var dd := p.distance_to(near)
		if dd < bd:
			bd = dd
			best = pt
	return best


# A braking, side or turning jet: the authored hp_rcs on that side nearest `near` (and on the same end of the hull);
# else the plating on the line through `through` seen from the `out` side; else nothing. `out` is the side the gas
# leaves from. near and through are aims only: what comes back is an authored point or a ray hit.
# Issue 3140: optional `want_dir` filters fresh exports carrying modeled `mouth_dir` so only nozzles aligned with
# the requested jet axis (dot > 0.25) are selected instead of firing sideways across the bore.
# any_end (issue 3157 run 6, idle station-keeping trims): the nearest authored nozzle on that side wherever it sits along
# the hull. The hard point contract asks only for one forward pair (tools/blender/kits/shared/hardpoints.py), so on a hull
# without aft nozzles the aft aim of a pair found no authored point and the trim dropped it (Neon idle r5: V17_37, I16_11,
# C16s_23 lost half their trims).
func jet(near: Vector3, through: Vector3, out: Vector3, want_dir := Vector3.ZERO, any_end := false) -> Dictionary:
	var dir_check := want_dir.normalized() if want_dir.length() > 1e-5 else Vector3.ZERO
	var best := _rcs_mount(near, out, dir_check, any_end)
	var lateral := Vector3.ZERO
	var lift := absf(out.y) > 0.99 and out.x == 0.0 and out.z == 0.0
	if best.is_empty() and rcs_mouths_authored:
		# Couple, side and lift aims may share one installed end. Keep the side and bore direction strict.
		if not any_end and (lift or (absf(out.z) == 1.0 and out.x == 0.0 and out.y == 0.0)):
			best = _rcs_mount(near, out, dir_check, true)
		# Retro and aft aims carry a port/starboard component. On transverse-only hulls, fire a
		# matched pair in their own directions. Never redirect an arbitrary recoil or lift request.
		elif absf(out.x) == 1.0 and out.y == 0.0 and out.z == 0.0 and dir_check.z != 0.0:
			lateral = Vector3.BACK * signf(dir_check.z)
			if not _rcs_mount(near, -lateral, -lateral, true).is_empty():
				best = _rcs_mount(near, lateral, lateral, true)
	if not best.is_empty():
		_took("rcs", "hp")
		var hit := {"p": best["p"], "n": out.normalized(), "f": best["f"], "src": "hp"}
		if lateral != Vector3.ZERO:
			hit["lateral_dir"] = lateral
			hit["n"] = lateral
		if best.has("mouths"):
			hit["mouths"] = best["mouths"]
		if best.has("mouth_dir"):
			hit["mouth_dir"] = best["mouth_dir"]
		if best.has("mouth_dirs"):
			hit["mouth_dirs"] = best["mouth_dirs"]
		if float(best.get("r", 0.0)) > 0.0:
			hit["r"] = float(best["r"])
		return hit
	# Issue 3140: a fresh export carrying modeled hp_rcs_* mouths never falls back to a bare-plating surface ray
	# when no modeled block sits at the requested end/side (legacy pre-export GLBs keep the surface-ray fallback).
	if rcs_mouths_authored:
		# Issue 4391: a hull built with belly vents only, or back vents only (D9_23, H8_23), has no vent for the other lift
		# and simply does without. That is its design, not a missed vent. A malformed export has no usable vent at all and
		# still counts as skipped.
		if lift and (points.get("rcs", []) as Array).any(func(pt: Dictionary) -> bool: return _valid_rcs_dir(pt) != Vector3.ZERO):
			return {}
		_took("rcs", "skip")
		return {}
	var h := surface(through, out)
	if h.is_empty() and tm != null:
		# a tower's spire or a ring's hole: the seen sample (a ray hit) nearest the aim whose plating faces the gas's way
		var o2 := out.normalized()
		var bd2 := INF
		for j in sp.size():
			if sn[j].dot(o2) < 0.25:
				continue
			var dd2: float = sp[j].distance_to(near)
			if dd2 < bd2:
				bd2 = dd2
				h = {"p": sp[j], "n": sn[j]}
	if h.is_empty():
		_took("rcs", "skip")
		return {}
	_took("rcs", "ray")
	return {"p": h["p"], "n": h["n"], "f": h["n"], "src": "ray"}


# ---------------------------------------------------------------- turrets (issue 560)
# RULEBOOK 6.17 (Ryan, Nov 11 2026, R219: "I agree with your design on turrets"): turret guns turn to face their target when
# they fire; fixed side guns (casemates, broadside batteries) stay fixed. A turret is a node turret_<n> in the ship
# (docs/ship_pipeline/HARDPOINTS.md "Turrets"): its local +Y is the turning axis through the ring centre, its local -Z the
# rest aim, its turning mesh and its hp_w muzzles are its children. A hull without turret nodes (every A4 hull and the round 7
# recipe export) has none here, and its guns never move.
# Before a turret's shots, guns() turns it toward the target: the goal is the target's bearing, clamped to the turret's arc and
# to the yaws where its barrels stay clear of its own ship (checked once at analyse against the hull and the fixed parts); the
# traverse is eased in and out (a cubic that starts at the turret's current speed and ends at rest: never a snap, RULEBOOK 7.1);
# each shot from that turret is held back until the turret arrives (the volley's "lead") and leaves the muzzle where the turned
# barrel puts it; TURN_HOLD after its last shot the turret trains back to rest the same way. Its pose is a pure function of the
# effect clock (fx.now), so a hurried or slowed clock turns it in step with the shots; fx_ship.update writes the pose onto the
# node every frame. The rules never see any of it (RULEBOOK 7.4): the volley's shots, hits and targets are the rules' own.
const TURRET_RE := "^turret_(\\d+)$"
const TURN_RATE := 150.0     # degrees a second: a traverse's average rate (eased, so the peak is 1.5 times this); a tuning value
const TURN_MIN := 0.3        # seconds: the shortest traverse, so even a small correction eases in and out
const TURN_MAX := 2.4        # seconds: the longest (the far way round a blocked sector), so TURN_RATE holds; a tuning value
const TURN_ACC := 900.0      # degrees a second squared: the most a traverse speeds up or slows down (no lurch); a tuning value
const BARREL_KICK_T := 0.19  # seconds from shot to the barrel returning to battery
const TURN_HOLD := 0.9       # seconds a turret holds its aim after its last shot before it trains back to rest
const CLEAR_STEP := 2.0      # degrees between the barrel clearance samples at analyse
const FLANK_TRACK_ARC := 92.0  # keep far-side sacs at rest
var turrets: Array = []      # {node, name, id, rest (its local transform), xf (root frame at rest), lo, hi, ymin, ymax, full, segs, ...}
var turret_clock := 0.0      # the effect clock now (fx.now): fx_ship.update and every volley set it before guns()
var _turret_of := {}         # turret node instance id -> index
var flank_sacs: Array[int] = []
var flex_mounts: Array[int] = []
var _iris_fire := {}
var _flank_target := Callable()
var _flank_until := -INF
var _flank_next := -INF


func _read_turrets(root: Node3D) -> void:
	turrets = []
	_turret_of = {}
	flank_sacs.clear()
	flex_mounts.clear()
	_iris_fire.clear()
	_flank_target = Callable()
	var inv := root.global_transform.affine_inverse()
	var re := RegEx.new()
	re.compile(TURRET_RE)
	var found: Array = []
	for nd in root.find_children("turret_*", "Node3D", true, false):
		var n3 := nd as Node3D
		var ex = n3.get_meta("extras", {})
		if not ex is Dictionary:
			ex = {}
		var m := re.search(String(n3.name))
		if m == null and str(ex.get("kind", "")) != "turret":
			continue
		found.append([int(m.get_string(1)) if m != null else 1000 + found.size(), n3, ex])
	found.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	for row in found:
		var n3: Node3D = row[1]
		var ex: Dictionary = row[2]
		var skin := {}
		if ex.has("skin_bone"):
			var rigs := n3.find_children("*", "Skeleton3D", true, false)
			var rig := rigs[0] as Skeleton3D if rigs.size() == 1 else null
			var bone := rig.find_bone(str(ex["skin_bone"])) if rig != null else -1
			var limit := float(ex.get("skin_yaw", 0.0))
			var fitted := str(ex.get("skin_role", "")) == "weapon"
			var valid_limit := is_equal_approx(limit, 180.0) if fitted else (limit >= 30.0 and limit <= 40.0)
			if bone < 0 or not valid_limit:
				push_error("Invalid flexing mount rig %s on %s" % [n3.name, code])
			else:
				var bind := rig.get_bone_rest(bone).basis
				var local := bind.inverse() * rig.global_basis.inverse() * n3.global_basis
				skin = {"rig": rig, "bone": bone, "bind": bind.get_rotation_quaternion(), "axis": local.y.normalized(),
					"pitch_axis": local.x.normalized(), "skin_yaw": limit,
					"full": fitted, "ymin": -limit, "ymax": limit, "mouth_nodes": [], "seat": int(ex.get("flank_seat", 0))}
				if ex.has("skin_contact") and ex.has("skin_normal"):
					var p: Array = ex["skin_contact"]
					var n: Array = ex["skin_normal"]
					skin["contact"] = Vector3(p[0], p[1], p[2])
					skin["normal"] = Vector3(n[0], n[1], n[2])
				flex_mounts.append(turrets.size())
				if not fitted:
					flank_sacs.append(turrets.size())
		_turret_of[n3.get_instance_id()] = turrets.size()
		turrets.append({"node": n3, "name": String(n3.name), "id": str(ex.get("id", n3.name)), "rest": n3.transform,
			"fitted_weapon": str(ex.get("skin_role", "")) == "weapon", "slot": gun_slot(code, ex, int(ex.get("slot", -1))), "weapon": str(ex.get("weapon", "")),
			"xf": inv * n3.global_transform, "lo": float(ex.get("arc_lo", -180.0)), "hi": float(ex.get("arc_hi", 180.0)),
			"muzzles": [], "ymin": -180.0, "ymax": 180.0, "full": true, "blocked": [], "segs": [], "yaw": 0.0, "aims": 0})
		(turrets[-1] as Dictionary).merge(skin, true)
		# The installed Dominion still tags its two shoulder mounts with the old broadside limits.
		if code == "H10_23" and ex.get("socket") in ["HP", "HS"] and ex.get("weapon") == "hturbo":
			turrets[-1]["dominion_bow"] = true
			turrets[-1]["lo"] = -60.0
			turrets[-1]["hi"] = 60.0


# The turret a node hangs under (its nearest turret ancestor below the root), or -1.
func _turret_above(n: Node, root: Node) -> int:
	var p := n.get_parent()
	while p != null and p != root:
		if _turret_of.has(p.get_instance_id()):
			return int(_turret_of[p.get_instance_id()])
		p = p.get_parent()
	return -1


# A direction's bearing from the bow in degrees, + to port (the frame of the arcs: core.js inArc, HARDPOINTS.md "Turrets").
func bearing_of(d: Vector3) -> float:
	return rad_to_deg(atan2(d.dot(Vector3(0, 0, -stb_z)), d.x))


static func _in_arc(b: float, lo: float, hi: float) -> bool:
	for w: float in [0.0, 360.0, -360.0]:
		if b + w >= lo - 1e-3 and b + w <= hi + 1e-3:
			return true
	return false


# A turret's root-frame transform at a yaw (degrees) about its own +Y.
func turret_xf(k: int, yaw: float) -> Transform3D:
	return (turrets[k]["xf"] as Transform3D) * Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), Vector3.ZERO)


# A strike near the crown uses the existing Chorus wound decal and leak. Pick
# in the same bind frame as the hull hit solver, then follow the drawn bone.
func flank_contact_near(point: Vector3) -> int:
	var nearest := -1
	var best := pow(L * 0.038, 2)
	for k in flex_mounts:
		var t: Dictionary = turrets[k]
		if not t.has("contact"):
			continue
		var d := point.distance_squared_to((t["xf"] as Transform3D) * (t["contact"] as Vector3))
		if d < best:
			best = d
			nearest = k
	return nearest


func flank_contact(k: int, at_rest := false) -> Dictionary:
	var t: Dictionary = turrets[k]
	var pose := turret_xf(k, 0.0 if at_rest else float(t["yaw"]))
	return {"p": pose * (t["contact"] as Vector3), "n": (pose.basis * (t["normal"] as Vector3)).normalized()}


func flank_delta(k: int) -> Transform3D:
	var t: Dictionary = turrets[k]
	return turret_xf(k, float(t["yaw"])) * (t["xf"] as Transform3D).affine_inverse()


func drops_from_wreck(mi: MeshInstance3D, root: Node3D) -> bool:
	return _turret_above(mi, root) in flex_mounts or mi.has_meta("extras") and (mi.get_meta("extras") as Dictionary).has("gw_iris")


# Same effect clock as the lance. The original hard point and the shot's
# scheduled fire time are unchanged, but the flash comes out of the skin.
func iris_fire(blades: MeshInstance3D, t: float) -> void:
	if not is_instance_valid(blades):
		return
	if not _iris_fire.has(blades):
		_iris_fire[blades] = []
	(_iris_fire[blades] as Array).append(t)


func _iris_step(t: float) -> void:
	for blades in _iris_fire.keys():
		if not is_instance_valid(blades):
			_iris_fire.erase(blades)
			continue
		var times: Array = _iris_fire[blades]
		var aperture := 0.0
		for at in times:
			aperture = maxf(aperture, smoothstep(at - 0.10, at, t) * (1.0 - smoothstep(at + 0.10, at + 0.28, t)))
		blades.set_blend_shape_value(blades.find_blend_shape_by_name(&"IrisOpen"), aperture)
		times = times.filter(func(at: float) -> bool: return t < at + 0.28)
		if times.is_empty():
			_iris_fire.erase(blades)
		else:
			_iris_fire[blades] = times


# Where a turret muzzle is, and where it points, with its turret at a yaw: {"p", "n", "f"} in the root frame.
func muzzle_at(pt: Dictionary, yaw: float) -> Dictionary:
	var T := turret_xf(int(pt["tur"]), yaw)
	return {"p": T * (pt["lp"] as Vector3), "f": (T.basis * (pt["lf"] as Vector3)).normalized(), "n": (T.basis * (pt["ln"] as Vector3)).normalized()}


func _turned(pt: Dictionary, aim: Dictionary) -> Dictionary:
	var m := muzzle_at(pt, float(aim["yaw"]))
	m["src"] = "hp"
	m["r"] = float(pt.get("r", 0.0))
	m["tur"] = int(pt["tur"])
	m["yaw"] = float(aim["yaw"])
	m["arrive"] = float(aim["arrive"])
	m["clamped"] = bool(aim["clamped"])
	if m["tur"] in flank_sacs:
		m["seat"] = turrets[m["tur"]]["seat"]
	return m


# The barrels' bearing at a yaw (the first muzzle's aim, flattened into the ship's plane).
func _barrel_bearing(k: int, yaw: float) -> float:
	var pt := _first_muzzle(k)
	var f: Vector3 = (turret_xf(k, yaw).basis * ((pt["lf"] as Vector3) if not pt.is_empty() else Vector3(0, 0, -1))).normalized()
	return bearing_of(f)


func _first_muzzle(k: int) -> Dictionary:
	for pt in points.get("gun", []):
		if int(pt.get("tur", -1)) == k:
			return pt
	return {}


# Once per hull: the yaws each turret may reach from rest, walking both ways until its arc ends or a barrel would run into the
# ship (the hull and every part that does not turn; another turret is taken at rest). A turret's reach is one unbroken run of
# yaws through 0 (rest), [ymin, ymax], or the whole circle (full). Its edges are found to a tenth of a degree.
func _turret_clearance(tmf: TriangleMesh, cancel: GeometryCancel) -> void:
	for k in turrets.size():
		if not is_same(cancel, null) and cancel.stopped():
			return
		var t: Dictionary = turrets[k]
		var flex := float(t.get("skin_yaw", 0.0))
		if flex > 0.0:
			# No rigid barrel to probe. The skin travel is checked on the exported mesh.
			t["full"] = is_equal_approx(flex, 180.0)
			t["ymin"] = -flex
			t["ymax"] = flex
			continue
		var ok_at := func(yaw: float) -> bool: return _turret_ok(k, yaw, tmf)
		if not bool(ok_at.call(0.0)):
			print("[turret] %s on %s: its barrels touch the ship at rest; it stays at rest" % [t["name"], _who()])
			t["full"] = false
			t["ymin"] = 0.0
			t["ymax"] = 0.0
			continue
		# walk each way from rest until a yaw is not allowed; the run may pass 180 (the far way round a blocked sector)
		var hi := 0.0
		while hi + CLEAR_STEP <= 360.0 and bool(ok_at.call(hi + CLEAR_STEP)):
			hi += CLEAR_STEP
		var lo := 0.0
		while lo - CLEAR_STEP > hi - 360.0 and bool(ok_at.call(lo - CLEAR_STEP)):
			lo -= CLEAR_STEP
		var full := hi - lo >= 360.0 - CLEAR_STEP - 1e-3
		t["full"] = full
		if not full:
			hi = _edge(ok_at, hi, hi + CLEAR_STEP)
			lo = _edge(ok_at, lo, lo - CLEAR_STEP)
		t["ymin"] = lo
		t["ymax"] = hi
		var why := []
		for y in range(-180, 181, int(CLEAR_STEP)):
			if _in_arc(_barrel_bearing(k, float(y)), float(t["lo"]), float(t["hi"])) and not _turret_ok(k, float(y), tmf):
				why.append(y)
		t["blocked"] = why
		print("[turret] %s (%s) on %s: arc %.0f to %.0f, trains %s%s" % [t["name"], t["id"], _who(), t["lo"], t["hi"],
			"all round" if full else "%.1f to %.1f from rest" % [lo, hi],
			"" if why.is_empty() else "; %d degrees of its arc are kept clear of the ship" % (why.size() * int(CLEAR_STEP))])


static func _edge(ok_at: Callable, good: float, bad: float) -> float:
	for i in 10:
		var mid := (good + bad) * 0.5
		if bool(ok_at.call(mid)):
			good = mid
		else:
			bad = mid
	return good


# A yaw is allowed when every barrel's bearing is inside the arc and no barrel runs into the ship: the barrel's own line, back
# from just past the muzzle along its aim for two thirds of the muzzle's reach from the turning axis (the outer barrel, clear of
# the housing and the ring), and the same line offset by the barrel's radius on four sides.
func _turret_ok(k: int, yaw: float, tmf: TriangleMesh) -> bool:
	var t: Dictionary = turrets[k]
	if not _in_arc(_barrel_bearing(k, yaw), float(t["lo"]), float(t["hi"])):
		return false
	if is_same(tmf, null):
		return true
	var T := turret_xf(k, yaw)
	for pt in points.get("gun", []):
		if int(pt.get("tur", -1)) != k:
			continue
		var lp: Vector3 = pt["lp"]
		var lf: Vector3 = pt["lf"]
		var reach := Vector2(lp.x, lp.z).length()
		var r := maxf(float((pt["ex"] as Dictionary).get("radius", 0.0)), 1e-4) * (T.basis.get_scale().x)
		var fw := (T.basis * lf).normalized()
		var b: Vector3 = T * lp + fw * r * 2.0
		var a: Vector3 = T * (lp - lf.normalized() * reach * 0.67)
		var d := (b - a).normalized()
		var s1 := d.cross(Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT).normalized() * r
		var s2 := d.cross(s1).normalized() * r
		for o: Vector3 in [Vector3.ZERO, s1, -s1, s2, -s2]:
			if not tmf.intersect_segment(a + o, b + o).is_empty():
				return false
	return true


# Can turret k bring its barrels onto a point (root frame) without clamping?
func turret_reaches(k: int, target_local: Vector3) -> bool:
	var t: Dictionary = turrets[k]
	return bool(t["full"]) or not _in_reach(t, _want_yaw(k, target_local), 0.0).is_empty()


# The yaws equal to `want` (whole turns apart) inside a turret's reach, nearest `near` first: [] when it cannot get there.
static func _in_reach(t: Dictionary, want: float, near: float) -> Array:
	var out: Array = []
	for j in [-1, 0, 1]:
		var y: float = want + 360.0 * j
		if y >= float(t["ymin"]) - 0.05 and y <= float(t["ymax"]) + 0.05:
			out.append(clampf(y, float(t["ymin"]), float(t["ymax"])))
	out.sort_custom(func(a: float, b: float) -> bool: return absf(a - near) < absf(b - near))
	return out


# A traverse's length: at most TURN_RATE on average, never under TURN_MIN, and long enough that the eased cubic (which starts
# at speed v0 and ends at rest) never speeds up or slows down faster than TURN_ACC.
static func _traverse_time(dy: float, v0: float) -> float:
	var T := clampf(maxf(absf(dy) / TURN_RATE, sqrt(6.0 * absf(dy) / TURN_ACC)), TURN_MIN, TURN_MAX)
	for i in 40:
		var a0 := absf(6.0 * dy - 4.0 * v0 * T) / (T * T)
		var a1 := absf(-6.0 * dy + 2.0 * v0 * T) / (T * T)
		if maxf(a0, a1) <= TURN_ACC:
			break
		T *= 1.08
	return T


# The yaw (degrees, -180 to 180) that turns turret k's rest aim onto a point: about the turret's own axis, from its pivot.
func _want_yaw(k: int, target_local: Vector3) -> float:
	var q: Vector3 = (turrets[k]["xf"] as Transform3D).affine_inverse() * target_local
	var pt := _first_muzzle(k)
	var lf: Vector3 = (pt["lf"] as Vector3) if not pt.is_empty() else Vector3(0, 0, -1)
	# the barrel's own rest direction in the turret's plane (a kit may rest a barrel a little off the node's -Z)
	var rest := atan2(-lf.x, -lf.z)
	return wrapf(rad_to_deg(atan2(-q.x, -q.z) - rest), -180.0, 180.0)


# Turn turret k toward a point (root frame), starting at time now on the effect clock. Returns {"yaw", "arrive", "clamped"}:
# the yaw it will hold, when it gets there and whether the target lay outside its reach (it then holds the nearest edge).
# Issue 1581 (OpenAI review F3): the turrets a volley of n shots from this slot and weapon would use, without aiming or
# counting anything (the same pick as guns(): the same points, the same rotation offset). [] for fixed guns.
func gun_turrets(slot: int, weapon: String, target_local: Vector3, n: int) -> Array:
	var d := target_local - core
	d = d.normalized() if d.length() > 1e-4 else Vector3(1, 0, 0)
	var pts := _unjammed_points(_gun_points(slot, weapon, target_local, d))
	var out: Array = []
	if pts.is_empty():
		return out
	var key := "%d|%s" % [slot, weapon]
	var off: int = int(_gun_turn.get(key, posmod(hash(code + key), pts.size())))
	for i in maxi(n, 1):
		var pt: Dictionary = pts[posmod(off + i, pts.size())]
		if pt.has("tur") and not out.has(int(pt["tur"])):
			out.append(int(pt["tur"]))
	return out


# Issue 1581: seconds turret k needs from its pose at `now` to bear on target_local (0 when it already does).
func turret_need(k: int, target_local: Vector3, now: float) -> float:
	var t: Dictionary = turrets[k]
	var want := _want_yaw(k, target_local)
	if (t.has("rig") or t.get("dominion_bow", false)) and not bool(t["full"]):
		want = clampf(want, float(t["ymin"]), float(t["ymax"]))
	var y0 := turret_yaw(k, now)
	var goal := want + 360.0 * roundf((y0 - want) / 360.0) if bool(t["full"]) else want
	if absf(goal - y0) <= 0.25:
		return 0.0
	return _turret_traverse(t, goal - y0, _turret_speed(k, now))


func _turret_traverse(t: Dictionary, dy: float, v0: float) -> float:
	var dur := _traverse_time(dy, v0)
	return maxf(dur, absf(dy) / 64.0) if t.has("rig") and not bool(t["full"]) else dur


func turret_aim(k: int, target_local: Vector3, now: float) -> Dictionary:
	var t: Dictionary = turrets[k]
	if t.has("jam"):
		# issue 1587: a jammed turret stays where it froze and never tracks
		return {"yaw": float(t["jam"]["yaw"]), "arrive": now, "clamped": true}
	var want := _want_yaw(k, target_local)
	now = maxf(now, float(t.get("busy", -INF)))    # never swing away under shots an earlier volley still has to fire
	var y0 := turret_yaw(k, now)
	var v0 := _turret_speed(k, now)
	var goal := want
	var clamped := false
	if k in flank_sacs:
		goal = clampf(want, float(t["ymin"]), float(t["ymax"]))
		clamped = goal != want
	elif bool(t["full"]):
		goal = want + 360.0 * roundf((y0 - want) / 360.0)      # the nearest turn to where it already points
	else:
		var lo: float = t["ymin"]
		var hi: float = t["ymax"]
		var can := _in_reach(t, want, y0)
		if not can.is_empty():
			goal = can[0]
		else:
			# out of reach: the edge whose bearing is nearer the target's; when the two are within 10 degrees of each other,
			# the one the turret reaches with less turning
			clamped = true
			var dlo := absf(wrapf(want - lo, -180.0, 180.0))
			var dhi := absf(wrapf(want - hi, -180.0, 180.0))
			if absf(dlo - dhi) < 10.0:
				goal = lo if absf(lo - y0) < absf(hi - y0) else hi
			else:
				goal = lo if dlo < dhi else hi
	var segs: Array = t["segs"]
	# a new aim replaces whatever was planned after now (a pending return to rest, an older aim)
	while not segs.is_empty() and float(segs[-1]["t0"]) > now:
		segs.pop_back()
	var arrive := now
	if absf(goal - y0) > 0.25 or absf(v0) > 1.0:
		var dur := _turret_traverse(t, goal - y0, v0)
		segs.append({"t0": now, "t1": now + dur, "y0": y0, "y1": goal, "v0": v0})
		arrive = now + dur
	elif not segs.is_empty():
		arrive = maxf(now, float(segs[-1]["t1"]))
	t["aims"] = int(t["aims"]) + 1
	return {"yaw": goal, "arrive": arrive, "clamped": clamped}


# Free sacs follow the volley target. A firing sac first finishes its normal
# turret shot lock so its drawn mouth is still on the planned release pose.
func follow_flank_target(target: Callable, until: float) -> void:
	_flank_target = target
	_flank_until = until
	_flank_next = -INF


func step_flank_target(t: float, world_to_hull: Transform3D) -> void:
	if not _flank_target.is_valid():
		return
	if t > _flank_until:
		_flank_target = Callable()
		return
	if t < _flank_next:
		return
	_flank_next = t + 0.10
	var target: Vector3 = world_to_hull * (_flank_target.call() as Vector3)
	for k in flank_sacs:
		var want := _want_yaw(k, target)
		if absf(want) > FLANK_TRACK_ARC or t < float(turrets[k].get("busy", -INF)):
			continue
		var goal := clampf(want, float(turrets[k]["ymin"]), float(turrets[k]["ymax"]))
		var state: Dictionary = turrets[k]
		var segs: Array = state["segs"]
		if not segs.is_empty() and absf(goal - float(state.get("flank_goal", INF))) < 1.0:
			# Keep the current traverse. Only extend its hold before home begins.
			if float(segs[-1]["t0"]) > t:
				var home: Dictionary = segs[-1]
				var wait := maxf(t + TURN_HOLD - float(home["t0"]), 0.0)
				home["t0"] = float(home["t0"]) + wait
				home["t1"] = float(home["t1"]) + wait
				continue
		state["flank_goal"] = goal
		var aim := turret_aim(k, target, t)
		# Schedule home even if the target disappears between samples. Unlike a
		# firing mount, visual tracking has no shot lock during this hold.
		turret_release(k, maxf(t, float(aim["arrive"]) - TURN_HOLD))
		turrets[k].erase("busy")


# After its shots: turret k holds its aim through its last shot (fired at `last`) and TURN_HOLD more, then trains back to rest
# (the nearest whole turn).
func turret_release(k: int, last: float) -> void:
	var t: Dictionary = turrets[k]
	if t.has("jam"):
		return
	t["busy"] = maxf(float(t.get("busy", -INF)), last)
	var at := last + TURN_HOLD
	var segs: Array = t["segs"]
	while not segs.is_empty() and float(segs[-1]["t0"]) > at:
		segs.pop_back()
	var y := turret_yaw(k, at)
	# home: rest itself for a turret whose reach is one run (it goes back the way it came), the nearest whole turn otherwise
	var home := 360.0 * roundf(y / 360.0) if bool(t["full"]) else 0.0
	if absf(y - home) < 0.25:
		return
	var v := _turret_speed(k, at)
	segs.append({"t0": at, "t1": at + _traverse_time(home - y, v), "y0": y, "y1": home, "v0": v})


# Turret k's yaw (degrees from rest) and speed (degrees a second) at time t on the effect clock.
func turret_yaw(k: int, t: float) -> float:
	var s := _seg_at(k, t)
	if s.is_empty():     # nothing has started yet: the pose before the first planned segment (rest when none)
		var segs: Array = turrets[k]["segs"]
		return 0.0 if segs.is_empty() else float(segs[0]["y0"])
	var T := float(s["t1"]) - float(s["t0"])
	var u := clampf((t - float(s["t0"])) / maxf(T, 1e-4), 0.0, 1.0)
	var y := (2.0 * u * u * u - 3.0 * u * u + 1.0) * float(s["y0"]) + (u * u * u - 2.0 * u * u + u) * T * float(s["v0"]) \
		+ (-2.0 * u * u * u + 3.0 * u * u) * float(s["y1"])
	var tt: Dictionary = turrets[k]
	if not bool(tt["full"]):
		y = clampf(y, float(tt["ymin"]), float(tt["ymax"]))    # a reversal that would swing past the reach edge holds at it
	return y


func _turret_speed(k: int, t: float) -> float:
	var s := _seg_at(k, t)
	if s.is_empty() or t >= float(s["t1"]):
		return 0.0
	var T := float(s["t1"]) - float(s["t0"])
	var u := clampf((t - float(s["t0"])) / maxf(T, 1e-4), 0.0, 1.0)
	return ((6.0 * u * u - 6.0 * u) * float(s["y0"]) + (3.0 * u * u - 4.0 * u + 1.0) * T * float(s["v0"]) + (-6.0 * u * u + 6.0 * u) * float(s["y1"])) / maxf(T, 1e-4)


# The segment in force at t: the last one that has started (its end pose holds until the next one starts).
func _seg_at(k: int, t: float) -> Dictionary:
	var segs: Array = turrets[k]["segs"]
	for i in range(segs.size() - 1, -1, -1):
		if float(segs[i]["t0"]) <= t:
			return segs[i]
	return {}


# Move the authored barrel assembly and its muzzle sockets under the fixed turning ring.
# sockets false (the light kick of a gun without its own recoil) leaves the muzzle sockets still, so the next shot still
# leaves from the turned muzzle; the heavy kick moves them with the barrels.
func turret_fire(k: int, t: float, travel: float, sockets := true) -> void:
	var tt: Dictionary = turrets[k]
	if tt.has("rig"):
		return  # the thorn already squeezes the gland, with no mechanical kick
	if not tt.has("kick_parts"):
		var muzzle := _first_muzzle(k)
		var axis: Vector3 = muzzle.get("lf", Vector3.FORWARD)
		var world_scale := ((tt["xf"] as Transform3D).basis * axis).length()
		tt["kick_axis"] = -axis / maxf(world_scale, 0.001)
		tt["kicks"] = []
		var parts := []
		var n: Node3D = tt["node"]
		for child in n.get_children():
			if child is Node3D and (child.name == String(n.name) + "_turn" or String(child.name).begins_with("hp_w")):
				parts.append([child, child.position])
		if not parts.any(func(pt: Array) -> bool: return not String((pt[0] as Node).name).begins_with("hp_w")):
			# Neon on PR 1699: a turret whose barrel mesh has another name (no "<turret>_turn" child) still kicks: its
			# visible mesh children with its muzzle sockets, or the turret node itself when it is the mesh (from its rest
			# position, so the per-frame yaw pose is untouched)
			var meshes_n := 0
			for child in n.get_children():
				if child is MeshInstance3D and (child as MeshInstance3D).visible:
					parts.append([child, child.position])
					meshes_n += 1
			if meshes_n == 0 and n is MeshInstance3D:
				parts = [[n, (tt["rest"] as Transform3D).origin, true]]   # its sockets ride along as its children
		tt["kick_parts"] = parts
	(tt["kicks"] as Array).append(Vector3(t, travel, 1.0 if sockets else 0.0))


func _turret_kick(tt: Dictionary, t: float) -> void:
	var kicks: Array = tt["kicks"]
	var travel := 0.0
	var sock_travel := 0.0
	for i in range(kicks.size() - 1, -1, -1):
		var pulse: Vector3 = kicks[i]
		var age := t - pulse.x
		if age >= BARREL_KICK_T:
			kicks.remove_at(i)
		elif age >= 0.0:
			var stroke := smoothstep(0.0, 0.035, age) * (1.0 - smoothstep(0.035, BARREL_KICK_T, age))
			travel = maxf(travel, pulse.y * stroke)
			if pulse.z > 0.0:
				sock_travel = maxf(sock_travel, pulse.y * stroke)
	if travel == 0.0 and not bool(tt.get("kicking", false)):
		return
	tt["kicking"] = travel > 0.0
	var offset: Vector3 = (tt["kick_axis"] as Vector3) * travel
	var sock_offset: Vector3 = (tt["kick_axis"] as Vector3) * sock_travel
	for part: Array in tt["kick_parts"]:
		if is_instance_valid(part[0]):
			var nd := part[0] as Node3D
			if String(nd.name).begins_with("hp_w"):
				nd.position = (part[1] as Vector3) + sock_offset
			elif part.size() > 2:   # the turret node itself: its stroke along its own (turned) axis, from its rest point
				nd.position = (part[1] as Vector3) + nd.basis * offset
			else:
				nd.position = (part[1] as Vector3) + offset


var turret_transform_writes: int = 0


# Every frame (fx_ship.update): put each turret's node at its pose for the effect clock and drop finished segments.
func turret_step(t: float) -> void:
	turret_clock = t
	_iris_step(t)
	for k in turrets.size():
		var tt: Dictionary = turrets[k]
		var n = tt["node"]
		if not is_instance_valid(n):
			continue
		var segs: Array = tt["segs"]
		while segs.size() > 1 and float(segs[1]["t0"]) <= t:
			segs.pop_front()
		var y := turret_yaw(k, t)
		var droop := 0.0
		if tt.has("jam"):
			# issue 1587: frozen off its aim and sagging on its mount, eased in over a third of a second
			var jm: Dictionary = tt["jam"]
			var u := smoothstep(float(jm["t0"]), float(jm["t0"]) + 0.35, t)
			y = lerpf(float(jm["from"]), float(jm["yaw"]), u)
			droop = float(jm["droop"]) * u
		elif tt.has("level_at"):
			var u := smoothstep(float(tt["level_at"]), float(tt["level_at"]) + 0.35, t)
			droop = float(tt["level_from"]) * (1.0 - u)
			if u >= 1.0:
				tt.erase("level_at")
				tt.erase("level_from")
		tt["yaw"] = y
		if tt.has("rig"):
			var rig: Skeleton3D = tt["rig"]
			var pose := wrapf(y, -180.0, 180.0) if bool(tt["full"]) else clampf(y, float(tt["ymin"]), float(tt["ymax"]))
			tt["yaw"] = pose
			var pitch := droop if tt.has("level_at") or (tt.has("jam") and tt["jam"]["deep"]) else 0.0
			if pose != float(tt.get("applied_yaw", INF)) or pitch != float(tt.get("applied_pitch", 0.0)):
				var rot := (tt["bind"] as Quaternion) * Quaternion(tt["axis"], deg_to_rad(pose))
				var turn := Transform3D(Basis(Vector3.UP, deg_to_rad(pose)), Vector3.ZERO)
				if pitch != 0.0:
					rot *= Quaternion(tt["pitch_axis"], deg_to_rad(-pitch))
					turn.basis *= Basis(Vector3.RIGHT, deg_to_rad(-pitch))
				rig.set_bone_pose_rotation(int(tt["bone"]), rot)
				# Skin and sockets must return to the same pose after a repair.
				for socket in tt["mouth_nodes"]:
					(socket[0] as Node3D).transform = turn * (socket[1] as Transform3D)
				tt["applied_yaw"] = pose
				tt["applied_pitch"] = pitch
		else:
			if y != float(tt.get("applied_yaw", INF)) or droop != float(tt.get("applied_pitch", 0.0)):
				var bs := Basis(Vector3.UP, deg_to_rad(y))
				if droop != 0.0:
					bs = bs * Basis(Vector3.RIGHT, deg_to_rad(-droop))
				(n as Node3D).transform = (tt["rest"] as Transform3D) * Transform3D(bs, Vector3.ZERO)
				tt["applied_yaw"] = y
				tt["applied_pitch"] = droop
				turret_transform_writes += 1
		if tt.has("kicks"):
			_turret_kick(tt, t)   # issue 1690 (Wave 1A): the barrel kick, on top of 1587's jam sag


# Issue 1587: a wounded section's turret freezes a little off its aim and sags (view only; the rules never see it). jam_turret
# holds it at yaw (degrees from rest) dipped by droop degrees from time now; unjam_turret frees it to track and return to rest.
func jam_turret(k: int, yaw: float, droop: float, now: float, deep := false) -> void:
	if k < 0 or k >= turrets.size():
		return
	var t: Dictionary = turrets[k]
	var from := turret_yaw(k, now)
	if deep:
		# Limit the deeper posture by the lowest barrel's height above the mounting plane.
		for pt in points.get("gun", []):
			if int(pt.get("tur", -1)) == k:
				var mouth: Vector3 = pt["lp"]
				if mouth.z < -1e-4:
					droop = minf(droop, clampf(rad_to_deg(atan2(mouth.y, -mouth.z)), 10.0, 16.0))
		t.erase("level_at")
		t.erase("level_from")
	if not bool(t["full"]):
		if deep:
			# At a traverse stop, sag towards the side with room for the larger slew.
			var opposite := 2.0 * from - yaw
			var travel := absf(clampf(yaw, t["ymin"], t["ymax"]) - from)
			if absf(clampf(opposite, t["ymin"], t["ymax"]) - from) > travel:
				yaw = opposite
		yaw = clampf(yaw, float(t["ymin"]), float(t["ymax"]))
	t["segs"] = []
	t["jam"] = {"yaw": yaw, "droop": droop, "t0": now, "from": from, "deep": deep}


func unjam_turret(k: int, now: float) -> void:
	if k < 0 or k >= turrets.size() or not turrets[k].has("jam"):
		return
	var t: Dictionary = turrets[k]
	var y := float(t["jam"]["yaw"])
	if t["jam"]["deep"]:
		var start := float(t["jam"]["t0"])
		var u := smoothstep(start, start + 0.35, now)
		y = lerpf(float(t["jam"]["from"]), y, u)
		t["level_from"] = float(t["jam"]["droop"]) * u
		t["level_at"] = now
	t.erase("jam")
	t["segs"] = [{"t0": now, "t1": now + _traverse_time(-y, 0.0), "y0": y, "y1": 0.0, "v0": 0.0}]


func turret_jammed(k: int) -> bool:
	return k >= 0 and k < turrets.size() and turrets[k].has("jam")


# Which section a turret sits in (SEC_ENG, SEC_MID or SEC_PROW), from its pivot.
func turret_section(k: int) -> int:
	return section_of((turrets[k]["xf"] as Transform3D).origin.x)


# Issue 1741 (R416): the turrets one weapon slot owns (its hp_w<slot>_* muzzles hang under them), in turret order. The slot
# is the rules' weapon index (HARDPOINTS.md), so a knocked-out weapon jams its own guns, never a random one.
func turrets_for_slot(slot: int) -> Array:
	var out: Array = []
	for pt in points.get("gun", []):
		if int(pt.get("slot", -1)) == slot and pt.has("tur") and not out.has(int(pt["tur"])):
			out.append(int(pt["tur"]))
	out.sort()
	return out


# Issue 1741 (Artoo on PR 1749): true when some weapon slot's muzzle hangs under turret k.
func turret_owned(k: int) -> bool:
	for pt in points.get("gun", []):
		if pt.has("tur") and int(pt["tur"]) == k:
			return true
	return false


# Issue 1741: the fixed mounts (casemates, launchers, spinal muzzles: gun points under no turret) of one weapon slot.
func mounts_for_slot(slot: int) -> Array:
	var out: Array = []
	for pt in points.get("gun", []):
		if int(pt.get("slot", -1)) == slot and not pt.has("tur"):
			out.append(pt)
	return out


# ---------------------------------------------------------------- doors (issue 1543)
# Ryan (Nov 21 2026): a launch mouth has a flesh door "in sections with the opening spreading from the middle", closed between
# launches, plain flesh. A door reaches the game as a node door_<n> (docs/ship_pipeline/HARDPOINTS.md "Doors"; extras: the bay
# it opens for and open_deg) with one node door_<n>_lobe_<k> per lobe at its hinge: local +X the hinge line, -Z toward the
# door's centre, +Y out of the mouth; a turn of open_deg (negative: the tip folds down into the bore) about +X opens it.
# launch() opens the door of the bay a squadron leaves from (door_cycle): the lobes ease open before the first craft leaves,
# hold while the squadron is out, then ease shut. Like a turret's, a door's pose is a pure function of the effect clock (fx.now);
# fx_ship.update writes it onto the lobe nodes every frame. The rules never see a door (RULEBOOK 7.4).
const DOOR_RE := "^door_(\\d+)$"
const DOOR_OPEN := 0.28      # seconds to open (the first craft leaves 0.3 after the launch call: fx_weapons.launch)
const DOOR_CLOSE := 0.5      # seconds to shut, after the hold
var doors: Array = []        # {node, name, id, bay, deg, lobes: [{node, rest}], wins: [[t_open, t_shut]], f}
var _door_of := {}           # door node instance id -> index


func _read_doors(root: Node3D) -> void:
	doors = []
	_door_of = {}
	var re := RegEx.new()
	re.compile(DOOR_RE)
	var found: Array = []
	for nd in root.find_children("door_*", "Node3D", true, false):
		var m := re.search(String(nd.name))
		if m == null:
			continue
		var ex = (nd as Node3D).get_meta("extras", {})
		if not ex is Dictionary:
			ex = {}
		found.append([int(m.get_string(1)), nd, ex])
	found.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	for row in found:
		var d3: Node3D = row[1]
		var ex: Dictionary = row[2]
		var lobes: Array = []
		var lre := RegEx.create_from_string("^%s_lobe_(\\d+)$" % String(d3.name))
		for c in d3.get_children():
			if c is Node3D and lre.search(String(c.name)) != null:
				lobes.append({"node": c, "rest": (c as Node3D).transform})
		_door_of[d3.get_instance_id()] = doors.size()
		doors.append({"node": d3, "name": String(d3.name), "id": str(ex.get("id", d3.name)), "bay": int(ex.get("bay", row[0])),
			"deg": float(ex.get("open_deg", -100.0)), "lobes": lobes, "wins": [], "f": 0.0})


# The door a node belongs to (itself or its nearest door ancestor below the root), or -1.
func _door_above(n: Node, root: Node) -> int:
	var p := n
	while p != null and p != root:
		if _door_of.has(p.get_instance_id()):
			return int(_door_of[p.get_instance_id()])
		p = p.get_parent()
	return -1


# The door that opens for bay i (hp_bay_<i>), or -1.
func door_for_bay(i: int) -> int:
	for k in doors.size():
		if int(doors[k]["bay"]) == i:
			return k
	return -1


# Open bay i's door from t_open, hold it open until t_hold (the last craft clear), then shut it. A second launch from the same
# bay while the door is still held open extends that hold, so it never shuts between squadrons. One that comes while the door is
# closing gets its own window: the door's pose is the most open of its windows, so it reopens from where it is (it keeps
# closing until the new opening passes it, then opens), never jumping back to fully open (Artoo on PR 1544).
func door_cycle(i: int, t_open: float, t_hold: float) -> void:
	var k := door_for_bay(i)
	if k < 0:
		return
	var wins: Array = doors[k]["wins"]
	for w in wins:
		if t_open >= float(w[0]) and t_open <= float(w[1]):
			w[1] = maxf(float(w[1]), t_hold)
			return
	wins.append([t_open, t_hold])


# How far door k is open at time t: 0 shut, 1 open; eased in and out (smoothstep), never a snap (RULEBOOK 7.1).
func door_open_at(k: int, t: float) -> float:
	var f := 0.0
	for w in doors[k]["wins"]:
		var a := float(w[0])
		var b := float(w[1])
		var g := 0.0
		if t < a or t > b + DOOR_CLOSE:
			g = 0.0
		elif t < a + DOOR_OPEN:
			g = smoothstep(0.0, 1.0, (t - a) / DOOR_OPEN)
		elif t <= b:
			g = 1.0
		else:
			g = 1.0 - smoothstep(0.0, 1.0, (t - b) / DOOR_CLOSE)
		f = maxf(f, g)
	return f


func door_step(t: float) -> void:
	for k in doors.size():
		var d: Dictionary = doors[k]
		var wins: Array = d["wins"]
		while not wins.is_empty() and float(wins[0][1]) + DOOR_CLOSE < t - 1.0:
			wins.pop_front()
		var f := door_open_at(k, t)
		if f == float(d["f"]) and f == 0.0:
			continue
		d["f"] = f
		var b := Basis(Vector3.RIGHT, deg_to_rad(float(d["deg"]) * f))
		for lb in d["lobes"]:
			if is_instance_valid(lb["node"]):
				(lb["node"] as Node3D).transform = (lb["rest"] as Transform3D) * Transform3D(b, Vector3.ZERO)
