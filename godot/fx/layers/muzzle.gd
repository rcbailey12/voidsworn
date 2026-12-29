# Issue 2436, the muzzle layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "muzzle" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
#
# Run 2 (R492, RULEBOOK 6.9a): every visible piece is an authored bake drawn through fx/layers/book.gd, from the recipe
# tools/blender/vfx/weapon_layers/muzzle.py (Mantaflow gas for the flame tongues and ignition puffs, plain Cycles for the
# ember threads, pop shells, coils, hoops and heat discs), or today's baked "muzzle" gas. No code-drawn sprites or rings
# remain. Sizes go through the one weight table (R493, fx/weapon_weight.gd via BOOK.size). The run 1 looks the reviewers accepted stay:
#  - Shell (macro, and the junk and scatter guns that share the heavy blast): today's booked core and baked gas jet, a
#    two-stage flame tongue down the barrel line (a long tongue and a short hotter one inside it, so the root reads white
#    and the tip orange), a soft pressure hoop across the bore, a barrel mouth that glows and cools, and a spray of slow
#    curved embers off the mouth (no straight sparks).
#  - Gauss: the capacitor coils step breech to muzzle in the shot's own colour (violet-white for Eclipse), the dump gathers
#    on the mouth, then the rail's flash with its displaced-gas hoop, a short afterglow and the rails cooling. No flame.
#  - Beams: the charge (hoops closing on the focus, motes spiralling in), then a tight white-hot pop (no beige cloud), a
#    flickering emitter core held for the whole beam, and a cool-down glow when it ends.
#  - Ordnance: the hatch puffs cold gas and spills a little light; ignition pops a white-hearted core on the nozzle, kicks
#    a hot tongue out of it (an aperture hoop on the dry factions) and leaves a backblast billow by faction.
# Nothing here books an extra flash or adds a light: the booked cores and lights are today's. Quality "low" drops every
# extra; Reduce Flashing halves the extras' light.
extends RefCounted

const BOOK := preload("res://fx/layers/book.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")

static var _weap = null


static func _w():
	if _weap == null:
		_weap = load("res://fx/fx_weapons.gd")
	return _weap


static func clear_static() -> void:
	_weap = null


# No flame and no smoke on glass, obsidian and flesh (the look rules).
static func _dry(faction: String) -> bool:
	return SUBSTANCE.of(faction)["dry_muzzle"]


static func _calm(fx) -> float:
	return 0.5 if fx.reduce_flashing else 1.0


# --------------------------------------------------------------------------------------------------- shell guns

# Replaces fx_weapons._muzzle_blast (macro, and junk and scatter through _muzzle's heavy branch).
static func blast(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float, px: float, w: int, src) -> void:
	var W = _w()
	var faction: String = W._spark_faction(src)
	var dry := _dry(faction)
	var hot := col.lerp(Color.WHITE, 0.22)
	var u: float = fx.unit
	# 1. today's booked core at the mouth (the one flash this shot spends)
	W._burst(fx, p + dir * 0.14 * k * u, dir, t, 1.65 * k, "flash", 0.20, hot, 5.5, px)
	fx.record_spawn(src, p, true)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	var sz: float = k * BOOK.size(fx)
	# 2. One canonical Stage 2 heavy muzzle flipbook (replaces duplicate muzzle + lw_muzzle_tongue_macro aliases).
	if not dry:
		load("res://fx/fx_combat_vfx.gd").heavy_muzzle(fx, p, dir, t, col, k, w, src)
	# 3. a soft pressure hoop across the bore, skipped under Reduce Flashing
	if not fx.reduce_flashing:
		BOOK.draw(fx, "lw_muzzle_ring", p + dir * 0.22 * sz * u, dir, t, 1.05 * sz, 0.18,
			col.lerp(Color.WHITE, 0.6), 1.2 * c, Vector3.ZERO, 0.5, 1.0, px * 0.4)
		# Issue 3130: 3D sculpted muzzle flare petals and short hot-barrel heat shimmer on heavy guns
		if w >= 2:
			W.spawn_w2_muzzle_petals(fx, p + dir * 0.04 * k * u, dir, t, col, sz * (0.85 if w >= 3 else 0.65), 0.22, w >= 3)
		if not dry and w >= 2:
			fx.dst(p + dir * 0.35 * k * u, t + 0.02, 0.30, 0.55 * k, 1.45 * k, 1, 0.16, dir)
	# 6. the barrel mouth glows and cools (heat, not flame: no light, no flash)
	if dry:
		BOOK.draw(fx, "lw_muzzle_heat", p, dir, t + 0.03, 0.72 * sz, 0.40, col, 1.1 * c, Vector3.ZERO, 1.0, 0.0)
		return
	BOOK.draw(fx, "lw_muzzle_heat", p + dir * 0.04 * sz * u, dir, t + 0.04, 0.65 * sz, 0.45, col, 1.5 * c, Vector3.ZERO,
		1.0, 0.0, 4.0)
	# 7. Compact flash-coupled muzzle embers rooted strictly at the barrel mouth (burn out with the muzzle blast, never linger detached)
	var ember_sz := 1.05 * sz
	BOOK.draw(fx, "lw_muzzle_embers_macro", p, dir, t + 0.015, ember_sz, 0.24, col,
		1.6 * c, dir * 0.45 * sz * u, 0.92, 1.0, 3.0)


