# Issue 2436, the muzzle layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "muzzle" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
#
# The first light of every shot, judged up close (camera 26) at the firing gun:
#  - Shell (macro, and the junk and scatter guns that share the heavy blast): today's booked core and baked gas jet, plus
#    a stretched flame tongue down the barrel line, two short muzzle-brake petals to the sides, a thin pressure ring
#    across the bore and a barrel mouth that glows and cools. The four straight metal sparks are gone; a few slow
#    embers drift off the mouth instead (Ryan, Nov 29: no random straight-line sparks).
#  - Gauss (Eclipse rail): the capacitor coils step breech to muzzle in the shot's own colour (today's flash was a fixed
#    cyan-white), a capacitor dump glow peaks on the fire beat, then a violet-white flash, a forward aperture, two
#    shock rings (a wide slow one and a tight fast one) and a short ionised afterglow. No flame, no smoke.
#  - Beams (lance, ion, pulsar, doom, and the needle and null lance charge): today's converging charge rings and gather
#    glow, plus motes drawn in to the focus. On the fire beat a tight white-hot emitter flash, a stationary recoil ring
#    and a flickering emitter core that holds for the whole beam, so the beam is rooted on the ship; it cools when the
#    beam ends.
#  - Ordnance (torpedo, rockets, star torpedo): the hatch puffs cold gas without the straight sparks and gets a soft
#    light spill; ignition kicks a hot directional tongue out of the nozzle with a small ring, and the backblast gas
#    follows the faction (low for Sunward, sooty for Ashfall, none for Glasswrights, Eclipse and Chorus).
# Nothing here books an extra flash: the only bright cores are the ones today already has. Quality "low" drops every
# extra; Reduce Flashing halves the extras' light.
extends RefCounted

const SPR_FLASH := 0
const SPR_ENGINE_CORE := 4
const SPR_BEAM_CHARGE := 12
const SPR_SOFT := 18
const SPR_EMBER := 19
const SPR_HEAT := 21
const SPR_COIL := 22
const SPR_SHEATH_SHELL := 33    # a cone that opens down its velocity (cartridge gas)
const SPR_SHEATH_ENERGY := 34   # an expanding aperture ring, no gas
const SPR_MOTE := 38            # a small faction-coloured fleck with a white heart
const RING_SHOCK := 3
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


static func _side(dir: Vector3) -> Vector3:
	var s := dir.cross(Vector3.UP)
	if s.length() < 0.1:
		s = dir.cross(Vector3.RIGHT)
	return s.normalized()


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
		W._weapon_gas(fx, p + dir * 0.5 * k, dir, t + 0.02, 1.5 * k * W.WEAPON_GAS_SCALE, "muzzle", 0.26, col, 1.5,
			dir * 5.0 * k, op, 1.0, 0.0, src)
	else:
		fx.record_spawn(src, p, true)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	var big := 1.15 if w >= 3 else 1.0
	# 3. the flame tongue: one cone rooted at the mouth, opening down the barrel line, white at the root
	var tongue := 1.5 * k * big
	if not dry:
		fx.spr(p + dir * tongue * 1.45 * u, t, 0.15, col.lerp(Color.WHITE, 0.45), 3.4 * c, tongue, tongue * 1.25,
			SPR_SHEATH_SHELL, dir * 7.0 * k * u, 4.0, 0.0, 0.0, px * 0.9)
		# 4. a second, shorter and hotter tongue inside the first, so the root of the blast is white and the tip orange
		# (r1 tried two muzzle-brake petals to the sides: at camera 26 they read as two straight sticks, so they are gone)
		fx.spr(p + dir * tongue * 0.8 * u, t, 0.10, col.lerp(Color.WHITE, 0.75), 3.0 * c, tongue * 0.55, tongue * 0.7,
			SPR_SHEATH_SHELL, dir * 5.0 * k * u, 4.0, 0.0, 0.0, px * 0.5)
	# 5. a thin pressure ring across the bore, just past the mouth
	fx.ring(p + dir * 0.7 * k, dir, t, 0.22, col.lerp(Color.WHITE, 0.6), 1.6 * c, 0.3 * k, 2.6 * k * big, RING_SHOCK,
		1.5 * k, 3.0, px)
	# 6. the barrel mouth glows and cools (heat, not flame: no light, no flash)
	if dry:
		fx.spr(p, t + 0.03, 0.45, col, 1.1 * c, 0.5 * k, 0.4 * k, SPR_SOFT)
	else:
		fx.spr(p + dir * 0.1 * k * u, t + 0.04, 0.55, col, 1.5 * c, 0.42 * k, 0.42 * k, SPR_HEAT, Vector3.ZERO, 0.0, 0.0, 0.0, 4.0)
		# 7. a few slow embers drift off the mouth and cool (no straight spark streaks)
		for j in 5:
			var v: Vector3 = fx.rcone(dir, 0.55) * (5.0 + fx.rng.randf() * 6.0) * k * u
			fx.spr(p + dir * 0.4 * k * u, t + 0.02 + fx.rng.randf() * 0.05, 0.55 + fx.rng.randf() * 0.45, col, 2.2 * c,
				0.11 * k, 0.05 * k, SPR_EMBER, v, 2.6, 0.0, 0.0, 3.0)


