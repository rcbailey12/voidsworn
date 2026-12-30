# Issue 1454 REF-1: the in-game rules reference (How to play > Rules reference). Headless:
#   godot --headless --path godot --script res://ui/test/rules_reference_1454_check.gd
# 1. Built from the live tables: every gun in every live faction's weapon pool and every ship on its roster has a row, and
#    each row's numbers are the ones the rules port computes (Rules.derive, Rules.nameWeapons) for Mark I with no modules.
# 2. Never typed: change one table number in a rules instance and the page says the new number.
# 2c. Issue 1454 run 2 (Astra finding 3): the move-through row names an enemy ship (rules.gd reach charges MOVE_BASE.over only
#    for an enemy ship, rock or wreck) and the To hit section carries R560's near-range cost from RANGE_STEP, with a worked
#    example recomputed here and by the rules' nearRangeCost; both follow a changed table.
# 2d. Issue 1454 run 2 item 4: the Terrain and Movement rows agree. The kinds the movement rule lets a ship cross (rules.gd
#    reach: rock and hulk) say so with MOVE_BASE.over in their words and never "Blocks movement"; the other blockers still
#    say they block movement; every blocker blocks line of fire. Which kinds may be crossed is found by moving a ship at each.
# 3. The page builds as Controls (each faction group folded behind a disclosure) with every text inside the Help caps.
extends SceneTree

