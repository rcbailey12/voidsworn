extends RefCounted
## Shared presentation weight (RULEBOOK 6.9b). No audio or visual units here.
## Use weapon id, not the display name or the sound/FX family. Keep one
## shot's weight separate from the weight of the full salvo envelope.

enum Severity { GRAZE, SOLID, HEAVY, KILL }

const TABLES := "res://rules/data/tables.json"
const TYPE_FORCE := {"flak": -1.0, "sq": 0.0, "battery": 0.0, "bio": 1.0, "gauss": 2.0, "lance": 3.0, "torp": 4.0}
const ROLE_FORCE := {"defense": -1.5, "interceptor": -1.0, "bomber": 2.0, "disruptor": 1.0, "ordnance": 2.0, "signature": 3.0, "heavy_battery": 3.0, "line": 0.0}
const HIT_FORCE := {Severity.GRAZE: 0.32, Severity.SOLID: 1.0, Severity.HEAVY: 1.50, Severity.KILL: 2.10}
const HEAVY_DAMAGE := 26.0
const FALLBACK_FORCE := 11.0
const SALVO_STEP := 1.25
const BAND_STARTS := [6.0, 10.0, 15.0, 23.0, 42.0]  # heavy batteries and rockets stay below the next tier
const BAND_COUNT := 6

static var _weapons: Dictionary = {}
static var _salvos: Dictionary = {}
static var _weapon_types: Dictionary = {}
static var _type_bands: Dictionary = {}


static func role(w: Dictionary) -> String:
	match str(w.get("k", "")):
		"flak": return "defense"
		"sq": return "bomber" if w.has("pierce") else "interceptor"
		"torp": return "ordnance"
		"battery":
			if float(w["dmg"]) >= 7.0 and int(w["r"]) >= 5 and int(w.get("crit", 0)) >= 6:
				return "heavy_battery"
		"lance":
			if w.has("ion"):
				return "disruptor"
			if int(w.get("cd", 0)) > 0:
				return "signature"
	return "line"


static func for_weapon(w: Dictionary) -> float:
	return maxf(1.0, float(w["dmg"])
		+ float(TYPE_FORCE.get(w["k"], 0.0)) + float(ROLE_FORCE[role(w)]))


static func _load() -> void:
	if not _weapons.is_empty():
		return
	# k, dmg, shots and the role flags need no conversion of the encoded rules floats.
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TABLES))
	for id in data["tables"]["W"]:
		var row: Dictionary = data["tables"]["W"][id]
		var force := for_weapon(row)
		var kind: String = row["k"]
		_weapons[id] = force
		_salvos[id] = force + SALVO_STEP * maxi(0, int(row["shots"]) - 1)
		_weapon_types[id] = kind
		var bands: Dictionary = _type_bands.get_or_add(kind, {})
		bands[band(force)] = true


static func fire(wid: String) -> float:
	_load()
	return float(_weapons.get(wid, FALLBACK_FORCE))


static func salvo(wid: String) -> float:
	_load()
	return float(_salvos.get(wid, FALLBACK_FORCE))


static func fire_bands_like(wid: String) -> Array:
	_load()
	var bands: Array = _type_bands.get(_weapon_types.get(wid, ""), {}).keys()
	bands.sort()
	return bands


static func hit(force: float, severity: Severity) -> float:
	return force * float(HIT_FORCE[severity])


static func severity(result: Dictionary, glance := false, fatal := false) -> Severity:
	if fatal or bool(result.get("killed", false)):
		return Severity.KILL
	if bool(result.get("crit", false)) or float(result.get("hull", 0.0)) + float(result.get("shield", 0.0)) >= HEAVY_DAMAGE:
		return Severity.HEAVY
	return Severity.GRAZE if glance else Severity.SOLID


static func has_heavy_contact(tier: Severity) -> bool:
	return tier >= Severity.HEAVY


static func band(force: float) -> int:
	for i in BAND_STARTS.size():
		if force < BAND_STARTS[i]:
			return i
	return BAND_COUNT - 1
