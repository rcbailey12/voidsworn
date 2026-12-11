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
const NO_FLAME := ["ithar", "deathless", "chorus"]   # no flame and no smoke on these (the look rules)

static var _weap = null


static func _w():
	if _weap == null:
		_weap = load("res://fx/fx_weapons.gd")
	return _weap


static func clear_static() -> void:
	_weap = null


static func _dry(faction: String) -> bool:
	return faction in NO_FLAME


static func _calm(fx) -> float:
	return 0.5 if fx.reduce_flashing else 1.0


# A directional piece is drawn with its tile centre pushed size * 0.42 down its axis (fx_weapons._weapon_gas); the
# hoops, coils and charge are baked round the tile centre, so they are pulled back by the same amount.
static func _centred(p: Vector3, axis: Vector3, size: float) -> Vector3:
	return p - axis * size * 0.42


# --------------------------------------------------------------------------------------------------- shell guns

# Replaces fx_weapons._muzzle_blast (macro, and junk and scatter through _muzzle's heavy branch).
static func blast(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float, px: float, w: int, src) -> void:
	var W = _w()
	var faction: String = W._spark_faction(src)
	var dry := _dry(faction)
	var hot := col.lerp(Color.WHITE, 0.22)
	var u: float = fx.unit
	# 1. today's booked core at the mouth (the one flash this shot spends)
	W._burst(fx, p + dir * 0.5 * k, dir, t, 1.8 * k, "flash", 0.20, hot, 5.5, px)
	# 2. today's baked gas jet, kept lower for Sunward (smoke kept low) and dropped where faction rules forbid gas
	if not dry:
		var op := 0.4 if faction == "voidsworn" else 0.7
		BOOK.draw(fx, "muzzle", p + dir * 0.5 * k, dir, t + 0.02, 1.5 * k * W.WEAPON_GAS_SCALE, 0.26, col, 1.5,
			dir * 5.0 * k, op, 1.0, 0.0, src)
		load("res://fx/fx_combat_vfx.gd").heavy_muzzle(fx, p, dir, t, col, k, w, src)
	else:
		fx.record_spawn(src, p, true)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	var sz: float = k * BOOK.size(fx)
	if not dry:
		# 3. the flame tongue down the barrel line, and 4. a shorter, hotter tongue inside it (white root, orange tip)
		BOOK.draw(fx, "lw_muzzle_tongue_macro", p, dir, t, 2.6 * sz, 0.16, col.lerp(Color.WHITE, 0.45), 3.4 * c,
			dir * 7.0 * sz * u, 0.9, 1.0, px * 0.9)
		BOOK.draw(fx, "lw_muzzle_tongue_macro", p, dir, t, 1.3 * sz, 0.10, col.lerp(Color.WHITE, 0.75), 3.0 * c,
			dir * 5.0 * sz * u, 1.0, 1.0, px * 0.5)
	# 5. a soft pressure hoop across the bore, just past the mouth
	# (run 2 PC clips: at 2.4 the hoop read as a big ring beside the barrel; sheets_run2/LW2_lw_macro_muzzle__c26)
	BOOK.draw(fx, "lw_muzzle_ring", _centred(p + dir * 0.6 * sz * u, dir, 1.3 * sz), dir, t, 1.3 * sz, 0.18,
		col.lerp(Color.WHITE, 0.6), 1.2 * c, Vector3.ZERO, 0.5, 1.0, px * 0.4)
	# 6. the barrel mouth glows and cools (heat, not flame: no light, no flash)
	if dry:
		BOOK.draw(fx, "lw_muzzle_heat", p, dir, t + 0.03, 0.8 * sz, 0.45, col, 1.1 * c, Vector3.ZERO, 1.0, 0.0)
		return
	BOOK.draw(fx, "lw_muzzle_heat", p + dir * 0.1 * sz * u, dir, t + 0.04, 0.7 * sz, 0.55, col, 1.5 * c, Vector3.ZERO,
		1.0, 0.0, 4.0)
	# 7. slow curved embers drift off the mouth and cool (no straight spark streaks)
	BOOK.draw(fx, "lw_muzzle_embers_macro", p, dir, t + 0.02, 2.2 * sz, 0.9, col, 2.2 * c, dir * 1.5 * sz * u, 1.0, 1.0,
		3.0)


