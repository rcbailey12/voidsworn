extends RefCounted
# Issue 2436, R493 (RULEBOOK 6.9b): one weight sets how big a weapon effect is, from the weapon type, its damage, its
# role and the hit severity. The shared table is issue 2465's godot/fx/weapon_weight.gd (read by audio/sfx.gd and fx).
# Until it lands, the weapon layers read this stand-in, which keeps the same inputs and the same output (a size
# multiplier near 1.0, about 0.6 for a light glance up to about 1.9 for a heavy kill), so swapping it is one line in
# each layer. Do not add sound numbers here; do not grow this file: replace it.

const BASE := {   # by weapon look: how heavy the family reads before damage and severity
	"las": 0.75, "auto": 0.7, "scatter": 0.7, "guns": 0.7, "flak": 0.7,
	"gauss": 1.0, "macro": 1.05, "rockets": 0.95, "torp": 1.25, "star": 1.35,
	"lance": 1.15, "nlance": 1.3, "doom": 1.5, "pulsar": 1.2, "ion": 0.9, "plasma": 1.0, "plasma_cannon": 1.2,
}
const SEVERITY := {"graze": 0.6, "solid": 1.0, "heavy": 1.25, "kill": 1.45}


# w: the weapon weight from fx_weapons (1 light, 2 medium, 3 heavy). hd: the hit (hull, shield, crit, killed); empty
# for a muzzle. Returns the size multiplier the layer applies to its baked pieces.
static func size(lk: String, w: int, hd := {}) -> float:
	var k: float = float(BASE.get(lk, 1.0)) * float([0.85, 0.85, 1.0, 1.18][clampi(w, 0, 3)])
	if hd.is_empty():
		return k
	var dmg := float(hd.get("hull", 0.0)) + float(hd.get("shield", 0.0))
	k *= clampf(0.85 + 0.05 * sqrt(maxf(dmg, 0.0)), 0.85, 1.2)
	return clampf(k * float(SEVERITY[severity(hd)]), 0.5, 1.9)


static func severity(hd: Dictionary) -> String:
	if bool(hd.get("killed", false)):
		return "kill"
	if float(hd.get("hull", 0.0)) <= 0.0 and float(hd.get("armorFraction", 0.0)) > 0.0:
		return "graze"
	if bool(hd.get("crit", false)):
		return "heavy"
	return "solid"
