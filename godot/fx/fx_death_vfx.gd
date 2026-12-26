extends RefCounted
# Issue 3562 Stage 2: canonical RTX 5080 Cycles OPTIX death VFX flipbook registry,
# lazy texture cache, warmup, and single-owner emitters for all six factions and stations.

const DIR := "res://fx/atlases/death_vfx/"
const MANIFEST_PATH := "res://fx/atlases/death_vfx/bake_manifest.json"
const FLOW_RANGE_UV := 0.125

const ASSETS := {
	"death_sunward_core": {
		"faction": "sunward",
		"channels": ["color", "flow", "thickness"],
		"has_normal": false,
		"organic": false,
		"directional": false,
		"life": 0.66,
		"heat_hold": 0.20,
		"power": 1.45,
		"calm_power": 0.68,
		"alpha_gain": 1.0,
		"peak_frame": 7,
		"hero_frame": 4,
		"flow_range_uv": 0.030,
	},
	"death_hullbreaker_core": {
		"faction": "hullbreakers",
		"channels": ["color", "flow", "thickness"],
		"has_normal": false,
		"organic": false,
		"directional": false,
		"life": 0.66,
		"heat_hold": 0.20,
		"power": 1.40,
		"calm_power": 0.68,
		"alpha_gain": 1.0,
		"peak_frame": 14,
		"hero_frame": 6,
		"flow_range_uv": 0.030,
	},
	"death_eclipse_void": {
		"faction": "eclipse",
		"channels": ["color", "flow", "thickness", "normal"],
		"has_normal": true,
		"organic": false,
		"directional": false,
		"life": 0.68,
		"heat_hold": 0.20,
		"power": 1.32,
		"calm_power": 0.72,
		"alpha_gain": 1.0,
		"peak_frame": 15,
		"hero_frame": 9,
		"flow_range_uv": 0.0,
	},
	"death_glasswright_shatter": {
		"faction": "glasswrights",
		"channels": ["color", "flow", "thickness", "normal"],
		"has_normal": true,
		"organic": false,
		"directional": false,
		"life": 0.68,
		"heat_hold": 0.20,
		"power": 1.32,
		"calm_power": 0.72,
		"alpha_gain": 1.0,
		"peak_frame": 15,
		"hero_frame": 5,
		"flow_range_uv": 0.0,
	},
	"death_chorus_rupture": {
		"faction": "chorus",
		"channels": ["color", "flow", "thickness", "normal"],
		"has_normal": true,
		"organic": true,
		"directional": false,
		"life": 0.90,
		"heat_hold": 0.24,
		"power": 1.0,
		"calm_power": 0.88,
		"alpha_gain": 1.0,
		"peak_frame": 4,
		"hero_frame": 5,
		"flow_range_uv": 0.045,
	},
	"death_chorus_ichor": {
		"faction": "chorus",
		"channels": ["color", "flow", "thickness", "normal"],
		"has_normal": true,
		"organic": true,
		"directional": true,
		"life": 0.84,
		"heat_hold": 0.20,
		"power": 1.0,
		"calm_power": 0.88,
		"alpha_gain": 1.0,
		"peak_frame": 11,
		"hero_frame": 5,
		"flow_range_uv": 0.045,
	},
	"death_meridian_arc_blast": {
		"faction": "meridian",
		"channels": ["color", "flow", "thickness"],
		"has_normal": false,
		"organic": false,
		"directional": false,
		"life": 0.66,
		"heat_hold": 0.18,
		"power": 1.48,
		"calm_power": 0.70,
		"alpha_gain": 1.0,
		"peak_frame": 10,
		"hero_frame": 4,
		"flow_range_uv": 0.0,
		"self_lit": true,
		"arc_corona": Vector3(0.30, 0.55, 1.60),
		"arc_core": Vector3(1.80, 3.40, 4.50),
	},
}


static func asset_names() -> PackedStringArray:
	var out := PackedStringArray()
	for name_key in ASSETS.keys():
		out.append(str(name_key))
	return out


static func has_asset(name: String) -> bool:
	return ASSETS.has(name)


static func spec(name: String) -> Dictionary:
	return ASSETS.get(name, {}) as Dictionary


