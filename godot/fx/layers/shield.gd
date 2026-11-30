# Issue 2436, the shield layer of the layered weapon effects. Loaded only when VS_LAYER_SPLIT names "shield" or "all"
# (fx/fx_layers.gd); with the switch off nothing here is parsed and the game is today's.
#
# A heavy round on a shield (torpedo and rockets, macro shell, gauss slug, and every other kinetic or torpedo look that
# takes fx_weapons._shield_impact's shell branch; beams, ion, las and flak keep today's path):
#  1. Contact flash. The same booked contact flare as today (flash_at, Reduce Flashing and refusals unchanged), plus a
#     small pinpoint in the contact colour (crisp white on the Directorate) on the bubble for 0.08 s when the flash was granted (R476: the Directorate's is white).
#  2. Ripple. The shield shader's hits array, as today, retuned per weapon: the torpedo the biggest and slowest body, the
#     macro shell a heavier punch than a light gun, the gauss slug a tight, fast, hard ring.
#  3. Crackle. Today's crackle was five to eight short straight ribbons thrown in random tangent directions, which hang off
#     a curved bubble into space. The layer draws the crackle in the SHIELD shader instead (hitk/hitd, set only here):
#     jagged filaments with one fork each, struck outward from the contact over the shield's own surface and re-struck
#     every few frames, in the contact colour edged with the faction colour. Torpedo 9 long filaments, macro 6, gauss 4
#     long ones leaning along the slug's travel (a tight, fast, hard ring). No sprites, ribbons, lights or raycasts: the shader reads the slot the ripple took.
# Cost per shot against today: no extra light, no extra raycast; one extra sprite (the pinpoint) and 3 to 8 fewer ribbons;
# the shader adds a few noise lookups per shield pixel while a crackle plays. Quality "low" halves the filaments and
# drops the pinpoint. A shield hit makes no smoke (R271); a breaking hit keeps today's sparks, dust and shake.
extends RefCounted

const FXW := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")

const FLAK := ["flak", "pflak", "gflak", "gsentry", "mflak", "spores", "guns"]
# per look: ripple strength, spread (world, times k), life; filaments, reach (share of the spread), crackle life, lean
const TORP := {"s": 2.2, "spread": 26.0, "life": 1.15, "arcs": 9, "reach": 0.70, "alife": 0.72, "lean": 0.0}
const SHELL := {"s": 1.4, "spread": 16.0, "life": 0.66, "arcs": 6, "reach": 0.58, "alife": 0.42, "lean": 0.0}
const GAUSS := {"s": 1.8, "spread": 9.0, "life": 0.45, "arcs": 4, "reach": 0.95, "alife": 0.28, "lean": 1.0}
const PIN_LIFE := 0.08
const PIN_I := 8.0


# The hits this layer draws: every round or torpedo, not beams (their dwell rings stay today's), not ion, las or flak.
static func owns(lk: String, torp: bool, beam: bool, light: bool) -> bool:
	return not beam and not light and lk != "ion" and not (lk in FLAK)


