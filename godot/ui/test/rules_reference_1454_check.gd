# Issue 1454 REF-1: the in-game rules reference (How to play > Rules reference). Headless:
#   godot --headless --path godot --script res://ui/test/rules_reference_1454_check.gd
# 1. Built from the live tables: every gun in every live faction's weapon pool and every ship on its roster has a row, and
#    each row's numbers are the ones the rules port computes (Rules.derive, Rules.nameWeapons) for Mark I with no modules.
# 2. Never typed: change one table number in a rules instance and the page says the new number.
# 3. The page builds as Controls (each faction group folded behind a disclosure) with every text inside the Help caps.
extends SceneTree

const RR := preload("res://ui/theme/rules_reference.gd")
const Rules := preload("res://rules/rules.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

var fails := 0


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		fails += 1


static func _section(secs: Array, title: String) -> Dictionary:
	for s in secs:
		if str(s["title"]) == title: return s
	return {}


static func _rows(sec: Dictionary, group: String) -> Array:
	for g in sec.get("groups", []):
		if str(g["title"]) == group: return g["rows"]
	return []


func _init() -> void:
	var r: RefCounted = RR.rules()
	_check(r != null, "the rules tables load and verify")
	if r == null:
		quit(1)
		return
	var secs: Array = RR.sections(r)
	for t in ["To hit", "Terrain", "Movement", "Faction rules", "Weapons", "Ships"]:
		_check(not _section(secs, t).is_empty(), "the page has a %s section" % t)
	# 1. every gun and every ship, with the rules' own numbers
	var weapons := _section(secs, "Weapons")
	var ships := _section(secs, "Ships")
	var missing: Array = []
	var wrong: Array = []
	var counted := 0
	for fac in r.FACTIONS:
		var fname := str(r.FACTIONS[fac]["n"])
		var wrows := _rows(weapons, fname)
		for id in r.TB.FAC_WPOOL.get(fac, []):
			var w: Dictionary = r.mkWeapon(id, "F", {})
			r.nameWeapons(fac, [w])
			var row: Array = []
			for x in wrows:
				if str(x[0]) == str(w["n"]): row = x
			counted += 1
			if row.is_empty(): missing.append("%s %s" % [fac, id])
			elif str(row[1]) != "%d x %d" % [int(w["shots"]), int(w["dmg"])] or not str(row[2]).contains("aim %d" % int(w["acc"])):
				wrong.append("%s %s: %s" % [fac, id, row])
		var srows := _rows(ships, fname)
		for id in r.FACTIONS[fac].get("roster", []):
			var s: Dictionary = r.derive({"tpl": id, "uid": "", "mk": 1, "mods": [], "cap": {"perks": []}})
			var row: Array = []
			for x in srows:
				if str(x[0]) == str(r.HULLS[id]["n"]): row = x
			counted += 1
			if row.is_empty(): missing.append("%s %s" % [fac, id])
			elif not str(row[2]).begins_with("Hull %d," % int(s["maxHp"])) or not str(row[2]).contains("speed %d" % int(s["speed"])):
				wrong.append("%s %s: %s" % [fac, id, row[2]])
	_check(missing.is_empty() and counted > 40, "every live gun and ship has a row (%d checked; missing %s)" % [counted, missing])
	_check(wrong.is_empty(), "each row shows the rules' own Mark I numbers (%s)" % [wrong])
	var called := false
	for row in _section(secs, "To hit")["rows"]:
		if str(row[1]) == "-%d aim, +%d crit" % [int(r.TB.CALLED_SHOT["aim"]), int(r.TB.CALLED_SHOT["crit"])]: called = true
	_check(called, "the called shot row reads CALLED_SHOT")
	# 2. a changed table changes the page
	var r2: RefCounted = Rules.new()
	r2.load_tables(Rules.TABLES_PATH)
	r2.WPN["lance"]["dmg"] = 77.0
	r2.HULLS["penitent"]["hp"] = 999.0
	r2.TB.CALLED_SHOT["crit"] = 33.0
	var s2: Array = RR.sections(r2)
	var lance_row: Array = []
	for x in _rows(_section(s2, "Weapons"), str(r2.FACTIONS["voidsworn"]["n"])):
		if str(x[0]) == str(r2.wName("voidsworn", "lance")): lance_row = x
	var vigil_row: Array = []
	for x in _rows(_section(s2, "Ships"), str(r2.FACTIONS["voidsworn"]["n"])):
		if str(x[0]) == str(r2.HULLS["penitent"]["n"]): vigil_row = x
	var crit_row := false
	for row in _section(s2, "To hit")["rows"]:
		if str(row[1]).ends_with("+33 crit"): crit_row = true
	_check(not lance_row.is_empty() and str(lance_row[1]).ends_with("x 77") and not vigil_row.is_empty()
		and str(vigil_row[2]).begins_with("Hull 999,") and crit_row, "a changed table number shows on the page (gun, ship, called shot)")
	# 2b. no sentence repeats row after row (issue 1454 run 1b, Neon): within a section or a faction group each detail is
	# said once; a trait several guns share sits once in the group's lead
	var repeats: Array = []
	for sec in secs:
		if str(sec["title"]) == "Ships": continue   # each row is its own ship; two ships may share an ability by design
		var lists: Array = [sec["rows"]]
		for g in sec["groups"]: lists.append(g["rows"])
		for rows in lists:
			var seen := {}
			for row in rows:
				for sentence in str(row[2]).split(". ", false):
					var key := sentence.strip_edges().trim_suffix(".")
					if key == "" or key.begins_with("Point defense"): continue
					if seen.has(key): repeats.append("%s: %s" % [sec["title"], key.left(50)])
					seen[key] = true
	_check(repeats.is_empty(), "no detail sentence repeats inside a section or group (%s)" % [repeats])
	var sun_lead := ""
	for g in weapons["groups"]:
		if str(g["title"]) == str(r.FACTIONS["voidsworn"]["n"]): sun_lead = str(g.get("lead", ""))
	_check(sun_lead.contains(str(r.TB.WTRAITS["las"]["d"])), "a shared gun trait is stated once in the faction lead (%s)" % sun_lead)
	# 3. the Controls, inside the Help caps
	var box := VBoxContainer.new()
	RR.build(box, 1.0, true)
	var labels := box.find_children("*", "Label", true, false)
	var groups := 0
	for n in box.find_children("*", "VBoxContainer", true, false):
		if n.has_meta("rules_group"): groups += 1
	_check(labels.size() > 100 and groups == r.FACTIONS.size() * 3, "the page builds: %d labels, %d folded faction groups" % [labels.size(), groups])
	# each group's disclosure link sits right before it and the group indents its rows behind a rail
	var linked := 0
	for n in box.find_children("*", "VBoxContainer", true, false):
		if not n.has_meta("rules_group"): continue
		var link: Node = n.get_parent().get_child(n.get_index() - 1)
		if link is Button and link.has_meta("disclosure") and n is Kit.DisclosureBox and (n as Kit.DisclosureBox).indent > 0: linked += 1
	_check(linked == groups, "every faction group follows its disclosure link and is indented (%d of %d)" % [linked, groups])
	var over: Array = []
	for l in labels:
		var role := str((l as Label).get_meta("text_role", ""))
		if role == "" or role == "key": continue
		var cap: Array = Kit.text_cap("Help", role)
		if (l as Label).text.length() > int(cap[0]): over.append("%s: %s" % [role, (l as Label).text.left(40)])
	_check(over.is_empty(), "every text block fits its Help role cap (%s)" % [over])
	box.free()
	print("rules_reference_1454: %d failed" % fails)
	quit(1 if fails > 0 else 0)
