extends Node3D
const SKEEP := preload("res://render/shader_keep.gd")
# B "living terrain" for the board look trial (world/board_look.gd): each kind of special hex becomes a thing in space
# rather than a tinted hex (the board draws only a faint edge round it).
#   nebula      soft gas: billboards that sample one continuous 3D noise field in world space, so neighbouring puffs read
#               as one body; lit on the sun's side, dense cores glowing, soft where they meet hulls and rocks. Step 2:
#               shaped by a soft footprint of its own hexes (_mask) worn by the noise, so it has no hex outline and no
#               hex-shaped blobs, and spills softly beyond the marked hexes
#   ion storm   steel-blue gas with pale cyan charge gathering in its cloud masses; raised, forked lightning
#               now and then, with a faint light on ships inside and scattering in the max-tier fog (R282)
#   debris      dense rock and wreck clusters: many more rocks of mixed size, wreckage (torn hull plates with their
#               frames, snapped hull frames, broken truss spars, gutted hull sections; cold scorched edges, every
#               piece tumbling slowly), and a haze of fine dust
#   gravity well  the space round the dead star bends: a ring of lensing and slow twist out to the pull range, with faint
#               ripples running inward
# Built once, the first time a look needs it; the world shows or hides it. Nothing here changes the rules.

const WR := preload("res://world/world_rocks.gd")
const WS := preload("res://world/world_shaders.gd")
const ION := preload("res://world/ion_storm.gd")
const NEBULA_HULLS := preload("res://world/nebula_hulls.gd")
const WAKE := preload("res://world/nebula_wake.gd")
const LS := preload("res://render/line_style.gd")   # issue 1374: the one line style (storm bolt colours)
const LOOK := preload("res://render/look.gd")
const DEAD := preload("res://render/dead_wreck.gd")   # issue 4438: the wrecks' one saturation cap
const SHADER_CACHE := preload("res://render/shader_cache.gd")
const STORM_TICK_LIFE := 0.45

const HD := preload("res://world/hull_debris.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const NEBULA_BILLOW_A_PATH := "res://world/gas/nebula_billow_a.png"
const NEBULA_BILLOW_B_PATH := "res://world/gas/nebula_billow_b.png"
const NEBULA_BILLOW_C_PATH := "res://world/gas/nebula_billow_c.png"
const ION_FILAMENT_FLOW_PATH := "res://world/gas/ion_filament_flow.png"
const ION_ARC_PATH := "res://world/gas/ion_arc_braids.png"
const STORM_CORONA_LIFE := 0.35
const STORM_CORONA_POOL := 24
const FILAMENT_SUBDIV := 95
# Issue 4137 (Ryan's playtest #012): a storm bolt shows nothing between strikes. Each strike is a new bolt: a fresh
# branch seed and a fresh place over its home hex, drawn from _strike_rng.
const FILAMENT_IDLE := 0.0
const STRIKE_JITTER := 4.5      # how far off its hex's middle a strike may sit, each way (the hex's inner radius is 8.66)
const STRIKE_APART := 24.0      # clear board distance wanted between bolts that show at once
const STRIKE_MOVE := 4.0        # and between a bolt and the last one from the same slot
const STRIKE_TRIES := 16
const STRIKE_GAP := [1.35, 4.8] # seconds from one cascade to the next: mostly short, with a longer dark lull now and then
const CORONA_SUBDIV := 47
var _chunk_task := -1
var _chunk_job := {}
var _chunk_jobs: Array[Dictionary] = []
var _chunk_factions := {}
var _chunk_abort: DEATH.CutAbort = null
var _debris_sealed := false
var _last_debris_install_yields := 0
var _wreck_slots: Array = []  # one replaceable kit slot per hex for issue 49's painted hull chunks
var _hull_spin: Array = []
var _legacy_debris_mats: Array[ShaderMaterial] = []
var W = null                 # the world (world.gd)
var rng := RandomNumberGenerator.new()
var gas_mats: Array = []     # [ShaderMaterial, base alpha gain]
var storm_mats: Array[ShaderMaterial] = []
var _flash_count := 0
var _gas_patches: Array = [] # {mat, fog_mat, lo, hi, storm, lit_count, pos_arr, col_arr, last_hash}
var _storm_patches: Array = []
var _tick_presenter: Node = null
var _cached_effects = null
var _effects_looked_up := false
var _any_combat_lit := false
var _cl_pos: Array[Vector3] = []
var _cl_col: Array[Color] = []
var _cl_int: PackedFloat32Array = PackedFloat32Array()
var _cl_rad: PackedFloat32Array = PackedFloat32Array()
var bolts: Array = []        # legacy baked/ribbon only: {mi, light, pos, next, start, soft, variant, strikes, frame, gain}
var _storm_bursts: Array = []
var _filament_patches: Array = []   # issue 3129 S2: {mmi, mm, mat, slots, lights, next, center}
var _filament_mats: Array[ShaderMaterial] = []
var _strike_rng := RandomNumberGenerator.new()   # issue 4137: strikes only, never the layout stream (rng) or the rules
var _mote_mats: Array[ShaderMaterial] = []
var _corona_mmi: MultiMeshInstance3D = null
var _corona_mm: MultiMesh = null
var _corona_mat: ShaderMaterial = null
var _corona_arcs: Array = []        # active brief 0.35 s St. Elmo's fire hull corona arcs on storm_drained
var _gas_k := 1.0
var clock := 0.0
var _external_combat_lights: Array = [] # optional explicit lights [{pos, col, energy, range}] for tests/captures
# Issue 3129 S2: "filament" plays batched curved 3D braided plasma filaments inside storm clouds (zero vertical
# bolt_a/b/c clipart). Legacy "baked" (VS_STORM_BOLTS=baked) and "ribbon" (VS_STORM_BOLTS=ribbon) stay opt-in only.
var bolt_style := selected_bolt_style()
var _bolt_mats: Array[ShaderMaterial] = []   # legacy baked mode only: one per BOLT_VARIANTS entry
static var _bolt_card: QuadMesh = null
static var _shared_bolt_mats: Array[ShaderMaterial] = []
static var _shared_gas_lattice: ImageTexture3D = null
static var _shared_gas_lattice_origin := Vector3.ZERO   # not GPU: origin vector
static var _shared_fog_noise: ImageTexture3D = null
# Issue 4051: persist StageIn warmed debris shader/layout keys across battles (render-state sig -> {key: true}).
const DEBRIS_WARMED_BUCKETS := 8
const DEBRIS_WARMED_KEYS := 512
static var _debris_warmed := {}   # not GPU: render-state sig -> Dictionary of StageIn warmed key strings


static func selected_bolt_style() -> String:
	var env_style := OS.get_environment("VS_STORM_BOLTS")
	if env_style == "ribbon":
		return "ribbon"
	if env_style == "baked":
		return "baked"
	return "filament"


static func bolt_atlas(variant: String) -> Texture2D:
	var path: String = BOLT_ATLAS_DIR + "bolt_%s.png" % variant
	return load(path) as Texture2D if ResourceLoader.exists(path) else null
# Issue 1079 prototype (off by default): ships disturb the calm nebula as they pass. Storm gas is never touched.
var _wake = null
var _wake_mats: Array[ShaderMaterial] = []

# Issue 368, R270: route A is the default. today is retained only for historical bench pairs.
var gas_route := selected_route()


static func selected_route() -> String:
	var route := OS.get_environment("VS_NEBULA_ROUTE")
	return "today" if route == "today" else "fog"


# has_volumes (issue 1780): false on a board with no gas hexes, so the empty froxel pass is skipped.
# Issue 3129 N2: ambient volumetric fog density floor is strictly 0.0 so fog lives only inside local patch FogVolumes
# (RULEBOOK 10.4 zero full-screen fog) and LookFogKey aligns to the live Hollow Sun / planet landmark.
static func apply_fog(parent: Node, env: Environment, camera_radius: float, quality: String, has_volumes := true) -> void:
	env.volumetric_fog_enabled = quality == "max" and selected_route() == "fog" and has_volumes
	var sun_dir := Vector3.ZERO
	var sun_col := LOOK.KEY_COL
	var w = parent.get("world") if parent != null else null
	if w != null and w.has_method("landmark_info"):
		var lm: Dictionary = w.landmark_info()
		sun_dir = lm.get("key_dir", Vector3.ZERO)
		sun_col = lm.get("sun_col", LOOK.KEY_COL)
	LOOK.apply_fog_key(parent, env.volumetric_fog_enabled, sun_dir, sun_col)
	if not env.volumetric_fog_enabled:
		return
	RenderingServer.environment_set_volumetric_fog_volume_size(128, 128)
	env.volumetric_fog_density = 0.0
	env.volumetric_fog_length = maxf(250.0, camera_radius + 200.0)
	# Short electrical flashes must not leave temporal ghosts.
	env.volumetric_fog_temporal_reprojection_enabled = false
	if not parent.has_node("NebulaHulls"):
		var policy := NEBULA_HULLS.new()
		policy.name = "NebulaHulls"
		parent.add_child(policy)

var fog_mats: Array[ShaderMaterial] = []
var _fog_noise: ImageTexture3D = null
const GAS_LATTICE_PATH := "res://world/gas_hash_lattice.res"
var _gas_lattice: ImageTexture3D
var _gas_lattice_origin: Vector3
const GAS_HEIGHT := 1.75
const GAS_CLOUD_SCALE := 3.0
# Issue 1263: the cloud footprint (_mask) must reach zero smoothly inside its texture, or the cloud ends in a straight
# line. The round field (channel r, a Gaussian per hex) eases to zero between GAS_FIELD_FADE and GAS_FIELD_REACH; the
# edge feather (channel g) is zero past GAS_FEATHER_END hex radii (scaled), which is GAS_FEATHER_REACH units at a hex
# corner direction. GAS_SHADER samples r up to GAS_WARP units off on each axis (its `wv`), so the field reach must cover
# the feather reach plus that warp on a diagonal, and the texture margin adds one texel for linear filtering.
const GAS_FIELD_SIG2 := 84.0 * GAS_CLOUD_SCALE * GAS_CLOUD_SCALE
const GAS_FIELD_FADE := 14.0 * GAS_CLOUD_SCALE   # the old hard reach: inside it the field is unchanged
const GAS_FIELD_REACH := 56.0
const GAS_FEATHER_END := 1.35
const GAS_FEATHER_REACH := GAS_FEATHER_END * 8.660254 * GAS_CLOUD_SCALE / 0.8660254   # 40.5 units (tighter cover hex read, issue 3129 N2)
const GAS_WARP := 4.5                            # GAS_SHADER: wv = (noise - 0.5) * 9.0
const GAS_CLOUD_MARGIN := GAS_FIELD_REACH + 2.0
const COMBAT_LIGHT_SLOTS := 4
# Issue 2035 (AAA item 9): weapon flashes and explosions passing through nebula or storm hexes softly
# illuminate nearby gas strata in the flash's own linear colour, bounded with a soft knee for WCAG comfort.
const COMBAT_LIGHT_SHADER := """
uniform vec4 combat_pos[%d];
uniform vec4 combat_col[%d];
uniform int combat_light_count = 0;
vec3 combat_scatter(vec3 wp, float density_n) {
	if (combat_light_count <= 0) { return vec3(0.0); }
	vec3 acc = vec3(0.0);
	for (int i = 0; i < %d; i++) {
		if (i >= combat_light_count) { break; }
		vec3 ld = wp - combat_pos[i].xyz;
		ld.y *= 0.72;
		float att = exp(-dot(ld, ld) * combat_pos[i].w);
		acc += combat_col[i].rgb * (combat_col[i].a * att);
	}
	acc = acc / (vec3(1.0) + acc * 0.65);
	return acc * (0.45 + 0.85 * density_n);
}
// Issue 2035 (Board, Nov 29 GAS5 storm close-up): storm gas takes flash light only near the blast, and leans it toward
// the storm's own cyan, so a warm blast never washes the blue weather grey. tight scales the falloff (4.0 = half the
// radius); the core keeps some of the flash colour.
vec3 combat_scatter_storm(vec3 wp, float density_n) {
	if (combat_light_count <= 0) { return vec3(0.0); }
	vec3 acc = vec3(0.0);
	for (int i = 0; i < %d; i++) {
		if (i >= combat_light_count) { break; }
		vec3 ld = wp - combat_pos[i].xyz;
		ld.y *= 0.72;
		float att = exp(-dot(ld, ld) * combat_pos[i].w * 4.0);
		acc += combat_col[i].rgb * (combat_col[i].a * att);
	}
	acc = acc / (vec3(1.0) + acc * 0.65);
	float lum = dot(acc, vec3(0.3, 0.5, 0.2));
	acc = mix(vec3(0.30, 0.72, 1.05) * lum, acc, 0.4);
	return acc * (0.20 + 0.85 * density_n);
}
""" % [COMBAT_LIGHT_SLOTS, COMBAT_LIGHT_SLOTS, COMBAT_LIGHT_SLOTS, COMBAT_LIGHT_SLOTS]

const FOG_BOX_BOTTOM := -7.0
const FOG_BOX_HEIGHT := 54.0   # issue 4266 (M3A): raised from 38.5 so sculpted peaks reach zero well inside the box
const CEIL_TEX_SIZE := 64
const STORM_CEIL_MIN := 10.0
const STORM_CEIL_MAX := 36.0
const NEBULA_CEIL_MIN := 8.0
const NEBULA_CEIL_MAX := 26.0
const FOG_SHADER := """
shader_type fog;
%COMBAT_LIGHTS%
uniform sampler3D noise_tex : filter_linear, repeat_enable;
uniform sampler2D mask_tex : filter_linear, repeat_disable;
uniform sampler2D ceil_tex : filter_linear, repeat_disable;
uniform vec4 mask_box;
uniform vec3 c_dark;
uniform vec3 c_shadow;
uniform vec3 c_lit;
uniform vec3 c_glow;
uniform vec3 sun_v = vec3(0.45, 0.70, 0.55);
uniform vec3 sun_col = vec3(1.0, 0.78, 0.56);
uniform float gas_time = 0.0;
uniform float ceil_min = 8.0;
uniform float ceil_max = 26.0;
uniform float gain_a = 1.0;
uniform float storm = 0.0;
void fog() {
	DENSITY = 0.0;
	ALBEDO = vec3(0.0);
	EMISSION = vec3(0.0);
	// Issue 2035 (run 4) + 4266 (M3A): skip 3D noise fetches outside the rounded patch footprint and uneven cumulus ceiling.
	vec2 uv0 = (WORLD_POSITION.xz - mask_box.xy) * mask_box.zw;
	vec2 foot0 = texture(mask_tex, uv0).rg * step(0.0, uv0.x) * step(0.0, uv0.y) * step(uv0.x, 1.0) * step(uv0.y, 1.0);
	float ceil_h0 = mix(ceil_min, ceil_max, texture(ceil_tex, clamp(uv0, vec2(0.0), vec2(1.0))).r);
	float ceil_soft0 = max(4.0, (ceil_h0 - ceil_min) * 0.28 + 3.0);
	float height = smoothstep(-7.0, -1.5, WORLD_POSITION.y) * (1.0 - smoothstep(ceil_h0 - ceil_soft0, ceil_h0 + 7.0, WORLD_POSITION.y));
	if (height > 0.001 && (foot0.g > 0.001 || foot0.r > 0.002)) {
		vec3 p = WORLD_POSITION * 0.012 + vec3(0.0006, 0.0002, 0.00035) * gas_time;
		// WAKE_SHIFT: issue 1079, world/nebula_wake.gd puts the wake's push here when it is on
		float alt = clamp((WORLD_POSITION.y + 7.0) / max(ceil_h0 + 7.0, 12.0), 0.0, 1.0);
		vec3 p_alt = p + vec3(0.055, -0.018, 0.038) * alt + vec3(0.0005, 0.0, 0.0003) * gas_time * (alt - 0.35);
		float warp = texture(noise_tex, p_alt * 0.55 + 0.31).r;
		float n = texture(noise_tex, p_alt + vec3(warp - 0.5) * 0.16).r;
		float n_sun = texture(noise_tex, p_alt + normalize(sun_v) * 0.045).r;
		vec2 wv = vec2(warp - 0.5, n - 0.5) * 9.0 + vec2(alt - 0.5, 0.5 - alt) * 2.6;
		vec2 uv = (WORLD_POSITION.xz + wv - mask_box.xy) * mask_box.zw;
		vec2 foot = texture(mask_tex, uv).rg;
		foot *= step(vec2(0.0), uv).x * step(vec2(0.0), uv).y * step(uv, vec2(1.0)).x * step(uv, vec2(1.0)).y;
		float ceil_h = mix(ceil_min, ceil_max, texture(ceil_tex, clamp(uv, vec2(0.0), vec2(1.0))).r);
		float ceil_y = ceil_h + (n - 0.48) * 4.5;
		float ceil_fade = max(3.6, (ceil_h - ceil_min) * 0.25 + 2.8);
		float height_local = smoothstep(-7.0, -1.5, WORLD_POSITION.y) * (1.0 - smoothstep(ceil_y - ceil_fade, ceil_y + 2.5, WORLD_POSITION.y));
		float strata = 0.78 + 0.22 * cos((alt - 0.30) * 6.28318);
		float shape = foot.g * smoothstep(0.08, 0.62, foot.r) * height_local * strata;
		float field = smoothstep(0.42, 0.76, n);
		float sun_rim = clamp(0.45 + (n - n_sun) * 2.4, 0.0, 1.0);
		DENSITY = field * shape * 0.032 * gain_a;
		// WAKE_THIN: issue 1079, the wake's thinning goes here when it is on
		vec3 crest_c = mix(c_glow, sun_col, 0.42);
		ALBEDO = mix(c_lit, crest_c, smoothstep(0.58, 0.86, n) * (0.55 + 0.45 * sun_rim));
		EMISSION = mix(c_dark, c_shadow, n) * mix(0.42, 0.64, alt);
		EMISSION += crest_c * smoothstep(0.68, 0.90, n) * (0.14 + 0.18 * sun_rim + storm * 0.25) * mix(0.65, 1.05, alt);
		EMISSION += combat_scatter(WORLD_POSITION, field) * field * 0.48;
	}
}
"""

# Issue 1268 + issue 3129 N2 (RULEBOOK 10.9): one hydrogen-rose nebula in every region and against every faction,
# split into dark absorption dust cores (NEBULA_DUST) and ionized hydrogen-rose emission ridges (NEBULA_LIT -> crest).
const NEBULA_LIT := Vector3(0.80, 0.105, 0.30)
const NEBULA_GLOW := Vector3(1.18, 0.58, 0.70)
const NEBULA_SHADOW := Vector3(0.15, 0.014, 0.075)
const NEBULA_DARK := Vector3(0.025, 0.003, 0.021)
const NEBULA_DUST := Vector3(0.016, 0.003, 0.014)
# The one scale table's terrain sizes (issue 710, R247; docs/playbooks/scale.md), world units, HEX_S = 10.
const GAS_PUFF_MIN := 24.0       # a nebula or storm puff's width
const GAS_PUFF_MAX := 34.0
const GAS_PUFF_REACH := 6.0      # how far a puff's centre sits off its hex centre
const GAS_VEIL_MIN := 36.0       # the faint high tying veil
const GAS_VEIL_MAX := 46.0
const GAS_MASK_MARGIN := 24.0    # the gas footprint reaches this far past its outermost hex centre
const WRECK_BIT_MIN := 0.5     # issue 2459: a debris field's small wreck pieces (a kit piece is about radius 1 at scale 1)
const WRECK_BIT_MAX := 1.4
# Issue 232 E17/NB5 sheet: the live weight, overridable for the three-weight capture (default is the shipped 0.25).

const GAS_CARD_SUPPORT := """
const float MIN_GAS_DENSITY = 0.002;
// Leave room for rounding when an upper bound drops an empty fragment early.
const float GAS_DENSITY_BOUND = MIN_GAS_DENSITY * 0.95;
// Issue 1263 run 2: every bottom-band card was cut by the same thin fade at one height, so the cloud was a slab with a
// flat floor; seen from the battle camera its near-bottom edge drew one straight line across every patch on the row.
// The bottom band now starts lower and fades in over 5 band units (half density at -4.0 instead of -3.25).
const float GAS_FLOOR_FADE = 5.0;
vec2 gas_band(float band) {
	return band < 0.5 ? vec2(-6.5, 2.2) : (band < 1.5 ? vec2(0.5, 8.5) : (band < 2.5 ? vec2(5.5, 14.2) : vec2(10.5, 18.2)));
}
// Issue 4266 (M3A): per-card varied vertical envelope driven by the patch's baked ceiling map instead of a flat global
// scissor plane. Upper bands rise with interior cumulus peaks and taper down cleanly over perimeter shoulders.
vec2 gas_band_world(float band, float height_scale, float local_ceil, float card_phase) {
	vec2 base = gas_band(band) * height_scale;
	float jitter = (card_phase - 0.45) * 4.2;
	float top_w = base.y;
	float bot_w = base.x;
	if (band < 0.5) {
		top_w = min(base.y, max(local_ceil * 0.45, 2.5));
	} else if (band < 1.5) {
		top_w = min(base.y + jitter * 0.4, max(local_ceil * 0.85, 5.5));
		bot_w = min(base.x, top_w - 3.5);
	} else if (band < 2.5) {
		top_w = max(local_ceil * 0.95 + jitter, 7.5);
		bot_w = min(base.x * 0.72, top_w - 5.5);
	} else {
		top_w = max(local_ceil * 1.06 + jitter, 9.5);
		bot_w = min(min(base.x * 0.55, 10.0), top_w - 5.0);
	}
	return vec2(bot_w, max(top_w, bot_w + 2.5));
}
// Conservative vertical crop envelope across a wide card's full footprint (ceil_lo..ceil_hi) so cards spanning
// a low valley and a tall crest never clip the crest top or raise band-3's floor on High/Max.
vec2 gas_band_crop(float band, float height_scale, float ceil_lo, float ceil_hi, float card_phase) {
	vec2 lo_b = gas_band_world(band, height_scale, ceil_lo, card_phase);
	vec2 hi_b = gas_band_world(band, height_scale, ceil_hi, card_phase);
	return vec2(min(lo_b.x, hi_b.x), max(lo_b.y, hi_b.y));
}
float gas_layer_bound(float band, float world_y, float height_scale, float ceil_lo, float ceil_hi, float card_phase) {
	vec2 limits = gas_band_crop(band, height_scale, ceil_lo, ceil_hi, card_phase);
	return step(limits.x, world_y) * step(world_y, limits.y);
}
float gas_layer_ceil(float band, float world_y, float height_scale, float local_ceil, float card_phase) {
	vec2 limits = gas_band_world(band, height_scale, local_ceil, card_phase);
	float lower = (band < 0.5 ? GAS_FLOOR_FADE : 1.5) * height_scale;
	float span = max(limits.y - limits.x, 1.0);
	float lo_f = max(lower, span * 0.44);
	float hi_f = max(3.0, span * 0.44);
	float edge = smoothstep(limits.x, limits.x + lo_f, world_y) * (1.0 - smoothstep(limits.y - hi_f, limits.y, world_y));
	return edge * edge * (3.0 - 2.0 * edge);
}
float gas_layer(float band, float y) {
	vec2 limits = gas_band(band);
	float lower = band < 0.5 ? GAS_FLOOR_FADE : 1.5;
	float span = max(limits.y - limits.x, 1.0);
	float lo_f = max(lower, span * 0.44);
	float hi_f = span * 0.44;
	float edge = smoothstep(limits.x, limits.x + lo_f, y) * (1.0 - smoothstep(limits.y - hi_f, limits.y, y));
	return edge * edge * (3.0 - 2.0 * edge);
}
"""

const NEBULA_NOISE_SUPPORT := """
// Issue 2035 (AAA item 9, run 4): orthonormal 3D-rotated billowing cloud noise so no octave
// aligns with world X/Y/Z or screen axes (no rectangular lattice tiles). Lacunarity 1.65 keeps
// all 3 battle-camera octaves inside the baked 96^3 gas_hash_lattice, and octave 4 only runs
// at close camera range (close_k > 0.01) so 1080p battle views stay well under the 12.5 ms gate.
vec3 gas_rot0(vec3 p) {
	return vec3(
		0.80 * p.x - 0.60 * p.y,
		0.48 * p.x + 0.64 * p.y - 0.60 * p.z,
		0.36 * p.x + 0.48 * p.y + 0.80 * p.z
	);
}
vec3 gas_oct_step(vec3 p, vec3 bias) {
	return vec3(
		0.99 * p.x + 1.32 * p.z,
		1.056 * p.x + 0.99 * p.y - 0.792 * p.z,
		-0.792 * p.x + 1.32 * p.y + 0.594 * p.z
	) + bias;
}
float gas_macro3(vec3 p) {
	vec3 q = gas_rot0(p);
	float s = 0.60 * wvn3(q);
	q = gas_oct_step(q, vec3(1.9, 1.1, 2.3));
	s += 0.40 * wvn3(q);
	return s;
}
vec2 gas_cloud3(vec3 p, float close_k) {
	vec3 q = gas_rot0(p);
	float o1 = wvn3(q);
	q = gas_oct_step(q, vec3(1.9, 1.1, 2.3));
	float o2 = wvn3(q);
	q = gas_oct_step(q, vec3(1.7, 2.1, 1.3));
	float o3 = wvn3(q);
	float macro = 0.56 * o1 + 0.29 * o2 + 0.15 * o3;
	float full = macro;
	if (close_k > 0.01) {
		q = gas_oct_step(q, vec3(2.3, 1.5, 1.9));
		float o4 = wvn3(q);
		full = mix(macro, 0.48 * o1 + 0.27 * o2 + 0.15 * o3 + 0.10 * o4, close_k);
	}
	return vec2(full, macro);
}
// Distinct billow scale, compact 3D field offset (inside gas_hash_lattice) and organic edge shift per band.
void gas_layer_style(float band, out vec3 scale_v, out vec3 offset_v, out vec2 edge_shift) {
	if (band < 0.5) {
		scale_v = vec3(0.86, 0.90, 0.86);
		offset_v = vec3(-2.3, -1.1, 1.9);
		edge_shift = vec2(-1.4, 1.1);
	} else if (band < 1.5) {
		scale_v = vec3(1.0, 1.0, 1.0);
		offset_v = vec3(0.0, 0.0, 0.0);
		edge_shift = vec2(0.0, 0.0);
	} else if (band < 2.5) {
		scale_v = vec3(1.10, 1.15, 1.10);
		offset_v = vec3(3.1, 1.7, -2.6);
		edge_shift = vec2(1.5, -1.2);
	} else {
		scale_v = vec3(0.80, 0.85, 0.80);
		offset_v = vec3(-3.4, 2.5, 3.2);
		edge_shift = vec2(-0.9, -1.5);
	}
}
"""

const GAS_CARD_OFFSET := """
// Transform the landmark into the same rotated plane as the baked RG slopes.
vec3 gas_card_sun(float spin_seed, vec3 light_v) {
	float angle = spin_seed * 6.2831;
	vec2 axis = vec2(cos(angle), sin(angle));
	return vec3(dot(light_v.xy, axis), dot(light_v.xy, vec2(-axis.y, axis.x)), light_v.z);
}
vec2 gas_card_offset(inout vec2 vertex, vec4 card, vec4 centre, mat4 inv_view, float height_scale, float ceil_lo, float ceil_hi) {
	float angle = card.y * 6.2831;
	mat2 spin = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
#ifdef HIGH_GAS_CARDS
	// The radial falloff fits inside a disc. Bound that disc conservatively across
	// the full patch ceiling range (ceil_lo..ceil_hi) so wide cards spanning a valley
	// and a tall crest never clip the crest top or raise band-3's floor.
	vec2 up = vec2(inv_view[0].y, inv_view[1].y);
	float height_per_unit = length(up);
	if (height_per_unit > 0.0001) {
		up /= height_per_unit;
		vec2 across = vec2(up.y, -up.x);
		float centre_y = (inv_view * centre).y;
		vec2 band_w = gas_band_crop(floor(card.w), height_scale, ceil_lo - 3.0, ceil_hi + 7.5, fract(card.w));
		vec2 limits = (band_w - centre_y) / (height_per_unit * card.x);
		// Add a small margin for rounding at the height edges. The fragment
		// shader still applies the original radial and eroded ceiling fades.
		limits = clamp(limits + vec2(-0.0001, 0.0001), -0.5, 0.5);
		vec2 offset = across * vertex.x + up * mix(limits.x, limits.y, vertex.y + 0.5);
		// The soft intersection uses Godot's interpolated VERTEX.z. Keep its
		// original quad coordinate even though POSITION draws a clipped quad.
		vertex = transpose(spin) * offset;
		return offset;
	}
#endif
	return spin * vertex;
}
"""

const GAS_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
%NOISE%
%CARD_SUPPORT%
%COMBAT_LIGHTS%
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
// r: the round field, g: smooth organic feather of the union boundary, zero outside.
uniform sampler2D mask_tex : filter_linear, repeat_disable;
uniform sampler2D ceil_tex : filter_linear, repeat_disable;
uniform sampler2D billow_a : filter_linear_mipmap, repeat_enable;
uniform sampler2D billow_b : filter_linear_mipmap, repeat_enable;
uniform sampler2D billow_c : filter_linear_mipmap, repeat_enable;
uniform vec4 mask_box = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec3 c_dark;
uniform vec3 c_shadow;
uniform vec3 c_lit;
uniform vec3 c_glow;
uniform vec3 c_dust;
uniform vec3 sun_v = vec3(0.45, 0.70, 0.55);
uniform vec3 sun_col = vec3(1.0, 0.78, 0.56);
uniform float dens = 0.86;
uniform float gas_time = 0.0;
uniform float height_scale = 1.0;
uniform float ceil_min = 8.0;
uniform float ceil_max = 26.0;
uniform float glow_from = 0.56;
uniform float gain_a = 1.0;
uniform float flat_rates = 0.0;   // #230 NB8 capture variant (VS_GAS_FLAT=1): every layer at the base rate; 0 shipped
// Issue 3062 (R554 item 8, a test Ryan asked for Dec 6): over an opaque hull the gas may be a thin foreground wisp instead
// of the hard cut: only its densest strands stay, capped at this alpha. 0 (the default) keeps today's crisp cut
// (RULEBOOK 10.4 stands until Ryan judges the sheet); VS_GAS_WISPS=1 sets HULL_WISP.
uniform float hull_wisp_cap = 0.0;
varying vec4 vI;
varying vec2 vQ;
varying vec3 vW;
varying vec3 card_sun;
void vertex() {
	vI = INSTANCE_CUSTOM; // x size, y spin, z density, floor(w) layer, fract(w) phase
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	vec2 q = gas_card_offset(VERTEX.xy, vI, c, INV_VIEW_MATRIX, height_scale, ceil_min, ceil_max);
	vQ = VERTEX.xy * 2.0;
	card_sun = gas_card_sun(vI.y, normalize((VIEW_MATRIX * vec4(sun_v, 0.0)).xyz));
	c.xy += q * vI.x;
	vW = (INV_VIEW_MATRIX * c).xyz;
	POSITION = PROJECTION_MATRIX * c;
}
vec2 foot_at(vec2 xz) {
	vec2 uv = (xz - mask_box.xy) * mask_box.zw;
	vec2 s = texture(mask_tex, uv).rg;
	float inside = step(0.0, uv.x) * step(0.0, uv.y) * step(uv.x, 1.0) * step(uv.y, 1.0);
	return s * inside;
}
float ceil_at(vec2 xz) {
	vec2 uv = clamp((xz - mask_box.xy) * mask_box.zw, vec2(0.0), vec2(1.0));
	return mix(ceil_min, ceil_max, texture(ceil_tex, uv).r);
}
float hg_phase(float cos_t, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (12.5663706 * pow(max(1.0 + g2 - 2.0 * g * cos_t, 0.04), 1.5));
}
void fragment() {
	float r = length(vQ);
	if (r > 1.0) { discard; }
	vec2 mask = foot_at(vW.xz);
	if (mask.g <= 0.001 && mask.r <= 0.003) { discard; }
	float cam_d = length(CAMERA_POSITION_WORLD - vW);
	// Keep the main bank at close inspection distance. Fade the near veil
	// before it can fill the lens, leaving the deeper folds in view.
	float near_cam = smoothstep(5.0, 16.0, cam_d);
	if (near_cam <= 0.001) { discard; }
	float band = floor(vI.w);
	float phase = fract(vI.w);
	float local_ceil = ceil_at(vW.xz);
	float layer_bound = gas_layer_bound(band, vW.y, height_scale, ceil_min - 3.0, ceil_max + 4.0, phase);
	float rs = 1.0 - smoothstep(0.18, 1.0, r);
	float shape = rs * rs * (3.0 - 2.0 * rs);
#ifdef HIGH_GAS_CARDS
	if (shape * layer_bound * near_cam * vI.z < GAS_DENSITY_BOUND) { discard; }
#else
	if (shape * layer_bound * near_cam * vI.z <= 0.0) { discard; }
#endif
	float dz = texture(depth_tex, SCREEN_UV).r;
	vec4 vv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dz, 1.0);
	vec3 opaque_world = (INV_VIEW_MATRIX * vec4(vv.xyz / vv.w, 1.0)).xyz;
	// All gas layers leave opaque hulls intact (RULEBOOK 10.4); issue 3062's test (off by default): a thin wisp in front.
	float over_hull = (dz > 0.000001 && opaque_world.y > -20.0) ? 1.0 : 0.0;
	if (over_hull > 0.5 && hull_wisp_cap <= 0.0) { discard; }
	// Layer rates and the base drift: contrib/opus/briefs/nebula_motion_spec.md (issue #230, NB8).
	float rate = band < 0.5 ? 0.6 : (band < 1.5 ? 1.0 : (band < 2.5 ? 1.6 : 0.4));
	if (flat_rates > 0.5) { rate = 1.0; }
	vec3 drift = vec3(0.012, 0.004, 0.007) * gas_time * rate;
	vec3 p = vW * 0.075 + drift;
	// WAKE_SHIFT: issue 1079, world/nebula_wake.gd puts the wake's push here when it is on
	vec3 layer_scale;
	vec3 layer_offset;
	vec2 edge_shift;
	gas_layer_style(band, layer_scale, layer_offset, edge_shift);
	vec3 pl = p * layer_scale + layer_offset;
	float w = wvn3(gas_rot0(pl * 0.54 + vec3(4.0, 1.3, -2.1)));
	float w2 = wvn3(gas_rot0(pl * 0.46 - vec3(5.2, -2.7, 3.4)));
	vec2 wv = vec2(w - 0.5, w2 - 0.5) * 9.0;
	vec2 fmask = foot_at(vW.xz + wv + edge_shift);
	if (fmask.g <= 0.001) { discard; }
	float close_k = 1.0 - smoothstep(45.0, 150.0, cam_d);
	vec3 warp_v = vec3(w - 0.5, (w + w2 - 1.0) * 0.5, w2 - 0.5) * 1.15;
	vec2 cn = gas_cloud3(pl + warp_v, close_k);
	float n = cn.x;
	float n_macro = cn.y;
	// vQ already undoes the card spin, including on height-clipped quads.
	// Keep the 3D mass continuous across cards, but drift the baked relief in
	// their own plane so a low camera never foreshortens a texture axis.
	vec2 buv = vQ * 0.34 + vec2(vI.y, phase) + vec2(0.0032, 0.0017) * gas_time * rate;
	// Use the same two taps for body and wisp lighting at both zooms.
	// Rotate the finer field off the broad folds and undo that turn on its slopes.
	vec2 crest_uv = vec2(-buv.y, buv.x) + vec2(phase, -phase) * 0.31;
	vec4 bsample;
	if (band < 0.5) {
		bsample = texture(billow_a, buv);
	} else if (band < 1.5) {
		vec4 broad = texture(billow_a, buv);
		vec4 crest = texture(billow_b, crest_uv * 1.63 + (broad.ba - 0.5) * 0.042);
		crest.rg = vec2(crest.g, 1.0 - crest.r);
		bsample = mix(broad, crest, 0.39);
		bsample.b = max(broad.b, crest.b * 0.68);
	} else if (band < 2.5) {
		vec4 broad = texture(billow_b, buv * 1.05);
		vec4 crest = texture(billow_c, crest_uv * 1.41 + (broad.ba - 0.5) * 0.036);
		crest.rg = vec2(crest.g, 1.0 - crest.r);
		bsample = mix(broad, crest, 0.46);
	} else {
		bsample = texture(billow_c, buv * 1.12);
	}
	float n_sculpt = clamp(n * 0.54 + bsample.a * 0.56, 0.0, 1.0);
	// Issue 4266 (M3A): uneven cumulus card ceiling eroded by sculpted cloud alpha so card tops never cut flat.
	float warped_ceil = ceil_at(vW.xz + wv * 0.5) + (n_sculpt - 0.48) * 5.0;
	float layer = gas_layer_ceil(band, vW.y, height_scale, warped_ceil, phase);
	float breath = band > 0.5 && band < 1.5 ? sin(gas_time * 0.785398 + phase) * 0.025 : 0.0;
	float lo_cut = (band < 0.5 ? 0.16 : (band < 1.5 ? 0.18 : (band < 2.5 ? 0.23 : 0.32))) + breath;
	float field = smoothstep(lo_cut, lo_cut + 0.34, n_sculpt);
#ifdef HIGH_GAS_CARDS
	if (shape * fmask.g * layer * field * near_cam * vI.z < GAS_DENSITY_BOUND) { discard; }
#endif
	float fw = fmask.r;
	float bar = mix(0.54, 0.64, smoothstep(0.5, 2.5, band)) - 0.52 * smoothstep(0.28, 0.74, n_macro);
	float foot = smoothstep(bar, bar + 0.34, fw) * fmask.g;
	float d = shape * foot * layer * field * near_cam * vI.z;
	// Soften contact with distant geometry below the playing surface.
	d *= clamp((-vv.z / vv.w + VERTEX.z) / 5.0, 0.0, 1.0);
	// WAKE_THIN: issue 1079, the wake's thinning goes here when it is on
	if (d <= MIN_GAS_DENSITY) { discard; }
	// Issue 3129 N2: live Hollow Sun + Planet volumetric lighting with 3-step Beer-Lambert + powder self-shadowing
	// and dual-lobe Henyey-Greenstein phase scatter.
	vec3 sdir = normalize(sun_v);
	vec3 p_base = pl + warp_v;
	vec3 sstep = sdir * 0.24;
	float tau_sun = smoothstep(0.28, 0.78, wvn3(gas_rot0(p_base + sstep * 1.0))) * 0.42
		+ smoothstep(0.28, 0.78, wvn3(gas_rot0(p_base + sstep * 2.2))) * 0.36
		+ smoothstep(0.28, 0.78, wvn3(gas_rot0(p_base + sstep * 3.8))) * 0.28;
	float density = clamp((n_sculpt - 0.18) / 0.74, 0.0, 1.0);
	float beer = exp(-tau_sun * 2.35);
	float powder = 1.0 - exp(-max(density * 1.25, 0.04) * 2.4);
	float sun_scatter = beer * mix(0.45, 1.35, powder);
	vec2 slope = bsample.rg * 2.0 - 1.0;
	vec3 b_norm = normalize(vec3(slope, sqrt(max(0.04, 1.0 - dot(slope, slope)))));
	float n_dot_s = smoothstep(-0.36, 0.86, dot(b_norm, card_sun));
	float lit = clamp(sun_scatter * (0.38 + 0.90 * n_dot_s), 0.0, 1.25);
	// Dual-lobe Henyey-Greenstein forward amber-rose lining + warm back-scatter rim.
	vec3 view_dir = normalize(vW - CAMERA_POSITION_WORLD);
	float cos_t = dot(view_dir, sdir);
	float phase_hg = clamp(0.65 * hg_phase(cos_t, 0.62) + 0.35 * hg_phase(cos_t, -0.28), 0.08, 2.4);
	float phase_rim = clamp((phase_hg - 0.10) * 1.15, 0.0, 1.6);
	// Multi-height tonal separation inside the faction-neutral rose palette (RULEBOOK 10.9):
	// dark sculptural dust cushion below ships, ionized rose-lit billows, warm Hollow Sun crests.
	float alt_k = clamp((vW.y + 6.0) / max(local_ceil + 6.0, 14.0), 0.0, 1.0);
	float stratum_lit = band < 0.5 ? 0.58 : (band < 1.5 ? 0.96 : (band < 2.5 ? 1.08 : 0.92));
	vec3 crest_col = mix(c_glow, sun_col, 0.26);
	vec3 col = mix(c_dark, c_shadow, smoothstep(0.02, 0.28, density));
	float rose = smoothstep(0.12, 0.54, density) * mix(0.64, 1.0, alt_k);
	col = mix(col, c_lit, rose) * (0.34 + 0.84 * lit) * stratum_lit;
	// Dark absorption dust cores in lower/interior pockets carve negative space and darken stars behind the cloud.
	float dust_pocket = smoothstep(0.24, 0.72, bsample.b) * smoothstep(0.22, 0.52, n_sculpt);
	dust_pocket *= (1.0 - 0.72 * smoothstep(0.32, 0.90, alt_k)) * (1.0 - 0.24 * lit);
	col = mix(col, c_dust * (0.60 + 0.40 * beer), dust_pocket);
	// Keep the lining on exposed, sunward folds even when backlit.
	float exposed = (1.0 - bsample.b) * smoothstep(0.10, 0.60, bsample.a);
	float grazing = max(dot(slope, card_sun.xy), 0.0);
	float lining = exposed * smoothstep(0.10, 0.85, grazing + 0.36 * n_dot_s + 0.22 * phase_rim);
	vec3 rim_glow = crest_col * lining * (0.42 + 0.72 * sun_scatter + 0.32 * phase_rim) * mix(0.42, 1.18, alt_k);
	// R289: calm gas has broad soft radiance, never fine isocontours or electrical veins.
	vec3 energy = c_glow * smoothstep(0.55, 0.84, n_sculpt) * 0.24 * (1.0 - dust_pocket);
	vec3 c_flash = combat_scatter(vW, field) * (0.48 * field);
	float layer_gain = band < 0.5 ? 1.02 : (band < 1.5 ? 1.18 : (band < 2.5 ? 0.78 : 0.21));
	// Optical depth accumulates across overlapping strata; dust cores reach higher occlusion behind ships (never over hulls).
	float a = 1.0 - exp(-d * dens * layer_gain * (3.5 + dust_pocket * 1.8));
	float ship_band = smoothstep(-0.5, 2.5, vW.y) * (1.0 - smoothstep(3.5, 6.0, vW.y));
	float max_a = mix(mix(0.74, 0.89, dust_pocket), 0.42, ship_band);
	a = min(a, max_a);
	// issue 3062: over a hull, keep only the densest strands of this layer, capped low
	a = mix(a, min(a * smoothstep(0.52, 0.82, n_sculpt), hull_wisp_cap), over_hull);
	// Unshaded gas carries its internal light in the final radiance.
	ALBEDO = col + rim_glow + energy + c_flash;
	ALPHA = clamp(a * gain_a, 0.0, max_a);
}
"""

const BOLT_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
instance uniform float flash = 0.0;
instance uniform float branch_flash = 0.0;
""" + LS.GLSL + """
varying vec4 vc;
void vertex() { vc = COLOR; }
void fragment() {
	// Red marks branches, green the hot tube, blue the outer corona.
	// Issue 1269 (Ryan's pick 4, Nov 20): the corona is cool cyan-white, not violet,
	// so storm lightning (danger) never shares the nebula's violet (cover).
	// Keep the halo blue-led before the existing weapon bloom integrates it.
	if (vc.g > 0.5 && !FRONT_FACING) { discard; }
	float pulse = mix(flash, branch_flash, vc.r);
	// Issue 1374 (R362): the colours come from the one line style's role table (render/line_style.gd bolt_*)
	vec3 halo = mix(LS_BOLT_SKIRT, LS_BOLT_CORONA, vc.b);
	vec3 radiance = mix(halo, LS_BOLT_CORE, vc.g);
	// The cyan-white corona peaks outside the cyan skirt, never on the hot tube.
	// Stacking it on the core at the center turned the bloom pale white.
	float weight = vc.a;
	if (vc.b > 0.5) { weight = sin(clamp(vc.a / 0.16, 0.0, 1.0) * 3.14159265) * 0.22; }
	ALBEDO = radiance * weight * pulse;
}
"""

