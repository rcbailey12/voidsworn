# Issue 1556 (campaign and saves audit, Nov 21): shipyard and refit changes survive a window close, a hull refit taken off and
# on again never adds hull, and Continue inside a shipyard or an event shows the same stock or event. Real save files, cold
# restarts (a window close is a new launch from the file: nothing in memory survives).
#   godot --headless --path godot --script res://campaign/test/campaign_saves_1556_test.gd
# The browser twin's state half: contrib/opus/tools/campaign_saves_1556_tests.js. Every case fails on main d16c734b except the full-ship guard.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const DIR := "user://campaign_saves_1556_test"
var fails := 0

func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok: fails += 1

func _fresh(path: String) -> Variant:
	var C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.persist_on = true; C.save_path = path
	return C

func _cold(path: String) -> Variant:   # the window closed: a new launch from the file, then the title's Continue
	var D = _fresh(path); D.persist_load(); D.titleScreen(); D.act("continueRun")
	return D

func _rmdir(p: String) -> void:
	var g := ProjectSettings.globalize_path(p)
	if DirAccess.dir_exists_absolute(g):
		for f in DirAccess.get_files_at(g): DirAccess.remove_absolute(g.path_join(f))
		DirAccess.remove_absolute(g)

# A run saved on the map with a `want` stop one lane ahead; returns [campaign, target node id].
func _map_save(path: String, seed: int, want: String) -> Array:
	var C = _fresh(path)
	C.rng.rnd_seed(seed); C.META = C.defaultMeta()
	var adm = null
	for id in C.ADMIRALS.keys():
		if C.ADMIRALS[id].get("fac") == "sunward" and adm == null: adm = id
	C.newRun(adm, "sunward", {})
	C.RUN["sector"] = 2; C.RUN["map"] = C.genSector(2); C.RUN["pos"] = null; C.RUN["credits"] = 5000
	for i in 2: C.RUN["fleet"].append(C.newShip(C.cheapHull("sunward")))
	if C.RUN.get("aspect") == null: C.RUN["aspect"] = C.ASPECTS.keys()[0]
	var target := ""
	for col in C.RUN["map"]["cols"]:
		for n in col:
			if target != "": break
			C.RUN["pos"] = n["id"]
			for id in C.availableNodes():
				var m = C.findNode(id)
				if target == "" and m != null and m["type"] == want and not C.hunterNodeIs(m): target = id
			if target != "": n["done"] = true
	C.RUN["curNode"] = null
	C.mapScreen(); C.saveRun()
	return [C, target]

func _acts(C, kind: String) -> Array:
	return C.screen_acts().filter(func(x): return x[0] == kind and int(x[2]) == 1)

func _norm(v) -> String:   # numbers as the save writes them (a whole number reloads as a float)
	return str(JSON.parse_string(JSON.stringify(v)))

func _fleet_sig(C) -> String:
	return _norm(C.RUN["fleet"].map(func(s): return [s["uid"], s["tpl"], s["hp"], s["mk"], s["mods"]])) + " cr " + _norm(C.RUN["credits"]) + " hold " + _norm(C.RUN["inventory"])

func _case_yard() -> void:
	var path := DIR.path_join("yard.json")
	var r := _map_save(path, 1556, "shipyard"); var C = r[0]; var target: String = r[1]
	if target == "":
		_check(false, "yard: no shipyard one lane ahead"); return
	C.act("enterNode", target)
	_check(C.page.get("kind") == "shipyard", "yard: entered the shipyard")
	var st0 = C.findNode(target)["stock"]; var stock := _norm([st0["hulls"], st0["mods"], st0.get("cap")])
	var hull = _acts(C, "buyHull"); var mod = _acts(C, "buyMod")
	if hull.is_empty() or mod.is_empty():
		_check(false, "yard: a hull and a refit are for sale (%d, %d)" % [hull.size(), mod.size()]); return
	C.act("buyHull", hull[0][1]); C.act("buyMod", mod[0][1])
	var s = C.RUN["fleet"][0]; s["hp"] = float(s["hp"]) - 10; C.act("repair", s["uid"])
	C.act("upgradeMk", C.RUN["fleet"][1]["uid"])
	C.act("sellConfirm", C.RUN["fleet"][2]["uid"])
	C.act("yardFleet")
	var eq = _acts(C, "equip")
	if not eq.is_empty(): C.act("equip", eq[0][1])
	var want := _fleet_sig(C)
	var D = _cold(path)   # the window closes inside the yard (no Leave)
	_check(_fleet_sig(D) == want, "(1) a buy, sale, repair, Mk refit and fitted refit survive a window close and Continue\n      want %s\n      got  %s" % [want, _fleet_sig(D)])
	_check(D.page.get("kind") == "shipyard" and str(D.RUN.get("curNode")) == target, "(1) Continue reopens the shipyard (page %s)" % str(D.page.get("kind")))
	var st1 = D.findNode(target)["stock"]
	_check(_norm([st1["hulls"], st1["mods"], st1.get("cap")]) == stock, "(3) Continue inside a shipyard shows the same stock")
	D.act("leaveYard")
	var E = _cold(path)
	_check(E.page.get("kind") == "map" and E.findNode(target)["done"] == true and _fleet_sig(E) == want, "(1) after Leave, Continue opens the map with the yard done and the fleet kept")

