extends RefCounted
# Issue 1454 part REF-1: the in-game rules reference. Every number on the page is read from the live rules tables
# (res://rules/data/tables.json) through the rules port itself (Rules.derive, Rules.nameWeapons, the same calls a battle
# makes), never typed here. The page sits in How to play under "Rules reference". It uses the shared orders kit roles
# (screen "Help"); the Tier 3 Settings and utility pass (issue 3808 kit) restyles it with the rest of the utility screens.

const Rules := preload("res://rules/rules.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")

const TOPIC := "Rules reference"

static var _rules: RefCounted = null


static func clear_static() -> void:
	_rules = null


# One verified rules instance with no run loaded, so every ship and gun reads at Mark I with no modules, perks or relics.
static func rules() -> RefCounted:
	if _rules == null:
		var r: RefCounted = Rules.new()
		if str(r.load_tables(Rules.TABLES_PATH)) != "":
			return null
		_rules = r
	return _rules


static func _n(v: Variant) -> String:
	var f := float(v)
	return str(int(f)) if is_equal_approx(f, roundf(f)) else str(snappedf(f, 0.1))


static func _pct(v: Variant) -> String:
	return str(int(roundf(float(v) * 100.0))) + "%"


static func _signed(v: Variant) -> String:
	var f := float(v)
	return ("+" if f > 0.0 else "-" if f < 0.0 else "") + _n(absf(f))


# A weapon as the battle sees it at Mark I: faction name, faction trait applied.
static func weapon(r: RefCounted, fac: String, id: String) -> Dictionary:
	var w: Dictionary = r.mkWeapon(id, "F", {})
	r.nameWeapons(fac, [w])
	return w


static func weapon_value(w: Dictionary) -> String:
	return "%s x %s" % [_n(w["shots"]), _n(w["dmg"])]


static func weapon_detail(r: RefCounted, w: Dictionary) -> String:
	var tb: Dictionary = r.TB
	var parts: Array[String] = []
	parts.append(str(tb.KIND_NAME.get(str(w["k"]), str(w["k"]))))
	if float(w["opt"]) < float(w["r"]):
		parts.append("range %s, best %s" % [_n(w["r"]), _n(w["opt"])])
	else:
		parts.append("range %s" % _n(w["r"]))
	var aim := "aim %s" % _n(w["acc"])
	if float(w["fall"]) > 0.0 and float(w["opt"]) < float(w["r"]):
		aim += ", -%s a hex past best" % _n(w["fall"])
	parts.append(aim)
	if float(w.get("crit", 0)) > 0.0:
		parts.append("crit %s%%" % _n(w["crit"]))
	if float(w.get("pierce", 0)) > 0.0:
		parts.append("%s goes through shields" % _pct(w["pierce"]))
	if float(w.get("ion", 0)) > 0.0:
		parts.append("x%s damage to shields" % _n(w["ion"]))
	if float(w.get("cd", 0)) > 0.0:
		parts.append("reloads %s rounds" % _n(w["cd"]))
	if float(w.get("vsSq", 0)) > 0.0:
		parts.append("x%s against squadrons" % _n(w["vsSq"]))
	if float(w.get("vsCap", 0)) > 0.0:
		parts.append("x%s against ships" % _n(w["vsCap"]))
	if float(w.get("evMult", 0)) > 0.0:
		parts.append("target evasion counts x%s" % _n(w["evMult"]))
	var text := str(parts[0]) + ": " + ", ".join(parts.slice(1)) + "."
	var tk := str(w.get("trait", ""))
	if tk != "" and tb.WTRAITS.has(tk):
		text += " Trait, already counted: " + str(tb.WTRAITS[tk]["d"]) + "."
	return text


static func _arc_word(r: RefCounted, arc: String) -> String:
	return str(r.ARC_NAME.get(arc, arc)).get_slice("(", 0).strip_edges().to_lower()


static func ship(r: RefCounted, id: String) -> Dictionary:
	return r.derive({"tpl": id, "uid": "", "mk": 1, "mods": [], "cap": {"perks": []}})


static func ship_detail(r: RefCounted, id: String) -> String:
	var t: Dictionary = r.HULLS[id]
	var s := ship(r, id)
	var parts: Array[String] = ["Hull %s" % _n(s["maxHp"])]
	if float(s["shMax"]) > 0.0:
		parts.append("shields %s (+%s a turn)" % [_n(s["shMax"]), _n(s["regen"])])
	else:
		parts.append("no shields")
	parts.append("armour %s" % _pct(s["armor"]))
	parts.append("speed %s" % _n(s["speed"]))
	parts.append("turns %s" % _n(s["turns"]))
	parts.append("evasion %s" % _n(s["ev"]))
	var guns: Array[String] = []
	for w in s["weapons"]:
		guns.append("%s (%s)" % [str(w["n"]), _arc_word(r, str(w["arc"]))])
	if not guns.is_empty():
		parts.append("guns: " + ", ".join(guns))
	var ab := str(t.get("ab", ""))
	if ab != "" and r.ABILITIES.has(ab):
		parts.append("ability: " + str(r.ABILITIES[ab]["n"]))
	return ", ".join(parts)


