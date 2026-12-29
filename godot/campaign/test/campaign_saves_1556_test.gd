# Issue 1556 (campaign and saves audit, Nov 21): shipyard and refit changes survive a window close, a hull refit taken off and
# on again never adds hull, and Continue inside a shipyard or an event shows the same stock or event. Real save files, cold
# restarts (a window close is a new launch from the file: nothing in memory survives).
#   godot --headless --path godot --script res://campaign/test/campaign_saves_1556_test.gd
# The browser twin's state half: contrib/opus/tools/campaign_saves_1556_tests.js. Every case fails on main d16c734b except the full-ship guard.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Career = preload("res://story/career.gd")
const PlayerSettings = preload("res://main/player_settings.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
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

class FakePauseMain extends Node:
	var pause_menu: Node = null


func _case_active_playtime() -> void:
	var path := DIR.path_join("playtime.json")
	var C = Campaign.new(); C.load_tables(); C.fixed_clock = false; C.persist_on = true; C.save_path = path
	C.rng.rnd_seed(4388); C.META = C.defaultMeta()
	C.newRun("vex", "sunward", {})
	var keys_before: Array = C.RUN.keys().duplicate()
	keys_before.sort()
	# (a) Tracked 0-tick save -> rewind t0 by 4h (within 6h cap) -> Continue -> endRun never falls back to 4h wall time.
	C.saveRun()
	var zero_json = JSON.parse_string(C.save_text())
	_check(zero_json is Dictionary and zero_json.has("runPlayMs") and int(zero_json["runPlayMs"]) == 0 and zero_json.has("runPlayTag"),
		"(5a) fresh post-patch 0-tick save writes runPlayMs=0 and runPlayTag")
	var D0 = Campaign.new(); D0.load_tables(); D0.fixed_clock = false; D0.persist_on = true; D0.save_path = path
	D0.persist_load(); D0.titleScreen(); D0.act("continueRun")
	D0.RUN["t0"] = D0.now_ms() - 4.0 * 3600000.0
	D0._run_active_tag = Campaign._active_run_tag(D0.RUN)
	D0.endRun(false, true)
	_check(D0.page["data"].get("mins") != null and int(D0.page["data"]["mins"]) == 0,
		"(5a) tracked 0-tick save continued and ended records 0m, never 4h t0 wall time (got %s)" % str(D0.page["data"].get("mins")))

	# Normal ticking + clamp + save/Continue round-trip + zero keys in C.RUN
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

	# (b) Pre-patch 50m save (no runPlayMs) continued 2m -> 52m
	var pre50 = JSON.parse_string(C.save_text())
	pre50.erase("runPlayMs"); pre50.erase("runPlayTag")
	pre50["run"]["t0"] = C.now_ms() - 50.0 * 60000.0
	var D50 = Campaign.new(); D50.load_tables(); D50.fixed_clock = false; D50.persist_on = false
	D50.load_save_text(JSON.stringify(pre50)); D50.act("continueRun")
	for _i in 120:
		D50.tick_active_play(1.0)
	D50.endRun(false, false)
	_check(D50.page["data"].get("mins") != null and int(D50.page["data"]["mins"]) == 52,
		"(5b) pre-patch 50m save continued 2m reports 52m (got %s)" % str(D50.page["data"].get("mins")))

	# (c) Pre-patch 2853m save (no runPlayMs, >6h cap) continued 2m (even across another save) -> unknown (null / "--")
	var pre_old = JSON.parse_string(C.save_text())
	pre_old.erase("runPlayMs"); pre_old.erase("runPlayTag")
	pre_old["run"]["t0"] = C.now_ms() - 2853.0 * 60000.0
	var Dold = Campaign.new(); Dold.load_tables(); Dold.fixed_clock = false; Dold.persist_on = false
	Dold.load_save_text(JSON.stringify(pre_old)); Dold.act("continueRun")
	for _i in 120:
		Dold.tick_active_play(1.0)
	Dold.saveRun()
	var mid_old := Dold.save_text()
	var Dold2 = Campaign.new(); Dold2.load_tables(); Dold2.fixed_clock = false; Dold2.persist_on = false
	Dold2.load_save_text(mid_old); Dold2.act("continueRun")
	for _i in 60:
		Dold2.tick_active_play(1.0)
	Dold2.endRun(false, false)
	_check(Dold2.page["data"].get("mins") == null,
		"(5c) pre-patch 2853m save continued 2m stays unknown/null (got %s)" % str(Dold2.page["data"].get("mins")))

	# (d) CampaignHost Map/Shipyard Pause menu (main.pause_menu open while tree.paused == false) pauses ticking,
	#     handles a freed pause_menu reference left in main.pause_menu across frames without script errors,
	#     resumes after close, and survives Continue.
	var HostScript = preload("res://main/campaign_host.gd")
	var host: Node = HostScript.new()
	var fmain := FakePauseMain.new()
	var pm := Node.new()
	root.add_child(fmain); root.add_child(host)
	host.set_process(false)
	var Ch = Campaign.new(); Ch.load_tables(); Ch.fixed_clock = false; Ch.persist_on = true; Ch.save_path = DIR.path_join("host_pause.json")
	Ch.rng.rnd_seed(4389); Ch.META = Ch.defaultMeta()
	Ch.newRun("vex", "sunward", {})
	host.main = fmain
	host.C = Ch
	_check(host.is_inside_tree(), "(5d) CampaignHost test fixture is attached inside the scene tree")
	host._process(1.0)
	var t1: float = Ch.run_active_ms
	fmain.add_child(pm)
	fmain.pause_menu = pm
	host._process(1.0)
	host._process(1.0)
	var t_paused: float = Ch.run_active_ms
	# Free pause_menu without nulling fmain.pause_menu, matching real PauseMenu.close().
	pm.queue_free()
	await process_frame
	await process_frame
	_check(not is_instance_valid(fmain.pause_menu), "(5d) stale freed reference remains on fmain.pause_menu across frames")
	paused = true
	host._process(1.0)
	var t_tree_paused: float = Ch.run_active_ms
	paused = false
	host._process(1.0)
	host._process(1.0)
	var t_resumed: float = Ch.run_active_ms
	Ch.saveRun()
	var Ch2 = Campaign.new(); Ch2.load_tables(); Ch2.fixed_clock = false; Ch2.persist_on = true; Ch2.save_path = Ch.save_path
	Ch2.persist_load(); Ch2.titleScreen(); Ch2.act("continueRun")
	_check(is_equal_approx(t1, 1000.0) and is_equal_approx(t_paused, 1000.0) and is_equal_approx(t_tree_paused, 1000.0) and is_equal_approx(t_resumed, 3000.0) and is_equal_approx(Ch2.run_active_ms, 3000.0),
		"(5d) CampaignHost skips ticking while pause_menu or tree.paused is active and resumes cleanly after freed pause_menu (%.0f -> %.0f -> %.0f -> %.0f -> %.0f)" % [t1, t_paused, t_tree_paused, t_resumed, Ch2.run_active_ms])
	host.free(); fmain.free()

	# (e) Legacy save with missing or zero t0 (and no runPlayMs/runPlayTag) stays unknown (null / "--") across ticks and resaves.
	for bad_t0 in ["missing", 0]:
		var leg = JSON.parse_string(C.save_text())
		leg.erase("runPlayMs"); leg.erase("runPlayTag")
		if bad_t0 is String:
			leg["run"].erase("t0")
		else:
			leg["run"]["t0"] = bad_t0
		var Dleg = Campaign.new(); Dleg.load_tables(); Dleg.fixed_clock = false; Dleg.persist_on = false
		Dleg.load_save_text(JSON.stringify(leg)); Dleg.act("continueRun")
		Dleg.tick_active_play(1.0)
		Dleg.tick_active_play(1.0)
		Dleg.saveRun()
		var resaved_leg := Dleg.save_text()
		var Dleg2 = Campaign.new(); Dleg2.load_tables(); Dleg2.fixed_clock = false; Dleg2.persist_on = false
		Dleg2.load_save_text(resaved_leg); Dleg2.act("continueRun")
		for _i in 60:
			Dleg2.tick_active_play(1.0)
		Dleg2.endRun(false, false)
		_check(Dleg2.page["data"].get("mins") == null,
			"(5e) legacy save with t0=%s stays unknown/null across ticks and resaves (got %s)" % [str(bad_t0), str(Dleg2.page["data"].get("mins"))])

func _initialize() -> void:
	_run.call_deferred()


func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "could not write " + path)
	f.store_string(text)
	f.close()