func _case_yard_promotion() -> void:
	var path := DIR.path_join("promotion.json")
	var r := _map_save(path, 1556, "shipyard")
	var c = r[0]
	c.act("enterNode", r[1])
	var ship = c.RUN.fleet[0]
	ship.cap.pending = 2
	c.act("promote", ship.uid)
	for perk in 2:
		c.act("takePerk", ship.uid + ":" + ship.cap.offer[0])
	_check(c.page.kind == "shipyard" and c.saved_in_yard and c.RUN.curNode == r[1] and ship.cap.pending == 0,
		"the last direct promotion returns to the same unfinished yard")
	c = _cold(path)
	_check(c.page.kind == "shipyard" and c.RUN.fleet[0].cap.pending == 0, "the promotion and return survive Continue")
	c.act("leaveYard")
	_check(c.page.kind == "map" and c.findNode(r[1]).done, "leaving after a promotion completes the yard")

func _case_map_refit() -> void:
	var path := DIR.path_join("refit.json")
	var r := _map_save(path, 1557, "shipyard"); var C = r[0]
	C.RUN["inventory"].append("prow")
	C.act("fleetScreen")
	var eq = _acts(C, "equip")
	if eq.is_empty():
		_check(false, "refit: the prow refit fits a ship"); return
	C.act("equip", eq[0][1])
	var want := _fleet_sig(C)
	var D = _cold(path)
	_check(_fleet_sig(D) == want, "(1) a refit fitted on the map's fleet screen survives a window close")

func _case_hull() -> void:
	var path := DIR.path_join("hull.json")
	var r := _map_save(path, 1558, "shipyard"); var C = r[0]
	var s = C.RUN["fleet"][0]
	s["mods"] = []; C.RUN["inventory"] = ["prow"]
	C.act("fleetScreen"); C.act("equip", "0:" + str(s["uid"]))
	s["hp"] = 10.0
	var i := (s["mods"] as Array).find("prow")
	C.act("unequip", str(s["uid"]) + ":" + str(i))
	var mid = s["hp"]
	C.act("equip", "0:" + str(s["uid"]))
	_check(float(s["hp"]) <= 10.0 and (s["mods"] as Array).has("prow"), "(2) Reinforced prow off and on again at 10 hull never adds hull (10 to %s to %s)" % [str(mid), str(s["hp"])])
	var full = C.derive(s)["maxHp"]; s["hp"] = full
	C.act("unequip", str(s["uid"]) + ":" + str((s["mods"] as Array).find("prow"))); C.act("equip", "0:" + str(s["uid"]))
	_check(float(s["hp"]) == float(full), "(2) a full ship still comes back full (%s of %s)" % [str(s["hp"]), str(full)])
	# Artoo on PR 1602: an unrelated refit in between keeps the owed hull, and so does a reload
	s["hp"] = 10.0; C.RUN["inventory"].append("auspex")
	C.act("unequip", str(s["uid"]) + ":" + str((s["mods"] as Array).find("prow")))
	C.act("fleetScreen"); C.act("equip", str(C.RUN["inventory"].find("auspex")) + ":" + str(s["uid"]))
	var D = _cold(path); var t = null
	for x in D.RUN["fleet"]:
		if x["uid"] == s["uid"]: t = x
	D.act("fleetScreen"); D.act("equip", str(D.RUN["inventory"].find("prow")) + ":" + str(t["uid"]))
	_check((t["mods"] as Array).has("auspex") and (t["mods"] as Array).has("prow") and float(t["hp"]) <= 10.0, "(2) prow off, a scanner on, a reload, prow on again: still no free hull (%s)" % str(t["hp"]))
	# a partial gain carries the rest
	t["mods"].erase("prow"); D.RUN["inventory"].append("prow"); t["hp"] = 1.0; t["hpOwed"] = [500.0, 1.0]
	D.act("fleetScreen"); D.act("equip", str(D.RUN["inventory"].find("prow")) + ":" + str(t["uid"]))
	var ow = t.get("hpOwed")
	_check(float(t["hp"]) == 1.0 and ow is Array and float(ow[0]) > 0.0 and float(ow[0]) < 500.0, "(2) a gain smaller than the owed hull pays part and carries the rest (hp %s, owed %s)" % [str(t["hp"]), str(ow)])
	# Artoo on PR 1602 (readback 045bdb7d): a hull gain from an upgrade pays the owed hull too. Issue 4049 Package 2A folded
	# the class refit tracks into the Mark, so the Mark upgrade is the upgrade that carries this check now.
	var o0 := float(ow[0]); t["mk"] = 1.0
	D.changeShip(t, D._mk_up3)
	var ow2 = t.get("hpOwed")
	_check(float(t["hp"]) == 1.0 and ow2 is Array and float(ow2[0]) < o0, "(2) a Mark upgrade pays the owed hull first (hp %s, owed %s to %s)" % [str(t["hp"]), str(o0), str(ow2)])