# Issue 1360 (Ryan's pick B, Nov 20 2026): storm lightning plays a strike baked in Blender
# (tools/blender/vfx/bake_storm_bolts.py) instead of the ribbon above. Each atlas is 4x4 frames of one variant:
# R main channel core, G fork core, B near glow, A far glow (linear data, not colour). The colours stay the one line
# style's storm roles, so PR 1299's cyan-white look is unchanged. The ribbon stays for before shots: VS_STORM_BOLTS=ribbon.
const BOLT_ATLAS_DIR := "res://fx/atlases/storm/"
const BOLT_VARIANTS := ["a", "b", "c"]     # STB-A Forked, STB-B Branched, STB-C Twin strike
const BOLT_FRAMES := 16
const BOLT_GRID := 4
const BOLT_LIFE := 0.56                    # one strike, 35 ms a frame; the old flash envelope ends by 0.52 s
const BOLT_FILL := 0.80                    # the main channel runs from tile row 0.10 to 0.90 (BOLT_TOP, BOLT_BOTTOM)
const BOLT_PEAK := {"a": 2, "b": 3, "c": 1}   # each variant's return-stroke frame (bake_manifest.json main_brightness)
const BOLT_FLIP_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D atlas : filter_linear_mipmap, repeat_disable, hint_default_black;
instance uniform float frame = -1.0;
instance uniform float gain = 0.0;
instance uniform float mirror = 0.0;
""" + LS.GLSL + """
void vertex() {
	// A card turned about the bolt's own axis to face the camera: MODEL_MATRIX's y column runs from the bolt's end to
	// its start (the tile's height), x carries the width, the origin is the tile's centre.
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 up = MODEL_MATRIX[1].xyz;
	float width = length(MODEL_MATRIX[0].xyz);
	vec3 side = cross(up, CAMERA_POSITION_WORLD - centre);
	side = length(side) > 0.0001 ? normalize(side) : normalize(MODEL_MATRIX[0].xyz);
	vec3 world = centre + side * VERTEX.x * width + up * VERTEX.y;
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(world, 1.0));
}
void fragment() {
	if (gain <= 0.0 || frame < 0.0) { discard; }
	float f = floor(frame);
	vec2 uv = vec2(mix(UV.x, 1.0 - UV.x, mirror), UV.y);
	vec2 cell = vec2(mod(f, 4.0), floor(f / 4.0));
	vec4 s = texture(atlas, (cell + clamp(uv, 0.004, 0.996)) / 4.0);
	// Issue 1374 (R362): colours from the one line style (render/line_style.gd bolt_*). The hot channel is the core
	// colour, the near glow the cyan skirt, and the cyan-white corona sits outside the skirt, never on the hot tube.
	float core = max(s.r, s.g * 0.85);
	float corona = max(s.a - s.b * 0.5, 0.0);
	vec3 col = LS_BOLT_CORE * core + LS_BOLT_SKIRT * s.b * 0.30 + LS_BOLT_CORONA * corona * 0.22;
	ALBEDO = col * gain;
}
"""

const DUST_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Issue 2048: layered debris dust flecks with slow tumble and warm sun glints, plus wispy tan haze clouds.
// Linear #d4bf86, with actual alpha rather than the old grey additive specks.
uniform vec3 col = vec3(0.658, 0.521, 0.238);
varying vec2 vQ;
varying vec3 vW;
varying flat vec2 vHex;
varying flat float vA;
varying flat float vSize;
varying flat float vSeed;
void vertex() {
	vHex = INSTANCE_CUSTOM.zw;
	vec3 base_pos = MODEL_MATRIX[3].xyz;
	vSeed = fract(sin(dot(base_pos, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	vec3 origin = base_pos;
	// 20 percent of the recorded gas drift (0.193 u/s). Wrap only behind a faded footprint edge.
	origin.xz = vHex + mod(origin.xz - vHex + vec2(0.032, 0.018667) * TIME + 10.0, 20.0) - 10.0;
	origin.y = mod(origin.y + 0.010667 * TIME + 5.0, 7.0) - 5.0;
	vec4 c = VIEW_MATRIX * vec4(origin, 1.0);
	vA = INSTANCE_CUSTOM.y;
	vSize = INSTANCE_CUSTOM.x;
	vQ = VERTEX.xy * 2.0;
	c.xy += VERTEX.xy * vSize;
	vW = (INV_VIEW_MATRIX * c).xyz;
	POSITION = PROJECTION_MATRIX * c;
}
void fragment() {
	float r = length(vQ);
	if (r > 1.0) { discard; }
	vec2 p = abs(vW.xz - vHex);
	float edge = 8.660254 - max(p.x, p.x * 0.5 + p.y * 0.8660254);
	if (edge <= 0.0) { discard; }
	float high = smoothstep(-4.0, 2.0, vW.y);
	float edge_fade = smoothstep(0.0, 0.9, edge) * mix(1.0, 0.25, high);
	vec3 base_c = col * mix(0.38, 0.85, high);
	if (vSize < 1.5) {
		// Fine suspended mineral and metal flecks: tumbling micro-flake core, soft dust halo and subtle individual sun glint.
		float ang = vSeed * 6.2831853 + TIME * (0.25 + 0.40 * fract(vSeed * 13.7));
		float cs = cos(ang);
		float sn = sin(ang);
		vec2 rq = vec2(cs * vQ.x - sn * vQ.y, sn * vQ.x + cs * vQ.y);
		float flake_r = length(vec2(rq.x * 0.82, rq.y * 1.48));
		float flake = 1.0 - smoothstep(0.28, 0.72, flake_r);
		float halo = exp(-r * r * 3.6);
		float glint_wave = 0.5 + 0.5 * sin(TIME * (0.85 + fract(vSeed * 7.3) * 1.35) + vSeed * 43.0);
		float glint = pow(glint_wave, 10.0) * step(0.45, fract(vSeed * 19.3)) * exp(-flake_r * flake_r * 7.5);
		ALBEDO = base_c * (0.85 + 0.35 * flake) + vec3(1.0, 0.92, 0.76) * glint * 1.15;
		ALPHA = clamp(vA * (halo * 0.65 + flake * 0.75 + glint * 0.85) * edge_fade, 0.0, 1.0);
	} else {
		// Broad sparse tan haze clouds: organic multi-lobe wisp instead of a plain Gaussian circle.
		float ang = atan(vQ.y, vQ.x) + vSeed * 6.2831853;
		float wisp = 0.68 + 0.20 * sin(ang * 3.0 + r * 2.4) + 0.12 * cos(ang * 5.0 - vSeed * 9.0);
		float body = exp(-r * r * 3.2) * wisp * (1.0 - smoothstep(0.70, 1.0, r));
		ALBEDO = base_c * (0.88 + 0.22 * wisp);
		ALPHA = vA * body * edge_fade;
	}
}
"""

