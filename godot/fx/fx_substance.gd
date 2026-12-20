extends RefCounted
# Issue 4154: the one answer to "what is this hull made of, and what does a hit throw off it". Every weapon recipe used to
# ask "is it metal?" and give three factions one answer. Now each faction has its own row in data/impact_substances.json:
# forged iron, scrap, machined steel, crystal, obsidian and living tissue.

const PATH := "res://fx/data/impact_substances.json"
const FALLBACK := "sunward"   # a bench hit with no ship behind it

static var _rows := {}   # faction -> its row, with "id" (the substance) added


static func clear_static() -> void:
	_rows = {}


static func _load() -> void:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not raw is Dictionary:
		push_error("fx_substance: cannot read " + PATH)
		return
	for id: String in raw:
		if not raw[id] is Dictionary:
			continue
		var row: Dictionary = raw[id]
		row["id"] = id
		var response: Dictionary = row["response"]
		response["gas_kind"] = int(response["gas_kind"])
		var motes: Dictionary = row["motes"]
		var tint: Variant = motes["tint"]
		motes["tint"] = Color(tint[0], tint[1], tint[2]) if tint is Array else Color.TRANSPARENT
		_rows[str(row["faction"])] = row


static func of(faction: String) -> Dictionary:
	if _rows.is_empty():
		_load()
	return _rows.get(faction, _rows.get(FALLBACK, {}))


static func factions() -> Array:
	if _rows.is_empty():
		_load()
	return _rows.keys()


static func response(faction: String) -> Dictionary:
	return of(faction)["response"]


static func motes(faction: String) -> Dictionary:
	return of(faction)["motes"]


# The faction's baked splinter card, or "" for Sunward, whose droplets are the shared layer pilot.
static func card(faction: String) -> String:
	return str(motes(faction)["card"])
