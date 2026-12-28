extends RefCounted
# F4 sky: the battle's setting (which region of space the sector is in, its palette, its planet) and the sky itself.
#
# The sky is two parts:
#   1. a nebula picture baked once per setting on the GPU (world_bake.gd): a ray-marched volume of glowing gas lit by a
#      few embedded stars, with dark dust lanes that also swallow the stars behind them, the galaxy's band with its dark
#      rift, and a few far galaxies. Stored as an equirectangular image (rgb gamma-encoded light, alpha = how much
#      starlight gets through), so the per-frame cost is one texture read.
#   2. the per-frame sky shader: the baked picture plus the stars, drawn per screen pixel so they stay pin sharp at any
#      resolution (three layers by brightness, colour by temperature, denser along the galactic band, dimmed behind
#      dust), the bright stars that light the gas (with soft halos), and the system's sun where the key light comes from.
#
# Coherence (Ryan, Nov 1: maps vary fight to fight but stay coherent within a run): the setting comes from the sector's
# biome (one per sector, campaign.gd rollBiome by region) and the enemy faction, so every battle of a sector shares one
# sky and one planet; the battle's own seed only turns the view a little (a different spot in the same system).

const NOISE := preload("res://world/world_shaders.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const LOOK := preload("res://render/look.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: the setting seed hashes the old faction id (stem)

# Regions of the campaign (rules REGION_BIOME): rock kinds and planet indices each region rolls from. A biome is matched
# to the region that explains it best; a quick battle's random biome lands somewhere sensible.
const REGION_OF := {
	"frontier": {"rock": ["stone", "iron"], "planet": [4, 5, 0]},
	"nebula": {"rock": ["ice", "crystal"], "planet": [2, 6, 7]},
	"world": {"rock": ["stone", "ice"], "planet": [3, 4, 1]},
	"boneyard": {"rock": ["carbon", "iron"], "planet": [5, 0, 6]},
	"deep": {"rock": ["carbon", "ice"], "planet": [6, 7, 2]},
}

# Per region: nebula brightness, how much of the sky it covers, dust, galactic band brightness, star density, warm or cold
# light, haze colour bias, and how many rocks the maps put round the board.
const REGION := {
	"frontier": {"neb": 0.55, "cover": 0.5, "dust": 0.75, "band": 0.6, "stars": 1.0, "warm": 0.6, "rocks": 1.0, "tint": Vector3(0.75, 0.55, 0.38)},
	"nebula": {"neb": 1.0, "cover": 0.72, "dust": 0.6, "band": 0.4, "stars": 0.9, "warm": 0.2, "rocks": 0.8, "tint": Vector3(1.0, 1.0, 1.0)},
	"world": {"neb": 0.5, "cover": 0.45, "dust": 0.5, "band": 0.8, "stars": 1.0, "warm": 0.3, "rocks": 0.7, "tint": Vector3(0.7, 0.8, 1.0)},
	"boneyard": {"neb": 0.45, "cover": 0.55, "dust": 1.0, "band": 0.45, "stars": 0.8, "warm": 0.8, "rocks": 0.9, "tint": Vector3(0.9, 0.55, 0.45)},
	"deep": {"neb": 0.22, "cover": 0.3, "dust": 0.6, "band": 1.0, "stars": 0.65, "warm": 0.1, "rocks": 0.5, "tint": Vector3(0.6, 0.65, 0.85)},
	"deadstar": {"neb": 0.35, "cover": 0.45, "dust": 0.9, "band": 0.7, "stars": 0.75, "warm": 1.0, "rocks": 0.7, "tint": Vector3(1.0, 0.55, 0.35)},
}

# The system's planet per biome planet index (0..7, the game's eight backdrop looks): kind for the planet bake
# (0 gas giant, 1 ice giant, 2 terran, 3 desert and volcanic, 4 barren cratered, 5 ice world), palette, atmosphere,
# rings, how many moons.
const PLANETS := [
	{"kind": 0, "a": Vector3(0.78, 0.62, 0.42), "b": Vector3(0.42, 0.28, 0.17), "c": Vector3(0.95, 0.88, 0.74), "atmo": Vector3(0.95, 0.78, 0.55), "rings": true, "moons": 3},
	{"kind": 1, "a": Vector3(0.36, 0.55, 0.85), "b": Vector3(0.16, 0.3, 0.6), "c": Vector3(0.7, 0.85, 1.0), "atmo": Vector3(0.45, 0.7, 1.0), "rings": false, "moons": 2},
	# issue 1765: the old purple-lavender giant, re-paletted to dusty slate, umber-bronze belts and cream zones (RULEBOOK 10.9)
	{"kind": 0, "a": Vector3(0.56, 0.54, 0.5), "b": Vector3(0.3, 0.22, 0.15), "c": Vector3(0.88, 0.83, 0.71), "atmo": Vector3(0.72, 0.72, 0.7), "rings": false, "moons": 2},
	{"kind": 2, "a": Vector3(0.3, 0.36, 0.2), "b": Vector3(0.025, 0.07, 0.15), "c": Vector3(0.62, 0.55, 0.42), "atmo": Vector3(0.38, 0.62, 1.0), "rings": false, "moons": 1},
	# issue 1765: lifted into R420's band 2 (it sat at 0.027 on the day side; lifted again for the Wave 0 scorched fissures)
	{"kind": 3, "a": Vector3(0.76, 0.45, 0.26), "b": Vector3(0.46, 0.24, 0.15), "c": Vector3(0.88, 0.66, 0.46), "atmo": Vector3(1.0, 0.55, 0.32), "rings": false, "moons": 2},
	{"kind": 4, "a": Vector3(0.54, 0.51, 0.47), "b": Vector3(0.15, 0.14, 0.13), "c": Vector3(0.78, 0.75, 0.7), "atmo": Vector3(0.0, 0.0, 0.0), "rings": false, "moons": 0},
	{"kind": 5, "a": Vector3(0.86, 0.89, 0.92), "b": Vector3(0.46, 0.27, 0.16), "c": Vector3(0.42, 0.6, 0.8), "atmo": Vector3(0.55, 0.75, 1.0), "rings": false, "moons": 1},
	{"kind": 0, "a": Vector3(0.38, 0.66, 0.62), "b": Vector3(0.12, 0.3, 0.32), "c": Vector3(0.82, 0.95, 0.9), "atmo": Vector3(0.4, 0.95, 0.85), "rings": true, "moons": 2},
]

const FLOOK := preload("res://fx/faction_look.gd")


# Issue 1272 (R352): remixed planet looks, one per base look, picked per campaign sector so a run shows more than the three
# planets its biomes name. Same kinds, new palettes, remixed past recognition (RULEBOOK 10.3). Index i + 8 remixes PLANETS[i].
const PLANETS_ALT := [
	{"kind": 0, "a": Vector3(0.62, 0.66, 0.58), "b": Vector3(0.28, 0.3, 0.22), "c": Vector3(0.9, 0.92, 0.82), "atmo": Vector3(0.75, 0.88, 0.7), "rings": false, "moons": 2},
	{"kind": 1, "a": Vector3(0.3, 0.62, 0.66), "b": Vector3(0.12, 0.34, 0.4), "c": Vector3(0.75, 0.95, 0.95), "atmo": Vector3(0.45, 0.9, 0.95), "rings": true, "moons": 1},
	{"kind": 0, "a": Vector3(0.74, 0.5, 0.46), "b": Vector3(0.36, 0.18, 0.16), "c": Vector3(0.96, 0.84, 0.76), "atmo": Vector3(1.0, 0.7, 0.6), "rings": true, "moons": 3},
	{"kind": 2, "a": Vector3(0.42, 0.34, 0.22), "b": Vector3(0.05, 0.08, 0.12), "c": Vector3(0.82, 0.76, 0.66), "atmo": Vector3(0.5, 0.7, 0.95), "rings": false, "moons": 2},
	{"kind": 3, "a": Vector3(0.6, 0.54, 0.5), "b": Vector3(0.42, 0.31, 0.25), "c": Vector3(0.95, 0.42, 0.18), "atmo": Vector3(0.9, 0.42, 0.25), "rings": false, "moons": 1},
	{"kind": 4, "a": Vector3(0.52, 0.44, 0.36), "b": Vector3(0.22, 0.17, 0.13), "c": Vector3(0.7, 0.62, 0.52), "atmo": Vector3(0.0, 0.0, 0.0), "rings": true, "moons": 1},
	{"kind": 5, "a": Vector3(0.84, 0.85, 0.86), "b": Vector3(0.36, 0.4, 0.46), "c": Vector3(0.7, 0.86, 1.0), "atmo": Vector3(0.7, 0.8, 1.0), "rings": false, "moons": 0},
	{"kind": 0, "a": Vector3(0.66, 0.6, 0.38), "b": Vector3(0.3, 0.24, 0.12), "c": Vector3(0.95, 0.92, 0.7), "atmo": Vector3(0.9, 0.85, 0.5), "rings": false, "moons": 2},
]

# Issue 1272 (R352): each fight stop keeps the sector's sky and anchor planet but frames and colours it for the stop. One table.
#   rival: a fight against another faction than the sector's own: some of that faction's nebula colours seep into the sky.
#   boss: brighter, harder sky and the planet brought nearer. salvage: a fight on a wreck-field map: heavy dust, dimmer glow.
# The keys scale the setting's own values; "mix" blends c1/c3 toward the rival faction's nebula colours.
const STOP_MOOD := {
	"rival": {"mix": 0.45, "mix3": 0.4},
	"boss": {"neb": 1.6, "cover": 1.25, "c3": 1.3, "frame": 1.5},
	"salvage": {"dust": 2.6, "neb": 0.6, "band": 0.6},
}
# Per-stop framing of the anchor planet (seeded by the stop): how big it sits in the sky and how far round it turns.
const STOP_FRAMES := [{"scale": 1.0, "az": 0.0}, {"scale": 1.3, "az": -0.1}, {"scale": 0.8, "az": 0.22}, {"scale": 1.12, "az": 0.12}]


# Which mood a fight stop gets. stop: {kind, fac, sector_fac}; map_kind from world.gd map_kind (graveyard = wreck field).
static func stop_kind(stop: Dictionary, map_kind: String) -> String:
	if str(stop.get("kind", "")) == "boss": return "boss"
	var fac := str(stop.get("fac", ""))
	if fac != "" and str(stop.get("sector_fac", fac)) != fac: return "rival"
	if map_kind == "graveyard": return "salvage"
	return "plain"


# The sector setting for one stop: the same sky seed and anchor planet, with the stop's mood and framing laid on.
static func stop_mood(s0: Dictionary, stop: Dictionary, map_kind: String) -> Dictionary:
	var s := s0.duplicate(true)
	var mood := stop_kind(stop, map_kind)
	s["mood"] = mood
	# The sky picture stays the sector's own bake (its inputs are kept here); the mood rides on cheap sky uniforms, so a
	# mood stop loads like a plain one (1332 timing on the 5080: a rebake per mood cost 3.7 to 6.1 s).
	var bake := {}
	for k in ["c1", "c2", "c3", "neb", "cover", "dust", "band"]: bake[k] = s0[k]
	s["bake"] = bake
	var m: Dictionary = STOP_MOOD.get(mood, {})
	for k in ["neb", "cover", "dust", "band"]:
		if m.has(k): s[k] = float(s[k]) * float(m[k])
	s["cover"] = minf(float(s["cover"]), 1.0)
	if m.has("c3"): s["c3"] = (s["c3"] as Vector3) * float(m["c3"])
	if m.has("mix"):
		var rv: Array = FLOOK.of(str(stop["fac"])).get("nebula", FLOOK.of("sunward")["nebula"])
		s["c1"] = (s["c1"] as Vector3).lerp((rv[1] as Vector3) * 1.3, float(m["mix"]))
		s["c3"] = (s["c3"] as Vector3).lerp(rv[2] as Vector3, float(m["mix3"]))
		var t: Vector3 = rv[1]
		s["mood_tint"] = t / maxf(t.length(), 0.001)
		s["mood_mix"] = float(m["mix"])
	# the baked gas brightness follows neb; dust darkens the gas and swallows more stars
	s["mood_gain"] = float(m.get("neb", 1.0))
	s["mood_dim"] = clampf((float(m.get("dust", 1.0)) - 1.0) * 0.25, 0.0, 0.6)
	var h := absi(hash(str(stop.get("node", "")) + "|" + str(stop.get("kind", ""))))
	var f: Dictionary = STOP_FRAMES[h % STOP_FRAMES.size()] if stop.has("node") else STOP_FRAMES[0]
	s["frame_scale"] = float(m.get("frame", f["scale"]))
	s["frame_az"] = float(f["az"])
	s["haze"] = ((s["c1"] as Vector3) * 0.5 + (s["c2"] as Vector3) * 0.5) * (0.05 + 0.06 * float(s["neb"]))
	return s


# A sector's anchor planet: the biome's look or its remix, picked by the sector's own map (stable across save and load).
static func planet_variant(s0: Dictionary, sector_key: String) -> Dictionary:
	var s := s0.duplicate(true)
	if absi(hash(sector_key)) % 2 == 1:
		var i := int(s["planet_i"]) % PLANETS_ALT.size()
		s["planet_base_i"] = int(s["planet_i"])
		s["planet_i"] = i + PLANETS.size()
		s["planet"] = PLANETS_ALT[i]
	return s


# The setting with the sector's own bake inputs (no stop mood): what the sky picture is baked from.
static func bake_view(s0: Dictionary) -> Dictionary:
	if not s0.has("bake"): return s0
	var s := s0.duplicate(true)
	for k in s0["bake"]: s[k] = s0["bake"][k]
	return s


# The sector's own base planet look (undoes planet_variant), for boards that keep today's look.
static func base_planet(s0: Dictionary) -> Dictionary:
	if not s0.has("planet_base_i"): return s0
	var s := s0.duplicate(true)
	s["planet_i"] = int(s["planet_base_i"])
	s["planet"] = PLANETS[s["planet_i"]]
	s.erase("planet_base_i")
	return s


static func region_for(biome: Dictionary) -> String:
	var rock := str(biome.get("rock", ""))
	var pl := int(biome.get("planet", -1))
	var best := "frontier"
	var bs := -1
	for k in ["frontier", "nebula", "world", "boneyard", "deep"]:
		var s := 0
		if (REGION_OF[k]["rock"] as Array).has(rock):
			s += 2
		if (REGION_OF[k]["planet"] as Array).has(pl):
			s += 2
			# the first planet of a region's list is its most typical
			if REGION_OF[k]["planet"][0] == pl:
				s += 1
		if s > bs:
			bs = s
			best = k
	return best


# The setting of one battle. map_kind: open, belt, station, planet, storm, graveyard (worked out from the terrain).
static func setting(biome: Dictionary, fac: String, map_kind: String, deadstar: bool, battle_seed: int) -> Dictionary:
	var region := "deadstar" if deadstar else region_for(biome)
	var R: Dictionary = REGION[region]
	var key := "%s|%s|%s|%s" % [str(biome.get("rock", "")), str(biome.get("planet", "")), FactionIds.stem(fac), region]
	var sseed := absi(hash(key)) % 100000
	var rng := RandomNumberGenerator.new()
	rng.seed = sseed
	var neb: Array = FLOOK.of(fac).get("nebula", FLOOK.of("sunward")["nebula"])
	var tint: Vector3 = R["tint"]
	# the gas: the faction's three colours, pulled toward the region's light; a cold second colour for depth
	var c1: Vector3 = (neb[1] as Vector3) * tint
	var c2: Vector3 = (neb[0] as Vector3).lerp(Vector3(0.12, 0.22, 0.42), 0.35)
	# two gases that differ: if the faction's colours are close in hue, the second turns toward the complement
	if (c1.normalized() - c2.normalized()).length() < 0.25:
		c2 = c2.lerp(Vector3(c1.z, c1.x * 0.8, c1.y) * 0.6, 0.55)
	var c3: Vector3 = (neb[2] as Vector3).lerp(Vector3(1.0, 0.82, 0.62), 0.3)
	if region == "deadstar":
		c1 = Vector3(0.62, 0.22, 0.08)
		c2 = Vector3(0.2, 0.06, 0.05)
		c3 = Vector3(1.0, 0.62, 0.3)
	# the battle turns the view a little inside the same system
	var brng := RandomNumberGenerator.new()
	brng.seed = battle_seed
	var yaw := brng.randf_range(-0.35, 0.35)
	var s := {
		"region": region, "seed": sseed, "map": map_kind, "deadstar": deadstar, "fac": fac,
		"c1": c1, "c2": c2, "c3": c3, "neb": float(R["neb"]), "cover": float(R["cover"]), "dust": float(R["dust"]),
		"band": float(R["band"]), "stars": float(R["stars"]), "warm": float(R["warm"]), "rocks": float(R["rocks"]),
		"rock": str(biome.get("rock", "stone")) if biome.has("rock") else ["stone", "iron", "carbon", "ice"][sseed % 4],
		"yaw": yaw,
		# the galactic band's plane (its normal), tilted per setting
		"band_n": Vector3(rng.randf_range(-0.5, 0.5), 1.0, rng.randf_range(-0.6, 0.6)).normalized(),
		# the brightest part of the nebula sits in the default view's sky (below the board, ahead), turned a little
		"feature": Basis(Vector3.UP, yaw + rng.randf_range(-0.5, 0.5)) * Vector3(rng.randf_range(-0.35, 0.35), -0.42, -0.85).normalized(),
	}
	var pi := int(biome.get("planet", sseed % 8)) if biome.has("planet") else sseed % 8
	s["planet_i"] = posmod(pi, PLANETS.size())
	s["planet"] = PLANETS[s["planet_i"]]
	# the haze far rocks fade into: the sky's own dim colour
	s["haze"] = (c1 * 0.5 + c2 * 0.5) * (0.05 + 0.06 * float(R["neb"]))
	return s


# ---------------------------------------------------------------- the bake shader (canvas_item, one strip at a time)

# Exact legacy line so default bakes keep their cache keys and Compatibility keeps 8-bit dither.
const SKY_BAKE_DITHER := "\tg += (h3(vec3(px * 1.37, seed + 7.0)) - 0.5) / 255.0;"


static func bake_code() -> String:
	return BAKE_HEAD + NOISE.NOISE + BAKE_BODY


const BAKE_HEAD := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
"""
const BAKE_BODY := """
uniform vec2 full_size = vec2(4096.0, 2048.0);
uniform float strip_y0 = 0.0;
uniform float strip_h = 2048.0;
uniform float seed = 0.0;
uniform vec3 c1 = vec3(0.5, 0.2, 0.4);
uniform vec3 c2 = vec3(0.1, 0.2, 0.4);
uniform vec3 c3 = vec3(1.0, 0.7, 0.5);
uniform float neb = 0.6;
uniform float cover = 0.5;
uniform float dust = 0.7;
uniform float band = 0.6;
uniform vec3 band_n = vec3(0.0, 1.0, 0.0);
uniform vec3 feature = vec3(0.0, -0.4, -0.9);
uniform int steps = 40;
uniform vec4 lamp[6];      // embedded stars lighting the gas: xyz direction, w strength
uniform vec4 gal[5];       // far galaxies: xyz direction, w size (radians)

float fbm3n(vec3 p, int oct) { float a = 0.5; float s = 0.0; for (int k = 0; k < 6; k++) { if (k >= oct) break; s += a * wvn3(p); p = p * 2.07 + 3.1; a *= 0.5; } return s; }
float ridge3(vec3 p) { float s = 0.0; float a = 0.5; for (int k = 0; k < 4; k++) { float v = 1.0 - abs(wvn3(p) * 2.0 - 1.0); s += a * v * v; p = p * 2.13 + 1.7; a *= 0.5; } return s; }
float h3(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }

vec3 dir_of(vec2 uv) {
	float phi = (uv.x - 0.5) * 6.28318530718;
	float th = uv.y * 3.14159265359;
	return vec3(sin(th) * sin(phi), cos(th), -sin(th) * cos(phi));
}

// gas density and dust at a point of the nebula's space (the shell between radius 0.55 and 1.6 round the viewer)
void field(vec3 p, out float gas, out float dst, out float hue) {
	vec3 q = p * 1.6 + seed;
	// where the clouds are: a broad mask, strongest toward the feature direction
	float f = dot(normalize(p), feature);
	float m = fbm3n(q * 0.55, 4) + 0.38 * smoothstep(0.2, 0.95, f) - 0.2 * (1.0 - cover);
	if (m < 0.2) { gas = 0.0; dst = 0.0; hue = 0.5; return; }
	float mask = smoothstep(0.42, 0.68, m);
	// domain warp: billows and folds
	vec3 w = vec3(fbm3n(q * 1.1 + 4.0, 3), fbm3n(q * 1.1 + 9.0, 3), fbm3n(q * 1.1 + 15.0, 3)) - 0.5;
	vec3 r = q * 1.9 + w * 2.4;
	float n = fbm3n(r, 6);
	float fil = ridge3(r * 1.6 + 2.0);
	gas = mask * (smoothstep(0.38, 0.85, n) * 0.85 + fil * fil * fil * 0.9 * smoothstep(0.3, 0.6, n));
	// dust: its own folds, a little offset, sharp edged
	float dn = fbm3n(r * 1.3 + w * 1.5 + 21.0, 5);
	dst = smoothstep(0.5, 0.72, dn) * smoothstep(0.3, 0.6, m + 0.1) * dust;
	hue = fbm3n(q * 0.9 + w + 31.0, 3);
}

vec3 galaxy_band(vec3 d, out float rift) {
	float y = dot(d, band_n);
	// y is signed (negative on one side of the band); GLSL leaves pow() undefined for a negative base, so square by hand
	float yc = y / 0.17;
	float yw = y / 0.42;
	float yr = y / 0.06;
	float core = exp(-yc * yc);
	float wide = exp(-yw * yw);
	// the galactic centre is warmer and brighter on one side of the band
	vec3 cdir = normalize(cross(band_n, vec3(0.31, 0.0, 0.95)));
	float cen = 0.5 + 0.5 * dot(normalize(d - band_n * y), cdir);
	float clump = fbm3n(d * 9.0 + seed * 0.7, 5);
	float lum = (core * (0.4 + 0.9 * smoothstep(0.35, 0.75, clump)) + wide * 0.18) * (0.6 + 0.9 * cen * cen);
	float rn = fbm3n(d * 6.0 + vec3(5.0, seed, 1.0), 5);
	rift = 1.0 - exp(-yr * yr) * smoothstep(0.35, 0.6, rn) * 0.85 - core * smoothstep(0.55, 0.75, rn) * 0.4;
	vec3 col = mix(vec3(0.55, 0.62, 0.8), vec3(1.0, 0.82, 0.6), cen * cen);
	return col * lum * band * 0.06;
}

vec3 far_galaxies(vec3 d) {
	vec3 c = vec3(0.0);
	for (int i = 0; i < 5; i++) {
		if (gal[i].w <= 0.0) continue;
		vec3 g = normalize(gal[i].xyz);
		vec3 u = normalize(cross(g, vec3(0.0, 1.0, 0.13)));
		vec3 v = cross(g, u);
		vec2 q = vec2(dot(d, u), dot(d, v)) / gal[i].w;
		if (dot(d, g) < 0.0 || dot(q, q) > 9.0) continue;
		float a = h3(g * 91.0) * 6.28;
		q = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * q;
		q.y /= 0.25 + 0.6 * h3(g * 13.0);
		float r = length(q);
		float th = atan(q.y, q.x);
		float arms = 0.6 + 0.4 * sin(th * 2.0 - log(r + 0.05) * 5.0);
		c += vec3(0.95, 0.88, 0.8) * (exp(-r * r * 30.0) * 1.4 + exp(-r * 3.2) * arms * 0.35) * 0.08;
	}
	return c;
}

void fragment() {
	vec2 px = vec2(UV.x * full_size.x, strip_y0 + UV.y * strip_h);
	vec2 uv = px / full_size;
	vec3 d = dir_of(uv);
	float rift;
	vec3 bg = galaxy_band(d, rift) + far_galaxies(d);
	// march the gas front to back from the viewer outward
	vec3 col = vec3(0.0);
	float T = 1.0;
	float t0 = 0.55;
	float t1 = 1.6;
	float dt = (t1 - t0) / float(steps);
	float jit = h3(vec3(px, seed)) * dt;
	for (int i = 0; i < 64; i++) {
		if (i >= steps || T < 0.01) break;
		float t = t0 + jit + dt * float(i);
		vec3 p = d * t;
		float gas;
		float dst;
		float hue;
		field(p, gas, dst, hue);
		if (gas + dst < 0.002) continue;
		// light from the embedded stars: brighter, hotter gas round them
		float lit = 0.35;
		vec3 hot = vec3(0.0);
		for (int k = 0; k < 6; k++) {
			if (lamp[k].w <= 0.0) continue;
			vec3 lp = normalize(lamp[k].xyz) * 1.0;
			float q = distance(p, lp);
			float e = lamp[k].w / (1.0 + q * q * 26.0);
			lit += e;
			hot += c3 * e * exp(-q * q * 40.0) * 0.6;
		}
		vec3 ec = mix(c2, c1, smoothstep(0.32, 0.68, hue));
		ec = mix(ec, c3, smoothstep(0.62, 0.9, gas) * 0.35);
		vec3 em = (ec * lit + hot) * gas * neb;
		float sig = gas * 2.2 + dst * 9.0;
		float a = 1.0 - exp(-sig * dt * 3.0);
		// dust dims what it covers and reflects a little dull light itself
		col += T * (em * dt * 3.0 + mix(c2, vec3(0.05), 0.5) * dst * dt * 0.05);
		T *= 1.0 - a * mix(0.35, 1.0, clamp(dst * 3.0, 0.0, 1.0));
	}
	// richer colour: push the gas away from grey (the palettes are close to grey in places), deepen the voids
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = max(mix(vec3(lum), col, 1.45), vec3(0.0));
	col = col * (0.6 + 0.8 * smoothstep(0.0, 0.25, lum));
	vec3 c = col + T * rift * bg;
	// gamma-encoded with a dither against banding in the dark gradients
	vec3 g = pow(clamp(c, 0.0, 1.0), vec3(1.0 / 2.2));
""" + SKY_BAKE_DITHER + """
	COLOR = vec4(g, clamp(T * rift, 0.0, 1.0));
}
"""


# ---------------------------------------------------------------- the per-frame sky shader

static func battle_radiance_size(quality: String) -> Sky.RadianceSize:
	if quality == "max": return Sky.RADIANCE_SIZE_512
	return Sky.RADIANCE_SIZE_128 if quality == "low" else Sky.RADIANCE_SIZE_256


# Issue 1679, SG option. Broad, subdued lobes in linear light. The sun side is warmer and brighter than the back-bounce.
const FLEET_REFLECTIONS := """
uniform bool fleet_reflections = false;
// Issue 1777 (Ship Look V2): more lobes on top of the 1679 gradient, seen only by the reflection probe (cubemap pass):
// a tight warm sun lobe for a real specular highlight on metal plates, a cool bounce band low on the far side (the
// nebula and planet light), and dark-space troughs straight up and straight down so curved armor keeps deep contrast.
uniform bool fleet_reflections_v2 = false;
// Issue 3020 r2: a cool radiance floor on the side turned away from the sun (LOOK.shade_spec_floor, zero when V2 is off).
// Metal has almost no diffuse, so the flat ambient cannot lift a shadowed nozzle or plate; this lifts it through its
// specular reflection instead. It fades out in the dark troughs straight up and down only by half, so the turned-away
// side never reflects pure black.
uniform vec3 fleet_shade_floor = vec3(0.0);
// Issue 3020 r5: the share of that floor every direction keeps, whatever its side or trough. Run 2 to 4 gated the floor to
// zero wherever the reflection leans sunward (sun_side above 0.1), and straight up the V2 key's sun sits at +0.13, so the
// zenith the steep battle camera sees in every upward face got about 200 times less than the far side: a shadowed
// upward nozzle flute or deck under an overhang reflected black. The camera-facing walls reflect the lower sky at the
// same pitch, gated the same way. Scales fleet_shade_floor, so zero when V2 is off; the visible sky never draws it.
uniform float fleet_shade_min = 0.4;
// Issue 4125: battle skies pass lobe_gain = 0.5 so metal hulls show one sun with key_spec 1.0 (Arm D);
// non-battle skies (Shipyard Bay, Campaign Map) keep the 1.0 default.
uniform float lobe_gain = 1.0;
// Issue 4337 (Pilot A): subtle directional studio-strip energy contrast in the reflection cubemap pass only,
// sharpening metallic/enamel/glass rim reflections on curved hulls while space stays dark at the camera.
uniform float studio_strip_gain = 1.0;

// Issue 4978: fixed in world space. At the home camera a level deck reflects toward (0, 0.56, -0.83).
// Give that direction a wide, feathered panel. Leave the sides dark between it and the higher cool rim.
uniform bool studio_enabled = false;
uniform vec3 studio_tint = vec3(0.12, 0.22, 0.42);

vec3 studio_reflection(vec3 d) {
	float panel = smoothstep(0.22, 0.71, -d.z) * (1.0 - smoothstep(0.075, 0.36, abs(d.y - 0.62 + 0.15 * d.x)));
	float rim = smoothstep(0.18, 0.64, d.z) * (1.0 - smoothstep(0.03, 0.21, abs(d.y - 0.70 - 0.09 * d.x)));
	float haze = 1.0 - smoothstep(0.0, 0.52, abs(d.y + 0.24 - 0.23 * d.x));
	return vec3(0.52, 0.49, 0.44) * panel + vec3(0.14, 0.23, 0.36) * rim + studio_tint * (0.12 * haze);
}

vec3 fleet_reflection_gradient(vec3 direction, vec3 sun_direction) {
	float sun_side = dot(direction, sun_direction);
	float warm = smoothstep(0.0, 1.0, sun_side);
	float cool = smoothstep(0.0, 1.0, -sun_side);
	vec3 c = vec3(0.12, 0.10, 0.075) * warm + vec3(0.025, 0.036, 0.05) * cool;
	if (fleet_reflections_v2) {
		float fr_lobe = lobe_gain * pow(max(sun_side, 0.0), 24.0);   // neutral warm-white; 0.5 in battle (#4125) so metal hulls show one sun with key_spec 1.0 (Arm D)
		float fr_bd = (direction.y + 0.18) / 0.22;   // Artoo on PR 1786: square by multiplying (pow of a negative base is undefined)
		float fr_band = exp(-fr_bd * fr_bd) * (1.0 - smoothstep(-0.6, 0.2, sun_side));   // and smoothstep edges in order
		float fr_trough = smoothstep(0.55, 0.95, abs(direction.y));
		c = c * (1.0 - 0.75 * fr_trough) + vec3(0.86, 0.83, 0.78) * fr_lobe + vec3(0.045, 0.07, 0.11) * fr_band;
		if (studio_strip_gain > 0.001) {
			float st_key_y = (direction.y - 0.34) / 0.085;
			float st_key = exp(-st_key_y * st_key_y) * smoothstep(-0.15, 0.75, sun_side);
			float st_rim_y = (direction.y - 0.14) / 0.095;
			float st_rim = exp(-st_rim_y * st_rim_y) * smoothstep(-0.10, 0.85, -sun_side);
			float st_cut_y = (direction.y - 0.08) / 0.11;
			float st_cut = exp(-st_cut_y * st_cut_y) * smoothstep(-0.20, 0.65, sun_side);
			c *= 1.0 - 0.18 * st_cut * clamp(studio_strip_gain, 0.0, 1.0);
			c += (vec3(0.42, 0.40, 0.37) * st_key + vec3(0.11, 0.16, 0.24) * st_rim) * studio_strip_gain;
		}
		float fr_away = (1.0 - smoothstep(-0.5, 0.1, sun_side)) * (1.0 - 0.5 * fr_trough);   // 3020 r3: edges in order
		c += fleet_shade_floor * max(fr_away, fleet_shade_min);   // 3020 r5: never under the min share, zenith included
	}
	return c;
}
"""

# Issue 3062 (R554 item 2): what the ships reflect comes from the real battle sky. Seen only by the reflection probe (the
# cubemap pass; the ambient is a flat colour, so none of it reaches the diffuse). refl_sky_gain lifts the real sky the probe
# already draws (baked nebula, the sky's Hollow Sun disc, P1) over the #1679 lobes; the planet and the dead-star disc are
# meshes the probe never sees, so they are drawn here at their real bearing (world.gd _landmark_light sets them; zero
# strength leaves this exactly as before). star_dim dims the visible star layers and lamp stars (LOOK.STAR_DIM).
const LANDMARK_REFLECTIONS := """
uniform float refl_sky_gain = 1.0;
uniform vec3 refl_planet_dir = vec3(0.0, -1.0, 0.0);
uniform float refl_planet_ang = 0.1;
uniform vec3 refl_planet_col = vec3(0.0);
uniform float refl_planet_k = 0.0;
uniform vec3 refl_well_dir = vec3(1.0, 0.0, 0.0);
uniform vec3 refl_well_col = vec3(1.0, 0.58, 0.28);
uniform float refl_well_k = 0.0;
uniform float star_dim = 1.0;

vec3 landmark_reflections(vec3 col, vec3 dir) {
	col *= refl_sky_gain;
	// chord lengths, not acos (precision: see safe_ang); for these small angles a chord is the angle
	if (refl_planet_k > 0.0) {
		float pa = length(dir - normalize(refl_planet_dir));
		float disc = 1.0 - smoothstep(refl_planet_ang * 0.85, refl_planet_ang * 1.15, pa);
		float spill = pa / (refl_planet_ang * 2.5);
		col += refl_planet_col * refl_planet_k * (disc + 0.25 * exp(-spill * spill));
	}
	if (refl_well_k > 0.0) {
		vec3 w = normalize(refl_well_dir);
		float wa = length(dir - w) / 0.12;
		vec2 hd = dir.xz / max(length(dir.xz), 1e-4);
		vec2 hw = w.xz / max(length(w.xz), 1e-4);
		float daz = length(hd - hw) / 0.5;
		float del = (dir.y - w.y) / 0.07;
		// the disc seen edge on from the board: a bright core and a flat warm band along the board plane
		col += refl_well_col * refl_well_k * (exp(-wa * wa) + 0.3 * exp(-daz * daz) * exp(-del * del));
	}
	return col;
}
"""

const PANORAMA_SKY := """
shader_type sky;
uniform sampler2D pano : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 sun_dir;
""" + FLEET_REFLECTIONS + """
void sky() {
	vec3 c = texture(pano, SKY_COORDS).rgb;
	COLOR = min(c * 0.8, vec3(0.6));
	if (AT_CUBEMAP_PASS && fleet_reflections) {
		COLOR += fleet_reflection_gradient(EYEDIR, sun_dir);
		if (studio_enabled) COLOR += studio_reflection(EYEDIR);
	}
}
"""

# The angle of one pixel at 45 degrees vertical FOV and 1080 lines, shared by stars and dust.
# A fixed angle already covers twice as many pixels when the viewport height doubles.
const ANGULAR_PIXEL_1080 := "0.000727220521664304"

const SKY_HEADER := "shader_type sky;\n"
const SKY := SKY_HEADER + SKY_BODY
static var SKY_PREVIEW: String = _build_sky_preview()
const SKY_BODY := """
render_mode use_debanding;
#ifdef SKY_LOOKDEV
global uniform float scene_t;
#endif
uniform sampler2D neb_tex : filter_linear, repeat_enable;   // no mips: a sky has no smooth derivative at the longitude wrap
uniform float has_neb = 0.0;
uniform float neb_gain = 1.0;
// Issue 4125: battle-only visible backdrop darkening (defaults to 1.0 so campaign map and cubemap IBL stay untouched).
uniform float space_gain = 1.0;
// Issue 4282: how bright the finished sky draws on screen. The reflection cubemap ignores it, so metal keeps the whole
// sky's sheen where the shipyard bay and the campaign map dim the picture behind it.
uniform float visible_gain = 1.0;
// Issue 4337 (Pilot A): gentle ~17% battle-only visible sky dim so weapon fire and HDR beams pop against space.
// Ignored in AT_CUBEMAP_PASS, Campaign Map, and Shipyard Bay (where space_gain == 1.0).
uniform float hero_sky_dim = 0.83;
uniform vec3 map_sun_dir = vec3(0.0, 0.0, -1.0);
uniform float map_saturation = 1.0;
uniform float map_heat = 0.0;
uniform float map_star_void = 0.0;
uniform vec3 mood_tint = vec3(1.0);   // issue 1272: a stop's mood on the sector's baked gas (defaults change nothing)
uniform float mood_mix = 0.0;
uniform float mood_gain = 1.0;
uniform float mood_dim = 0.0;
uniform float seed = 0.0;
uniform float star_k = 1.0;
uniform float star_floor = 0.15;   // E18/BD8: brightness of a star seen through the nebula body (0.0 in ST-B / RULEBOOK 10.11)
#ifdef SKY_LOOKDEV
uniform float star_style = 0.0;    // 0: legacy stars, 1: ST-B pinpoints with a wide magnitude range
uniform float star_px_scale = 1.0; // live 1080 / viewport_h scale (1.0 at 1080p, 0.5 at 4K)
uniform float gas_detail_k = 0.0;  // Fidelity upgrade 4: visible-pass high-frequency gas detail (0 on Low/cubemap)
uniform int gas_detail_octs = 1;
#endif
uniform vec3 band_n = vec3(0.0, 1.0, 0.0);
uniform float band = 0.6;
uniform vec4 lamp[6];
uniform vec3 lamp_col[6];
uniform vec3 sun_dir = vec3(0.45, 0.7, 0.55);
uniform vec3 reflection_sun_dir = vec3(0.45, 0.7, 0.55);
""" + LANDMARK_REFLECTIONS + """
uniform vec3 sun_col = vec3(1.0, 0.93, 0.82);
uniform float px = """ + ANGULAR_PIXEL_1080 + """;   // 1080-line angular size; the sky shader has no VIEWPORT_SIZE
uniform mat3 turn = mat3(1.0); // the battle's small turn of the whole sky
// the dead-star board's painted sky (R2: its backdrop; A3's 8K dead-star panorama, with its dim red dead sun where the
// key light comes from), under the gas; and how bright this sky's own sun is (none on the dead-star board)
uniform sampler2D pano : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float has_pano = 0.0;
uniform float sun_k = 1.0;
uniform float dawn = 0.0;
uniform vec3 dawn_dir = vec3(-0.6, 0.7, -0.2);
#ifdef SKY_LOOKDEV
// Fidelity upgrade 3: P1 spiral galaxy plate (cone-culled, sRGB emission + dust-only opacity alpha)
uniform float gal_enabled = 0.0;
uniform vec3 gal_dir = vec3(-0.38, -0.14, -0.91);
uniform vec3 gal_right = vec3(0.92, 0.05, -0.38);
uniform vec3 gal_up = vec3(0.01, 0.99, -0.15);
uniform float gal_half_w = 0.036;
uniform float gal_half_h = 0.018;
uniform float gal_cos_cone = 0.995;
uniform float gal_gain = 1.38;
uniform sampler2D gal_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 nebula_bank_dir = vec3(0.0, -0.4, -0.916515);
// Probe-only cubemap refresh instrumentation (0.0 in production; enables live AT_CUBEMAP_PASS refresh counting).
uniform float cubemap_probe_encode = 0.0;
uniform float cubemap_probe_rev = 0.0;
""" + HS.SKY_HOLLOW_SUN + """
#endif
""" + FLEET_REFLECTIONS + """

float sh31(vec3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
vec3 sh33(vec3 p) { p = fract(p * vec3(0.1031, 0.103, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }

// Exact small-angle distance between unit vectors: avoids float32 acos(dot) quantization rings and star shards.
float safe_ang(vec3 a, vec3 b) {
	return 2.0 * asin(min(length(a - b) * 0.5, 1.0));
}

#ifdef SKY_LOOKDEV
// Fast 3D value noise for visible-pass gas micro-detail (Fidelity upgrade 4).
float gas_vn3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	ivec3 ic = ivec3(i);
	return mix(
		mix(mix(sh31(vec3(ic)), sh31(vec3(ic + ivec3(1, 0, 0))), f.x),
			mix(sh31(vec3(ic + ivec3(0, 1, 0))), sh31(vec3(ic + ivec3(1, 1, 0))), f.x), f.y),
		mix(mix(sh31(vec3(ic + ivec3(0, 0, 1))), sh31(vec3(ic + ivec3(1, 0, 1))), f.x),
			mix(sh31(vec3(ic + ivec3(0, 1, 1))), sh31(vec3(ic + ivec3(1, 1, 1))), f.x), f.y),
		f.z);
}

// Different orthonormal frames keep the four octaves from sharing lattice planes.
vec3 preview_veil_field(vec3 p) {
	mat3 r0 = mat3(vec3(0.13333333, 0.93333333, -0.33333333), vec3(-0.66666667, 0.33333333, 0.66666667), vec3(0.73333333, 0.13333333, 0.66666667));
	mat3 r1 = mat3(vec3(0.66666667, 0.33333333, 0.66666667), vec3(-0.73333333, 0.13333333, 0.66666667), vec3(0.13333333, -0.93333333, 0.33333333));
	mat3 r2 = mat3(vec3(0.33333333, 0.13333333, -0.93333333), vec3(0.66666667, 0.66666667, 0.33333333), vec3(0.66666667, -0.73333333, 0.13333333));
	mat3 r3 = mat3(vec3(0.56521739, 0.78260870, -0.26086957), vec3(0.26086957, 0.13043478, 0.95652174), vec3(0.78260870, -0.60869565, -0.13043478));
	float fold = gas_vn3(r0 * p);
	float lace = gas_vn3(r1 * (p * 2.07 + vec3(3.5, -2.1, 7.1) + (fold - 0.5) * vec3(1.6, -1.0, 1.3)));
	float fine = gas_vn3(r2 * (p * 4.23 + vec3(6.2, 1.1, -4.6) + (lace - 0.5) * vec3(-1.2, 1.6, 1.1)));
	float grain = gas_vn3(r3 * (p * 8.81 + vec3(-2.5, 5.3, 2.9) + (fine - 0.5) * vec3(1.3, 1.4, -1.0)));
	float wisp = smoothstep(0.19, 0.81, fold * 0.48 + lace * 0.33 + fine * 0.19);
	float tint = smoothstep(0.20, 0.80, lace * 0.59 + fine * 0.31 + grain * 0.10);
	float dust = smoothstep(0.19, 0.81, (1.0 - fold) * 0.30 + lace * 0.33 + fine * 0.25 + grain * 0.12);
	return vec3(wisp, tint, dust);
}

// Broad, low-contrast folds tint and veil what's already in the baked nebula.
void preview_veil(vec3 d, float bank, float veil, float sun_light, float sun_shadow_r,
		out vec3 gas, out float trans) {
	vec3 p = d * 21.0 + vec3(seed * 0.13, 8.7, 4.3);
	vec3 field = preview_veil_field(p);
	veil *= mix(0.22, 1.0, field.x) * mix(0.62, 1.0, field.z);
	float body = bank + veil;
	trans = exp(-(0.11 + 0.34 * field.z) * (0.85 * bank + 0.82 * veil));
	vec3 tint = mix(vec3(0.027, 0.040, 0.059), vec3(0.052, 0.034, 0.047), 0.17 + 0.65 * field.y);
	gas = tint * body * (0.16 + 0.50 * field.x) * mix(0.72, 1.0, trans);
	if (sun_light > 0.0) {
		// Patchy dust veils the outer glow. Fade its extinction out across the
		// photon ring and inner disc so foreground folds cannot notch the hot core.
		float lane = smoothstep(0.43, 0.73, field.z);
		float outer_dust = smoothstep(1.15, 2.05, sun_shadow_r);
		trans *= exp(-(0.075 + 0.72 * lane) * sun_light * outer_dust);
		float scatter = (0.08 + 0.92 * field.x) * (1.0 - 0.66 * lane);
		gas += vec3(0.054, 0.023, 0.0095) * scatter * sun_light * smoothstep(1.03, 1.75, sun_shadow_r);
	}
}

#endif

vec3 temp_col(float h) {
	// blue-white to white to yellow to orange-red, most stars white to yellow
	vec3 a = vec3(0.68, 0.78, 1.0);
	vec3 b = vec3(1.0, 0.97, 0.92);
	vec3 c = vec3(1.0, 0.82, 0.58);
	vec3 e = vec3(1.0, 0.6, 0.42);
	return h < 0.25 ? mix(a, b, h / 0.25) : (h < 0.75 ? mix(b, c, (h - 0.25) / 0.5) : mix(c, e, (h - 0.75) / 0.25));
}

#ifdef SKY_LOOKDEV
vec3 temp_col_stb(float h) {
	// Grounded B/A/F/G/K/M spectral spread for ST-B: crisp ice-blue through pure white and solar gold to rare amber-red.
	vec3 b_star = vec3(0.74, 0.86, 1.00);
	vec3 a_star = vec3(0.95, 0.97, 1.00);
	vec3 g_star = vec3(1.00, 0.89, 0.66);
	vec3 k_star = vec3(1.00, 0.79, 0.56);
	vec3 m_star = vec3(1.00, 0.65, 0.43);
	if (h < 0.22) return mix(b_star, a_star, h / 0.22);
	if (h < 0.62) return mix(a_star, g_star, (h - 0.22) / 0.40);
	if (h < 0.90) return mix(g_star, k_star, (h - 0.62) / 0.28);
	return mix(k_star, m_star, (h - 0.90) / 0.10);
}

#endif

// one layer of stars: one candidate per cell of a 3D grid laid over the sphere; a star is kept if its hash clears thr
vec3 star_layer(vec3 d, float scale, float thr, float gain, float dens) {
	vec3 p = d * scale;
	vec3 base = floor(p - 0.5);
	vec3 acc = vec3(0.0);
#ifdef SKY_LOOKDEV
	float spx = px * star_px_scale;
#endif
	for (int i = 0; i < 8; i++) {
		vec3 cell = base + vec3(float(i & 1), float((i >> 1) & 1), float((i >> 2) & 1));
		vec3 h = sh33(cell + seed);
		if (h.x < thr - dens) continue;
		vec3 sp = normalize(cell + 0.25 + h.zyx * 0.5);
		float ang = safe_ang(sp, d);
		float u_mag = clamp((h.x - (thr - dens)) / max(1.0 - thr + dens, 1e-4), 0.0, 1.0);
#ifdef SKY_LOOKDEV
		if (star_style < 0.5)
#endif
		{
			float m = pow(u_mag, 3.0);
			float sig = px * (0.65 + 0.9 * m);
			acc += temp_col(sh31(cell * 1.7 + 3.0)) * exp(-ang * ang / (sig * sig)) * gain * (0.15 + 2.6 * m);
		}
#ifdef SKY_LOOKDEV
		else {
			float m = pow(u_mag, 5.0);
			float sig_c = spx * (0.49 + 0.18 * m);
			float core = exp(-ang * ang / (sig_c * sig_c));
			float shoulder = 0.032 * m * m * exp(-ang * ang / (1.75 * spx * spx));
			vec3 sc = temp_col_stb(sh31(cell * 1.7 + 3.0));
			float lum = gain * (0.054 + 3.4 * m);
			// Smoothly hand off the footprint at the boundary of the eight-cell search.
			vec3 edge = vec3(1.0) - abs(p - cell - 0.5);
			float neighbourhood = smoothstep(0.0, 0.20, min(edge.x, min(edge.y, edge.z)));
			acc += sc * (core + shoulder) * lum * neighbourhood;
		}
#endif
	}
	return acc;
}

void sky() {
	vec3 d = turn * EYEDIR;
	vec3 d_sample = d;
#ifdef SKY_LOOKDEV
	float spx = px * star_px_scale;
	vec3 hs_col = vec3(0.0);
	float hs_bg_trans = 1.0;
	float hs_light = 0.0;
	float hs_shadow_r = 0.0;
	bool hs_warp = false;

	// Fidelity upgrade 1 & 6: Cone-culled Hollow Sun sky-shader layer (geodesic on High/Max, analytic on Low/cubemap)
	if (hs_enabled > 0.5 && dot(d, hs_dir) > hs_cos_cone) {
		vec2 hq = vec2(dot(d, hs_right), dot(d, hs_up));
		float h_radius = length(hq) / hs_cone_extent();
		float disc_r = length(hq / max(hs_disc_extent, vec2(1e-5)));
		float theta_shadow = hs_ang / max(hs_r_out, 1.0);
		float disc_t = AT_CUBEMAP_PASS ? 0.0 : (hs_spin_offset + scene_t * hs_spin_speed);
		hs_shadow_r = length(hq) / max(theta_shadow, 1e-5);
		// Gas and point stars share the same source ray. Foreground dust is not deflected.
		if (!AT_CUBEMAP_PASS && hs_lensing > 0.5) {
			d_sample = hs_background_ray(d, h_radius, hs_shadow_r);
			hs_warp = true;
		}
		if (disc_r < 1.0) {
			if (AT_CUBEMAP_PASS || hs_quality <= 0) {
				hs_eval_analytic(hq, theta_shadow, spx, disc_t, AT_CUBEMAP_PASS, hs_col, hs_bg_trans);
			} else if (h_radius < HS_OUTER_FADE_END) {
				hs_eval_geodesic(hq, theta_shadow, spx, disc_t, hs_col, hs_bg_trans);
			}
			float disc_edge = 1.0 - smoothstep(0.88, 1.0, disc_r);
			hs_col *= disc_edge;
			hs_bg_trans = mix(1.0, hs_bg_trans, disc_edge);
		}
		if (!AT_CUBEMAP_PASS) {
			// Scatter around the disc. Its coverage preserves the shadow and dust lanes.
			hs_light = hs_scattered_light(h_radius, hs_shadow_r, hq.x / max(length(hq), 1e-5)) * hs_bg_trans;
		}
	}

	// P1 is outside the Sun cone. Sample its own bearing, never the Sun's ray.
	vec3 gal_col = vec3(0.0);
	float gal_dust = 0.0;
	float fore_dust = 0.0;
	if (gal_enabled > 0.5 && dot(d, gal_dir) > gal_cos_cone) {
		vec2 guv = vec2(dot(d, gal_right) / max(gal_half_w, 1e-4), -dot(d, gal_up) / max(gal_half_h, 1e-4)) * 0.5 + 0.5;
		float fray = 1.0;
		if (!AT_CUBEMAP_PASS) {
			// Sample a world-space field, so wisps continue across the plate instead of rotating with it.
			vec3 p = d * 23.0 + vec3(seed * 0.13, 8.7, 4.3);
			float wisp = gas_vn3(p.zxy * vec3(0.52, 1.50, 0.80));
			float grain = gas_vn3(p.yxz * 2.17 + vec3(4.7, 8.3, 2.4));
			float rim = smoothstep(0.18, 0.53, length(guv - 0.5));
			// A small warp only: a big one pushed samples onto the plate's clamped edge (issue 3120).
			guv += vec2(wisp - 0.5, grain - 0.5) * (0.025 * rim * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0))));
			fray = mix(1.0, mix(0.24, 1.0, smoothstep(0.23, 0.80, 0.64 * wisp + 0.36 * grain)), rim);
			float lane = gas_vn3(p.xzy * vec3(0.44, 2.55, 0.69) + vec3(7.1, 3.2, -2.0) + wisp * 0.65);
			float region = smoothstep(gal_cos_cone, mix(gal_cos_cone, 1.0, 0.70), dot(d, gal_dir));
			fore_dust = 0.46 * smoothstep(0.54, 0.86, lane * 0.77 + grain * 0.23) * region;
		}
		// Elliptical edge, never a box: the plate itself is black past 0.90 of its inscribed ellipse,
		// so this only guards the warp. Linear light, no curve: a pow() below 1 lifted the faint
		// halo into a visible rectangle (issue 3120). Only the bright core gets a gentle lift.
		float radial_mask = fray * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0)));
		if (radial_mask > 0.0) {
			vec4 gs = AT_CUBEMAP_PASS ? textureLod(gal_tex, guv, 2.0) : texture(gal_tex, guv);
			float core_lift = 1.0 + 0.45 * smoothstep(0.25, 0.95, max(gs.r, max(gs.g, gs.b)));
			gal_dust = gs.a * radial_mask;
			gal_col = max(gs.rgb, vec3(0.0)) * gal_gain * core_lift * radial_mask * (1.0 - 0.50 * gal_dust);
		}
	}