# Issue 3130: layered light-weapon muzzle coverage (las, auto, prism, plasma, plasma_cannon, bio) sized by weapon_weight.gd (R493).
# Spends zero flash budget (book=false); dry factions skip flame and embers.
static func light_muzzle(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float, px: float,
		profile: int, src = null, w := 1, mn := Vector3.ZERO, lit := true) -> void:
	var W = _w()
	var u: float = fx.unit
	var faction: String = W._spark_faction(src)
	var dry := _dry(faction)
	var organic: bool = profile == W.MUZZLE_BIO
	var ballistic: bool = profile == W.MUZZLE_BALLISTIC
	var crystal: bool = profile == W.MUZZLE_CRYSTAL
	var forward: bool = ballistic or organic
	var offset: Vector3 = dir * k * (0.28 if forward else 0.12) * u
	var lifetime := 0.23 if organic else 0.16
	var core_life := 0.12 if forward else 0.15
	fx.record_spawn(src, p, true)
	# Book-free core pulse at the bore (preserves light-gun flash budget, issue 2194)
	W._burst(fx, p + dir * k * 0.10 * u, dir, t, 1.30 * k, "flash", core_life, col,
		2.4 if organic else 3.8, px, Vector3.ZERO, 1.0, 1.0, true, false)
	if fx.quality != "low":
		var c := _calm(fx)
		var sz: float = k * BOOK.size(fx)
		var hot := col.lerp(Color.WHITE, 0.25 if crystal else 0.32)
		BOOK.draw(fx, "lw_muzzle_pop", p + dir * 0.06 * k * u, dir, t, 0.72 * sz, lifetime, hot,
			(1.65 if organic else 2.2) * c, Vector3.ZERO, 0.95, 0.0, px * 0.55)
		if not fx.reduce_flashing:
			BOOK.draw(fx, "lw_muzzle_ring", p + dir * 0.14 * sz * u, dir, t, 0.85 * sz,
				0.15 if ballistic else 0.19, hot, (0.95 if ballistic else 1.25) * c, Vector3.ZERO, 0.55, 1.0, px * 0.35)
		BOOK.draw(fx, "lw_muzzle_heat", p + dir * 0.04 * sz * u, dir, t + 0.03, 0.52 * sz, 0.28, col,
			1.05 * c, Vector3.ZERO, 1.0, 0.0)
		if ballistic and not dry:
			var l_ember_sz := 0.80 * sz
			BOOK.draw(fx, "lw_muzzle_embers_macro", p, dir, t + 0.01, l_ember_sz, 0.20, col,
				1.3 * c, dir * 0.35 * sz * u, 0.88, 1.0, 2.5)
		# Issue 4533: from class 2, as on the shell guns. No gun that fires through here is heavy enough for class 3 today.
		if w >= 2 and not ballistic and not organic and not fx.reduce_flashing:
			W.spawn_w2_muzzle_petals(fx, p + dir * 0.04 * k * u, dir, t, col, sz * (0.68 if w >= 3 else 0.52), 0.20, w >= 3)
			fx.dst(p + dir * 0.32 * k * u, t + 0.02, 0.28, 0.50 * k, 1.35 * k, 1, 0.15 if w >= 3 else 0.10, dir)
	if lit and not ballistic:
		var bounce_dir: Vector3 = (mn + dir * 0.4).normalized() if mn.length_squared() > 0.01 else dir
		var lp: Vector3 = p + bounce_dir * 1.0 * k * u if mn.length_squared() > 0.01 else p + offset
		fx.light(lp, t, maxf(lifetime, 0.28), 4.0 if organic else 5.5, col, 1, 20.0)


# Wet pressure ring for a fitted Chorus mouth. No smoke, flame or sparks.
static func thorn(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float) -> void:
	var size: float = k * BOOK.size(fx)
	BOOK.draw(fx, "lw_muzzle_ring", p, dir, t, size, 0.23, col,
		1.2 * _calm(fx), Vector3.ZERO, 0.65, 1.0, 12.0)