func _case_save_hardening_5071() -> void:
	# 1. Quarantine unreadable saves to .corrupt[.N].json before Discard / overwrite.
	var q_path := DIR.path_join("quarantine.json")
	var q_corrupt := DIR.path_join("quarantine.corrupt.json")
	var q_corrupt1 := DIR.path_join("quarantine.corrupt.1.json")
	_write_text(q_path, "{ broken")
	var cq = _fresh(q_path)
	cq.persist_load(); cq.titleScreen(); cq.act("continueRun")
	_check(cq.modal_d is Dictionary and cq.modal_d.get("kind") == "brokenRun"
		and FileAccess.file_exists(q_corrupt) and FileAccess.get_file_as_string(q_corrupt) == "{ broken",
		"(6) unreadable campaign save is quarantined to .corrupt.json on load and opens recovery")
	cq.act("discardBrokenRun")
	_check(cq.last_save_ok and FileAccess.get_file_as_string(q_corrupt) == "{ broken" and not FileAccess.file_exists(q_corrupt1),
		"(6) Discard keeps exact quarantined bytes and dedupes identical corrupt copies")
	_write_text(q_path, '{"broken": 2')
	cq.persist_load()
	_check(FileAccess.file_exists(q_corrupt1) and FileAccess.get_file_as_string(q_corrupt1) == '{"broken": 2'
		and FileAccess.get_file_as_string(q_corrupt) == "{ broken",
		"(6) distinct corrupt save bytes rotate to .corrupt.1.json without clobbering .corrupt.json")

	# 2. Foreign non-empty dicts flag brokenRun instead of silently resetting profile.
	var f_path := DIR.path_join("foreign.json")
	_write_text(f_path, '{"foo": 1}')
	var cf = _fresh(f_path)
	var foreign_has_run: bool = Campaign.has_saved_run(f_path)
	cf.persist_load(); cf.titleScreen(); cf.act("continueRun")
	var cf_mem = _fresh(f_path); cf_mem.persist_on = false
	cf_mem.load_save_text('{"foo": 1}')
	_check(foreign_has_run and cf._needs_run_recovery() and cf.modal_d is Dictionary and cf.modal_d.get("kind") == "brokenRun"
		and cf_mem._needs_run_recovery(),
		"(6) foreign non-empty dict flags brokenRun on disk and in load_save_text")

	# 3. _commit_save fails closed when .bak refresh fails; _write_atomic cleans .tmp on rename failure.
	var b_path := DIR.path_join("bak_fail.json")
	var cb = _fresh(b_path); cb.META["renown"] = 77; cb.persist_save(true)
	var bak_tmp_dir := ProjectSettings.globalize_path(b_path + ".bak.tmp")
	DirAccess.make_dir_recursive_absolute(bak_tmp_dir)
	cb.META["renown"] = 99; cb.persist_save(true)
	var still = JSON.parse_string(FileAccess.get_file_as_string(b_path))
	DirAccess.remove_absolute(bak_tmp_dir)
	_check(not cb.last_save_ok and still is Dictionary and int(still["meta"]["renown"]) == 77
		and not FileAccess.file_exists(b_path + ".tmp"),
		"(6) _commit_save fails closed when .bak refresh fails and preserves primary")
	var r_path := DIR.path_join("rename_dir.json")
	var r_dir := ProjectSettings.globalize_path(r_path)
	DirAccess.make_dir_recursive_absolute(r_dir)
	var rename_ok: bool = Campaign._write_atomic(r_path, '{"ok": true}')
	var tmp_left: bool = FileAccess.file_exists(r_path + ".tmp")
	DirAccess.remove_absolute(r_dir)
	_check(not rename_ok and not tmp_left, "(6) _write_atomic deletes .tmp when rename fails")

	# 4. JSON int/float string normalization in campaign.gd and career.gd.
	var fin_i := {"sector": 3, "t0": 4477, "fac": "sunward", "admiral": "vex", "reward": {"kind": "boss", "stage": "finale"}}
	var fin_f := {"sector": 3.0, "t0": 4477.0, "fac": "sunward", "admiral": "vex", "reward": {"kind": "boss", "stage": "finale"}}
	_check(Campaign._run_identity(fin_f) == "4477.0|voidsworn|vex"
		and Campaign._norm_identity(Campaign._run_identity(fin_i)) == Campaign._norm_identity(Campaign._run_identity(fin_f))
		and Campaign._same_save({"run": fin_i}, {"run": fin_f}) and Campaign._same_save({"run": fin_f}, {"run": fin_i})
		and Campaign._finale_paid(fin_i, {"lastVictoryReward": "4477|voidsworn|vex"})
		and Campaign._finale_paid(fin_f, {"lastVictoryReward": "4477|voidsworn|vex"})
		and Campaign._finale_paid(fin_i, {"lastVictoryReward": "4477.0|voidsworn|vex"})
		and Campaign._finale_paid(fin_f, {"lastVictoryReward": "4477.0|voidsworn|vex"}),
		"(6) _same_save and _finale_paid normalize int/float t0 while keeping _run_identity format")
	var ci = _fresh(DIR.path_join("t0_int.json")); ci.persist_on = false
	ci.rng.rnd_seed(5071); ci.newRun("vex", "sunward", {}); ci.RUN["t0"] = 0; ci.mapScreen()
	var st0: Dictionary = ci.RUN["map"]["cols"][0][0]
	ci.RUN["pos"] = st0["id"]; ci.RUN["curNode"] = st0["id"]; ci.saveRun()
	ci.battleScreen({"kind": "battle", "fac": "meridian", "col": 0, "node": st0["id"]})
	for u in ci.B["units"]:
		if u["side"] == "enemy": u["dead"] = true; u["killCause"] = "blast"
	ci.B["round"] = 2; ci.B["usage"] = {"kind": {}, "ion": 0, "ram": 0, "fire": {}}; ci.B["over"] = "win"; ci.B["campaign"] = true
	var b_saved: bool = ci.save_battle_round({})
	var raw_t0: Dictionary = JSON.parse_string(ci.save_text())
	var ci2 = _fresh(DIR.path_join("t0_int.json")); ci2.persist_on = false
	ci2.load_save_text(JSON.stringify(raw_t0)); ci2.titleScreen(); ci2.act("continueRun")
	raw_t0["battle"]["t0"] = "0.0"
	var ci3 = _fresh(DIR.path_join("t0_int.json")); ci3.persist_on = false
	ci3.load_save_text(JSON.stringify(raw_t0)); ci3.titleScreen(); ci3.act("continueRun")
	_check(b_saved and ci2.RUN is Dictionary and int(ci2.RUN["stats"].get("battles", 0)) == 1
		and ci3.RUN is Dictionary and int(ci3.RUN["stats"].get("battles", 0)) == 1,
		"(6) _resume_saved_battle accepts int->float t0 roundtrip and legacy 0.0 battle.t0")

	var car := Career.new()
	var run_i := {"t0": 0, "admiral": "vex", "fac": "sunward", "sector": 3, "fleet": [], "heat": ["h_coffers"]}
	var run_f := {"t0": 0.0, "admiral": "vex", "fac": "sunward", "sector": 3, "fleet": [], "heat": ["h_coffers"]}
	var fight_i := {"cfg": {"kind": "boss", "seed": 12345}, "round": 1, "units": []}
	var fight_f := {"cfg": {"kind": "boss", "seed": 12345.0}, "round": 2, "units": []}
	car.note_fight(run_i, fight_i, "veteran")
	var lvl_f: String = car.fight_level(run_f, fight_f)
	car.note_level(run_f, lvl_f)
	car.record_battle(run_f, fight_f, "win")
	var kept_battles: int = int(car.P["live"].get("battles", 0))
	car.record_run_end(run_f, true, "Admiral Vex")
	var car_path := DIR.path_join("career_legacy_float.json")
	var leg_car := Career.default_profile()
	leg_car["live"] = {"key": "0.0:vex", "fac": "sunward", "admiral": "vex", "sector": 2, "sector_lost": 0, "sector_battles": 1,
		"battles": 2, "kills": 5, "lost": 0, "unscarred": 2, "kind": {}, "fire": {}, "aim": 0, "ram": 0, "ord": {}, "ab": {}, "cmd": 0,
		"fight": "12345.0", "fight_ai": "veteran", "difficulty": "veteran"}
	_write_text(car_path, JSON.stringify(leg_car))
	var car2 := Career.new(); car2.save_path = car_path; car2.load_profile()
	_check(Career.run_key(run_i) == Career.run_key(run_f) and lvl_f == "veteran" and kept_battles == 1
		and car.best_threat("facs", "sunward", "veteran") >= 1
		and car2.P["live"].get("key") == "0:vex" and int(car2.P["live"].get("battles", 0)) == 2
		and car2.fight_level(run_i, fight_i) == "veteran",
		"(6) career run_key and fight_level preserve live run and Veteran seal across int/float and legacy .0")

	# 5. PlayerSettings.read_saved salvages settings.json.bak when primary is truncated/0-byte.
	var s_path := DIR.path_join("settings.json")
	_write_text(s_path, "")
	_write_text(s_path + ".bak", '{"reduce_flashing": true, "volume": 999.0}')
	var salv0: Dictionary = PlayerSettings.read_saved(s_path)
	_write_text(s_path, "{")
	var salv1: Dictionary = PlayerSettings.read_saved(s_path)
	_check(salv0.get("reduce_flashing") == true and not salv0.has("volume")
		and salv1.get("reduce_flashing") == true and PlayerSettings._valid("fps_cap", 60),
		"(6) PlayerSettings.read_saved salvages .bak on 0-byte or truncated primary and accepts int choice")

	# 6. CampaignUI.write_map_prefs writes atomically and preserves prior file on .tmp failure.
	var old_prefs: String = CampaignUI.prefs_path
	var mp_path := DIR.path_join("campaign_map.json")
	CampaignUI.prefs_path = mp_path
	CampaignUI.write_map_prefs({"quality": "low"})
	CampaignUI.write_map_prefs({"fleet_hidden": true})
	var mp_ok: bool = CampaignUI.read_map_prefs().get("quality") == "low" \
		and CampaignUI.read_map_prefs().get("fleet_hidden") == true and not FileAccess.file_exists(mp_path + ".tmp")
	var mp_tmp := ProjectSettings.globalize_path(mp_path + ".tmp")
	DirAccess.make_dir_recursive_absolute(mp_tmp)
	CampaignUI.write_map_prefs({"quality": "high"})
	var mp_kept: bool = CampaignUI.read_map_prefs().get("quality") == "low" \
		and CampaignUI.read_map_prefs().get("fleet_hidden") == true
	DirAccess.remove_absolute(mp_tmp)
	CampaignUI.prefs_path = old_prefs
	_check(mp_ok and mp_kept, "(6) CampaignUI.write_map_prefs writes atomically and preserves prior prefs on failure")

func _run() -> void:
	_rmdir(DIR); DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	_case_yard(); _case_map_refit(); _case_hull(); _case_event(); _case_guards()
	_case_yard_promotion()
	await _case_active_playtime()
	_case_save_hardening_5071()
	_rmdir(DIR)
	print("Issue 1556 campaign save tests: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)