#endif

	vec3 col = vec3(0.0);
	float T = 1.0;
	float sky_space_gain = AT_CUBEMAP_PASS ? 1.0 : space_gain;
	if (has_pano > 0.5) {
		// the painting as the old battle sky drew it (battle.gd: x0.8, capped), the gas over it
		vec2 pano_uv = SKY_COORDS;
#ifdef SKY_LOOKDEV
		if (hs_warp) {
			vec3 a = EYEDIR;
			vec3 b = transpose(turn) * d_sample;
			float delta_az = atan(b.x * a.z - b.z * a.x, dot(b.xz, a.xz));
			pano_uv += vec2(delta_az / 6.28318530718,
				(asin(clamp(a.y, -1.0, 1.0)) - asin(clamp(b.y, -1.0, 1.0))) / 3.14159265359);
		}
#endif
		vec3 painted = textureLod(pano, pano_uv, 4.5).rgb;
#ifdef SKY_LOOKDEV
		// The A3 panorama has a painted red disc at this UV. Keep its gas and
		// dust, but remove the duplicate when the physical sky Sun is active.
		vec2 old_sun = vec2(0.391, 0.253);
		float replace_disc = 1.0 - smoothstep(0.021, 0.045, length((pano_uv - old_sun) * vec2(2.0, 1.0)));
		if (hs_enabled > 0.5 && replace_disc > 0.0) {
			vec2 shift = vec2(0.025, 0.0);
			vec3 adjacent = 0.5 * (textureLod(pano, pano_uv - shift, 5.5).rgb + textureLod(pano, pano_uv + shift, 5.5).rgb);
			painted = mix(painted, adjacent, replace_disc);
		}
#endif
		col = min(painted * 0.9, vec3(0.6));
	}
	if (has_neb > 0.5) {
		vec2 uv = vec2(atan(d_sample.x, -d_sample.z) / 6.28318530718 + 0.5, atan(length(d_sample.xz), d_sample.y) / 3.14159265359);
		vec4 t = texture(neb_tex, uv);
		vec3 g = pow(max(t.rgb, vec3(0.0)), vec3(2.2)) * neb_gain * mood_gain;
#ifdef SKY_LOOKDEV
		if (star_style >= 0.5 && !AT_CUBEMAP_PASS) {
			g *= 1.16; // Raise the far sky alone, before dust and Sun compositing.
		}
		// Light falls on gas that is already there, not on a circular overlay in empty sky.
		float gas_lum = dot(g, vec3(0.299, 0.587, 0.114));
		g += hs_light * min(gas_lum, 0.09) * vec3(1.10, 0.43, 0.12);
		// Fidelity upgrade 4: visible-pass procedural gas detail (restores 4K crispness without bigger bake)
		if (!AT_CUBEMAP_PASS && gas_detail_k > 0.001) {
			float gmask = smoothstep(0.012, 0.14, gas_lum);
			if (gmask > 0.001) {
				float n1 = gas_vn3(d_sample * 34.0 + seed * 0.17) - 0.5;
				float det = n1;
				if (gas_detail_octs > 1) {
					float n2 = gas_vn3(d_sample * 74.0 + vec3(7.3, seed * 0.29, 3.1)) - 0.5;
					det = n1 * 0.65 + n2 * 0.55;
				}
				g *= max(1.0 + det * gas_detail_k * 2.0 * gmask, 0.25);
			}
		}
#endif
		g = mix(g, mood_tint * dot(g, vec3(0.3, 0.59, 0.11)) * 1.7, mood_mix);
		col += g * (1.0 - mood_dim) * sky_space_gain;
		T = t.a * (1.0 - mood_dim * 0.6);
	}
	float near_sun = pow(max(dot(EYEDIR, map_sun_dir), 0.0), 20.0);
	col = mix(vec3(dot(col, vec3(0.2126, 0.7152, 0.0722))), col, map_saturation);
	col *= mix(1.0, near_sun, map_heat);
	col += vec3(0.018, 0.004, 0.001) * near_sun * map_heat;

