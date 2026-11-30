# Issue 2436, the impact layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "impact" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
extends RefCounted
#
# A weapon hit on a hull, judged up close (camera 26) on the heavy families: the macro shell, torpedo and rocket hits,
# the lance burn and the gauss punch-through. Built on the 2419 layers (sparks.gd emit and glints, debris.gd hit_debris)
# without changing what their functions do. Every call site in fx_weapons.gd is a small gated block.
#
# What it changes:
#   sparks   the hit's thrown points are curved, slowing threads (the 2419 spark strip) shaped per weapon: a shell's skip
#            fan off the plate, a torpedo's wide crown, a lance's slow molten beads, a gauss exit jet along the slug's
#            line. Same counts as today, never straight needles. Glasswright glass keeps its glints.
#   debris   the graded 2419 throw (big plates peel, mid plates tumble, chips fan) for every hull hit.
#   embers   slow cooling points in the struck hull's own spark colour (2419 ember drift), fewer than the sparks.
#   heat     the wound glows in the struck hull's colour: a small white-hot core that cools fast inside a wider glow that
#            cools over the family's time. Metal keeps today's orange spot; the Directorate (blue-white), Eclipse
#            (violet) and Glasswright (stored white light) wounds glowed nothing before. Chorus keeps its acid mark.
#   contact  after the weapon's own recipe: a tight hot core on the plate under the flash (below the flash counter's
#            line), a torpedo's blast wash of gas running along the plate (smoke factions only), the gauss exit wound
#            and the lance's beads of light along its cut.
# Its own random sequences (hashed from the hit), so the effects stream is left as today's after each replaced loop.
# No lights, no flash bookings, no new pools: sprites go to fx.spr and the hull heat ring, threads to the 2419 spark pool.

const SP := preload("res://fx/layers/sparks.gd")
const DB := preload("res://fx/layers/debris.gd")

const NO_SMOKE := {"ithar": true, "deathless": true, "chorus": true}
const TICK := 38            # SH.TICK_EMBER: a coloured cooling glow with a sharp core (kind 21 is always orange)
const LIFT := 0.45          # world units (times k) a glow sits off the plate, clear of the soft depth fade
const CORE_LIFE := 0.22     # seconds the contact core holds (full heat cap 0.25)
const WASH_GAS := {"hegemony": Color(0.30, 0.35, 0.42), "corsair": Color(0.26, 0.23, 0.21), "voidsworn": Color(0.34, 0.31, 0.28)}


static func _rng(p: Vector3, t: float, salt: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector4(snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01), snappedf(t, 0.001))) ^ salt
	return r


static func _tangents(n: Vector3) -> Array:
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	return [t1, n.cross(t1)]


# ---------------------------------------------------------------- sparks (fx_weapons._throw_sparks)