# --------------------------------------------------------------------------------------------------- gauss

# Replaces the capacitor coils, muzzle flash, gas ring and lens of the gauss branch in fx_weapons._shot.
static func gauss(fx, from: Vector3, dir: Vector3, tf: float, wind: float, col: Color, ka: float, size: float,
		heavy: bool, mn: Vector3) -> void:
	var W = _w()
	var u: float = fx.unit
	var c := _calm(fx)
	var hot := col.lerp(Color.WHITE, 0.4)   # violet-white for Eclipse, the shot's own colour for any other rail
	var sz: float = ka * BOOK.size(fx)
	# capacitor coils light breech to muzzle in steps, in the shot's colour (today's timing)
	for s in 4:
		var at := from - dir * (1.6 - s * 0.5) * ka
		BOOK.draw(fx, "lw_muzzle_coil_gauss", at, dir, tf - wind + s * wind / 4.0,
			1.0 * sz, wind - s * wind / 4.0, col, 2.2 * c, Vector3.ZERO, 1.0, 1.0)
	fx.light(from, tf - wind, wind, 2.0, col, 2)
	if fx.quality != "low":
		# the capacitor dump: hoops close on the mouth and its glow swells into the fire beat (under the flash line)
		var dump := minf(0.16, wind)
		BOOK.draw(fx, "lw_muzzle_gather_lance", from + dir * 0.06 * ka, dir, tf - dump,
			1.3 * sz, dump + 0.02, hot, 3.0 * c, Vector3.ZERO, 1.0, 1.0, 10.0)
	# the rail's fire: a hot core, a forward glow lobe and the displaced-gas hoop opening down the shot (today's size)
	# booked like today's flash sprite (kind 0), with the baked piece's own centre, size and life (Codex on PR 2461)
	BOOK.draw_flash(fx, "lw_muzzle_flash_gauss", from + dir * 0.12 * ka, dir, tf, 2.1 * sz, 0.36,
		hot, 3.0, 0, W.MUZ_PX[3] * size)
	fx.dst(from + dir * 0.35 * ka, tf, 0.28, 0.85 * ka, 4.2 * ka, 0, 1.2)
	if fx.quality == "low":
		return
	if not fx.reduce_flashing:
		W.spawn_w2_muzzle_petals(fx, from + dir * 0.04 * ka * u, dir, tf, col, sz * (0.85 if heavy else 0.65), 0.22, heavy)
	# the ionised afterglow at the mouth, and the coils cooling along the rails (no flame, no smoke)
	BOOK.draw(fx, "lw_muzzle_heat", from + dir * 0.08 * ka * u, dir, tf + 0.04, 0.62 * sz, 0.32, col, 1.2 * c,
		Vector3.ZERO, 1.0, 0.0)
	for s in 2:
		BOOK.draw(fx, "lw_muzzle_heat", from - dir * (1.1 - s * 0.6) * ka, dir, tf + 0.02, 0.5 * sz, 0.4, col, 0.9 * c,
			Vector3.ZERO, 1.0, 0.0)


# The gauss fire light, positioned slightly outside the turning barrel (mn + dir * 0.4) to light the firing ship's hull.
static func gauss_light(fx, from: Vector3, mn: Vector3, tf: float, col: Color, ka: float, dir := Vector3.ZERO) -> void:
	var bounce: Vector3 = (mn + dir * 0.4).normalized() if dir.length_squared() > 0.01 else mn
	fx.light(from + bounce * 1.2 * ka, tf, 0.28, 7.8, col.lerp(Color.WHITE, 0.4), 0, 22.0)


# --------------------------------------------------------------------------------------------------- beams

# Only the centre of this tile is bright at the end of charge. The weapon shader
# blends out the floor on approach so the bore sets the size up close.
const GATHER_PX := 9.0


static func beam_charge(fx, from: Vector3, dir: Vector3, fire: float, charge: float, col: Color, k: float, look: String, beam := {}) -> void:
	if charge <= 0.0:
		return
	var needle := look == "needle"
	var sz: float = k * BOOK.size(fx) * (0.55 if needle else 1.0)
	var aperture := float(beam.get("aperture", INF))
	var size := minf(1.40 * sz, aperture)
	if needle:
		# The closing pin spans about a sixth of the tile. Fit the pin to the bore,
		# leaving room for the opening hoops even on the smallest ceramic mounts.
		size = clampf(minf(1.40 * sz, 6.0 * aperture), 0.55, 0.90)
	BOOK.draw(fx, "lw_muzzle_gather_lance", from, dir, fire - charge, size, charge,
		col, (2.5 if needle else 3.0) * _calm(fx), Vector3.ZERO, 1.0, 1.0, 14.0 if needle else GATHER_PX, null, -1.0, beam)


