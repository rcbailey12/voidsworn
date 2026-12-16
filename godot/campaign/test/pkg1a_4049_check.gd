# Issue 4049 Package 1A: the six live playtest bugs, the dead offers, the Chorus role kept between battles, the win rule line,
# the Fire for effect preview, hidden 0% boarding and the free torpedo reload. Headless:
#   godot --headless --path godot --script res://campaign/test/pkg1a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array
var C

func fresh(fleet: Array, fac: String, enemies: Array, opts: Dictionary = {}) -> void:
	var sc = {"seed": 7, "admiral": opts.get("admiral", "vex"), "fac_player": opts.get("pfac", "voidsworn"), "fleet": fleet, "fac": fac,
		"enemies": enemies, "obj": opts.get("obj", "rout"), "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"relics": opts.get("relics", [])}
	if opts.has("lineage"): sc["lineage"] = opts["lineage"]
	api.new_battle_scenario(sc)
	B = R.B; B["terrain"] = {}; B["log"] = []
	P = []; E = []
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in range(P.size()): P[i]["q"] = 8; P[i]["r"] = 6 + 3 * i; P[i]["facing"] = 0
	for i in range(E.size()): E[i]["q"] = 16; E[i]["r"] = 6 + 3 * i; E[i]["facing"] = 3
	R._runfx = null

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	C = CampaignScript.new(); var cerr = C.load_tables()
	if cerr != "":
		printerr(cerr); quit(2); return
	C.fixed_clock = true
	C.persist_on = false
	var cases := [
		["PT2: the Reserve Signal Key's second call previews power 1, the power it fires at", c_spare_preview],
		["PT3: regrowth heals the sections too, a broken one included", c_regrow_sections],
		["PT3: the AI stops boarding a player ship whose crew is down to its bridge guard", c_board_loop],
		["PT3: a carrier hemmed in on ring 1 launches its wing on ring 2", c_ring2],
		["PT3: Hold the Station is won once the last round is over (no extra damage tick)", c_defend_win],
		["Fire for effect names the targets the free volley would pick", c_barrage_preview],
		["Reload torpedoes is free at the turn start when every tube is cooling", c_auto_reload],
		["Reload torpedoes stays a choice while a tube is loaded", c_auto_reload_loaded],
		["Enemy regrowth is written in the battle log", c_heal_log],
		["The Chorus role a ship was given is kept in the next battle and not asked again", c_role_kept],
		["Every objective has a one line win rule", c_win_rule],
		["0% boarding entries are hidden from the screen's list", c_hide_board],
		["Eat a Core shows each core's sync", c_core_sync],
		["A shieldless flagship is never offered Storm Array", c_storm_filter],
		["The logbook is not offered on the last jumps of sector 3", c_logbook_late],
		["Chorus salvage text says biomass, not credits", c_chorus_relic],
		["Wider counsel says four Aspects; the Hunter Slain medal glyph is H", c_text_fixes],
		["A buyable hull's brief names its weapons, special and refit slots", c_hull_brief],
	]
	var fails := 0
	for c in cases:
		var r = c[1].call()
		if r[0]: print("ok   " + c[0])
		else:
			fails += 1; printerr("FAIL " + c[0] + ": " + str(r[1]))
	print("pkg1a_4049_check: %d of %d passed" % [cases.size() - fails, cases.size()])
	quit(1 if fails > 0 else 0)

func c_spare_preview() -> Array:
	fresh(["c_reaver"], "hegemony", ["h_picket"], {"admiral": "grax", "pfac": "corsair", "relics": ["spare"]})
	B["round"] = 3
	var first = api.command_info(); var ok1 = R.useCommand("player"); var tier1 = B["cmd"]["tier"]
	B["round"] = 4
	var info = api.command_info()
	var ok2 = R.useCommand("player"); var tier2 = B["cmd"]["tier"]
	var good = ok1 and tier1 == 2 and int(first["power"]) == 3 and ok2 and tier2 == 0 and int(info["power"]) == 1 and info["second"] == true and info["used"] == false and info["next"] == ""
	return [good, "first %s tier1 %s info %s tier2 %s" % [first, tier1, info, tier2]]

func c_regrow_sections() -> Array:
	fresh(["b_spitter"], "hegemony", ["h_picket"], {"pfac": "chorus", "admiral": "razormaw"})
	var u = P[0]
	if u.get("ab") != "regrow" or not (u.get("sec") is Dictionary): return [false, "b_spitter has no regrow or sections: %s" % u.get("ab")]
	u["hp"] = u["maxHp"] * 0.5
	var keys = u["sec"].keys(); var k0 = keys[0]
	for k in keys: u["sec"][k]["hp"] = float(u["sec"][k]["max"]) * 0.5
	u["sec"][k0]["hp"] = 0.0; u["sec"][k0]["broken"] = true
	var before = {}
	for k in keys: before[k] = float(u["sec"][k]["hp"])
	var ok = R.useAbility(u)
	var grew = keys.all(func(k): return float(u["sec"][k]["hp"]) > before[k])
	return [ok and grew and not R.jt(u["sec"][k0].get("broken")), "ok %s before %s after %s" % [ok, before, u["sec"]]]

func c_board_loop() -> Array:
	fresh(["harrow"], "hegemony", ["h_dominion"])
	var t = P[0]; var u = E[0]
	u["q"] = 9; u["r"] = 6; u["facing"] = 3
	t["crew"] = max(2, R.JSM.jsround(t["crewMax"] * 0.15))
	var holds = R.boardOnlyHolds(t)
	var odds = R.boardOdds(u, t)
	var boards = R.tacticBoard(u)
	t["crew"] = t["crewMax"]
	var holdsFull = R.boardOnlyHolds(t)
	return [holds and not boards and not holdsFull, "holds %s boarded %s odds %s full %s" % [holds, boards, odds, holdsFull]]

func c_ring2() -> Array:
	var carrier = ""
	for tpl in ["reliquary", "h_vanguard", "c_hulk", "b_brood", "i_carrier"]:
		if R.HULLS.has(tpl) and R.HULLS[tpl].get("ab") == "launch": carrier = tpl; break
	if carrier == "": return [false, "no launch hull found"]
	fresh([carrier], "hegemony", ["h_picket"])
	var u = P[0]
	var ring1 = R.launchHexes(u)
	if ring1.is_empty(): return [false, "ring 1 is already empty on an open map"]
	for h in ring1: B["terrain"][R.hkey(h.q, h.r)] = "rock"
	R._tc = {}
	var ring2 = R.launchHexes(u)
	var foot = [{"q": u["q"], "r": u["r"]}] + ([R.bowOf(u)] if R._fp2(u) else [])
	var allFar = not ring2.is_empty() and ring2.all(func(h): return foot.all(func(f): return R.hdist(h, f) >= 2) and foot.any(func(f): return R.hdist(h, f) == 2))
	return [allFar, "%s ring1 %d ring2 %s" % [carrier, ring1.size(), ring2]]

func c_defend_win() -> Array:
	fresh(["harrow"], "hegemony", ["h_picket"], {"obj": "defend"})
	var o = B.get("obj")
	if not (o is Dictionary) or o.get("type") != "defend": return [false, "no defend objective: %s" % o]
	for u in E:   # park every enemy next to the station so the old order would tick damage first
		u["q"] = o.hex.q + 1; u["r"] = o.hex.r
	B["round"] = int(o["rounds"]) + 1
	R.objectiveTick(null)
	return [B.get("over") == "win", "over %s rounds %s" % [B.get("over"), o["rounds"]]]

func c_barrage_preview() -> Array:
	fresh(["harrow"], "hegemony", ["h_picket"])
	E[0]["q"] = 10; E[0]["r"] = 6
	B["round"] = 2
	var info = api.command_info()
	var lines = info.get("targets", [])
	var named = lines is Array and lines.size() == 1 and String(lines[0]).find(String(E[0]["name"])) >= 0
	return [named, "targets %s" % [lines]]

func _reload_ship() -> Dictionary:
	for tpl in ["harrow", "c_reaver"]:
		if R.HULLS.has(tpl) and R.HULLS[tpl].get("ab") == "reload":
			fresh([tpl], "hegemony", ["h_picket"], {"pfac": R.HULLS[tpl].get("fac", "voidsworn")})
			return P[0]
	return {}

func c_auto_reload() -> Array:
	var u = _reload_ship()
	if u.is_empty(): return [false, "no reload hull"]
	var tubes = u["weapons"].filter(func(w): return w["k"] == "torp")
	for w in tubes: w["cdLeft"] = 2
	R.autoReload()
	var cleared = tubes.all(func(w): return not R.gt(w.get("cdLeft"), 0))
	return [cleared and not tubes.is_empty(), "tubes %s" % [tubes.map(func(w): return w.get("cdLeft"))]]

func c_auto_reload_loaded() -> Array:
	var u = _reload_ship()
	if u.is_empty(): return [false, "no reload hull"]
	var tubes = u["weapons"].filter(func(w): return w["k"] == "torp")
	if tubes.size() < 2: return [true, "one tube only"]
	tubes[0]["cdLeft"] = 2; tubes[1]["cdLeft"] = 0
	R.autoReload()
	return [R.gt(tubes[0].get("cdLeft"), 0), "tube 0 %s" % tubes[0].get("cdLeft")]

func c_heal_log() -> Array:
	fresh(["harrow"], "chorus", ["b_spitter"])
	var u = E[0]; u["hp"] = u["maxHp"] * 0.5
	var log0 = B["log"].size()
	api.take_events()
	var on0 = R.events_on; R.events_on = true
	R.healNote(u, 12, "regrowth"); R.healNote(P[0], 5, "regrowth"); R.flushHealNotes()
	var texts = api.take_events().filter(func(e): return e.get("t") == "log").map(func(e): return String(e.get("text")))
	R.events_on = on0
	var hidden = B["log"].size() == log0   # a screen line only: B.log (the saved hash) never changes
	var shown = texts.size() == 1 and texts[0].begins_with("Enemy repairs: ") and texts[0].find("+12 hull (regrowth)") > 0 and texts[0].find(String(P[0]["name"])) < 0
	return [hidden and shown and R._heal_notes.is_empty(), "log grew %d, events %s" % [B["log"].size() - log0, texts]]

func c_role_kept() -> Array:
	var lin = {"id": "razormaw", "picks": ["B:0:0"], "capstone": null}
	fresh(["b_razor", "b_spitter"], "hegemony", ["h_picket"], {"pfac": "chorus", "admiral": "razormaw", "lineage": lin})
	var run = R.RUN; var cfg = B["cfg"].duplicate(true); cfg.erase("treeRoles")
	run["fleet"][1]["role"] = "mend"
	api.new_battle(run, cfg)
	var kept = null; var asked := []
	for u in R.B["units"]:
		if u["side"] == "player" and u.get("ship") is Dictionary and u["ship"].get("uid") == run["fleet"][1]["uid"]: kept = u
	while R.treeRoleAsk():
		var a = R.B["treeAsk"]; asked.append(a["id"]); R.B["treeAsk"] = null
	var good = kept != null and kept.get("treeRole") == "mend" and not asked.has(kept["id"]) and asked.size() >= 1
	return [good, "role %s asked %s" % [kept.get("treeRole") if kept != null else null, asked]]

func c_win_rule() -> Array:
	var out := {}
	for obj in ["rout", "break", "hold", "defend", "intercept", "hunt"]:
		fresh(["harrow"], "hegemony", ["h_picket", "h_picket"], {"obj": obj})
		out[obj] = api.objective_rule()
	var good = out.values().all(func(s): return String(s).begins_with("Win: ") and String(s).find("\n") < 0)
	good = good and String(out["break"]).find("east edge") >= 0 and String(out["rout"]).find("command points") >= 0
	for s in out.values(): good = good and String(s).find("Nemesis") < 0 and String(s).find(String.chr(0x2014)) < 0
	return [good, str(out)]

func c_hide_board() -> Array:
	var BattleScene = load("res://scenes/battle/battle.gd")
	var info = {"board": [{"id": "a", "chance": 0}, {"id": "b", "chance": 45}], "x": 1}
	var out = BattleScene._hide_dead_boarding(info)
	return [out["board"].size() == 1 and out["board"][0]["id"] == "b" and info["board"].size() == 2, str(out)]

func start_run(admiral: String, fac: String, sector: int = 3) -> void:
	C.META = C.migrateMeta(C.defaultMeta()); C.newRun(admiral, fac)
	C.RUN["sector"] = sector; C.RUN["patrons"] = ["iron", "storm", "hunger", "rook"]; C.RUN["flags"] = {}; C.RUN["boons"] = []
	C.RUN["map"] = C.genSector(sector)
	C.META["favour"] = {"iron": 0.0, "storm": 6.0, "hunger": 11.0, "star": 15.0, "rook": 0.0, "ember": 0.0}

func c_core_sync() -> Array:
	start_run("matriarch", "chorus")
	C.showCoreEatOffer()
	var cores = C.modal_d["data"]["cores"] if C.modal_d != null else []
	var lines := []
	for p in cores: lines.append(C.coreSyncLine(p))
	var good = not cores.is_empty() and lines.all(func(l): return l.begins_with("Sync: ") and l.find(" of ") > 0 and l.find(" to ") > 0)
	good = good and C.coreSyncLine("storm") == "Sync: Partial sync, 6 of 12 to Synced." and C.coreSyncShort("storm") == "Partial sync 6/12"
	var ui = FileAccess.get_file_as_string("res://ui/campaign/campaign_ui.gd")
	good = good and ui.find("Lose its protocols for this run. \" + C.coreSyncLine(core)") >= 0 and ui.find("not yet Synced with us") >= 0
	return [good, "%s | %s" % [lines, C.coreSyncShort("storm")]]

func c_storm_filter() -> Array:
	start_run("matriarch", "chorus", 1)
	var f = C.ensureFlagship()
	if float(C.derive(f)["shMax"]) > 0.0: return [false, "the Chorus flagship has shields"]
	if not C.aspectNeedsShields("storm"): return [false, "storm is not marked as a shield aspect"]
	for i in range(40):
		if C._roll_aspect_offer().has("storm"): return [false, "storm offered on roll %d" % i]
	start_run("vex", "voidsworn", 1)
	var seenStorm := false
	for i in range(60):
		if C._roll_aspect_offer().has("storm"): seenStorm = true
	return [seenStorm, "a shielded flagship still sees storm: %s" % seenStorm]

func c_logbook_late() -> Array:
	start_run("vex", "voidsworn", 3)
	var cols = C.RUN["map"]["cols"]
	for s in C.RUN["fleet"]:
		if s.get("cap") is Dictionary: s["cap"]["rank"] = 0
	C.RUN["pos"] = cols[0][0]["id"]
	var early = C.relicUseful("logbook")
	C.RUN["pos"] = cols[cols.size() - 2][0]["id"]
	var late = C.relicUseful("logbook")
	return [early and not late, "early %s late %s" % [early, late]]

func c_chorus_relic() -> Array:
	var hoard = ""
	for r in C.RELICS.keys():
		if str(C.RELICS[r]["d"]).find("credits") >= 0: hoard = r; break
	if hoard == "": return [true, "no relic mentions credits"]
	start_run("matriarch", "chorus", 1)
	var ch = C.relicText(hoard)
	start_run("vex", "voidsworn", 1)
	var vs = C.relicText(hoard)
	return [ch.find("credits") < 0 and vs.find("credits") >= 0, "%s | %s" % [ch, vs]]

func c_text_fixes() -> Array:
	var raw = FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json")
	var rules = FileAccess.get_file_as_string("res://rules/data/tables.json")
	var medals = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/medals.json"))
	var glyph = ""
	var stack = [medals]
	while not stack.is_empty():
		var x = stack.pop_back()
		if x is Dictionary:
			if str(x.get("n", x.get("name", ""))) == "Hunter Slain": glyph = str(x.get("glyph", x.get("g", "")))
			for v in x.values(): stack.append(v)
		elif x is Array:
			for v in x: stack.append(v)
	var good = raw.find("offered four Aspects instead of three") >= 0 and rules.find("offered four Aspects instead of three") >= 0 and glyph == "H"
	return [good, "glyph %s camp %s rules %s" % [glyph, raw.find("four Aspects"), rules.find("four Aspects")]]

func c_hull_brief() -> Array:
	var Yard = load("res://ui/campaign/shipyard.gd")
	start_run("vex", "voidsworn", 1)
	var tpl = ""
	for k in C.HULLS.keys():
		if C.HULLS[k].get("ab") == "launch" and C.HULLS[k].get("fac") == "voidsworn": tpl = k; break
	if tpl == "": tpl = "harrow"
	var s = Yard.hull_brief(C, tpl)
	return [s.find("Weapons: ") >= 0 and s.find("Refit slots: ") >= 0 and s.find(String.chr(0x2014)) < 0, s]
