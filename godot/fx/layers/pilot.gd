extends RefCounted
# Refs #2533. The reviewed layer packs are shared by the staged death and impact paths.

const SWITCH := preload("res://fx/fx_layers.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const LOOK := preload("res://fx/faction_look.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const DIR := "res://fx/atlases/layer_pilots/"
const SUNWARD := "sunward_death"
const GLASS := "glasswright_death"
const HIT := "sunward_heavy_hit"
const MERIDIAN := "meridian_death"  # authored cold-arc death (issue 3139 run 5): five baked layers, all directional
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
const SCRAP_LENGTH := 0.24   # same hull-relative throw scale for both pilot deaths
# The hit bake has a 256 px cell. Its useful flash and fire occupy only the
# middle third, and their last live cells are 1 and 5. Frame the authored
# blast around its impact origin and spend the effect clock on those cells.
const IMPACT_CROP := 0.35
const IMPACT_FIRE_SHARE := 0.96
const HIT_FLAME_LIFE := 0.43
const FIRE_ROLL_END := 0.82  # share of the life spent on the first three, highest-coverage cells
const SPLIT_FIRE_HOLD := 0.60
const SPLIT_FIRE_END := 0.70
const SPLIT_PLUME_AT := 0.52
const SPLIT_PLUME_END := 2.00
# Issue 2908 run 5: one card stretched to 1.7x blurred into haze. The split footprint now comes from
# a centre lobe and two staggered side lobes, none past 1.3x the hit card, with dark gaps between them.
const SPLIT_LOBE_MAX := 1.30
const SPLIT_SIDE_LOBE := 0.80  # side lobe size, as a share of the centre lobe
const SPLIT_LOBE_DELAYS := [0.06, 0.12]
const SPLIT_LOBE_SPIN := [0.85, -1.15]
# Issue 2908 run 6: the side lobes floated up to a ship length off the cut. The visible flame inside the cropped
# hit card is only about a quarter of the card's width (alpha over 0.1 in cells 1 to 4 of lw_core_sunward_heavy_hit).
# Each side lobe sits on the cut seam (the tear direction, tear_normal, which runs across the beam in the break plane),
# at most SPLIT_LOBE_REACH of that visible radius from the centre lobe, so all three overlap at the cut, and never
# outside the hull's own cross section there.
const SPLIT_FLAME_RADIUS := 0.24  # visible flame radius, as a share of the card width
const SPLIT_LOBE_REACH := 0.35  # largest lobe offset, as a share of the centre lobe's visible flame radius
const SPLIT_LOBE_ALONG := [0.33, -0.33]  # along the tear, in visible flame radii
const SPLIT_LOBE_LIFT := [0.10, -0.08]  # across the tear in the break plane (toward the hull's top), in visible flame radii
# Run 7 (Neon on 47609af1): run 6's long, wide puffs leaning 0.35 off the rise bent into a floating brown wishbone at
# +1.2 s. The puffs are shorter, lean less, and thin from halfway (loop_tip), so they stay compact curls at the cut.
const SPLIT_GAS_SHARE := 0.24  # each compact puff's length, as a share of the whole fire footprint
const SPLIT_GAS_SPREAD := 0.16  # how far each puff leans along the tear, away from straight out of the gap
const SPLIT_GAS_WIDTH := 1.05
# Issue 3064 run 2 (Neon look r1 on V16_37 at +3.0 s): at full density the two puffs still sat over the cut as thick
# opaque ochre blobs. They keep their shape and timing, thinner, so the split reads through them.
const SPLIT_GAS_DENSITY := 0.55
# Run 8 (Neon on f5267e7b): at +1.2 s the puff's curled midsection still hung past Hammer's stern as a smooth brown arc
# while its foot faded. The puffs keep only their root: they thin from a fifth of their length and are gone by
# SPLIT_GAS_TIP_END, with a damage vent's own curl, so no ribbon midsection is left to arc away from the cut.
const SPLIT_GAS_CURL := 0.14  # the shared loop's curl, the same as a damage vent's
const SPLIT_GAS_TIP := 0.20
const SPLIT_GAS_TIP_END := 0.48
# Mirrors of the split fire shader's soot body, for the pixel checks. Linear values: after the gain and tonemap the
# soot shows at about 0.05 to 0.12 on screen. The cloud preview at 0.05 to 0.12 linear read as grey-brown, no darker
# than the nebula behind it.
# Run 7 (Neon on 47609af1): 0.92 from alpha 0.03 over the whole card made a flat ink blot. Soot is the band just
# outside the flame (this atlas's density tracks its heat, so the dense body is the flame): full from gas alpha 0.16,
# thinning to 0.05, broken by noise, at most 0.80, never past 0.36 of the card, with a wide dark-to-lit range.
# Run 8 (Neon on f5267e7b): three lobes at 0.80 still stacked to about 0.99 where they overlap, the cloud ran wider
# than the ship, and the additive billow lifted the faint outer skirt into solid streaky soot at +0.6 s. Each lobe now
# carries about half the soot (three overlapping lobes reach about 0.9 at most), only from a denser body, inside a
# tighter reach, and the billow multiplies the soot down instead of adding to faint alpha.
const SPLIT_SOOT_ALPHA := 0.60
const SPLIT_SOOT_DARK := 0.010
const SPLIT_SOOT_LIT := 0.080
const SPLIT_SOOT_FROM := 0.07
const SPLIT_SOOT_FULL := 0.19
const SPLIT_SOOT_REACH := 0.31
const SPLIT_SOOT_BILLOW := 0.55  # the soot's share left in the billow's thinnest gaps (mean about 0.78)
# Run 7: the split fire's saturation curve on the shared ramp (green and blue as a power of their share of red).
const SPLIT_VIVID := 1.8
# Run 9 (Neon on 2403284b): run 8 lifted the tongues back to 1.4x brightness (linear red about 1.4, blue about 0.09),
# and the game's AgX (white 12, contrast 1.25) maps anything past about 0.9 linear red toward cream: (1.3, 0.36, 0.05)
# shows as RGB 228/169/109. Measured in the cloud (contrib/opus/tools/issue2908/agx_probe.gd): the richest orange AgX
# gives is red 0.6 to 0.9 linear, green 0.18 to 0.28 of red, blue near 0, about RGB 190..210 / 95..135 / 0..30. So the
# flame (fire_flame) takes the ramp with green pulled harder (SPLIT_FLAME_G) and blue harder still (SPLIT_FLAME_B),
# and rolls its red off softly from SPLIT_FLAME_KNEE to at most SPLIT_FLAME_CAP. Only the small heart goes past it.
const SPLIT_FLAME_G := 2.4
const SPLIT_FLAME_B := 3.2
# Run 10 (Neon on 54a2b1f2): a 0.90 cap held the whole lobe under bloom, so it read as matte paint. The cloud AgX probe
# (contrib/opus/tools/issue2908/agx_probe.gd) shows red up to about 1.3 linear with blue near zero stays orange to gold
# (B under 112 of 255); cream starts past about 1.7. The body now reaches 1.05, the hot filaments SPLIT_RIDGE_CAP.
const SPLIT_FLAME_KNEE := 0.80
const SPLIT_FLAME_CAP := 1.05
# The tongues' gain on the ridge (run 8: 0.80 to 1.45 with the 1.4x lift), and the gold band round the heart.
const SPLIT_TONGUE_GAIN := [1.05, 1.60]
const SPLIT_GLOW_GAIN := 1.45
const SPLIT_GLOW_CAP := 1.25
# Run 10: hot gold filaments on every lobe's densest ridges, where the noise runs hot, so the flame glows from inside.
const SPLIT_RIDGE_GAIN := 1.70
const SPLIT_RIDGE_CAP := 1.25
const SPLIT_GAS_LAG := 0.07
const SPLIT_SPARK_SECOND := 0.14
const METAL_FIRE_GRADE := """
uniform sampler2D metal_fire_ramp : filter_linear, repeat_disable;
vec3 metal_fire_color(float heat, float gain) {
	return texture(metal_fire_ramp, vec2(clamp(heat, 0.0, 1.0), 0.5)).rgb * gain * fx_gain;
}
"""
# The shared ramp, more saturated: same hue order and red channel, green and blue pulled down. Not a separate colour.
const FIRE_VIVID := """
vec3 fire_vivid(float heat, float gain) {
	vec3 c = metal_fire_color(heat, gain);
	float m = max(c.r, 0.0001);
	return m * pow(clamp(c / m, 0.0, 1.0), vec3(%.2f));
}
// Run 9: the held flame, kept below AgX's cream knee. Green and blue pulled harder than fire_vivid, then the red rolls
// off softly past knee toward cap (green and blue scale with it, so the hue holds).
vec3 fire_flame(float heat, float gain, float cap) {
	vec3 c = metal_fire_color(heat, gain);
	float m = max(c.r, 0.0001);
	vec3 v = m * vec3(1.0, pow(clamp(c.g / m, 0.0, 1.0), %.2f), pow(clamp(c.b / m, 0.0, 1.0), %.2f));
	float knee = min(%.2f, cap);
	float r = m <= knee ? m : knee + (cap - knee) * tanh((m - knee) / max(cap - knee, 0.0001));
	return v * (r / m);
}
"""
const GLASS_RIBS := [
	"lw_debris_glasswright_death/glass_lattice_rib_01.glb",
	"lw_debris_glasswright_death/glass_lattice_rib_02.glb",
	"lw_debris_glasswright_death/glass_lattice_rib_03.glb",
]

const SEAM_TELL := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
uniform vec2 opening;
uniform vec3 grow;
uniform vec3 centre;
uniform float half_span;
uniform float lift;
uniform float lift_px = 0.35;   // issue 3139 r3: the pull's pixel cap (a Meridian tell clears stepped decks)
uniform vec3 pigment;
uniform vec3 tip_col = vec3(1.0, 0.46, 0.16);  // issue 3139: Meridian's tip runs white cyan
// Issue 3887 (RULEBOOK 6.9a): the ribbon is the authored torn-seam mask (assets/fx/torn_seam), bound by fx.mat: its
// stepped hot core, shard edges and side fractures run along the cut; code only lays it on the cut and opens it.
uniform sampler2D seam_art : hint_default_transparent, filter_linear_mipmap, repeat_enable;
uniform float seam_tiles = 6.0;
varying float across;
varying float along;

void vertex() {
	vec3 pv = (VIEW_MATRIX * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 tangent = (VIEW_MATRIX * MODEL_MATRIX * vec4(NORMAL, 0.0)).xy;
	vec2 dir = tangent / max(length(tangent), 0.00001);
	float pixel = px_world(1.0, max(-pv.z, 0.01), PROJECTION_MATRIX);
	pv.xy += pixel * (vec2(-dir.y, dir.x) * UV.y * 1.65 + dir * UV.x * 0.55);
	pv.z += min(pixel * lift_px, lift);
	POSITION = PROJECTION_MATRIX * vec4(pv, 1.0);
	across = UV.y;
	along = clamp(0.5 + dot(VERTEX - centre, grow) / (2.0 * half_span), 0.0, 1.0);
}

void fragment() {
	float opened = smoothstep(opening.x, opening.y, scene_t) * 1.18;
	float passed = opened - along;
	vec4 art = texture(seam_art, vec2(along * seam_tiles, clamp(0.5 + across * 0.5, 0.0, 1.0)));
	float mask = smoothstep(0.0, 0.09, passed) * art.a;
	float tip = 1.0 - smoothstep(0.03, 0.24, passed);
	ALBEDO = mix(pigment, tip_col, max(tip * 0.6, art.r * art.a * 0.3)) * fx_gain;
	ALPHA = mask * mix(0.65 + tip * 0.26, 0.55, fx_calm) * (0.6 + 0.4 * art.r);
}
"""


# Trace the exact shared boundaries emitted by the cutter. The ribbon's width is set in the shader,
# so the same points stay readable at battle distance and do not become broad rings in a close-up.
static func seam_mesh(edges: PackedVector3Array, prepared: Array = []) -> ArrayMesh:
	if edges.is_empty():
		return null
	var arrays := prepared if not prepared.is_empty() else seam_arrays(edges)
	if arrays.is_empty(): return null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# Pure arrays only. The cut worker can expand the welded edges into
# ribbons without touching the renderer or a Mesh resource.
static func seam_arrays(edges: PackedVector3Array) -> Array:
	var verts := PackedVector3Array()
	var tangents := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for i in range(0, edges.size(), 2):
		var a := edges[i]
		var b := edges[i + 1]
		if a.is_equal_approx(b):
			continue
		var tangent := (b - a).normalized()
		var at := verts.size()
		verts.append_array(PackedVector3Array([a, a, b, b]))
		tangents.append_array(PackedVector3Array([tangent, tangent, tangent, tangent]))
		uv.append_array(PackedVector2Array([Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]))
		indices.append_array(PackedInt32Array([at, at + 1, at + 2, at + 2, at + 1, at + 3]))
	if verts.is_empty():
		return []
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays

static var _events: Dictionary = {}  # not GPU: parsed registry.json (strings and numbers only)
static var _registry_read := false
static var _fire_ramps: Dictionary = {}
static var _scrap_meshes: Dictionary = {}   # path -> {mesh, aabb, surface_count, s0, s1} (cleared in clear_static)


# Issue 1204 / 4109: drop cached fire ramp textures and scrap meshes before quit (render/static_caches.gd lists this script).
static func clear_static() -> void:
	_fire_ramps = {}
	_scrap_meshes.clear()


# Linear light. The core keeps headroom for the separate white flash; even at
# full heat its light comes from the palette, not white added on top of it.
static func fire_ramp(hot: Color, mid: Color, rim: Color) -> GradientTexture1D:
	var key := [hot, mid, rim]
	if not _fire_ramps.has(key):
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.24, 0.54, 1.0])
		gradient.colors = PackedColorArray([rim * 0.08, rim * 0.48, mid * 0.92, hot * 1.12])
		var ramp := GradientTexture1D.new()
		ramp.gradient = gradient
		ramp.use_hdr = true
		_fire_ramps[key] = ramp
	return _fire_ramps[key]


static func _fire_color(row: Dictionary, name: String, fallback: Color) -> Color:
	var rgb = row.get(name)
	return Color(rgb[0], rgb[1], rgb[2]) if rgb is Array and rgb.size() >= 3 else fallback


static func event(key: String) -> Dictionary:
	if not _registry_read:
		_registry_read = true
		var file := FileAccess.open(DIR + "registry.json", FileAccess.READ)
		var doc: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
		if doc is Dictionary and doc.get("events") is Dictionary:
			_events = doc["events"]
			# R590: the registry (an fx/atlases bake manifest) names factions by their old stems; units carry game ids
			for k in _events:
				var row = _events[k]
				if row is Dictionary and row.has("faction"):
					row["faction"] = FactionIds.canon(row["faction"])
	var row: Variant = _events.get(key)
	return row if row is Dictionary else {}


static func death_key(src) -> String:
	if src == null or src.squadron:
		return ""
	var style: String = src.fac.get("death", {}).get("style", "")
	for key in [SUNWARD, GLASS]:
		var e := event(key)
		if src.faction == e.get("faction") and style == e.get("death_style"):
			return key
	return ""


static func heavy_hit(lk: String, faction: String, hd: Dictionary) -> bool:
	return lk == "macro" and faction == "sunward" and float(hd.get("hull", 0.0)) > 0.0 \
		and WEIGHT.severity(hd, false, bool(hd.get("fatal", false))) == WEIGHT.Severity.HEAVY


static func _path(kind: String, channel: String) -> String:
	return DIR + "%s/%s_%s.png" % [kind, kind, channel]


static func _event_bucket(key: String) -> String:
	match key:
		SUNWARD:
			return "sunward"
		GLASS:
			return "glasswrights"
		MERIDIAN:
			return "meridian"
	return ATLAS_STOCK.COMMON_BUCKET


static func bindings(key: String, layer: String) -> Dictionary:
	var e := event(key)
	var maps: Variant = e.get("maps")
	var uv: Variant = e.get("origin_uv")
	if not maps is Dictionary or not uv is Array or uv.size() != 2 or not _number(uv[0]) or not _number(uv[1]):
		return {}
	var row: Variant = maps.get(layer)
	if not row is Dictionary or not row.get("kind") is String or not _number(row.get("pixels")):
		return {}
	var bucket := _event_bucket(key)
	var out := {}
	for uniform in CHANNELS:
		var path := _path(row["kind"], CHANNELS[uniform])
		if not ResourceLoader.exists(path, "Texture2D"):
			return {}
		var tex := ATLAS_STOCK.fetch(path, bucket)
		if tex == null or tex.get_size() != Vector2.ONE * float(row["pixels"]):
			return {}
		out[uniform] = tex
	return out


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


# The pilot camera baked +U along the jet. Rotate the card in projected space and put the measured bake origin on
# the true contact, without mirroring the flow vectors. Scorch instead rides a plane tangent to the contacted metal.
static func _shader() -> String:
	return SH.DEATH_FLIPBOOK.replace("varying float elapsed;", """
uniform vec2 pilot_origin = vec2(0.5);
uniform bool pilot_surface = false;
uniform bool pilot_attached = false;
uniform bool metal_hit_vapour = false;
uniform bool metal_death_vapour = false;
uniform bool ordnance_contact = false;
uniform vec4 metal_mote_tint : source_color = vec4(0.0);
uniform float impact_cell_end = 0.0;
uniform bool impact_fire = false;
uniform float impact_flash_warm = 0.0;
uniform float fire_roll_end = 0.82;
uniform float split_fire_peak_s = 0.0;
uniform float split_fire_growth = 1.0;
uniform float split_fire_clock_s = 0.0;
uniform float split_fire_hold_s = 0.0;
uniform float split_lobe_side = 0.0;
const float SPLIT_SOOT_ALPHA = 0.60;
const float SPLIT_SOOT_DARK = 0.010;
const float SPLIT_SOOT_LIT = 0.080;
const float SPLIT_SOOT_FROM = 0.07;
const float SPLIT_SOOT_FULL = 0.19;
const float SPLIT_SOOT_REACH = 0.31;
const float SPLIT_SOOT_BILLOW = 0.55;
const float SPLIT_TONGUE_LO = 1.05;
const float SPLIT_TONGUE_HI = 1.60;
const float SPLIT_GLOW_GAIN = 1.45;
const float SPLIT_GLOW_CAP = 1.25;
const float SPLIT_FLAME_CAP = 1.05;
const float SPLIT_RIDGE_GAIN = 1.70;
const float SPLIT_RIDGE_CAP = 1.25;
uniform float staged_impact_scale = 0.0;
uniform bool glass_core = false;
uniform bool meridian_electric = false;
uniform bool meridian_smoke = false;
uniform bool meridian_no_flow = false;
uniform vec2 meridian_cell_range = vec2(0.0, 0.0);
varying float elapsed;
""" + METAL_FIRE_GRADE + FIRE_VIVID % [SPLIT_VIVID, SPLIT_FLAME_G, SPLIT_FLAME_B, SPLIT_FLAME_KNEE]).replace("size /= size_divisor;",
		"size /= size_divisor;\n\tif (staged_impact_scale > 0.0) { size *= staged_impact_scale; }") \
		.replace("vec2 axis = (VIEW_MATRIX * vec4(tear_normal, 0.0)).xy;",
		"vec2 axis = (VIEW_MATRIX * vec4(pilot_attached ? mat3(MODEL_MATRIX) * tear_normal : tear_normal, 0.0)).xy;") \
		.replace("vec2 offset = (right * local.x * mix(1.0, 0.6, directional) + up * local.y) * size;",
		"""if (impact_cell_end <= 0.0) {
		local += vec2(0.5 - pilot_origin.x, pilot_origin.y - 0.5);
	}
	vec2 along = mix(vec2(1.0, 0.0), axis, directional);
	// Keep the ignition local, then let the full-size flame billow as the wreck opens.
	if (split_fire_peak_s > 0.0) {
		float rise = smoothstep(0.0, split_fire_peak_s, elapsed);
		float relax = 1.0 - smoothstep(split_fire_peak_s, 0.38, elapsed);
		float surge = rise * mix(relax, 1.0, smoothstep(0.15, 0.24, elapsed));
		float billow = mix(1.0, 1.12, smoothstep(0.15, split_fire_hold_s, elapsed));
		size *= mix(0.48, 1.0, rise) * mix(1.0 / split_fire_growth, 1.0, surge) * billow;
	}
	vec2 offset = (along * local.x + vec2(-along.y, along.x) * local.y) * size;""") \
		.replace("POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);",
			"""if (pilot_surface) {
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * (MODEL_MATRIX * vec4(local * size, 0.0, 1.0));
	} else {
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(offset, 0.0), 1.0);
	}""").replace("particle_depth = -view_c.z;", """// Keep a little depth softness at contact without swallowing the blast in the plate.
	if (impact_cell_end > 0.0) {
		view_c.z += min(extent * 0.05, 0.35);
	}
	particle_depth = -view_c.z;""") \
		.replace("max(extent * 0.1, 0.05)", "max(extent * (impact_cell_end > 0.0 ? 0.012 : 0.1), 0.05)") \
		.replace("float live_calm =", """if (split_fire_clock_s > 0.0) {
		// Replay the exact opening before easing into a longer roll through the dense cells.
		float legacy_age = clamp(elapsed / split_fire_clock_s, 0.0, 1.0);
		float held_age = mix(0.15 / split_fire_clock_s, fire_roll_end * 0.86, clamp((elapsed - 0.15) / (lifetime - 0.15), 0.0, 1.0));
		age = mix(legacy_age, held_age, smoothstep(0.15, 0.24, elapsed));
	}
	float live_calm =""") \
		.replace("float a = floor(frame);", """if (glass_core) {
		// lw_core_glasswright_death holds its authored stored-light burst in cells 1..4 (cells 5..15 are empty).
		frame = mix(1.0, impact_cell_end, clamp(age, 0.0, 1.0));
	} else if (impact_cell_end > 0.0) {
		// Keep the rolling hot cells readable before the thin last cells take over.
		frame = impact_fire ? mix(1.0, 3.0, smoothstep(0.0, fire_roll_end, age)) + (impact_cell_end - 3.0) * smoothstep(fire_roll_end, 1.0, age)
			: mix(age, max(0.0, age * 2.0 - 1.0), softened) * impact_cell_end;
	} else if (meridian_cell_range.y > 0.0) {
		// Issue 3139 run 8: multi-variant Meridian sheets pack N variants x (16/N) frames per row.
		float sub_age = mix(age, max(0.0, (age - 0.5) * 2.0), softened);
		frame = meridian_cell_range.x + min(floor(sub_age * meridian_cell_range.y), meridian_cell_range.y - 1.0);
	}
	float a = floor(frame);""") \
		.replace("atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw",
			"impact_cell_end > 0.0 ? pilot_origin + (UV - 0.5) * atlas_rect.zw : UV") \
		.replace("vec2 fa =", """if (impact_fire) {
		// Roll the authored texture outward into uneven tongues. Keep the
		// centre still and let the flow map carry motion between frames.
		vec2 q = UV - 0.5;
		// The split fire holds long enough to reach the fold where the old inward pull crossed zero.
		// Expand the noise smoothly with age instead, so the held flame never pinches into a starburst.
		vec2 drift = split_fire_peak_s > 0.0 ? q * (10.0 / (1.0 + age * 1.2))
			: q * (10.0 - age * 1.2 / max(length(q), 0.001));
		vec2 curl = vec2(vnoise(drift), vnoise(drift + vec2(4.2, 1.9))) - 0.5;
		// The held split flame calms after +0.24 s, so its edges never comb out into ribbons and needles.
		// Run 8: at 0.45 the late warp still combed the +0.6 s soot into parallel hair streaks. It settles to 0.12.
		float split_calm = split_fire_peak_s > 0.0 ? mix(1.0, 0.12, smoothstep(0.20, 0.42, elapsed)) : 1.0;
		uv += curl * (0.26 * split_calm * smoothstep(0.025, 0.30, length(q))) * atlas_rect.zw;
	}
	// Run 9: the base flow map advects the magnified late cells into parallel comb hairlines at +0.6 s. The held
	// split flame eases its flow off after +0.3 s. Sparse Meridian electrical layers disable flow and play frame to frame.
	float split_flow = meridian_no_flow ? 0.0 : (split_fire_peak_s > 0.0 ? mix(1.0, 0.25, smoothstep(0.28, 0.50, elapsed)) : 1.0);
	vec2 fa =""") \
		.replace("vec2 ua = cell_uv(uv - fa * blend, a);", "vec2 ua = cell_uv(uv - fa * (blend * split_flow), a);") \
		.replace("vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);", "vec2 ub = cell_uv(uv - fb * ((1.0 - blend) * split_flow), b);") \
		.replace("vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);",
			"float sample_blend = meridian_no_flow ? 0.0 : blend;\n\tvec4 gas = mix(texture(atlas, ua), texture(atlas, ub), sample_blend);") \
		.replace("vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);",
			"vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, sample_blend);") \
		.replace("gas.a * fade * soft *", "gas.a * fade * (pilot_surface ? 1.0 : soft) *") \
		.replace("keep = clamp(thick.b, 0.0, 1.0);", """keep = clamp(thick.b, 0.0, 1.0);
	if (impact_fire && split_fire_peak_s > 0.0) {
		// Issue 2908 runs 5 and 6: real fire, not haze. Three tones: a small white-hot heart in the centre lobe only,
		// saturated orange tongues on the baked heat ridges, and a dark soot body around them, so the flame reads
		// against smoke. Run 6: HDR gains over 1.2 on broad ridges clipped to cream under bloom; the soot only showed
		// in thin fringes. Now only the top ridge goes white, the tongues stay orange, and the lobe body is soot.
		float ridge = smoothstep(0.11, 0.43, keep);
		float cool = smoothstep(0.13, 0.25, min(elapsed, 0.15));
		float r = length(UV - 0.5);
		// Run 7: the opening heart is tighter and dimmer (run 6's +0.1 s still read milky cream).
		// Run 8: the +0.1 s centre streak still read milky peach. Only its very top stays white; the rest of the
		// streak is hot yellow-orange (open_gold below).
		float hot_open = smoothstep(0.26, 0.52, keep) * (1.0 - smoothstep(0.03, 0.11, r))
			* (1.0 - smoothstep(0.09, 0.15, elapsed));
		// Run 9: still milky peach at +0.1 s. Only the very top of the streak goes white-gold, the rest gold-orange.
		float open_white = smoothstep(0.46, 0.62, keep);
		// A small, shrinking heart in the densest ridge of the centre lobe, to about +0.4 s.
		// Run 9: smaller, so the white-gold stays in the smallest centre and the lobe body reads orange.
		float heart_r = mix(0.075, 0.035, smoothstep(0.15, 0.40, elapsed));
		float hot_late = smoothstep(0.40, 0.52, keep) * (1.0 - smoothstep(heart_r * 0.40, heart_r, r))
			* smoothstep(0.11, 0.17, elapsed) * (1.0 - smoothstep(0.30, 0.42, elapsed)) * (1.0 - split_lobe_side);
		// Run 8: the +0.3 s heart was a 15 px pinhole in flat apricot. A hot yellow-orange band now rings it on the
		// densest ridges of every lobe, so the flame steps white heart, gold, orange tongue, red-orange edge.
		// Run 9: the band covered most of each lobe's ridge at gain 1.7 and turned it cream. Now it is a tight gold ring,
		// mostly on the centre lobe.
		// Run 10 (Neon on 54a2b1f2): the run 9 ring was too small to glow. Wider again, and the side lobes keep most of it.
		float glow_r = mix(0.16, 0.10, smoothstep(0.15, 0.45, elapsed));
		float glow = smoothstep(0.34, 0.48, keep) * (1.0 - smoothstep(glow_r * 0.45, glow_r, r))
			* smoothstep(0.11, 0.17, elapsed) * (1.0 - smoothstep(0.36, 0.50, elapsed)) * mix(1.0, 0.70, split_lobe_side);
		hot_open *= 1.0 - softened;
		hot_late *= 1.0 - softened;
		glow *= 1.0 - softened;
		// Run 7: the shared ramp's mid is pale amber, which AgX turns beige. Flame and tongues take the same ramp
		// with its green and blue pulled down (fire_vivid), so they read saturated orange to red-orange on screen.
		vec3 flame = fire_vivid(mix(0.30, 0.60, ridge), mix(0.60, 1.30, ridge));
		vec3 embers = fire_vivid(0.28, 0.36 * ridge);
		// Saturated orange tongues through the hold (gain 1.2 at most), deepening to red-orange after +0.4 s.
		float burn = 1.0 - smoothstep(0.38, split_fire_hold_s, elapsed);
		// Run 9: the tongues stay under AgX's cream knee (fire_flame, red at most SPLIT_FLAME_CAP linear), no lift.
		// The dense lobe body sat on the cap as one flat orange: the tongue's heat now follows a deeper ridge, and
		// drifting noise and the baked volume light break its value into hot streaks and darker red-orange folds.
		float deep = smoothstep(0.22, 0.62, keep);
		float licks = fbm(UV * 9.0 + vec2(elapsed * 0.8, -elapsed * 2.2) + vec2(split_lobe_side * 1.7));
		// Run 10: run 9's relief pushed most of the lobe down to linear red 0.40 to 0.75 (matte). Folds stay darker,
		// but the body sits higher, and the late burn no longer drags it to muddy rust.
		float relief_f = mix(0.82, 1.18, licks) * mix(0.90, 1.08, clamp(lit, 0.0, 1.0));
		vec3 tongue = fire_flame(mix(0.40, 0.66, deep) * mix(0.90, 1.0, burn),
			mix(SPLIT_TONGUE_LO * 0.80, SPLIT_TONGUE_HI, deep) * mix(0.80, 1.0, burn) * relief_f, SPLIT_FLAME_CAP);
		vec3 cooling_flame = mix(mix(flame, embers, cool), tongue, smoothstep(0.15, 0.22, elapsed)) * mix(1.0, 0.46, softened);
		cooling_flame = mix(cooling_flame, fire_flame(0.80, SPLIT_GLOW_GAIN, SPLIT_GLOW_CAP), glow * 0.85);
		// Run 10: hot gold filaments where the drifting noise runs hot on each lobe's dense ridges, through about
		// +0.45 s, so every lobe glows from inside (gold under AgX, past bloom) instead of reading as flat paint.
		float filament = smoothstep(0.30, 0.48, keep) * smoothstep(0.46, 0.66, licks)
			* smoothstep(0.13, 0.19, elapsed) * (1.0 - smoothstep(0.36, 0.50, elapsed)) * (1.0 - softened);
		cooling_flame = mix(cooling_flame, fire_flame(0.80, SPLIT_RIDGE_GAIN, SPLIT_RIDGE_CAP), filament * 0.80);
		// The heart: white-gold, not cream (the ramp's top with blue pulled down), in the smallest centre only.
		vec3 heart = fire_flame(1.0, 2.0, 4.0);
		cooling_flame = mix(cooling_flame, heart, hot_late);
		vec3 open_gold = mix(fire_flame(0.85, 1.5, 4.0), heart * 1.1, open_white);
		vec3 fire = mix(cooling_flame, open_gold, hot_open);
		// Opening tongues as run 3. After +0.15 s only the hot ridges stay flame, with a tight, crisp alpha cut.
		// Run 8: the magnified atlas edge was soft and smooth. Fine drifting noise erodes the flame's density before
		// the cut, and the held cut is narrower, so the tongues end in crisp, broken edges.
		float edge_n = fbm(UV * 13.0 + vec2(-elapsed * 1.3, elapsed * 1.7) + vec2(split_lobe_side * 5.3));
		float flame_a = gas.a * mix(0.68, 1.32, edge_n);
		float tongues = smoothstep(0.12, 0.30, flame_a) * mix(0.34, 1.0, ridge);
		// Run 9 (Neon on 2403284b): inside a dense lobe flame_a never drops below the cut, so the silhouette was the
		// smooth, magnified keep threshold. Two scales of drifting noise now erode keep itself before a narrow cut, so
		// the lobes break into ragged tongues with dark gaps instead of a pillow.
		float edge_f = fbm(UV * 27.0 + vec2(elapsed * 2.1, -elapsed * 1.4) + vec2(split_lobe_side * 2.9));
		// Run 10 (Neon on 54a2b1f2): adding the noise both ways lifted faint outer keep into opaque rust islands at
		// +0.6 s. The noise now only erodes keep, and the cut rises from +0.30 s, so the late fire shrinks back toward
		// the hot ridges instead of spreading. The cut is a little wider, with a translucent glowing fringe, so the
		// edge is ragged but not a hard paint cutout.
		float keep_e = keep - max(0.0, 0.5 - edge_n) * 0.40 - max(0.0, 0.5 - edge_f) * 0.30;
		float late_cut = 0.08 * smoothstep(0.30, 0.56, elapsed);
		float held = smoothstep(0.24, 0.29, flame_a * mix(0.80, 1.20, edge_f))
			* smoothstep(0.27 + late_cut, 0.35 + late_cut, keep_e);
		float fringe = smoothstep(0.18 + late_cut, 0.28 + late_cut, keep_e) * smoothstep(0.12, 0.24, flame_a) * 0.28;
		held = max(held, fringe);
		float fire_a = max(max(mix(tongues, held, smoothstep(0.15, 0.24, elapsed)), hot_open * 0.9), hot_late * 0.9);
		// Run 10: R529, fire then gas. The flame thins to faint translucent embers by +0.56 s, under the soot.
		fire_a *= mix(1.0, 0.30, smoothstep(0.40, 0.56, elapsed));
		// Run 7: run 6's soot took the faint outer skirt (alpha from 0.03) at 0.92, and three lobes stacked into a flat
		// ink blot wider than the ship. Soot now takes only the dense body, broken by drifting noise, stops just past
		// the visible flame (radius 0.24 of the card), and is shaded by the baked volume normal for billow relief.
		float billow = fbm(UV * 6.0 + vec2(elapsed * 0.6, -elapsed * 0.9) + vec2(split_lobe_side * 3.7));
		// Run 8: the billow multiplies the soot down in its gaps; it never lifts faint outer alpha into solid soot.
		float body = smoothstep(SPLIT_SOOT_FROM, SPLIT_SOOT_FULL, gas.a) * mix(SPLIT_SOOT_BILLOW, 1.0, billow)
			* (1.0 - smoothstep(SPLIT_SOOT_REACH - 0.10, SPLIT_SOOT_REACH, r));
		// Run 9: at +0.6 s the soot showed the late cells' baked radial wisps as comb hairlines. Late soot now breaks
		// into puffs (a coarse noise cut) and thins out sooner, before the stretched last cells.
		// Run 10: the soot now outlives the flame (thins over 0.46 to 0.70 s, the fire fades over 0.40 to 0.56 s).
		float late = smoothstep(0.34, 0.52, elapsed);
		body *= mix(1.0, smoothstep(0.38, 0.62, billow), late);
		float soot_a = body * smoothstep(0.10, 0.18, elapsed) * (1.0 - smoothstep(0.46, 0.70, elapsed)) * SPLIT_SOOT_ALPHA;
		float relief = clamp(lit * mix(0.70, 1.20, billow), 0.0, 1.0);
		vec3 soot = mix(vec3(SPLIT_SOOT_DARK), vec3(SPLIT_SOOT_LIT), relief * relief) * vec3(1.0, 0.92, 0.86) * fx_gain
			* mix(1.0, 0.65, smoothstep(0.45, 0.85, gas.a));
		// The smoke hugging the tongues catches their light: a faint ember underglow on the hot ridges only.
		soot += fire_vivid(0.30, 0.14) * smoothstep(0.20, 0.30, keep) * burn;
		float cover = fire_a + soot_a * (1.0 - fire_a);
		// Run 10: a half-covered flame edge mixed half its light with the dark soot and read as rust-brown mud. Flame
		// is light: its colour wins the mix sooner than its cover does, so thin flame over soot reads as dim orange.
		float fire_w = min(fire_a * 1.8, 1.0);
		ALBEDO = (fire * fire_w + soot * soot_a * (1.0 - fire_w)) / max(fire_w + soot_a * (1.0 - fire_w), 0.0001);
		float swell = mix(0.54, 1.0, smoothstep(0.0, split_fire_peak_s, elapsed));
		// A staggered lobe stays hidden until its own ignition. The flame gives way to the cold vent after the hold.
		gas.a = cover * swell * (1.0 - smoothstep(split_fire_hold_s, lifetime, elapsed)) * step(born, scene_t);
	} else if (impact_fire) {
		// The pilot PNG has pale RGB (and clips red). Use the baked heat and
		// coverage as data, so the body keeps its faction colour under bloom.
		float cool = mix(1.0, 0.56, smoothstep(0.14, 0.52, elapsed));
		float heat = min(sqrt(keep) * 1.13, 1.0) * cool;
		ALBEDO = metal_fire_color(heat, mix(1.0, 0.46, softened));
		gas.a = smoothstep(0.015, 0.38, gas.a);
		if (ordnance_contact) {
			ALBEDO = min(ALBEDO, vec3(1.0));
			gas.a *= 0.76 * (1.0 - smoothstep(0.06, 0.20, elapsed));
		}
	} else if (glass_core) {
		// Issue 3303 run 2: authored lw_core_glasswright_death stored-light core (drawn-cane opalescent prism).
		vec2 gc = UV - 0.5;
		float gang = atan(gc.y, gc.x);
		float grad = length(gc);
		vec3 gbow = 0.50 + 0.50 * cos(gang * 2.0 + grad * 7.5 + vec3(0.2, 2.3, 4.4));
		float gheat = clamp(keep * 2.1 * mix(1.0, 0.55, smoothstep(0.18, 0.92, age)) * mix(0.78, 1.12, clamp(lit, 0.0, 1.0)), 0.0, 1.0);
		float gfringe = smoothstep(0.05, 0.42, gheat) * (1.0 - smoothstep(0.58, 0.95, gheat));
		vec3 gcyan = vec3(0.42, 0.82, 1.08);
		vec3 gopal = vec3(0.88, 0.96, 1.12);
		vec3 gcol = mix(gcyan * (0.65 + 0.85 * gheat), gopal * 1.35, smoothstep(0.42, 0.88, gheat)) + gbow * gfringe * 0.85;
		ALBEDO = gcol * mix(1.0, 0.58, softened) * fx_gain;
		gas.a = pow(clamp(gas.a * 1.45, 0.0, 1.0), 1.15) * smoothstep(0.01, 0.10, gheat) * 0.92;
	} else if (impact_cell_end > 0.0) {
		// Only the flash is white. Tighten the hottest area and get it off
		// the fire before its first visible roll, even on longer soft cards.
		float hot = smoothstep(0.10, 0.68, keep);
		// Issue 2908 run 9: the Sunward split's opening flash keeps its white first frames, then its tail turns gold
		// over the seam, so the +0.1 s streak is not milky (impact_flash_warm, the split only).
		float warm = impact_flash_warm * smoothstep(0.035, 0.08, elapsed);
		vec3 hot_tint = mix(vec3(1.0, 0.97, 0.92), vec3(1.0, 0.66, 0.22), warm);
		ALBEDO = mix(mix(vec3(1.0, 0.62, 0.27), vec3(1.0, 0.42, 0.06), warm), hot_tint, hot)
			* mix(0.65 + 2.0 * hot, 0.78, softened) * mix(1.0, 0.72, warm) * fx_gain;
		gas.a *= 1.0 - smoothstep(mix(0.045, 0.09, softened), mix(0.10, 0.22, softened), elapsed);
		if (ordnance_contact) {
			ALBEDO = min(ALBEDO * mix(vec3(1.0), metal_mote_tint.rgb, 0.65), vec3(1.0));
			gas.a *= mix(0.66, 0.22, smoothstep(0.0, 1.0 / 60.0, elapsed));
		}
	} else if (metal_death_vapour) {
		ALBEDO = vec3(dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722))) * 0.45;
		gas.a *= smoothstep(0.05, 0.18, elapsed);
	} else if (metal_hit_vapour) {
		float lum = dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722));
		float heat = 1.0 - smoothstep(0.04, 0.22, elapsed);
		if (ordnance_contact) {
			// Lit density inside the puff, dark soot at the edge and after ignition.
			float ember = heat * smoothstep(0.28, 0.72, keep) * mix(1.0, 0.5, fx_calm);
			ALBEDO = mix(vec3(0.035 + lum * 0.10), metal_mote_tint.rgb, ember);
		} else {
			ALBEDO = lum * mix(vec3(0.53), mix(vec3(1.8, 0.81, 0.35), vec3(1.15), fx_calm), heat * keep);
		}
	} else if (meridian_electric) {
		// Issue 3139 runs 6 and 8: discrete electrical layers render additively with their authored Cycles colour,
		// no sunlit-smoke edge dimming, and stay hidden before their staggered born time.
		ALBEDO = gas.rgb * power * fx_gain;
		gas.a *= step(born, scene_t);
	} else if (meridian_smoke) {
		// Issue 3139 run 6: Meridian coolant/ozone vapor keeps volumetric directional shading across the puff.
		ALBEDO = gas.rgb * (0.42 + 0.88 * lit) * power * fx_gain;
		gas.a = clamp(gas.a * 1.15, 0.0, 1.0) * smoothstep(0.0, 0.08, age);
	} else if (metal_mote_tint.a > 0.0) {
		float lum = dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722));
		ALBEDO = lum * metal_mote_tint.rgb / max(dot(metal_mote_tint.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.08);
	}""")


static func _shader_add() -> String:
	return _shader().replace("render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;",
		"render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;")


static func card_material(fx, maps: Dictionary, additive := false) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(_shader_add() if additive else _shader(), 1, "#define ROUTE_BAKED\n",
		"layer pilot add" if additive else "layer pilot")
	for uniform in maps:
		m.set_shader_parameter(uniform, maps[uniform])
	return m


static func tell_material(fx) -> ShaderMaterial:
	return fx.mat(SEAM_TELL, 1, "", "Sunward cut tell")


static func set_impact_cells(m: ShaderMaterial, fire: bool, src = null, ordnance := false) -> void:
	m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, IMPACT_CROP, IMPACT_CROP))
	m.set_shader_parameter("impact_cell_end", 6.0 if fire else 2.0)
	m.set_shader_parameter("impact_fire", fire)
	m.render_priority = 1 if fire else 2
	if fire:
		m.set_shader_parameter("fire_roll_end", FIRE_ROLL_END)
		var faction: String = src.faction if src != null else LOOK.FALLBACK
		var mid := LOOK.core(faction)
		var hot := mid.lerp(Color.WHITE, 0.58)
		var rim := _fire_color(LOOK.of(faction)["death"], "rim", mid)
		if ordnance:
			# An explosive charge burns warm, with the struck hull colouring the edge.
			var charge := LOOK.core(LOOK.FALLBACK)
			hot = charge.lerp(Color.WHITE, 0.58).lerp(hot, 0.25)
			mid = charge.lerp(mid, 0.35)
		m.set_shader_parameter("metal_fire_ramp", fire_ramp(hot, mid, rim))
	var uv: Array = event(HIT)["origin_uv"]
	m.set_shader_parameter("pilot_origin", Vector2(uv[0], uv[1]))


static func draw(fx, key: String, layer: String, p: Vector3, normal: Vector3, at: float, width: float, life: float,
		power: float, pixels := 0.0, calm := false, src = null, parent: Node3D = null,
		velocity := Vector3.ZERO, frame = null, default_pilot_layer := false, death_blast := false) -> MeshInstance3D:
	if (not default_pilot_layer and not SWITCH.on(layer)) or not p.is_finite() or life <= 0.0:
		return null
	if key != HIT and key != MERIDIAN and layer == "sparks": return null
	var surface := layer == "scorch"
	if surface and (not is_instance_valid(parent) or not parent.is_inside_tree()):
		return null
	var attached := is_instance_valid(parent) and parent.is_inside_tree()
	var maps := bindings(key, layer)
	if maps.is_empty():
		var detail := "PILOT.draw: missing registry layer '%s/%s' (check %sregistry.json)" % [key, layer, DIR]
		push_error(detail)
		if fx != null and "notes" in fx and fx.notes is Array:
			fx.notes.append(detail)
		if fx != null and "dstate" in fx and fx.dstate is Dictionary:
			var missed: Array = fx.dstate.get("pilot_missing_layers", [])
			missed.append("%s/%s" % [key, layer])
			fx.dstate["pilot_missing_layers"] = missed
		return null
	var e := event(key)
	var kind: String = e["maps"][layer]["kind"]
	var merid_electric := key == MERIDIAN and layer != "smoke"
	var merid_smoke := key == MERIDIAN and layer == "smoke"
	var merid_no_flow := key == MERIDIAN and not bool(e["maps"][layer].get("flow", layer == "smoke"))
	var make := card_material.bind(fx, maps, merid_electric)
	var pic: MeshInstance3D
	var axis := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	if attached:
		pic = MeshInstance3D.new()
		pic.name = kind
		pic.mesh = fx.pictures().quad
		pic.material_override = make.call()
		pic.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(pic)
		fx.lit_smoke(pic)   # issue 4212: an attached card is lit like a pooled one (fx.picture lights those)
		fx.later(at + life, fx.free_effect.bind(weakref(pic)))
	else:
		pic = fx.picture(kind, make, kind)
		fx.later(at + life, fx.free_picture.bind(weakref(pic), int(pic.get_meta("pic_gen"))))
	# The hit pack's Blender motes are individual compact meshes on curved paths, with no tail or motion streak.
	# Hits of all metal factions reuse those motes and the Mantaflow vapour, even on the fallback hit path.
	var metal_hit_ejecta := key == HIT and not death_blast and layer in ["sparks", "smoke"]
	if metal_hit_ejecta:
		pic.remove_meta("pilot_kind")
		pic.set_meta("metal_hit_ejecta", "droplets" if layer == "sparks" else "vapour")
	else:
		pic.remove_meta("metal_hit_ejecta")
		pic.set_meta("pilot_kind", kind)
	pic.set_meta("fx_picture_kind", layer)
	pic.set_meta("gas_root", p)
	if frame is Transform3D:
		pic.set_meta("spawn_frame", frame)
	pic.extra_cull_margin = width + velocity.length() * life
	pic.global_position = p
	if surface:
		var x := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
		pic.global_transform = Transform3D(Basis(x, axis.cross(x), axis), p + axis * 0.02)
	var m := pic.material_override as ShaderMaterial
	# Co-located cards must sort soot and coolant vapour behind fire and electrical arcs.
	m.render_priority = 0 if (death_blast and layer == "smoke") or merid_smoke else 1
	var uv: Array = e["maps"][layer].get("origin_uv", e["origin_uv"])
	m.set_shader_parameter("pilot_origin", Vector2(uv[0], uv[1]))
	m.set_shader_parameter("pic_shape", Vector2.ONE)
	m.set_shader_parameter("pic_spin", 0.0)
	m.set_shader_parameter("pilot_surface", surface)
	m.set_shader_parameter("pilot_attached", attached and not surface)
	m.set_shader_parameter("metal_hit_vapour", metal_hit_ejecta and layer == "smoke")
	m.set_shader_parameter("metal_death_vapour", death_blast and layer == "smoke")
	m.set_shader_parameter("ordnance_contact", false)
	m.set_shader_parameter("metal_mote_tint", Color.TRANSPARENT)
	m.set_shader_parameter("impact_cell_end", 0.0)
	m.set_shader_parameter("impact_fire", false)
	m.set_shader_parameter("glass_core", false)
	m.set_shader_parameter("meridian_electric", merid_electric)
	m.set_shader_parameter("meridian_smoke", merid_smoke)
	m.set_shader_parameter("meridian_no_flow", merid_no_flow)
	m.set_shader_parameter("meridian_cell_range", Vector2.ZERO)
	m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, 1.0, 1.0))
	m.set_shader_parameter("impact_flash_warm", 0.0)
	if key == GLASS and layer == "core":
		m.set_shader_parameter("glass_core", true)
		m.set_shader_parameter("atlas_rect", Vector4(0.36, 0.34, 0.31, 0.31))
		m.set_shader_parameter("pilot_origin", Vector2(0.515, 0.495))
		m.set_shader_parameter("impact_cell_end", 4.0)
	m.set_shader_parameter("split_fire_peak_s", 0.0)
	m.set_shader_parameter("split_fire_growth", 1.0)
	m.set_shader_parameter("split_fire_clock_s", 0.0)
	m.set_shader_parameter("split_fire_hold_s", 0.0)
	m.set_shader_parameter("split_lobe_side", 0.0)
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("extent", width)
	m.set_shader_parameter("min_pixels", pixels)
	m.set_shader_parameter("tear_normal", pic.global_basis.inverse() * axis if attached and not surface else axis)
	m.set_shader_parameter("directional", 1.0 if key == MERIDIAN or layer in ["smoke", "sparks"] else 0.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("intensity", minf(power, 1.0) if calm else power)
	if layer in ["flash", "core"]:
		m.set_shader_parameter("soft_flash", 1.0 if calm else 0.0)
		m.set_shader_parameter("calm_intensity", 1.0)
		m.set_shader_parameter("fade_soft_opacity", true)
	fx.record_spawn(src, p, surface, frame)
	if src != null and frame is Transform3D and (key != HIT or death_blast) and not surface:
		var kind_name := {"flash": "death flash", "core": "death fireball", "smoke": "death puff"}
		if kind_name.has(layer): fx.record_surface_origin(src, kind_name[layer], pic.global_position, frame)
	return pic


## The shared baked flash and hot fireball. Width is the cropped card, which
## is also the footprint the caller books before either layer can go bright.
static func impact_blast(fx, s, p: Vector3, n: Vector3, at: float, width: float, pixels: float,
		life: float, soft: bool, fire: bool, frame, anchor: Node3D = null, death := false, ordnance := false) -> MeshInstance3D:
	var pic := draw(fx, HIT, "core" if fire else "flash", p, n, at, width, life,
		3.8 if fire else 4.2, pixels, soft, s, anchor, Vector3.ZERO, frame, true, death)
	if pic != null:
		var mat := pic.material_override as ShaderMaterial
		mat.set_shader_parameter("ordnance_contact", ordnance)
		set_impact_cells(mat, fire, s, ordnance)
	return pic


## The weapon fireball, then cold gas. Use the caller's blast size and flash permit.
## A split (split_growth > 0) draws its larger footprint as overlapping lobes of the same card.
static func death_fireball(fx, s, p: Vector3, n: Vector3, width: float, pixels: float, soft: bool,
		frame, anchor: Node3D = null, push := Vector3.ZERO, life := 0.30, split_growth := 0.0,
		cut_normal := Vector3.ZERO, hull_xf = null, box := AABB()) -> bool:
	var growth := maxf(split_growth, 1.0)
	var split := split_growth > 0.0
	var fire_life := SPLIT_FIRE_END if split else life
	var centre := minf(growth, SPLIT_LOBE_MAX) if split else 1.0
	var body := impact_blast(fx, s, p, n, fx.now, width * centre, pixels * centre, fire_life, soft, true, frame, anchor, true)
	if body == null: return false
	var axis := n.normalized() if n.length_squared() > 0.0001 else Vector3.UP
	var rise := split_rise(axis, cut_normal, hull_xf)
	if split:
		_split_lobe(body, life, centre, SPLIT_FIRE_HOLD, 0.0, 0.0)
		# Two smaller side lobes ignite just after the centre, one each way along the cut seam, overlapping it.
		var side := centre * SPLIT_SIDE_LOBE
		if growth > centre + 0.001:
			var at := split_lobe_centres(p, axis, rise, width * centre, hull_xf, box, cut_normal)
			for i in SPLIT_LOBE_DELAYS.size():
				var delay: float = SPLIT_LOBE_DELAYS[i]
				var lobe := impact_blast(fx, s, at[i], n, fx.now + delay, width * side, pixels * side, fire_life - delay,
					soft, true, null, anchor, true)
				if lobe == null: continue
				lobe.set_meta("split_extra", true)
				lobe.set_meta("split_lobe_root", p)
				# Side lobes sort under the centre lobe, so its tongues stay in front of their soot.
				(lobe.material_override as ShaderMaterial).render_priority = 0
				_split_lobe(lobe, life, 1.0, SPLIT_FIRE_HOLD - delay, SPLIT_LOBE_SPIN[i], 1.0)
	if fx.quality == "low": return true
	var attached := is_instance_valid(anchor) and anchor.is_inside_tree()
	if split:
		# Compact curling puffs of the shared vent gas (R546 tint) rise from the cut behind the last orange rolls,
		# leaning both ways along the seam, instead of one long flat cone off the ship.
		var amount := minf(LOOK.smoke(s.faction) * 8.0, 1.0) # A core collapse releases more gas than a vent wisp.
		for i in 2:
			var at: float = fx.now + SPLIT_PLUME_AT + SPLIT_GAS_LAG * i
			# Run 6: the gas leaves the open gap toward the hull's top and leans both ways along the tear. Run 5 aimed it
			# along the tear, through the far half (hidden at camera 26) and across it as a ")" arc at camera 170. Short
			# and wide, so each puff rolls at the cut.
			var lean := (rise + axis * SPLIT_GAS_SPREAD * (1.0 if i == 0 else -1.0)).normalized()
			var plume := PLUME.puff(fx, s.faction, p, lean, at, width * growth * SPLIT_GAS_SHARE,
				fx.now + SPLIT_PLUME_END - at, amount, Vector3.ZERO if attached else push, SPLIT_GAS_DENSITY, SPLIT_GAS_WIDTH, false,
				anchor)
			if plume == null: continue
			var mat := plume.material_override as ShaderMaterial
			mat.set_shader_parameter("split_stream", false)
			mat.set_shader_parameter("loop_curl", SPLIT_GAS_CURL)
			mat.set_shader_parameter("loop_tip", SPLIT_GAS_TIP)
			mat.set_shader_parameter("loop_tip_end", SPLIT_GAS_TIP_END)
			mat.render_priority = 0
			if frame is Transform3D:
				plume.set_meta("spawn_frame", frame)
				fx.record_surface_origin(s, "death puff", p, frame)
			fx.record_spawn(s, p, false, frame)
		return true
	var local := anchor.to_local(p) if attached else p
	var local_dir := anchor.global_basis.inverse() * n if attached else n
	fx.later(fx.now + life * 0.40, func l_death_vapour() -> void:
		if attached and (not is_instance_valid(anchor) or not anchor.is_inside_tree() or anchor.is_queued_for_deletion()): return
		var site := anchor.to_global(local) if attached else local
		var vapour_axis := (anchor.global_basis * local_dir).normalized() if attached else n
		var pose = anchor.global_transform * Transform3D(Basis.IDENTITY,
			-Vector3(anchor.get_meta("piece_cen", Vector3.ZERO))) if attached else frame
		draw(fx, HIT, "smoke", site, vapour_axis, fx.now, width * 1.2, 0.43, 0.72,
			0.0, false, s, anchor if attached else null, push, pose, true, true))
	return true


## The other direction in the break plane, at right angles to the tear (tear_normal), turned toward the hull's top.
## The break plane's normal is cut_normal (the hull's length, when the caller has nothing better).
static func split_rise(axis: Vector3, cut_normal: Vector3, hull_xf = null) -> Vector3:
	var up := Vector3.UP
	var normal := cut_normal
	if hull_xf is Transform3D:
		var xf: Transform3D = hull_xf
		up = xf.basis.y.normalized()
		if normal.length_squared() < 0.0001: normal = xf.basis.x
	var rise := normal.cross(axis)
	if rise.length_squared() < 0.0001: rise = up - axis * up.dot(axis)
	if rise.length_squared() < 0.0001: rise = axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.FORWARD)
	rise = rise.normalized()
	return -rise if rise.dot(up) < 0.0 else rise


## Issue 2908 run 6: the two side lobes' centres. Each sits in the break plane (normal cut_normal, the hull's length
## when the caller has nothing better), at most SPLIT_LOBE_REACH of the centre lobe's visible flame radius from it, and
## inside the hull's cross section there (box, in the frame hull_xf). Artoo on PR 2979 (9102f4fa): an oblique break
## tilts the plane, so after the cross-section clamp the centre slides along the hull's length back onto that plane.
static func split_lobe_centres(p: Vector3, axis: Vector3, rise: Vector3, centre_width: float, hull_xf = null,
		box := AABB(), cut_normal := Vector3.ZERO) -> Array[Vector3]:
	var normal := cut_normal
	if normal.length_squared() < 0.0001 and hull_xf is Transform3D:
		var frame: Transform3D = hull_xf
		normal = frame.basis.x
	if normal.length_squared() < 0.0001: normal = rise.cross(axis)
	normal = normal.normalized()
	var along := axis - normal * axis.dot(normal)
	along = along.normalized() if along.length_squared() > 0.0001 else rise.cross(normal).normalized()
	var lift := normal.cross(along).normalized()
	if lift.dot(rise) < 0.0: lift = -lift
	var radius := centre_width * SPLIT_FLAME_RADIUS
	var out: Array[Vector3] = []
	for i in SPLIT_LOBE_ALONG.size():
		var o := (Vector2(SPLIT_LOBE_ALONG[i], SPLIT_LOBE_LIFT[i]) * radius).limit_length(radius * SPLIT_LOBE_REACH)
		var off := along * o.x + lift * o.y
		if hull_xf is Transform3D and box.has_volume():
			# Clamp the centre into the cross section (local y and z of the box), then slide it along the hull's
			# length back onto the tilted plane, and keep it within reach (shrinking toward p stays inside both).
			var xf: Transform3D = hull_xf
			var local := xf.affine_inverse() * (p + off)
			local.y = clampf(local.y, box.position.y, box.end.y)
			local.z = clampf(local.z, box.position.z, box.end.z)
			var slope := xf.basis.x.dot(normal)
			if absf(slope) > 0.0001: local.x -= (xf * local - p).dot(normal) / slope
			off = (xf * local - p).limit_length(radius * SPLIT_LOBE_REACH)
		out.append(p + off)
	return out


static func _split_lobe(card: MeshInstance3D, clock: float, growth: float, hold: float, spin: float, side: float) -> void:
	var mat := card.material_override as ShaderMaterial
	mat.set_shader_parameter("split_fire_peak_s", clock * 0.28)
	mat.set_shader_parameter("split_fire_growth", growth)
	mat.set_shader_parameter("split_fire_clock_s", clock)
	mat.set_shader_parameter("split_fire_hold_s", hold)
	mat.set_shader_parameter("split_lobe_side", side)
	mat.set_shader_parameter("pic_spin", spin)


static func flash(fx, key: String, stock: MeshInstance3D, p: Vector3, normal: Vector3, src = null) -> bool:
	var m := stock.material_override as ShaderMaterial
	if m == null:
		return false
	var divisor: float = maxf(float(m.get_shader_parameter("size_divisor")), 1.0)
	var width: float = float(m.get_shader_parameter("extent")) / divisor
	var floor_px: float = float(m.get_shader_parameter("min_pixels")) / divisor
	var frame = stock.get_meta("spawn_frame") if stock.has_meta("spawn_frame") else null
	var pic := draw(fx, key, "flash", p, normal, float(m.get_shader_parameter("born")), width,
		float(m.get_shader_parameter("lifetime")), float(m.get_shader_parameter("intensity")), floor_px,
		float(m.get_shader_parameter("soft_flash")) > 0.0, src, null, Vector3.ZERO, frame, true)
	if pic == null:
		return false
	stock.hide()
	return true


# GLB vertices are already converted to Y-up by Blender. Motion records are in the original Z-up card coordinates.
static func _card(values: Array) -> Vector3:
	return Vector3(values[0], values[2], -values[1])


static func _piece_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D: return node
	var meshes := node.find_children("*", "MeshInstance3D", true, false)
	return meshes[0] as MeshInstance3D if not meshes.is_empty() else null


static func _cold_shell(source: Material) -> Material:
	var mat := source.duplicate() as Material
	if mat is ShaderMaterial:
		# Keep the live shader, textures and paint settings. Detached skin has no running lights,
		# active holes or crawling fracture web. The hull's original finish still catches light.
		for key in ["fx_power", "fx_mouth_count", "fx_scorch_count", "fx_weather"]:
			mat.set_shader_parameter(key, 0)
		# The powered-down glass reads its dye from the emission map before the
		# death shader shuts off the light. Preserve that map and its paint mask.
		mat.set_shader_parameter("death_hold", 1.0)
		mat.set_shader_parameter("fx_strain_k", Vector3.ZERO)
		mat.set_shader_parameter("glass_web_span", Vector2.ZERO)
	elif mat is BaseMaterial3D:
		mat.emission_enabled = false
	return mat


static func _chart_weights(p: Vector3, tri: PackedVector3Array) -> Vector3:
	var w := Geometry3D.get_triangle_barycentric_coords(p, tri[0], tri[1], tri[2])
	if w.x >= 0.0 and w.y >= 0.0 and w.z >= 0.0:
		return w
	# Stop at the selected chart's edge, rather than pulling an unrelated
	# pane, label or light out of the next UV island.
	var closest := tri[0]
	var best := INF
	for i in 3:
		var q := Geometry3D.get_closest_point_to_segment(p, tri[i], tri[(i + 1) % 3])
		var d := p.distance_squared_to(q)
		if d < best:
			best = d
			closest = q
	return Geometry3D.get_triangle_barycentric_coords(closest, tri[0], tri[1], tri[2])


static func _chart_tangents(tri: PackedVector3Array, uv: PackedVector2Array, normals: PackedVector3Array,
		to_card: Basis, pending: Dictionary, deadline: int) -> PackedFloat32Array:
	var u1 := uv[1] - uv[0]
	var u2 := uv[2] - uv[0]
	var det := u1.cross(u2)
	if absf(det) < 1e-12: return PackedFloat32Array()
	var e1 := to_card * (tri[1] - tri[0])
	var e2 := to_card * (tri[2] - tri[0])
	var u := ((e1 * u2.y - e2 * u1.y) / det).normalized()
	var v := ((e2 * u1.x - e1 * u2.x) / det).normalized()
	var tangents: PackedFloat32Array = pending.get("tangents", PackedFloat32Array())
	pending.erase("tangents")
	tangents.resize(normals.size() * 4)
	for i in range(int(pending.get("normal", 0)), normals.size()):
		if (i & 127) == 0 and Time.get_ticks_usec() >= deadline:
			pending["normal"] = i
			pending["tangents"] = tangents
			return PackedFloat32Array()
		var n := normals[i]
		var t := u.slide(n).normalized()
		if t.is_zero_approx(): t = v.cross(n).normalized()
		tangents[i * 4] = t.x
		tangents[i * 4 + 1] = t.y
		tangents[i * 4 + 2] = t.z
		tangents[i * 4 + 3] = -1.0 if n.cross(t).dot(v) < 0.0 else 1.0
	return tangents


static func _painted_mesh(baked: Mesh, patch: Dictionary, metres_per_card_unit: float, pending: Dictionary, deadline: int,
		baked_entry: Dictionary = {}, precomputed: Dictionary = {}) -> ArrayMesh:
	var surf_count := int(baked_entry.get("surface_count", -1)) if not baked_entry.is_empty() else (baked.get_surface_count() if baked != null else 0)
	if surf_count != 2: return null
	var mesh: ArrayMesh = pending.get("mesh")
	if mesh == null:
		var arrays: Array
		if not precomputed.is_empty() and not baked_entry.is_empty():
			arrays = (baked_entry["s0"] as Array).duplicate()
			var p_uv: PackedVector2Array = precomputed["uv"]
			var p_colors: PackedColorArray = precomputed["colors"]
			var p_tangents: PackedFloat32Array = precomputed["tangents"]
			if not p_uv.is_empty():
				if not p_tangents.is_empty(): arrays[Mesh.ARRAY_TANGENT] = p_tangents
				arrays[Mesh.ARRAY_TEX_UV] = p_uv
			if not p_colors.is_empty(): arrays[Mesh.ARRAY_COLOR] = p_colors
		else:
			arrays = pending["arrays"] if pending.has("arrays") else ((baked_entry["s0"] as Array).duplicate() if not baked_entry.is_empty() else baked.surface_get_arrays(0))
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			# The geometry-only GLB separates its two surfaces but has no hull UVs.
			# Glass uses the live triangle's UVs per hull unit, not a rescale of its
			# atlas island to fit the shard's bounds. The edge and underside are separate.
			var chart: PackedVector2Array = patch["uv"]
			var w: Vector3 = (patch["weights"] as Vector3).clamp(Vector3.ZERO, Vector3.ONE)
			w /= maxf(w.x + w.y + w.z, 0.001)
			var bounds: AABB = baked_entry["aabb"] if not baked_entry.is_empty() else baked.get_aabb()
			var colors: PackedColorArray = patch["colors"]
			# Take exclusive ownership before writing to avoid a packed-array copy on resume.
			var painted_colors: PackedColorArray = pending.get("colors", PackedColorArray())
			pending.erase("colors")
			if not colors.is_empty(): painted_colors.resize(points.size())
			var uv: PackedVector2Array = pending.get("uv", PackedVector2Array())
			pending.erase("uv")
			if not chart.is_empty(): uv.resize(points.size())
			var tri: PackedVector3Array = patch["triangle"]
			var contact: Vector3 = patch["contact"]
			var to_hull := Basis(Vector3.UP, -PI * 0.5).scaled(Vector3.ONE * metres_per_card_unit)
			for i in range(int(pending.get("next", 0)), points.size()):
				if (i & 127) == 0 and Time.get_ticks_usec() >= deadline:
					pending.merge({"next": i, "arrays": arrays, "uv": uv, "colors": painted_colors}, true)
					return null
				var u := clampf((points[i].x - bounds.position.x) / maxf(bounds.size.x, 0.001), 0, 1)
				var v := clampf((points[i].z - bounds.position.z) / maxf(bounds.size.z, 0.001), 0, 1) * (1.0 - u)
				var bary := w.lerp(Vector3(1.0 - u - v, u, v), 0.55)
				if metres_per_card_unit > 0.0:
					bary = _chart_weights(contact + to_hull * points[i], tri)
				if not chart.is_empty(): uv[i] = chart[0] * bary.x + chart[1] * bary.y + chart[2] * bary.z
				if not colors.is_empty(): painted_colors[i] = colors[0] * bary.x + colors[1] * bary.y + colors[2] * bary.z
			if not uv.is_empty():
				if metres_per_card_unit > 0.0 and arrays[Mesh.ARRAY_NORMAL] != null:
					# Geometry-only GLBs have no tangents. Keep the hull's normal/finish
					# maps in the new UV frame, even where the UV edge is clamped.
					var tangents := _chart_tangents(tri, chart, arrays[Mesh.ARRAY_NORMAL], to_hull.inverse(), pending, deadline)
					if pending.has("tangents"):
						pending.merge({"next": points.size(), "arrays": arrays, "uv": uv, "colors": painted_colors}, true)
						return null
					if not tangents.is_empty(): arrays[Mesh.ARRAY_TANGENT] = tangents
				arrays[Mesh.ARRAY_TEX_UV] = uv
			if not painted_colors.is_empty(): arrays[Mesh.ARRAY_COLOR] = painted_colors
			pending.clear()
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if precomputed.is_empty() and deadline >= 0 and Time.get_ticks_usec() >= deadline:
			pending["mesh"] = mesh
			return null
	else:
		pending.clear()
	var s1: Array = baked_entry["s1"] if not baked_entry.is_empty() else baked.surface_get_arrays(1)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s1)
	return mesh


static func _scrap_data(fx, baked_entry: Dictionary, source, spec: Dictionary, card_length: float, prep: Dictionary, deadline: int) -> Dictionary:
	var baked: Mesh = baked_entry.get("mesh")
	if baked == null: return {}
	var l: float = source.hull.L
	var hint: Vector3 = source.hull.c + Basis(Vector3.UP, -PI * 0.5) * Vector3(spec["site"]) * (l / card_length)
	var patch: Dictionary = prep["patch"] if prep.has("patch") else FRAGMENTS.paint_patch(source, hint, Vector3.UP)
	if patch.is_empty():
		# A real ring has empty space between its panes. Use the nearest plating to
		# the same cell, rather than copying another piece's colour or a flat fallback tint.
		var contact: Dictionary = source.hull.contact_surface(hint, Vector3.UP, true)
		if not contact.is_empty(): patch = FRAGMENTS.paint_patch(source, contact.p, contact.n)
	if patch.is_empty():
		patch = FRAGMENTS.paint_patch(source, source.hull.c, Vector3.UP)
	if patch.is_empty(): return {}
	var bounds: AABB = baked_entry["aabb"]
	var inverse_depth := 1.0 / maxf(bounds.size.y, 0.001)
	var depth := Vector4(0.0, -inverse_depth, 0.0, bounds.end.y * inverse_depth)
	# The forked lattice rib is structure, not a pane. Projecting a window's
	# emission dye onto that narrow crown made it a solid amber L.
	if spec["rib"]:
		var inside: Material = fx.wreck_interior(prep["interior_source"], source.faction, l)
		return {"mesh": baked, "surface": prep["interior_source"], "skin": inside, "uv": PackedVector2Array(), "interior": inside, "depth": depth}
	var texel_scale := l * SCRAP_LENGTH * float(spec["scale"]) / card_length if source.faction == "glasswrights" else 0.0
	var pending: Dictionary = prep.get_or_add("chart", {})
	var mesh := _painted_mesh(baked, patch, texel_scale, pending, deadline, baked_entry)
	if not pending.is_empty():
		prep["patch"] = patch
		prep["baked"] = baked_entry
		return {}
	if mesh == null: return {}
	# Issue 3064 run 2 (Neon look r1: dull flat-grey backs): the cut and underside wear the same back face as the Jolt
	# plates, the hull's own authored inside at its chart scale (debris.gd backing_material).
	var back: ShaderMaterial = load("res://fx/layers/debris.gd").backing_material(fx, source, source.faction)
	return {"mesh": mesh, "surface": patch["material"], "skin": _cold_shell(patch["material"]), "uv": patch["uv"],
		"interior": back, "depth": depth, "inner_density": float(FRAGMENTS.inner_finish(source).get("density", 0.0)),
		"glass": source.faction == "glasswrights"}


static func _mount_scrap(data: Dictionary) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var mesh: ArrayMesh = data["mesh"]
	part.mesh = mesh
	part.set_surface_override_material(0, data["skin"])
	for i in range(1, mesh.get_surface_count()):
		part.set_surface_override_material(i, data["interior"])
	part.set_meta("pilot_paint_uv", data["uv"])
	part.set_meta("pilot_paint_source", data["surface"])
	part.set_meta("pilot_interior", data["interior"])
	part.set_instance_shader_parameter(&"rupture_depth_plane", data["depth"])
	part.set_meta("pilot_inner_density", float(data.get("inner_density", 0.0)))
	# Run 3 (Neon look r2: the Prism scrap backs read pale grey putty): a Glasswright scrap's back is its own glass.
	part.set_instance_shader_parameter(&"glass", 1.0 if data.get("glass", false) else 0.0)
	return part


# The back face's chart scale on a thrown scrap: its inside chart cycles per world unit and world units per mesh unit.
static func _scale_backing(part: MeshInstance3D, world_per_unit: float) -> void:
	part.set_instance_shader_parameter(&"surface_k", Vector3(0.0, float(part.get_meta("pilot_inner_density", 0.0)), world_per_unit))


class Fracture extends Node3D:
	var fx: Node3D
	var born: float
	var drag: float
	var travel: float
	var inherited: Vector3
	var rows: Array = []

	func _process(_dt: float) -> void:
		var age := maxf(0.0, float(fx.now) - born)
		position = inherited * age
		for row in rows:
			var t := maxf(0.0, age - float(row["release_seconds"]))
			var part: Node3D = row["node"]
			part.position = row["pivot"] + row["velocity"] * ((1.0 - exp(-drag * t)) / drag * travel)
			var spin: Vector3 = row["spin"] * t
			# Blender applies X, then Y, then Z. Keep their order after converting the axes to Y-up.
			part.basis = Basis(Vector3.UP, spin.y) * Basis(Vector3.BACK, spin.z) * Basis(Vector3.RIGHT, spin.x)
			if row.has("scale"):
				part.scale = Vector3.ONE * float(row["scale"])
				part.visible = age >= float(row["release_seconds"])


static func _packed_piece(path: String) -> PackedScene:
	if ResourceLoader.exists(DIR + path, "PackedScene"):
		return load(DIR + path) as PackedScene
	return null


## Issue 3009 (Astra P3): the first kill of a battle loaded the baked flash, core and vapour maps from disk mid-fight
## (Dec 5 PC bench, scene_gate deaths: the vapour 19 to 23 ms a quarter second after the first frigate kill, the kill frame
## 35 ms). This loads every pilot map the battle's ships can draw (the Sunward heavy hit, which every metal death's
## fireball, vapour and drum pops use, and each ship's own pilot death), plus the fire ramp of each faction present, and
## returns the cards: fx keeps them for the battle (dstate "pilot_cards"), so the maps stay loaded. The same maps and
## material a kill makes; nothing about the look changes. fx.prepare_battle_hulls calls it under the load cover.
static func _card_stock(fx) -> Array:
	var keys: Array = [HIT, SUNWARD]
	var factions: Array = []
	for value in fx.ships.values():
		var key := death_key(value)
		if not key.is_empty() and not keys.has(key): keys.append(key)
		if not value.squadron and not factions.has(value.faction): factions.append(value.faction)
		if not value.squadron and value.faction == event(MERIDIAN).get("faction") and not keys.has(MERIDIAN):
			keys.append(MERIDIAN)
	return [keys, factions]


static func card_stock_key(fx) -> String:
	var stock := _card_stock(fx)
	stock[0].sort()
	stock[1].sort()
	return str(stock)


# Issue 3990: each prepared card names what it draws, "card:<event>" for a baked event's layer and "ramp:<faction>" for a
# faction's fire ramp, so a kept stage's delta warm-up (fx.gd warmup_delta) draws only the signatures new to it.
const CARD_SIG := &"pilot_card_sig"


static func event_sig(key: String) -> String:
	return "card:%s" % key


static func ramp_sig(faction: String) -> String:
	return "ramp:%s" % faction


# The signatures of the cards this roster calls for (_card_stock): the set fx_stage_warm.gd notes and plans.
static func card_sigs(fx) -> Array:
	var stock := _card_stock(fx)
	var sigs: Array = []
	for key in stock[0]:
		sigs.append(event_sig(str(key)))
	for faction in stock[1]:
		sigs.append(ramp_sig(str(faction)))
	return sigs


static func card_sig(m: Resource) -> String:
	return str(m.get_meta(CARD_SIG, "")) if m != null else ""


# Issue 4106: pilot card atlas paths (path -> bucket) needed for threaded prefetching.
static func warm_paths_for(fx = null, only_factions: Array = [], scoped := false) -> Dictionary:
	if scoped and only_factions.is_empty():
		return {}
	var keys: Array = []
	if not only_factions.is_empty():
		var seen := {}
		for raw in only_factions:
			seen[FactionIds.canon(str(raw))] = true
		keys.append(HIT)
		if seen.has("sunward"):
			keys.append(SUNWARD)
		if seen.has("glasswrights"):
			keys.append(GLASS)
		if seen.has("meridian"):
			keys.append(MERIDIAN)
	elif fx != null and "ships" in fx:
		keys = _card_stock(fx)[0]
	else:
		keys = [HIT, SUNWARD, GLASS, MERIDIAN]
	var out := {}
	for key in keys:
		var kstr := str(key)
		var layers: Variant = event(kstr).get("maps")
		if not (layers is Dictionary):
			continue
		var bucket := _event_bucket(kstr)
		for layer in layers:
			var row: Variant = layers[layer]
			if not (row is Dictionary) or not (row.get("kind") is String):
				continue
			for uniform in CHANNELS:
				var path := _path(str(row["kind"]), CHANNELS[uniform])
				if ResourceLoader.exists(path, "Texture2D"):
					out[path] = bucket
	return out


static func prepare_card_tasks(fx) -> Array:
	var stock := _card_stock(fx)
	var keys: Array = stock[0]
	var factions: Array = stock[1]
	var tasks: Array = []
	for key in keys:
		var layers: Variant = event(str(key)).get("maps")
		if not (layers is Dictionary):
			continue
		for layer in layers:
			tasks.append(["layer", str(key), str(layer)])
	for faction in factions:
		for ordnance in [false, true]:
			tasks.append(["ramp", str(faction), ordnance])
	return tasks


static func prepare_card_task(fx, task: Array) -> Resource:
	var kind := str(task[0])
	if kind == "layer":
		var key := str(task[1])
		var layer := str(task[2])
		var maps := bindings(key, layer)
		if maps.is_empty():
			return null
		var m := card_material(fx, maps, key == MERIDIAN and layer != "smoke")
		m.set_shader_parameter("born", fx.now)
		m.set_shader_parameter("intensity", 0.01)
		m.set_shader_parameter("extent", 0.5 * fx.unit)
		m.set_meta(CARD_SIG, event_sig(key))
		return m
	var core := bindings(HIT, "core")
	if core.is_empty():
		return null
	var faction := str(task[1])
	var ordnance := bool(task[2])
	var rm := card_material(fx, core)
	rm.set_shader_parameter("born", fx.now)
	rm.set_shader_parameter("intensity", 0.01)
	rm.set_shader_parameter("extent", 0.5 * fx.unit)
	set_impact_cells(rm, true, _FactionSrc.new(faction), ordnance)
	rm.set_meta(CARD_SIG, ramp_sig(faction))
	return rm


static func prepare_cards(fx) -> Array[Resource]:
	var out: Array[Resource] = []
	for task in prepare_card_tasks(fx):
		var m := prepare_card_task(fx, task)
		if m != null:
			out.append(m)
	return out


# set_impact_cells reads only .faction from its source.
class _FactionSrc:
	var faction := ""
	func _init(f: String) -> void:
		faction = f


# Draw the shared cards (prepare_cards) and seam ribbon
# under the battle load cover. Keep their resources after the stand-ins leave.
# only (issue 3990, Astra R1): the card signatures to draw (card_sigs; fx.gd warmup_delta passes the ones new to a kept
# stage). Empty draws every card and the seam ribbon (the full warm-up). Given, it draws only the cards it names and no
# ribbon (the stage's first full warm-up drew the ribbon and every card it already knows), and returns only those.
static func warm_draws(fx, parent: Node3D, only: Array = []) -> Array[Resource]:
	var cards: Array = fx.dstate.get("pilot_cards", [])
	if cards.is_empty():
		cards = prepare_cards(fx)
		fx.dstate["pilot_cards"] = cards
	if not only.is_empty():
		var picked: Array[Resource] = []
		for c in cards:
			if only.has(card_sig(c)):
				picked.append(c)
		for i in picked.size():
			_warm_card(fx, parent, picked[i], i)
		return picked
	var baked: ShaderMaterial = null
	for i in cards.size():
		_warm_card(fx, parent, cards[i], i)
		if baked == null: baked = cards[i]
	var tell := MeshInstance3D.new()
	tell.name = "PilotWarmTell"
	tell.mesh = seam_mesh(PackedVector3Array([Vector3.LEFT, Vector3.RIGHT]))
	var seam := tell_material(fx)
	seam.set_shader_parameter("opening", Vector2(fx.now - 0.5, fx.now))
	seam.set_shader_parameter("half_span", 1.0)
	tell.material_override = seam
	tell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(tell)
	var keep: Array[Resource] = [baked, seam]
	for c in cards:
		if c != baked: keep.append(c)
	return keep


# One warm card: the shared quad with the card's material, unshadowed, in the warm grid.
static func _warm_card(fx, parent: Node3D, m: Resource, i: int) -> void:
	var card := MeshInstance3D.new()
	card.name = "PilotWarmCard" if i == 0 else "PilotWarmCard%d" % i
	card.mesh = fx.pictures().quad
	card.material_override = m
	(m as ShaderMaterial).set_shader_parameter("born", fx.now)
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	card.position = Vector3((i % 4) * 0.6, 1.5 + (i / 4) * 0.6, 0.0) * fx.unit
	parent.add_child(card)


static func _baked_scrap(path: String) -> Dictionary:
	if _scrap_meshes.has(path):
		return _scrap_meshes[path]
	var pack := _packed_piece(path)
	var part := pack.instantiate() as Node3D if pack != null else null
	var entry := {}
	if part != null:
		var mi := _piece_mesh(part)
		if mi != null and mi.mesh != null:
			var mesh := mi.mesh
			var sc := mesh.get_surface_count()
			entry = {
				"mesh": mesh,
				"aabb": mesh.get_aabb(),
				"surface_count": sc,
				"s0": mesh.surface_get_arrays(0) if sc >= 1 else [],
				"s1": mesh.surface_get_arrays(1) if sc >= 2 else [],
			}
		part.free()
	_scrap_meshes[path] = entry
	return entry


# Pure-CPU off-thread scrap paint work packet (issue 4109). Holds zero Node, Mesh, Material, or RenderingServer references.
class ScrapWork extends RefCounted:
	var abort = null
	var cancelled := false
	var tm: TriangleMesh = null
	var hull_c := Vector3.ZERO
	var hull_L := 0.0
	var hull_box := AABB()
	var hull_sp := PackedVector3Array()
	var hull_sn := PackedVector3Array()
	var ranges: Array = []
	var specs: Array = []
	var card_length := 1.0
	var is_glass := false
	var results: Array = []
	var done := false

	func is_cancelled() -> bool:
		return cancelled or (abort != null and abort.cancelled())


static func _worker_ray(w: ScrapWork, from: Vector3, dir: Vector3) -> Dictionary:
	if is_same(w.tm, null):
		return {}
	var h: Dictionary = w.tm.intersect_ray(from, dir.normalized())
	if h.is_empty():
		return {}
	var n: Vector3 = h["normal"]
	if n.dot(dir) > 0.0:
		n = -n
	return {"p": h["position"], "n": n.normalized()}


# Drift guard: pure-CPU worker mirror of fx_hull.gd:contact_surface(); keep fallback surface search in sync.
static func _worker_contact_surface(w: ScrapWork, point: Vector3, outward: Vector3) -> Dictionary:
	if is_same(w.tm, null) or not point.is_finite():
		return {}
	var normal := outward.normalized() if outward.is_finite() and not outward.is_zero_approx() else Vector3.UP
	var near := maxf(w.hull_L * 0.025, 0.005)
	var exact := maxf(w.hull_L * 0.000001, 0.000001)
	var hit := _worker_ray(w, point + normal * near, -normal)
	var best: Dictionary = {}
	var distance := near
	if not hit.is_empty():
		var d := point.distance_to(hit["p"])
		if d <= exact:
			return {"p": point, "n": hit["n"]}
		if d <= distance:
			best = hit
			distance = d
	for axis in [Vector3.UP, Vector3.RIGHT, Vector3.BACK]:
		for side in [-1.0, 1.0]:
			var dir: Vector3 = axis * side
			hit = _worker_ray(w, point + dir * near, -dir)
			if hit.is_empty():
				continue
			var d := point.distance_to(hit["p"])
			if d <= exact:
				return {"p": point, "n": hit["n"]}
			if d <= distance:
				best = hit
				distance = d
	if not best.is_empty():
		return best
	var diag: float = w.hull_box.size.length() + point.distance_to(w.hull_c) + 0.01
	hit = _worker_ray(w, point + normal * diag, -normal)
	if not hit.is_empty():
		return hit
	var nearest := INF
	for i in w.hull_sp.size():
		if (i & 127) == 0 and w.is_cancelled():
			return {}
		var d := point.distance_squared_to(w.hull_sp[i])
		if d < nearest:
			nearest = d
			hit = {"p": w.hull_sp[i], "n": w.hull_sn[i]}
	return hit


# Drift guard: pure-CPU worker mirror of fx_fragments.gd:paint_patch(); keep face/barycentric sampling in sync.
static func _worker_paint_patch(w: ScrapWork, p: Vector3, out: Vector3) -> Dictionary:
	if is_same(w.tm, null):
		return {}
	var hit: Dictionary = w.tm.intersect_segment(p + out * w.hull_L, p - out * w.hull_L)
	if hit.is_empty():
		return {}
	var face := int(hit["face_index"])
	var found_row: Dictionary = {}
	var at := Vector3.ZERO
	var corners := Vector3i.ZERO
	for row: Dictionary in w.ranges:
		var start := int(row["start"])
		if face >= start and face < start + int(row["count"]):
			found_row = row
			at = (row["to_part"] as Transform3D) * (hit["position"] as Vector3)
			corners = HULL.face_corners(face - start, bool(row["strip"]))
			break
	if found_row.is_empty():
		return {}
	var a := corners
	var ids: PackedInt32Array = found_row["ids"]
	if not ids.is_empty():
		a = Vector3i(ids[a.x], ids[a.y], ids[a.z])
	var vertices: PackedVector3Array = found_row["verts"]
	var uv: PackedVector2Array = found_row["uv"]
	var colors: PackedColorArray = found_row["colors"]
	var weights := Geometry3D.get_triangle_barycentric_coords(at, vertices[a.x], vertices[a.y], vertices[a.z])
	var chart := PackedVector2Array([uv[a.x], uv[a.y], uv[a.z]]) if not uv.is_empty() else PackedVector2Array()
	var from_part: Transform3D = found_row["from_part"]
	return {
		"mat_idx": int(found_row["mat_idx"]),
		"uv": chart,
		"weights": weights,
		"triangle": PackedVector3Array([from_part * vertices[a.x], from_part * vertices[a.y], from_part * vertices[a.z]]),
		"contact": hit["position"],
		"colors": PackedColorArray([colors[a.x], colors[a.y], colors[a.z]]) if not colors.is_empty() else PackedColorArray(),
	}


# Drift guard: pure-CPU worker mirror of pilot.gd:_chart_tangents(); keep tangent basis math in sync.
static func _worker_tangents(tri: PackedVector3Array, uv: PackedVector2Array, normals: PackedVector3Array,
		to_card: Basis, w: ScrapWork) -> PackedFloat32Array:
	var u1 := uv[1] - uv[0]
	var u2 := uv[2] - uv[0]
	var det := u1.cross(u2)
	if absf(det) < 1e-12:
		return PackedFloat32Array()
	var e1 := to_card * (tri[1] - tri[0])
	var e2 := to_card * (tri[2] - tri[0])
	var u := ((e1 * u2.y - e2 * u1.y) / det).normalized()
	var v := ((e2 * u1.x - e1 * u2.x) / det).normalized()
	var tangents := PackedFloat32Array()
	tangents.resize(normals.size() * 4)
	for i in normals.size():
		if (i & 127) == 0 and w.is_cancelled():
			return PackedFloat32Array()
		var n := normals[i]
		var t := u.slide(n).normalized()
		if t.is_zero_approx():
			t = v.cross(n).normalized()
		tangents[i * 4] = t.x
		tangents[i * 4 + 1] = t.y
		tangents[i * 4 + 2] = t.z
		tangents[i * 4 + 3] = -1.0 if n.cross(t).dot(v) < 0.0 else 1.0
	return tangents


static func _run_scrap_worker(w: ScrapWork) -> void:
	var out: Array = []
	var card_rot := Basis(Vector3.UP, -PI * 0.5)
	for spec: Dictionary in w.specs:
		if w.is_cancelled():
			w.results = []
			w.done = true
			return
		var path := String(spec["path"])
		if int(spec["surface_count"]) <= 0:
			out.append({"path": path, "ok": false})
			continue
		var hint: Vector3 = w.hull_c + card_rot * (spec["site"] as Vector3) * (w.hull_L / w.card_length)
		var patch := _worker_paint_patch(w, hint, Vector3.UP)
		if patch.is_empty():
			var contact := _worker_contact_surface(w, hint, Vector3.UP)
			if not contact.is_empty():
				patch = _worker_paint_patch(w, contact["p"], contact["n"])
		if patch.is_empty():
			patch = _worker_paint_patch(w, w.hull_c, Vector3.UP)
		if patch.is_empty():
			out.append({"path": path, "ok": false})
			continue
		var bounds: AABB = spec["aabb"]
		var inverse_depth := 1.0 / maxf(bounds.size.y, 0.001)
		var depth := Vector4(0.0, -inverse_depth, 0.0, bounds.end.y * inverse_depth)
		if bool(spec["rib"]):
			out.append({"path": path, "ok": true, "rib": true, "depth": depth})
			continue
		if int(spec["surface_count"]) != 2:
			out.append({"path": path, "ok": false})
			continue
		var points: PackedVector3Array = spec["points"]
		var normals: PackedVector3Array = spec["normals"]
		var chart: PackedVector2Array = patch["uv"]
		var weights: Vector3 = (patch["weights"] as Vector3).clamp(Vector3.ZERO, Vector3.ONE)
		weights /= maxf(weights.x + weights.y + weights.z, 0.001)
		var colors: PackedColorArray = patch["colors"]
		var painted_colors := PackedColorArray()
		if not colors.is_empty():
			painted_colors.resize(points.size())
		var uv := PackedVector2Array()
		if not chart.is_empty():
			uv.resize(points.size())
		var tri: PackedVector3Array = patch["triangle"]
		var contact_p: Vector3 = patch["contact"]
		var metres_per_card_unit := w.hull_L * SCRAP_LENGTH * float(spec["scale"]) / w.card_length if w.is_glass else 0.0
		var to_hull := card_rot.scaled(Vector3.ONE * metres_per_card_unit)
		for i in points.size():
			if (i & 127) == 0 and w.is_cancelled():
				w.results = []
				w.done = true
				return
			var u := clampf((points[i].x - bounds.position.x) / maxf(bounds.size.x, 0.001), 0.0, 1.0)
			var v := clampf((points[i].z - bounds.position.z) / maxf(bounds.size.z, 0.001), 0.0, 1.0) * (1.0 - u)
			var bary := weights.lerp(Vector3(1.0 - u - v, u, v), 0.55)
			if metres_per_card_unit > 0.0:
				bary = _chart_weights(contact_p + to_hull * points[i], tri)
			if not chart.is_empty():
				uv[i] = chart[0] * bary.x + chart[1] * bary.y + chart[2] * bary.z
			if not colors.is_empty():
				painted_colors[i] = colors[0] * bary.x + colors[1] * bary.y + colors[2] * bary.z
		var tangents := PackedFloat32Array()
		if not uv.is_empty() and metres_per_card_unit > 0.0 and not normals.is_empty():
			tangents = _worker_tangents(tri, chart, normals, to_hull.inverse(), w)
			if w.is_cancelled():
				w.results = []
				w.done = true
				return
		out.append({
			"path": path,
			"ok": true,
			"rib": false,
			"depth": depth,
			"mat_idx": int(patch["mat_idx"]),
			"patch_uv": chart,
			"uv": uv,
			"colors": painted_colors,
			"tangents": tangents,
		})
	w.results = out
	w.done = true


static func _build_scrap_work(fx, source, key: String, specs: Array, prep: Dictionary) -> ScrapWork:
	var w := ScrapWork.new()
	w.abort = fx.cut_abort
	w.tm = source.hull.tm
	w.hull_c = source.hull.c
	w.hull_L = source.hull.L
	w.hull_box = source.hull.box
	w.hull_sp = source.hull.sp
	w.hull_sn = source.hull.sn
	w.card_length = float(event(key).get("card_length", 1.0))
	w.is_glass = source.faction == "glasswrights"
	var mats: Array = []
	var mat_map := {}
	for row: Dictionary in source.hull.bvh_ranges:
		var mi = row["mi"]
		if not is_instance_valid(mi):
			continue
		var live_mat := FRAGMENTS._live_material(row)
		if live_mat == null:
			continue
		var mid := live_mat.get_instance_id()
		var mat_idx: int
		if mat_map.has(mid):
			mat_idx = int(mat_map[mid])
		else:
			mat_idx = mats.size()
			mats.append(live_mat)
			mat_map[mid] = mat_idx
		var arrays: Array = source.arrays_of(row["mesh"], int(row["surface"]))
		var to_part: Transform3D = row["to_part"]
		w.ranges.append({
			"start": int(row["start"]),
			"count": int(row["count"]),
			"strip": bool(row["strip"]),
			"to_part": to_part,
			"from_part": to_part.affine_inverse(),
			"mat_idx": mat_idx,
			"verts": arrays[Mesh.ARRAY_VERTEX],
			"ids": arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(),
			"uv": arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array(),
			"colors": arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray(),
		})
	var entries := {}
	for spec: Dictionary in specs:
		var path := String(spec["path"])
		var entry := _baked_scrap(path)
		entries[path] = entry
		var sc := int(entry.get("surface_count", 0))
		var s0: Array = entry.get("s0", [])
		var pts := PackedVector3Array()
		var nrms := PackedVector3Array()
		if sc == 2 and not s0.is_empty():
			if s0[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				pts = s0[Mesh.ARRAY_VERTEX]
			if s0[Mesh.ARRAY_NORMAL] is PackedVector3Array:
				nrms = s0[Mesh.ARRAY_NORMAL]
		w.specs.append({
			"path": path,
			"site": spec["site"],
			"scale": float(spec["scale"]),
			"rib": bool(spec["rib"]),
			"aabb": entry.get("aabb", AABB()),
			"surface_count": sc,
			"points": pts,
			"normals": nrms,
		})
	prep["worker_mats"] = mats
	prep["worker_entries"] = entries
	prep["worker_cold"] = {}
	prep["worker_back"] = load("res://fx/layers/debris.gd").backing_material(fx, source, source.faction)
	prep["worker_inner_density"] = float(FRAGMENTS.inner_finish(source).get("density", 0.0))
	return w


static func _finalize_scrap_results(fx, source, prep: Dictionary, deadline: int) -> bool:
	var work: ScrapWork = prep.get("worker")
	if work == null:
		return true
	var paints: Dictionary = prep["rows"]
	var results: Array = work.results
	var entries: Dictionary = prep.get("worker_entries", {})
	var mats: Array = prep.get("worker_mats", [])
	var cold_cache: Dictionary = prep.get("worker_cold", {})
	var back: ShaderMaterial = prep.get("worker_back")
	var inner_density := float(prep.get("worker_inner_density", 0.0))
	var is_glass: bool = str(source.faction) == "glasswrights"
	var l: float = source.hull.L
	var start_idx := int(prep.get("worker_idx", 0))
	for i in range(start_idx, results.size()):
		if deadline >= 0 and i > start_idx and Time.get_ticks_usec() >= deadline:
			prep["worker_idx"] = i
			return false
		var res: Dictionary = results[i]
		var path := String(res["path"])
		var data := {}
		if bool(res.get("ok", false)):
			var entry: Dictionary = entries.get(path, {})
			if bool(res.get("rib", false)):
				var baked: Mesh = entry.get("mesh")
				if baked != null:
					var inside: Material = fx.wreck_interior(prep["interior_source"], source.faction, l)
					data = {"mesh": baked, "surface": prep["interior_source"], "skin": inside,
						"uv": PackedVector2Array(), "interior": inside, "depth": res["depth"]}
			else:
				var mesh := _painted_mesh(entry.get("mesh"), {}, 0.0, {}, -1, entry, res)
				var mat_idx := int(res.get("mat_idx", -1))
				if mesh != null and mat_idx >= 0 and mat_idx < mats.size():
					var src_mat: Material = mats[mat_idx]
					var skin: Material
					if cold_cache.has(mat_idx):
						skin = cold_cache[mat_idx]
					else:
						skin = _cold_shell(src_mat)
						cold_cache[mat_idx] = skin
					data = {"mesh": mesh, "surface": src_mat, "skin": skin, "uv": res["patch_uv"],
						"interior": back, "depth": res["depth"], "inner_density": inner_density, "glass": is_glass}
		if not data.is_empty() and (prep["first"] as Dictionary).is_empty():
			prep["first"] = data
		paints[path] = data
	for k in ["worker", "worker_tid", "worker_mats", "worker_entries", "worker_cold", "worker_back", "worker_inner_density", "worker_idx", "load_idx"]:
		prep.erase(k)
	return true


static func cancel_scrap(fx, source) -> void:
	if source == null or not source.has_meta("pilot_scrap_paint"):
		return
	var prep: Dictionary = source.get_meta("pilot_scrap_paint")
	if prep.has("worker"):
		var work: ScrapWork = prep["worker"]
		if work != null:
			work.cancelled = true
	if prep.has("worker_tid"):
		var tid := int(prep["worker_tid"])
		if fx != null:
			fx.retire_scrap_task(tid, prep.get("worker"))
		prep.erase("worker_tid")
	for k in ["worker", "worker_mats", "worker_entries", "worker_cold", "worker_back", "worker_inner_density", "worker_idx", "load_idx"]:
		prep.erase(k)


static func prepare_scrap_async(fx, source, key: String, deadline: int, join_worker := false) -> bool:
	if fx == null or fx.closed:
		return prepare_scrap(fx, source, key, deadline)
	var prep: Dictionary = source.get_meta("pilot_scrap_paint") if source.has_meta("pilot_scrap_paint") else {}
	var specs := _scrap_specs(key)
	if prep.is_empty():
		if not join_worker and Time.get_ticks_usec() >= deadline: return false
		prep = {"rows": {}, "first": {}, "interior_source": _interior_source(source), "load_idx": 0}
		source.set_meta("pilot_scrap_paint", prep)
	var paints: Dictionary = prep["rows"]
	if paints.size() == specs.size() and not prep.has("worker"):
		return true
	if not prep.has("worker"):
		if not join_worker and Time.get_ticks_usec() >= deadline:
			return false
		# Populate static scrap mesh cache incrementally within the shared frame budget (cold first death only).
		var load_idx := int(prep.get("load_idx", 0))
		while load_idx < specs.size():
			if not join_worker and Time.get_ticks_usec() >= deadline:
				prep["load_idx"] = load_idx
				return false
			_baked_scrap(String(specs[load_idx]["path"]))
			load_idx += 1
		prep["load_idx"] = load_idx
		if not join_worker and Time.get_ticks_usec() >= deadline:
			return false
		var work := _build_scrap_work(fx, source, key, specs, prep)
		var tid := WorkerThreadPool.add_task(_run_scrap_worker.bind(work), true)
		fx.register_scrap_task(tid, work)
		prep["worker"] = work
		prep["worker_tid"] = tid
		prep["worker_idx"] = 0
		return false
	if prep.has("worker_tid"):
		var tid := int(prep["worker_tid"])
		if WorkerThreadPool.is_task_completed(tid):
			fx.finish_scrap_task(tid)
			prep.erase("worker_tid")
		elif not join_worker:
			return false
		elif fx.join_scrap_task(tid, Time.get_ticks_msec() + 500):
			prep.erase("worker_tid")
		else:
			return false
	if Time.get_ticks_usec() >= deadline:
		return false
	if not _finalize_scrap_results(fx, source, prep, deadline):
		return false
	return paints.size() == specs.size()


static func _scrap_specs(key: String) -> Array:
	var baked: Array = event(key).get("pieces", [])
	var specs: Array = []
	for i in baked.size():
		if key == GLASS and i % 4 == 3: continue
		var spec: Dictionary = baked[i]
		specs.append(spec.merged({"spin": _card(spec["spin_rad"]), "site": _card(spec["pivot_card"]), "rib": false,
			"scale": [1.35, 0.95, 0.62][specs.size() % 3] if key == GLASS else 1.0}))
	if key == GLASS and not baked.is_empty():
		for i in GLASS_RIBS.size():
			specs.append({"path": GLASS_RIBS[i], "spin": Vector3(1.9 - i, 0.9 + i, -1.6),
				"site": Vector3(0.1, 0.0, (i - 1) * 0.38), "rib": true, "scale": 1.15})
	return specs


static func _interior_source(source) -> Material:
	for part in source.meshes:
		if not is_instance_valid(part) or not part is MeshInstance3D or part.mesh == null: continue
		var mi: MeshInstance3D = part
		for i in mi.mesh.get_surface_count():
			var inside := mi.mesh.surface_get_material(i)
			if HULL.interior_material(inside) and HULL.interior_role(inside)[0] in [0, 3]:
				# Issue 4108: restore raw pre-bake properties on a private copy so rib scrap matches V3
				# without mutating the shared V4 baked scene material.
				if inside is BaseMaterial3D and inside.has_meta("look_raw"):
					var raw_copy := inside.duplicate() as BaseMaterial3D
					raw_copy.resource_name = inside.resource_name
					for meta in inside.get_meta_list():
						raw_copy.set_meta(meta, inside.get_meta(meta))
					load("res://render/look.gd").restore_raw(raw_copy)
					if raw_copy.has_meta("look_raw"):
						raw_copy.remove_meta("look_raw")
					return raw_copy
				return inside
	return null


static func prepare_scrap(fx, source, key: String, deadline: int) -> bool:
	var prep: Dictionary = source.get_meta("pilot_scrap_paint", {})
	var specs := _scrap_specs(key)
	if prep.is_empty():
		if Time.get_ticks_usec() >= deadline: return false
		prep = {"rows": {}, "first": {}, "interior_source": _interior_source(source)}
		source.set_meta("pilot_scrap_paint", prep)
	var paints: Dictionary = prep["rows"]
	var length := float(event(key).get("card_length", 1.0))
	for i in range(paints.size(), specs.size()):
		if Time.get_ticks_usec() >= deadline: break
		var spec: Dictionary = specs[i]
		var baked_entry: Dictionary = prep.get("baked", {})
		if baked_entry.is_empty():
			baked_entry = _baked_scrap(spec["path"])
		var data := _scrap_data(fx, baked_entry, source, spec, length, prep, deadline) if not baked_entry.is_empty() else {}
		if not prep.get("chart", {}).is_empty(): return false
		prep.erase("patch")
		prep.erase("baked")
		if not data.is_empty() and prep["first"].is_empty(): prep["first"] = data
		paints[spec["path"]] = data
	return paints.size() == specs.size()


static func _release_part(prep: Dictionary, spec: Dictionary) -> MeshInstance3D:
	var path: String = spec["path"]
	var rows: Dictionary = prep["rows"]
	var data: Dictionary = rows.get(path, {})
	var fallback := data.is_empty()
	if fallback:
		# Issue 4441: stand-ins take turns through the pieces that are painted, so a short prep never throws one plate many times.
		var painted := rows.values().filter(func(row: Dictionary) -> bool: return not row.is_empty())
		var turn := int(prep.get("turn", 0))
		prep["turn"] = turn + 1
		data = prep["first"] if painted.is_empty() else painted[turn % painted.size()]
	var part := _mount_scrap(data)
	part.set_meta("pilot_piece", path)
	if fallback: part.set_meta("pilot_piece_fallback", "paint lookup failed" if rows.has(path) else "prep pending")
	return part


# The split takes whatever scrap is ready. In a played battle it never waits for the worker (issue 4171: the join held the
# main thread for up to 150 ms, and a paint that had not started loaded its meshes there for 66 ms). What is not ready is
# replaced by the first painted piece, else by the spare this hull was given when it loaded.
static func _consume_scrap(fx, source, specs: Array, key := "") -> Dictionary:
	var live: bool = fx != null and not fx.manual
	var prep: Dictionary = source.get_meta("pilot_scrap_paint") if source.has_meta("pilot_scrap_paint") else {"rows": {}, "first": {}}
	if fx != null and fx.closed:
		if source.has_meta("pilot_scrap_paint"):
			cancel_scrap(fx, source)
	elif prep.has("worker_tid"):
		var tid := int(prep["worker_tid"])
		var joined := false
		if fx != null and fx.manual:
			joined = fx.join_scrap_task(tid, Time.get_ticks_msec() + 500)
		elif WorkerThreadPool.is_task_completed(tid):
			# a finished task: this only hands its id back, it never waits
			if fx != null:
				fx.finish_scrap_task(tid)
				joined = true
			else:
				joined = WorkerThreadPool.wait_for_task_completion(tid) == OK
		if joined:
			prep.erase("worker_tid")
			_finish_late_scrap(fx, source, prep)
		else:
			cancel_scrap(fx, source)
	elif prep.has("worker"):
		_finish_late_scrap(fx, source, prep)
	elif live:
		prep.erase("load_idx")   # the paint never started: no loading and no painting on the split frame
	elif prep.has("load_idx") and not key.is_empty() and (prep["rows"] as Dictionary).size() < specs.size():
		var work := _build_scrap_work(fx, source, key, specs, prep)
		_run_scrap_worker(work)
		prep["worker"] = work
		prep["worker_idx"] = 0
		_finalize_scrap_results(fx, source, prep, -1)
	if not prep.has("rows"):
		prep["rows"] = {}
	if not prep.has("first"):
		prep["first"] = {}
	if source.has_meta("pilot_scrap_paint"): source.remove_meta("pilot_scrap_paint")
	if live and not fx.closed and (prep["first"] as Dictionary).is_empty():
		prep["first"] = spare_scrap(fx, source, key)
	var rows: Dictionary = prep["rows"]
	var failed := 0
	for row: Dictionary in rows.values():
		if row.is_empty(): failed += 1
	var pending := specs.size() - rows.size()
	if pending > 0 or failed > 0:
		var fallback := "shared physical debris" if prep["first"].is_empty() else "prepared scrap from this hull"
		var detail := "Pilot scrap %s: %d pending, %d without paint, using %s" % [source.id, pending, failed, fallback]
		if fx != null:
			fx.notes.append(detail)
		push_warning(detail)
	return prep


# Painted pieces the worker finished but the frames before the split had no time to make. A played battle makes as many as
# the frame's shared budget allows, at least one, and the rest use the first.
static func _finish_late_scrap(fx, source, prep: Dictionary) -> void:
	if fx == null or not fx.paced():
		_finalize_scrap_results(fx, source, prep, -1)
		return
	var t0 := Time.get_ticks_usec()
	if not _finalize_scrap_results(fx, source, prep, t0 + maxi(fx.work_left(), 0)):
		cancel_scrap(fx, source)
	fx.work_done(Time.get_ticks_usec() - t0)


static func _spare_key(source, key: String) -> String:
	return "%s|%s|%s" % [key, source.hull.code, source.faction]


static func spare_scrap(fx, source, key: String) -> Dictionary:
	var stock: Dictionary = fx.dstate.get("pilot_spare_scrap", {})
	return stock.get(_spare_key(source, key), {})


# Issue 4313: every vertex layout and material this hull's thrown scrap draws with, as [format, material], for the warm-up.
# The scrap's back wears the debris plate paint on the authored piece's own layout and a glass rib wears the wreck's inside:
# no hull, cap or plate draws those pairs, so the first big break-up of a battle built their pipelines in its own frame.
static func scrap_draws(fx, source) -> Array:
	var out := []
	var key := death_key(source)
	if key.is_empty():
		return out
	var data := spare_scrap(fx, source, key)
	if not data.is_empty():
		var mesh := data["mesh"] as ArrayMesh
		for i in mesh.get_surface_count():
			out.append([mesh.surface_get_format(i), data["skin"] if i == 0 else data["interior"]])
	if key == GLASS:
		var inside: Material = HULL.interior_material_v2(null, Transform3D.IDENTITY, {}, fx.BREACH.wound_of(source.faction), source.hull.L, 1.0)
		for path: String in GLASS_RIBS:
			var rib := (_scrap_meshes.get(path, {}) as Dictionary).get("mesh") as ArrayMesh
			if rib == null: continue
			for i in rib.get_surface_count():
				out.append([rib.surface_get_format(i), inside])
	return out


# How many warm_scrap() steps this hull still needs.
static func scrap_steps_left(fx, source) -> int:
	var key := death_key(source)
	if key.is_empty() or source.hull == null or source.hull.tm == null:
		return 0
	var left := 0 if (fx.dstate.get("pilot_spare_scrap", {}) as Dictionary).has(_spare_key(source, key)) else 1
	for spec: Dictionary in _scrap_specs(key):
		if not _scrap_meshes.has(spec["path"]): left += 1
	return left


# One step of getting a hull's scrap ready before the fight: the next scrap mesh its death throws, then one piece painted
# from its own plating, shared by every ship of that hull. Returns true when nothing is left to do.
static func warm_scrap(fx, source) -> bool:
	var key := death_key(source)
	if key.is_empty() or source.hull == null or source.hull.tm == null:
		return true
	var specs := _scrap_specs(key)
	var plate := {}
	for spec: Dictionary in specs:
		if not _scrap_meshes.has(spec["path"]):
			_baked_scrap(spec["path"])
			return false
		if plate.is_empty() and not bool(spec["rib"]):
			plate = spec
	var stock: Dictionary = fx.dstate.get_or_add("pilot_spare_scrap", {})
	var row := _spare_key(source, key)
	if plate.is_empty() or stock.has(row):
		return true
	var prep := {"rows": {}, "first": {}, "interior_source": _interior_source(source)}
	stock[row] = _scrap_data(fx, _baked_scrap(plate["path"]), source, plate, float(event(key).get("card_length", 1.0)),
		prep, Time.get_ticks_usec() + (1 << 40))
	return true


# An empty cut can release one prepared, painted physical shard immediately.
# With no prepared mesh, the caller owns the existing physical fallback.
static func no_cut_scrap(fx, source, key: String, frame: Transform3D, p: Vector3, vel: Vector3, size: float) -> bool:
	var prep := _consume_scrap(fx, source, _scrap_specs(key), key)
	if prep["first"].is_empty(): return false
	var part := _mount_scrap(prep["first"])
	part.set_meta("pilot_fallback_scrap", key)
	throw_scrap(fx, part, frame, p, vel, size)
	return true


static func throw_scrap(fx, part: MeshInstance3D, frame: Transform3D, p: Vector3, vel: Vector3, size: float) -> void:
	var holder := Node3D.new()
	fx.add_child(holder)
	var scale := size / maxf(part.mesh.get_aabb().get_longest_axis_size(), 0.001)
	holder.global_transform = Transform3D(frame.basis.orthonormalized().scaled(Vector3.ONE * scale), p)
	_scale_backing(part, scale)
	var cast := Fracture.new()
	cast.fx = fx
	cast.born = fx.now
	cast.drag = 1.25
	cast.travel = 1.0
	cast.inherited = holder.global_basis.inverse() * vel
	cast.add_child(part)
	cast.rows.append({"node": part, "pivot": Vector3.ZERO, "velocity": Vector3.UP * 0.5,
		"spin": Vector3(1.3, 0.5, -0.8), "release_seconds": 0.0})
	holder.add_child(cast)
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))


# These are the small flying pieces only. The real cut still owns the large panes and the wreck.
# twin (issue 4441): [frame, contact, normal] on the other hull of a twin hull. The same pieces then leave the two in turn.
static func glass_scrap(fx, source, frame: Transform3D, contact: Vector3, normal: Vector3, inherited: Vector3, twin := []) -> bool:
	var L: float = source.hull.L
	var specs := _scrap_specs(GLASS)
	if specs.is_empty() or L <= 0.0: return false
	var prep := _consume_scrap(fx, source, specs, GLASS)
	if prep["first"].is_empty(): return false
	var seats := [[frame, contact, normal]]
	if not twin.is_empty(): seats.append(twin)
	for i in seats.size(): _glass_spray(fx, prep, specs, seats[i], inherited, L, i, seats.size())
	return true


static func _glass_spray(fx, prep: Dictionary, specs: Array, seat: Array, inherited: Vector3, L: float, first: int, step: int) -> void:
	var cast := Fracture.new()
	cast.name = &"pilot_glasswright_scrap"
	cast.fx = fx
	cast.born = fx.now
	cast.drag = 1.25
	cast.travel = 0.55 if fx.reduce_motion else 1.0
	var k := L * SCRAP_LENGTH / float(event(GLASS)["card_length"])
	var pose := (seat[0] as Transform3D).basis.orthonormalized()
	var out := (seat[2] as Vector3).normalized()
	var side := out.cross(Vector3.UP if absf(out.y) < 0.90 else Vector3.RIGHT).normalized()
	var up := side.cross(out)
	for i in range(first, specs.size(), step):
		var spec: Dictionary = specs[i]
		var part := _release_part(prep, spec)
		cast.add_child(part)
		var size := float(spec["scale"])
		_scale_backing(part, k * size)
		var fan := (fposmod(float(i) * 0.618, 1.0) * 2.0 - 1.0) * 1.22
		var tilt := (fposmod(float(i) * 0.382, 1.0) * 2.0 - 1.0) * 0.46
		var v := pose.inverse() * (out * cos(fan) + side * sin(fan) + up * tilt).normalized()
		var speed := (0.32 + (1.35 - size) * 0.19 + float(i % 4) * 0.016) * L / k
		cast.rows.append({"node": part, "pivot": Vector3.ZERO, "velocity": v * speed,
			"spin": spec["spin"] * (0.65 if fx.reduce_motion else 1.0), "scale": size,
			"release_seconds": float(i % 7) * 0.019})
	var holder := Node3D.new()
	fx.add_child(holder)
	holder.global_transform = Transform3D(pose.scaled(Vector3.ONE * k), seat[1])
	cast.inherited = holder.global_transform.basis.inverse() * inherited
	holder.add_child(cast)
	cast._process(0.0)
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))


static func fracture(fx, source, key: String, ship_frame: Transform3D, inherited: Vector3, contact: Vector3) -> bool:
	if key != SUNWARD: return false   # The glass spray has its own staged release.
	var length_world: float = source.hull.L
	var e := event(key)
	var pieces := _scrap_specs(key)
	if pieces.is_empty() or length_world <= 0.0:
		return false
	var prep := _consume_scrap(fx, source, pieces, key)
	if prep["first"].is_empty(): return false
	var holder := Node3D.new()
	holder.name = "pilot_" + key
	fx.add_child(holder)
	# Invert the quarter turn from the hull into the Blender card, then undo its length normalization.
	# Sunward's main wreck is the actual hull cut, not a second hull made from the old pilot card.
	# Keep all twelve authored plates as small flying scrap, rooted at the real bite.
	var size := length_world * SCRAP_LENGTH
	var card_to_ship := Basis(Vector3.UP, -PI * 0.5).scaled(Vector3.ONE * size / float(e["card_length"]))
	holder.global_transform = Transform3D(ship_frame.basis.orthonormalized() * card_to_ship, contact)
	var cast := Fracture.new()
	cast.fx = fx
	cast.born = fx.now
	cast.drag = float(e["drag"])
	var big: bool = source.death_big
	cast.travel = (0.5 if fx.reduce_motion else 1.0) * float(e["travel"]) * (1.45 if big else 1.18)
	cast.inherited = holder.global_transform.basis.inverse() * inherited
	holder.add_child(cast)
	for i in pieces.size():
		var spec: Dictionary = pieces[i]
		var part := _release_part(prep, spec)
		cast.add_child(part)
		_scale_backing(part, size / float(e["card_length"]))
		cast.rows.append({"node": part, "pivot": _card(spec["pivot_card"]) * 0.35, "velocity": _card(spec["velocity_card"]),
			"spin": _card(spec["spin_rad"]), "release_seconds": float(spec["release_seconds"]) * (0.65 if big else 0.85)})
	cast._process(0.0)
	fx.later(fx.now + 4.0, fx.free_effect.bind(weakref(holder)))
	return true