#ifdef SKY_LOOKDEV
	// P1 is behind the baked dust and the near veil, not pasted over the baked gas.
	vec3 near_gas = vec3(0.0);
	float near_trans = 1.0;
	if (!AT_CUBEMAP_PASS && has_neb > 0.5 && gas_detail_k > 0.001) {
		float bank = smoothstep(0.970296, 0.996195, dot(d, nebula_bank_dir)); // 14..5 degrees
		float veil = smoothstep(0.978148, 0.996195, dot(d, gal_dir)) * 0.52; // 12..5 degrees
		if (bank + veil + hs_light > 0.0) {
			// Foreground atmosphere and dust follow the camera ray, not the lensed ray.
			preview_veil(d, bank, veil, hs_light, hs_shadow_r, near_gas, near_trans);
			near_gas *= sky_space_gain;
		}
	}
	float gal_pass = AT_CUBEMAP_PASS ? 0.45 : (space_gain < 0.999 ? 0.80 : 1.0);
	float through_bake = mix(0.30, 1.0, clamp(T, 0.0, 1.0));
	// Blend the outskirts into the same gas that covers them. Preserve the ivory bulge.
	if (gal_dust > 0.0 || max(gal_col.r, max(gal_col.g, gal_col.b)) > 0.0) {
		vec3 local_gas = col + near_gas;
		float gas_peak = max(local_gas.r, max(local_gas.g, local_gas.b));
		vec3 gas_tint = mix(vec3(0.79, 0.68, 0.76), local_gas / max(gas_peak, 0.01), smoothstep(0.012, 0.055, gas_peak));
		float gas_mix = 0.36 * (1.0 - smoothstep(0.12, 0.85, gal_col.r));
		col = col * (1.0 - 0.50 * gal_dust * gal_pass)
			+ gal_col * mix(vec3(1.0), gas_tint, gas_mix) * through_bake * gal_pass;
	}