# --------------------------------------------------------------------------------------------------- gauss

# Replaces the capacitor coils, muzzle flash, gas ring and lens of the gauss branch in fx_weapons._shot.
static func gauss(fx, from: Vector3, dir: Vector3, tf: float, wind: float, col: Color, ka: float, size: float,
		heavy: bool, mn: Vector3) -> void:
	var W = _w()
	var u: float = fx.unit
	var c := _calm(fx)
	var hot := col.lerp(Color.WHITE, 0.4)   # violet-white for Eclipse, the shot's own colour for any other rail
	# capacitor coils light breech to muzzle in steps, in the shot's colour (today's)
	for s in 4:
		fx.spr(from - dir * (1.6 - s * 0.5) * ka, tf - wind + s * wind / 4.0, wind - s * wind / 4.0, col, 2.2, 0.5 * ka, 0.9 * ka, SPR_COIL)
	fx.light(from, tf - wind, wind, 2.0, col, 2)
	if fx.quality != "low":
		# the capacitor dump: a glow at the mouth that swells into the fire beat (under the flash line, free)
		var dump := minf(0.16, wind)
		fx.spr(from + dir * 0.2 * ka, tf - dump, dump + 0.02, hot, 3.6 * c, 0.4 * ka, 1.5 * ka, SPR_BEAM_CHARGE,
			Vector3.ZERO, 0.0, 0.0, 0.0, 10.0)
	# the hard muzzle flash (today's size and budget), now violet-white instead of a fixed cyan
	fx.spr(from, tf, 0.07, hot, 12.0, 1.2 * ka, 2.2 * ka, SPR_FLASH, Vector3.ZERO, 0.0, 0.0, 0.0, W.MUZ_PX[3] * size)
	# displaced-gas ring (today's; r1's second, fast inner ring read as a hard flying donut and is gone)
	fx.ring(from + dir * 0.5 * ka, dir, tf, 0.4, hot, 1.8, 0.5 * ka, 4.0 * ka, RING_SHOCK, 0.0, 0.0, 44.0 if heavy else 34.0)
	fx.dst(from + dir, tf, 0.3, 1.0 * ka, 6.0 * ka, 0, 1.2)
	if fx.quality == "low":
		return
	# the forward aperture: a crisp energy ring that opens down the bore
	fx.spr(from + dir * 0.6 * ka * u, tf, 0.12, hot, 3.0 * c, 1.0 * ka, 1.4 * ka, SPR_SHEATH_ENERGY,
		dir * 10.0 * ka * u, 6.0, 0.0, 0.0, 16.0)
	# the ionised afterglow at the mouth, and the coils cooling along the rails (no flame, no smoke)
	fx.spr(from + dir * 0.3 * ka * u, tf + 0.04, 0.35, col, 1.2 * c, 0.5 * ka, 0.7 * ka, SPR_SOFT)
	for s in 2:
		fx.spr(from - dir * (1.1 - s * 0.6) * ka, tf + 0.02, 0.4, col, 0.9 * c, 0.45 * ka, 0.35 * ka, SPR_SOFT)


# The gauss fire light, in the shot's own white (Eclipse violet-white) rather than the fixed cyan.
static func gauss_light(fx, from: Vector3, mn: Vector3, tf: float, col: Color, ka: float) -> void:
	fx.light(from + mn * 1.2 * ka, tf, 0.18, 7.8, col.lerp(Color.WHITE, 0.4), 0)


# --------------------------------------------------------------------------------------------------- beams

