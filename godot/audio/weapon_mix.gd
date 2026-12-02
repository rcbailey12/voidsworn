extends RefCounted
## Sound side of the shared weight scale. A dark body from a recorded keeper
## sits under the original attack. Only that body is shortened or extended.

const Weight := preload("res://fx/weapon_weight.gd")
const BODY_SET := "boom_small_metal"
const BODY_RATE := 0.50
const BODY_DELAY := 0.035
const BODY_FADE := 0.08
const FIRE_RMS_DB := [-30.0, -29.0, -28.0, -27.0, -25.0, -23.0]
const BODY_GAIN := [0.0, 0.0, 0.06, 0.14, 0.26, 0.44]
const BODY_TIME := [0.0, 0.0, 0.14, 0.22, 0.36, 0.56]
const REFERENCE := {"gun_shell": "battery", "gun_flak": "flak", "gun_sq": "guns", "gun_las": "autocannon",
	"gun_plasma": "laser", "gun_tracer": "scatter", "gun_spine": "bioplasma", "gun_needle": "shard",
	"gun_rail": "gauss", "gun_glob": "bioplasma", "lance": "lance", "lance_ion": "ion", "lance_dark": "doom",
	"lance_choir": "pulsar", "torp": "torp", "torp_rocket": "torp", "torp_sac": "torp",
	"torp_star": "startorp", "torp_heavy": "torp", "hit_thorn_crumble": "tendril"}


static func group(cue: String) -> String:
	if cue == "shield":
		return "block"
	if cue == "shield_break":
		return "break"
	if cue in ["salvo_tail", "hit_thorn_crumble"] or cue.begins_with("patter_"):
		return "follow"
	if cue == "hit" or cue.begins_with("hit_"):
		return "hit"
	if cue.begins_with("gun_") or (cue.begins_with("lance") or cue.begins_with("torp")) and not cue.ends_with("_charge"):
		return "fire"
	return ""


static func reference_band(cue: String, variant: String) -> int:
	var family := group(cue)
	var wid := str(REFERENCE.get(cue, ""))
	if family == "fire" and variant != "":
		wid = variant.get_slice(".", variant.get_slice_count(".") - 1)
	var force := Weight.fire(wid)
	if cue in ["hit_heavy", "shield_break"]:
		force = Weight.hit(force, Weight.Severity.HEAVY)
	return Weight.band(force)


static func bands(cue: String, variant: String) -> Array:
	# A named fire take belongs to one weapon. A shared base belongs to a rules kind.
	# Surface hits can be reached by any weapon at several severities.
	if group(cue) == "fire":
		if variant != "":
			return [reference_band(cue, variant)]
		return Weight.fire_bands_like(str(REFERENCE[cue]))
	return range(Weight.BAND_COUNT)


static func profile(cue: String, band: int) -> Dictionary:
	var target := float(FIRE_RMS_DB[band])
	var body := float(BODY_GAIN[band])
	if cue == "gun_glob" and band == 2:
		# Its shortest take runs out of true-peak headroom before it reaches this
		# band. Add weight underneath the transient, not more gain to its peak.
		body = 0.55
	match group(cue):
		"block":
			target -= 3.0
			body *= 0.45
		"break":
			# Even a light shot can collapse a shield. The break needs to read
			# above the firing ladder regardless of the attack that triggered it.
			target = -20.0 + float(band) * 0.3
		"follow":
			target -= 6.0
			body = 0.0
	return {"target": target, "body": body, "duration": BODY_TIME[band]}