# Returns false to leave today's loop (shield and glance sprays, tissue). Same point count as today.
static func sparks(fx, W, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, faction: String, count: int, speed: float,
		spread: float, fam: String) -> bool:
	if fam == "shield" or fam == "glance":
		return false
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.HULL)
	if tint.a <= 0.0:
		return false
	var scale: float = W._spark_size(k)
	var n_pts: int = W._amount(fx, int(ceil(count * 1.5 * scale)))
	var r := _rng(p, T, 0x2436)
	var sp: float = speed * k * fx.unit * 0.6
	var w: float = 0.024 * k * fx.unit
	var out: Array = []
	if SP.is_glass(faction):
		out = SP.glints(fx, r, p, n, axis, T, tint, n_pts, sp * 1.1, maxf(spread, 0.8), w * 1.1, W.SPARK_LIFE.x,
			minf(W.SPARK_LIFE.y, W.SPARK_LIFE.x + 0.5), 2.4, 0.15)
	else:
		# Sunward runs white under the strip's hot head (2419 notes): hold it down so the ember gold shows
		var power: float = 1.8 * clampf(scale, 0.8, 1.25) * (0.72 if faction == "voidsworn" else 1.0)
		if fx.reduce_flashing:
			power *= 0.7
		var cone := 0.6
		var slow := 0.85
		var wide := 1.0
		match fam:
			"torp": cone = 0.95
			"lance":
				cone = 0.55; slow = 0.55; wide = 1.6
		for j in n_pts:
			var f := r.randf()
			var d: Vector3 = SP._outward(n, SP._cone(r, axis, cone), 0.15)
			var v: Vector3 = d * sp * slow * lerpf(0.16, 1.0, pow(f, 1.8))
			var life: float = lerpf(W.SPARK_LIFE.x, W.SPARK_LIFE.y, clampf(0.4 * r.randf() + 0.6 * f, 0.0, 1.0))
			life *= clampf(0.85 + 0.15 * scale, 0.85, 1.3)   # a heavier hit's threads cool longer (shared_spark_check)
			var drag: float = lerpf(3.0, 1.6, f) * r.randf_range(0.85, 1.15)
			# r2: every thread visibly bends (r1's 0.8 to 2.6 rad/s read as straight needles); fast threads keep short
			# tails so none draws a long straight line, slow ones curl as they die
			var curl: float = lerpf(6.0, 3.2, f) * (1.0 if r.randf() < 0.5 else -1.0) * r.randf_range(0.8, 1.2)
			var shutter: float = lerpf(0.20, 0.13, f) * r.randf_range(0.85, 1.15)
			var i: float = power * lerpf(0.65, 1.05, f)
			SP.emit(fx, p, T + r.randf() * 0.035, life, tint, i, v, shutter, w * wide * lerpf(0.7, 1.2, f), drag, curl,
				SP._curl_axis(r, v), SP.STREAK, r.randf())
			out.append([v, life])
		if fam == "torp" and fx.quality != "low":
			# a few slow points hang in the blast and cool
			SP.ember_drift(fx, r, p, n, T + 0.05, tint, maxi(2, n_pts / 6), sp * 0.14, w * 1.3, 1.2, 2.2, 1.8)
	for e in out:
		W._note(fx, "spark", fam, e[0], n, e[1])
	SP.burn(fx, n_pts * 7)
	return true


# ---------------------------------------------------------------- debris (fx_weapons._throw_debris)

static func debris(fx, W, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int, speed: float, size: float,
		heat: float, fam: String, faction: String, macro: bool, target, response: Dictionary) -> bool:
	if response.debris == "drop" or fam == "glance":
		return false
	DB.hit_debris(fx, W, p, n, axis, T, k, count, speed, size, heat, fam, faction, macro, target, response)
	# keep the effects stream where today's throw leaves it (ten draws a piece of the original count), so the effects
	# after this hit draw the same numbers with the layer on or off (hit_fragments_check)
	var original: int = W._amount(fx, int(ceil(count * 1.75))) if fx.quality != "low" else mini(count, 3)
	for i in maxi(original, 0) * 10:
		fx.rng.randf()
	return true


# ---------------------------------------------------------------- embers (fx_weapons._impact_embers)

static func embers(fx, W, p: Vector3, n: Vector3, T: float, k: float, count: int, fam: String, response: Dictionary, target) -> bool:
	if not response.fire_body or fam == "energy":
		return not response.fire_body
	var faction: String = W._spark_faction(target)
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.HULL)
	if tint.a <= 0.0:
		return false
	var n_pts: int = W._amount(fx, int(ceil(count * 1.5)))
	var r := _rng(p, T, 0xe2436)
	var power := 1.4 * (0.75 if faction == "voidsworn" else 1.0)
	for e in SP.ember_drift(fx, r, p, n, T, tint, n_pts, 2.6 * k * fx.unit, 0.048 * k * fx.unit, W.EMBER_LIFE.x * 0.6,
			W.EMBER_LIFE.y * 0.6, power, Vector3.ZERO, 0.14):
		W._note(fx, "ember", fam, e[0], n, e[1])
	SP.burn(fx, n_pts * 5)
	return true