const RR := preload("res://ui/theme/rules_reference.gd")
const HD := preload("res://ui/theme/help_diagrams.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")
const Rules := preload("res://rules/rules.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const API := preload("res://rules/battle_api.gd")

var fails := 0
const CROSSABLE := ["rock", "hulk"]   # what a ship may cross for MOVE_BASE.over; _crossing_faults holds the rules to it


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


# The To hit near-range rows: the first from RANGE_STEP with its example at best range recomputed by hand
# (aim - (best - 1) x step) and by the rules' nearRangeCost; the second one hex past best range, where the near cost stays
# capped and the falloff is added (Artoo on PR 3875): by hand aim - (best - 1) x step - fall, by the rules nearRangeCost
# plus the over x fall term of _hitChance_raw.
static func _near_ok(r: RefCounted, secs: Array) -> bool:
	var step := float(r.TB.RANGE_STEP)
	var w: Dictionary = RR.weapon(r, RR.NEAR_EXAMPLE[0], RR.NEAR_EXAMPLE[1])
	var best := int(w["opt"])
	var by_hand := float(w["acc"]) - float(best - 1) * step
	var by_rules := float(w["acc"]) - float(r.nearRangeCost({"fx": {}}, w, best))
	if not is_equal_approx(by_hand, by_rules) or best < 2 or best + 1 > int(w["r"]) or float(w["fall"]) <= 0.0: return false
	var far_hand := by_hand - float(w["fall"])
	var far_rules := float(w["acc"]) - float(r.nearRangeCost({"fx": {}}, w, best + 1)) - maxf(0.0, best + 1 - float(w["opt"])) * float(w["fall"])
	if not is_equal_approx(far_hand, far_rules) or not is_equal_approx(r.nearRangeCost({"fx": {}}, w, best + 1), r.nearRangeCost({"fx": {}}, w, best)):
		return false
	var near_row := false
	var far_row := false
	for row in _section(secs, "To hit")["rows"]:
		if str(row[0]) == "From 2 hexes to best range" and str(row[1]) == "-%s aim a hex" % RR._n(step) \
				and str(row[2]).contains("%s, aim %d, best %d" % [w["n"], int(w["acc"]), best]) \
				and str(row[2]).contains("= %s at %d hexes" % [RR._n(by_hand), best]):
			near_row = true
		if str(row[0]) == "Past best range" and str(row[2]).contains("falloff comes on top") \
				and str(row[2]).contains("%s at %d hexes: %s - %s = %s." % [w["n"], best + 1, RR._n(by_hand), RR._n(w["fall"]), RR._n(far_hand)]):
			far_row = true
	return near_row and far_row


# Where the move rules disagree with CROSSABLE. One cruiser that cannot turn faces one hex of each blocking kind. Straight
# over it is two steps plus MOVE_BASE.over; round it by two slips is dearer, so the price of the far side tells which it did.
static func _crossing_faults() -> Array:
	var api := API.new()
	var error: String = api.load_rules()
	if error != "": return [error]
	api.new_battle_scenario({"seed": 1454, "admiral": "vex", "fleet": ["penitent"], "fac": "sunward", "enemies": ["penitent"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	var r: RefCounted = api.R
	var ship: Dictionary = r.caps("player")[0]
	var ahead: Array = r.DIRS[0]
	ship.merge({"q": 6.0, "r": 8.0, "facing": 0, "turnsLeft": 0}, true)
	r.caps("enemy")[0].merge({"q": 14.0, "r": 8.0}, true)
	r.SOLID = null
	var at: String = r.hkey(6 + ahead[0], 8 + ahead[1])
	var beyond: String = r.hkey(6 + 2 * ahead[0], 8 + 2 * ahead[1])
	var over := float(r.moveRules(ship)["over"])
	var round_it := 2.0 * float(r.moveRules(ship)["slip"]) + 1.0
	var faults := []
	if over <= 0.0 or 2.0 + over >= round_it: faults.append("the test ship pays %s to cross, too near the %s way round" % [over, round_it])
	r.B["terrain"] = {}
	if _reach_cost(r, ship, 12, beyond) != 2.0: faults.append("an open lane should cost 2")
	for kind: String in r.TB.BLOCKING:
		if not r.jt(r.TB.BLOCKING[kind]): continue   # the table itself, so a rule that forgets a kind is caught
		r.B["terrain"] = {at: kind}
		var cross: bool = kind in CROSSABLE
		var cost := _reach_cost(r, ship, 12, beyond)
		if cost != (2.0 + over if cross else round_it): faults.append("%s: the far side costs %s" % [kind, cost])
		if _reach_cost(r, ship, 2.0 + over, beyond) != (2.0 + over if cross else INF): faults.append("%s: wrong with just enough movement to cross" % kind)
		if _reach_cost(r, ship, 1.0 + over, beyond) != INF: faults.append("%s: crossed without paying" % kind)
		ship["mp"] = 12
		var reach: Dictionary = r.computeReach(ship)
		if reach.map.has(at) or reach.states.any(func(s: Dictionary) -> bool: return r.hkey(s.q, s.r) == at): faults.append("%s: a move ends on it" % kind)
		var flown: bool = reach.states.any(func(s: Dictionary) -> bool: return s.path.any(func(step: Dictionary) -> bool: return r.hkey(step.q, step.r) == at))
		if flown != cross: faults.append("%s: %s" % [kind, "a route flies through it" if flown else "no route flies through it"])
	return faults


# The least movement that takes the ship to a hex, INF if it cannot get there.
static func _reach_cost(r: RefCounted, ship: Dictionary, mp: float, hex: String) -> float:
	ship["mp"] = mp
	var found = r.computeReach(ship).map.get(hex)
	return INF if found == null else float(found.cost)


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
	# 2c. pass-over wording and the R560 near-range line
	var over_row: Array = []
	for row in _section(secs, "Movement")["rows"]:
		if str(row[0]).begins_with("Move through"): over_row = row
	_check(not over_row.is_empty() and str(over_row[0]).contains("an enemy ship") and str(over_row[1]) == "+%d movement" % int(r.MOVE_BASE["over"]),
		"the move-through row says an enemy ship and reads MOVE_BASE.over (%s)" % [over_row])
	_check(_near_ok(r, secs), "the near-range row reads RANGE_STEP and its worked examples at and past best range match the rules")
	var ex: Dictionary = RR.near_range_example(r)
	var ex1: Dictionary = RR.near_range_example(r, 1)
	print("      worked examples: %s aim %d, best %d: %d at %d hexes, %d at %d hexes" % [ex["name"], int(ex["acc"]), int(ex["best"]), int(ex["aim"]), int(ex["best"]), int(ex1["aim"]), int(ex1["d"])])
	# 2d. Terrain and Movement agree
	var faults := _crossing_faults()
	_check(faults.is_empty(), "a ship crosses only %s, for the extra movement, and never stops on one (update CROSSABLE here if not) (%s)" % [CROSSABLE, faults])
	var terr_bad: Array = []
	var over_words := "%s extra movement point" % RR._n(r.MOVE_BASE["over"])
	for k in r.TB.TERRAIN_INFO:
		if not r.TB.BLOCKING.has(k): continue
		var fx := str(r.TB.TERRAIN_INFO[k]["fx"])
		var name := str(r.TB.TERRAIN_INFO[k]["n"])
		var row_fx := ""
		for row in _section(secs, "Terrain")["rows"]:
			if (", " + str(row[0]) + ",").contains(", " + name + ","): row_fx = str(row[2])
		var crossable: bool = k in CROSSABLE
		var ok := row_fx == fx and fx.contains("line of fire") and (fx.contains(over_words) and not fx.contains("Blocks movement") if crossable else fx.contains("Blocks movement"))
		if not ok: terr_bad.append("%s: %s" % [k, fx])
	var move_row := ""
	for row in _section(secs, "Movement")["rows"]:
		if str(row[0]).begins_with("Move through"): move_row = str(row[0])
	for k in CROSSABLE:
		if not move_row.contains(str(r.TB.TERRAIN_INFO[k].get("one", k)).replace("asteroid", "rock")): terr_bad.append("Movement row misses " + k)
	_check(terr_bad.is_empty(), "the Terrain rows say what the movement rule does: cross asteroids and wrecks for %s, stations and planets block (%s)" % [over_words, terr_bad])
	# 2. a changed table changes the page
	var r2: RefCounted = Rules.new()
	r2.load_tables(Rules.TABLES_PATH)
	r2.WPN["lance"]["dmg"] = 77.0
	r2.HULLS["penitent"]["hp"] = 999.0
	r2.TB.CALLED_SHOT["crit"] = 33.0
	r2.TB.RANGE_STEP = 3.0
	r2.MOVE_BASE["over"] = 4.0
	var s2: Array = RR.sections(r2)
	var lance_row: Array = []
	for x in _rows(_section(s2, "Weapons"), str(r2.FACTIONS["sunward"]["n"])):
		if str(x[0]) == str(r2.wName("sunward", "lance")): lance_row = x
	var vigil_row: Array = []
	for x in _rows(_section(s2, "Ships"), str(r2.FACTIONS["sunward"]["n"])):
		if str(x[0]) == str(r2.HULLS["penitent"]["n"]): vigil_row = x
	var crit_row := false
	for row in _section(s2, "To hit")["rows"]:
		if str(row[1]).ends_with("+33 crit"): crit_row = true
	_check(not lance_row.is_empty() and str(lance_row[1]).ends_with("x 77") and not vigil_row.is_empty()
		and str(vigil_row[2]).begins_with("Hull 999,") and crit_row, "a changed table number shows on the page (gun, ship, called shot)")
	var over2 := false
	for row in _section(s2, "Movement")["rows"]:
		if str(row[0]).begins_with("Move through") and str(row[1]) == "+4 movement": over2 = true
	_check(over2 and _near_ok(r2, s2) and RR.near_range_example(r2)["cost"] == 3.0 * (RR.near_range_example(r2)["best"] - 1),
		"a changed RANGE_STEP and MOVE_BASE.over show on the page")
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
		if str(g["title"]) == str(r.FACTIONS["sunward"]["n"]): sun_lead = str(g.get("lead", ""))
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
	_check_help_diagrams(r)
	print("rules_reference_1454: %d failed" % fails)
	quit(1 if fails > 0 else 0)

func _check_help_diagrams(r: RefCounted) -> void:
	var rng0: int = int(r.rng.rng_s); var uid0: int = int(r.UID); var ev0: int = (r.events as Array).size(); var offline0: bool = r.B == null and r.RUN == null
	var m: Dictionary = HD.upper_model(r); var caps: Dictionary = m.get("captions", {}) as Dictionary
	_check(HD.TOPIC == "Field manual" and str(m.get("topic", "")) == HD.TOPIC and HD.CAPTION_A1 == "Guns fire within the shaded arcs." and str(caps.get("A1", "")) == HD.CAPTION_A1 and HD.CAPTION_A2 == "Moving 2+ hexes boosts flank guns." and str(caps.get("A2", "")) == HD.CAPTION_A2, "help diagrams expose Field manual topic and exact A1/A2 captions")
	var arcs: Array = m.get("arcs", []) as Array; var arc_ok: bool = arcs.size() == 4
	var want_arcs: Array = [["F", "FORE", 0.0, 120, -60.5, 60.5], ["P", "PORT", -90.0, 120, -150.5, -29.5], ["S", "STBD", 90.0, 120, 29.5, 150.5], ["T", "TURRET", 180.0, 360, -180.0, 180.0]]
	for i in mini(arcs.size(), want_arcs.size()):
		var a: Dictionary = arcs[i] as Dictionary; var w: Array = want_arcs[i] as Array; var sp: Array = (DeckParts.arc_spans(str(w[0])) as Array)[0] as Array
		var dm: Array = DeckParts.dial_marks(Vector2(60.0, 60.0), 40.0, HD.HULL_CODE, str(w[0]), float(w[2]), &"aim", 1.0)
		var has_tgt: bool = dm.any(func(x: Dictionary) -> bool: return str(x.get("kind", "")) == "target") and not dm.any(func(x: Dictionary) -> bool: return str(x.get("kind", "")) == "cross")
		arc_ok = arc_ok and has_tgt and str(a["code"]) == str(w[0]) and str(a["label"]) == str(w[1]) and is_equal_approx(float(a["bearing"]), float(w[2])) and int(a["nominal"]) == int(w[3]) and is_equal_approx(float(a["lo"]), float(w[4])) and is_equal_approx(float(a["hi"]), float(w[5])) and is_equal_approx(float(a["lo"]), float(sp[0])) and is_equal_approx(float(a["hi"]), float(sp[1]))
	for e: Array in [["F", 60.5, true], ["F", 60.6, false], ["F", -60.5, true], ["F", -60.6, false], ["P", -150.5, true], ["P", -29.5, true], ["P", -150.6, false], ["P", -29.4, false], ["S", 29.5, true], ["S", 150.5, true], ["S", 29.4, false], ["S", 150.6, false], ["T", 180.0, true], ["T", -180.0, true], ["F", 45.0, true], ["S", 45.0, true], ["F", -45.0, true], ["P", -45.0, true]]:
		arc_ok = arc_ok and HD.in_arc(r, float(e[1]), str(e[0])) == bool(e[2]) and HD.in_arc(r, float(e[1]), str(e[0])) == bool(r._in_arc_angle(float(e[1]), str(e[0])))
	_check(arc_ok, "help diagrams match all 4 mount bearings, dials, overlaps and 0.5-deg boundaries")
	var fl: Dictionary = m.get("flank", {}) as Dictionary; var turn_only: float = float(r.rakeBonus({"fac": "sunward", "facing": 3, "hexMoved": 0, "turnsLeft": 1, "fx": {}}, {"arc": "P"}))
	var flank_ok: bool = int(fl.get("min_hexes", 0)) == 2 and int(fl.get("base_pct", 0)) == 10 and int(fl.get("sunward_pct", 0)) == 45 and bool(fl.get("still_exception", false)) and is_equal_approx(turn_only, 0.0)
	flank_ok = flank_ok and is_equal_approx(HD.flank_bonus(r, "meridian", "P", 0), 0.0) and is_equal_approx(HD.flank_bonus(r, "meridian", "P", 1), 0.0) and is_equal_approx(HD.flank_bonus(r, "meridian", "P", 2), 0.1) and is_equal_approx(HD.flank_bonus(r, "meridian", "S", 2), 0.1)
	flank_ok = flank_ok and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 0), 0.0) and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 1), 0.0) and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 2), 0.45) and is_equal_approx(HD.flank_bonus(r, "sunward", "S", 2), 0.45) and not is_equal_approx(HD.flank_bonus(r, "sunward", "P", 2), 0.55)
	flank_ok = flank_ok and is_equal_approx(HD.flank_bonus(r, "sunward", "F", 2), 0.0) and is_equal_approx(HD.flank_bonus(r, "sunward", "T", 2), 0.0) and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 2, true), 0.0) and is_equal_approx(HD.flank_bonus(r, "meridian", "P", 0, false, true), 0.1) and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 0, false, true), 0.45) and is_equal_approx(HD.flank_bonus(r, "sunward", "P", 1, false, true), 0.0)
	_check(flank_ok, "help diagrams flank bonus covers 0/1/2 hexes, turn-only, Sunward 45%, excluded mounts/wings and stillPct")
	var st: Dictionary = m.get("stern", {}) as Dictionary; var stern_ok: bool = is_equal_approx(float(st.get("edge_deg", 0.0)), 130.0) and int(st.get("sector_deg", 0)) == 100 and is_equal_approx(float(st.get("armor_mult", 0.0)), 0.5) and int(st.get("crit_pp", 0)) == 15 and not HD.is_stern(r, 130.0) and not HD.is_stern(r, -130.0) and int(r._quad_at(130.0)) == 1 and HD.is_stern(r, 130.1) and HD.is_stern(r, -130.1) and HD.is_stern(r, 180.0) and is_equal_approx(float(r._expected_hull(100.0, 0.0, 0.4, true, 1.0, 1.0)), 80.0)
	_check(stern_ok, "help diagrams stern boundary: 130.0 side vs 130.1/180.0 stern half armor and +15 crit")
	var rng := RandomNumberGenerator.new(); rng.seed = 5170; var sweep_ok: bool = true; var facs: Array = (r.FACTIONS as Dictionary).keys(); var codes: Array = ["F", "P", "S", "T"]
	for _i in 200:
		var ang: float = rng.randf_range(-180.0, 180.0); var ac: String = str(codes[rng.randi_range(0, 3)]); var fc: String = str(facs[rng.randi_range(0, facs.size() - 1)]); var mv: int = rng.randi_range(0, 4); var sq: bool = rng.randi_range(0, 1) == 1; var sp: bool = rng.randi_range(0, 1) == 1
		var got_fb: float = HD.flank_bonus(r, fc, ac, mv, sq, sp); var ref_fb: float = float(r.rakeBonus({"fac": fc, "hexMoved": mv, "isSq": sq, "fx": {"stillPct": 0.1} if sp else {}}, {"arc": ac}))
		sweep_ok = sweep_ok and HD.in_arc(r, ang, ac) == bool(r._in_arc_angle(ang, ac)) and HD.is_stern(r, ang) == (int(r._quad_at(ang)) == 2) and is_equal_approx(got_fb, ref_fb) and got_fb <= 0.451
	_check(sweep_ok, "help diagrams seeded sweep (200 cases) matches rules.gd arcs, rakeBonus and stern quad")
	var host := VBoxContainer.new(); var hook: Array = [false]
	var cb: Callable = func(_p: Control, _k: float, _r: RefCounted) -> void: hook[0] = true
	var ui: VBoxContainer = HD.build_topic(host, 1.0, cb, r)
	var dials := 0; var pills := 0; var crest := false; var seen_caps: Array = []; var bad_ui := 0; var nodes: Array = [ui]; nodes.append_array(ui.find_children("*", "Control", true, false))
	for n in nodes:
		var c: Control = n as Control
		if c.focus_mode != Control.FOCUS_NONE or c.mouse_filter != Control.MOUSE_FILTER_IGNORE: bad_ui += 1
		if c.has_meta("help_dial"): dials += 1
		if c.has_meta("t3_e3_pill"): pills += 1
		if str(c.get_meta("help_crest", "")) == "sunward" and c is TextureRect and (c as TextureRect).texture != null: crest = true
		if c is Label and c.has_meta("help_caption"):
			var lb: Label = c as Label; seen_caps.append(lb.text); bad_ui += int(lb.clip_text or lb.custom_minimum_size.y < 26.0)
	var lw: Dictionary = HD.apply_layout(ui, 800.0, 1.0); var lm: Dictionary = HD.apply_layout(ui, 520.0, 1.0); var ls: Dictionary = HD.apply_layout(ui, 320.0, 1.0)
	_check(bool(hook[0]) and dials == 4 and pills == 5 and crest and bad_ui == 0 and seen_caps == [HD.CAPTION_A1, HD.CAPTION_A2] and int(lw["dial_cols"]) == 4 and int(lm["dial_cols"]) == 2 and int(lm["damage_cols"]) == 1 and not bool(lm["stack_facts"]) and bool(ls["stack_facts"]) and bool(ls["tight"]), "help diagrams build offline with non-focusable art, exact A1/A2 captions, crest, pills and responsive modes")
	_check(offline0 and r.B == null and r.RUN == null and int(r.rng.rng_s) == rng0 and int(r.UID) == uid0 and (r.events as Array).size() == ev0, "help diagrams stay offline with zero run, state or RNG mutation")
	host.free()
