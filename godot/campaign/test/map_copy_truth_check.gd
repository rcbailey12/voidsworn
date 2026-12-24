extends SceneTree
# Issue 4482: the sector map promises only wins the battle rules pay.
#   Flagship stops: no 35% CP rout. Cutting down the escorts never ends the fight, the command ship's death does.
#   Hunter stops: no rout from a Hunter who never flees or who revives (rules.gd hunterNoRout), in every encounter. A Hunter
#   who does break keeps the encounter's own words, and so do the encounters that never promised a rout.
#   Clock card: filled is a sure meeting, hollow a possible one, with no he, she or it.
#   godot --headless --path godot --script res://campaign/test/map_copy_truth_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const LAST := "This Hunter fights to the last ship."
const FLEET := ["cathedral", "penitent", "harrow", "warden"]
const ENEMIES := ["h_dominion", "h_vanguard", "h_interdictor", "h_interdictor", "h_picket", "h_picket"]

var fails := 0


func _initialize() -> void:
	GUARD.arm(self, "map_copy_truth_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok: print("PASS  " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _run() -> void:
	var c := Campaign.new()
	_check(c.load_tables() == "", "the campaign tables load")
	c.fixed_clock = true
	c.seed_rng(4482)
	c.newRun("vex", "sunward")
	_boss(c)
	var last := []
	for fac in c.HUNTER_FAC:
		if _hunter(c, str(fac)): last.append(str(fac))
	last.sort()
	_check(last == ["eclipse", "sunward"], "only Sunward and Eclipse Hunters fight to the last ship: %s" % [last])
	for chorus: bool in [false, true]:
		var tip := str(Tips.cards_for(chorus).filter(func(card): return card[0] == "c_clock")[0][2])
		_check(tip.contains("filled diamond is a sure meeting") and tip.contains("hollow one is possible"), "the clock card tells the diamonds apart: " + tip)
		_check(RegEx.create_from_string("(?i)\\b(he|him|his|she|her|it|its)\\b").search(tip) == null, "the clock card fits every Hunter")
	print("map_copy_truth_check: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


func _boss(c: Campaign) -> void:
	var stop: Dictionary = c.RUN["map"]["cols"].back()[0]
	for enc: String in ["rout", "ambush"]:
		stop["enc"] = enc
		var row := View.stop(c, stop)
		var text := str(row["objective"])
		_check(row["boss_enc"] == c.ENCOUNTERS[enc]["n"] and text.begins_with(str(row["boss_enc"]) + ": "), "%s flagship: the stop keeps its encounter name" % enc)
		_check(not text.contains("35%") and not text.contains("also ends it") and text.to_lower().contains("destroy the command ship to win. killing escorts does not end it."),
			"%s flagship: only the command ship wins: %s" % [enc, text])
	_check(str(View.stop(c, stop)["objective"]).contains("close in from both sides"), "an ambush flagship still warns of both sides")
	var R = _battle({"kind": "boss", "fac": "meridian"})
	var flagship = R.B["units"].filter(func(u): return R.jt(u.get("boss")))[0]
	for u in R.caps("enemy"):
		if u != flagship: _kill(R, u)
	R.B["cp0"]["enemy"] = R.sideCP("enemy") * 3.0   # the command ship alone is now a third of the starting fleet, under the 35% line
	R.checkEnd()
	_check(not R.jt(R.B.get("over")), "rules: a flagship fight goes on under 35% CP with every escort dead")
	_kill(R, flagship)
	R.checkEnd()
	_check(R.B.get("over") == "win", "rules: the command ship's death wins it")


# True when this faction's Hunter fights on. The stop's words must agree with a real battle against that Hunter.
func _hunter(c: Campaign, fac: String) -> bool:
	var others: Array = c.HUNTER_FAC.keys().filter(func(f): return f != fac)
	c.RUN["hunterAssign"] = [fac, others[0], others[1]]; c.RUN["hunters"] = {}; c.RUN["hunter"] = null; c.RUN["hunterStrike"] = true
	_check(c.hunterActive()["fac"] == fac, "%s Hunter holds this sector" % fac)
	var R = _battle({"kind": "elite", "fac": fac, "hunter": c.hunterBattleCfg(), "enemies": ENEMIES.map(func(t): return {"tpl": t})})
	var ships: Array = R.caps("enemy")
	ships.sort_custom(func(a, b): return a["t"]["cp"] > b["t"]["cp"])
	for u in ships.slice(0, -1): _kill(R, u)
	for u in R.B["units"]: u.erase("riseAt")   # no wreck is still due to rise
	R.checkEnd()
	var fights_on: bool = not R.jt(R.B.get("over"))
	_check(R.sideCP("enemy") <= R.B["cp0"]["enemy"] * 0.35 and fights_on == R.jt(R.B["hunterNoRout"]), "rules: %s Hunter with one ship left %s" % [fac, "fights on" if fights_on else "breaks"])
	var stop: Dictionary = c.findNode(c.availableNodes()[0])
	stop["type"] = "battle"
	for enc: String in c.ENCOUNTERS:
		stop["enc"] = enc
		var row := View.stop(c, stop)
		var text := str(row["objective"]); var own := str(c.ENCOUNTERS[enc]["d"])
		if not fights_on or not own.contains("35%"):
			_check(row["hunter"] and text.begins_with(own) and not text.contains(LAST), "%s Hunter, %s: the encounter's own words stand" % [fac, enc])
		else:
			_check(row["hunter"] and text.begins_with(LAST) and text.to_lower().contains("destroy every enemy ship") and not text.contains("35%") and not text.to_lower().contains("break their fleet"),
				"%s Hunter, %s: no rout promised: %s" % [fac, enc, text])
	stop["enc"] = "rout"
	if fights_on: _check(View.stop(c, stop)["objective"] == LAST + " Destroy every enemy ship.", "%s Hunter: the plain engagement is two short sentences" % fac)
	return fights_on


func _battle(extra: Dictionary) -> Variant:
	var api := API.new()
	_check(api.load_rules() == "", "the battle rules load")
	var R = api.R
	R.UID = 1; R.rng.rnd_seed(7); R.AI_LEVEL = "veteran"
	var run := {"admiral": "vex", "fac": "sunward", "credits": 0, "cpCap": 40, "sector": 1, "relics": [], "inventory": [], "fleet": [], "boons": [],
		"patrons": [], "stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": []}
	R.RUN = run
	for t in FLEET: run["fleet"].append(R.newShip(t, false))
	run["flagUid"] = run["fleet"][0]["uid"]
	var cfg := {"col": 3, "seed": 7, "obj": "rout", "shape": "open", "map": "belt", "dep": "line"}
	cfg.merge(extra)
	api.new_battle(run, cfg)
	return R


func _kill(R, u) -> void:
	u["hp"] = 0
	R.killUnit(u, null)