func _case_event() -> void:
	var path := DIR.path_join("event.json")
	var r := _map_save(path, 1559, "event"); var C = r[0]; var target: String = r[1]
	if target == "":
		_check(false, "event: no event one lane ahead"); return
	C.act("enterNode", target)
	var ev = C.cur_event["id"] if C.cur_event is Dictionary else null
	var seen := str(C.RUN["seenEvents"])
	var D = _cold(path)
	var ev2 = D.cur_event["id"] if D.cur_event is Dictionary else null
	_check(ev != null and ev2 == ev and str(D.RUN["seenEvents"]) == seen, "(3) Continue inside an event shows the same event (%s, then %s)" % [str(ev), str(ev2)])
	var F = _cold(path)
	var ev3 = F.cur_event["id"] if F.cur_event is Dictionary else null
	_check(ev3 == ev, "(3) and again on a second reload (%s)" % str(ev3))

func _case_guards() -> void:
	var path := DIR.path_join("guards.json")
	var r := _map_save(path, 1560, "shipyard"); var C = r[0]; var target: String = r[1]
	if target == "": return
	C.act("enterNode", target)
	var before := _fleet_sig(C)
	C.ACT_buyMod("999"); C.ACT_buyMod("-1"); C.ACT_unequip("nope"); C.ACT_repair("no-such-ship"); C.ACT_upgradeMk("no-such-ship")
	C.ACT_buyHull("not_a_hull")
	var other := ""
	for h in C.HULLS.keys():
		if not C.findNode(target)["stock"]["hulls"].has(h) and float(C.HULLS[h].get("cost", 0)) > 0: other = h; break
	if other != "": C.ACT_buyHull(other)
	_check(_fleet_sig(C) == before, "(4) bad shop arguments and a hull this yard does not sell change nothing")

func _case_active_playtime() -> void:
	var path := DIR.path_join("playtime.json")
	var C = Campaign.new(); C.load_tables(); C.fixed_clock = false; C.persist_on = true; C.save_path = path
	C.rng.rnd_seed(4388); C.META = C.defaultMeta()
	C.newRun("vex", "sunward", {})
	var keys_before: Array = C.RUN.keys().duplicate()
	keys_before.sort()
	for _i in 600:
		C.tick_active_play(1.0)
	C.tick_active_play(99999.0)   # clamped to 1s
	C.saveRun()
	var keys_after: Array = C.RUN.keys().duplicate()
	keys_after.sort()
	_check(keys_after == keys_before and not C.RUN.has("runPlayMs") and not C.RUN.has("runPlayTag"),
		"(5) active playtime adds zero keys to C.RUN")
	var saved_json = JSON.parse_string(C.save_text())
	_check(saved_json is Dictionary and saved_json.has("runPlayMs") and saved_json.has("runPlayTag") and not saved_json["run"].has("runPlayMs"),
		"(5) save_text stores runPlayMs/runPlayTag at top level outside run/meta")
	var D = Campaign.new(); D.load_tables(); D.fixed_clock = false; D.persist_on = true; D.save_path = path
	D.persist_load(); D.titleScreen(); D.act("continueRun")
	_check(is_equal_approx(D.run_active_ms, 601000.0),
		"(5) active playtime survives save and cold Continue (got %.1f ms)" % D.run_active_ms)
	# Tag mismatch ignores stale runPlayMs
	saved_json["runPlayTag"] = "wrong:tag"
	D.load_save_text(JSON.stringify(saved_json))
	_check(is_zero_approx(D.run_active_ms), "(5) mismatched runPlayTag ignores stale runPlayMs")
	# newRun resets active playtime
	D.newRun("vex", "sunward", {})
	_check(is_zero_approx(D.run_active_ms), "(5) newRun resets run_active_ms to 0")

func _init() -> void:
	_rmdir(DIR); DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	_case_yard(); _case_map_refit(); _case_hull(); _case_event(); _case_guards()
	_case_yard_promotion()
	_case_active_playtime()
	_rmdir(DIR)
	print("Issue 1556 campaign save tests: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)
