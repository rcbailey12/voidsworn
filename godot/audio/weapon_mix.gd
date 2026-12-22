extends RefCounted
## Sound side of the shared weight scale. A dark body from a recorded keeper
## sits under the original attack. Only that body is shortened or extended.

const Weight := preload("res://fx/weapon_weight.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const BODY_SET := "boom_small_metal"
# R590: these two tables keep the old faction ids (stems), like the cue names and variants they pair with; body_set looks a
# game id up through FactionIds.stem().
const BODY_BY_FACTION := {"chorus": "weapon_body_organic_waveh", "ithar": "weapon_body_crystal_waveh",
	"deathless": "weapon_body_obsidian_waveh"}
# Wave 4A/4B (#4260, #3549): per-band RMS parity trim (dB) at runtime BODY_RATE (0.50) and BODY_TIME/BODY_FADE
# envelope so non-metal weapon bodies match boom_small_metal within +/-0.05 dB across all 6 weight bands.
const BODY_GAIN_DB := {"weapon_body_organic_waveh": [-16.84, -5.76, -3.32, -1.58, 0.29, 0.74], "weapon_body_crystal_waveh": [-17.29, -5.39, -2.29, -0.08, 1.98, 2.43], "weapon_body_obsidian_waveh": [-6.15, -3.79, -0.87, 1.39, 3.45, 3.89]}
const BODY_FACTION_BY_CUE := {"hit_wet": "chorus", "hit_glass": "ithar", "hit_obsidian": "deathless",
	"torp_sac": "chorus", "lance_choir": "ithar"}
const BODY_RATE := 0.50
# Issue 3549 (#013): 0 ms delay gives true zero-latency transient fusion matching _start_voice().
const BODY_DELAY := 0.0
const BODY_FADE := 0.08
# Issue 3549 (#013): lifted combat ladder with clean +1.2 dB steps and preserved weight escalation (RYANS_BAR line 13).
const FIRE_RMS_DB := [-28.5, -27.3, -26.1, -24.9, -23.7, -19.7]
const BODY_GAIN := [0.08, 0.15, 0.22, 0.30, 0.40, 0.56]
const BODY_TIME := [0.11, 0.15, 0.20, 0.27, 0.38, 0.56]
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
	if cue in ["salvo_tail", "hit_thorn_crumble", "hit_debris_settle"] or cue.begins_with("patter_"):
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
		if variant != "" or cue == "lance_choir":
			return [reference_band(cue, variant)]
		return Weight.fire_bands_like(str(REFERENCE[cue]))
	return range(Weight.BAND_COUNT)


static func body_set(cue: String, variant: String, faction: String) -> String:
	# Named fire belongs to its shooter. A named contact variant describes its surface,
	# except an acid weapon variant, which can hit any material.
	var kind := group(cue)
	if BODY_FACTION_BY_CUE.has(cue):
		faction = BODY_FACTION_BY_CUE[cue]
	elif kind == "fire" and variant.contains("."):
		faction = variant.get_slice(".", 0)
	elif kind in ["hit", "block", "break"] and variant != "" and not variant.contains("."):
		faction = variant
	return BODY_BY_FACTION.get(FactionIds.stem(faction), BODY_SET)


static func body_gain_scale(bset: String, band: int = 2) -> float:
	var row = BODY_GAIN_DB.get(bset)
	if row is Array and band >= 0 and band < (row as Array).size():
		return db_to_linear(float(row[band]))
	return 1.0


static func body_sets(cue: String, variant: String) -> Array:
	var kind := group(cue)
	if BODY_FACTION_BY_CUE.has(cue) or (kind == "fire" and variant.contains(".")) \
			or (kind in ["hit", "block", "break"] and variant != "" and not variant.contains(".")):
		return [body_set(cue, variant, "")]
	return [BODY_SET] + BODY_BY_FACTION.values()


static func profile(cue: String, band: int) -> Dictionary:
	var target := float(FIRE_RMS_DB[band])
	var body := float(BODY_GAIN[band])
	if cue in ["gun_glob", "gun_tracer"] and band <= 2:
		# High-crest base takes run out of true-peak headroom before reaching their band target.
		# Add graduated weight underneath the transient, not more gain to its peak.
		body = maxf(body, [0.40, 0.70, 0.85][band])
	elif cue == "torp_sac" and band >= 4:
		body = maxf(body, 0.55 if band == 4 else 0.78)
	match group(cue):
		"block":
			target -= 3.0
			body *= 0.45
		"break":
			# Even a light shot can collapse a shield. The break needs to read
			# above the firing ladder regardless of the attack that triggered it.
			target = -18.3 + float(band) * 0.3
		"follow":
			target -= 6.0
			body = 0.0
	# These have a brief, high crest. Preserve the attack and leave peak headroom.
	if cue == "hit_glance":
		target -= 2.0
	return {"target": target, "body": body, "duration": BODY_TIME[band]}