const WELL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 well = vec3(0.0);
uniform float r_in = 60.0;
uniform float r_out = 120.0;
uniform float k = 1.0;
uniform float chroma_px = 1.5;
varying vec3 vW;
varying vec4 vWell;
void vertex() {
	vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vWell = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(well, 1.0));
}
// Test the destination AND all three source samples. A ship must neither bend nor be copied into the background.
bool foreground(vec2 uv, mat4 inv_projection, mat4 inv_view) {
	float depth = texture(depth_tex, uv).r;
	vec4 v = inv_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	vec3 world = (inv_view * vec4(v.xyz / v.w, 1.0)).xyz;
	return depth > 0.000001 && world.y > -20.0;
}
void fragment() {
	float d = distance(vW.xz, well.xz);
	float w = smoothstep(r_in, r_in + 22.0, d) * (1.0 - smoothstep(r_out - 34.0, r_out, d));
	float rim = 1.0 - smoothstep(0.25, 0.65, abs(d - r_in - 2.0));
	float age = mod(TIME, 3.5);
	float travel = clamp(age / 2.0, 0.0, 1.0);
	float ripple = (1.0 - smoothstep(0.4, 1.15, abs(d - mix(r_out, r_in, travel)))) * (1.0 - travel);
	vec2 radial = vW.xz - well.xz;
	float angle = atan(radial.y, radial.x) - TIME * 0.13962634; // 45 s per turn
	float acc = smoothstep(22.0, 28.0, d) * (1.0 - smoothstep(54.0, r_in, d));
	acc *= 0.55 + 0.45 * sin(angle * 3.0 + d * 0.16);
	if (max(w, max(rim, max(ripple, acc))) <= 0.001 || foreground(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX)) { discard; }
	vec2 cs = vWell.xy / vWell.w * 0.5 + 0.5;
	vec2 dv = SCREEN_UV - cs;
	// pushed outward like a lens, and dragged slowly round
	float s = 0.075 * w * (r_in + 22.0) / max(d, 1.0);
	float an = 0.06 * w + 0.04 * w * sin(TIME * 0.20943951); // 30 s slow twist
	mat2 R = mat2(vec2(cos(an), sin(an)), vec2(-sin(an), cos(an)));
	vec2 suv = clamp(cs + R * dv * (1.0 - s), vec2(0.001), vec2(0.999));
	float fr = VIEWPORT_SIZE.y / 1080.0;
	vec2 shift = normalize(dv + vec2(0.000001)) / vec2(textureSize(screen_tex, 0)) * chroma_px * rim * fr;
	vec2 red_uv = clamp(suv + shift, vec2(0.001), vec2(0.999));
	vec2 blue_uv = clamp(suv - shift, vec2(0.001), vec2(0.999));
	if (foreground(suv, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX) || foreground(red_uv, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX) || foreground(blue_uv, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX)) {
		suv = SCREEN_UV; red_uv = SCREEN_UV; blue_uv = SCREEN_UV;
	}
	vec3 c = vec3(textureLod(screen_tex, red_uv, 0.0).r, textureLod(screen_tex, suv, 0.0).g, textureLod(screen_tex, blue_uv, 0.0).b);
	vec3 warm = mix(vec3(0.15, 0.012, 0.005), vec3(0.55, 0.25, 0.10), 1.0 - smoothstep(24.0, r_in, d));
	c += warm * acc * 0.15;
	c += vec3(0.18, 0.085, 0.045) * ripple * 0.12;
	c += vec3(0.32, 0.40, 0.48) * rim;
	ALBEDO = c;
	ALPHA = max(w, max(rim * 0.35, max(ripple * 0.12, acc * 0.15))) * k;
}
"""

const INFALL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Issue 2048: motion-stretched tidal embers spiralling into the Dead Star accretion disc (core + ember tail + tidal heat).
uniform vec3 well = vec3(0.0);
uniform float r_out = 87.0;
varying vec2 vQ;
varying float fade;
varying float vHeat;
varying float vSeed;
void vertex() {
	float inner = 20.0;
	float cycle = r_out * 0.5 * log((3.0 * r_out - 2.0 * inner) / r_out);
	float phase = fract(TIME / cycle + INSTANCE_CUSTOM.y);
	float radius = r_out * 1.5 - r_out * 0.5 * exp(2.0 * phase * cycle / r_out);
	// dr/dt = -(3 - 2r/R); the tangential speed is one fifth of the inward speed.
	float angle = INSTANCE_CUSTOM.z * 6.2831853 + 0.2 * log(r_out / radius);
	vec2 rad_dir = vec2(cos(angle), sin(angle));
	vec2 tan_dir = vec2(-rad_dir.y, rad_dir.x);
	vec3 p = well + vec3(rad_dir.x * radius, 9.0 + INSTANCE_CUSTOM.w * 3.0, rad_dir.y * radius);
	// Analytical inward-spiral velocity projected into view space to stretch each ember along its plunge.
	vec3 vel_w = vec3(-rad_dir.x + 0.2 * tan_dir.x, -0.06, -rad_dir.y + 0.2 * tan_dir.y);
	vec2 sv = (VIEW_MATRIX * vec4(vel_w, 0.0)).xy;
	float sl = length(sv);
	vec2 ax = sl > 0.0001 ? sv / sl : vec2(1.0, 0.0);
	vec2 ay = vec2(-ax.y, ax.x);
	float heat = clamp((r_out - radius) / max(r_out - inner, 1.0), 0.0, 1.0);
	float stretch = mix(2.2, 5.2, heat * heat);
	float width = mix(0.48, 0.34, heat);
	vec4 c = VIEW_MATRIX * vec4(p, 1.0);
	vQ = VERTEX.xy * 2.0;
	c.xy += (ax * VERTEX.x * stretch + ay * VERTEX.y * width) * INSTANCE_CUSTOM.x;
	POSITION = PROJECTION_MATRIX * c;
	fade = smoothstep(0.0, 0.08, phase) * (1.0 - smoothstep(0.86, 1.0, phase));
	vHeat = heat;
	vSeed = INSTANCE_CUSTOM.z;
}
void fragment() {
	// vQ.x runs -1 (trailing tail) to +1 (leading plunge head); vQ.y is transverse.
	if (abs(vQ.x) > 1.0 || abs(vQ.y) > 1.0) { discard; }
	float head_d = length(vec2((vQ.x - 0.32) * 1.45, vQ.y * 1.55));
	float core = exp(-head_d * head_d * 3.2);
	// Tapered ember tail behind the leading head.
	float along = clamp((vQ.x + 1.0) * 0.5, 0.0, 1.0);
	float tail_w = mix(0.18, 0.78, along) * (1.0 - smoothstep(0.72, 1.0, along));
	float td = abs(vQ.y) / max(tail_w, 0.08);
	float sheath = exp(-td * td * 2.6) * smoothstep(0.0, 0.35, along) * (1.0 - smoothstep(0.78, 1.0, along));
	float twinkle = 0.80 + 0.20 * sin(TIME * (2.6 + fract(vSeed * 17.3) * 2.0) + vSeed * 41.0);
	vec3 outer_c = vec3(0.38, 0.20, 0.13);
	vec3 hot_c = vec3(0.95, 0.54, 0.22);
	vec3 ember_c = mix(outer_c, hot_c, smoothstep(0.15, 0.92, vHeat));
	vec3 core_c = mix(ember_c, vec3(1.0, 0.88, 0.66), 0.35 + 0.50 * vHeat);
	float body = max(core * 0.95, sheath * 0.55);
	ALBEDO = mix(ember_c, core_c, core) * (0.9 + 0.45 * vHeat) * twinkle;
	ALPHA = clamp(mix(0.16, 0.46, vHeat) * fade * body, 0.0, 0.85);
}
"""


func build(world) -> void:
	W = world
	var presenter: Node = W.get_parent()
	if presenter != null and presenter.has_signal("storm_drained"):
		_tick_presenter = presenter
		presenter.connect("storm_drained", _queue_storm_tick)
	rng.seed = int(W.setting.get("seed", 7)) * 31 + 991
	if bool(W.get("nebula_wake")):
		_wake = WAKE.new(W.quality)
	var pts: Dictionary = W._terr_pts
	# Background specks originally drew after gas at priority 0. Put them behind it.
	for child in W.get_children():
		if child is MultiMeshInstance3D and child.material_override is ShaderMaterial:
			var mat: ShaderMaterial = child.material_override
			if mat.shader.code == W.DUST_SHADER:
				mat.render_priority = -6
	for kind in ["neb", "storm"]:
		var patches := _patches(pts[kind])
		var broad_left := (pts[kind] as Array).size() / 3
		for j in patches.size():
			var broad := (patches[j] as Array).size() / 3 if j < patches.size() - 1 else broad_left
			broad_left -= broad
			# Issue 2035: even a small 1-2 hex patch gets a high canopy veil so all four height strata are present.
			_gas(patches[j], kind == "storm", maxi(1, broad))
			# issue 1434 (LOAD25 warm title: every gas patch in one 650 ms frame, 463 ms of it before the draw): a sliced
			# load builds one patch a frame
			if W.world_slice_due():
				await get_tree().process_frame
				if not is_inside_tree():
					return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
				W.begin_world_slice()
	if W.world_slice_due():
		await get_tree().process_frame
		if not is_inside_tree():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		W.begin_world_slice()
	if not (pts["storm"] as Array).is_empty():
		_ensure_storm_corona()
		if DisplayServer.get_name() != "headless":
			_warm_storm_corona()
		_bolts(pts["storm"])
	if W.world_slice_due():
		await get_tree().process_frame
		if not is_inside_tree():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		W.begin_world_slice()
	if not (pts["debris"] as Array).is_empty():
		_debris(pts["debris"])
	if W.world_slice_due():
		await get_tree().process_frame
		if not is_inside_tree():
			return   # issue 1519: a battle left mid-build waits out of the tree for its free; the build stops
		W.begin_world_slice()
	if W._well != Vector3.INF:
		_well(W._well)


func set_gas_k(k: float) -> void:
	_gas_k = k
	for g in gas_mats:
		(g[0] as ShaderMaterial).set_shader_parameter("gain_a", float(g[1]) * k)
	for m in fog_mats:
		m.set_shader_parameter("gain_a", k)
	for m in _filament_mats:
		m.set_shader_parameter("gain_a", k)
	for m in _mote_mats:
		m.set_shader_parameter("gain_a", k)


func _quad_mm(n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	mm.mesh = qm
	mm.instance_count = n
	return mm


# ---------------------------------------------------------------- nebula and storm gas

# Connected components keep broad veils and materials local to each cloud.
func _patches(ps: Array) -> Array:
	var remaining := ps.duplicate()
	var patches: Array = []
	while not remaining.is_empty():
		var patch: Array = [remaining.pop_back()]
		var i := 0
		while i < patch.size():
			for j in range(remaining.size() - 1, -1, -1):
				if (patch[i] as Vector3).distance_squared_to(remaining[j]) < 18.0 * 18.0:
					patch.append(remaining[j])
					remaining.remove_at(j)
			i += 1
		patches.append(patch)
	return patches


# Issue 3062: the foreground wisp over hulls (a test, off by default until Ryan judges it against today's crisp cut;
# RULEBOOK 10.4). The most alpha ONE gas card's wisp keeps over a hull. At battle camera 170 up to five cards stack in
# front of a hull (Neon r1: 0.14 each stacked to about 0.53), so each card keeps a fifth-root share: five stacked stay
# under Neon's 0.18 ceiling (1 - (1 - 0.038)^5 = 0.176 at most, storm 0.159). On with VS_GAS_WISPS=1.
const HULL_WISP := {"gas": 0.038, "storm": 0.034}
const HULL_WISP_STACK := 5


# Issue 3062 + issue 3129 N2/S2: the gas and storm clouds are lit from the board's live landmark light
# (LOOK.landmark_rig's key_dir and sun_col: the Hollow Sun disc amber on deadstar, planet tint on planet boards,
# sky Hollow Sun on open boards), never a static hardcoded sun vector.
func gas_sun() -> Vector3:
	var d := Vector3.ZERO
	if W != null and W.has_method("landmark_info"):
		d = (W.landmark_info() as Dictionary).get("key_dir", Vector3.ZERO)
	return d.normalized() if d.length() > 0.001 else Vector3(0.45, 0.70, 0.55).normalized()


func gas_sun_color() -> Vector3:
	if W != null and W.has_method("landmark_info"):
		var c = (W.landmark_info() as Dictionary).get("sun_col", null)
		if c is Color:
			return Vector3((c as Color).r, (c as Color).g, (c as Color).b)
		if c is Vector3:
			return c as Vector3
	return Vector3(1.0, 0.88, 0.72)


func sync_landmark_light() -> void:
	var sun_dir := gas_sun()
	var sun_col := gas_sun_color()
	for g in gas_mats:
		var sm := g[0] as ShaderMaterial
		sm.set_shader_parameter("sun_v", sun_dir)
		sm.set_shader_parameter("sun_col", sun_col)
	for fm in fog_mats:
		fm.set_shader_parameter("sun_v", sun_dir)
		fm.set_shader_parameter("sun_col", sun_col)


static func wisps_on() -> bool:
	return OS.get_environment("VS_GAS_WISPS") == "1"


static func _gas_card_shader(storm: bool, high: bool, cached_noise: bool) -> String:
	var code: String = ION.CARDS if storm else GAS_SHADER
	var noise := ""
	if not storm:
		noise = (WS.NOISE_LATTICE if cached_noise else WS.NOISE) + NEBULA_NOISE_SUPPORT
	if high:
		noise = "#define HIGH_GAS_CARDS\n" + noise
	return code.replace("%CARD_SUPPORT%", GAS_CARD_SUPPORT + GAS_CARD_OFFSET).replace("%COMBAT_LIGHTS%", COMBAT_LIGHT_SHADER).replace("%NOISE%", noise)


static func _fog_shader(storm: bool) -> String:
	var code: String = ION.FOG if storm else FOG_SHADER
	return code.replace("%COMBAT_LIGHTS%", COMBAT_LIGHT_SHADER)


func _gas(ps: Array, storm: bool, broad_count := -1) -> void:
	var low: bool = W.quality == "low"
	var expanded := gas_route != "today"
	var volume: bool = gas_route == "fog" and W.quality == "max"
	# Issue 3129 (Directions N2 and S2): restore multi-strata Max volumetric layering.
	# Nebula Max uses 5 sculpted cards per hex across all 4 depth strata plus up to 2 hero dark-dust core cards;
	# Storm Max uses 4 dense dark Prussian-indigo strata cards per hex plus the high canopy veil.
	var per := 3 if low else 5
	if expanded:
		if low:
			per = 2
		elif volume:
			per = 4 if storm else 5
		else:
			per = 5
	var n_big := maxi(1, ps.size() / 3) if broad_count < 0 else maxi(1, broad_count)
	var n_dust_cores := mini(2, ps.size()) if (expanded and volume and not storm) else 0
	var mm := _quad_mm(ps.size() * per + n_big + n_dust_cores)
	var i := 0
	var band_counts := {}
	var y_min := INF
	var y_max := -INF
	var size_k := GAS_CLOUD_SCALE if expanded else 1.0
	var dens_k := 0.78 if (expanded and volume) else 1.0
	if storm:
		# The new dust carries its own radial falloff. Fit the wispy rim inside
		# the footprint and thin the overlapping cards without moving any arcs.
		size_k *= 0.64 if expanded else 1.0
		dens_k = 0.72 if low else (0.62 if volume else 0.55)
	const NEBULA_STRATA := [0, 1, 1, 2, 2]
	const STORM_STRATA := [0, 1, 1, 2]
	var mk: Array = _mask(ps, 1.5 if storm else 2.0)
	var cm: Array = _ceiling_map(ps, mk, storm)
	var ceil_tex: ImageTexture = cm[0]
	var ceil_img: Image = cm[1]
	var ceil_min: float = float(cm[2])
	var ceil_max: float = float(cm[3])
	var mask_box: Vector4 = mk[1]
	for p in ps:
		for k in per:
			var a := rng.randf() * TAU
			var rr := sqrt(rng.randf()) * GAS_PUFF_REACH
			var layer: int = NEBULA_STRATA[k % 5]
			if expanded and low:
				# Low drops the dim bottom puff, retaining the core and upper layer.
				layer = k + 1
			elif expanded and volume and storm:
				layer = STORM_STRATA[k % 4]
			var y_raw := rng.randf_range(-3.2, -0.4) if layer == 0 else (rng.randf_range(0.4, 4.4) if layer == 1 else rng.randf_range(5.2, 9.6))
			var pos_x := (p as Vector3).x + cos(a) * rr
			var pos_z := (p as Vector3).z + sin(a) * rr
			var y := y_raw
			if expanded:
				var local_ceil := _sample_ceiling(ceil_img, mask_box, Vector2(pos_x, pos_z), ceil_min, ceil_max)
				var core_k := clampf((local_ceil - ceil_min) / maxf(ceil_max - ceil_min, 1.0), 0.0, 1.0)
				if layer == 0:
					y = y_raw * GAS_HEIGHT * lerpf(0.85, 1.05, core_k)
				elif layer == 1:
					y = minf(y_raw * GAS_HEIGHT * lerpf(0.74, 1.15, core_k), local_ceil * 0.62)
				else:
					var u2 := clampf((y_raw - 5.2) / 4.4, 0.0, 1.0)
					y = lerpf(ceil_min * 0.58, local_ceil * 0.86, clampf(u2 * (0.50 + 0.50 * core_k) + 0.22 * core_k, 0.0, 1.0))
			var pos := Vector3(pos_x, (p as Vector3).y + y, pos_z)
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, pos))
			mm.set_instance_custom_data(i, Color(rng.randf_range(GAS_PUFF_MIN, GAS_PUFF_MAX) * size_k, rng.randf(),
				rng.randf_range(0.58, 0.88) * dens_k, layer + rng.randf() * 0.9))
			band_counts[layer] = int(band_counts.get(layer, 0)) + 1
			y_min = minf(y_min, pos.y)
			y_max = maxf(y_max, pos.y)
			i += 1
	# Hero dark-dust core cards tucked into the lower/interior pocket of Max nebula patches (N2).
	for k in n_dust_cores:
		var p: Vector3 = ps[(k * 3 + ps.size() / 2) % ps.size()]
		var cpos := p + Vector3(rng.randf_range(-3.5, 3.5), rng.randf_range(-3.0, -0.8) * GAS_HEIGHT, rng.randf_range(-3.5, 3.5))
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, cpos))
		mm.set_instance_custom_data(i, Color(rng.randf_range(GAS_PUFF_MIN * 1.05, GAS_PUFF_MAX * 1.15) * size_k, rng.randf(),
			rng.randf_range(0.82, 0.98) * dens_k, 0.0 + rng.randf() * 0.9))
		band_counts[0] = int(band_counts.get(0, 0)) + 1
		y_min = minf(y_min, cpos.y)
		y_max = maxf(y_max, cpos.y)
		i += 1
	# Rank patch hexes by baked ceiling height so high canopy veils (band 3) crown tall interior turrets instead of floating over perimeter edges.
	var peak_hexes := ps.duplicate()
	peak_hexes.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return _sample_ceiling(ceil_img, mask_box, Vector2(a.x, a.z), ceil_min, ceil_max) > _sample_ceiling(ceil_img, mask_box, Vector2(b.x, b.z), ceil_min, ceil_max))
	# One or two broad puffs form the airy sunlit high canopy veil (band 3).
	for k in n_big:
		var pick_idx := rng.randi() % ps.size()
		var p: Vector3 = peak_hexes[k % mini(3, peak_hexes.size())] if (expanded and k < 2) else ps[pick_idx]
		var vlayer := 3 if k < 2 else 1
		var vy := rng.randf_range(12.5, 16.0) if k < 2 else rng.randf_range(2.0, 5.5)
		var vpos := p + Vector3(rng.randf_range(-4, 4), vy, rng.randf_range(-4, 4))
		if expanded:
			var vceil := _sample_ceiling(ceil_img, mask_box, Vector2(vpos.x, vpos.z), ceil_min, ceil_max)
			if vlayer == 3:
				var u3 := clampf((vy - 12.5) / 3.5, 0.0, 1.0)
				var hi_y := maxf(vceil * 0.96, 17.5)
				var lo_y := minf(maxf(vceil * 0.78, 16.5), hi_y)
				vpos.y = p.y + lerpf(lo_y, hi_y, u3)
			else:
				vpos.y = p.y + minf(vy * GAS_HEIGHT, vceil * 0.62)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, vpos))
		mm.set_instance_custom_data(i, Color(rng.randf_range(GAS_VEIL_MIN, GAS_VEIL_MAX) * size_k, rng.randf(),
			rng.randf_range(0.32, 0.44) * dens_k, vlayer + rng.randf() * 0.9))
		band_counts[vlayer] = int(band_counts.get(vlayer, 0)) + 1
		y_min = minf(y_min, vpos.y)
		y_max = maxf(y_max, vpos.y)
		i += 1
	var mi := MultiMeshInstance3D.new()
	mi.name = "Storm" if storm else "Nebula"
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	# Issue 1262: Max uses the same bounded cards and baked lattice as High (1070's masking saved 2.2 ms on Max in its
	# run 1); VS_1262_OLD=cards restores Max's unbounded cards for the before and after timing.
	var high: bool = expanded and (W.quality == "high" or (W.quality == "max" and not LOOK.perf_old("cards")))
	if not storm and high and _gas_lattice == null and ResourceLoader.exists(GAS_LATTICE_PATH):
		if _shared_gas_lattice == null:
			var source = load(GAS_LATTICE_PATH)
			_shared_gas_lattice = source.texture()
			_shared_gas_lattice_origin = source.origin
		_gas_lattice = _shared_gas_lattice
		_gas_lattice_origin = _shared_gas_lattice_origin
	var cached_noise := not storm and high and _gas_lattice != null
	var code := _gas_card_shader(storm, high, cached_noise)
	if _wake != null and not storm:
		code = WAKE.into_cards(code, _wake.points)
		_wake_mats.append(m)
	m.shader = SHADER_CACHE.for_code(code)
	if cached_noise:
		m.set_shader_parameter("gas_hash_lattice", _gas_lattice)
		m.set_shader_parameter("gas_hash_origin", _gas_lattice_origin)
	if expanded:
		m.set_shader_parameter("height_scale", GAS_HEIGHT)
	var sun_dir := gas_sun()
	var sun_col := gas_sun_color()
	m.set_shader_parameter("sun_v", sun_dir)
	m.set_shader_parameter("sun_col", sun_col)
	if OS.get_environment("VS_GAS_FLAT") == "1":
		m.set_shader_parameter("flat_rates", 1.0)   # capture variant only (#230 NB8); never set in play
	if wisps_on():
		m.set_shader_parameter("hull_wisp_cap", float(HULL_WISP["storm" if storm else "gas"]))   # issue 3062: the wisp test
	m.set_shader_parameter("mask_tex", mk[0])
	m.set_shader_parameter("mask_box", mk[1])
	m.set_shader_parameter("ceil_tex", ceil_tex)
	m.set_shader_parameter("ceil_min", ceil_min)
	m.set_shader_parameter("ceil_max", ceil_max)
	m.set_shader_parameter("combat_light_count", 0)
	var g := 1.0
	var plo: Vector3 = ps[0]
	var phi := plo
	for pt in ps:
		plo = plo.min(pt)
		phi = phi.max(pt)
	var pos_arr := PackedVector4Array()
	var col_arr := PackedVector4Array()
	pos_arr.resize(COMBAT_LIGHT_SLOTS)
	col_arr.resize(COMBAT_LIGHT_SLOTS)
	var patch_rec := {"mat": m, "fog_mat": null, "lo": plo - Vector3(GAS_FEATHER_REACH, 12.0, GAS_FEATHER_REACH),
		"hi": phi + Vector3(GAS_FEATHER_REACH, FOG_BOX_HEIGHT, GAS_FEATHER_REACH), "storm": storm, "lit_count": 0,
		"pos_arr": pos_arr, "col_arr": col_arr, "last_hash": 0,
		"bands": band_counts, "y_min": y_min, "y_max": y_max,
		"ceil_img": ceil_img, "ceil_min": ceil_min, "ceil_max": ceil_max, "mask_box": mask_box}
	_gas_patches.append(patch_rec)
	if storm:
		# Issue 3129 S2: isolated dust cell and moving billow normals.
		m.set_shader_parameter("billow_a", load(NEBULA_BILLOW_A_PATH))
		m.set_shader_parameter("flow_tex", load(ION_FILAMENT_FLOW_PATH))
		storm_mats.append(m)
		_storm_patches.append({"mat": m, "points": ps, "pending": [], "flares": []})
		m.set_shader_parameter("flash_count", 0)
	else:
		# Issue 3129 N2: three authored seamless volumetric billow maps + dark dust core separation (RULEBOOK 10.9).
		m.set_shader_parameter("billow_a", load(NEBULA_BILLOW_A_PATH))
		m.set_shader_parameter("billow_b", load(NEBULA_BILLOW_B_PATH))
		m.set_shader_parameter("billow_c", load(NEBULA_BILLOW_C_PATH))
		m.set_shader_parameter("c_dark", NEBULA_DARK)
		m.set_shader_parameter("c_shadow", NEBULA_SHADOW)
		m.set_shader_parameter("c_lit", NEBULA_LIT)
		m.set_shader_parameter("c_glow", NEBULA_GLOW)
		m.set_shader_parameter("c_dust", NEBULA_DUST)
		_sheet_colour_override(m)
	# drawn before the board's own fills, so a move hex inside the gas still shows on top
	m.render_priority = -5
	gas_mats.append([m, g])
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Vertex-expanded cards need bounds that include their scaled visible radius.
	mi.extra_cull_margin = GAS_VEIL_MAX * GAS_CLOUD_SCALE * 0.5 + GAS_PUFF_REACH if expanded else 30.0
	add_child(mi)
	if volume:
		_fog_patch(ps, m, mk, cm, storm, patch_rec)