# Replaces the emitter flash burst of the lance, ion, pulsar, needle, nlance and doom beams in fx_weapons._shot.
static func beam_fire(fx, from: Vector3, dir: Vector3, tf: float, dur: float, col: Color, ka: float, lk: String, w := 2, beam := {}) -> void:
	var W = _w()
	var u: float = fx.unit
	var hot := col.lerp(Color.WHITE, 0.32)
	var c := _calm(fx)
	var needle := lk == "needle"
	var sz: float = ka * BOOK.size(fx) * (0.62 if needle else 1.0)
	# the emitter pop: a tight white-hot shell that snaps out and thins (it also carries the recoil a ring used to)
	BOOK.draw(fx, "lw_muzzle_pop", from + dir * 0.06 * ka * u, dir, tf, 1.25 * sz, 0.18 if needle else 0.22, hot,
		(2.2 if needle else 3.0) * c, Vector3.ZERO, 1.0, 0.0, 11.0 if needle else 16.0, null, -1.0, beam)
	if fx.quality == "low":
		return
	if not needle and not fx.reduce_flashing:
		# Issue 3130: 3D muzzle flare petals and shock collar on heavy beams, plus hot-barrel heat shimmer on lances
		W.spawn_w2_muzzle_petals(fx, from + dir * 0.04 * ka * u, dir, tf, col, sz * (0.85 if w >= 3 or lk in ["lance", "nlance", "doom"] else 0.65), minf(dur, 0.30), true, beam)
		if lk in ["lance", "nlance", "doom"] and dur > 0.02:
			fx.dst(from + dir * 0.35 * ka * u, tf + 0.02, minf(dur - 0.02, 0.65), 0.55 * ka, 1.55 * ka, 1, 0.16, dir, beam)
	# the emitter core: a flickering white-hearted glow held for the whole beam, so the beam starts on the ship. The baked
	# core plays its 16 cells at one brightness; a few overlap back to back to cover a long beam.
	var n := maxi(1, ceili(dur / 0.18))
	for j in n:
		var at := tf + dur * float(j) / float(n)
		var overlap := minf(0.08, float(beam.get("miss_tail", INF))) if j == n - 1 else 0.08
		BOOK.draw(fx, "lw_muzzle_core_lance", from + dir * 0.05 * ka * u, dir, at, 0.78 * sz, dur / float(n) + overlap, hot,
			(1.8 if needle else 2.4) * c, Vector3.ZERO, 1.0, 0.0, 6.0 if needle else 9.0, null, -1.0, beam)
	# the emitter cools when the beam cuts off
	var heat_life := 0.04 + float(beam.get("miss_tail", 0.32))
	BOOK.draw(fx, "lw_muzzle_heat", from + dir * 0.05 * ka * u, dir, tf + dur - 0.04, 0.72 * sz, heat_life, col, 1.4 * c,
		Vector3.ZERO, 1.0, 0.0, 0.0, null, -1.0, beam)


# Replaces the doom charging corona in fx_weapons._shot: the baked charge at the doom's size, today's light, and a
# flickering core that builds over the last half of the charge.
static func doom_charge(fx, from: Vector3, dir: Vector3, mn: Vector3, tf: float, charge: float, col: Color, ka: float, w := 2, beam := {}) -> void:
	var sz: float = ka * BOOK.size(fx)
	var size := minf(1.90 * sz, float(beam.get("aperture", INF)))
	BOOK.draw(fx, "lw_muzzle_gather_lance", from, dir, tf - charge, size, charge,
		col.lerp(Color.WHITE, 0.2), 3.2 * _calm(fx), Vector3.ZERO, 1.0, 1.0, GATHER_PX, null, -1.0, beam)
	_w().beam_light(fx, beam, from, dir, mn, ka, tf - charge, charge, 6.0, col)
	if fx.quality == "low":
		return
	BOOK.draw(fx, "lw_muzzle_core_lance", from, dir, tf - charge * 0.55, 0.48 * size, charge * 0.55, col, 2.5 * _calm(fx),
		Vector3.ZERO, 1.0, 0.0, 0.0, null, -1.0, beam)


# --------------------------------------------------------------------------------------------------- ordnance

