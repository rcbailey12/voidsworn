# Issue 2436, the impact layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "impact" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
extends RefCounted
#
# A weapon hit on a hull, judged up close (camera 26) on the heavy families: the macro shell, torpedo and rocket hits,
# the lance burn and the gauss punch-through. Run 2 (R492, RULEBOOK 6.9a): every visible piece is an authored Blender
# bake drawn through fx/layers/book.gd (recipe tools/blender/vfx/weapon_layers/impact.py), sized by the weight table
# (R493, BOOK.size from the shared fx/weapon_weight.gd). Every call site in fx_weapons.gd is a small gated block. The looks wave 1 was accepted for:
#   sparks   a baked spray of curved, slowing, cooling threads per family: a shell's skip fan, a torpedo's wide crown
#            with points hanging in the blast, a rocket's smaller crown, a lance's slow molten beads, a gauss jet.
#            Never straight needles. Glasswright glass throws baked glints instead.
#   debris   the graded throw (big plates peel, mid plates tumble, chips fan), baked as real meshes; glass throws
#            crystal slivers.
#   embers   slow cooling points in the struck hull's own spark colour, fewer and slower than the threads.
#   heat     the wound glow on the plate in the struck hull's colour: a white-hot core that shrinks fast inside a wider
#            glow that cools over the family's time (metal keeps today's orange).
#   contact  after the weapon's own recipe: a tight hot core on the plate (the PC-baked "impact" gas, short), a
#            star's gas wash running along the plate ("impact" gas laid along the tangents, smoke factions only) and
#            the gauss exit wound (core, wound glow and a baked exit jet along the slug's line).
# The effects random stream: _weapon_gas draws one number a piece, so each entry point puts fx.rng back where it found
# it and then burns what today's loop would have drawn, so later effects draw the same numbers on and off.
# No lights, no flash bookings, no raycasts beyond the gauss exit's hull ray (wave 1's), no code-drawn sprites.

const BOOK := preload("res://fx/layers/book.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SP := preload("res://fx/layers/sparks.gd")   # is_glass only

const NO_SMOKE := {"ithar": true, "deathless": true, "chorus": true}
const LIFT := 0.45          # world units (times k) a glow sits off the plate, clear of the soft depth fade
const CORE_LIFE := 0.22     # seconds the contact core holds (full heat cap 0.25)
const WASH_GAS := {"hegemony": Color(0.30, 0.35, 0.42), "corsair": Color(0.26, 0.23, 0.21), "voidsworn": Color(0.34, 0.31, 0.28)}
const LOG_CAP := 256
const WOUND_K := 0.5        # wound glow size against today's heat ring (run 2 look)
const WOUND_HEAT := 0.5     # and its heat
const KEEP_HULL_FRAGMENTS := true   # run 2 look: today's real hull pieces, not the baked chunk spray
const THREADS := {"torp": "lw_impact_threads_torp", "rockets": "lw_impact_threads_rockets",
	"macro": "lw_impact_threads_macro", "lance": "lw_impact_threads_lance", "gauss": "lw_impact_threads_gauss"}


static func _rng(p: Vector3, t: float, salt: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector4(snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01), snappedf(t, 0.001))) ^ salt
	return r


static func _tangents(n: Vector3) -> Array:
	var t1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	return [t1, n.cross(t1)]


# ---------------------------------------------------------------- the hit's weapon (fx_weapons._impact, first line)

# The weapon, weight and damage of the hit being drawn, so the recipe's helpers (which only know the family) can size
# their pieces with BOOK.size. Valid for the frame it was set in; anything else (a ricochet, a crit later) uses the family.
static func begin(fx, lk: String, w: int, hd: Dictionary) -> void:
	fx.dstate["impact_layer_ctx"] = {"lk": lk, "w": w, "hd": hd, "now": fx.now}


static func _ctx(fx, fam: String) -> Dictionary:
	var c: Dictionary = fx.dstate.get("impact_layer_ctx", {})
	if not c.is_empty() and float(c["now"]) == float(fx.now):
		return c
	return {"lk": {"torp": "torp", "lance": "lance", "energy": "plasma"}.get(fam, "macro"), "w": 2, "hd": {}}