func _fog_patch(ps: Array, card: ShaderMaterial, mk: Array, cm: Array, storm: bool, patch_rec := {}) -> void:
	const NOISE_PATH := "res://world/nebula_noise.res"
	if not ResourceLoader.exists(NOISE_PATH):
		push_error("Issue 368: bake world/nebula_noise_bake.gd before the fog bench")
		return
	var lo: Vector3 = ps[0]
	var hi := lo
	for point in ps:
		lo = lo.min(point)
		hi = hi.max(point)
	var volume := FogVolume.new()
	volume.name = "StormFog368" if storm else "NebulaFog368"
	volume.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	volume.size = Vector3(hi.x - lo.x + GAS_FIELD_REACH * 2.0, FOG_BOX_HEIGHT, hi.z - lo.z + GAS_FIELD_REACH * 2.0)
	volume.position = Vector3((hi.x + lo.x) * 0.5, FOG_BOX_BOTTOM + FOG_BOX_HEIGHT * 0.5, (hi.z + lo.z) * 0.5)
	var mat := ShaderMaterial.new()
	var code: String = _fog_shader(storm)
	if _wake != null and not storm:
		code = WAKE.into_fog(code, _wake.points)
		_wake_mats.append(mat)
	mat.shader = SHADER_CACHE.for_code(code)
	if _fog_noise == null:
		if _shared_fog_noise == null:
			_shared_fog_noise = load(NOISE_PATH).texture()
		_fog_noise = _shared_fog_noise
	mat.set_shader_parameter("noise_tex", _fog_noise)
	mat.set_shader_parameter("mask_tex", mk[0])
	mat.set_shader_parameter("mask_box", mk[1])
	mat.set_shader_parameter("ceil_tex", cm[0])
	mat.set_shader_parameter("ceil_min", float(cm[2]))
	mat.set_shader_parameter("ceil_max", float(cm[3]))
	mat.set_shader_parameter("sun_v", gas_sun())
	mat.set_shader_parameter("sun_col", gas_sun_color())
	mat.set_shader_parameter("combat_light_count", 0)
	for key in ["c_dark", "c_shadow", "c_lit", "c_glow"]:
		if storm: continue
		# Shader defaults are not returned by get_shader_parameter until set.
		var value = card.get_shader_parameter(key)
		if value == null:
			value = NEBULA_SHADOW if key == "c_shadow" else (NEBULA_LIT if key == "c_lit" else (NEBULA_GLOW if key == "c_glow" else NEBULA_DARK))
		mat.set_shader_parameter(key, value)
	if not patch_rec.is_empty():
		patch_rec["fog_mat"] = mat
	if storm:
		storm_mats.append(mat)
		mat.set_shader_parameter("flash_count", 0)
		_storm_patches.back()["fog_mat"] = mat
	else:
		mat.set_shader_parameter("storm", 0.0)
	volume.material = mat
	fog_mats.append(mat)
	add_child(volume)