static func asset_for_faction(faction: String, station := false, slot := "core") -> String:
	if station:
		return "death_hullbreaker_core" if faction == "hullbreakers" else "death_sunward_core"
	if faction == "chorus":
		return "death_chorus_ichor" if slot == "ichor" else "death_chorus_rupture"
	match faction:
		"sunward":
			return "death_sunward_core"
		"hullbreakers":
			return "death_hullbreaker_core"
		"eclipse":
			return "death_eclipse_void"
		"glasswrights":
			return "death_glasswright_shatter"
		"meridian":
			return "death_meridian_arc_blast"
	return "death_sunward_core"


static func tex_path(asset: String, channel: String) -> String:
	return DIR + asset + "/" + asset + "_" + channel + ".png"


static func load_tex(fx, path: String) -> Texture2D:
	if fx == null or not ("dstate" in fx):
		return ResourceLoader.load(path) as Texture2D
	var cache: Dictionary = fx.dstate.get("death_vfx_atlases", {})
	if not cache.has(path):
		cache[path] = load(path)
		fx.dstate["death_vfx_atlases"] = cache
	return cache[path] as Texture2D


static func bind_asset(fx, m: ShaderMaterial, asset: String) -> bool:
	if m == null or not ASSETS.has(asset):
		return false
	var row: Dictionary = ASSETS[asset]
	var col_tex := load_tex(fx, tex_path(asset, "color"))
	var flow_tex := load_tex(fx, tex_path(asset, "flow"))
	var thick_tex := load_tex(fx, tex_path(asset, "thickness"))
	if col_tex == null or flow_tex == null or thick_tex == null:
		return false
	m.set_shader_parameter("atlas", col_tex)
	m.set_shader_parameter("motion", flow_tex)
	m.set_shader_parameter("thickness", thick_tex)
	var use_norm := bool(row.get("has_normal", false))
	if use_norm:
		var norm_tex := load_tex(fx, tex_path(asset, "normal"))
		if norm_tex != null:
			m.set_shader_parameter("normal_map", norm_tex)
			m.set_shader_parameter("use_normal_map", true)
		else:
			m.set_shader_parameter("use_normal_map", false)
	else:
		m.set_shader_parameter("use_normal_map", false)
	m.set_shader_parameter("baked_palette", true)
	# Issue 4725: set for every asset, so a reused card never keeps the last one's light. Never self-lit on Low: this line is
	# all that keeps the old picture there. Safe mode (Compatibility) always runs at Low.
	var low: bool = fx != null and "quality" in fx and String(fx.quality) == "low"
	m.set_shader_parameter("self_lit", bool(row.get("self_lit", false)) and not low)
	m.set_shader_parameter("arc_corona", row.get("arc_corona", Vector3.ONE))
	m.set_shader_parameter("arc_core", row.get("arc_core", Vector3.ONE))
	m.set_shader_parameter("organic_mode", 1.0 if bool(row.get("organic", false)) else 0.0)
	m.set_shader_parameter("flow_range_uv", float(row.get("flow_range_uv", FLOW_RANGE_UV)))
	m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, 1.0, 1.0))
	m.set_shader_parameter("frame_range", Vector2(0.0, 15.0))
	m.set_shader_parameter("atlas_grade", Vector2(1.0, float(row.get("alpha_gain", 1.0))))
	m.set_shader_parameter("oriented_axis", false)
	m.set_shader_parameter("card_axis", Vector3.RIGHT)
	return true


static func lossless_perf2() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF2") != "0"


# An empty roster preloads the gallery. Otherwise include the station fallback
# even when no ship in this battle uses that core. Return one asset per draw path.
static func warm_factions(fx, factions: Array) -> Dictionary:
	var stations := {}
	for faction in factions:
		stations[asset_for_faction(faction, true)] = true
	var examples := {}
	for asset: String in ASSETS:
		var row: Dictionary = ASSETS[asset]
		if not factions.is_empty() and row.faction not in factions and not stations.has(asset):
			continue
		for channel in row.channels:
			load_tex(fx, tex_path(asset, channel))
		# issue 4212: one example per draw path (normal mapped or not) on every roster, the gallery included
		examples.get_or_add(row.has_normal, asset)
	return examples