static func _weight(fx, fam: String) -> float:
	var c := _ctx(fx, fam)
	return BOOK.size(fx, c["hd"])


# One baked piece, logged for the checks (fx.dstate["impact_layer_log"]: [kind, size, life, colour]).
static func _draw(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null,
		attached := false) -> void:
	var log: Array = fx.dstate.get("impact_layer_log", [])
	log.append([kind, size, life, col])
	if log.size() > LOG_CAP:
		log.pop_front()
	fx.dstate["impact_layer_log"] = log
	if attached:
		BOOK.draw_attached(fx, kind, src, p, axis, T, size, life, col, strength, opacity, directional, px)
	else:
		BOOK.draw(fx, kind, p, axis, T, size, life, col, strength, velocity, opacity, directional, px, src)


# A piece leaves the plate along the weapon's axis, never into it.
static func _out(n: Vector3, axis: Vector3) -> Vector3:
	var a := axis.normalized() if axis.length() > 1e-4 else n
	return (a + n * maxf(0.0, 0.55 - a.dot(n))).normalized()


# Today's per-point notes (the hit log the bench and checks read), spread round the piece's axis.
static func _notes(fx, W, r: RandomNumberGenerator, what: String, fam: String, d: Vector3, n: Vector3, count: int,
		sp: float, life: float) -> void:
	var tg := _tangents(d)
	for j in count:
		var a := r.randf() * TAU
		var v: Vector3 = (d + (tg[0] * cos(a) + tg[1] * sin(a)) * r.randf_range(0.0, 0.6)).normalized() * sp * r.randf_range(0.3, 1.0)
		W._note(fx, what, fam, v, n, life * r.randf_range(0.7, 1.0))


# ---------------------------------------------------------------- sparks (fx_weapons._throw_sparks)

# Returns false to leave today's loop (shield and glance sprays, tissue).
static func sparks(fx, W, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, faction: String, count: int, speed: float,
		spread: float, fam: String) -> bool:
	if fam == "shield" or fam == "glance":
		return false
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.HULL)
	if tint.a <= 0.0:
		return false
	var st: int = fx.rng.state
	var c := _ctx(fx, fam)
	var lk: String = c["lk"]
	var scale: float = W._spark_size(k)
	var n_pts: int = W._amount(fx, int(ceil(count * 1.5 * scale)))
	var r := _rng(p, T, 0x2436)
	var glass: bool = SP.is_glass(faction)
	var kind: String = "lw_impact_glints" if glass else THREADS["macro"]
	if not glass:
		if lk in ["torp", "star", "ram"]: kind = THREADS["torp"]
		elif lk == "rockets": kind = THREADS["rockets"]
		elif W.family_of(lk) == "lance": kind = THREADS["lance"]
		elif lk == "gauss": kind = THREADS["gauss"]
	var size: float = 0.16 * speed * k * BOOK.size(fx, c["hd"])
	# a heavier hit's threads cool longer (up to 1.3 times, the shared spark rule)
	var life: float = lerpf(W.SPARK_LIFE.x, W.SPARK_LIFE.y, 0.6) * clampf(0.85 + 0.15 * scale, 0.85, 1.3)
	# Sunward runs white under the hot head (2419 notes): held down so the ember gold shows
	var power: float = 1.8 * clampf(scale, 0.8, 1.25) * (0.72 if faction == "voidsworn" else 1.0) * (0.7 if fx.reduce_flashing else 1.0)
	var d := _out(n, axis)
	# a heavier hit throws more: one spray a ten points (up to three), each turned a little and a beat later
	var sprays: int = 1 if fx.quality == "low" else clampi(ceili(n_pts / 10.0), 1, 3)
	for j in sprays:
		var dj: Vector3 = d if j == 0 else _out(n, d + _tangents(d)[j % 2] * r.randf_range(-0.35, 0.35))
		_draw(fx, kind, p, dj, T + 0.02 * j, size * (1.0 - 0.12 * j), life, tint, power, Vector3.ZERO, 1.0, 1.0, 4.0)
	_notes(fx, W, r, "spark", fam, d, n, n_pts, speed * k * fx.unit * 0.6, life)
	fx.rng.state = st
	SP.burn(fx, n_pts * 7)
	return true