# Replaces the hatch of fx_weapons._launch (the new launch, not the old comparison arm).
static func hatch(fx, lk: String, from: Vector3, mn: Vector3, ed: Vector3, tl: float, k: float, faction: String, src) -> void:
	var W = _w()
	var cold := Color(0.85, 0.9, 1.0)
	var sz: float = k * BOOK.size(fx)
	var fac_spill: Color = W._torp_hatch_fx(fx, from, mn, ed, tl, k, faction, src) if lk == "torp" else Color.TRANSPARENT
	if fac_spill.a > 0.0:
		cold = fac_spill
	else:
		# today's faint hatch flash at the mount
		W._burst(fx, from, mn, tl, 0.6 * k, "flash", 0.08, cold, 1.4, 6.0)
		# Stage 2 (Issue 3563): skip legacy lw_muzzle_puff_torp alias (byte-identical to wpn_trail_exhaust_plume);
		# canonical trail_exhaust owns ignition and spaced flight wake without hatch alias duplication.
		fx.record_spawn(src, from, true)
	if fx.quality == "low":
		return
	# The hatch runs once per rack. Its spill ends as the round clears the tube.
	fx.light(from, tl, W.LAUNCH_EJECT[lk], W.ORDNANCE_LIGHT.hatch, cold, 1, 14.0)
	BOOK.draw(fx, "lw_muzzle_heat", from + mn * 0.15 * k * fx.unit, mn, tl, 0.8 * sz, 0.32, cold, 1.3 * _calm(fx),
		Vector3.ZERO, 1.0, 0.0)


# Replaces fx_weapons._ignite's flash and backblast (the drive and wake switches stay in _ignite).
static func ignite(fx, p: Dictionary, fac_engine: Color) -> void:
	var W = _w()
	var d: Vector3 = p["ed"]
	var k: float = p["k"]
	var u: float = fx.unit
	var lk := String(p["lk"])
	var faction := String(p.get("faction", ""))
	var dry := _dry(faction)
	var t0 := float(p["t0"])
	var nozzle: Vector3 = (p["a"] as Vector3) - d * 1.2 * k * u * (0.55 if lk == "rockets" else 1.0)
	var hot := fac_engine.lerp(Color.WHITE, 0.4)
	if fx.quality != "low" and p.has("lead_round"):
		fx.light(nozzle, t0, 0.35, W.ORDNANCE_LIGHT.ignite * W.ORDNANCE_RUNGS[lk], fac_engine, 1, 22.0)
	if lk == "star" and BOOK.has("lw_muzzle_release_star"):
		var extent: float = BOOK.size(fx, {}, float(p["force"]))
		BOOK.draw_flash(fx, "lw_muzzle_release_star", nozzle, d, t0, extent, 0.16, hot, 2.4, 13)
		return
	# today's short flash at the nozzle
	W._burst(fx, nozzle, -d, t0, 1.1 * k, "flash", 0.10, fac_engine, 2.4, 8.0)
	var handled_torp: bool = lk == "torp" and W._torp_ignite_fx(fx, nozzle, d, t0, k, faction)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	# sized by the launcher (the round's k over its drawn share), with pixel floors, so the kick reads at both cameras
	var kk: float = k / float(W.ROUND_SIZE.get(lk, 1.0))
	var sz: float = kk * BOOK.size(fx, {}, float(p.get("force", -1.0)))
	# a white-hearted pop on the nozzle itself (under the flash line: no booking)
	BOOK.draw(fx, "lw_muzzle_pop", nozzle, -d, t0, 0.8 * sz, 0.11 if lk == "rockets" else 0.16, hot, 3.0 * c,
		Vector3.ZERO, 1.0, 0.0, 12.0)
	if dry or handled_torp:
		# no combustion flame on dry factions or non-combustion destroyer torpedoes: an aperture hoop opens across the nozzle
		BOOK.draw(fx, "lw_muzzle_ring", nozzle, -d, t0, 1.3 * sz, 0.16, hot, 3.0 * c,
			-d * 0.5 * u, 1.0, 1.0, 14.0)
	else:
		# One canonical Stage 2 exhaust ignition plume (replaces duplicate lw_muzzle_backblast_torp / lw_muzzle_kick_* aliases).
		if lk in ["torp", "rockets"]:
			load("res://fx/fx_combat_vfx.gd").trail_exhaust(fx, nozzle, -d, t0 + 0.01, k, fac_engine, lk, true)
		if not fx.reduce_flashing:
			BOOK.draw(fx, "lw_muzzle_ring", nozzle - d * 0.2 * kk * u, -d, t0, 1.2 * sz, 0.2, hot,
				1.4 * c, -d * 2.5 * kk * u, 0.8, 1.0, 14.0)