# Replaces fx_weapons._beam_charge: today's converging rings and gather glow, plus motes drawn in to the focus.
static func beam_charge(fx, from: Vector3, dir: Vector3, fire: float, charge: float, col: Color, k: float, look: String) -> void:
	if charge <= 0.0:
		return
	var focus := from + dir * 0.22 * k
	var needle := look == "needle"
	var ring_count := 1 if needle or look == "ion" else (3 if look == "nlance" else 2)
	var ring_kind: int = _w().SH.RING_HARMONIC if look in ["pulsar", "needle"] else RING_SHOCK
	for j in ring_count:
		var life := charge * (1.0 - float(j) * 0.19)
		var col_k := 0.84 + float(j) * 0.14
		fx.ring(focus + dir * float(j) * 0.42 * k, dir, fire - life, life, col, col_k,
			(1.75 if needle else 3.6) * k, 0.45 * k, ring_kind, -1.0 * k, 0.0, 0.0)
	var gather := charge * (0.9 if needle else 0.72)
	fx.spr(focus, fire - gather, gather, col, 3.2 if needle else 5.4, 0.45 * k,
		(1.4 if needle else 2.7) * k, SPR_BEAM_CHARGE, Vector3.ZERO, 0.0, 0.0, 0.0, 15.0 if needle else 26.0)
	if fx.quality == "low":
		return
	# motes drawn in from round the emitter, each arriving at the focus on the fire beat
	var u: float = fx.unit
	var c := _calm(fx)
	var n := 3 if needle else 6
	var s := _side(dir)
	var up := s.cross(dir).normalized()
	for j in n:
		var a: float = TAU * (float(j) + fx.rng.randf() * 0.6) / float(n)
		var r: float = (1.6 if needle else 2.8) * k * (0.8 + fx.rng.randf() * 0.4)
		var off: Vector3 = (s * cos(a) + up * sin(a)) * r - dir * 0.6 * k
		var life: float = charge * (0.55 + fx.rng.randf() * 0.35)
		fx.spr(focus + off * u, fire - life, life, col.lerp(Color.WHITE, 0.35), 2.6 * c, 0.16 * k, 0.07 * k, SPR_MOTE,
			-off * u / life, 0.0, 0.0, 0.0, 3.5)


# Replaces the emitter flash burst of the lance, ion, pulsar and doom beams in fx_weapons._shot.
static func beam_fire(fx, from: Vector3, dir: Vector3, tf: float, dur: float, col: Color, ka: float, lk: String) -> void:
	var W = _w()
	var u: float = fx.unit
	var hot := col.lerp(Color.WHITE, 0.35)
	var c := _calm(fx)
	# the emitter pop. Today's baked flash card (a 4.5 burst) read as a grey-white cloud round the emitter at camera 26;
	# here a tight bright pop and an aperture ring that opens down the beam, both under the flash line as today's was
	fx.spr(from + dir * 0.2 * ka * u, tf, 0.18, hot, 3.4 * c, 1.0 * ka, 2.0 * ka, SPR_SOFT, Vector3.ZERO, 0.0, 0.0, 0.0, 16.0)
	if fx.quality == "low":
		return
	fx.spr(from + dir * 0.5 * ka * u, tf, 0.16, hot, 3.2 * c, 1.0 * ka, 1.6 * ka, SPR_SHEATH_ENERGY,
		dir * 6.0 * ka * u, 6.0, 0.0, 0.0, 18.0)
	# the emitter core: a flickering white-hearted glow that holds for the whole beam, so the beam starts on the ship
	fx.spr(from + dir * 0.18 * ka * u, tf, dur, hot, 2.4 * c, 1.15 * ka, 1.15 * ka, SPR_ENGINE_CORE,
		Vector3.ZERO, 0.0, 0.0, 0.0, 9.0)
	# a stationary recoil ring across the emitter (no travel: only the pulsar sends wavefronts down the beam)
	var rk: int = W.SH.RING_HARMONIC if lk == "pulsar" else RING_SHOCK
	fx.ring(from + dir * 0.35 * ka, dir, tf, 0.24, hot, 1.5 * c, 0.5 * ka, 3.0 * ka, rk, 0.0, 0.0, 26.0)
	# the emitter cools when the beam cuts off
	fx.spr(from + dir * 0.15 * ka * u, tf + dur - 0.04, 0.4, col, 1.4 * c, 0.9 * ka, 0.6 * ka, SPR_SOFT)