# ---------------------------------------------------------------- debris (fx_weapons._throw_debris)

static func debris(fx, W, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int, speed: float, size: float,
		heat: float, fam: String, faction: String, macro: bool, target, response: Dictionary) -> bool:
	# Run 2 PC clips (sheets_run2/LW2_lw_*_close__c26): today's thrown hull fragments (real meshes in the struck ship's
	# paint, R362) read better than the baked chunk spray, so the layer keeps them and adds only its threads and glows.
	# The baked lw_impact_debris and lw_impact_shards kinds stay baked for a later look.
	if KEEP_HULL_FRAGMENTS:
		return false
	if response.debris == "drop" or fam == "glance":
		return false
	var st: int = fx.rng.state
	var r := _rng(p, T, 0xd2436)
	var glass: bool = SP.is_glass(faction)
	var paint: Color = fx.faction_info(faction).fragment_paint
	# glass keeps its stored light and no heat; metal pieces leave hot and cool (the shader darkens them with age)
	var col: Color = paint.lerp(Color.WHITE, 0.3) if glass else paint
	if not glass and response.get("hot_plate", false) and heat > 0.0:
		col = paint.lerp(Color(1.0, 0.62, 0.26), 0.55 * clampf(heat, 0.0, 1.0))
	var kind := "lw_impact_shards" if glass else "lw_impact_debris"
	var s: float = 0.14 * speed * k * _weight(fx, fam) * clampf(size / 0.16, 0.7, 1.6)
	var life: float = r.randf_range(1.6, 2.2)
	var d := _out(n, axis)
	_draw(fx, kind, p, d, T, s, life, col, 1.2, Vector3.ZERO, 1.0, 1.0, 5.0)
	if macro and fx.quality != "low":
		# a macro shell tears a second, smaller throw off the plate a beat later
		_draw(fx, kind, p, _out(n, d + _tangents(d)[0] * r.randf_range(-0.5, 0.5)), T + 0.03, s * 0.7, life * 0.85, col,
			1.1, Vector3.ZERO, 1.0, 1.0, 4.0)
	# keep the effects stream where today's throw leaves it (ten draws a piece of the original count), so the effects
	# after this hit draw the same numbers with the layer on or off (hit_fragments_check)
	var original: int = W._amount(fx, int(ceil(count * 1.75))) if fx.quality != "low" else mini(count, 3)
	_notes(fx, W, r, "debris", fam, d, n, maxi(original, 0), speed * k * 0.6, life)
	fx.rng.state = st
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
	var st: int = fx.rng.state
	var n_pts: int = W._amount(fx, int(ceil(count * 1.5)))
	var r := _rng(p, T, 0xe2436)
	var power := 1.4 * (0.75 if faction == "voidsworn" else 1.0)
	var life: float = lerpf(W.EMBER_LIFE.x, W.EMBER_LIFE.y, 0.5) * 0.6
	var s: float = 1.2 * k * _weight(fx, fam) * clampf(sqrt(float(n_pts) / 9.0), 0.7, 1.4)
	_draw(fx, "lw_impact_embers", p, n, T, s, life, tint, power, Vector3.ZERO, 1.0, 1.0, 3.0)
	_notes(fx, W, r, "ember", fam, n, n, n_pts, 2.6 * k * fx.unit, life)
	fx.rng.state = st
	SP.burn(fx, n_pts * 5)
	return true


# ---------------------------------------------------------------- the wound glow (fx_weapons._heat_spot)