static func warm_mats(fx) -> Array:
	var factions := {}
	if lossless_perf2() and fx != null:
		for ship in fx.ships.values():
			factions[str(ship.faction)] = true
	var examples := warm_factions(fx, factions.keys())
	if fx == null:
		return []   # Texture-only preload. There is no FX owner for a core draw.
	var core_mod = load("res://fx/layers/core.gd")
	var mats := []
	for asset in examples.values():
		var m: ShaderMaterial = core_mod._material(fx, asset)
		m.set_shader_parameter("born", fx.now)
		m.set_shader_parameter("intensity", 0.01)
		mats.append(m)
	return mats


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


static func _retire_anchored(ref: WeakRef) -> void:
	var node = ref.get_ref()
	if is_instance_valid(node):
		if node is Node3D:
			(node as Node3D).visible = false
		node.queue_free()


# Issue 4717 (R601): a card lives on the effect clock and the lens on real time, and a slow beat or a hit pause stretches the
# card. Measured on the real clock at 30, 60 and 144 fps: one slow beat with the densest hit pauses costs 0.64 s, two beats
# 0.88 s. A big death that starts a later beat brings its own cards, which ask again.
const SHARP_MARGIN_S := 1.0


# These cards write no depth, so any far blur would smear them with the sky behind. Benches pass a plain camera or none.
static func hold_lens(fx, at: float, life: float) -> void:
	if fx == null or not ("camera" in fx):
		return
	var cam = fx.camera
	if is_instance_valid(cam) and cam.has_method("hold_lens_sharp"):
		cam.hold_lens_sharp(maxf(0.0, at - float(fx.now)) + life + SHARP_MARGIN_S)


static func _spawn_card(fx, src, asset: String, p: Vector3, at: float, life: float, world: float, floor_px: float,
		node_name: String, soft: bool, power: float, frame, velocity: Vector3, anchor: Node3D,
		pic_kind: String, role: String, directional := false, axis := Vector3.RIGHT,
		seam_index := -1, max_extent := 0.0) -> MeshInstance3D:
	if not p.is_finite() or world <= 0.0 or not ASSETS.has(asset):
		return null
	hold_lens(fx, at, life)
	var core_mod = load("res://fx/layers/core.gd")
	var mi: MeshInstance3D
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		mi = MeshInstance3D.new()
		mi.name = node_name
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = core_mod._material(fx, asset)
		anchor.add_child(mi)
		if fx.has_method("lit_smoke"):
			fx.lit_smoke(mi)   # issue 4205: an anchored card is lit like a pooled one
		fx.later(at + life + 0.1, _retire_anchored.bind(weakref(mi)))
	else:
		mi = fx.picture("death_vfx", func() -> ShaderMaterial: return core_mod._material(fx, asset), node_name)
		fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	mi.set_meta("fx_picture_kind", pic_kind)
	mi.set_meta("core_atlas_kind", asset)
	mi.set_meta("death_vfx_asset", asset)
	mi.set_meta("death_vfx_stage", 2)
	mi.set_meta("death_vfx_role", role)
	if seam_index >= 0:
		mi.set_meta("death_vfx_seam_index", seam_index)
		mi.set_meta("death_vfx_seam_anchored", true)
	mi.set_meta("gas_root", p)
	if frame is Transform3D:
		mi.set_meta("spawn_frame", frame)
	mi.extra_cull_margin = 100.0
	var m := mi.material_override as ShaderMaterial
	if m == null or not bind_asset(fx, m, asset):
		return null
	var row: Dictionary = ASSETS[asset]
	var effective_soft := soft or bool(fx.reduce_flashing)
	var calm_pow := float(row.get("calm_power", 0.70))
	var active_pow := power if not effective_soft else minf(power, calm_pow)
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("heat_hold", minf(float(row.get("heat_hold", 0.20)), life * 0.36))
	m.set_shader_parameter("extent", world)
	m.set_shader_parameter("min_pixels", floor_px)
	m.set_shader_parameter("max_extent", max_extent)
	m.set_shader_parameter("afterglow", 1.0)   # issue 3887: pooled; a cooled secondary never leaves its dimming behind
	m.set_shader_parameter("floor_after_cap", 0.0)   # ... nor its screen floor
	m.set_shader_parameter("intensity", active_pow)
	m.set_shader_parameter("calm_intensity", calm_pow)
	m.set_shader_parameter("soft_flash", 1.0 if effective_soft else 0.0)
	m.set_shader_parameter("seed", 0.0 if directional else _seed(p))
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("oriented_axis", directional)
	if directional:
		var dir := axis.normalized() if axis.length_squared() > 1e-6 else Vector3.RIGHT
		m.set_shader_parameter("card_axis", dir)
	mi.global_position = p
	if is_instance_valid(src):
		fx.record_spawn(src, p, false, frame)
	return mi