# The page as data, so a check can read it without building any Control:
# [{"title", "lead", "rows": [[label, value, detail]], "groups": [{"title", "rows"}]}]
static func sections(r: RefCounted = null) -> Array:
	if r == null: r = rules()
	if r == null: return []
	var tb: Dictionary = r.TB
	var out: Array = []
	var mb: Dictionary = r.MOVE_BASE
	var cs: Dictionary = tb.CALLED_SHOT
	out.append({"title": "To hit", "lead": "Each gun starts from its aim number, then these change it.", "rows": [
		["Target's evasion", "minus its evasion", "Each ship's evasion is listed under Ships."],
		["Ship did not move", "%s aim against it" % _signed(mb["still"]), ""],
		["Ship moved %s+ hexes" % _n(mb["evadeAt"]), "%s to hit it" % _signed(-float(mb["evade"])), ""],
		["Called shot (pick a section)", "%s aim, %s crit" % [_signed(-float(cs["aim"])), _signed(cs["crit"])], ""],
		["Flank guns after moving 2+ hexes", "+%s damage" % _pct(mb["rake"]), "Port and starboard mounts only. Some factions change this: see Faction rules."],
	], "groups": []})
	var terrain_rows: Array = []
	for key in tb.TERRAIN_INFO:
		var ti: Dictionary = tb.TERRAIN_INFO[key]
		terrain_rows.append([str(ti["n"]), "", str(ti.get("fx", ""))])
	out.append({"title": "Terrain", "lead": "", "rows": terrain_rows, "groups": []})
	out.append({"title": "Movement", "lead": "Moving one hex forward costs 1. Turning 60 degrees costs 1 and uses a turn.", "rows": [
		["Sideslip one hex", "%s movement" % _n(mb["slip"]), ""],
		["Back off one hex", "%s movement" % _n(mb["rev"]), ""],
		["Pass over or under a ship, rock or wreck", "+%s movement" % _n(mb["over"]), ""],
	], "groups": []})
	var fac_groups: Array = []
	var weapon_groups: Array = []
	var ship_groups: Array = []
	for fac in r.FACTIONS:
		var f: Dictionary = r.FACTIONS[fac]
		var name := str(f["n"])
		var rules_rows: Array = []
		if tb.FAC_RULES.has(fac):
			rules_rows.append([str(tb.FAC_RULES[fac]["n"]), "", str(tb.FAC_RULES[fac]["d"])])
		if r.MOVE_RULES.has(fac):
			rules_rows.append([str(r.MOVE_RULES[fac]["n"]), "", str(r.MOVE_RULES[fac]["d"])])
		fac_groups.append({"title": name, "rows": rules_rows})
		var wrows: Array = []
		for id in tb.FAC_WPOOL.get(fac, []):
			if not r.WPN.has(id): continue
			var w := weapon(r, fac, str(id))
			wrows.append([str(w["n"]), weapon_value(w), weapon_detail(r, w)])
		weapon_groups.append({"title": name, "rows": wrows})
		var srows: Array = []
		for id in f.get("roster", []):
			if not r.HULLS.has(id): continue
			var t: Dictionary = r.HULLS[id]
			srows.append([str(t["n"]), str(tb.CLS_NAME.get(str(t["cls"]), str(t["cls"]))), ship_detail(r, str(id))])
		ship_groups.append({"title": name, "rows": srows})
	out.append({"title": "Faction rules", "lead": "", "rows": [], "groups": fac_groups})
	out.append({"title": "Weapons", "lead": "Shots x damage per shot, at Mark I with no modules.", "rows": [], "groups": weapon_groups})
	out.append({"title": "Ships", "lead": "Each faction's line at Mark I with no modules or perks.", "rows": [], "groups": ship_groups})
	return out


static func _row(parent: Control, row: Array, k: float) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", Kit.px(12, k))
	var l := Kit.role_label(str(row[0]), "Help", "label", k, GS.TEXT)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	if str(row[1]) != "":
		var v := Kit.role_label(str(row[1]), "Help", "key", k, GS.TEXT, Kit.mono_font())
		v.autowrap_mode = TextServer.AUTOWRAP_OFF
		h.add_child(v)
	parent.add_child(h)
	if str(row[2]) != "":
		Kit.append_text(parent, str(row[2]), "Help", "detail", k)


# Builds the page into parent (the How to play text column). Faction groups fold behind a disclosure each so the page
# stays short; open_all unfolds them (the picture job and the check).
static func build(parent: VBoxContainer, k: float, open_all := false) -> void:
	var secs := sections()
	if secs.is_empty():
		Kit.append_text(parent, "The rules tables could not be read.", "Help", "body", k)
		return
	Kit.append_text(parent, "Every number here comes from the game's own rules tables.", "Help", "body", k)
	for sec in secs:
		parent.add_child(Kit.section(str(sec["title"]), k))
		if str(sec["lead"]) != "":
			Kit.append_text(parent, str(sec["lead"]), "Help", "detail", k)
		for row in sec["rows"]:
			_row(parent, row, k)
		for g in sec["groups"]:
			var box := Kit.disclosure(parent, str(g["title"]), "Help", k)
			box.set_meta("rules_group", str(sec["title"]) + "/" + str(g["title"]))
			for row in g["rows"]:
				_row(box, row, k)
			if open_all:
				box.show()