# The hit's heat on the plate. Returns false for today's path (no hull, energy, tissue).
static func heat_spot(fx, W, p: Vector3, T: float, k: float, size: float, fam: String, px: float, i: float, src,
		surface_frame = null) -> bool:
	if src == null or fam == "energy":
		return false
	var response: Dictionary = W._impact_response(src)
	if response.debris == "drop":
		return false
	var life: float = float(W.HEAT_LIFE.get(fam, 2.0))
	W._note(fx, "heat", fam, Vector3.ZERO, Vector3.UP, life, px)
	# lifted clear of the plate (wave 1: half inside the hull it barely showed). No normal here: lift away from the
	# hull's centre, which is outward on any plate a shot can reach.
	var surface := surface_frame is Transform3D
	var xf: Transform3D = surface_frame if surface else src.xf()
	var out: Vector3 = xf.affine_inverse() * p - src.hull.c
	var wout: Vector3 = (xf.basis * (out.normalized() if out.length() > 1e-3 else Vector3.UP)).normalized()
	var metal: bool = response.get("hot_plate", false)
	var glow: Color = Color(1, 0.5, 0.15) if metal else src.fac.damage_glow
	var calm := 0.65 if fx.reduce_flashing else 1.0
	var st: int = fx.rng.state
	# the baked wound: its white-hot core shrinks in the first two fifths, the wide glow cools over the family's time
	# run 2 PC clips: at 1.5x and full heat the wound read as a big white ball hanging off the plate for two seconds
	# (sheets_run2/LW2_lw_torp_close__c26); now about a third the size and half the heat, in the hull's own glow
	var origin := p if surface else p + wout * LIFT * 0.4 * k
	if surface: fx.record_surface_origin(src, "hit heat", origin, xf)
	_draw(fx, "lw_impact_wound", origin, wout, T + 0.03, size * k * WOUND_K * _weight(fx, fam), life,
		glow, (i if metal else i * 1.2) * calm * WOUND_HEAT, Vector3.ZERO, 1.0, 0.0, px * 0.8, src, true)
	fx.rng.state = st
	return true


# ---------------------------------------------------------------- after the weapon's recipe (fx_weapons._impact)

static func heavy(lk: String) -> bool:
	return lk in ["torp", "rockets", "star", "macro", "lance", "ion", "pulsar", "doom", "gauss"]


# The star's fracture replaces the secondary glints, below the staged hit's own booked flash.
static func star_fracture(fx, target, p: Vector3, n: Vector3, at: float, tint: Color, hd: Dictionary) -> bool:
	var extent: float = 2.0 * BOOK.size(fx, hd)
	return BOOK.draw(fx, "lw_impact_fracture_star", p, n, at + 0.04, extent, 0.55, tint,
		1.5 if not fx.reduce_flashing else 0.65, Vector3.ZERO, 1.0, 1.0, 0.0, target)


# A penetrating or damaging hull hit, after its family recipe ran. k is the recipe's matter scale.
static func contact(fx, W, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float) -> void:
	# Rockets and torpedoes already draw the shared fireball at the contact. No second white core.
	if lk in ["torp", "rockets"]: return
	var c: Dictionary = fx.dstate.get("impact_layer_ctx", {})
	var hd: Dictionary = c.get("hd", {}) if float(c.get("now", -1.0)) == float(fx.now) else {}
	# the context stays for this hit's later beats (a critical's afterbeats read the same hit, Codex on PR 2461); the
	# fx.now match above keeps a later hit from reading it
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
	var wk: float = BOOK.size(fx, hd)
	var st: int = fx.rng.state
	# 1. the hot core on the plate: a sharp short burst of the baked impact gas under the flash, outlasting it a beat
	if fam != "lance":
		var s: float = (1.8 if torp else (1.1 if lk == "gauss" else 1.0)) * k * wk * 0.55
		var cpx: float = (22.0 if torp else 12.0) * float(tg.get("tk", 1.0))
		var origin := p + n * LIFT * k
		if lk == "star":
			_draw(fx, "impact", origin, n, T + 0.01, s * 0.7, 0.10, col.lerp(glow, 0.35),
				0.64 * calm, Vector3.ZERO, 0.23, 0.0, cpx * 0.65, Tg)
		else:
			_core(fx, origin, n, T + 0.01, glow, calm, s, cpx, Tg)
	if lk == "star":
		_wash(fx, W, Tg, p, n, T, k * wk)
	elif lk == "gauss":
		_gauss_exit(fx, W, Tg, tg, T, k, wk, dir, glow, calm)
	fx.rng.state = st