#endif

	if (!AT_CUBEMAP_PASS && space_gain < 0.999) {
		col = col * col / (col + 0.004);
	}
	if (!AT_CUBEMAP_PASS) {
		float y = dot(d_sample, band_n);
		float yb = y / 0.25;   // signed: square by hand, never pow() (undefined for a negative base)
		float bd = exp(-yb * yb) * band;
		vec3 st;
		float gal_star_trans = 1.0;
#ifdef SKY_LOOKDEV
		gal_star_trans = 1.0 - 0.35 * gal_dust;
		if (star_style >= 0.5) {
			// Budget the actual star centres, not just their brightness. Two sparse
			// shells give about 400 in a 45-degree 16:9 view along the galactic band.
			st = star_layer(d_sample, 48.0, 0.965, 1.0, bd * 0.010)
				+ star_layer(d_sample, 96.0, 0.988, 0.65, bd * 0.006);
			st *= 1.0 + 0.38 * bd;
			// The isolated ST-B field already meets its budget. Lift faint peaks in
			// the composite so subpixel stars survive the gas and sheet downsampling.
			// Transmittance still goes to zero in opaque dust.
			st *= 1.0 + 0.48 * has_neb;
		} else
#endif
		{
			st = star_layer(d_sample, 120.0, 0.955, 1.0, bd * 0.03)
				+ star_layer(d_sample, 300.0, 0.985, 0.55, bd * 0.012)
				+ star_layer(d_sample, 650.0, 0.994, 0.35, bd * 0.004);
		}
		// P1 is behind the foreground star field. Only optical dust, not emission, dims the stars.
		col += st * (1.0 - map_star_void * near_sun) * gal_star_trans * star_k * star_dim * mix(star_floor, 1.0, T) * (1.0 - 0.6 * has_pano);
		// the stars inside the gas, with halos (precision-fixed safe_ang; tightened PSF under ST-B)
		for (int k = 0; k < 6; k++) {
			if (lamp[k].w <= 0.0) continue;
			vec3 ld = normalize(lamp[k].xyz);
			float a = safe_ang(d_sample, ld);
#ifdef SKY_LOOKDEV
			if (star_style < 0.5)
#endif
			{
				col += lamp_col[k] * lamp[k].w * star_dim * (exp(-a * a / (px * px * 2.2)) * 5.0 + exp(-a * a / 0.00006) * 0.25 + 0.0006 / (0.0004 + a * a) * 0.08);
			}
#ifdef SKY_LOOKDEV
			else {
				float a_px = a / spx;
				float lc = 3.6 * exp(-a_px * a_px / 0.54) + 0.11 * exp(-a_px * a_px / 1.8);
				col += lamp_col[k] * lamp[k].w * star_dim * lc;
			}
#endif
		}
		// the sun the key light comes from (suppressed when the Hollow Sun takes its visual role)
		float active_sun_k = sun_k;
#ifdef SKY_LOOKDEV
		if (hs_enabled > 0.5) active_sun_k = 0.0;
#endif
		if (active_sun_k > 0.001) {
			float sa = safe_ang(EYEDIR, normalize(sun_dir));
			col += active_sun_k * sun_col * (smoothstep(0.012, 0.009, sa) * 30.0 + exp(-sa * sa / 0.0012) * 1.2 + 0.002 / (0.001 + sa * sa) * 0.12);
		}
	}