static func impact(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, dir: Vector3, k: float, torp: bool, light: bool,
		fraction: float, hero_torp: bool) -> void:
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	var core: Color = FXW._shield_contact_color(Tg)
	var spec: Dictionary = TORP if torp else (GAUSS if lk == "gauss" else SHELL)
	var strength: float = float(spec["s"])
	if not torp and lk != "gauss" and w <= 2:
		strength = 1.0
	strength *= 1.3
	var spread: float = float(spec["spread"]) * k * (0.8 if lk == "rockets" else 1.0)
	var life: float = float(spec["life"])
	if Tg != null:
		Tg.shield_hit(fx, tg["local"], T, strength, spread, life, fraction)
		_crackle(fx, Tg, tg["local"], T, dir, spec, lk)
	# The ladder sizes, as today.
	var gt: float = float(tg.get("gk", 1.0)) * float(tg.get("tk", 1.0))
	var spx: float = 46.0 if w <= 2 else 56.0
	var rpx: float = spx * 1.3
	if torp:
		spx = float(FXW.LADDER_PX["torp_shield"]) * gt * (0.65 if lk == "rockets" else 1.0)
		rpx = float(FXW.LADDER_PX["torp_ripple"]) * gt * (0.65 if lk == "rockets" else 1.0)
	var booked := _contact(fx, p, n, T, k, core, spx, torp, hero_torp)
	FXW._note(fx, "flash", "shield", Vector3.ZERO, n, 0.30, spx)
	FXW._note(fx, "ripple", "shield", Vector3.ZERO, n, 0.9, rpx)
	# The failure path keeps today's response.
	if bool(tg.get("breaking", false)):
		FXW._throw_sparks(fx, p, n, n, T, k, FXW._spark_faction(Tg), 16 if torp else 10, 12.0, 0.8, "shield")
		if torp:
			fx.dst(p, T, 0.4, 2.0*k, 14.0*k, 0, 0.5)
			fx.shake(T, 0.12, p)
	fx.light(p + n*2.0*k, T, 0.3, FXW.HULL_LIGHT, core, 0, FXW.TORP_LIGHT_REACH if torp else 0.0, hero_torp and booked)


# Today's booked contact flare (same booking, the same soft fallback), without the straight ribbons, plus the pinpoint.
static func _contact(fx, p: Vector3, n: Vector3, t: float, k: float, col: Color, px: float, torp: bool, hero: bool) -> bool:
	var power := 4.2 if torp else 3.2
	var life := 0.30
	var centre := p + n * 0.15 * k
	var size := 2.0 * k
	var booked: bool = fx.flash_at(centre, t, size, SH.flash_sprite_floor(13, px), life, not torp, hero)
	if not booked:
		power = FXW.FLASH_LIFT_POWER if fx.flash_lift else FXW.SOFT_FLASH_POWER
		life = 0.4
	fx._emit_spr(centre, t, life, col, power, size, 0.5 * k, 13, Vector3.ZERO, 0.0, 0.0, 0.0, px)
	if booked and fx.quality != "low" and not fx.flash_lift:
		# rides on the flare's permit: a small white point on the skin, inside the flare
		# (the contact colour is already the near-white the hit rules check, so the point keeps it)
		fx._emit_spr(p + n * 0.05 * k, t, PIN_LIFE, col, PIN_I, 0.8 * k, 0.45 * k, 13, Vector3.ZERO, 0.0, 0.0, 0.0,
			px * 0.32)
	return booked


# Book the crackle in the slot the ripple just took (Tg._hit_i), keyed by its start time so a later hit that takes the
# slot draws none. Per ship arrays live on the ship view's meta; nothing is set until the layer's first hit.
static func _crackle(fx, Tg, local: Vector3, T: float, dir: Vector3, spec: Dictionary, lk: String) -> void:
	var mat = Tg.get("_shield_mat")
	if mat == null:
		return
	var slot: int = int(Tg.get("_hit_i"))
	var hk: PackedVector4Array = Tg.get_meta("ly_shield_k", PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO,
		Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]))
	var hd: PackedVector4Array = Tg.get_meta("ly_shield_d", PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO,
		Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]))
	var count: int = int(spec["arcs"])
	if fx.quality == "low":
		count = maxi(3, count / 2)
	var ld := Vector3.ZERO
	if float(spec["lean"]) > 0.0 and dir != Vector3.ZERO:
		ld = (Tg.xf().basis.inverse() * dir).normalized()
	hk[slot] = Vector4(float(count), float(spec["reach"]) * (0.85 if lk == "rockets" else 1.0), float(spec["alife"]), T)
	hd[slot] = Vector4(ld.x, ld.y, ld.z, float(spec["lean"]))
	Tg.set_meta("ly_shield_k", hk)
	Tg.set_meta("ly_shield_d", hd)
	mat.set_shader_parameter("hitk", hk)
	mat.set_shader_parameter("hitd", hd)
