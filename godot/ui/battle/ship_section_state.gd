extends RefCounted
## Projects the battle's own section and offline system state for both plate and KEEL.

const KEYS := ["prow", "mid", "eng"]
const NAMES := ["Prow", "Mid", "Engines"]
const CELLS := ["PROW", "MID", "ENG"]
const Words := preload("res://rules/words.gd")   # hull_text: the hull figure every screen prints


static func read(unit: Dictionary, just_lost := "") -> Array[Dictionary]:
	var sections: Array[Dictionary] = []
	var source = unit.get("sec")
	if not source is Dictionary:
		return sections   # Wings have hull but no ship sections.
	for i in KEYS.size():
		var part: Dictionary = source[KEYS[i]]
		var impact: bool = just_lost == KEYS[i]
		var fraction := 0.0 if impact else clampf(float(part["hp"]) / maxf(1.0, float(part["max"])), 0.0, 1.0)
		var lost := impact or bool(part.get("broken", false))
		var disabled_systems := PackedStringArray()
		var short := ""
		if lost:
			# The current view exposes actual offline slots, not a separate disabled_systems field.
			# Count permanent section outages only, not a reload or temporary critical hit.
			for w in unit["weapons"]:
				if not impact and (w.get("off") == null or int(w["off"]) < 99):
					continue
				if not ((i == 0 and w["arc"] == "F") or (i == 1 and w["arc"] in ["P", "S"])):
					continue
				if short.is_empty():
					short = {"lance": "LANCE", "torp": "TORP", "torpedo": "TORP", "missile": "MISSILE"}.get(w["kind"], "GUN")
				disabled_systems.append(str(w["name"]) if w.get("name") != null else str(w["kind"]).capitalize())
			if i == 1 and (impact or unit["shieldOff"]) and float(unit["shMax"]) > 0.0:
				disabled_systems.append("shield generator")
				if short.is_empty():
					short = "SHLD GEN"
			if not short.is_empty():
				var extra := disabled_systems.size() - 1
				short += " +%d OFF" % extra if extra > 0 else " OFF"
		var line := ""
		if lost:
			if i == 2:
				# The rules leave steerage speed and one turn. Do not claim thrust is zero.
				disabled_systems.append("full thrust")
				disabled_systems.append("evasion")
				short = "ENG HIT"   # issue 4054 B2: the section is ENG everywhere (plate cell, card, log)
				line = "Engines lost: full thrust and evasion disabled."
			elif not disabled_systems.is_empty():
				line = "%s lost: %s disabled." % [NAMES[i], ", ".join(disabled_systems)]
			else:
				short = CELLS[i] + " LOST"
				line = "%s lost." % NAMES[i]
		sections.append({"fraction": fraction, "lost": lost, "cell": short if lost else CELLS[i], "label": CELLS[i],
			"disabled_systems": disabled_systems, "loss": line,
			"hp": 0 if impact else int(round(float(part["hp"]))), "max": int(round(float(part["max"]))),
			"pool": 0 if lost else ceili(float(part["hp"]))})
	return to_total(sections, unit.get("hp"), unit.get("maxHp")) if just_lost == "" else sections


## Issue 4302: the section figures always add up to the hull figure printed beside them (never 49 + 40 + 0 beside 88).
## The rules round each section alone, and damage past a broken section reaches only the hull, so the three can drift.
## Each standing section shows its share of the hull that is left, by largest remainder; a lost one stays 0. "pool" keeps
## the damage that section itself still takes to break. hull and hull_max: the raw values, or null to leave a list alone.
static func to_total(sections: Array, hull: Variant, hull_max: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.assign(sections)
	if hull == null or hull_max == null or not out.all(func(part: Dictionary) -> bool: return part.has("hp") and part.has("max")):
		return out
	var now := PackedFloat64Array()
	var top := PackedFloat64Array()
	var standing := PackedFloat64Array()
	for part in out:
		var lost := bool(part.get("lost", false))
		now.append(0.0 if lost else float(part["hp"]))
		top.append(float(part["max"]))
		standing.append(0.0 if lost else float(part["max"]))
	# On the last hull points every standing section can round to 0. The hull left is then shared by their size, so a ship
	# at 1/135 never reads 0 + 0 + 0.
	var bare := range(now.size()).all(func(i: int) -> bool: return now[i] <= 0.0)
	var hp := share(standing if bare else now, int(Words.hull_text(hull)))
	var most := share(top, int(Words.hull_text(hull_max)))
	for i in out.size():
		out[i] = out[i].duplicate()
		out[i]["hp"] = hp[i]
		out[i]["max"] = maxi(most[i], hp[i])
	return out


## Whole shares of total in proportion to weights, adding up to it exactly: the floors first, then one each to the largest
## remainders. A weight over zero never shows 0 while there is enough to go round. All-zero weights share nothing.
static func share(weights: PackedFloat64Array, total: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(weights.size())
	var sum := 0.0
	var live := 0
	for w in weights:
		sum += maxf(w, 0.0)
		live += 1 if w > 0.0 else 0
	if sum <= 0.0 or total <= 0:
		return out
	var rest := PackedFloat64Array()
	var left := total
	for i in weights.size():
		var part := maxf(weights[i], 0.0) * float(total) / sum
		out[i] = floori(part + 1e-9)
		if out[i] == 0 and weights[i] > 0.0 and total >= live:
			out[i] = 1
		rest.append(part - float(out[i]) if weights[i] > 0.0 else -INF)
		left -= out[i]
	while left != 0:
		var step := 1 if left > 0 else -1
		var best := -1
		for i in out.size():
			if weights[i] <= 0.0 or (step < 0 and out[i] <= 1):
				continue
			if best < 0 or (rest[i] - rest[best]) * float(step) > 0.0:
				best = i
		if best < 0:
			break
		out[best] += step
		rest[best] -= float(step)
		left -= step
	return out


static func losses(sections: Array[Dictionary]) -> PackedStringArray:
	var lines := PackedStringArray()
	for part in sections:
		if not part["loss"].is_empty():
			lines.append(part["loss"])
	return lines
