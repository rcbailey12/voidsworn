extends RefCounted
# The vent atlas is the source of hit, wound and wreck gas. This layer only stages it.

const PLUME := preload("res://fx/fx_damage_plume.gd")
const LOOK := preload("res://fx/faction_look.gd")


static func warm(fx, at: Vector3, T: float) -> void:
	PLUME.puff(fx, LOOK.FALLBACK, at, Vector3.UP, T, 1.0, 0.3, 1.0)


static func impact_gas(fx, p: Vector3, n: Vector3, T: float, k: float, _col: Color, count: int, size: float,
		fam: String, alpha: float, response: Dictionary, axis: Vector3) -> bool:
	if int(response.get("gas_kind", 0)) != 7: return false
	var faction := str(response.get("faction", LOOK.FALLBACK))
	var amount := LOOK.smoke(faction)
	if amount <= 0.0: return true
	var aim := n if axis.is_zero_approx() else (n + axis.normalized()).normalized()
	var life := 2.30 if fam == "torp" else 1.18
	var length: float = size * k * fx.unit
	var drift: Vector3 = aim * length * 0.25
	var heated: bool = fx.quality != "low"
	if heated:
		PLUME.puff(fx, faction, p, aim, T, length, life, amount, drift, alpha * 3.0, 0.9, true)
	var W = load("res://fx/fx_weapons.gd")
	for j in count:
		if not heated:
			PLUME.puff(fx, faction, p, aim, T + j * 0.025, length, life, amount, drift, alpha * 3.0)
		W._note(fx, "gas", fam, drift, n, life)
	return true