#ifdef SKY_LOOKDEV
	// Composite the disc/shadow over the bent background, then let unbent foreground dust veil it.
	if (hs_enabled > 0.5) {
		col = col * hs_bg_trans + hs_col;
	}
	col = col * near_trans * (1.0 - fore_dust) + near_gas;
	if (!AT_CUBEMAP_PASS && hs_bg_trans < 1.0) {
		// Zero-mean blue noise on the emitted light. No floor on the ink-black shadow.
		float bn = texture(hs_dither_tex, SCREEN_UV * hs_dither_tiles).r - 0.5;
		col += vec3(bn * 0.0015 * smoothstep(0.0, 0.12, max(hs_col.r, max(hs_col.g, hs_col.b))));
	}

#endif

	// A broad warm halo in the new sun's direction. Zero keeps every normal battle exactly as before.
	float catch_light = pow(max(0.0, 0.5 + 0.5 * dot(EYEDIR, normalize(dawn_dir))), 2.0);
	col = mix(col, col * vec3(1.18, 1.03, 0.84), dawn * 0.55);
	col += vec3(0.10, 0.047, 0.016) * catch_light * dawn;
	if (AT_CUBEMAP_PASS && fleet_reflections) {
		col = landmark_reflections(col, EYEDIR);   // issue 3062: the real sky, the planet and the disc, before the lobes
		col += fleet_reflection_gradient(EYEDIR, normalize(reflection_sun_dir));
		if (studio_enabled) col += studio_reflection(EYEDIR);
	}
	if (!AT_CUBEMAP_PASS && space_gain < 0.999) {
		col *= hero_sky_dim;
	}
#ifdef SKY_LOOKDEV
	if (!AT_CUBEMAP_PASS) {
		// Subtle triangular dither in dark linear space to prevent residual 8-bit display banding at x12 contrast
		vec3 dp = floor(EYEDIR * 4096.0);
		float tn = (sh31(dp + 1.3) + sh31(dp * 1.7 + 9.1) - 1.0) * 0.00035;
		col = max(col + vec3(tn), vec3(0.0));
	} else if (cubemap_probe_encode > 0.5) {
		// Probe-only diagnostic: encodes live scene_t into R and real SKY pass luminance into G so the
		// capture harness counts actual AT_CUBEMAP_PASS executions on the real SKY shader without swapping shaders.
		float real_lum = clamp(dot(col, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
		col = vec3(clamp(scene_t * 0.035 + max(cubemap_probe_rev, 0.0), 0.0, 1.0), real_lum, 0.15);
		// Keep the revision uniform live so changing it dirties this material without changing the readout.
		col.b += cubemap_probe_rev * 1e-6;
	}
#endif
	COLOR = col * (AT_CUBEMAP_PASS ? 1.0 : visible_gain);
}
"""


static func _replace_sky_once(code: String, old: String, rep: String) -> String:
	var pos := code.find(old)
	if pos < 0 or code.find(old, pos + old.length()) >= 0:
		push_error("world_sky._build_sky_preview: missing or non-unique anchor: " + old.get_slice("\n", 0))
		return code
	return code.substr(0, pos) + rep + code.substr(pos + old.length())


# Issue 3114 Run 2/3: isolate campaign-map-only deep-space cohesion, per-sector sky orientation
# (map_neb_rot, d_neb, map_plane_n) and map-local clock strictly to SKY_PREVIEW so production
# SKY and SKY_BODY remain byte-for-byte untouched.
static func _build_sky_preview() -> String:
	var code := SKY_HEADER + "#define SKY_LOOKDEV\n" + SKY_BODY
	code = _replace_sky_once(
		code,
		"uniform float cubemap_probe_rev = 0.0;",
		"""uniform float cubemap_probe_rev = 0.0;
// Issue 3114 Run 2/3: campaign-map-only deep-space cohesion and per-sector sky orientation (defaults keep battle skies bit-for-bit untouched).
uniform float map_cohesion = 0.0;
uniform float map_sun_glow = 0.0;
uniform float map_gal_soft = 0.0;
uniform vec3 map_neb_c1 = vec3(0.0);
uniform vec3 map_neb_c2 = vec3(0.0);
uniform vec3 map_neb_c3 = vec3(0.0);
uniform mat3 map_neb_rot = mat3(1.0);
uniform vec4 map_plane_n = vec4(0.0);
uniform float map_plane_width = 0.16;
uniform float use_local_t = 0.0;
uniform float local_t = 0.0;"""
	)
	code = _replace_sky_once(
		code,
		"\t\tgas += vec3(0.054, 0.023, 0.0095) * scatter * sun_light * smoothstep(1.03, 1.75, sun_shadow_r);\n\t}\n}",
		"""\t\tgas += vec3(0.054, 0.023, 0.0095) * scatter * sun_light * smoothstep(1.03, 1.75, sun_shadow_r);
	}
}