# Wet pressure ring for a fitted Chorus mouth. No smoke, flame or sparks.
static func thorn(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float) -> void:
	var size: float = k * BOOK.size(fx)
	BOOK.draw(fx, "lw_muzzle_ring", _centred(p, dir, size), dir, t, size, 0.23, col,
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
		BOOK.draw(fx, "lw_muzzle_coil_gauss", _centred(at, dir, 1.0 * sz), dir, tf - wind + s * wind / 4.0,
			1.0 * sz, wind - s * wind / 4.0, col, 2.2, Vector3.ZERO, 1.0, 1.0)
	fx.light(from, tf - wind, wind, 2.0, col, 2)
	if fx.quality != "low":
		# the capacitor dump: hoops close on the mouth and its glow swells into the fire beat (under the flash line)
		var dump := minf(0.16, wind)
		BOOK.draw(fx, "lw_muzzle_gather_lance", _centred(from + dir * 0.2 * ka, dir, 1.6 * sz), dir, tf - dump,
			1.6 * sz, dump + 0.02, hot, 3.0 * c, Vector3.ZERO, 1.0, 1.0, 10.0)
	# the rail's fire: a hot core, a forward glow lobe and the displaced-gas hoop opening down the shot (today's size)
	# booked like today's flash sprite (kind 0), with the baked piece's own centre, size and life (Codex on PR 2461)
	BOOK.draw_flash(fx, "lw_muzzle_flash_gauss", _centred(from + dir * 0.4 * ka, dir, 2.8 * sz), dir, tf, 2.8 * sz, 0.4,
		hot, 3.0, 0, W.MUZ_PX[3] * size)
	fx.dst(from + dir, tf, 0.3, 1.0 * ka, 6.0 * ka, 0, 1.2)
	if fx.quality == "low":
		return
	# the ionised afterglow at the mouth, and the coils cooling along the rails (no flame, no smoke)
	BOOK.draw(fx, "lw_muzzle_heat", from + dir * 0.3 * ka * u, dir, tf + 0.04, 0.7 * sz, 0.35, col, 1.2 * c,
		Vector3.ZERO, 1.0, 0.0)
	for s in 2:
		BOOK.draw(fx, "lw_muzzle_heat", from - dir * (1.1 - s * 0.6) * ka, dir, tf + 0.02, 0.5 * sz, 0.4, col, 0.9 * c,
			Vector3.ZERO, 1.0, 0.0)


# The gauss fire light, in the shot's own white (Eclipse violet-white) rather than the fixed cyan.
static func gauss_light(fx, from: Vector3, mn: Vector3, tf: float, col: Color, ka: float) -> void:
	fx.light(from + mn * 1.2 * ka, tf, 0.18, 7.8, col.lerp(Color.WHITE, 0.4), 0)


# --------------------------------------------------------------------------------------------------- beams

# Replaces fx_weapons._beam_charge: the baked charge (hoops closing on the focus, motes spiralling in, the focus glow
# swelling), one piece for every beam look; the needle draws it smaller and dimmer.
static func beam_charge(fx, from: Vector3, dir: Vector3, fire: float, charge: float, col: Color, k: float, look: String) -> void:
	if charge <= 0.0:
		return
	var needle := look == "needle"
	var sz: float = k * BOOK.size(fx) * (0.55 if needle else 1.0)
	var size := 3.8 * sz
	BOOK.draw(fx, "lw_muzzle_gather_lance", _centred(from + dir * 0.22 * k, dir, size), dir, fire - charge, size, charge,
		col, (2.0 if needle else 3.0) * _calm(fx), Vector3.ZERO, 1.0, 1.0, 15.0 if needle else 26.0)


# Replaces the emitter flash burst of the lance, ion, pulsar and doom beams in fx_weapons._shot.
static func beam_fire(fx, from: Vector3, dir: Vector3, tf: float, dur: float, col: Color, ka: float, lk: String, w := 2) -> void:
	var u: float = fx.unit
	var hot := col.lerp(Color.WHITE, 0.35)
	var c := _calm(fx)
	var sz: float = ka * BOOK.size(fx)
	# the emitter pop: a tight white-hot shell that snaps out and thins (it also carries the recoil a ring used to)
	BOOK.draw(fx, "lw_muzzle_pop", from + dir * 0.2 * ka * u, dir, tf, 1.8 * sz, 0.22, hot, 3.0 * c, Vector3.ZERO, 1.0,
		0.0, 16.0)
	if fx.quality == "low":
		return
	# the emitter core: a flickering white-hearted glow held for the whole beam, so the beam starts on the ship. The baked
	# core plays its 16 cells at one brightness; a few overlap back to back to cover a long beam.
	var n := maxi(1, ceili(dur / 0.18))
	for j in n:
		var at := tf + dur * float(j) / float(n)
		BOOK.draw(fx, "lw_muzzle_core_lance", from + dir * 0.18 * ka * u, dir, at, 1.0 * sz, dur / float(n) + 0.08, hot,
			2.4 * c, Vector3.ZERO, 1.0, 0.0, 9.0)
	# the emitter cools when the beam cuts off
	BOOK.draw(fx, "lw_muzzle_heat", from + dir * 0.15 * ka * u, dir, tf + dur - 0.04, 0.9 * sz, 0.4, col, 1.4 * c,
		Vector3.ZERO, 1.0, 0.0)


# Replaces the doom charging corona in fx_weapons._shot: the baked charge at the doom's size, today's light, and a
# flickering core that builds over the last half of the charge.
static func doom_charge(fx, from: Vector3, dir: Vector3, mn: Vector3, tf: float, charge: float, col: Color, ka: float, w := 2) -> void:
	var sz: float = ka * BOOK.size(fx)
	BOOK.draw(fx, "lw_muzzle_gather_lance", _centred(from, dir, 4.6 * sz), dir, tf - charge, 4.6 * sz, charge,
		col.lerp(Color.WHITE, 0.2), 3.2, Vector3.ZERO, 1.0, 1.0, 30.0)
	fx.light(from + dir + mn * ka, tf - charge, charge, 6.0, col, 2)
	if fx.quality == "low":
		return
	BOOK.draw(fx, "lw_muzzle_core_lance", from, dir, tf - charge * 0.55, 1.4 * sz, charge * 0.55, col, 2.5 * _calm(fx),
		Vector3.ZERO, 1.0, 0.0, 26.0)


# --------------------------------------------------------------------------------------------------- ordnance

# Replaces the hatch of fx_weapons._launch (the new launch, not the old comparison arm).
static func hatch(fx, lk: String, from: Vector3, mn: Vector3, ed: Vector3, tl: float, k: float, faction: String, src) -> void:
	var W = _w()
	var cold := Color(0.85, 0.9, 1.0)
	var sz: float = k * BOOK.size(fx)
	# today's faint hatch flash at the mount
	W._burst(fx, from, mn, tl, 0.6 * k, "flash", 0.08, cold, 1.4, 6.0)
	if _dry(faction):
		fx.record_spawn(src, from, true)
	else:
		# the cold gas puff (no sparks), kept low for Sunward
		var op := 0.32 if faction == "voidsworn" else 0.45
		BOOK.draw(fx, "lw_muzzle_puff_torp", from + mn * 0.3 * k, mn, tl, 1.4 * sz, 0.5, Color(0.55, 0.56, 0.58), 0.5,
			ed * 2.0 * k, op, 1.0, 0.0, src)
	if fx.quality == "low":
		return
	# the hatch light spill on the hull round the tube mouth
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
	if lk == "star" and BOOK.has("lw_muzzle_release_star"):
		var extent: float = BOOK.size(fx, {}, float(p["force"]))
		BOOK.draw_flash(fx, "lw_muzzle_release_star", nozzle - d * extent * 0.42, d, t0, extent, 0.16, hot, 2.4, 13)
		return
	# today's short flash at the nozzle
	W._burst(fx, nozzle, -d, t0, 1.1 * k, "flash", 0.10, fac_engine, 2.4, 8.0)
	# backblast gas: low for Sunward, sooty for Ashfall, none on the dry factions
	if not dry:
		var gas := Color(0.3, 0.28, 0.27) if faction == "corsair" else Color(0.4, 0.4, 0.42)
		var op := 0.35 if faction == "corsair" else 0.2
		BOOK.draw(fx, "lw_muzzle_backblast_torp", nozzle - d * 0.4 * k, -d, t0 + 0.02, 1.4 * k, 0.45, gas, 0.5,
			-d * 3.0 * k, op, 1.0)
		if lk in ["torp", "rockets"]:
			load("res://fx/fx_combat_vfx.gd").trail_exhaust(fx, nozzle, -d, t0 + 0.01, k, fac_engine, lk, true)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	# sized by the launcher (the round's k over its drawn share), with pixel floors, so the kick reads at both cameras
	var kk: float = k / float(W.ROUND_SIZE.get(lk, 1.0))
	var sz: float = kk * BOOK.size(fx, {}, float(p.get("force", -1.0)))
	# a white-hearted pop on the nozzle itself (under the flash line: no booking)
	BOOK.draw(fx, "lw_muzzle_pop", nozzle, -d, t0, 0.8 * sz, 0.11 if lk == "rockets" else 0.16, hot, 3.0 * c,
		Vector3.ZERO, 1.0, 0.0, 12.0)
	if dry:
		# no flame on the dry factions: an aperture hoop opens across the nozzle instead
		BOOK.draw(fx, "lw_muzzle_ring", _centred(nozzle, -d, 1.3 * sz), -d, t0, 1.3 * sz, 0.16, hot, 3.0 * c,
			-d * 0.5 * u, 1.0, 1.0, 14.0)
	else:
		# the ignition kick: a hot tongue out of the nozzle, and a small hoop pushed back by the blast
		var kick := "lw_muzzle_kick_rockets" if lk == "rockets" else "lw_muzzle_kick_torp"
		BOOK.draw(fx, kick, nozzle, -d, t0, 1.7 * sz, 0.16, hot, 3.4 * c, -d * 7.0 * kk * u, 1.0, 1.0, 16.0)
		BOOK.draw(fx, "lw_muzzle_ring", _centred(nozzle - d * 0.2 * kk * u, -d, 1.2 * sz), -d, t0, 1.2 * sz, 0.2, hot,
			1.4 * c, -d * 2.5 * kk * u, 0.8, 1.0, 14.0)