# Issue 4266 (M3A): deterministic 2D value noise for CPU-baked 64x64 R8 cumulus ceiling maps.
static func _ceil_hash(ix: int, iz: int, seed_v: int) -> float:
	var h: int = (ix * 374761393 + iz * 668265263 + seed_v * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float((h ^ (h >> 16)) & 0xffff) / 65535.0


static func _ceil_vnoise(x: float, z: float, seed_v: int) -> float:
	var ix := int(floor(x))
	var iz := int(floor(z))
	var fx := x - float(ix)
	var fz := z - float(iz)
	var ux := fx * fx * (3.0 - 2.0 * fx)
	var uz := fz * fz * (3.0 - 2.0 * fz)
	var a := _ceil_hash(ix, iz, seed_v)
	var b := _ceil_hash(ix + 1, iz, seed_v)
	var c := _ceil_hash(ix, iz + 1, seed_v)
	var d := _ceil_hash(ix + 1, iz + 1, seed_v)
	return lerpf(lerpf(a, b, ux), lerpf(c, d, ux), uz)


static func _ceil_fbm(wx: float, wz: float, seed_v: int) -> float:
	# Three rotated octaves so no crest aligns with world X/Z axes (zero straight edges).
	var p0x := wx * 0.036 + wz * 0.015
	var p0z := -wx * 0.015 + wz * 0.036
	var o0 := _ceil_vnoise(p0x, p0z, seed_v)
	var p1x := wx * 0.068 - wz * 0.044 + 17.3
	var p1z := wx * 0.044 + wz * 0.068 - 11.7
	var o1 := _ceil_vnoise(p1x, p1z, seed_v + 101)
	var p2x := wx * 0.125 + wz * 0.072 - 23.1
	var p2z := -wx * 0.072 + wz * 0.125 + 29.4
	var o2 := _ceil_vnoise(p2x, p2z, seed_v + 211)
	return 0.56 * o0 + 0.29 * o1 + 0.15 * o2


# Shared deterministic 64x64 R8 height/ceiling map per cloud patch (from patch seed: interior dome profile
# from foot.r + multi-octave macro crest noise pow(n, 2.2)). Storm: 10..36, Nebula: 8..26.
# Never draws from self.rng so downstream layout streams stay unchanged.
func _ceiling_map(ps: Array, mk: Array, storm: bool) -> Array:
	var mask_box: Vector4 = mk[1]
	var mask_img: Image = mk[2]
	var mw := mask_img.get_width()
	var mh := mask_img.get_height()
	var ceil_min := STORM_CEIL_MIN if storm else NEBULA_CEIL_MIN
	var ceil_max := STORM_CEIL_MAX if storm else NEBULA_CEIL_MAX
	var centroid := Vector2.ZERO
	for pt in ps:
		centroid += Vector2((pt as Vector3).x, (pt as Vector3).z)
	if not ps.is_empty():
		centroid /= float(ps.size())
	var base_seed := int(W.setting.get("seed", 7)) if W != null and W.get("setting") is Dictionary else 7
	var patch_seed: int = absi(hash("ceil|%d|%d|%.1f|%.1f" % [base_seed, 1 if storm else 0, centroid.x, centroid.y])) & 0x7fffffff
	var raw := PackedFloat32Array()
	raw.resize(CEIL_TEX_SIZE * CEIL_TEX_SIZE)
	var domes := PackedFloat32Array()
	domes.resize(CEIL_TEX_SIZE * CEIL_TEX_SIZE)
	var n_lo := 1.0
	var n_hi := 0.0
	var core_lo := 1.0
	var core_hi := 0.0
	for tz in CEIL_TEX_SIZE:
		var v := (float(tz) + 0.5) / float(CEIL_TEX_SIZE)
		var wz := mask_box.y + v / mask_box.w
		var mz := clampi(int(floor(v * float(mh))), 0, mh - 1)
		for tx in CEIL_TEX_SIZE:
			var u := (float(tx) + 0.5) / float(CEIL_TEX_SIZE)
			var wx := mask_box.x + u / mask_box.z
			var mx := clampi(int(floor(u * float(mw))), 0, mw - 1)
			var px := mask_img.get_pixel(mx, mz)
			var dome := clampf(smoothstep(0.08, 1.05, px.r) * (0.35 + 0.65 * px.g), 0.0, 1.0)
			var idx := tz * CEIL_TEX_SIZE + tx
			domes[idx] = dome
			var n := _ceil_fbm(wx, wz, patch_seed)
			raw[idx] = n
			if dome > 0.65:
				core_lo = minf(core_lo, n)
				core_hi = maxf(core_hi, n)
			if dome > 0.25:
				n_lo = minf(n_lo, n)
				n_hi = maxf(n_hi, n)
	if core_hi - core_lo >= 0.05:
		n_lo = core_lo
		n_hi = core_hi
	elif n_hi - n_lo < 0.05:
		n_lo = 0.2
		n_hi = 0.8
	var bytes := PackedByteArray()
	bytes.resize(CEIL_TEX_SIZE * CEIL_TEX_SIZE)
	var base_dome_k := 0.26 if storm else 0.24
	for idx in CEIL_TEX_SIZE * CEIL_TEX_SIZE:
		var n_norm := clampf((raw[idx] - n_lo) / maxf(n_hi - n_lo, 0.05), 0.0, 1.0)
		var crest := pow(n_norm, 2.2)
		var h_norm := clampf(domes[idx] * (base_dome_k + (1.0 - base_dome_k) * crest), 0.0, 1.0)
		bytes[idx] = clampi(int(roundf(h_norm * 255.0)), 0, 255)
	var img := Image.create_from_data(CEIL_TEX_SIZE, CEIL_TEX_SIZE, false, Image.FORMAT_R8, bytes)
	return [ImageTexture.create_from_image(img), img, ceil_min, ceil_max]


static func _sample_ceiling(img: Image, mask_box: Vector4, xz: Vector2, ceil_min: float, ceil_max: float) -> float:
	var u := clampf((xz.x - mask_box.x) * mask_box.z, 0.0, 1.0)
	var v := clampf((xz.y - mask_box.y) * mask_box.w, 0.0, 1.0)
	var w := img.get_width()
	var h := img.get_height()
	var fx := clampf(u * float(w) - 0.5, 0.0, float(w - 1))
	var fz := clampf(v * float(h) - 0.5, 0.0, float(h - 1))
	var x0 := int(floor(fx))
	var z0 := int(floor(fz))
	var x1 := mini(x0 + 1, w - 1)
	var z1 := mini(z0 + 1, h - 1)
	var tx := fx - float(x0)
	var tz := fz - float(z0)
	var a := lerpf(img.get_pixel(x0, z0).r, img.get_pixel(x1, z0).r, tx)
	var b := lerpf(img.get_pixel(x0, z1).r, img.get_pixel(x1, z1).r, tx)
	return lerpf(ceil_min, ceil_max, lerpf(a, b, tz))


# CPU mirror of GAS_CARD_SUPPORT's gas_band_world and gas_band_crop for regression verification.
static func gas_band_world_cpu(band: float, height_scale: float, local_ceil: float, card_phase: float) -> Vector2:
	var base := Vector2(-6.5, 2.2) if band < 0.5 else (Vector2(0.5, 8.5) if band < 1.5 else (Vector2(5.5, 14.2) if band < 2.5 else Vector2(10.5, 18.2)))
	base *= height_scale
	var jitter := (card_phase - 0.45) * 4.2
	var top_w := base.y
	var bot_w := base.x
	if band < 0.5:
		top_w = minf(base.y, maxf(local_ceil * 0.45, 2.5))
	elif band < 1.5:
		top_w = minf(base.y + jitter * 0.4, maxf(local_ceil * 0.85, 5.5))
		bot_w = minf(base.x, top_w - 3.5)
	elif band < 2.5:
		top_w = maxf(local_ceil * 0.95 + jitter, 7.5)
		bot_w = minf(base.x * 0.72, top_w - 5.5)
	else:
		top_w = maxf(local_ceil * 1.06 + jitter, 9.5)
		bot_w = minf(minf(base.x * 0.55, 10.0), top_w - 5.0)
	return Vector2(bot_w, maxf(top_w, bot_w + 2.5))


static func gas_band_crop_cpu(band: float, height_scale: float, ceil_lo: float, ceil_hi: float, card_phase: float) -> Vector2:
	var lo_b := gas_band_world_cpu(band, height_scale, ceil_lo - 3.0, card_phase)
	var hi_b := gas_band_world_cpu(band, height_scale, ceil_hi + 7.5, card_phase)
	return Vector2(minf(lo_b.x, hi_b.x), maxf(lo_b.y, hi_b.y))


# the patch's footprint as a small two-channel float texture over its hexes (one texel per world unit): r the soft
# round field (a Gaussian round each hex centre, summed), g the inward feather of the external boundary; returns [texture, Vector4(x0, z0, 1/w, 1/h)]
func _mask(ps: Array, feather := 2.0) -> Array:
	const HIN := 8.660254          # a hex's inner radius (corner radius 10, board.gd HS)
	const STEP := 1.0
	const SIG2 := 42.0             # the round field's spread (squared): about a fifth of a hex centre's strength at its edge
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for p in ps:
		lo = lo.min(Vector2((p as Vector3).x, (p as Vector3).z))
		hi = hi.max(Vector2((p as Vector3).x, (p as Vector3).z))
	var expanded := gas_route != "today"
	var margin := GAS_CLOUD_MARGIN if expanded else GAS_MASK_MARGIN
	lo -= Vector2(margin, margin)
	hi += Vector2(margin, margin)
	var w := int(ceil((hi.x - lo.x) / STEP)) + 1
	var h := int(ceil((hi.y - lo.y) / STEP)) + 1
	var f := PackedFloat32Array()
	f.resize(w * h * 2)
	for j in w * h:
		f[j * 2] = 0.0
		f[j * 2 + 1] = 2.0
	for p in ps:
		var c := Vector2((p as Vector3).x, (p as Vector3).z)
		var reach := GAS_FIELD_REACH if expanded else 14.0
		var x0 := int((c.x - reach - lo.x) / STEP)
		var z0 := int((c.y - reach - lo.y) / STEP)
		for zi in range(maxi(z0, 0), mini(z0 + int(reach * 2.0 / STEP) + 2, h)):
			var dz := absf(lo.y + zi * STEP - c.y)
			for xi in range(maxi(x0, 0), mini(x0 + int(reach * 2.0 / STEP) + 2, w)):
				var dx := absf(lo.x + xi * STEP - c.x)
				var j := (zi * w + xi) * 2
				var q := dx * dx + dz * dz
				if expanded:
					# Issue 1263 + 2035: round window and circular distance (never hexagonal isolines), so the
					# cloud footprint reaches zero smoothly without echoing hex edges.
					var dist := sqrt(q)
					f[j] += exp(-q / GAS_FIELD_SIG2) * (1.0 - smoothstep(GAS_FIELD_FADE, GAS_FIELD_REACH, dist))
					var d := dist / (HIN * GAS_CLOUD_SCALE)
					if d < f[j + 1]:
						f[j + 1] = d
				else:
					f[j] += exp(-q / SIG2)
					var d := maxf(dx, 0.5 * dx + 0.8660254 * dz) / HIN
					if d < f[j + 1]:
						f[j + 1] = d
	# Shared edges are not boundaries. Feather inward from only the union's outside.
	var edges: Array = []
	for p in ps:
		var c := Vector2((p as Vector3).x, (p as Vector3).z)
		for k in 6:
			var normal := Vector2(cos(k * TAU / 6.0), sin(k * TAU / 6.0))
			var neighbor := c + normal * HIN * 2.0
			var shared := false
			for q in ps:
				if neighbor.distance_squared_to(Vector2((q as Vector3).x, (q as Vector3).z)) < 0.1:
					shared = true
					break
			if not shared:
				var tangent := Vector2(-normal.y, normal.x) * 5.0
				edges.append([c + normal * HIN - tangent, c + normal * HIN + tangent])
	for zi in h:
		for xi in w:
			var j := (zi * w + xi) * 2 + 1
			if gas_route != "today":
				# The marked hex samples a larger cloud. Feather past the union, including its outside,
				# with a wide enough ramp (0.55..GAS_FEATHER_END) so the outer texel step stays strictly smooth.
				f[j] = 1.0 - smoothstep(0.55, GAS_FEATHER_END, f[j])
				continue
			if f[j] >= 1.0:
				f[j] = 0.0
				continue
			var point := lo + Vector2(xi, zi) * STEP
			var distance_to_edge := feather
			for edge in edges:
				var a: Vector2 = edge[0]
				var ab: Vector2 = edge[1] - a
				var near := a + ab * clampf((point - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
				distance_to_edge = minf(distance_to_edge, point.distance_to(near))
			f[j] = smoothstep(0.0, feather, distance_to_edge)
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGF, f.to_byte_array())
	return [ImageTexture.create_from_image(img), Vector4(lo.x - 0.5 * STEP, lo.y - 0.5 * STEP, 1.0 / (w * STEP), 1.0 / (h * STEP)), img]


func cloud_span() -> float:
	var mask: Array = _mask([Vector3.ZERO])
	var image: Image = mask[2]
	var first := image.get_width()
	var last := -1
	for x in image.get_width():
		if image.get_pixel(x, image.get_height() / 2).g > 0.001:
			first = mini(first, x)
			last = maxi(last, x)
	return float(last - first + 1) / (mask[1].z * image.get_width())


func _set_flashes(fs: Array) -> void:
	var count := mini(fs.size(), 8)
	if count == 0 and _flash_count == 0:
		return
	if count > 1:
		fs.sort_custom(func(a, z): return a.w > z.w)
	var arr: Array = []
	for k in 8:
		arr.append(fs[k] if k < count else Vector4.ZERO)
	for mat in storm_mats:
		mat.set_shader_parameter("flashes", arr)
		mat.set_shader_parameter("flash_count", count)
	_flash_count = count


# Issue 3129 (Direction S2): batched curved 3D braided magnetic plasma filaments + drifting charged ion motes
# inside the storm cloud height band (y = -1..+11), retiring vertical cartoon bolt_a/b/c clipart cards by default.
# Legacy VS_STORM_BOLTS=baked / VS_STORM_BOLTS=ribbon remain opt-in only for historical comparison captures.
func _bolts(ps: Array) -> void:
	if bolt_style == "filament":
		_build_ion_filaments(ps)
		_build_ion_motes(ps)
		return
	var bm := ShaderMaterial.new()
	bm.shader = SHADER_CACHE.for_code(BOLT_SHADER)
	var baked := bolt_style == "baked" and _bolt_materials()
	if not baked:
		bolt_style = "ribbon"
	var lit := 0
	var now := _bolt_now()
	for patch in _patches(ps):
		var center := Vector3.ZERO
		for point in patch: center += point
		var burst := {"center": center / float(patch.size()), "bolts": [], "next": now + rng.randf_range(0.3, 3.5)}
		_storm_bursts.append(burst)
		var count := clampi(ceili(float(patch.size()) / 2.0), 2, 4)
		var anchors: Array = []
		for index in count:
			# Farthest unused cloud mass first, with local spread for a one-hex patch.
			var anchor: Vector3 = patch[rng.randi() % patch.size()]
			var best := -1.0
			for point in patch:
				var nearest := INF
				for used in anchors: nearest = minf(nearest, point.distance_squared_to(used))
				if nearest > best:
					best = nearest
					anchor = point
			anchors.append(anchor)
			var angle := float(index) * TAU / float(count) + rng.randf_range(-0.25, 0.25)
			var a := anchor + Vector3(cos(angle) * 5.0, rng.randf_range(12.0, 22.0), sin(angle) * 5.0)
			var z := a + Vector3(cos(angle + 1.0) * 10.0, rng.randf_range(-10.0, -5.0), sin(angle + 1.0) * 10.0)
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			# The ribbon paths are drawn by the random stream either way, so the baked bolts leave every later layout
			# (the debris after the storm) exactly where it was.
			var path := _jag(a, z, 9, 0.09)
			if not baked: _ribbon(st, path, 0.20, 1.15)
			var forks := rng.randi_range(2, 4)
			var fork_paths: Array = []
			for k in forks:
				var j := 2 + k * (path.size() - 4) / forks
				var start: Vector3 = path[j]
				# Alternating wide angles keep forks separate in the battle camera.
				var turn := (0.85 + float(k) * 0.18) * (1.0 if k % 2 == 0 else -1.0)
				var direction := (z - a).normalized().rotated(Vector3.UP, turn)
				var tip := start + direction * rng.randf_range(7.0, 11.0) + Vector3(0, rng.randf_range(0.0, 5.0), 0)
				var fork := _jag(start, tip, 6, 0.11)
				if not baked: _ribbon(st, fork, 0.115, 0.85, true)
				fork_paths.append(fork)
			var variant := bolts.size() % BOLT_VARIANTS.size()
			var mi := MeshInstance3D.new()
			if baked:
				mi.mesh = _bolt_card_mesh()
				mi.transform = bolt_card_transform(a, z)
				mi.custom_aabb = AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
				mi.material_override = _bolt_mats[variant]
			else:
				mi.mesh = st.commit()
				mi.material_override = bm
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			var light: OmniLight3D = null
			if lit < 4:
				light = OmniLight3D.new()
				light.light_color = Color(0.52, 0.74, 1.0)
				light.omni_range = 40.0
				light.omni_attenuation = 1.4
				light.shadow_enabled = false
				light.light_volumetric_fog_energy = 1.4 if gas_route == "fog" and W.quality == "max" and lit < 2 else 0.0
				light.light_energy = 0.0
				light.position = (a + z) * 0.5
				add_child(light)
				lit += 1
			var bolt := {"mi": mi, "light": light, "pos": (a + z) * 0.5,
				"next": burst.next, "start": -1e9, "soft": false, "fork_paths": fork_paths, "path": path,
				"variant": variant, "strikes": 0, "frame": -1.0, "gain": 0.0}
			bolts.append(bolt)
			burst.bolts.append(bolt)


# Issue 1360: one material per baked variant; false (and the ribbon) when an atlas is missing.
func _bolt_materials() -> bool:
	if not _bolt_mats.is_empty():
		return true
	if _shared_bolt_mats.size() == BOLT_VARIANTS.size():
		_bolt_mats = _shared_bolt_mats.duplicate()
		return true
	var shader := SHADER_CACHE.for_code(BOLT_FLIP_SHADER)
	var built: Array[ShaderMaterial] = []
	for key in BOLT_VARIANTS:
		var tex := bolt_atlas(key)
		if tex == null:
			push_warning("Issue 1360: storm bolt atlas %s is missing; storms fall back to the ribbon" % key)
			return false
		var m := ShaderMaterial.new()
		m.shader = shader
		m.set_shader_parameter("atlas", tex)
		built.append(m)
	_shared_bolt_mats = built
	_bolt_mats = built.duplicate()
	return true


static func _bolt_card_mesh() -> QuadMesh:
	if _bolt_card == null:
		_bolt_card = QuadMesh.new()
		_bolt_card.size = Vector2.ONE
	return _bolt_card


# The card for a bolt from a to z: its origin is the tile's centre, its y column runs from z up to a over the whole tile
# height (the main channel fills BOLT_FILL of it), and its x and z columns are the same length, square to it. The shader
# turns the card about that axis to face the camera, so the bolt keeps the ribbon's start, end and storm footprint.
static func bolt_card_transform(a: Vector3, z: Vector3) -> Transform3D:
	var h := a.distance_to(z) / BOLT_FILL
	var up := (a - z).normalized()
	var side := up.cross(Vector3.UP)
	if side.length() < 0.1: side = up.cross(Vector3.RIGHT)
	side = side.normalized()
	var depth := side.cross(up).normalized()
	return Transform3D(Basis(side * h, up * h, depth * h), (a + z) * 0.5)


# Bolts run on the effects clock (fx.now): a hit pause or a slow death slows the strike with every other effect.
# Without a battle presenter (a bench world) they run on this node's own clock.
func _bolt_now() -> float:
	var effects = _tick_presenter.get("gfx") if is_instance_valid(_tick_presenter) else null
	return float(effects.now) if is_instance_valid(effects) else clock


# Issue 1360: which baked frame a strike shows and how bright, age seconds after it starts. A reduced or refused strike
# holds the variant's return-stroke frame (no flicker) and eases through the old soft envelope's lower peak.
static func bolt_frame(age: float, soft: bool, variant: int) -> Vector2:
	if age < 0.0:
		return Vector2(-1.0, 0.0)
	if soft:
		var g := _flash(age, true)
		return Vector2(float(BOLT_PEAK[BOLT_VARIANTS[variant]]), g) if g > 0.0 else Vector2(-1.0, 0.0)
	if age >= BOLT_LIFE:
		return Vector2(-1.0, 0.0)
	return Vector2(floorf(age / BOLT_LIFE * BOLT_FRAMES), 1.0)


func _jag(a: Vector3, z: Vector3, n: int, amp: float) -> Array:
	var out: Array = [a]
	var len := a.distance_to(z)
	for i in range(1, n):
		var t := float(i) / n
		out.append(a.lerp(z, t) + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * len * amp)
	out.append(z)
	return out


# A continuous six-sided hot channel, with two joined soft skirts around it.
# Shared rings avoid the bright rectangular wedges of separate segment quads.
func _ribbon(st: SurfaceTool, path: Array, w_core: float, w_glow: float, branch := false) -> void:
	var frames: Array = []
	for i in path.size():
		var tangent: Vector3 = (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
		var side := tangent.cross(Vector3.UP)
		if side.length() < 0.1: side = tangent.cross(Vector3.RIGHT)
		side = side.normalized()
		if i > 0 and side.dot(frames.back()[0]) < 0.0: side = -side
		frames.append([side, tangent.cross(side).normalized()])
	for i in path.size() - 1:
		var p0: Vector3 = path[i]
		var p1: Vector3 = path[i + 1]
		var taper0 := lerpf(1.0, 0.06, float(i) / float(path.size() - 1)) if branch else _main_taper(i, path.size())
		var taper1 := lerpf(1.0, 0.06, float(i + 1) / float(path.size() - 1)) if branch else _main_taper(i + 1, path.size())
		for ring in 6:
			var a := float(ring) * TAU / 6.0
			var z := float(ring + 1) * TAU / 6.0
			var u0: Vector3 = p0 + (frames[i][0] * cos(a) + frames[i][1] * sin(a)) * w_core * taper0
			var u1: Vector3 = p0 + (frames[i][0] * cos(z) + frames[i][1] * sin(z)) * w_core * taper0
			var v0: Vector3 = p1 + (frames[i+1][0] * cos(a) + frames[i+1][1] * sin(a)) * w_core * taper1
			var v1: Vector3 = p1 + (frames[i+1][0] * cos(z) + frames[i+1][1] * sin(z)) * w_core * taper1
			for vertex in [u0, v0, v1, u0, v1, u1]:
				st.set_color(Color(1.0 if branch else 0.0, 1.0, 0.0, 1.0))
				st.add_vertex(vertex)
		for axis in 2:
			_quad(st, p0, p1, frames[i][axis] * w_glow * taper0, frames[i+1][axis] * w_glow * taper1, 0.30, branch, false)
			_quad(st, p0, p1, frames[i][axis] * w_glow * 1.3 * taper0, frames[i+1][axis] * w_glow * 1.3 * taper1, 0.16, branch, true)


# Issue 1269: the main channel narrows over its last two rings at both ends,
# so a close (c26) bolt ends in a point instead of a flat cut.
static func _main_taper(ring: int, count: int) -> float:
	var from_end := mini(ring, count - 1 - ring)
	return 0.12 if from_end == 0 else (0.55 if from_end == 1 else 1.0)


func _quad(st: SurfaceTool, p0: Vector3, p1: Vector3, side0: Vector3, side1: Vector3, alpha: float, branch: bool, corona: bool) -> void:
	var cm := Color(1.0 if branch else 0.0, 0.0, 1.0 if corona else 0.0, alpha)
	var ce := Color(cm.r, cm.g, cm.b, 0.0)
	for sgn in [1.0, -1.0]:
		var e0: Vector3 = p0 + side0 * sgn
		var e1: Vector3 = p1 + side1 * sgn
		for v in [[p0, cm], [p1, cm], [e1, ce], [p0, cm], [e1, ce], [e0, ce]]:
			st.set_color(v[1])
			st.add_vertex(v[0])


# One rise and a cooling tail per strike. No second full-field flash on a dip.
# Reduced or refused flashes keep their geometry and ease through a lower peak.
static func _flash(t: float, soft := false) -> float:
	if t < 0.0: return 0.0
	if soft:
		return smoothstep(0.0, 0.20, t) * (1.0 - smoothstep(0.28, 0.9, t)) * 0.22
	return smoothstep(0.0, 0.018, t) * (1.0 - smoothstep(0.055, 0.52, t)) * exp(-t * 1.8)


func _start_storm_burst(burst: Dictionary) -> void:
	var effects = _tick_presenter.get("gfx") if is_instance_valid(_tick_presenter) else null
	var now := _bolt_now()
	for index in burst.bolts.size():
		var bolt: Dictionary = burst.bolts[index]
		var delay := float(index) * 0.075
		bolt.start = now + delay
		bolt.soft = false
		if is_instance_valid(effects):
			# Book the lit gas and bloom as a conservative 48-unit disc. Storms
			# share the real fight's area counter, including other weapon effects.
			bolt.soft = not effects.flash_at(bolt.pos, now + delay, 48.0, 0.0, 0.52)
		if bolt_style == "baked":
			# Issue 1360: each strike plays the next variant, mirrored every other time, so a storm never repeats a shape
			# twice running (no random draws: the layout stream stays as it was).
			bolt.strikes = int(bolt.strikes) + 1
			bolt.variant = (int(bolt.variant) + 1) % BOLT_VARIANTS.size()
			(bolt.mi as MeshInstance3D).material_override = _bolt_mats[bolt.variant]
	burst.next = now + rng.randf_range(2.2, 6.5)


static func _instance_shader_ready(mi: MeshInstance3D) -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "dummy" and is_instance_valid(mi) and mi.material_override != null


# Issue 3129 (Direction S2): build 1 batched MultiMeshInstance3D of 6 to 10 curved horizontal/oblique braided
# plasma ribbons embedded inside each storm patch's cloud strata (y = -1..+11), backed by authored ion_arc_braids.png.
func _build_ion_filaments(ps: Array) -> void:
	_strike_rng.seed = hash("ion strikes|%d" % rng.seed)
	var lit := 0
	var now := _bolt_now()
	var low: bool = W.quality == "low"
	for patch in _patches(ps):
		var center := Vector3.ZERO
		var lo: Vector3 = patch[0]
		var hi := lo
		for point in patch:
			center += point as Vector3
			lo = lo.min(point as Vector3)
			hi = hi.max(point as Vector3)
		center /= float(patch.size())
		var count := clampi(patch.size() + 4, 6, 20)
		if low:
			count = clampi(patch.size() / 2 + 3, 4, 12)
		var mat := ShaderMaterial.new()
		mat.shader = HULL.shared_shader(ION.FILAMENT, "ion filament")
		mat.set_shader_parameter("flow_tex", load(ION_ARC_PATH))
		mat.set_shader_parameter("gas_time", clock)
		mat.set_shader_parameter("gain_a", _gas_k)
		mat.set_shader_parameter("calm", 0.0)
		if wisps_on():
			mat.set_shader_parameter("hull_wisp_cap", float(HULL_WISP["storm"]))
		mat.render_priority = -4
		_filament_mats.append(mat)
		var qm := QuadMesh.new()
		qm.size = Vector2(1.0, 1.0)
		qm.subdivide_width = FILAMENT_SUBDIV
		qm.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = qm
		mm.instance_count = count
		var slots: Array = []
		for idx in count:
			var i0: int = int(floor(float(idx) * float(patch.size()) / float(count))) % patch.size()
			var p0: Vector3 = patch[i0]
			# Give every nearby hex an equal chance, regardless of patch traversal order.
			var neighbors: Array[Vector3] = []
			for candidate: Vector3 in patch:
				var distance := Vector2(candidate.x - p0.x, candidate.z - p0.z).length()
				if distance >= 10.0 and distance <= 34.0:
					neighbors.append(candidate)
			var turn := float(idx) * TAU / float(count)
			var slot := _filament_shape(rng, p0, neighbors, turn, 1.0 if idx % 2 == 0 else -1.0, 0.25)
			slot.merge({"home": p0, "near": neighbors, "strikes": 0, "start": -1e9, "dur": 0.60, "soft": false,
				"base_amp": FILAMENT_IDLE, "amp": FILAMENT_IDLE, "travel": 0.0})
			mm.set_instance_transform(idx, slot.xf)
			mm.set_instance_custom_data(idx, Color(FILAMENT_IDLE, 0.0, float(slot.seed), float(slot.half_w)))
			slots.append(slot)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "IonFilaments"
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(lo - Vector3(32.0, 6.0, 32.0), (hi - lo) + Vector3(64.0, 24.0, 64.0))
		add_child(mmi)
		var patch_lights: Array = []
		if lit < 4:
			var light := OmniLight3D.new()
			light.light_color = Color(0.35, 0.78, 1.0)
			light.omni_range = 42.0
			light.omni_attenuation = 1.35
			light.shadow_enabled = false
			light.light_volumetric_fog_energy = 1.4 if gas_route == "fog" and W.quality == "max" and lit < 2 else 0.0
			light.light_energy = 0.0
			light.position = center + Vector3(0.0, 5.0, 0.0)
			add_child(light)
			patch_lights.append(light)
			lit += 1
		_filament_patches.append({
			"mmi": mmi, "mm": mm, "mat": mat, "slots": slots, "lights": patch_lights,
			"center": center, "next": now + rng.randf_range(0.35, 1.6), "cursor": 0,
		})


# One filament's place and shape over the hex at home, drawn from r: the layout stream at build, _strike_rng for a
# strike. near are the storm hexes it may run toward, turn its spread-out heading, side its curl, and lean how far its
# middle shifts toward the hex it runs to (0 keeps it over home). The draws keep their count and order, so the debris
# and everything else laid out after a storm stays exactly where it was.
static func _filament_shape(r: RandomNumberGenerator, home: Vector3, near: Array[Vector3], turn: float, side: float, lean: float) -> Dictionary:
	var to := home
	if not near.is_empty():
		to = near[r.randi_range(0, near.size() - 1)]
	var ang := turn + r.randf_range(-0.35, 0.35)
	var dir_xz := Vector3(cos(ang), 0.0, sin(ang))
	if not near.is_empty():
		var delta_xz := Vector3(to.x - home.x, 0.0, to.z - home.z).normalized()
		dir_xz = (delta_xz + dir_xz * 0.35).normalized()
	var span := r.randf_range(11.0, 24.0)
	var mid_xz := home.lerp(to, lean) + Vector3(r.randf_range(-STRIKE_JITTER, STRIKE_JITTER), 0.0, r.randf_range(-STRIKE_JITTER, STRIKE_JITTER))
	var ay := r.randf_range(0.0, 7.2)
	var by := clampf(ay + r.randf_range(-2.8, 2.8), -0.4, 7.8)
	var a := Vector3(mid_xz.x, ay, mid_xz.z) - dir_xz * (span * 0.5)
	var b := Vector3(mid_xz.x, by, mid_xz.z) + dir_xz * (span * 0.5)
	var mid := (a + b) * 0.5
	var perp := Vector3(-dir_xz.z, 0.0, dir_xz.x)
	var arch_y := r.randf_range(1.1, minf(2.8, 10.6 - maxf(ay, by)))
	var arch_v := Vector3(perp.x * r.randf_range(-1.6, 1.6), arch_y, perp.z * r.randf_range(-1.6, 1.6))
	var curl_v := perp * r.randf_range(1.1, 2.4) * side
	var seed_v := r.randf()
	r.randf_range(0.09, 0.16)   # issue 4137: the retired idle glow's draw, kept so later layouts do not move
	return {"a": a, "b": b, "pos": mid + arch_v * 0.5, "xf": Transform3D(Basis((b - a) * 0.5, arch_v, curl_v), mid),
		"min_y": minf(a.y, b.y) - 0.5, "max_y": maxf(a.y, b.y) + maxf(arch_y, 0.0),
		"seed": seed_v, "half_w": r.randf_range(1.35, 2.25)}


# Issue 4137: lay the slot's next bolt: a new seed (another row of the braid atlas, with its own mirroring and crop,
# never the last one's row) and a new place inside the slot's home hex, clear of the bolts already in this cascade.
func _roll_strike(slot: Dictionary, taken: Array[Vector3]) -> void:
	var best := {}
	var best_room := -1.0
	for _try in STRIKE_TRIES:
		var side := 1.0 if _strike_rng.randf() < 0.5 else -1.0
		var shape := _filament_shape(_strike_rng, slot.home, slot.near, _strike_rng.randf() * TAU, side, 0.0)
		var at: Vector3 = shape.pos
		var last: Vector3 = slot.pos
		var room := STRIKE_APART
		for other in taken:
			room = minf(room, Vector2(at.x - other.x, at.z - other.z).length())
		room += minf(Vector2(at.x - last.x, at.z - last.z).length(), STRIKE_MOVE)
		if room > best_room:
			best = shape
			best_room = room
		if best_room >= STRIKE_APART + STRIKE_MOVE:
			break
	var row := (int(float(slot.seed) * 4.0) + _strike_rng.randi_range(1, 3)) % 4
	best.seed = (float(row) + minf(fposmod(float(best.seed) * 4.0, 1.0), 0.999)) * 0.25
	slot.merge(best, true)
	slot.strikes = int(slot.strikes) + 1


# Issue 3129 (Direction S2): batched MultiMeshInstance3D of drifting ion dust inside storm hexes.
func _build_ion_motes(ps: Array) -> void:
	var per_hex := 10 if W.quality == "low" else 24
	for patch in _patches(ps):
		var count: int = patch.size() * per_hex
		var lo: Vector3 = patch[0]
		var hi := lo
		for pt in patch:
			lo = lo.min(pt as Vector3)
			hi = hi.max(pt as Vector3)
		var mat := ShaderMaterial.new()
		mat.shader = HULL.shared_shader(ION.MOTES, "ion storm motes")
		mat.set_shader_parameter("flow_tex", load(ION_ARC_PATH))
		mat.set_shader_parameter("gas_time", clock)
		mat.set_shader_parameter("gain_a", _gas_k)
		mat.set_shader_parameter("calm", 0.0)
		mat.render_priority = -4
		_mote_mats.append(mat)
		var qm := QuadMesh.new()
		qm.size = Vector2(1.0, 1.0)
		qm.material = mat
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = qm
		mm.instance_count = count
		var idx := 0
		for p in patch:
			var hp := p as Vector3
			for _k in per_hex:
				var off := Vector3(rng.randf_range(-8.0, 8.0), rng.randf_range(-2.2, 11.5), rng.randf_range(-8.0, 8.0))
				mm.set_instance_transform(idx, Transform3D(Basis.IDENTITY, hp + off))
				mm.set_instance_custom_data(idx, Color(rng.randf_range(0.16, 0.52), rng.randf(), hp.x, hp.z))
				idx += 1
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "IonMotes"
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(lo - Vector3(14.0, 5.0, 14.0), (hi - lo) + Vector3(28.0, 22.0, 28.0))
		add_child(mmi)


static func _filament_envelope(age: float, dur: float, soft: bool) -> float:
	if age < 0.0 or age >= dur or dur <= 0.0:
		return 0.0
	var u := clampf(age / dur, 0.0, 1.0)
	if soft:
		return smoothstep(0.0, 0.28, u) * (1.0 - smoothstep(0.55, 1.0, u)) * 0.22
	return smoothstep(0.0, 0.16, u) * (1.0 - smoothstep(0.36, 1.0, u)) * exp(-u * 0.55)


static func pick_spread_slots(slots: Array, first_idx: int, chain: int) -> Array[int]:
	var picked: Array[int] = []
	if slots.is_empty() or chain <= 0:
		return picked
	picked.append(posmod(first_idx, slots.size()))
	while picked.size() < mini(chain, slots.size()):
		var best := -1
		var widest := -1.0
		for i in slots.size():
			if i in picked:
				continue
			var a: Vector3 = slots[i].pos
			var nearest := INF
			for j in picked:
				var b: Vector3 = slots[j].pos
				nearest = minf(nearest, Vector2(a.x - b.x, a.z - b.z).length())
			if nearest > widest:
				best = i
				widest = nearest
		picked.append(best)
	return picked


func _start_filament_cascade(fp: Dictionary) -> void:
	var effects = _find_effects()
	var now := _bolt_now()
	var slots: Array = fp.slots
	if slots.is_empty():
		fp.next = now + 3.0
		return
	var chain := mini(slots.size(), _strike_rng.randi_range(2, 3))
	var first_idx := int(fp.cursor) % slots.size()
	var picked := pick_spread_slots(slots, first_idx, chain)
	var stride := 3 if slots.size() > 3 and slots.size() % 3 != 0 else 1
	fp.cursor = (first_idx + stride) % slots.size()
	# Overlap the travel peaks within a single cascade. Leave over a second
	# from the last onset to the next chain and book every branch separately.
	var spacing := _strike_rng.randf_range(0.08, 0.11)
	var taken: Array[Vector3] = []
	for k in chain:
		var slot: Dictionary = slots[picked[k]]
		var delay := float(k) * spacing
		var dur := _strike_rng.randf_range(0.60, 0.75)
		# Move the bolt first: the flash is booked, and the gas lit, where it will really strike.
		_roll_strike(slot, taken)
		taken.append(slot.pos)
		(fp.mm as MultiMesh).set_instance_transform(picked[k], slot.xf)
		slot.start = now + delay
		slot.dur = dur
		slot.soft = false
		if is_instance_valid(effects):
			# Book on the shared WCAG 2.3.1 flash-area counter (< 3 flashes/s across weapons and storms).
			slot.soft = not effects.flash_at(slot.pos, now + delay, 48.0, 0.0, dur)
	fp.next = now + lerpf(STRIKE_GAP[0], STRIKE_GAP[1], pow(_strike_rng.randf(), 2.0))


func _ensure_storm_corona() -> void:
	if _corona_mmi != null and is_instance_valid(_corona_mmi):
		return
	var mat := ShaderMaterial.new()
	mat.shader = HULL.shared_shader(ION.CORONA, "ion hull corona")
	mat.set_shader_parameter("flow_tex", load(ION_ARC_PATH))
	mat.set_shader_parameter("gas_time", clock)
	mat.set_shader_parameter("calm", 0.0)
	mat.render_priority = 4
	var qm := QuadMesh.new()
	qm.size = Vector2(1.0, 1.0)
	qm.subdivide_width = CORONA_SUBDIV
	qm.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = qm
	mm.instance_count = STORM_CORONA_POOL
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "StormHullCorona"
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.extra_cull_margin = 200.0
	mmi.visible = false
	add_child(mmi)
	_corona_mat = mat
	_corona_mm = mm
	_corona_mmi = mmi


# Use the live batch for one draw under the loading cover. At age zero
# the shader submits the full geometry but its envelope gives no visible light.
func _warm_storm_corona() -> void:
	var camera := get_viewport().get_camera_3d()
	var pose := Transform3D.IDENTITY
	if camera != null:
		pose = global_transform.affine_inverse() * camera.global_transform
	pose.origin -= pose.basis.z * 8.0
	pose.basis = pose.basis.scaled_local(Vector3(1.6, 0.4, 0.25))
	_corona_mm.set_instance_transform(0, pose)
	_corona_mm.set_instance_custom_data(0, Color(0.0, 1.0, 0.37, 0.22))
	_corona_mm.visible_instance_count = 1
	_corona_mmi.visible = true
	RenderingServer.frame_post_draw.connect(_finish_corona_warmup, CONNECT_ONE_SHOT)


func _finish_corona_warmup() -> void:
	# A real drain delivered before the first draw already owns these slots.
	if is_instance_valid(_corona_mmi) and _corona_arcs.is_empty():
		_corona_mm.visible_instance_count = 0
		_corona_mmi.visible = false


func _can_follow_corona_ship(ship) -> bool:
	if not is_instance_valid(ship) or ship.dead or ship.gone:
		return false
	var ship_root = ship.root
	return is_instance_valid(ship_root) and not ship_root.is_queued_for_deletion()


func _spawn_storm_corona(pos: Vector3, unit_id: String, soft := false) -> void:
	_ensure_storm_corona()
	var effects = _find_effects()
	var ships = effects.get("ships") if is_instance_valid(effects) else null
	var ship = ships.get(unit_id) if ships is Dictionary else null
	if not _can_follow_corona_ship(ship):
		ship = null
	var use_surface := ship != null and ship.get("hull") != null and not (ship.hull.sp as PackedVector3Array).is_empty()
	var xf: Transform3D = ship.xf() if use_surface else Transform3D(Basis.IDENTITY, pos)
	var reach := clampf(float(ship.hull.L) * 0.18, 1.6, 5.2) if use_surface else 2.8
	var shielded := false
	if ship != null:
		var frac := float(ship.get("_shield_fraction"))
		shielded = frac > 0.0 or (bool(ship.get("shielded")) and frac < 0.0)
	for j in 3:
		if _corona_arcs.size() >= STORM_CORONA_POOL:
			_corona_arcs.pop_front()
		var arc := {"start": clock, "seed": rng.randf(), "half_w": rng.randf_range(0.22, 0.36), "ship": ship if use_surface else null, "soft": soft}
		if use_surface:
			var sp_arr: PackedVector3Array = ship.hull.sp
			var sn_arr: PackedVector3Array = ship.hull.sn
			var i0 := rng.randi() % sp_arr.size()
			var lp0: Vector3 = sp_arr[i0]
			var ln0: Vector3 = sn_arr[i0].normalized() if i0 < sn_arr.size() and sn_arr[i0].length() > 0.001 else Vector3.UP
			var best_i := (i0 + 1) % sp_arr.size()
			var best_err := INF
			for _t in mini(24, sp_arr.size()):
				var cand := rng.randi() % sp_arr.size()
				var d := lp0.distance_to(sp_arr[cand])
				if d >= 0.6 and d <= reach * 1.4:
					var err := absf(d - reach * 0.75)
					if err < best_err:
						best_err = err
						best_i = cand
			var lp1: Vector3 = sp_arr[best_i]
			var ln1: Vector3 = sn_arr[best_i].normalized() if best_i < sn_arr.size() and sn_arr[best_i].length() > 0.001 else ln0
			if shielded and ship.has_method("shield_point"):
				var w0: Vector3 = xf * lp0
				var n0: Vector3 = (xf.basis * ln0).normalized()
				var w1: Vector3 = xf * lp1
				var n1: Vector3 = (xf.basis * ln1).normalized()
				var sh0: Dictionary = ship.shield_point(w0 + n0 * 12.0)
				var sh1: Dictionary = ship.shield_point(w1 + n1 * 12.0)
				var inv := xf.affine_inverse()
				if sh0.has("p"):
					lp0 = inv * (sh0["p"] as Vector3)
				if sh1.has("p"):
					lp1 = inv * (sh1["p"] as Vector3)
			arc["lp0"] = lp0
			arc["lp1"] = lp1
			arc["ln"] = (ln0 + ln1).normalized() if (ln0 + ln1).length() > 0.001 else Vector3.UP
			arc["w0"] = xf * lp0
			arc["w1"] = xf * lp1
			arc["wn"] = (xf.basis * (arc["ln"] as Vector3)).normalized()
		else:
			var ang := float(j) * TAU / 3.0 + rng.randf_range(-0.3, 0.3)
			var r0 := Vector3(cos(ang) * reach * 0.65, rng.randf_range(0.3, 1.4), sin(ang) * reach * 0.65)
			var r1 := Vector3(cos(ang + 1.1) * reach * 0.65, rng.randf_range(0.5, 1.8), sin(ang + 1.1) * reach * 0.65)
			arc["w0"] = pos + r0
			arc["w1"] = pos + r1
			arc["wn"] = Vector3.UP
		_corona_arcs.append(arc)


func _update_storm_corona(reduced: bool) -> void:
	if _corona_arcs.is_empty() or not is_instance_valid(_corona_mmi):
		return
	_corona_mat.set_shader_parameter("gas_time", clock)
	_corona_mat.set_shader_parameter("calm", 1.0 if reduced else 0.0)
	var alive: Array = []
	for arc in _corona_arcs:
		var age := clock - float(arc["start"])
		if age >= 0.0 and age < STORM_CORONA_LIFE:
			alive.append(arc)
	_corona_arcs = alive
	if _corona_arcs.is_empty():
		_corona_mm.visible_instance_count = 0
		_corona_mmi.visible = false
		return
	var count := mini(_corona_arcs.size(), STORM_CORONA_POOL)
	for i in count:
		var arc: Dictionary = _corona_arcs[i]
		var arc_soft := reduced or bool(arc.get("soft", false))
		var intensity := 0.22 if arc_soft else 1.0
		var w0: Vector3 = arc["w0"]
		var w1: Vector3 = arc["w1"]
		var wn: Vector3 = arc["wn"]
		var ship = arc["ship"]
		if _can_follow_corona_ship(ship):
			var xf: Transform3D = ship.xf()
			w0 = xf * (arc["lp0"] as Vector3)
			w1 = xf * (arc["lp1"] as Vector3)
			wn = (xf.basis * (arc["ln"] as Vector3)).normalized()
		else:
			arc["ship"] = null
		var offset := wn * 0.14
		var p0 := w0 + offset
		var p1 := w1 + offset
		var mid := (p0 + p1) * 0.5
		var chord := (p1 - p0) * 0.5
		var lift := wn * clampf(chord.length() * 0.24, 0.22, 0.85)
		var side_v := chord.cross(wn)
		side_v = side_v.normalized() * clampf(chord.length() * 0.16, 0.14, 0.55) if side_v.length() > 0.001 else Vector3(0.2, 0.0, 0.0)
		var age_n := clampf((clock - float(arc["start"])) / STORM_CORONA_LIFE, 0.0, 1.0)
		arc["intensity"] = intensity
		_corona_mm.set_instance_transform(i, Transform3D(Basis(chord, lift, side_v), mid))
		_corona_mm.set_instance_custom_data(i, Color(age_n, intensity, float(arc["seed"]), float(arc["half_w"])))
	_corona_mm.visible_instance_count = count
	_corona_mmi.visible = true


func _queue_storm_tick(pos: Vector3, unit_id: String, footprint: PackedVector3Array) -> void:
	if not visible:
		return
	for patch in _storm_patches:
		for cell in footprint:
			if patch.points.has(cell):
				patch.pending.append({"pos": pos, "unit_id": unit_id})
				return


func _present_storm_ticks(reduced: bool) -> void:
	for patch in _storm_patches:
		var pending: Array = patch.pending
		var flares: Array = patch.flares
		if pending.is_empty() and flares.is_empty():
			continue
		while not flares.is_empty() and clock - float(flares.front().start) >= STORM_TICK_LIFE:
			flares.pop_front()
		var effects = _tick_presenter.get("gfx") if is_instance_valid(_tick_presenter) else null
		# An unusually large batch waits for free shader slots. Book each cue
		# when it starts so the counter sees weapon and lightning overlap.
		while not pending.is_empty() and flares.size() < ION.TICK_FLARE_SLOTS:
			var tick: Dictionary = pending.pop_front()
			var pos: Vector3 = tick.pos
			var soft: bool = is_instance_valid(effects) and not effects.flash_at(pos, effects.now, 36.0, 0.0, STORM_TICK_LIFE)
			flares.append({"pos": pos, "start": clock, "soft": soft})
			_spawn_storm_corona(pos, tick.unit_id, soft)
		var values := PackedVector4Array()
		if not flares.is_empty():
			values.resize(ION.TICK_FLARE_SLOTS)
			for i in flares.size():
				var flare: Dictionary = flares[i]
				var soft: bool = reduced or flare.soft
				var envelope := 0.9 if soft else 0.52
				var age := (clock - float(flare.start)) / STORM_TICK_LIFE
				var pos: Vector3 = flare.pos
				values[i] = Vector4(pos.x, pos.y, pos.z, _flash(age * envelope, soft))
		_set_storm_tick_uniforms(patch.mat, values, flares.size())
		if patch.has("fog_mat"):
			_set_storm_tick_uniforms(patch.fog_mat, values, flares.size())


func _set_storm_tick_uniforms(mat: ShaderMaterial, values: PackedVector4Array, count: int) -> void:
	if count > 0:
		mat.set_shader_parameter("tick_flares", values)
	mat.set_shader_parameter("tick_flare_count", count)


func set_combat_lights(lights: Array) -> void:
	_external_combat_lights = lights.duplicate(true)


func _find_effects():
	if _effects_looked_up:
		if is_instance_valid(_cached_effects):
			return _cached_effects
		_cached_effects = null
		_effects_looked_up = false
	if is_instance_valid(_tick_presenter):
		var g = _tick_presenter.get("gfx")
		if is_instance_valid(g):
			_cached_effects = g
			_effects_looked_up = true
			return g
	if W != null:
		var wf = W.get("_fx")
		if is_instance_valid(wf):
			_cached_effects = wf
			_effects_looked_up = true
			return wf
		var parent: Node = W.get_parent()
		if parent != null:
			for sib in parent.get_children():
				if sib != W and sib.get("_lpool") is Array:
					_cached_effects = sib
					_effects_looked_up = true
					return sib
	_effects_looked_up = true
	return null


func _present_combat_lights(effects, reduced: bool) -> void:
	if _gas_patches.is_empty():
		return
	var scale_k := 0.38 if reduced else 0.78
	var active_n := 0
	if is_instance_valid(effects):
		var pool = effects.get("_lpool")
		if pool is Array:
			for l in pool:
				if l is OmniLight3D and l.visible and l.light_energy > 0.03:
					var intensity := clampf(l.light_energy / 8.0, 0.0, 1.0) * scale_k
					if intensity > 0.005:
						if active_n >= _cl_pos.size():
							_cl_pos.append(Vector3.ZERO)
							_cl_col.append(Color.WHITE)
							_cl_int.append(0.0)
							_cl_rad.append(18.0)
						_cl_pos[active_n] = l.global_position if l.is_inside_tree() else l.position
						_cl_col[active_n] = l.light_color
						_cl_int[active_n] = intensity
						_cl_rad[active_n] = clampf(l.omni_range * 0.78, 18.0, 54.0)
						active_n += 1
	for ext in _external_combat_lights:
		if ext is Dictionary:
			var intensity := clampf(float(ext.get("energy", 6.0)) / 8.0, 0.0, 1.0) * scale_k
			if intensity > 0.005:
				if active_n >= _cl_pos.size():
					_cl_pos.append(Vector3.ZERO)
					_cl_col.append(Color.WHITE)
					_cl_int.append(0.0)
					_cl_rad.append(18.0)
				_cl_pos[active_n] = ext.get("pos", Vector3.ZERO)
				_cl_col[active_n] = ext.get("col", Color.WHITE)
				_cl_int[active_n] = intensity
				_cl_rad[active_n] = clampf(float(ext.get("range", 36.0)) * 0.78, 18.0, 54.0)
				active_n += 1
	if active_n == 0:
		if not _any_combat_lit:
			return
		for patch in _gas_patches:
			if int(patch.lit_count) != 0:
				patch.lit_count = 0
				patch.last_hash = 0
				(patch.mat as ShaderMaterial).set_shader_parameter("combat_light_count", 0)
				if patch.fog_mat != null:
					(patch.fog_mat as ShaderMaterial).set_shader_parameter("combat_light_count", 0)
		_any_combat_lit = false
		return
	var any_lit := false
	for patch in _gas_patches:
		var lo: Vector3 = patch.lo
		var hi: Vector3 = patch.hi
		var pos_arr: PackedVector4Array = patch.pos_arr
		var col_arr: PackedVector4Array = patch.col_arr
		var count := 0
		var min_slot := 0
		var min_int := INF
		for idx in active_n:
			var pos := _cl_pos[idx]
			var rad := _cl_rad[idx]
			var reach := rad * 2.2
			var cx := clampf(pos.x, lo.x, hi.x)
			var cy := clampf(pos.y, lo.y, hi.y)
			var cz := clampf(pos.z, lo.z, hi.z)
			var dx := pos.x - cx
			var dy := pos.y - cy
			var dz := pos.z - cz
			if dx * dx + dy * dy + dz * dz > reach * reach:
				continue
			var intensity := _cl_int[idx]
			var slot := count
			if count < COMBAT_LIGHT_SLOTS:
				count += 1
			elif intensity > min_int:
				slot = min_slot
			else:
				continue
			var c := _cl_col[idx].srgb_to_linear()
			pos_arr[slot] = Vector4(pos.x, pos.y, pos.z, 1.0 / maxf(rad * rad, 1.0))
			col_arr[slot] = Vector4(c.r, c.g, c.b, intensity)
			if count == COMBAT_LIGHT_SLOTS:
				min_int = INF
				for s in COMBAT_LIGHT_SLOTS:
					if col_arr[s].w < min_int:
						min_int = col_arr[s].w
						min_slot = s
		if count == 0:
			if int(patch.lit_count) != 0:
				patch.lit_count = 0
				patch.last_hash = 0
				(patch.mat as ShaderMaterial).set_shader_parameter("combat_light_count", 0)
				if patch.fog_mat != null:
					(patch.fog_mat as ShaderMaterial).set_shader_parameter("combat_light_count", 0)
			continue
		any_lit = true
		var sig := count
		for s in count:
			var pv := pos_arr[s]
			var cv := col_arr[s]
			sig = sig * 31 + int(roundf(pv.x * 4.0)) + int(roundf(pv.y * 4.0)) * 7 + int(roundf(pv.z * 4.0)) * 13 \
				+ int(roundf(pv.w * 10000.0)) * 41 + int(roundf(cv.w * 200.0)) * 29 + int(roundf(cv.x * 50.0)) * 53 \
				+ int(roundf(cv.y * 50.0)) * 71 + int(roundf(cv.z * 50.0)) * 97
		if count == int(patch.lit_count) and sig == int(patch.last_hash):
			continue
		patch.lit_count = count
		patch.last_hash = sig
		_set_combat_light_uniforms(patch.mat, pos_arr, col_arr, count)
		if patch.fog_mat != null:
			_set_combat_light_uniforms(patch.fog_mat, pos_arr, col_arr, count)
	_any_combat_lit = any_lit


func _set_combat_light_uniforms(mat: ShaderMaterial, pos_arr: PackedVector4Array, col_arr: PackedVector4Array, count: int) -> void:
	if count > 0:
		mat.set_shader_parameter("combat_pos", pos_arr)
		mat.set_shader_parameter("combat_col", col_arr)
	mat.set_shader_parameter("combat_light_count", count)


func _process(dt: float) -> void:
	if not visible:
		return
	clock += dt
	for spin in _hull_spin:
		(spin[0] as Node3D).rotate(spin[1], float(spin[2]) * dt)
	for g in gas_mats:
		(g[0] as ShaderMaterial).set_shader_parameter("gas_time", clock)
	for m in fog_mats:
		m.set_shader_parameter("gas_time", clock)
	if _wake != null and not _wake_mats.is_empty():
		var views = W.get_parent().get("views") if W.get_parent() != null else null
		_wake.update(dt, (views as Dictionary).values() if views is Dictionary else [])
		_wake.apply(_wake_mats)
	var effects = _find_effects()
	var reduced := (is_instance_valid(_tick_presenter) and bool(_tick_presenter.get("reduce_flashing"))) \
		or (is_instance_valid(effects) and bool(effects.get("reduce_flashing")))
	var calm_f := 1.0 if reduced else 0.0
	for fm in _filament_mats:
		fm.set_shader_parameter("gas_time", clock)
		fm.set_shader_parameter("calm", calm_f)
	for mm_mat in _mote_mats:
		mm_mat.set_shader_parameter("gas_time", clock)
		mm_mat.set_shader_parameter("calm", calm_f)
	_present_storm_ticks(reduced)
	_update_storm_corona(reduced)
	_present_combat_lights(effects, reduced)
	var now := _bolt_now()
	var fs: Array = []
	if bolt_style == "filament":
		for fp in _filament_patches:
			if now >= float(fp.next):
				_start_filament_cascade(fp)
			var mm: MultiMesh = fp.mm
			var slots: Array = fp.slots
			var peak_v := 0.0
			var peak_pos: Vector3 = fp.center + Vector3(0.0, 5.0, 0.0)
			for idx in slots.size():
				var slot: Dictionary = slots[idx]
				var age := now - float(slot.start)
				var dur := float(slot.dur)
				var soft := bool(slot.soft) or reduced
				var surge_v := _filament_envelope(age, dur, soft)
				var amp := maxf(float(slot.base_amp), surge_v)
				if amp <= 0.0 and float(slot.amp) <= 0.0:
					continue   # issue 4137: dark between strikes, and nothing to upload
				slot.amp = amp
				slot.travel = clampf(age / maxf(dur, 0.001), 0.0, 1.0)
				mm.set_instance_custom_data(idx, Color(amp, slot.travel, float(slot.seed), float(slot.half_w)))
				if surge_v > 0.001:
					var sp: Vector3 = slot.pos
					var flare := surge_v * (1.0 if soft else 1.12)
					fs.append(Vector4(sp.x, sp.y, sp.z, flare))
					if surge_v > peak_v:
						peak_v = surge_v
						peak_pos = sp
			for l in fp.lights:
				var ol := l as OmniLight3D
				ol.position = peak_pos
				var charge := smoothstep(0.22, 0.75, peak_v)
				ol.omni_range = lerpf(42.0, 48.0, charge)
				ol.light_energy = peak_v * lerpf(1.15, 1.85, charge)
	else:
		for burst in _storm_bursts:
			if now >= float(burst.next): _start_storm_burst(burst)
		var baked := bolt_style == "baked"
		for b in bolts:
			var age := now - float(b["start"])
			var soft := bool(b.get("soft", false)) or reduced
			# The light on the gas and ships keeps the old envelope; the baked strike draws the bolt itself.
			var v := _flash(age, soft)
			var mi := b["mi"] as MeshInstance3D
			if baked:
				var fg := bolt_frame(age, soft, int(b["variant"]))
				b["frame"] = fg.x
				b["gain"] = fg.y
				if _instance_shader_ready(mi):
					mi.set_instance_shader_parameter("frame", fg.x)
					mi.set_instance_shader_parameter("gain", fg.y)
					mi.set_instance_shader_parameter("mirror", float(int(b["strikes"]) % 2))
			elif _instance_shader_ready(mi):
				mi.set_instance_shader_parameter("flash", v)
				mi.set_instance_shader_parameter("branch_flash", _flash(age * 1.6, soft))
			if b["light"] != null:
				(b["light"] as OmniLight3D).light_energy = v * 1.2
			if v > 0.0:
				var p: Vector3 = b["pos"]
				fs.append(Vector4(p.x, p.y, p.z, v))
	if not storm_mats.is_empty():
		_set_flashes(fs)


# ---------------------------------------------------------------- debris: dense rock and wreck clusters

static var _piece_radii := {}   # not GPU: piece radii (numbers)
# Issue 4107: sub-2m decorative scraps skip directional shadow cascades while >= 2.0m
# mid/hero and hulk-flank scrap pieces keep shadows (matching world_rocks.gd's 2.0m threshold).
const SCRAP_SHADOW_MIN_SIZE := 2.0

static func scrap_world_size(mesh: Mesh, scale_v: Vector3) -> float:
	if mesh == null:
		return 0.0
	var abs_scale := scale_v.abs()
	var box_s := mesh.get_aabb().size
	var extent := maxf(box_s.x * abs_scale.x, maxf(box_s.y * abs_scale.y, box_s.z * abs_scale.z))
	if extent <= 0.0:
		extent = 2.0 * _piece_radius(mesh) * maxf(abs_scale.x, maxf(abs_scale.y, abs_scale.z))
	return extent

static func scrap_casts_shadow(mesh: Mesh, scale_v: Vector3) -> bool:
	return scrap_world_size(mesh, scale_v) >= SCRAP_SHADOW_MIN_SIZE

static func _piece_radius(mesh: Mesh) -> float:
	var id := mesh.get_instance_id()
	if not _piece_radii.has(id):
		var radius := 0.0
		for surface in mesh.get_surface_count():
			for vertex in mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				radius = maxf(radius, (vertex as Vector3).length())
		_piece_radii[id] = radius
	return float(_piece_radii[id])


# Reserve every hex centre, including the six neighbours. A ship entering a debris hex
# gets the same four-unit gap as a ship already there, without moving any scenery.
static func _clear_of_hexes(offset: Vector3, radius: float) -> bool:
	var point := Vector2(offset.x, offset.z)
	if point.length() < 4.0 + radius: return false
	for k in 6:
		var neighbour := Vector2(cos(k * TAU / 6.0), sin(k * TAU / 6.0)) * 17.320508
		if point.distance_to(neighbour) < 4.0 + radius: return false
	return true


func _clump_pose(p: Vector3, clump: Vector3, radius: float, raised: bool) -> Vector3:
	var offset := Vector3.ZERO
	for attempt in 64:
		var angle := atan2(clump.z, clump.x) + rng.randf_range(-0.20, 0.20)
		var reach := clampf(clump.length() + rng.randf_range(-1.0, 1.0), 4.15 + radius, maxf(8.6, 4.15 + radius))
		offset = Vector3(cos(angle) * reach, 0.0, sin(angle) * reach)
		if _clear_of_hexes(offset, radius): break
	assert(_clear_of_hexes(offset, radius), "Debris could not preserve the ship clear zone")
	# A sphere bounds the complete tumble. Only one anchor per patch can rise above the midline.
	offset.y = -radius * 0.3 if raised else -radius - rng.randf_range(0.25, 1.4)
	return p + offset


func _debris(ps: Array) -> void:
	# world.gd also built the old scatter through add_debris_rocks. Its own material
	# flag lets the two looks share meshes without leaving hidden rocks in the ship gaps.
	for child in W.get_children():
		if child is MultiMeshInstance3D and child.material_override is ShaderMaterial:
			var old: ShaderMaterial = child.material_override
			if old.get_shader_parameter("legacy_debris") == true and old not in _legacy_debris_mats:
				_legacy_debris_mats.append(old)
	_sync_legacy_debris()
	var low: bool = W.quality == "low"
	var active_factions := resolve_debris_factions(W, int(W.setting.get("seed", 7)))
	var by_faction := {}
	var faction_ready := true
	for fac in active_factions:
		var entries := faction_wreck_entries([fac])
		if entries.is_empty():
			faction_ready = false
			break
		by_faction[fac] = entries
	var wreck_base := ShaderMaterial.new()
	wreck_base.shader = SHADER_CACHE.for_code(WRECK_SHADER.replace("%NOISE%", WS.NOISE))
	wreck_base.set_shader_parameter("tumble_k", TUMBLE_K if tumble_mode == "cap" else 1000.0)
	var shard_meshes: Array = []
	if not faction_ready:
		shard_meshes = _shard_meshes()
		wreck_base.set_shader_parameter("detail_k", 0.0 if low else 1.0)
	var shards := {}     # "fac|piece" (issue 1362) or mesh index (fallback) -> [{xf, cd}]
	var key_meta := {}   # key -> {mesh, faction, name, authored}
	var slots: Array = []
	var dust: Array = []
	var raised := {}
	for patch in _patches(ps): raised[patch[0]] = true
	var hex_idx := 0
	for p in ps:
		var clumps: Array[Vector3] = []
		var phase := rng.randf() * TAU
		var count := rng.randi_range(2, 3)
		for j in count:
			var angle := phase + j * TAU / count + rng.randf_range(-0.15, 0.15)
			clumps.append(Vector3(cos(angle), 0, sin(angle)) * rng.randf_range(6.5, 7.8))
		var orbiting := false
		if W._well != Vector3.INF:
			var dr := roundi(((p as Vector3).z - W._well.z) / 15.0)
			var dq := roundi(((p as Vector3).x - W._well.x) / 17.320508 - dr * 0.5)
			var ring := (absi(dq) + absi(dr) + absi(dq + dr)) / 2
			orbiting = ring >= 3 and ring <= 4
		var tangent := Vector3.ZERO
		if orbiting:
			var radial: Vector3 = (p as Vector3) - W._well
			tangent = Vector3(-radial.z, 0, radial.x).normalized()
		# step 1 (issue 1362 + 2459): loose small torn scraps matched to the participating factions in this fight
		for i in (rng.randi_range(5, 7) if low else rng.randi_range(9, 13)):
			var key := ""
			var piece_mesh: Mesh = null
			var piece_phase := 0.0
			var fac := ""
			var pname := ""
			var mk := -1
			if faction_ready:
				fac = active_factions[(i + hex_idx) % active_factions.size()]
				var fac_entries: Array = by_faction[fac]
				var entry: Dictionary = fac_entries[rng.randi() % fac_entries.size()]
				pname = String(entry["name"])
				key = "%s|%s" % [fac, pname]
				piece_mesh = _faction_tumble_mesh(fac, pname, entry["mesh"] as Mesh, wreck_base)
				piece_phase = 0.0 if orbiting else float(FACTION_SCRAP_PIECES.find(pname)) / float(FACTION_SCRAP_PIECES.size())
			else:
				mk = rng.randi() % shard_meshes.size()
				key = str(mk)
				piece_mesh = shard_meshes[mk]
				piece_phase = 0.0 if orbiting else float(mk) / 6.0
			var sc := WRECK_BIT_MIN + (WRECK_BIT_MAX - WRECK_BIT_MIN) * pow(rng.randf(), 2.0)
			var basis: Basis = W._rand_basis(rng)
			if orbiting: basis = Basis.from_euler(Vector3(rng.randf_range(-0.2, 0.2), atan2(-tangent.z, tangent.x), rng.randf_range(-0.2, 0.2)))
			var b := basis.scaled(Vector3.ONE * sc)
			var radius := _piece_radius(piece_mesh) * sc
			var xf := Transform3D(b, _clump_pose(p, clumps[i % count], radius, false))
			var spin := wreck_tumble(sc, xf.origin)
			var axis := (basis.inverse() * Vector3.UP if orbiting else basis.x).normalized() * spin
			var world_size := scrap_world_size(piece_mesh, Vector3.ONE * sc)
			var cast_shadow := world_size >= SCRAP_SHADOW_MIN_SIZE
			var bkey := "%s|%d" % [key, 1 if cast_shadow else 0]
			if not key_meta.has(bkey):
				if faction_ready:
					key_meta[bkey] = {"mesh": piece_mesh, "faction": fac, "name": pname, "authored": true, "shadow": cast_shadow}
				else:
					key_meta[bkey] = {"mesh": piece_mesh, "faction": "", "name": WRECK_NAMES[mk], "authored": false, "mk": mk, "shadow": cast_shadow}
			if not shards.has(bkey):
				shards[bkey] = []
			shards[bkey].append({"xf": xf, "cd": Color(axis.x, axis.y, axis.z, piece_phase), "size": world_size})
		# step 2: mid-size and hero faction hull/part-kit scraps carrying the patch silhouette at c100 and c170
		var last_slot := {}
		for i in rng.randi_range(3, 5) + (1 if rng.randf() < 0.55 else 0):
			var key := ""
			var piece_mesh: Mesh = null
			var piece_phase := 0.0
			var fac := ""
			var pname := ""
			var mk := -1
			if faction_ready:
				fac = active_factions[(i + hex_idx) % active_factions.size()]
				var fac_entries: Array = by_faction[fac]
				var entry: Dictionary = fac_entries[rng.randi() % fac_entries.size()]
				pname = String(entry["name"])
				key = "%s|%s" % [fac, pname]
				piece_mesh = _faction_tumble_mesh(fac, pname, entry["mesh"] as Mesh, wreck_base)
				piece_phase = 0.0 if orbiting else float(FACTION_SCRAP_PIECES.find(pname)) / float(FACTION_SCRAP_PIECES.size())
			else:
				mk = rng.randi() % shard_meshes.size()
				key = str(mk)
				piece_mesh = shard_meshes[mk]
				piece_phase = 0.0 if orbiting else float(mk) / 6.0
			var sc := rng.randf_range(1.3, 2.6) if i > 0 else rng.randf_range(2.6, 3.8)
			if i == 0:
				var size_v: Vector3 = piece_mesh.get_aabb().size
				sc = maxf(sc, 4.0 / maxf(size_v.x, maxf(size_v.y, size_v.z)))
			var base_rot := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
			if orbiting:
				base_rot = Basis.from_euler(Vector3(rng.randf_range(-0.25, 0.25), atan2(-tangent.z, tangent.x), rng.randf_range(-0.25, 0.25)))
			var b := base_rot.scaled(Vector3.ONE * sc)
			var radius := _piece_radius(piece_mesh) * sc
			var xf := Transform3D(b, _clump_pose(p, clumps[i % count], radius, i == 0 and raised.has(p)))
			# Derive the animation from the pose, without changing the seeded layout.
			var spin := wreck_tumble(sc, xf.origin)
			var axis := (base_rot.orthonormalized().inverse() * Vector3.UP if orbiting else base_rot.x).normalized() * spin
			var cd := Color(axis.x, axis.y, axis.z, piece_phase)
			var world_size := scrap_world_size(piece_mesh, Vector3.ONE * sc)
			var cast_shadow := world_size >= SCRAP_SHADOW_MIN_SIZE
			var bkey := "%s|%d" % [key, 1 if cast_shadow else 0]
			if not key_meta.has(bkey):
				if faction_ready:
					key_meta[bkey] = {"mesh": piece_mesh, "faction": fac, "name": pname, "authored": true, "shadow": cast_shadow}
				else:
					key_meta[bkey] = {"mesh": piece_mesh, "faction": "", "name": WRECK_NAMES[mk], "authored": false, "mk": mk, "shadow": cast_shadow}
			if not shards.has(bkey):
				shards[bkey] = []
			last_slot = {"key": bkey, "index": shards[bkey].size(), "xf": xf, "scale": sc, "axis": axis, "rate": spin, "orbiting": orbiting, "cd": cd}
			shards[bkey].append({"xf": xf, "cd": cd, "size": world_size})
		slots.append(last_slot)
		for j in (16 if low else 48):
			var clump: Vector3 = clumps[j % count]
			var at: Vector3 = p + clump + Vector3(rng.randf_range(-1.5, 1.5), rng.randf_range(-4.0, 1.0), rng.randf_range(-1.5, 1.5))
			dust.append({"at": at, "size": rng.randf_range(0.15, 0.42), "alpha": rng.randf_range(0.06, 0.10), "hex": p})
		# The same sparse tan haze on both tiers. Particle count is reduced before presence.
		for clump in clumps:
			dust.append({"at": p + clump + Vector3(0, -2.5, 0), "size": 4.5, "alpha": 0.06, "hex": p})
		hex_idx += 1
	var n := 0
	var instances := {}
	for key in shards:
		var km: Dictionary = key_meta[key]
		var cast_shadow: bool = bool(km.get("shadow", false))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = km["mesh"] as Mesh
		var xs: Array = shards[key]
		mm.instance_count = xs.size()
		var min_size := INF
		var max_size := 0.0
		for i in xs.size():
			mm.set_instance_transform(i, xs[i].xf)
			mm.set_instance_custom_data(i, xs[i].cd)
			var sz := float(xs[i].get("size", 0.0))
			min_size = minf(min_size, sz)
			max_size = maxf(max_size, sz)
		var mmi := MultiMeshInstance3D.new()
		if bool(km["authored"]):
			var fac := String(km["faction"])
			var pname := String(km["name"])
			mmi.name = "WreckScrap_%s_%s%s" % [fac, pname, "" if cast_shadow else "_small"]
			mmi.set_meta("wreck_piece", "%s/%s" % [fac, pname])
			mmi.set_meta("wreck_faction", fac)
			mmi.multimesh = mm
			mmi.material_override = null   # per-surface GPU PBR tumble materials live on mm.mesh
		else:
			var mk := int(km["mk"])
			mmi.name = "WreckKit_%s_%d" % [WRECK_NAMES[mk], 1 if cast_shadow else 0]
			mmi.set_meta("wreck_piece", WRECK_NAMES[mk])
			mmi.multimesh = mm
			mmi.material_override = wreck_base
		# Issue 4107: sub-2m decorative scraps skip 4-cascade shadows; >= 2.0m mid/hero scraps keep full shadows.
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.set_meta("wreck_min_size", min_size if min_size < INF else 0.0)
		mmi.set_meta("wreck_max_size", max_size)
		mmi.extra_cull_margin = 8.0     # tumbling piece clearance
		add_child(mmi)
		instances[key] = mmi
		n += xs.size()
	for slot in slots:
		slot["mmi"] = instances[slot.key]
		_wreck_slots.append(slot)
	if not dust.is_empty():
		var mm := _quad_mm(dust.size())
		for i in dust.size():
			var particle: Dictionary = dust[i]
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, particle.at))
			mm.set_instance_custom_data(i, Color(particle.size, particle.alpha, particle.hex.x, particle.hex.z))
		var mi := MultiMeshInstance3D.new()
		mi.name = "DebrisDust"
		mi.multimesh = mm
		var m := ShaderMaterial.new()
		m.shader = SHADER_CACHE.for_code(DUST_SHADER)
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 10.0
		add_child(mi)
	W.notes.append("living debris: %d wreck pieces on %d hexes (factions: %s)" % [n, ps.size(), ",".join(active_factions)])
	W.notes.append("debris: 2 to 3 sub-clumps, four-unit ship gaps, tan dust %d, faction part-kit scraps (%s)" % [dust.size(), "authored" if faction_ready else "fallback"])
	W.notes.append("legacy debris: %d materials hidden in living/cine and restored in today/holo" % _legacy_debris_mats.size())


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		_sync_legacy_debris()


func _sync_legacy_debris() -> void:
	for mat in _legacy_debris_mats:
		mat.set_shader_parameter("living_terrain", is_visible_in_tree())


# Issue 4137 (Ryan's playtest #004): a drifting kit scrap is dead, cold metal. Whatever its faction's paint, it stays matte,
# barely metallic and dark (linear albedo), so a small piece never flares white under the battle's strong key light.
const SCRAP_METALLIC_MAX := 0.25
const SCRAP_ROUGHNESS_MIN := 0.80
const SCRAP_SPECULAR := 0.20
const SCRAP_ALBEDO_MAX := 0.10
const SCRAP_ALBEDO_KNEE := 0.35   # how fast pale paint is pulled down: plates and grime stay apart under the ceiling
# Issue 4438: the paint is ashed to the wrecks' saturation cap first, then brought down until no channel is over the paint's own.
const SCRAP_COLD := DEAD.ASH + """
vec3 cold_albedo(vec3 paint) {
	vec3 grey = dead_ash(paint);
	vec3 room = paint / max(grey, vec3(0.000001));
	grey *= min(1.0, min(room.r, min(room.g, room.b)));
	float peak = max(max(grey.r, max(grey.g, grey.b)), 0.0001);
	return grey * min(1.0, %s * pow(min(peak, 1.0), %s) / peak);
}
""" % [SCRAP_ALBEDO_MAX, SCRAP_ALBEDO_KNEE]
const SCRAP_FINISH := """
	ALBEDO = cold_albedo(ALBEDO);
	METALLIC = min(METALLIC, %s);
	ROUGHNESS = max(ROUGHNESS, %s);
	SPECULAR = %s;
""" % [SCRAP_METALLIC_MAX, SCRAP_ROUGHNESS_MIN, SCRAP_SPECULAR]


# cold_albedo on the CPU, for the checks (the shader runs on the GPU only).
static func cold_scrap_albedo(paint: Vector3) -> Vector3:
	var grey: Vector3 = DEAD.ash(paint)
	var room := paint / grey.max(Vector3.ONE * 0.000001)
	grey *= minf(1.0, room[room.min_axis_index()])
	var peak := maxf(grey[grey.max_axis_index()], 0.0001)
	return grey * minf(1.0, SCRAP_ALBEDO_MAX * pow(minf(peak, 1.0), SCRAP_ALBEDO_KNEE) / peak)


# Six Blender ship-kit pieces and Issue #1362 multi-material PBR faction scraps.
# GPU vertex tumble rotates VERTEX/NORMAL/TANGENT/BINORMAL continuously from t=0 with zero per-frame CPU updates.
const WRECK_SHADER := """
shader_type spatial;
render_mode cull_disabled;
""" + "%NOISE%" + SCRAP_COLD + """
uniform bool use_faction_paint = false;
uniform float fallback_metallic = 0.6;
uniform vec4 faction_paint : source_color = vec4(1.0);
uniform float tumble_k = 0.10;   // TUMBLE_K, the #230 figure of record; the periods capture variant lifts it
uniform float tumble_clock = -1.0;   // < 0 uses live TIME on GPU; >= 0 allows deterministic test queries
uniform bool use_pbr_maps = false;
uniform sampler2D pbr_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D pbr_orm : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D pbr_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec4 pbr_albedo_col : source_color = vec4(1.0);
uniform float pbr_roughness = 1.0;
uniform float pbr_metallic = 0.0;
uniform float pbr_normal_scale = 1.0;
uniform bool pbr_has_albedo = false;
uniform bool pbr_has_orm = false;
uniform bool pbr_has_normal = false;
uniform bool pbr_use_vcol = true;
uniform float detail_k = 1.0;
varying vec3 lp;

void vertex() {
	// a slow tumble, each piece its own axis and speed, about the piece's own middle (phase applied at t = 0)
	float h = INSTANCE_CUSTOM.w;
	float rate = length(INSTANCE_CUSTOM.xyz);
	vec3 ax = INSTANCE_CUSTOM.xyz / max(rate, 0.000001);
	float scale_v = length(MODEL_MATRIX[0].xyz);
	float an = (tumble_clock >= 0.0 ? tumble_clock * min(rate, tumble_k / max(1.0, scale_v)) : TIME * min(rate, tumble_k / max(1.0, scale_v))) + h * 6.2831;
	float c = cos(an);
	float s = sin(an);
	mat3 R = mat3(vec3(c + ax.x * ax.x * (1.0 - c), ax.y * ax.x * (1.0 - c) + ax.z * s, ax.z * ax.x * (1.0 - c) - ax.y * s),
		vec3(ax.x * ax.y * (1.0 - c) - ax.z * s, c + ax.y * ax.y * (1.0 - c), ax.z * ax.y * (1.0 - c) + ax.x * s),
		vec3(ax.x * ax.z * (1.0 - c) + ax.y * s, ax.y * ax.z * (1.0 - c) - ax.x * s, c + ax.z * ax.z * (1.0 - c)));
	lp = VERTEX;
	VERTEX = R * VERTEX;
	NORMAL = R * NORMAL;
	TANGENT = R * TANGENT;
	BINORMAL = R * BINORMAL;
}
void fragment() {
	if (!FRONT_FACING) { NORMAL = -NORMAL; }
	if (use_pbr_maps) {
		vec3 base = pbr_albedo_col.rgb;
		if (pbr_has_albedo) {
			base *= texture(pbr_albedo, UV).rgb;
		}
		if (pbr_use_vcol) {
			base *= COLOR.rgb;
		}
		ALBEDO = base;
		if (pbr_has_orm) {
			vec3 orm = texture(pbr_orm, UV).rgb;
			AO = orm.r;
			ROUGHNESS = clamp(orm.g * pbr_roughness, 0.04, 1.0);
			METALLIC = clamp(orm.b * pbr_metallic, 0.0, 1.0);
		} else {
			AO = 1.0;
			ROUGHNESS = clamp(pbr_roughness, 0.04, 1.0);
			METALLIC = clamp(pbr_metallic, 0.0, 1.0);
		}
		if (pbr_has_normal) {
			NORMAL_MAP = texture(pbr_normal, UV).rgb;
			NORMAL_MAP_DEPTH = pbr_normal_scale;
		}
	} else {
		float g = wfbm3(lp * 2.3);
		float dirt = wfbm3(lp * 19.0 + 7.1);
		float pits = detail_k > 0.5 ? wfbm3(lp * 83.0) : 0.5;
		// panel seams on the plates, and grime and wear
		vec3 q = abs(fract(lp * vec3(1.6, 1.25, 1.6)) - 0.5);
		float seam = 1.0 - 0.38 * (1.0 - smoothstep(0.0, 0.035, 0.5 - max(max(q.x, q.y), q.z)));
		vec3 paint = use_faction_paint ? faction_paint.rgb : COLOR.rgb;
		ALBEDO = paint * mix(0.38, 1.05, g) * mix(0.65, 1.15, dirt) * seam;
		// Local pitting stays attached to the metal during tumble. Fade the finest
		// layer below a pixel rather than letting it shimmer at battle distance.
		float fine_k = 1.0 - smoothstep(0.3, 1.2, length(fwidth(lp * 83.0)));
		float height = dirt * 0.006 + pits * 0.002 * fine_k;
		vec3 dx = dFdx(VERTEX);
		vec3 dy = dFdy(VERTEX);
		vec3 rx = cross(dy, NORMAL);
		vec3 ry = cross(NORMAL, dx);
		float det = dot(dx, rx);
		vec3 bumped = abs(det) * NORMAL - sign(det) * (dFdx(height) * rx + dFdy(height) * ry);
		if (dot(bumped, bumped) > 0.000000000001) { NORMAL = normalize(bumped); }
		METALLIC = fallback_metallic;
		float worn = smoothstep(0.52, 0.78, dirt);
		ROUGHNESS = mix(0.68, 0.24, worn);
	}
""" + SCRAP_FINISH + """}
"""

const WRECK_NAMES := ["hull_fragment", "broken_frame", "truss", "hull_section", "engine_bell", "weapon_sponson"]
const WRECK_DIR := "res://world/wreckage/"
# Issue 1362: faction-authentic torn ship-kit scraps across all 6 factions (tools/blender/vfx/build_debris_scraps_1362.py).
# R590: these lists hold game ids; the scrap folders under world/wreckage/ keep the old stems, so only the path join
# below maps a faction to its stem. Every entry accepts either form.
const FACTION_SCRAP_FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const FACTION_SCRAP_PIECES := ["armor_plate", "rib_frame", "conduit_module"]
const FACTION_SCRAP_FALLBACK := ["sunward", "hullbreakers"]
static var _wreck_mesh_cache: Array = []
static var _wreck_kit_strict_cache: Array = []
static var _faction_wreck_cache: Dictionary = {}
static var _faction_tumble_cache: Dictionary = {}


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_wreck_mesh_cache = []
	_wreck_kit_strict_cache = []
	_faction_wreck_cache.clear()
	_faction_tumble_cache.clear()
	_piece_radii.clear()   # keyed by those meshes' instance ids
	_bolt_card = null   # issue 1360: the shared bolt card
	_shared_bolt_mats.clear()
	_shared_gas_lattice = null
	_shared_gas_lattice_origin = Vector3.ZERO
	_shared_fog_noise = null
	_debris_warmed.clear()


static func _faction_tumble_mesh(faction: String, piece_name: String, src_mesh: Mesh, base_mat: ShaderMaterial) -> Mesh:
	var cache_key := "%s|%s|%s" % [faction, piece_name, tumble_mode]
	if _faction_tumble_cache.has(cache_key):
		return _faction_tumble_cache[cache_key] as Mesh
	var copy := src_mesh.duplicate(false) as Mesh
	if copy == null:
		return src_mesh
	var tk := TUMBLE_K if tumble_mode == "cap" else 1000.0
	for si in copy.get_surface_count():
		var src := src_mesh.surface_get_material(si) as BaseMaterial3D
		if src == null:
			continue
		var sm := base_mat.duplicate() as ShaderMaterial
		sm.set_shader_parameter("use_pbr_maps", true)
		sm.set_shader_parameter("tumble_k", tk)
		sm.set_shader_parameter("tumble_clock", -1.0)
		sm.set_shader_parameter("pbr_albedo_col", src.albedo_color)
		sm.set_shader_parameter("pbr_roughness", src.roughness)
		sm.set_shader_parameter("pbr_metallic", src.metallic)
		sm.set_shader_parameter("pbr_normal_scale", src.normal_scale if src.normal_enabled else 1.0)
		sm.set_shader_parameter("pbr_use_vcol", src.vertex_color_use_as_albedo)
		if src.albedo_texture != null:
			sm.set_shader_parameter("pbr_albedo", src.albedo_texture)
			sm.set_shader_parameter("pbr_has_albedo", true)
		else:
			sm.set_shader_parameter("pbr_has_albedo", false)
		var orm_tex: Texture2D = src.roughness_texture if src.roughness_texture != null else (src.ao_texture if src.ao_texture != null else src.metallic_texture)
		if orm_tex != null:
			sm.set_shader_parameter("pbr_orm", orm_tex)
			sm.set_shader_parameter("pbr_has_orm", true)
		else:
			sm.set_shader_parameter("pbr_has_orm", false)
		if src.normal_enabled and src.normal_texture != null:
			sm.set_shader_parameter("pbr_normal", src.normal_texture)
			sm.set_shader_parameter("pbr_has_normal", true)
		else:
			sm.set_shader_parameter("pbr_has_normal", false)
		copy.surface_set_material(si, sm)
	_faction_tumble_cache[cache_key] = copy
	return copy


# Mirror of WRECK_SHADER vertex() tumble math for deterministic continuity and AS14 cap verification.
static func wreck_tumble_angle(custom: Color, scale_v: float, time_s: float, cap_k := -1.0) -> float:
	var tk := cap_k if cap_k >= 0.0 else (TUMBLE_K if tumble_mode == "cap" else 1000.0)
	var rate := Vector3(custom.r, custom.g, custom.b).length()
	var eff_rate := minf(rate, tk / maxf(1.0, scale_v))
	return time_s * eff_rate + custom.a * 6.2831


static func _scrap_id(faction) -> String:
	return FactionIds.canon(str(faction).strip_edges().to_lower())


static func is_valid_scrap_faction(faction: String) -> bool:
	return FACTION_SCRAP_FACTIONS.has(_scrap_id(faction))


static func faction_wreck_paths(faction: String) -> Array[String]:
	var fac := _scrap_id(faction)
	var out: Array[String] = []
	if not is_valid_scrap_faction(fac):
		return out
	for piece in FACTION_SCRAP_PIECES:
		out.append(WRECK_DIR.path_join(FactionIds.stem(fac)).path_join(String(piece) + ".glb"))
	return out


static func faction_wreck_pieces(faction: String) -> Array:
	var fac := _scrap_id(faction)
	if not is_valid_scrap_faction(fac):
		return []
	if not _faction_wreck_cache.has(fac):
		var loaded: Array = []
		for piece in FACTION_SCRAP_PIECES:
			var path := WRECK_DIR.path_join(FactionIds.stem(fac)).path_join(String(piece) + ".glb")
			var mesh := _load_wreck_glb_mesh(path)
			if mesh != null:
				loaded.append({"faction": fac, "name": String(piece), "path": path, "mesh": mesh})
		_faction_wreck_cache[fac] = loaded
	return _faction_wreck_cache[fac]


static func faction_wreck_entries(factions: Array) -> Array:
	var out: Array = []
	var seen := {}
	for raw in factions:
		var fac := _scrap_id(raw)
		if seen.has(fac) or not is_valid_scrap_faction(fac):
			continue
		seen[fac] = true
		out.append_array(faction_wreck_pieces(fac))
	return out


# Issue 1362: THE one shared faction resolver across world.gd, world_living.gd, blocker_visuals.gd, and board.gd.
# Accepts an Array, a String, or an Object exposing battle_factions()/_battle_factions(). Never reads sky theme
# opts["fac"]; empty or unknown rosters resolve deterministically to FACTION_SCRAP_FALLBACK (sunward + hullbreakers).
static func resolve_debris_factions(source, _seed_v: int = 7) -> Array[String]:
	var out: Array[String] = []
	var seen := {}
	var raw_list: Array = []
	if source is Array:
		raw_list = source
	elif source is String:
		if not source.is_empty():
			raw_list = [source]
	elif source != null and source is Object:
		if source.has_method("battle_factions"):
			var bf = source.call("battle_factions")
			if bf is Array:
				raw_list = bf
		elif source.has_method("_battle_factions"):
			var bf2 = source.call("_battle_factions")
			if bf2 is Array:
				raw_list = bf2
	for raw in raw_list:
		var fac := _scrap_id(raw)
		if is_valid_scrap_faction(fac) and not seen.has(fac):
			seen[fac] = true
			out.append(fac)
	if out.is_empty():
		for fallback_fac in FACTION_SCRAP_FALLBACK:
			out.append(String(fallback_fac))
	return out


# Issue #230 AS14: the one tumble figure of record (contrib/opus/briefs/environment_reconciliation.md section 1). A
# piece of debris turns at most TUMBLE_K / max(1, scale) rad per second (scale 1 is a 2-unit rock or a radius-1 wreck
# piece). Provisional: it binds once the board's motion capture (world_shots.gd --motion) has sheeted it against the
# terrain synthesis periods and Ryan has judged the sheet.
const TUMBLE_K := 0.10
# Capture variant only: VS_TUMBLE=periods turns debris at the terrain synthesis 2.4 periods instead (small rocks 20 to
# 40 s a turn, large rocks 60 to 90 s, wreck pieces 80 to 120 s). Unset (or "cap") is the shipped law.
static var tumble_mode: String = "periods" if OS.get_environment("VS_TUMBLE") == "periods" else "cap"


static func tumble_rate(scale_v: float) -> float:
	return TUMBLE_K / maxf(1.0, scale_v)


# A rock's tumble in rad per second. "cap": the seeded raw rate held under the cap (the shipped law). "periods": the
# terrain synthesis period for its size band, picked by the piece's own seed so the seeded layout does not change.
static func rock_tumble(raw_rate: float, scale_v: float, seed_v: float) -> float:
	if tumble_mode != "periods":
		return minf(raw_rate, tumble_rate(scale_v))
	# library rocks are 2 units long at scale 1 (rocks.json ext), so 3 units and up is scale 1.5 and up
	var period := lerpf(60.0, 90.0, seed_v) if scale_v >= 1.5 else lerpf(20.0, 40.0, seed_v)
	return TAU / period


# A wreck piece's tumble in rad per second. "cap": exactly the cap for its scale (the shipped law). "periods": 80 to
# 120 s a turn, the period picked from the piece's position so no extra random number is drawn.
static func wreck_tumble(scale_v: float, at: Vector3) -> float:
	if tumble_mode != "periods":
		return tumble_rate(scale_v)
	var u := fposmod(sin(at.x * 12.9898 + at.z * 78.233 + at.y * 37.719) * 43758.5453, 1.0)
	return TAU / lerpf(80.0, 120.0, u)


# Rank each hex by its full mesh's actual long axis, not spawn order or a size
# threshold. Keep the three largest at blocker detail even on the low setting.
static func add_debris_rocks(batch, pieces: Array, mat: Material) -> void:
	# Both paths already use this helper. Split only the legacy material, so far
	# rocks sharing the world's original material never disappear with the scatter.
	if mat is ShaderMaterial and mat.get_shader_parameter("debris_glint") != 1.0:
		var id := mat.get_instance_id()
		if not batch.legacy_debris_materials.has(id):
			var legacy := mat.duplicate() as ShaderMaterial
			legacy.set_shader_parameter("legacy_debris", true)
			batch.legacy_debris_materials[id] = legacy
		mat = batch.legacy_debris_materials[id]
	for piece in pieces:
		var size_v := WR.mesh(piece.mesh).get_aabb().size
		piece["span"] = maxf(size_v.x, maxf(size_v.y, size_v.z)) * piece.xf.basis.get_scale().x
	var ranked := pieces.duplicate()
	ranked.sort_custom(func(a, b): return float(a.span) > float(b.span))
	for i in ranked.size():
		var piece: Dictionary = ranked[i]
		var mesh_name := str(piece.mesh) if i < 3 else str(piece.mesh) + "_lo"
		var scale_v: float = piece.xf.basis.get_scale().x
		batch.add(mesh_name, mat, piece.shadow, piece.xf, piece.axis,
			rock_tumble(float(piece.rate), scale_v, float(piece.seed)), piece.seed)


# Issue 2459 (RC6) + 1362: THE one source of default wreck pieces for debris terrain. Loads the 6 default
# authored kit-sourced scraps (FACTION_SCRAP_FALLBACK: sunward + hullbreakers, 6 meshes matching WRECK_NAMES.size())
# so empty/unknown rosters across world_living.gd, blocker_visuals.gd, and board.gd all share one authored source,
# falling back to _load_wreck_kit(WRECK_DIR) only when the faction kit GLBs are absent.
static func wreck_pieces() -> Array:
	if _wreck_mesh_cache.is_empty():
		var authored := faction_wreck_entries(FACTION_SCRAP_FALLBACK)
		if authored.size() == WRECK_NAMES.size():
			var loaded: Array = []
			for entry in authored:
				loaded.append(entry["mesh"])
			_wreck_mesh_cache = loaded
		else:
			_wreck_mesh_cache = _load_wreck_kit(WRECK_DIR)
	return _wreck_mesh_cache


static func _shard_meshes() -> Array:
	return wreck_pieces()


static func _load_wreck_glb_mesh(path: String) -> Mesh:
	var node: Node = null
	if ResourceLoader.exists(path, "PackedScene"):
		var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
		if scene != null:
			node = scene.instantiate()
	if node == null and FileAccess.file_exists(path):
		# Also work in the runner's fresh checkout before editor import; keep embedded PNG maps uncompressed.
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
		if doc.append_from_buffer(FileAccess.get_file_as_bytes(path), "", state) == OK:
			node = doc.generate_scene(state)
	var mi := WR._find_mesh(node) if node != null else null
	var mesh: Mesh = mi.mesh if mi != null else null
	if node != null:
		node.free()
	if mesh == null or mesh is PrimitiveMesh or mesh.get_faces().size() < 3 or not mesh.get_aabb().has_surface():
		return null
	return mesh


# Issue 3614: strictly authored Blender wreckage kit meshes only, with zero rock or BoxMesh fallback.
# Returns [] when no intact kit GLBs exist in directory so callers can skip decorative dressing cleanly.
static func wreck_pieces_strict(directory: String = WRECK_DIR) -> Array:
	if directory == WRECK_DIR:
		if _wreck_kit_strict_cache.is_empty():
			var loaded: Array = []
			for piece in WRECK_NAMES:
				var mesh := _load_wreck_glb_mesh(directory.path_join(piece + ".glb"))
				if mesh != null:
					loaded.append(mesh)
			_wreck_kit_strict_cache = loaded
		return _wreck_kit_strict_cache
	var out: Array = []
	for piece in WRECK_NAMES:
		var mesh := _load_wreck_glb_mesh(directory.path_join(piece + ".glb"))
		if mesh != null:
			out.append(mesh)
	return out


static func _load_wreck_kit(directory: String) -> Array:
	var meshes: Array = []
	for piece in WRECK_NAMES:
		var path := directory.path_join(piece + ".glb")
		var mesh := _load_wreck_glb_mesh(path)
		if mesh == null:
			push_warning("Wreck kit is missing or empty at %s. Standing in an authored piece." % path)
		meshes.append(mesh)
	# Astra on PR 2462 (R492: no code-drawn shapes the player sees): a gap keeps the kit's own intact pieces in the gap's
	# slots (so piece indices stay aligned with WRECK_NAMES); a kit with no intact piece stands in the rock library's
	# authored scans. Only if those are gone too is a plain box used, as the last guard against an empty board.
	var intact: Array = meshes.filter(func(m): return m != null)
	if intact.is_empty():
		for nm in WR.names_for("stone"):
			var rock: Mesh = WR.mesh(str(nm))
			if rock != null and rock.get_faces().size() >= 3:
				intact.append(rock)
			if intact.size() >= WRECK_NAMES.size():
				break
	if intact.is_empty():
		push_warning("Wreck kit and rock library are both missing. Using a solid fragment.")
		var fragment := BoxMesh.new()
		fragment.size = Vector3(1.8, 0.65, 1.1)
		intact.append(fragment)
	for i in meshes.size():
		if meshes[i] == null:
			meshes[i] = intact[i % intact.size()]
	return meshes

# ---------------------------------------------------------------- the gravity well

func _well(c: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(250, 250)
	mi.mesh = pm
	var m := ShaderMaterial.new()
	m.shader = SHADER_CACHE.for_code(WELL_SHADER)
	m.set_shader_parameter("well", c)
	# the pull reaches five hexes (about 87 units); the dead star's own lens and disc fill the middle
	m.set_shader_parameter("r_in", 58.0)
	m.set_shader_parameter("r_out", 118.0)
	# after the dead star's lens (-30), before the dark floor (-20) and the disc, so the disc stays on top
	m.render_priority = -25
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(c.x, -1.5, c.z)
	add_child(mi)
	# Low keeps the same rim, warm hint and ripples. Reduce independent dust first.
	var count := 91 * (1 if W.quality == "low" else 2)
	var mm := _quad_mm(count)
	for i in count:
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3.ZERO))
		mm.set_instance_custom_data(i, Color(rng.randf_range(0.5, 1.0), rng.randf(), rng.randf(), rng.randf()))
	var dust := MultiMeshInstance3D.new()
	dust.name = "WellInfall"
	dust.multimesh = mm
	var dm := ShaderMaterial.new()
	dm.shader = SHADER_CACHE.for_code(INFALL_SHADER)
	dm.set_shader_parameter("well", c)
	dm.render_priority = -24
	dust.material_override = dm
	dust.custom_aabb = AABB(Vector3(c.x - 90, -4, c.z - 90), Vector3(180, 12, 180))
	dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(dust)
	W.notes.append("well: background-only lens, 3.5 s inward ripples, cold inner rim, 45 s warm hint, %d infall motes" % count)