# Replaces the doom charging corona in fx_weapons._shot: today's corona, light and ring, plus the drawn-in motes.
static func doom_charge(fx, from: Vector3, dir: Vector3, mn: Vector3, tf: float, charge: float, col: Color, ka: float) -> void:
	fx.spr(from, tf - charge, charge, col.lerp(Color.WHITE, 0.2), 9.0, 0.6 * ka, 5.0 * ka, SPR_BEAM_CHARGE, Vector3.ZERO, 0.0, 0.0, 0.0, 30.0)
	fx.light(from + dir + mn * ka, tf - charge, charge, 6.0, col, 2)
	fx.ring(from, dir, tf - charge, charge, col, 1.8, 0.5 * ka, 1.8 * ka, RING_SHOCK, 0.0, 0.0, 32.0)
	fx.spr(from, tf - charge * 0.55, charge * 0.55, col, 2.5, 0.6 * ka, 1.6 * ka, SPR_BEAM_CHARGE, Vector3.ZERO, 0.0, 0.0, 0.0, 26.0)
	if fx.quality == "low":
		return
	var u: float = fx.unit
	var c := _calm(fx)
	var s := _side(dir)
	var up := s.cross(dir).normalized()
	for j in 6:
		var a: float = TAU * (float(j) + fx.rng.randf() * 0.6) / 6.0
		var off: Vector3 = (s * cos(a) + up * sin(a)) * 3.2 * ka - dir * 0.5 * ka
		var life: float = charge * (0.6 + fx.rng.randf() * 0.3)
		fx.spr(from + off * u, tf - life, life, col.lerp(Color.WHITE, 0.4), 2.6 * c, 0.18 * ka, 0.07 * ka, SPR_MOTE,
			-off * u / life, 0.0, 0.0, 0.0, 3.5)


# --------------------------------------------------------------------------------------------------- ordnance

# Replaces the hatch of fx_weapons._launch (the new launch, not the old comparison arm).
static func hatch(fx, lk: String, from: Vector3, mn: Vector3, ed: Vector3, tl: float, k: float, faction: String, src) -> void:
	var W = _w()
	var cold := Color(0.85, 0.9, 1.0)
	# today's faint hatch flash at the mount
	W._burst(fx, from, mn, tl, 0.6 * k, "flash", 0.08, cold, 1.4, 6.0)
	if _dry(faction):
		fx.record_spawn(src, from, true)
	else:
		# the cold gas puff, without the straight metal sparks, kept low for Sunward
		var op := 0.32 if faction == "voidsworn" else 0.45
		W._vent(fx, from + mn * 0.3 * k, mn, tl, 2.0 * k, 0.5, Color(0.55, 0.56, 0.58), 0.5, ed * 2.0 * k, op, 1.0, 1, src,
			false, false)
	if fx.quality == "low":
		return
	# the hatch light spill on the hull round the tube mouth
	fx.spr(from + mn * 0.15 * k * fx.unit, tl, 0.32, cold, 1.3 * _calm(fx), 0.7 * k, 1.1 * k, SPR_SOFT)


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
	# today's short flash at the nozzle
	W._burst(fx, nozzle, -d, t0, 1.1 * k, "flash", 0.10, fac_engine, 2.4, 8.0)
	# backblast gas: low for Sunward, sooty for Ashfall, none on the dry factions
	if not dry:
		var gas := Color(0.3, 0.28, 0.27) if faction == "corsair" else Color(0.4, 0.4, 0.42)
		var op := 0.35 if faction == "corsair" else 0.2
		W._burst(fx, nozzle - d * 0.4 * k, -d, t0 + 0.02, 1.4 * k, "cool", 0.45, gas, 0.5, 0.0, -d * 3.0 * k, op)
	if fx.quality == "low":
		return
	var c := _calm(fx)
	# r1 sized these by the drawn round (half size for a torpedo), and at camera 26 the ignition was a dot. They are now
	# sized by the launcher (the round's k over its drawn share), with pixel floors, so the kick reads at both cameras.
	var kk: float = k / float(W.ROUND_SIZE.get(lk, 1.0))
	# a white-hearted pop on the nozzle itself (under the flash line: no booking)
	fx.spr(nozzle, t0, 0.16, hot, 3.4 * c, 0.75 * kk, 0.55 * kk, SPR_ENGINE_CORE, Vector3.ZERO, 0.0, 0.0, 0.0, 12.0)
	# the ignition kick: a hot cone out of the nozzle (an aperture ring on the dry factions: no flame there)
	var kick := 0.9 * kk
	if dry:
		fx.spr(nozzle, t0, 0.16, hot, 3.0 * c, 0.5 * kk, 1.3 * kk, SPR_SHEATH_ENERGY, -d * 0.5 * u, 0.0, 0.0, 0.0, 14.0)
	else:
		fx.spr(nozzle - d * kick * 1.4 * u, t0, 0.16, hot, 3.4 * c, kick, kick * 1.35, SPR_SHEATH_SHELL,
			-d * 7.0 * kk * u, 5.0, 0.0, 0.0, 16.0)
	# a small ignition ring across the nozzle, pushed back by the blast
	fx.ring(nozzle - d * 0.2 * kk, d, t0, 0.2, hot, 1.4 * c, 0.2 * kk, 1.4 * kk, RING_SHOCK, -2.5 * kk, 4.0, 14.0)
	# one small light for a single round (a rocket rack's four ignitions share the drive light instead)
	if lk != "rockets":
		fx.light(nozzle, t0, 0.16, 3.5, fac_engine, 1)