static func emit_chorus_rupture(fx, src, p: Vector3, n: Vector3, at: float, extent: float,
		life := 0.90, velocity := Vector3.ZERO, anchor: Node3D = null, frame = null) -> MeshInstance3D:
	var low: bool = String(fx.quality) == "low"
	var size := extent * (0.82 if low else 1.0)
	var dur := life * (0.85 if low else 1.0)
	var mi := _spawn_card(fx, src, "death_chorus_rupture", p, at, dur, size, 0.0,
		"fx_death_chorus_rupture", bool(fx.reduce_flashing), 3.8, frame, velocity, anchor,
		"death_vfx_rupture", "chorus_rupture", false, n)
	if mi != null:
		mi.set_meta("rupture_vfx_slot", "tissue_tear")
	return mi


static func emit_chorus_ichor(fx, src, p: Vector3, aim: Vector3, at: float, reach: float,
		life := 0.84, velocity := Vector3.ZERO, anchor: Node3D = null, frame = null,
		vent_index := 0) -> MeshInstance3D:
	var low: bool = String(fx.quality) == "low"
	var size := reach * (0.82 if low else 1.0)
	var dur := life * (0.85 if low else 1.0)
	var mi := _spawn_card(fx, src, "death_chorus_ichor", p, at, dur, size, 0.0,
		"fx_death_chorus_ichor_%d" % vent_index, bool(fx.reduce_flashing), 3.8, frame, velocity, anchor,
		"death_vfx_ichor", "chorus_ichor_vent", true, aim)
	if mi != null:
		mi.set_meta("rupture_vfx_slot", "ichor_jet")
		mi.set_meta("death_vfx_vent_index", vent_index)
	return mi


static func sunward_seam_footprint(src, tier: String, beat: float, low := false) -> Vector3:
	var core_mod = load("res://fx/layers/core.gd")
	var death_mod = load("res://fx/fx_death.gd")
	var b := clampf(beat, 0.22, 1.15)
	var px: float = float(core_mod.death_pixels(tier)) * b * (0.82 if low else 1.0)
	var world: float = px * float(death_mod.STAGING_UNITS_PER_PIXEL)
	var cap := 0.0
	if is_instance_valid(src) and src.hull != null:
		cap = float(src.hull.L) * float(core_mod.DEATH_BODY_MAX_L) * clampf(b, 0.25, 1.0)
		world = minf(world, cap)
	return Vector3(world, px, cap)


static func meridian_footprint(src, extent: float, floor_px: float, beat := 1.0, low := false) -> Vector3:
	var size := extent * (0.84 if low else 1.0)
	var cap := 0.0
	if is_instance_valid(src) and src.hull != null:
		cap = float(src.hull.L) * 0.58 * clampf(beat, 0.25, 1.0)
		size = minf(size, cap)
	return Vector3(size, floor_px * (0.84 if low else 1.0), cap)


# One seam's blast card, sized and lit the same way for every faction (issue 4135): what it draws is the caller's asset,
# card mode and tint. `fp` is seam_footprint's size in world units, its pixel floor and its hull cap.
# An unanchored card carries half the drift the hull broke with (issue 4256: the held drift on a late cut).
static func _seam_card_motion(fx, src, anchor: Node3D) -> Vector3:
	if is_instance_valid(src) and not is_instance_valid(anchor):
		return load("res://fx/fx_death.gd").held_velocity(fx, src) * 0.5
	return Vector3.ZERO


static func _dress_seam_card(mi: MeshInstance3D, src, tier: String, beat: float, at: float, fp: Vector3,
		floor_px: float, cooling: float, mode: float, tint: Color) -> MeshInstance3D:
	if mi == null:
		return null
	mi.set_meta("death_core_tier", tier)
	mi.set_meta("death_core_beat", beat)
	var m := mi.material_override as ShaderMaterial
	if m != null:
		m.set_shader_parameter("mode", mode)
		m.set_shader_parameter("mid_col", Vector3(tint.r, tint.g, tint.b))
		m.set_shader_parameter("afterglow", clampf(cooling, 0.0, 1.0))
		# Issue 3887 (R3): a wreck secondary's card never draws under its own size (75 to 100 px, so never under the
		# playbook's 75 px floor) at any view depth: the shader lifts it after the hull cap (floor_after_cap); the
		# secondary's own cap (100 px) keeps it off the open rooms (issue 2966 r9)
		m.set_shader_parameter("floor_after_cap", floor_px)
	if is_instance_valid(src) and src.has_meta("death_secondary_cards") and floor_px > 0.0:
		(src.get_meta("death_secondary_cards") as Array).append([at, fp.y, fp.x, fp.z, cooling, floor_px])
	return mi