static func _debris_render_sig(host: Node3D) -> String:
	var vp := host.get_viewport() if is_instance_valid(host) else null
	var w3 := host.get_world_3d() if is_instance_valid(host) and host.is_inside_tree() else null
	var env: Environment = w3.environment if w3 != null else null
	return "%s:%d:%d:%s:%d:%.3f:%s:%s:%d:%s:%s:%s:%s:%s:%s:%s:%s" % [
		RenderingServer.get_current_rendering_method(),
		vp.msaa_3d if vp != null else 0,
		vp.screen_space_aa if vp != null else 0,
		vp.use_taa if vp != null else false,
		vp.scaling_3d_mode if vp != null else 0,
		vp.scaling_3d_scale if vp != null else 1.0,
		vp.transparent_bg if vp != null else false,
		vp.use_debanding if vp != null else false,
		vp.positional_shadow_atlas_size if vp != null else 0,
		STAGE_IN._warm_decals_enabled(),
		STAGE_IN._host_has_spot_light(host),
		env.volumetric_fog_enabled if env != null else false,
		env.ssr_enabled if env != null else false,
		env.ssao_enabled if env != null else false,
		env.ssil_enabled if env != null else false,
		env.glow_enabled if env != null else false,
		env.sdfgi_enabled if env != null else false,
	]