# One tight puff replaces both the wide metal vapour and the detached wash sheets for torpedoes and rockets.
static func ordnance_smoke(fx, W, target, tg: Dictionary, at: float, k: float, response: Dictionary) -> void:
	var kind: int = response.gas_kind
	if kind == 0 or fx.quality == "low": return
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	var frame = tg.get("surface_frame")
	var anchor: Node3D = target._dmg_root if target != null and frame is Transform3D else null
	var wk := _weight(fx, "torp")
	var width: float = 1.45 * k * wk * fx.unit
	if target != null: width = minf(width, target.hull.L * 0.18)
	var life := 1.65
	var drift := n * width * 0.17
	var puff := PILOT.draw(fx, PILOT.HIT, "smoke", p, n, at, width, life, 0.78,
		0.0, false, null, anchor, drift, null, true) if kind == 7 else null
	if puff != null:
		var mat := puff.material_override as ShaderMaterial
		var ember: Color = W._impact_color(response, target, Color(1.0, 0.48, 0.12))
		mat.set_shader_parameter("ordnance_contact", true)
		mat.set_shader_parameter("metal_mote_tint", ember * 0.74)
	else:
		var tint: Color = response.get("mist", Color(0.09, 0.08, 0.08))
		var size: float = width / fx.unit
		fx.spr(p, at, life, tint, 0.42, size * 0.6, size, 27 if kind == 7 else kind, drift, 0.7)
	if frame is Transform3D:
		fx.record_surface_origin(target, "hit puff", puff.global_position if puff != null else p, frame)
	W._note(fx, "gas", "torp", drift, n, life)


# The star's blast washes over the plate and thins away.
static func _wash(fx, W, Tg, p: Vector3, n: Vector3, T: float, k: float) -> void:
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
		var v: Vector3 = d * r.randf_range(2.5, 4.0) * k * fx.unit
		var life: float = r.randf_range(1.3, 2.0)
		_draw(fx, "impact", p + n * 0.25 * k + tang * 0.4 * k, d, T + 0.05 + r.randf() * 0.05, 1.0 * k, life, gas,
			0.35, v, 0.15 * thin, 1.0, 0.0, Tg)
		W._note(fx, "gas", "torp", v, n, life)


# The gauss exit wound: the slug's far-side hole glows in the hull's colour and cools, with a baked jet of hot metal
# shooting out along the slug's line.
# The far-side contact is the one today's recipe found (fx_weapons._gauss_punch stores it in tg["exit"]): no second ray.
static func _gauss_exit(fx, W, Tg, tg: Dictionary, T: float, k: float, wk: float, dir: Vector3, glow: Color, calm: float) -> void:
	var ex = tg.get("exit")
	if not (ex is Dictionary):
		return
	var xp: Vector3 = ex["p"]; var xn: Vector3 = ex["n"]
	_core(fx, xp + xn * LIFT * k, xn, T + 0.05, glow, calm, 0.6 * k * wk, 10.0, Tg)
	# The old jet bake contains threads. On metal the exit already throws the shared compact droplets.
	if not W._metal_hit(Tg.faction):
		_draw(fx, "lw_impact_gauss_jet", xp + xn * 0.1 * k, _out(xn, dir), T + 0.05, 2.2 * k * wk, 0.45, glow.lerp(Color.WHITE, 0.4),
			2.6 * calm, Vector3.ZERO, 1.0, 1.0, 6.0, Tg)
	heat_spot(fx, W, xp + xn * 0.12 * k, T + 0.04, k, 0.65, "shell", 6.0, 2.0, Tg)


# The contact core: a short sharp burst of the baked impact gas on the plate, near white in the hull's glow.
static func _core(fx, p: Vector3, n: Vector3, at: float, glow: Color, calm: float, s: float, px: float, Tg) -> void:
	_draw(fx, "impact", p, n, at, s, CORE_LIFE * (1.6 if fx.reduce_flashing else 1.0), glow.lerp(Color.WHITE, 0.7),
		4.0 * calm, Vector3.ZERO, 1.0, 1.0, px, Tg)