# ---------------------------------------------------------------- the wound glow (fx_weapons._heat_spot)

# The hit's heat on the plate, riding the hull (its heat ring). Returns false for today's path (no hull, las, tissue).
static func heat_spot(fx, W, p: Vector3, T: float, k: float, size: float, fam: String, px: float, i: float, src) -> bool:
	if src == null or fam == "energy":
		return false
	var response: Dictionary = W._impact_response(src)
	if response.debris == "drop":
		return false
	var life: float = float(W.HEAT_LIFE.get(fam, 2.0))
	W._note(fx, "heat", fam, Vector3.ZERO, Vector3.UP, life, px)
	# r2: lifted clear of the plate (r1 sat half inside the hull and barely showed), bigger and brighter
	# (the hit pool's sprites fade softly into the plate behind them). _heat_spot has no normal: lift away from the
	# hull's centre, which is outward on any plate a shot can reach.
	var c: Vector3 = src.hull.c
	var lp: Vector3 = src.xf().affine_inverse() * p
	var out: Vector3 = lp - c
	lp += (out.normalized() if out.length() > 1e-3 else Vector3.UP) * LIFT * k
	var metal: bool = response.get("hot_plate", false)
	var glow: Color = Color(1, 0.5, 0.15) if metal else src.fac.damage_glow
	var hot: Color = Color(1.0, 0.86, 0.62) if metal else glow.lerp(Color.WHITE, 0.6)
	var calm := 0.65 if fx.reduce_flashing else 1.0
	var u: float = fx.unit
	var spots: Array = []
	# the wide glow cools over the family's time (metal: today's orange spot, kind 21)
	if metal:
		spots.append([T + 0.04, life, glow, i, size * k * u, size * k * u * 0.8, 21, px])
	else:
		spots.append([T + 0.04, life * 0.85, glow, i * 1.2 * calm, size * k * u * 1.5, size * k * u * 1.2, TICK, px * 1.3])
	# the white-hot core: smaller, brighter, gone in about a third of the time
	spots.append([T + 0.02, maxf(0.5, life * 0.3), hot, 3.4 * calm, size * k * u * 0.6, size * k * u * 0.4, TICK, px * 0.6])
	_hull_glow(fx, W, src, lp, T + 0.02, spots)
	return true


# Glows on the hull's heat ring (hull-local, so they ride its recoil and turns). Each spot: [born, life, colour, intensity,
# start size, end size (world, fx.unit applied), sprite kind, pixel floor].
static func _hull_glow(fx, W, src, lp: Vector3, at: float, spots: Array) -> void:
	fx.later(at, func l_impact_glow() -> void:
		if src.dead or src.gone or not is_instance_valid(src._dmg_root): return
		var pool = W._heat_pool(fx, src)
		for s in spots:
			var c: Color = s[2]
			pool.emit(W.POOLS.pack(Vector4(lp.x, lp.y, lp.z, s[0]), Vector4(0, 0, 0, s[1]), Vector4(c.r, c.g, c.b, s[3]),
				Vector4(s[4], s[5], s[6], floorf(s[7]) + 0.31), Vector4.ZERO))
		pool.flush())


# ---------------------------------------------------------------- after the weapon's recipe (fx_weapons._impact)

static func heavy(lk: String) -> bool:
	return lk in ["torp", "rockets", "star", "macro", "lance", "ion", "pulsar", "doom", "gauss"]