static func _debris_warm_bucket(host: Node3D) -> Dictionary:
	var sig := _debris_render_sig(host)
	var bucket: Dictionary
	if _debris_warmed.has(sig):
		bucket = _debris_warmed[sig]
		_debris_warmed.erase(sig)
	else:
		if _debris_warmed.size() >= DEBRIS_WARMED_BUCKETS:
			_debris_warmed.erase(_debris_warmed.keys()[0])
		bucket = {}
	_debris_warmed[sig] = bucket
	STAGE_IN.prune_warm_dict(bucket)
	while bucket.size() > DEBRIS_WARMED_KEYS:
		bucket.erase(bucket.keys()[0])
	return bucket


static func _all_debris_warmed(meshes: Array, bucket: Dictionary) -> bool:
	var info := STAGE_IN.warm_keys_for(meshes, true)
	if int(info["unsupported"]) > 0:
		return false
	var keys: Array = info["keys"]
	if keys.is_empty():
		return false
	for k in keys:
		if not bucket.has(k):
			return false
	return true


func queue_ship_debris_faction(ship: Node3D, array_reader := Callable()) -> bool:
	if not HULL.cold_load4() or not DEATH.DEATH_VFX.lossless_perf2():
		return false
	if W._terr_pts.debris.is_empty() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris"):
		return false
	if not is_instance_valid(ship):
		return false
	var faction := str(ship.get("fac"))
	if _chunk_factions.has(faction):
		return false
	var source := HD.gather_one(ship, array_reader)
	if source.is_empty():
		return false
	_submit_faction_debris(source)
	return true