vec2 sky_neb_uv(vec3 dir) {
	return vec2(
		atan(dir.x, -dir.z) / 6.28318530718 + 0.5,
		clamp(atan(length(dir.xz), dir.y) / 3.14159265359, 0.002, 0.998)
	);
}

// Broad multi-tap sample of the sector's already-baked nebula and dust map (neb_tex).
vec4 sample_neb_blur(vec3 dir, float spread) {
	vec3 ref_axis = abs(dir.y) < 0.92 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 t1 = normalize(cross(ref_axis, dir));
	vec3 t2 = cross(dir, t1);
	vec4 s0 = textureLod(neb_tex, sky_neb_uv(normalize(dir + (t1 + t2) * spread)), 0.0);
	vec4 s1 = textureLod(neb_tex, sky_neb_uv(normalize(dir + (t1 - t2) * spread)), 0.0);
	vec4 s2 = textureLod(neb_tex, sky_neb_uv(normalize(dir + (-t1 + t2) * spread)), 0.0);
	vec4 s3 = textureLod(neb_tex, sky_neb_uv(normalize(dir + (-t1 - t2) * spread)), 0.0);
	return (s0 + s1 + s2 + s3) * 0.25;
}

// Issue 3114 Run 2: continuous deep-space nebula bridge and warm Hollow Sun dust scatter for the campaign map,
// driven solely from blurred spherical samples of the sector's baked SKY-C nebula and dust panorama (neb_tex).
// Defaults (map_cohesion = 0, map_sun_glow = 0) short-circuit immediately so battle skies stay bit-for-bit unchanged.
void map_sky_atmosphere(vec3 d, vec3 eye_dir, float existing_gas_lum,
		out vec3 bridge_gas, out vec3 sun_scatter, out float dust_veil) {
	bridge_gas = vec3(0.0);
	sun_scatter = vec3(0.0);
	dust_veil = 0.0;
	if ((map_cohesion <= 0.001 && map_sun_glow <= 0.001) || has_neb <= 0.5) {
		return;
	}
	float sdir_len = length(map_sun_dir);
	vec3 sdir = sdir_len > 1e-4 ? (map_sun_dir / sdir_len) : vec3(0.0, 0.0, -1.0);
	float gdir_len = length(gal_dir);
	vec3 gdir = gdir_len > 1e-4 ? (gal_dir / gdir_len) : vec3(0.0, 0.0, -1.0);

	// Orthonormal 3D sphere rotations reproject the downward map view across the baked equatorial
	// nebula and galactic-band regions of neb_tex with zero seams and zero procedural noise.
	mat3 rot_bridge = mat3(
		vec3(0.61566148, 0.0, -0.78801075),
		vec3(0.48514787, 0.78801075, 0.37903905),
		vec3(0.62096095, -0.61566148, 0.48514787)
	);
	mat3 rot_dust = mat3(
		vec3(0.37460659, 0.0, 0.92718385),
		vec3(-0.73063084, 0.61566148, 0.29519402),
		vec3(-0.57083138, -0.78801075, 0.23063084)
	);
	vec4 neb_local = sample_neb_blur(d, 0.085);
	vec4 neb_bridge = sample_neb_blur(rot_bridge * d, 0.115);
	vec4 neb_dust = sample_neb_blur(rot_dust * d, 0.135);

	vec3 lin_local = pow(max(neb_local.rgb, vec3(0.0)), vec3(2.2)) * neb_gain;
	vec3 lin_bridge = pow(max(neb_bridge.rgb, vec3(0.0)), vec3(2.2)) * neb_gain;
	vec3 baked_gas = lin_local * 0.52 + lin_bridge * 0.48;
	float local_wisp = clamp(dot(neb_local.rgb, vec3(0.299, 0.587, 0.114)) * 2.4, 0.0, 1.0);
	float bridge_wisp = clamp(dot(neb_bridge.rgb, vec3(0.299, 0.587, 0.114)) * 2.6, 0.0, 1.0);
	float dust_wisp = clamp(dot(neb_dust.rgb, vec3(0.299, 0.587, 0.114)) * 2.4, 0.0, 1.0);
	float wisp = clamp(local_wisp * 0.42 + bridge_wisp * 0.38 + dust_wisp * 0.20, 0.0, 1.0);
	float dust_raw = clamp((1.0 - neb_local.a) * 0.45 + (1.0 - neb_bridge.a) * 0.30 + (1.0 - neb_dust.a) * 0.25, 0.0, 1.0);
	float dust = smoothstep(0.12, 0.68, dust_raw);
	float baked_medium = clamp(wisp * 0.85 + dust_raw * 0.55, 0.0, 1.0);

	if (map_cohesion > 0.001) {
		vec3 plane_axis = map_plane_n.xyz;
		float axis_len = length(plane_axis);
		float plane_off = map_plane_n.w;
		if (axis_len <= 1e-4) {
			plane_axis = cross(gdir, sdir);
			axis_len = length(plane_axis);
			plane_off = 0.0;
		}
		float band_w = 0.55;
		if (axis_len > 1e-4) {
			float dist_plane = abs(dot(eye_dir, plane_axis / axis_len) - plane_off);
			float plane_env = exp(-(dist_plane * dist_plane) / max(map_plane_width, 0.04));
			band_w = 0.24 + 0.76 * plane_env;
		}
		float void_fill = mix(1.0, 0.26, smoothstep(0.015, 0.085, existing_gas_lum));
		float baked_peak = max(baked_gas.r, max(baked_gas.g, baked_gas.b));
		vec3 baked_chroma = baked_peak > 0.002 ? (baked_gas / baked_peak) : vec3(0.45, 0.55, 0.78);
		vec3 neb_col = max(mix(map_neb_c2, map_neb_c1, smoothstep(0.16, 0.74, bridge_wisp)), vec3(0.05, 0.06, 0.10));
		neb_col = mix(neb_col, max(map_neb_c3, neb_col), smoothstep(0.55, 0.90, local_wisp) * 0.22);
		neb_col = mix(neb_col, baked_chroma * max(max(neb_col.r, max(neb_col.g, neb_col.b)), 0.18), 0.45);
		float body = smoothstep(0.08, 0.80, wisp) * band_w * (1.0 - 0.65 * dust);
		float mist_floor = smoothstep(0.02, 0.35, baked_medium) * band_w;
		bridge_gas = (baked_gas * 0.26 * band_w + neb_col * (0.010 * mist_floor + 0.038 * body)) * void_fill * map_cohesion;
		dust_veil = dust * 0.26 * map_cohesion * band_w;
	}

	if (map_sun_glow > 0.001) {
		float sang = safe_ang(eye_dir, sdir);
		float inner = exp(-(sang * sang) / 0.0095);
		float mid = exp(-sang / 0.175);
		float broad = exp(-sang / 0.42);
		float core_clear = smoothstep(0.012, 0.038, sang);
		float medium_mask = smoothstep(0.02, 0.32, baked_medium);
		float cloud_mod = medium_mask * (0.34 + 0.66 * wisp) * (1.0 - 0.52 * dust);
		vec3 warm_core = vec3(1.0, 0.56, 0.22);
		vec3 warm_outer = mix(vec3(0.68, 0.27, 0.10), max(map_neb_c1, vec3(0.12, 0.07, 0.05)), 0.42);
		vec3 scatter = warm_core * inner * (0.12 + 0.14 * wisp) * medium_mask * core_clear
			+ warm_outer * mid * cloud_mod * 0.105
			+ mix(map_neb_c3 * 0.45, warm_outer, 0.55) * broad * medium_mask * (0.28 + 0.72 * wisp) * (1.0 - 0.45 * dust) * 0.036;
		float baked_gas_lum = dot(baked_gas, vec3(0.299, 0.587, 0.114));
		float gas_catch = min(existing_gas_lum + baked_gas_lum * 0.45, 0.09) * (mid * 0.95 + broad * 0.45);
		scatter += vec3(1.05, 0.46, 0.15) * gas_catch;
		sun_scatter = scatter * map_sun_glow;
	}
}"""
	)
	code = _replace_sky_once(
		code,
		"\t\tfloat disc_t = AT_CUBEMAP_PASS ? 0.0 : (hs_spin_offset + scene_t * hs_spin_speed);",
		"""\t\tfloat disc_t = AT_CUBEMAP_PASS ? 0.0 : (hs_spin_offset + scene_t * hs_spin_speed);
		if (!AT_CUBEMAP_PASS && use_local_t > 0.5) {
			disc_t = hs_spin_offset + local_t * hs_spin_speed;
		}
		disc_t = mod(disc_t, 6.28318530718);"""
	)
	code = _replace_sky_once(
		code,
		"""\t\tfloat radial_mask = fray * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0)));
		if (radial_mask > 0.0) {
			vec4 gs = AT_CUBEMAP_PASS ? textureLod(gal_tex, guv, 2.0) : texture(gal_tex, guv);
			float core_lift = 1.0 + 0.45 * smoothstep(0.25, 0.95, max(gs.r, max(gs.g, gs.b)));""",
		"""\t\tfloat radial_mask = fray * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0)));
		if (!AT_CUBEMAP_PASS && map_gal_soft > 0.001) {
			float r_gal = length((guv - 0.5) * 2.0);
			radial_mask *= mix(1.0, 1.0 - smoothstep(0.32, 0.92, r_gal), map_gal_soft * 0.78);
		}
		if (radial_mask > 0.0) {
			vec4 gs = AT_CUBEMAP_PASS ? textureLod(gal_tex, guv, 2.0) : texture(gal_tex, guv);
			if (!AT_CUBEMAP_PASS && map_gal_soft > 0.001) {
				gs = mix(gs, textureLod(gal_tex, guv, 1.25), map_gal_soft * 0.72);
			}
			float core_lift = 1.0 + 0.45 * (1.0 - 0.75 * map_gal_soft) * smoothstep(0.25, 0.95, max(gs.r, max(gs.g, gs.b)));"""
	)
	code = _replace_sky_once(
		code,
		"""\tif (has_neb > 0.5) {
		vec2 uv = vec2(atan(d_sample.x, -d_sample.z) / 6.28318530718 + 0.5, atan(length(d_sample.xz), d_sample.y) / 3.14159265359);""",
		"""\tvec3 d_neb = d_sample;
	if (map_cohesion > 0.001 || map_sun_glow > 0.001) {
		d_neb = normalize(map_neb_rot * d_sample);
	}
	if (has_neb > 0.5) {
		vec2 uv = vec2(atan(d_neb.x, -d_neb.z) / 6.28318530718 + 0.5, atan(length(d_neb.xz), d_neb.y) / 3.14159265359);"""
	)
	code = _replace_sky_once(
		code,
		"""\t\t\t\tfloat n1 = gas_vn3(d_sample * 34.0 + seed * 0.17) - 0.5;
				float det = n1;
				if (gas_detail_octs > 1) {
					float n2 = gas_vn3(d_sample * 74.0 + vec3(7.3, seed * 0.29, 3.1)) - 0.5;""",
		"""\t\t\t\tfloat n1 = gas_vn3(d_neb * 34.0 + seed * 0.17) - 0.5;
				float det = n1;
				if (gas_detail_octs > 1) {
					float n2 = gas_vn3(d_neb * 74.0 + vec3(7.3, seed * 0.29, 3.1)) - 0.5;"""
	)
	code = _replace_sky_once(
		code,
		"""\tfloat gal_pass = AT_CUBEMAP_PASS ? 0.45 : (space_gain < 0.999 ? 0.80 : 1.0);
	float through_bake = mix(0.30, 1.0, clamp(T, 0.0, 1.0));
	// Blend the outskirts into the same gas that covers them. Preserve the ivory bulge.
	if (gal_dust > 0.0 || max(gal_col.r, max(gal_col.g, gal_col.b)) > 0.0) {
		vec3 local_gas = col + near_gas;
		float gas_peak = max(local_gas.r, max(local_gas.g, local_gas.b));
		vec3 gas_tint = mix(vec3(0.79, 0.68, 0.76), local_gas / max(gas_peak, 0.01), smoothstep(0.012, 0.055, gas_peak));
		float gas_mix = 0.36 * (1.0 - smoothstep(0.12, 0.85, gal_col.r));
		col = col * (1.0 - 0.50 * gal_dust * gal_pass)
			+ gal_col * mix(vec3(1.0), gas_tint, gas_mix) * through_bake * gal_pass;
	}""",
		"""\tvec3 map_bridge_gas = vec3(0.0);
	vec3 map_sun_scatter = vec3(0.0);
	float map_dust_veil = 0.0;
	if (!AT_CUBEMAP_PASS && (map_cohesion > 0.001 || map_sun_glow > 0.001)) {
		float cur_gas_lum = dot(col, vec3(0.299, 0.587, 0.114));
		map_sky_atmosphere(d_neb, EYEDIR, cur_gas_lum, map_bridge_gas, map_sun_scatter, map_dust_veil);
		col += map_bridge_gas;
	}
	float gal_pass = AT_CUBEMAP_PASS ? 0.45 : (space_gain < 0.999 ? 0.80 : 1.0);
	float through_bake = mix(0.30, 1.0, clamp(T, 0.0, 1.0));
	// Blend the outskirts into the same gas that covers them. Preserve the ivory bulge.
	if (gal_dust > 0.0 || max(gal_col.r, max(gal_col.g, gal_col.b)) > 0.0) {
		vec3 local_gas = col + near_gas;
		float gas_peak = max(local_gas.r, max(local_gas.g, local_gas.b));
		vec3 gas_tint = mix(vec3(0.79, 0.68, 0.76), local_gas / max(gas_peak, 0.01), smoothstep(0.012, 0.055, gas_peak));
		float gas_mix = 0.36 * (1.0 - smoothstep(0.12, 0.85, gal_col.r));
		vec3 gal_emit = gal_col;
		float gal_veil = 1.0;
		if (!AT_CUBEMAP_PASS && map_gal_soft > 0.001) {
			vec3 sector_amb = mix(map_neb_c2, map_neb_c1, 0.55);
			float amb_peak = max(sector_amb.r, max(sector_amb.g, sector_amb.b));
			vec3 sector_tint = amb_peak > 0.01 ? (sector_amb / amb_peak) : gas_tint;
			gas_tint = mix(gas_tint, mix(gas_tint, sector_tint, 0.55), map_gal_soft);
			float gal_lum = dot(gal_emit, vec3(0.299, 0.587, 0.114));
			gas_mix = mix(gas_mix, mix(0.74, 0.28, smoothstep(0.06, 0.48, gal_lum)), map_gal_soft);
			gal_emit = gal_emit / (vec3(1.0) + gal_emit * (0.45 * map_gal_soft));
			gal_veil = 1.0 - map_dust_veil * 0.65;
		}
		col = col * (1.0 - 0.50 * gal_dust * gal_pass)
			+ gal_emit * mix(vec3(1.0), gas_tint, gas_mix) * through_bake * gal_veil * gal_pass;
	}"""
	)
	code = _replace_sky_once(
		code,
		"\tif (!AT_CUBEMAP_PASS) {\n\t\tfloat y = dot(d_sample, band_n);",
		"\tif (!AT_CUBEMAP_PASS) {\n\t\tfloat y = dot(d_neb, band_n);"
	)
	code = _replace_sky_once(
		code,
		"""\tif (hs_enabled > 0.5) {
		col = col * hs_bg_trans + hs_col;
	}
	col = col * near_trans * (1.0 - fore_dust) + near_gas;""",
		"""\tif (hs_enabled > 0.5) {
		col = col * hs_bg_trans + hs_col;
	}
	if (!AT_CUBEMAP_PASS && (map_cohesion > 0.001 || map_sun_glow > 0.001)) {
		col += map_sun_scatter;
		fore_dust = clamp(fore_dust + map_dust_veil, 0.0, 0.72);
	}
	col = col * near_trans * (1.0 - fore_dust) + near_gas;"""
	)
	return code


# The sky's per-battle values beyond the bake: the lamps (embedded stars) and galaxies, from the setting's seed.
static func lamps(s: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 3 + 1
	var out: Array = []
	var f: Vector3 = s["feature"]
	for k in 6:
		if k >= 2 + int(round(float(s["neb"]) * 4.0)):
			out.append(Vector4(0, 1, 0, 0))
			continue
		var d := (f + Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.35, 0.35), rng.randf_range(-0.5, 0.5))).normalized()
		out.append(Vector4(d.x, d.y, d.z, rng.randf_range(0.25, 0.9) * (1.3 if k == 0 else 1.0)))
	return out


static func galaxies(s: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(s["seed"]) * 5 + 2
	var out: Array = []
	var n := 2 + int(round((1.0 - float(s["neb"])) * 3.0))
	for k in 5:
		if k >= n:
			out.append(Vector4(0, 1, 0, 0))
			continue
		var d := Vector3(rng.randfn(), rng.randfn() - 0.6, rng.randfn()).normalized()
		out.append(Vector4(d.x, d.y, d.z, rng.randf_range(0.004, 0.012)))
	return out


# Deterministic sky landmark placement (issue #2662, R512 / R517).
# Three bearings around the dome, not three screen positions. The bright 14-degree bank and both
# hero silhouettes have room between them even across the 45-degree camera's 16:9 diagonal.
const SKY_SALT := 5122662
const MIN_HERO_SEPARATION := PI * 0.5
const SPREAD_SEPARATION_DEG := 101.0
const BATTLE_VIEW_DIAGONAL := 2.0 * atan(tan(deg_to_rad(22.5)) * sqrt(1.0 + (16.0 / 9.0) ** 2))
# Plate width. Ryan Dec 3: smaller and blended into the gas; issue 3120 (was 15.6 to 17.6). Ryan Dec 7 15:49 UTC
# picked medium, 12 to 14 degrees (run 1 had 7 to 9.5; the 0.82 plate framing makes the visible spiral about 2 hexes).
const GALAXY_WIDTH_MIN_DEG := 12.0
const GALAXY_WIDTH_MAX_DEG := 14.0
const GALAXY_HERO_RADIUS_DEG := 10.0
const GALAXY_VEIL_RADIUS_DEG := 12.0
const NEBULA_HERO_RADIUS_DEG := 14.0
# Issue 3635: approved 5-galaxy variety pack (p1_galaxy untouched; p2..p5 added).
const GALAXY_PLATES: Array[String] = [
	"p1_galaxy",
	"p2_sombrero",
	"p3_barred",
	"p4_elliptical",
	"p5_dwarf",
]
const GALAXY_COMPANION_ALIASES := {
	"P1": "p1_galaxy",
	"P2": "p2_sombrero",
	"P3": "p3_barred",
	"P4": "p4_elliptical",
	"P5": "p5_dwarf",
}


static func is_galaxy_companion(companion: String) -> bool:
	return GALAXY_PLATES.has(companion) or GALAXY_COMPANION_ALIASES.has(companion)


static func galaxy_res_for_quality(q: String) -> int:
	match q.to_lower():
		"low":
			return 512
		"medium":
			return 1024
		_:
			return 2048


static func galaxy_plate_for_seed(plate_seed: int, salt := "") -> String:
	# Independent hash draw so choosing a galaxy plate never perturbs gameplay/campaign RNG
	# or shifts existing landmark rolls in place_landmarks() / campaign_map_sky_composition().
	var key := "%d|galaxy-plate-3635" % plate_seed if salt.is_empty() else "%d|%s|galaxy-plate-3635" % [plate_seed, salt]
	return GALAXY_PLATES[posmod(hash(key), GALAXY_PLATES.size())]


static func resolve_galaxy_plate(companion: String, explicit_plate := "") -> String:
	# Bare "P1" / "p1_galaxy" strictly stays on p1_galaxy so fixed P1 previews and Shipyard Bay never drift.
	# Battle (place_landmarks / world.build) and campaign map (campaign_map_sky_composition) opt into seeded variety via explicit_plate.
	if not is_galaxy_companion(companion):
		return ""
	if GALAXY_PLATES.has(explicit_plate):
		return explicit_plate
	if GALAXY_PLATES.has(companion):
		return companion
	if GALAXY_COMPANION_ALIASES.has(companion):
		return String(GALAXY_COMPANION_ALIASES[companion])
	return ""


static func galaxy_plate_path(plate_id: String, gal_res := 2048) -> String:
	var res := gal_res if gal_res in [512, 1024, 2048] else 2048
	var stem := plate_id if GALAXY_PLATES.has(plate_id) else GALAXY_PLATES[0]
	return "res://world/sky/%s_%d.png" % [stem, res]


static func _dir_from_az_el(az_deg: float, el_deg: float) -> Vector3:
	var az := deg_to_rad(az_deg)
	var el := deg_to_rad(el_deg)
	return Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el)).normalized()


static func _tangent_basis(dir: Vector3, roll_rad: float) -> Array:
	var ref_up := Vector3.UP if absf(dir.y) < 0.92 else Vector3.RIGHT
	var r0 := dir.cross(ref_up).normalized()
	var u0 := r0.cross(dir).normalized()
	var c := cos(roll_rad)
	var s := sin(roll_rad)
	return [r0 * c + u0 * s, -r0 * s + u0 * c]


# The plate ends in its inscribed ellipse, so the cone only needs the long half-axis.
static func galaxy_support_radius(half_w: float, half_h: float) -> float:
	return asin(minf(maxf(half_w, half_h) * 1.02, 0.99))


static func hero_separation(sun: Vector3, galaxy: Vector3) -> float:
	var sun_bearing := Vector2(sun.x, sun.z)
	var gal_bearing := Vector2(galaxy.x, galaxy.z)
	var arc := sun.angle_to(galaxy)
	if sun_bearing.length_squared() < 1e-8 or gal_bearing.length_squared() < 1e-8:
		return arc # Polar diagnostic poses do not have a horizontal bearing.
	return minf(arc, absf(sun_bearing.angle_to(gal_bearing)))


static func sun_size_scale(battle_seed: int) -> float:
	# Independent draw so adding a size never moves an existing Sun or galaxy.
	var roll := float(hash("%d|r512-sun-size" % battle_seed) % 1000) / 1000.0
	if roll < 0.55:
		return HS.DEFAULT_SIZE_SCALE
	if roll >= 0.98:
		return HS.MAX_SIZE_SCALE
	return lerpf(HS.DEFAULT_SIZE_SCALE, HS.MAX_SIZE_SCALE, pow(inverse_lerp(0.55, 0.98, roll), 2.0))


static func place_landmarks(battle_seed: int, setting: Dictionary, yaw: float,
		planet_dir := Vector3.ZERO, planet_ang := 0.0, preview := {}) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%d|r512-dome" % [battle_seed, SKY_SALT])
	var sky_to_world := Basis(Vector3.UP, yaw)
	var turn_inv := sky_to_world.inverse()
	var feature_dir: Vector3 = (setting.get("feature", Vector3(0.0, -0.4, -0.9)) as Vector3).normalized()
	var feature_world := sky_to_world * feature_dir
	var feature_bearing := rad_to_deg(atan2(feature_world.x, -feature_world.z))
	var bank_offset := rng.randf_range(29.0, 38.0) * (-1.0 if rng.randf() < 0.5 else 1.0)
	var bank_elevation := rng.randf_range(-22.0, -17.0)
	var bank_world := _dir_from_az_el(feature_bearing + bank_offset, bank_elevation)
	if planet_dir != Vector3.ZERO and bank_world.angle_to(planet_dir) < planet_ang + deg_to_rad(NEBULA_HERO_RADIUS_DEG + 3.0):
		bank_offset = -bank_offset
		bank_world = _dir_from_az_el(feature_bearing + bank_offset, bank_elevation)
	# Keep the run 14 Sun's seeded layout anchor even as the visible bank moves to P1.
	var anchor_bearing := feature_bearing + bank_offset
	var side := -1.0 if rng.randf() < 0.5 else 1.0
	# The azimuth windows overlap when wrapped around the back of the dome. Try a
	# bounded seeded sequence, keeping a fixed safe pair if the rolls are too close.
	var hs_world := _dir_from_az_el(anchor_bearing + side * 119.0, -6.0)
	var gal_world := _dir_from_az_el(anchor_bearing - side * 119.0, -5.0)
	var min_spread := deg_to_rad(SPREAD_SEPARATION_DEG)
	for attempt in 16:
		var sun := _dir_from_az_el(anchor_bearing + side * rng.randf_range(105.0, 145.0), rng.randf_range(-9.0, -4.8))
		var gal := _dir_from_az_el(anchor_bearing - side * rng.randf_range(105.0, 145.0), rng.randf_range(-10.0, -3.8))
		# Leave room for the bank to move around P1 without letting it and the
		# Sun share a frame. Check both the true arc and horizontal bearing.
		if hero_separation(sun, gal) > min_spread + deg_to_rad(11.0):
			hs_world = sun
			gal_world = gal
			break
	var forced_sun: Vector3 = preview["hs_dir_world"] if preview.get("hs_dir_world") is Vector3 else Vector3.ZERO
	var forced_gal: Vector3 = preview["gal_dir_world"] if preview.get("gal_dir_world") is Vector3 else Vector3.ZERO
	var turned := rad_to_deg(LOOK.sun_azimuth())
	if forced_sun.is_zero_approx() and not is_nan(turned):
		# Issue 4843: the seeded Sun stands where the side key comes from and the galaxy goes opposite, each at its own height.
		forced_sun = _dir_from_az_el(turned, rad_to_deg(asin(hs_world.y)))
		gal_world = _dir_from_az_el(turned + 180.0, rad_to_deg(asin(gal_world.y)))
	if not forced_sun.is_zero_approx():
		hs_world = forced_sun.normalized()
	if not forced_gal.is_zero_approx():
		gal_world = forced_gal.normalized()
	if hero_separation(hs_world, gal_world) < MIN_HERO_SEPARATION:
		# Diagnostic poses can pin one hero, never put both in the same patch.
		# When both are pinned, preserve the Sun for the transit/radiance fixture.
		if forced_sun.is_zero_approx() and not forced_gal.is_zero_approx():
			hs_world = -gal_world
		else:
			gal_world = -hs_world
	# The bank now meets the spiral's outskirts. Offset it down and to one side
	# so a single circular veil is not visible around P1.
	var gal_bearing := rad_to_deg(atan2(gal_world.x, -gal_world.z))
	var gal_elevation := rad_to_deg(asin(clampf(gal_world.y, -1.0, 1.0)))
	bank_world = _dir_from_az_el(gal_bearing + side * lerpf(6.0, 9.0, inverse_lerp(29.0, 38.0, absf(bank_offset))),
		clampf(gal_elevation + bank_elevation * 0.36, -86.0, 86.0))
	if not planet_dir.is_zero_approx() and bank_world.angle_to(planet_dir) < planet_ang + deg_to_rad(NEBULA_HERO_RADIUS_DEG):
		bank_world = _dir_from_az_el(gal_bearing - side * 8.0, clampf(gal_elevation + 7.0, -86.0, 86.0))
	var hs_size := sun_size_scale(battle_seed)
	if forced_sun.is_zero_approx() and forced_gal.is_zero_approx():
		# Keep the old bearing when it fits. An enlarged silhouette gets extra
		# separation from both the spiral and the bank without moving either.
		var width := asin(HS.sky_disc_extent(3, hs_size).x)
		var sun_az := rad_to_deg(atan2(hs_world.x, -hs_world.z))
		var sun_el := rad_to_deg(asin(hs_world.y))
		var centre := (gal_world + bank_world).normalized()
		var opposite := atan2(-centre.x, centre.z)
		for _step in range(24):
			if hero_separation(hs_world, gal_world) > BATTLE_VIEW_DIAGONAL + width + deg_to_rad(GALAXY_HERO_RADIUS_DEG) \
					and hero_separation(hs_world, bank_world) > BATTLE_VIEW_DIAGONAL + width + deg_to_rad(NEBULA_HERO_RADIUS_DEG):
				break
			sun_az = rad_to_deg(rotate_toward(deg_to_rad(sun_az), opposite, deg_to_rad(2.0)))
			hs_world = _dir_from_az_el(sun_az, sun_el)
	hs_world = LOOK.sun_direction(hs_world)
	var hs_sky := (turn_inv * hs_world).normalized()
	var gal_sky := (turn_inv * gal_world).normalized()
	# Slight 11-degree roll on Hollow Sun (matches campaign map and podium silhouette); seeded roll & width on P1
	var hs_basis := _tangent_basis(hs_sky, deg_to_rad(float(preview.get("hs_roll_deg", HS.SKY_ROLL_DEG))))
	var gal_roll := deg_to_rad(rng.randf_range(-55.0, 55.0))
	if not forced_gal.is_zero_approx():
		gal_roll = deg_to_rad(float(preview.get("gal_roll_deg", -8.0)))
	var gal_basis := _tangent_basis(gal_sky, gal_roll)
	var gal_width_deg := rng.randf_range(GALAXY_WIDTH_MIN_DEG, GALAXY_WIDTH_MAX_DEG)
	var gal_max_deg := maxf(GALAXY_WIDTH_MAX_DEG, float(preview.get("gal_width_max_deg", GALAXY_WIDTH_MAX_DEG)))
	gal_width_deg = clampf(float(preview.get("gal_width_deg", gal_width_deg)), 1.0, gal_max_deg)
	var gal_half_w := deg_to_rad(gal_width_deg * 0.5)
	var gal_aspect := clampf(float(preview.get("gal_aspect", 0.5)), 0.28, 0.82)
	var gal_half_h := gal_half_w * gal_aspect
	var explicit_plate := String(preview.get("galaxy_plate", ""))
	var gal_plate := explicit_plate if GALAXY_PLATES.has(explicit_plate) else (
		resolve_galaxy_plate(String(preview["companion"])) if preview.has("companion") else galaxy_plate_for_seed(battle_seed)
	)
	return {
		"hs_world": hs_world,
		"hs_dir": hs_sky,
		"hs_right": hs_basis[0],
		"hs_up": hs_basis[1],
		"hs_size_scale": hs_size,
		"gal_world": gal_world,
		"gal_dir": gal_sky,
		"gal_right": gal_basis[0],
		"gal_up": gal_basis[1],
		"gal_half_w": gal_half_w,
		"gal_half_h": gal_half_h,
		"gal_support": galaxy_support_radius(gal_half_w, gal_half_h),
		"gal_roll_deg": rad_to_deg(gal_roll),
		"gal_plate": gal_plate,
		"bank_world": bank_world,
		"bank_dir": (turn_inv * bank_world).normalized(),
	}


# Issue 3114 Run 3: deterministic per-sector and per-seed campaign map sky composition.
# Varies the baked neb_tex sky orientation (yaw, pitch offset, galactic plane roll and width)
# plus curated spiral galaxy composition slots (position, roll, ellipticity, scale, dust-veiled
# or cleanly omitted) across Sectors I, II and III while staying clear of the left briefing rail,
# route graph, Contested World landmark and Hollow Sun. Never touches the rules PRNG or bake keys.
static func campaign_map_sky_composition(sector_seed: int, stage: int, region: String,
		layout_hash: int, setting: Dictionary, cam_dir: Vector3, fov: float) -> Dictionary:
	var cdir := cam_dir.normalized() if cam_dir.length_squared() > 1e-6 else Vector3(0.0, 0.79, 0.62).normalized()
	var fwd := -cdir
	var right := fwd.cross(Vector3.UP)
	right = right.normalized() if right.length_squared() > 1e-6 else Vector3.RIGHT
	var up := right.cross(fwd).normalized()
	var tan_y := tan(deg_to_rad(fov * 0.5))
	var tan_x := tan_y * (16.0 / 9.0)

	var st := clampi(stage, 1, 3)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%d|%s|%d|map-sky-r3" % [sector_seed, st, region, layout_hash])

	var plane_roll_deg := 0.0
	var neb_pitch_deg := 0.0
	var neb_yaw_deg := 0.0
	var plane_width := 0.16
	var slot_id := ""
	var gal_mode := "clear"
	var nx := 0.0
	var ny := 0.0
	var gal_roll_deg := -18.0
	var gal_width_deg := 16.0
	var gal_aspect := 0.50
	var gal_gain := 0.46
	var map_gal_soft := 0.84

	if st == 1:
		# Sector I: airy rising-right galactic band sweeping across the upper-mid sky.
		plane_roll_deg = rng.randf_range(16.0, 30.0)
		neb_pitch_deg = rng.randf_range(-11.0, -4.0)
		neb_yaw_deg = rng.randf_range(18.0, 78.0)
		plane_width = rng.randf_range(0.18, 0.22)
		var use_lower_right := region != "world" and region != "boneyard" and rng.randf() < 0.42
		if use_lower_right:
			slot_id = "lower_right_clear"
			nx = rng.randf_range(0.36, 0.56)
			ny = rng.randf_range(-0.62, -0.44)
			gal_roll_deg = rng.randf_range(16.0, 36.0)
			gal_width_deg = rng.randf_range(14.5, 17.0)
			gal_aspect = rng.randf_range(0.42, 0.54)
			gal_gain = rng.randf_range(0.42, 0.50)
			map_gal_soft = 0.84
		else:
			slot_id = "upper_left_clear"
			nx = rng.randf_range(-0.22, 0.02)
			ny = rng.randf_range(0.54, 0.72)
			gal_roll_deg = rng.randf_range(-28.0, -10.0)
			gal_width_deg = rng.randf_range(15.2, 17.8)
			gal_aspect = rng.randf_range(0.48, 0.62)
			gal_gain = rng.randf_range(0.44, 0.52)
			map_gal_soft = 0.82
	elif st == 2:
		# Sector II: opposite descending-right dust-cut nebula band in a different baked hemisphere.
		plane_roll_deg = rng.randf_range(-40.0, -24.0)
		neb_pitch_deg = rng.randf_range(4.0, 13.0)
		neb_yaw_deg = rng.randf_range(145.0, 208.0)
		plane_width = rng.randf_range(0.10, 0.14)
		if region == "world":
			# Contested World carries its own 3D planet landmark; omit the galaxy stamp cleanly.
			slot_id = "omitted_nebula_open"
			gal_mode = "omitted"
		elif region == "deep":
			slot_id = "upper_right_deep"
			gal_mode = "clear"
			nx = rng.randf_range(0.24, 0.48)
			ny = rng.randf_range(0.58, 0.76)
			gal_roll_deg = rng.randf_range(28.0, 50.0)
			gal_width_deg = rng.randf_range(12.2, 14.8)
			gal_aspect = rng.randf_range(0.36, 0.46)
			gal_gain = rng.randf_range(0.38, 0.46)
			map_gal_soft = 0.82
		elif rng.randf() < 0.50:
			slot_id = "omitted_nebula_open"
			gal_mode = "omitted"
		else:
			slot_id = "upper_right_veiled"
			gal_mode = "veiled"
			nx = rng.randf_range(0.26, 0.50)
			ny = rng.randf_range(0.58, 0.76)
			gal_roll_deg = rng.randf_range(34.0, 56.0)
			gal_width_deg = rng.randf_range(11.0, 13.2)
			gal_aspect = rng.randf_range(0.32, 0.42)
			gal_gain = rng.randf_range(0.18, 0.26)
			map_gal_soft = 0.95
	else:
		# Sector III: steep dramatic slash across a third baked hemisphere around the looming Hollow Sun.
		var steep_sign := 1.0 if (posmod(layout_hash + sector_seed, 2) == 0) else -1.0
		plane_roll_deg = steep_sign * rng.randf_range(52.0, 68.0)
		neb_pitch_deg = rng.randf_range(-15.0, -8.0) if steep_sign > 0.0 else rng.randf_range(9.0, 15.0)
		neb_yaw_deg = rng.randf_range(260.0, 326.0)
		plane_width = rng.randf_range(0.13, 0.17)
		var use_high_right := rng.randf() < 0.45
		if use_high_right:
			slot_id = "high_right_veiled"
			gal_mode = "veiled"
			nx = rng.randf_range(0.28, 0.50)
			ny = rng.randf_range(0.62, 0.77)
			gal_roll_deg = rng.randf_range(-56.0, -36.0)
			gal_width_deg = rng.randf_range(11.5, 13.8)
			gal_aspect = rng.randf_range(0.32, 0.44)
			gal_gain = rng.randf_range(0.24, 0.34)
			map_gal_soft = 0.92
		else:
			slot_id = "lower_center_arch"
			gal_mode = "veiled"
			nx = rng.randf_range(-0.16, 0.16)
			ny = rng.randf_range(-0.65, -0.46)
			gal_roll_deg = rng.randf_range(22.0, 48.0)
			gal_width_deg = rng.randf_range(12.2, 14.8)
			gal_aspect = rng.randf_range(0.34, 0.46)
			gal_gain = rng.randf_range(0.28, 0.38)
			map_gal_soft = 0.90

	# Align the baked sky's galactic equator (normal = band_n) to the chosen screen plane roll,
	# vertical pitch offset, and baked longitude yaw with an exact proper orthonormal rotation.
	var b_up: Vector3 = (setting.get("band_n", Vector3.UP) as Vector3)
	b_up = b_up.normalized() if b_up.length_squared() > 1e-6 else Vector3.UP
	var b_ref := Vector3.FORWARD if absf(b_up.z) < 0.9 else Vector3.RIGHT
	var b_fwd := (b_ref - b_up * b_ref.dot(b_up)).normalized()
	var b_right := b_fwd.cross(b_up).normalized()
	var yaw_rad := deg_to_rad(neb_yaw_deg)
	var pitch_rad := deg_to_rad(neb_pitch_deg)
	var target_fwd := (b_fwd * cos(yaw_rad) + b_right * sin(yaw_rad)).normalized()
	var target_right := (b_right * cos(yaw_rad) - b_fwd * sin(yaw_rad)).normalized()
	var src_fwd := (target_fwd * cos(pitch_rad) + b_up * sin(pitch_rad)).normalized()
	var src_up := (-target_fwd * sin(pitch_rad) + b_up * cos(pitch_rad)).normalized()
	var bake_frame := Basis(target_right, src_up, -src_fwd)

	var roll_rad := deg_to_rad(plane_roll_deg)
	var cam_right := (right * cos(roll_rad) + up * sin(roll_rad)).normalized()
	var cam_up := (-right * sin(roll_rad) + up * cos(roll_rad)).normalized()
	var cam_frame := Basis(cam_right, cam_up, -fwd)
	var map_neb_rot := (bake_frame * cam_frame.transposed()).orthonormalized()
	var plane_n := (map_neb_rot.transposed() * b_up).normalized()
	var map_plane_n := Vector4(plane_n.x, plane_n.y, plane_n.z, 0.0)

	var companion := "P1"
	var gal_plate := galaxy_plate_for_seed(sector_seed, "%d|%s|%d|map" % [st, region, layout_hash])
	var gal_dir_world := (fwd + right * (nx * tan_x) + up * (ny * tan_y)).normalized()
	if gal_mode == "omitted":
		companion = ""
		gal_plate = ""
		# Park the unused galaxy/veil bearing behind the downward map camera cone (>100 deg from hs_dir) so preview_veil stays off-screen.
		gal_dir_world = Vector3(-0.65, 0.60, -0.46).normalized()

	return {
		"companion": companion,
		"gal_plate": gal_plate,
		"gal_mode": gal_mode,
		"slot_id": slot_id,
		"gal_nx": nx,
		"gal_ny": ny,
		"gal_dir_world": gal_dir_world,
		"gal_roll_deg": gal_roll_deg,
		"gal_width_deg": gal_width_deg,
		"gal_aspect": gal_aspect,
		"gal_gain": gal_gain,
		"map_gal_soft": map_gal_soft,
		"map_neb_rot": map_neb_rot,
		"map_plane_n": map_plane_n,
		"map_plane_width": plane_width,
		"plane_roll_deg": plane_roll_deg,
		"neb_pitch_deg": neb_pitch_deg,
		"neb_yaw_deg": neb_yaw_deg,
	}