# Issue 4135: a blast on one opened seam, for any faction. `asset`, `mode` and `tint` come from breakup_profile.gd and
# faction_look.gd. The card node is named after the asset's faction (fx_death_meridian_seam_1).
static func emit_seam_blast(fx, src, p: Vector3, n: Vector3, at: float, tier: String, beat: float, soft: bool,
		frame, anchor: Node3D, role: String, seam_index: int, duration: float, floor_px: float, cooling: float,
		asset: String, mode: float, tint: Color) -> MeshInstance3D:
	var fp := sunward_seam_footprint(src, tier, beat, String(fx.quality) == "low")
	var calm := soft or bool(fx.reduce_flashing)
	var slot := maxi(seam_index, 0)
	var mi := _spawn_card(fx, src, asset, p, at, minf(duration, 0.68), fp.x, fp.y,
		"fx_death_%s_seam_%d" % [str(spec(asset).get("faction", "ship")), slot], calm, 0.95 if calm else 3.8, frame,
		_seam_card_motion(fx, src, anchor), anchor, "core", role, false, n, slot, fp.z)
	return _dress_seam_card(mi, src, tier, beat, at, fp, floor_px, cooling, mode, tint)


static func emit_sunward_seam_blast(fx, src, p: Vector3, n: Vector3, at: float, tier: String,
		beat: float, soft: bool, frame = null, anchor: Node3D = null, role := "seam_blast",
		seam_index := 0, duration := 0.62, floor_px := 0.0, cooling := 1.0) -> MeshInstance3D:
	var fp := sunward_seam_footprint(src, tier, beat, String(fx.quality) == "low")
	var calm := soft or bool(fx.reduce_flashing)
	var slot := maxi(seam_index, 0)
	var mi := _spawn_card(fx, src, "death_sunward_core", p, at, minf(duration, 0.68), fp.x, fp.y,
		"fx_death_sunward_seam_%d" % slot, calm, 0.95 if calm else 3.8, frame,
		_seam_card_motion(fx, src, anchor), anchor, "core", role, false, n, slot, fp.z)
	return _dress_seam_card(mi, src, tier, beat, at, fp, floor_px, cooling, float(load("res://fx/layers/core.gd").FLAME),
		load("res://fx/faction_look.gd").core("sunward"))


static func emit_meridian_blast(fx, src, p: Vector3, along: Vector3, at: float, extent: float,
		floor_px: float, power: float, soft: bool, frame = null, beat := 1.0,
		anchor: Node3D = null, role := "meridian_split", duration := 0.66) -> MeshInstance3D:
	var core_mod = load("res://fx/layers/core.gd")
	var low: bool = String(fx.quality) == "low"
	var fp := meridian_footprint(src, extent, floor_px, beat, low)
	var size := fp.x
	var cap := fp.z
	var vel := _seam_card_motion(fx, src, anchor)
	var effective_soft := soft or bool(fx.reduce_flashing)
	var active_pow := (0.95 if effective_soft else maxf(power, 3.8))
	var mi := _spawn_card(fx, src, "death_meridian_arc_blast", p, at, minf(duration, 0.68), size,
		fp.y, "fx_death_meridian_arc_blast", effective_soft, active_pow,
		frame, vel, anchor, "core", role, false, along, -1, cap)
	if mi != null:
		mi.set_meta("death_core_tier", str(src.death_tier) if is_instance_valid(src) else "cruiser")
		mi.set_meta("death_core_beat", beat)
		mi.set_meta("meridian_layer", "arc_blast")
		var m := mi.material_override as ShaderMaterial
		if m != null:
			var tint: Color = load("res://fx/faction_look.gd").core("meridian")
			m.set_shader_parameter("mode", float(core_mod.GUTTER))
			m.set_shader_parameter("mid_col", Vector3(tint.r, tint.g, tint.b))
	return mi
