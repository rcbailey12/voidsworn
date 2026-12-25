extends RefCounted
# Build D: the FX clock owns charge, rift and pulse layers. Callers still own rules positions and damage.

const LOOK := preload("res://fx/faction_look.gd")
const SH := preload("res://fx/fx_shaders.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const NOVA_CHARGE := 0.50
const NOVA_FLIGHT := 0.35
const NOVA_STYLES := ["ember_hammer", "crown_lance"]
const NOVA_DEFAULT := "ember_hammer"
const NOVA_SAMPLES := 8        # wake cards along one flight
# Issue 4558: what the blast does to the clock and the camera. A torpedo is 4 frames, 0.012 and 0.4 (fx_weapons.gd).
const NOVA_STOP := 4
const NOVA_PUNCH := 0.015
const NOVA_SHAKE := 0.5
const CUE_LIFE := 0.52         # an ability cue is brief: the battle holds about 0.3 s for it
const CUE_POINTS := 6          # engines, muzzles or wounds one cue lights at most
const TUBE_LOOKS := ["torp", "rockets", "star"]
const RIFT_SHAPES := {"arch": SH.RING_RIFT_ARCH, "scan": SH.RING_RIFT_SCAN, "vent": 7, "bloom": 8, "facet": 9, "fold": 10}
const GHOST := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
global uniform float scene_t;
uniform vec3 tint;
uniform float start;
uniform float life = 0.4;
void fragment() {
	float t = clamp((scene_t - start) / max(life, 0.001), 0.0, 1.0);
	float edge = 1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float band = 0.68 + 0.32 * sin(VERTEX.y * 9.0 + t * 4.0);
	ALBEDO = tint * (0.18 + 1.1 * edge * edge) * band;
	ALPHA = smoothstep(0.0, 0.20, t) * (1.0 - smoothstep(0.28, 1.0, t)) * 0.55;
}
"""


# The layer book and the weapon file both load this script, so a preload back would be a cycle. load() returns the script
# the resource cache already holds; no cue reads the disk in a fight.
static func _book() -> GDScript:
	return load("res://fx/layers/book.gd")


static func _weapons() -> GDScript:
	return load("res://fx/fx_weapons.gd")


# Issue 4197: Nova is a spinal weapon. It charges, fires and lands as authored pieces: the baked charge at the bow, a
# sculpted shell with a baked wake, then the firing faction's own baked core. No code-drawn ring, orb or streak is left.
# It spends none of fx.rng: the same Nova leaves every later effect on its path.
# An unknown style plays the default, Ember Hammer.
static func nova(fx, ship, target: Vector3, pace: float, style := NOVA_DEFAULT) -> float:
	var book := _book()
	var rng_keep: int = fx.rng.state
	var start: float = fx.now
	var charge := NOVA_CHARGE * pace
	var fire := start + charge
	var flight := NOVA_FLIGHT * pace
	var impact := fire + flight
	var muzzle: Vector3 = ship.to_world(ship.hull.bow)
	var dv := target - muzzle
	var axis := _axis(dv, ship.dir_world(Vector3.RIGHT))
	var crown := style == "crown_lance"
	var ember := LOOK.weapon(ship.faction)
	var pale: Color = ship.fac["accent"] if ship.faction == "sunward" else ember.lerp(Color.WHITE, 0.32)
	var trim := pale if crown else ember
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var u: float = fx.unit
	var size := 4.0 * k
	var calm := 0.6 if fx.reduce_flashing else 1.0

	# Charge: hoops close on the bow and the mouth heats. The Crown Lance adds hoops down its line.
	book.draw_attached(fx, "lw_muzzle_gather_lance", ship, muzzle, axis, start, size * 1.25, charge, trim, 2.6 * calm, 1.0, 1.0, 26.0)
	book.draw_attached(fx, "lw_muzzle_heat", ship, muzzle, axis, start + charge * 0.4, size * 0.7, charge * 0.6 + 0.35, trim, 1.4 * calm, 1.0, 0.0)
	if crown:
		for j in 3:
			book.draw(fx, "lw_muzzle_ring", muzzle + axis * k * u * (1.2 + j * 1.5), axis, start + charge * (0.15 + j * 0.2),
				size * (0.95 - j * 0.16), charge * 0.45, pale, 1.25 * calm, -axis * 2.0 * k * u, 0.7)
	fx.light(muzzle, start, charge, 3.0, trim, 2, size * 5.0)

	fx.later(fire, func nova_fire() -> void:
		var fire_rng: int = fx.rng.state
		if fx.ship(ship.id) == ship and not ship.dead and not ship.gone:
			ship.hit_react(fx, 0.8, ship.hull.bow, Vector3.LEFT, "recoil")
		book.draw_flash(fx, "lw_muzzle_pop", muzzle, axis, fire, size * 0.9, 0.16, trim.lerp(Color.WHITE, 0.25), 3.0, 0, 18.0)
		book.draw(fx, "lw_muzzle_ring", muzzle + axis * 0.4 * k * u, axis, fire, size * 1.15, 0.30, trim, 1.4 * calm, axis * 4.0 * k * u, 0.7)
		COMBAT_VFX.draw(fx, "wpn_muzzle_flash_heavy", muzzle, axis, fire, size * 1.7, 0.34, trim, 1.35 * calm,
			axis * 1.5 * k * u, 0.92, 30.0, null, false)
		fx.motes(muzzle, axis, fire, ship.faction, size * 0.7, 0.8)
		fx.rng.state = fire_rng)

	# Flight: the same sculpted shell the big guns fire, a hot head on it, and the baked exhaust left behind.
	var v := dv / flight
	_weapons()._spawn_w2_round(fx, "macro", ship.faction, muzzle, v, fire, flight, 0.0, size * 0.62)
	book.draw(fx, "lw_muzzle_core_lance" if crown else "lw_muzzle_pop", muzzle, axis, fire, size * 0.62, flight, trim, 2.2 * calm, v, 0.95, 0.0, 20.0)
	for j in NOVA_SAMPLES:
		var t := fire + flight * float(j + 1) / float(NOVA_SAMPLES + 1)
		var p := muzzle + v * (t - fire)
		COMBAT_VFX.draw(fx, "wpn_trail_exhaust_plume", p, -axis, t, size * (0.95 if crown else 1.25), 0.34,
			trim, 1.05 * calm, -axis * 1.6 * k * u, 0.84, 14.0, null, true)
		fx.dst(p, t, 0.16, size * 0.7, size * 1.9, 1, 0.28 if crown else 0.17)
	fx.transit_round(muzzle, v, fire, impact, 3.0, trim, size * 5.0)
	fx.rng.state = rng_keep

	fx.later(impact, nova_land.bind(fx, ship.faction, target, impact, trim, crown))
	return impact


# The blast: the faction's baked core (booked once through the flash budget), the baked break hoop and its thrown matter.
# The break hoop is the shield break bake: its torn edge reads as a blast front where the muzzle hoop reads as a gun.
static func nova_land(fx, faction: String, p: Vector3, at: float, col: Color, crown: bool) -> void:
	var book := _book()
	var rng_keep: int = fx.rng.state
	var calm := 0.6 if fx.reduce_flashing else 1.0
	var world: float = (25.0 if crown else 30.0) * fx.unit
	var booked: bool = fx.flash_at(p, at, 12.0, SH.flash_sprite_floor(0, 54.0), 0.17)
	var seam: Dictionary = BREAKUP.of(faction)
	var core := DEATH_VFX._spawn_card(fx, null, str(seam["asset"]), p, at, 0.66, world, 96.0, "fx_nova_core", not booked,
		3.8, null, Vector3.UP * 2.0 * fx.unit, null, "nova_core", "nova")
	if core != null:
		var m := core.material_override as ShaderMaterial
		var tint := LOOK.core(faction)
		m.set_shader_parameter("mode", float(seam["mode"]))
		m.set_shader_parameter("mid_col", Vector3(tint.r, tint.g, tint.b))
	fx.light(p, at, 0.39, 6.0, col, 0, 32.0, false, true)
	book.draw(fx, "lw_shield_break_ring", p, Vector3.UP, at + 0.02, 20.0, 0.52, col, 1.3 * calm, Vector3.ZERO, 0.75, 1.0, 70.0)
	if crown:
		book.draw(fx, "lw_muzzle_ring", p, Vector3.UP, at + 0.12, 26.0, 0.56, col.lerp(Color.WHITE, 0.25), 1.1 * calm, Vector3.ZERO, 0.6, 1.0, 84.0)
	fx.dst(p, at, 0.48, 6.0, 40.0, 0, 0.62)
	for j in 3:
		var arm := TAU * float(j) / 3.0 + 0.4
		fx.motes(p, Vector3(cos(arm), 0.35, sin(arm)).normalized(), at + 0.03 * j, faction, 11.0, 1.1)
	# The stop goes through the one shared gate (issue 4283), so a hit landing beside the blast never stutters the clock.
	# fx.gd scales the punch and shake for reduce flashing and the shake setting, and drops the punch under reduce motion.
	_weapons()._hit_stop(fx, at, NOVA_STOP)
	fx.punch(at, NOVA_PUNCH, p)
	if not fx.reduce_motion: fx.shake(at, NOVA_SHAKE, p)
	fx.rng.state = rng_keep


# ---------------------------------------------------------------- where a cue sits on its ship (issue 4197)
# Every row is {"p", "n"} in the ship's own frame and comes from the hull: an engine bell, a gun muzzle, a thruster mouth,
# a wound, or plating a ray found. Nothing starts at the hull's centre (RULEBOOK 6.7), and none of it reads the aim stream.

static func engine_sites(ship) -> Array:
	var out: Array = []
	var bells: Array = ship.hull.nozzles
	for i in bells.size():
		if i in ship.dead_nozzles:
			continue
		var bell: Dictionary = bells[i]
		out.append({"p": bell["p"], "n": _axis(bell.get("d", Vector3.LEFT), Vector3.LEFT), "r": float(bell.get("r", 0.5))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["r"]) > float(b["r"]))
	return out.slice(0, CUE_POINTS)


# The muzzles, turned with their turrets. "tubes" keeps the torpedo and rocket mouths when the ship has any (reload).
static func muzzle_sites(fx, ship, tubes: bool) -> Array:
	var hull = ship.hull
	var looks: Dictionary = _weapons().LOOK_BY_ID
	var rows: Array = hull.points.get("gun", [])
	if tubes:
		var racks := rows.filter(func(pt: Dictionary) -> bool: return str(looks.get(str(pt["weapon"]), "")) in TUBE_LOOKS)
		if not racks.is_empty():
			rows = racks
	var out: Array = []
	var used := {}
	for pt: Dictionary in rows:
		# Dictionary.get works out its default first, so a turret row without "i" must not reach it
		var mouth: int = int(pt["tur"]) if pt.has("tur") else -1 - int(pt.get("i", 0))
		var key := "%d|%d" % [int(pt.get("slot", 0)), mouth]   # one mouth a turret
		if used.has(key):
			continue
		used[key] = true
		if pt.has("tur"):
			var m: Dictionary = hull.muzzle_at(pt, hull.turret_yaw(int(pt["tur"]), fx.now))
			out.append({"p": m["p"], "n": m["f"]})
		else:
			out.append({"p": pt.get("iris_p", pt["p"]), "n": pt["f"]})
	if out.is_empty():
		for m: Dictionary in hull.mounts_for(hull.c + Vector3(hull.L, 0.0, 0.0), 3):   # no authored gun: its plating stations
			out.append({"p": m["p"], "n": m["n"]})
	# spread a long battery over its whole row
	var step := maxi(1, ceili(float(out.size()) / CUE_POINTS))
	return range(0, out.size(), step).map(func(i: int) -> Dictionary: return out[i])


# Thruster mouths on both flanks, fore and aft: the authored hp_rcs, else the plating a ray finds there. Issue 4212: an
# authored block fires from its own modelled bores along their own axes, through the same gate the turns and recoil use
# (render/ship_view.gd rcs_emit_dir and rcs_bore_samples), so a bore facing away from the burn stays dark.
static func flank_sites(ship) -> Array:
	var hull = ship.hull
	var sv := load("res://render/ship_view.gd")
	var allow: bool = not bool(hull.rcs_mouths_authored)
	var out: Array = []
	for side: float in [-1.0, 1.0]:
		for end: float in [-0.3, 0.3]:
			var away := Vector3(0.0, 0.0, side)
			var h: Dictionary = hull.jet(hull.c + Vector3(end * hull.L, 0.0, side * 0.5 * hull.W), hull.c + Vector3(end * hull.L, 0.0, 0.0), away, away)
			if h.is_empty():
				continue
			var face: Vector3 = h["n"] if (h["n"] as Vector3).dot(away) > 0.2 else away
			var emit: Vector3 = sv.rcs_emit_dir(h, face, allow)
			if emit == Vector3.ZERO:
				continue
			var bores: Array = sv.rcs_bore_samples(str(ship.faction), h, emit, float(hull.L), allow)
			if bores.is_empty():
				continue
			# one cue piece a block at most two bores, so a four-bell quad reads as one burn, not four
			var step := maxi(1, ceili(float(bores.size()) / 2.0))
			for bi in range(0, bores.size(), step):
				out.append({"p": bores[bi]["p"], "n": bores[bi]["d"]})
	return out


# The ship's wounds, newest first: weapon marks, then opened holes. A whole hull answers with fixed plating samples.
static func wound_sites(ship, count: int) -> Array:
	var out: Array = []
	for i in range(ship._marks.size() - 1, -1, -1):
		if out.size() >= count:
			return out
		out.append({"p": ship._marks[i].c, "n": ship._marks[i].n, "wound": true})
	for ents: Array in ship._ents:
		for e in ents:
			if out.size() < count and (e.n as Vector3).length_squared() > 0.5:
				out.append({"p": e.c, "n": e.n, "wound": true})
	var key := 0
	while out.size() < count and key < count + 3:
		var h: Dictionary = ship.hull.site_sample(key % 3, 40 + key, Vector2(0.0, 1.0), 0.6)
		key += 1
		if not h.is_empty():
			out.append({"p": h["p"], "n": h["n"], "wound": false})
	return out


# The plating above the ship's core: a command is the whole ship's, but it still starts on the hull.
static func crown_site(ship) -> Dictionary:
	var h: Dictionary = ship.hull.surface(ship.hull.core, Vector3.UP)
	if h.is_empty():
		h = ship.hull.site_sample(1, 47, Vector2(0.0, 1.0), 1.0)
	return h


# ---------------------------------------------------------------- the ability cues (issue 4197)

# One entry for every ability the battle plays. What the ability does decides which part of the ship answers.
static func ability(fx, ship, ab: String) -> void:
	var rng_keep: int = fx.rng.state
	match ab:
		"overburn", "frenzy": _engine_cue(fx, ship, ab == "frenzy")
		"evasive": _evasive_cue(fx, ship)
		"focus", "reload", "rearm": _muzzle_cue(fx, ship, ab != "focus")
		"surge": _surge_cue(fx, ship)
		"repair", "regrow", "reclaim": _repair_cue(fx, ship)
		_: _crown_cue(fx, ship, false)
	fx.rng.state = rng_keep   # a cue is dressing: the effects after it stay on their own path


static func _calm(fx) -> float:
	return 0.6 if fx.reduce_flashing else 1.0


static func _ride(ship) -> Node3D:
	return ship._dmg_root if is_instance_valid(ship._dmg_root) else ship.root


# Overburn and thermal rush: every live bell flares, with a burst of what the drive throws.
static func _engine_cue(fx, ship, rush: bool) -> void:
	var book := _book()
	var t: float = fx.now
	var c := LOOK.engine(ship.faction)
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var u: float = maxf(fx.unit, 0.0001)
	var calm := _calm(fx)
	var bells := engine_sites(ship)
	for i in bells.size():
		var p: Vector3 = ship.to_world(bells[i]["p"])
		var aft: Vector3 = ship.dir_world(bells[i]["n"])
		var r: float = clampf(float(bells[i]["r"]) / u, 0.35 * k, 1.6 * k)
		var at := t + (i % 3) * 0.035
		book.draw_attached(fx, "lw_muzzle_heat", ship, p, aft, at, r * 2.6, CUE_LIFE, c, 1.6 * calm, 1.0, 0.0, 8.0)
		COMBAT_VFX.draw(fx, "wpn_trail_exhaust_plume", p, aft, at, r * 5.2, CUE_LIFE, c, 1.3 * calm,
			aft * r * 2.0 * u, 0.9, 16.0, _ride(ship), false)
		if rush:
			COMBAT_VFX.draw(fx, "wpn_trail_exhaust_plume", p, aft, at + 0.2, r * 4.2, CUE_LIFE * 0.8, c, 1.15 * calm,
				aft * r * 2.6 * u, 0.8, 12.0, _ride(ship), false)
		if i < 3:
			fx.motes(p, aft, at + 0.03, ship.faction, r * 4.0, 0.75)
	if not bells.is_empty():
		fx.light(ship.to_world(bells[0]["p"]) + ship.dir_world(bells[0]["n"]) * k * u, t, 0.6, 3.0 * calm, c, 1, ship.hull.L * 0.9)


# Evasive: the flank thrusters answer on both sides at once.
static func _evasive_cue(fx, ship) -> void:
	var book := _book()
	var t: float = fx.now
	var c := LOOK.engine(ship.faction)
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var calm := _calm(fx)
	var jets := flank_sites(ship)
	for i in jets.size():
		var p: Vector3 = ship.to_world(jets[i]["p"])
		var out: Vector3 = ship.dir_world(jets[i]["n"])
		var at := t + (i % 2) * 0.06
		COMBAT_VFX.draw(fx, "wpn_trail_exhaust_plume", p, out, at, 2.3 * k, 0.40, c, 1.0 * calm,
			out * 2.4 * k * fx.unit, 0.78, 12.0, _ride(ship), false)
		book.draw_attached(fx, "lw_muzzle_heat", ship, p, out, at, 0.8 * k, 0.34, c, 1.2 * calm, 1.0, 0.0)
		fx.light(p + out * 0.8 * k * fx.unit, at, 0.34, 1.3 * calm, c, 1, 6.0 * k)


# Focus, reload and rearm: the guns themselves charge, then close with the muzzle's own pressure hoop.
static func _muzzle_cue(fx, ship, tubes: bool) -> void:
	var book := _book()
	var t: float = fx.now
	var c := LOOK.weapon(ship.faction)
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var calm := _calm(fx)
	var guns := muzzle_sites(fx, ship, tubes)
	for i in guns.size():
		var p: Vector3 = ship.to_world(guns[i]["p"])
		var out: Vector3 = ship.dir_world(guns[i]["n"])
		var at := t + i * 0.03
		book.draw_attached(fx, "lw_muzzle_gather_lance", ship, p, out, at, 1.5 * k, 0.34, c, 2.0 * calm, 1.0, 1.0, 12.0)
		book.draw_attached(fx, "lw_muzzle_ring", ship, p, out, at + 0.30, 1.15 * k, 0.24, c, 1.3 * calm, 0.75, 1.0, 9.0)
	if not guns.is_empty():
		fx.light(ship.to_world(guns[0]["p"]) + ship.dir_world(guns[0]["n"]) * k * fx.unit, t, 0.6, 2.0 * calm, c, 2, 9.0 * k)


# Surge: the fitted shield cage shimmers stern to bow. A ship with no cage has nothing to shimmer, so its crown answers.
static func _surge_cue(fx, ship) -> void:
	if ship._shield_mat == null:
		_crown_cue(fx, ship, false)
		return
	var rad: Vector3 = ship.hull.shield_radii()
	var t: float = fx.now
	var calm := _calm(fx)
	var span := maxf(rad.x, rad.z)
	var full := maxf(float(ship._shield_fraction), 0.35)
	for j in 3:
		var along := -0.6 + 0.6 * j
		var over := sqrt(1.0 - along * along)
		ship.shield_hit(fx, Vector3(rad.x * along, rad.y * over, 0.0), t + j * 0.09, 0.55 * calm, span * 0.95, 0.6, full)
	fx.light(ship.to_world(ship.hull.shield_centre()) + ship.dir_world(Vector3.UP) * rad.y, t, 0.6, 2.0 * calm,
		LOOK.shield(ship.faction), 1, span * 1.8)


# Repair, regrowth and reclaim: the work happens on the wounds.
static func _repair_cue(fx, ship) -> void:
	var t: float = fx.now
	var c := LOOK.ichor(ship.faction) if ship.faction == "chorus" else LOOK.core(ship.faction)
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var calm := _calm(fx)
	var sites := wound_sites(ship, 4)
	for i in sites.size():
		var p: Vector3 = ship.to_world(sites[i]["p"])
		var n: Vector3 = ship.dir_world(sites[i]["n"])
		var at := t + i * 0.07
		COMBAT_VFX.draw(fx, "wpn_impact_energy_core", p + n * 0.12 * k * fx.unit, n, at, 1.8 * k, 0.48, c, 0.75 * calm,
			Vector3.ZERO, 0.75, 12.0, _ride(ship), false, null, false, true)   # issue 4212: the repair keeps its energy on Low
		fx.motes(p, n, at + 0.04, ship.faction, 1.7 * k, 0.8, 0.8)
		if i == 0:
			fx.light(p + n * k * fx.unit, t, 0.6, 1.8 * calm, c, 1, 9.0 * k)


# A command, or an ability with no part of its own: one compact baked hoop on the plating over the core, and its motes.
static func _crown_cue(fx, ship, command: bool) -> void:
	var site := crown_site(ship)
	if site.is_empty():
		return
	var book := _book()
	var t: float = fx.now
	var c := LOOK.weapon(ship.faction)
	var k: float = maxf(float(ship.scale_k()), 0.1)   # never zero, so no clamp below inverts
	var calm := _calm(fx)
	var p: Vector3 = ship.to_world(site["p"])
	var n: Vector3 = ship.dir_world(site["n"])
	var lift: Vector3 = n * 0.25 * k * fx.unit
	var size := clampf(float(ship.hull.L) * 0.20 / maxf(fx.unit, 0.0001), 1.6 * k, 3.6 * k)
	book.draw_attached(fx, "lw_muzzle_heat", ship, p, n, t, size * 0.45, CUE_LIFE, c, 1.2 * calm, 1.0, 0.0)
	book.draw_attached(fx, "lw_shield_break_ring" if command else "lw_muzzle_ring", ship, p + lift, n, t + 0.03,
		size, 0.50, c, 1.4 * calm, 0.85, 1.0, 22.0)
	if command:
		book.draw_attached(fx, "lw_muzzle_ring", ship, p + lift * 2.0, n, t + 0.22, size * 0.8, 0.42, c.lerp(Color.WHITE, 0.2), 1.2 * calm, 0.75, 1.0, 18.0)
	fx.motes(p, n, t + 0.04, ship.faction, size * 0.7, 0.8)
	fx.light(p + n * 1.2 * k * fx.unit, t, 0.6, (2.6 if command else 2.0) * calm, c, 1, 11.0 * k)


# Cards these cues can ask for that a faction's own guns and hits do not already load (RULEBOOK 12: no disk read in a
# fight). fx._battle_atlas_paths adds them to the load cover.
static func warm_paths_for(factions: Array) -> Dictionary:
	var out := {}
	# area blasts and commands open the break hoop and the arc cards with no shield on the board. Issue 4212: the rifts, the
	# beam harmonics and the intercepted round draw the hoops, a glance the contact pop, and the Nova charges with the
	# gather and core lance cards on every fleet (a fleet with lances of its own may still not have fired one yet).
	for kind: String in ["lw_shield_break_ring", "lw_shield_arc_gauss", "lw_muzzle_ring", "lw_muzzle_heat", "lw_muzzle_pop",
			"lw_muzzle_gather_lance", "lw_muzzle_core_lance"]:
		for channel: String in ["color", "flow", "thickness"]:
			out["res://fx/atlases/weapons/%s/%s_%s.png" % [kind, kind, channel]] = ATLAS_STOCK.COMMON_BUCKET
	if not factions.is_empty():
		for asset: String in ["wpn_impact_energy_core", "wpn_trail_exhaust_plume", "wpn_muzzle_flash_heavy"]:
			if COMBAT_VFX.has_asset(asset):
				for channel: String in COMBAT_VFX._channels(asset):
					out[COMBAT_VFX.atlas_path(asset, channel)] = ATLAS_STOCK.COMMON_BUCKET
	return out


static func _axis(v: Vector3, fallback: Vector3) -> Vector3:
	return v.normalized() if v.length_squared() > 0.00001 else fallback


static func _shape(ship) -> int:
	return RIFT_SHAPES.get(ship.fac.get("rift_shape", "arch"), RIFT_SHAPES["arch"])


static func _rift(fx, ship, p: Vector3, axis: Vector3, t: float, beat: float, entering: bool) -> void:
	var c := LOOK.weapon(ship.faction)
	var shape := _shape(ship)
	var size: float = maxf(ship.hull.W * 1.55, ship.hull.L * 0.54)
	var peak := t + beat
	# Main tear, moving edge, quiet lens and wake. No sparks or shield surfaces. Issue 4212 (RULEBOOK 6.9a): the tear and
	# its edges are the baked break and muzzle hoops, not drawn rings, and the heat at the apex is the baked heat card.
	# fx.rng moves on by exactly the three draws the drawn rings took, whether or not a card is on disk.
	var book := _book()
	var calm := _calm(fx)
	var rng_keep: int = fx.rng.state
	book.draw(fx, "lw_shield_break_ring", p, axis, t, size, beat + 0.31, c, 1.7 * calm, Vector3.ZERO, 0.95, 1.0, 43.0)
	book.draw(fx, "lw_muzzle_ring", p, Vector3.UP, peak - beat * 0.4, size * 1.32, 0.58, c, 0.8 * calm, Vector3.ZERO, 0.75, 1.0)
	book.draw(fx, "lw_muzzle_ring", p + axis * size * 0.1, axis, peak - beat * 0.44, size * 0.6, beat + 0.36, c, 1.2 * calm,
		axis * size * (0.73 if entering else -0.53), 0.85, 1.0, 18.0)
	book.draw(fx, "lw_muzzle_heat", p, axis, peak - beat * 0.3, size * 0.5, 0.47, c, 1.1 * calm, Vector3.ZERO, 0.8, 0.0, 18.0)
	fx.rng.state = rng_keep
	for i in 3:
		fx.rng.randf()
	fx.dst(p, t, beat + 0.34, size * 0.23, size * 1.25, 1, 0.8 if shape == RIFT_SHAPES["fold"] else 0.52)
	fx.light(p, peak - beat * 0.46, 0.60, 3.2, c, 1, size * 2.15)
	var right := _axis(axis.cross(Vector3.UP), Vector3.FORWARD)
	for j in 5:
		var angle := TAU * float(j) / 5.0
		var off := right * cos(angle) + Vector3.UP * sin(angle) * 0.72
		var signed_axis := axis if entering else -axis
		var origin := p + off * size * 0.26 - signed_axis * size * 0.55
		var dir := (signed_axis - off * 0.43).normalized()
		var life := 0.38 + j * 0.021
		fx.rib(origin, dir, size * 0.73, peak - beat * 0.25 + j * 0.027, life, c, 0.55, size * 0.10, size * 0.024, 1)


static func arrive(fx, ship, pace: float, delay: float, risen: bool) -> float:
	var t: float = fx.now + delay
	var opening := (0.20 if risen else 0.35) * pace
	var reveal := (0.33 if risen else 0.40) * pace
	var p: Vector3 = ship.to_world(ship.hull.core)
	var bow: Vector3 = ship.dir_world(Vector3.RIGHT)
	_rift(fx, ship, p, bow, t, opening, true)
	# Read at the apex, then hand the hull back to the normal movement and hit-reaction pose. Issue 4212: a baked hoop
	# rides out along the bow in place of the drawn ring, with the one fx.rng draw the ring took.
	var rng_keep: int = fx.rng.state
	_book().draw(fx, "lw_muzzle_ring", p, bow, t + opening, ship.hull.L * 0.44, reveal + 0.20, LOOK.weapon(ship.faction),
		1.12 * _calm(fx), bow * ship.hull.L * 1.35, 0.85, 1.0, 18.0)
	fx.rng.state = rng_keep
	fx.rng.randf()
	ship.start_rift_pose(t + opening, reveal, true, fx.reduce_motion)
	return t + opening + reveal


static func _ghost(fx, ship, at: float, life: float) -> void:
	if fx.reduce_motion:
		return
	var ghost := Node3D.new()
	ghost.name = "fx_warp_echo"
	fx.add_child(ghost)
	var m: ShaderMaterial = fx.mat(GHOST, -2)
	var c := LOOK.weapon(ship.faction)
	m.set_shader_parameter("tint", Vector3(c.r, c.g, c.b))
	m.set_shader_parameter("start", at)
	m.set_shader_parameter("life", life)
	var candidates: Array = ship.meshes.filter(func(part): return is_instance_valid(part) and part.mesh != null and part.is_visible_in_tree())
	# Instanced meshes share the real hull's resources and LODs. Bound part count on very large multipart imports.
	if candidates.size() > 16:
		candidates.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool:
			return (a.global_basis.get_scale().abs() * a.get_aabb().size).length_squared() > (b.global_basis.get_scale().abs() * b.get_aabb().size).length_squared())
	for part: MeshInstance3D in candidates.slice(0, 16):
		var echo := MeshInstance3D.new()
		echo.mesh = part.mesh
		echo.material_override = m
		echo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		echo.lod_bias = 0.3
		ghost.add_child(echo)
		echo.global_transform = part.global_transform
	fx.later(at + life, fx.free_effect.bind(weakref(ghost)))


static func fold(fx, ship, pace: float, transfer: Callable) -> float:
	var t: float = fx.now
	var blink := transfer.is_valid()
	var depart := (0.25 if blink else 0.20) * pace
	var reveal := (0.25 if blink else 0.20) * pace
	var p: Vector3 = ship.to_world(ship.hull.core)
	var bow: Vector3 = ship.dir_world(Vector3.RIGHT)
	_rift(fx, ship, p, bow, t, depart, false)
	_ghost(fx, ship, t, depart + 0.23)
	ship.start_rift_pose(t, depart, false, fx.reduce_motion)
	fx.later(t + depart, func fold_release() -> void:
		if fx.ship(ship.id) != ship or ship.dead or ship.gone or not is_instance_valid(ship.root):
			return
		ship.clear_rift_pose()
		if blink:
			transfer.call()
			ship.break_trails_at_teleport()
		var dest: Vector3 = ship.to_world(ship.hull.core)
		_rift(fx, ship, dest, bow, t + depart, reveal * 0.30, true)
		ship.start_rift_pose(t + depart, reveal, true, fx.reduce_motion))
	return t + depart + reveal


static func jump(fx, ship, pace: float) -> float:
	var t: float = fx.now
	var depart := 0.40 * pace
	var spool := depart * 0.5
	var bow: Vector3 = ship.dir_world(Vector3.RIGHT)
	var c := LOOK.engine(ship.faction)
	var k: float = ship.scale_k()
	_rift(fx, ship, ship.to_world(ship.hull.core), bow, t, depart, false)
	for nozzle in ship.hull.nozzles:
		var p: Vector3 = ship.to_world(nozzle["p"])
		fx.rib(p, _axis(ship.dir_world(nozzle.get("d", Vector3.LEFT)), -bow), 5.0 * k, t, depart + 0.17, c, 1.05, 1.9 * k, 0.3 * k, 0)
	ship.start_rift_pose(t + spool, depart - spool, false, fx.reduce_motion)
	fx.later(t + depart, func escape() -> void:
		if fx.ship(ship.id) == ship and not ship.dead and not ship.gone and is_instance_valid(ship.root):
			ship.clear_rift_pose()
			ship.hide_live_hull()
			fx.remove_ship(ship.id, false))
	return t + depart


# The flagship's command, under the banner (issue 1524).
static func pulse(fx, ship, command: bool) -> void:
	var rng_keep: int = fx.rng.state
	_crown_cue(fx, ship, command)
	fx.rng.state = rng_keep


static func bay(fx, ship, mouth: Vector3, normal: Vector3, toward: Vector3, t: float, seat := {}) -> void:
	var c := LOOK.engine(ship.faction)
	var k: float = ship.scale_k()
	var axis := _axis(toward, normal)
	var weapons := load("res://fx/fx_weapons.gd")
	var frame: Transform3D = seat.get("surface_frame", Transform3D.IDENTITY)
	var local_axis := frame.basis.inverse() * axis
	fx.ring(mouth, normal, t, 0.65, c, 1.55, k * 1.0, k * 4.8, _shape(ship), 1.2, 1.0, 26.0)
	var draw_rib := func l_bay_rib() -> void:
		weapons._refresh_surface_contact(ship, seat)
		var pose: Transform3D = seat.get("surface_frame", frame)
		fx.rib(seat.get("p", mouth), (pose.basis * local_axis).normalized(), k * 6.2, t + 0.11, 0.52, c, 0.8, k * 2.0, k * 0.24, 1)
	var draw_vent := func l_bay_vent() -> void:
		weapons._refresh_surface_contact(ship, seat)
		var pose: Transform3D = seat.get("surface_frame", frame)
		var out := (pose.basis * local_axis).normalized()
		var side := _axis(out.cross(Vector3.UP), Vector3.FORWARD)
		var lip_n: Vector3 = seat.get("n", normal)
		for rail in [-1.0, 1.0]:
			var lip: Vector3 = seat.get("p", mouth) + lip_n * k * 0.14 + side * rail * 0.65 * k
			fx.stk(lip, t + 0.18, 0.39, c, 1.3, k * 4.9, k * 0.42, 0, out * 5.0, 0.0, 0.0, 3.0, 18.0)
			var vel: Vector3 = out * 3.1 + side * rail
			if ship.faction == "glasswrights":
				fx.spr(lip, t + 0.18, 0.65, ship.fac.damage_glow, 0.43, k * 0.45, k * 0.25, 16, vel, 1.8)
			else:
				fx.spr(lip, t + 0.18, 0.65, c, 0.43, k * 0.6, k * 3.2, 20 if ship.faction == "chorus" else 27, vel, 1.8)
	if seat.has("surface_frame"):
		fx.later(t + 0.11, draw_rib)
		fx.later(t + 0.18, draw_vent)
	else:
		draw_rib.call()
		draw_vent.call()
	fx.light(mouth, t, 0.75, 2.8, c, 1, 9.0 * k)

static func bay_ignite(fx, faction: String, p: Vector3, axis: Vector3, t: float, k: float) -> void:
	var c := LOOK.engine(faction)
	fx.sprx(6.0, p, t, 0.18, c, 1.0, k * 1.25, k * 0.15, 18, axis * 12.0)