# A penetrating or damaging hull hit, after its family recipe ran. k is the recipe's matter scale.
static func contact(fx, W, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float) -> void:
	if Tg == null or not heavy(lk):
		return
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var response: Dictionary = W._impact_response(Tg)
	if response.debris == "drop":
		return
	var fam: String = W.family_of(lk)
	var glow: Color = Color(1.0, 0.62, 0.26) if response.get("hot_plate", false) else Tg.fac.damage_glow
	var calm := 0.6 if fx.reduce_flashing else 1.0
	var torp := fam == "torp"
	var rk := 0.65 if lk == "rockets" else 1.0
	# 1. the hot core on the plate: a sharp white point that sits under the flash and outlasts it a beat
	if fam != "lance":
		var s: float = (1.8 * rk if torp else (1.1 if lk == "gauss" else 1.0)) * k
		var cpx: float = (22.0 * rk if torp else 12.0) * float(tg.get("tk", 1.0))
		_core(fx, W, Tg, p + n * LIFT * k, T + 0.01, glow, calm, s, cpx)
	if torp:
		_wash(fx, W, Tg, p, n, T, k * rk, dir)
	elif lk == "gauss":
		_gauss_exit(fx, W, Tg, p, n, T, k, dir, glow, calm)


# A torpedo's blast washes over the plate: thin gas sheets that run out along the hull from the contact and thin away.
static func _wash(fx, W, Tg, p: Vector3, n: Vector3, T: float, k: float, dir: Vector3) -> void:
	if fx.quality == "low" or NO_SMOKE.has(Tg.faction):
		return
	var r := _rng(p, T, 0x3a5)
	var tg2 := _tangents(n)
	var gas: Color = WASH_GAS.get(Tg.faction, Color(0.32, 0.30, 0.29))
	var thin := 0.55 if Tg.faction == "voidsworn" else 1.0
	var sheets := 5 if fx.quality == "max" else 3
	var a0 := r.randf() * TAU
	for j in sheets:
		var a := a0 + TAU * float(j) / float(sheets) + r.randf_range(-0.4, 0.4)
		var tang: Vector3 = tg2[0] * cos(a) + tg2[1] * sin(a)
		var d: Vector3 = (tang + n * 0.32).normalized()
		var v: Vector3 = d * r.randf_range(5.0, 8.0) * k * fx.unit
		var life: float = r.randf_range(1.3, 2.0)
		var s0 := 0.9 * k
		fx.spr(p + n * 0.25 * k + tang * 0.4 * k, T + 0.05 + r.randf() * 0.05, life, gas, 0.30 * thin, s0, s0 * 3.2,
			27, v, 1.6)
		W._note(fx, "gas", "torp", v, n, life)


# The gauss exit wound: the slug's far-side hole glows in the hull's colour and cools, a pin of light where it left.
static func _gauss_exit(fx, W, Tg, p: Vector3, n: Vector3, T: float, k: float, dir: Vector3, glow: Color, calm: float) -> void:
	var inv: Transform3D = Tg.xf().affine_inverse()
	var lp: Vector3 = inv * p
	var ld: Vector3 = (inv.basis * dir).normalized()
	var far: Dictionary = Tg.hull.ray(lp + ld * (Tg.hull.L + Tg.hull.W) * 2.0, -ld)
	if far.is_empty():
		return
	var xp: Vector3 = Tg.to_world(far["p"]); var xn: Vector3 = Tg.dir_world(far["n"])
	_core(fx, W, Tg, xp + xn * LIFT * k, T + 0.05, glow, calm, 1.0 * k, 10.0)
	heat_spot(fx, W, xp + xn * 0.12 * k, T + 0.04, k, 0.65, "shell", 6.0, 2.0, Tg)


# The contact core: a sharp near-white point on the plate (hull-local) that holds under the flash and cools a beat after.
static func _core(fx, W, Tg, p: Vector3, at: float, glow: Color, calm: float, s: float, px: float) -> void:
	var lp: Vector3 = Tg.xf().affine_inverse() * p
	var u: float = fx.unit
	_hull_glow(fx, W, Tg, lp, at, [[at, CORE_LIFE * (1.6 if fx.reduce_flashing else 1.0), glow.lerp(Color.WHITE, 0.7),
		4.0 * calm, s * u, s * u * 0.7, TICK, px]])