func queue_ship_debris_faction_sliced(ship: Node3D, checkpoint: Callable, array_reader := Callable()) -> bool:
	if not HULL.cold_load4() or not DEATH.DEATH_VFX.lossless_perf2():
		return false
	if W._terr_pts.debris.is_empty() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris"):
		return false
	if not is_instance_valid(ship):
		return false
	var faction := str(ship.get("fac"))
	if _chunk_factions.has(faction):
		return false
	var source: Dictionary = await HD.gather_one_sliced(ship, checkpoint, 12000, array_reader)
	if not is_inside_tree() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris") or source.is_empty():
		return false
	if _chunk_factions.has(str(source["faction"])):
		return false
	_submit_faction_debris(source)
	return true


func _submit_faction_debris(source: Dictionary) -> void:
	var faction: String = source["faction"]
	_chunk_factions[faction] = true
	if _chunk_abort == null:
		_chunk_abort = DEATH.CutAbort.new()
	FX._watch_retired()   # the debris cut uses the same seal helpers as fresh wrecks
	var share := not _chunk_jobs.is_empty()
	var job := {"faction": faction, "source": source, "chunks": [], "abort": _chunk_abort, "tid": -1}
	job["tid"] = WorkerThreadPool.add_task(_cut_one_chunk.bind(source, _chunk_abort, share, job["chunks"]), false, "board debris cut")
	_chunk_jobs.append(job)


func use_ship_debris(ships: Array, array_reader := Callable()) -> void:
	if W._terr_pts.debris.is_empty() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris"): return
	if not HULL.cold_load4() or not DEATH.DEATH_VFX.lossless_perf2():
		_start_ship_debris(HD.gather(ships, array_reader))
		return
	for ship in ships:
		queue_ship_debris_faction(ship, array_reader)
	_seal_and_install_debris()


func use_ship_debris_sliced(ships: Array, checkpoint: Callable, array_reader := Callable()) -> void:
	if W._terr_pts.debris.is_empty() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris"): return
	if not HULL.cold_load4() or not DEATH.DEATH_VFX.lossless_perf2():
		var sources := await HD.gather_sliced(ships, checkpoint, 12000, array_reader)
		if is_inside_tree() and _chunk_task < 0 and not has_node("HullDebris"):
			_start_ship_debris(sources)
		return
	for ship in ships:
		if not is_instance_valid(ship): continue
		if _chunk_factions.has(str(ship.get("fac"))): continue
		await queue_ship_debris_faction_sliced(ship, checkpoint, array_reader)
		if not is_inside_tree() or _debris_sealed or _chunk_task >= 0 or has_node("HullDebris"): return
	_seal_and_install_debris()


func _start_ship_debris(sources: Array) -> void:
	if sources.is_empty(): return  # keep current debris when assets are absent
	FX._watch_retired()   # the debris cut uses the same seal helpers as fresh wrecks
	_chunk_job = {"sources": sources, "chunks": [], "abort": DEATH.CutAbort.new()}
	_chunk_task = WorkerThreadPool.add_task(_cut_chunks.bind(_chunk_job), false, "board debris cut")
	_install_chunks()


func _seal_and_install_debris() -> void:
	if _chunk_jobs.is_empty(): return  # keep current debris when assets are absent
	_debris_sealed = true
	_install_chunks()


static func _cut_one_chunk(source: Dictionary, abort: DEATH.CutAbort, share_lanes: bool, chunks: Array) -> void:
	chunks.append_array(HD.cut_source(source, abort, share_lanes))


static func _cut_chunks(job: Dictionary) -> void:
	job.chunks = HD.cut(job.sources, job.abort)

# issue 1434 (LOAD29 cold s25: the 7 chunk meshes landed in one prepare_hulls draw, 83 pipelines and 7 s): true while the
# chunks are still being cut on the worker, so the battle's load waits and stages them in with the rest
func debris_pending() -> bool:
	return not _chunk_jobs.is_empty() or _chunk_task >= 0 or _installing


# issue 1434 (LOAD30d cold s25: the 7 chunks added in one frame compiled 59 surface pipelines in its draw, 5.7 s; a
# mesh's surface pipelines are made when it joins the scene, whatever layer it draws on): while a battle is loading
# the chunks join one a frame
var _installing := false


static func _chunk_radius(chunk: Dictionary, center: Vector3) -> float:
	# The renderer can return a null vertex array on readback. Size the debris from the cut's own vertices.
	var vertices: Array[PackedVector3Array] = []
	for surface in chunk.surfs:
		vertices.append(surface.arrays[Mesh.ARRAY_VERTEX])
	if chunk.has("cap"):
		vertices.append(chunk.cap[Mesh.ARRAY_VERTEX])
	var radius_sq := 0.0
	for surface in vertices:
		for vertex in surface:
			radius_sq = maxf(radius_sq, vertex.distance_squared_to(center))
	return sqrt(radius_sq)


func _install_chunks() -> void:
	var chunks: Array = []
	if not _chunk_jobs.is_empty():
		var jobs := _chunk_jobs
		for job in jobs:
			var tid := int(job["tid"])
			while tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
				await get_tree().process_frame
				if not is_inside_tree() or _chunk_jobs.is_empty(): return
		for job in jobs:
			var tid := int(job["tid"])
			if tid >= 0:
				WorkerThreadPool.wait_for_task_completion(tid)
				job["tid"] = -1
			chunks.append_array(job["chunks"])
		_chunk_jobs.clear()
		_chunk_factions.clear()
		_chunk_abort = null
	elif _chunk_task >= 0:
		while not WorkerThreadPool.is_task_completed(_chunk_task):
			await get_tree().process_frame
			if not is_inside_tree() or _chunk_task < 0: return
		WorkerThreadPool.wait_for_task_completion(_chunk_task)
		_chunk_task = -1
		chunks = _chunk_job.chunks
		_chunk_job = {}
	else:
		return
	var meshes := []
	var mesh_chunks: Array[Dictionary] = []
	var sliced := not get_tree().get_nodes_in_group("battle_loading").is_empty()
	_last_debris_install_yields = 0
	var fast := HULL.cold_load4()
	_installing = true
	var slice_start := Time.get_ticks_usec()
	for chunk in chunks:
		var t_mesh := Time.get_ticks_usec()
		var mesh := HD.build_mesh(chunk)
		if mesh.get_surface_count() == 0:
			continue
		mesh.resource_name = "chunk %d" % meshes.size()
		meshes.append(mesh)
		mesh_chunks.append(chunk)
		SKEEP.event("debris %s buffers made (%d ms)" % [mesh.resource_name, (Time.get_ticks_usec() - t_mesh) / 1000])
		if sliced and (not fast or Time.get_ticks_usec() - slice_start >= 8000):
			_last_debris_install_yields += 1
			await get_tree().process_frame
			if not is_inside_tree():
				_installing = false
				return
			slice_start = Time.get_ticks_usec()
	if meshes.is_empty():
		_installing = false
		return
	var holder := Node3D.new()
	holder.name = "HullDebris"
	add_child(holder)
	# LOAD38 + issue 4051: keep StageIn's warmed shader/layout keys across battles and skip redundant proxy draws
	# and empty-frame yields when every debris pipeline is already warm for this render state.
	var chunks_warmed := false
	if not _wreck_slots.is_empty() and sliced:
		var warm_bucket := _debris_warm_bucket(holder) if fast else {}
		chunks_warmed = fast and _all_debris_warmed(meshes, warm_bucket)
		if not chunks_warmed and STAGE_IN.ship_warm_enabled():
			var stage := STAGE_IN.new()
			stage._warmed = warm_bucket
			if not await stage.warm_meshes(holder, meshes, "debris", Callable(), true):
				_installing = false
				return
			while warm_bucket.size() > DEBRIS_WARMED_KEYS:
				warm_bucket.erase(warm_bucket.keys()[0])
			chunks_warmed = fast and _all_debris_warmed(meshes, warm_bucket)
	var index := 0
	var replaced := {}
	var radii := {}
	var joined_meshes := {}
	slice_start = Time.get_ticks_usec()
	# Replace one existing kit slot per hex, preserving its size, pose and total
	# count. Keep the other kit shapes visible alongside the painted fleet chunks.
	for slot in _wreck_slots.duplicate():   # issue 1434: the loop may span frames
		var mi := MeshInstance3D.new()
		var mesh_index := index % meshes.size()
		mi.mesh = meshes[mesh_index]
		index += 1
		var box := mi.mesh.get_aabb()
		if not radii.has(mesh_index):
			radii[mesh_index] = _chunk_radius(mesh_chunks[mesh_index], box.get_center())
		var scale_v := float(slot.scale) / maxf(float(radii[mesh_index]), 0.01)
		var pivot := Node3D.new()
		pivot.transform = Transform3D((slot.xf as Transform3D).basis.orthonormalized(), slot.xf.origin)
		holder.add_child(pivot)
		mi.scale = Vector3.ONE * scale_v
		mi.position = -box.get_center() * scale_v
		pivot.add_child(mi)
		SKEEP.event("debris chunk joined")
		var id: int = slot.mmi.get_instance_id()
		if not replaced.has(id): replaced[id] = {"mmi": slot.mmi, "indices": []}
		replaced[id].indices.append(int(slot.index))
		_hull_spin.append([pivot, Vector3.UP if slot.get("orbiting", false) else (slot.axis as Vector3).normalized(), float(slot.get("rate", tumble_rate(float(slot.scale))))])
		var first_join := not joined_meshes.has(mesh_index)
		joined_meshes[mesh_index] = true
		var need_yield := not fast or (not chunks_warmed and first_join) or Time.get_ticks_usec() - slice_start >= 8000
		if need_yield and not get_tree().get_nodes_in_group("battle_loading").is_empty():
			_installing = true
			_last_debris_install_yields += 1
			await get_tree().process_frame
			if not is_inside_tree() or not is_instance_valid(holder):
				_installing = false
				return
			slice_start = Time.get_ticks_usec()
	_installing = false
	# Compact each affected draw once. Do not hide a replaced slot with a zero
	# scale: a singular normal matrix can feed NaNs into lighting and bloom.
	for group in replaced.values():
		var old: MultiMesh = group.mmi.multimesh
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = old.mesh
		mm.instance_count = old.instance_count - group.indices.size()
		var dst := 0
		for src in old.instance_count:
			if group.indices.has(src): continue
			mm.set_instance_transform(dst, old.get_instance_transform(src))
			mm.set_instance_custom_data(dst, old.get_instance_custom_data(src))
			dst += 1
		group.mmi.multimesh = mm
	_wreck_slots.clear()
	W.notes.append("painted hull debris: %d cached chunks, %d instances" % [meshes.size(), index])

func _exit_tree() -> void:
	for mat in _legacy_debris_mats:
		mat.set_shader_parameter("living_terrain", false)
	var tids: Array = []
	var keep: Array = []
	if _chunk_abort != null:
		_chunk_abort.cancel()
		keep.append(_chunk_abort)
		_chunk_abort = null
	if not _chunk_jobs.is_empty():
		for job in _chunk_jobs:
			var tid := int(job["tid"])
			if tid >= 0:
				tids.append(tid)
			keep.append(job)
		_chunk_jobs.clear()
	_chunk_factions.clear()
	_debris_sealed = false
	if _chunk_task >= 0:
		_chunk_job.abort.cancel()
		tids.append(_chunk_task)
		keep.append(_chunk_job)
		_chunk_task = -1
		_chunk_job = {}
	if not tids.is_empty():
		# The FX reaper must see the parent too, since it can still hand off seal helpers before it finishes.
		FX._retire(tids, keep)


# Issue 1268: capture-only colour options for Ryan's sky sheet. Off unless a capture sets the env vars;
# the game never sets them, so defaults and faction_looks.json stay as they are.
static func _sheet_colour(name: String) -> Variant:
	var raw := OS.get_environment(name)
	if raw == "": return null
	var parts := raw.split(",")
	if parts.size() != 3: return null
	return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))


func _sheet_colour_override(m: ShaderMaterial) -> void:
	for pair in [["VS_NEBULA_LIT", "c_lit"], ["VS_NEBULA_GLOW", "c_glow"], ["VS_NEBULA_SHADOW", "c_shadow"]]:
		var c = _sheet_colour(pair[0])
		if c != null: m.set_shader_parameter(pair[1], c)
