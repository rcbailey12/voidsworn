extends SceneTree

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const HUD := preload("res://ui/battle/hud.gd")
const View := preload("res://campaign/campaign_view.gd")

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var c := Campaign.new()
	var error := c.load_tables()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	c.fixed_clock = true
	_reinforcements(c)
	var ui := UI.new()
	root.add_child(ui)
	ui.C = c
	for fac in ["eclipse", "chorus"]:
		var description := ui._cmd_text({"id": "iron"}, fac)
		_check(description.contains("40% less hull damage") and not description.contains("50%"),
			fac + ": Iron shows the base hull damage reduction")
	_mastery(c, ui)
	_hunter(c, ui)
	_selection(c, ui)
	_repairs_and_joins(c, ui)
	_battle_tips(c)
	ui.free()
	quit(0 if failures == 0 else 1)


func _reinforcements(c: Campaign) -> void:
	var starters := {"sunward": "warden", "hullbreakers": "c_raider", "glasswrights": "i_wisp",
		"eclipse": "d_scythe", "chorus": "b_drone", "meridian": "h_picket"}
	for fac in starters:
		_new_run(c, fac)
		c.RUN["fleet"].resize(1)
		c.RUN.erase("reinf")
		c.saveRun()
		c.load_save_text(c.save_text())
		c.act("continueRun")
		var cfg := {"kind": "battle", "fac": c.RUN["map"]["fac"], "seed": 1151}
		c.battleScreen(cfg)
		var fleet: Array = c.RUN["fleet"]
		_check(fleet.size() == 2 and fleet[1]["tpl"] == starters[fac] and c.B["units"][1]["tpl"] == starters[fac],
			fac + ": the right starter joins a one-ship fleet after loading")
		# Reopen a checkpoint that already received the sector's ship. Old Warden
		# grants are saved fleet entries and must neither change nor be given twice.
		c.RUN["fleet"] = [c.newShip("warden")]
		c.ensureFlagship()
		c.saveRun()
		c.load_save_text(c.save_text())
		c.act("continueRun")
		c.battleScreen(cfg)
		fleet = c.RUN["fleet"]
		_check(fleet.size() == 1 and fleet[0]["tpl"] == "warden" and c.RUN.get("reinf") == 1,
			fac + ": an existing Warden and the used sector grant survive reload")


func _mastery(c: Campaign, ui: UI) -> void:
	c.META["mastery"]["vaelen"] = 440.0
	c.META["lineage"] = {"vaelen": {"picks": ["A:0:0", "B:0:0", "C:0:0"], "capstone": 0, "respecs": 0}}
	var panel := ui._capstone_mastery("vaelen")
	var text := _text(panel)
	# Issue 4049 Package 2A: the capstone steps are the one bar's top three thresholds (Mastery III at LINEAGE_XP[11])
	_check("Placeholder:" not in text and "Mastery I: Proven Doctrine (earned)" in text and (c.numstr(c.capstoneMasteryXP(3)) + " XP") in text,
		"mastery hides unfinished descriptions and keeps the earned tiers and XP")
	panel.free()
	var perk: Dictionary = c.CAPSTONE_MASTERY_PERKS[0]
	var old = perk["d"]
	perk["d"] = "Authored description for this fixture."
	panel = ui._capstone_mastery("vaelen")
	_check("Authored description for this fixture." in _text(panel), "mastery shows real descriptions when present")
	panel.free()
	perk["d"] = old


func _hunter(c: Campaign, ui: UI) -> void:
	for fixture in [[1, ["hullbreakers", "meridian", "hullbreakers"], true, "third-sector return"],
			[1, ["hullbreakers", "meridian", "glasswrights"], false, "no return"],
			[2, ["meridian", "hullbreakers", "glasswrights"], false, "last sector, different hunter"],
			[1, ["hullbreakers", null, null], true, "legacy assignment carries forward"]]:
		_new_run(c, "sunward")
		c.RUN.merge({"sector": fixture[0], "hunterAssign": fixture[1],
			"hunters": {"hullbreakers": c.newHunter("hullbreakers")}, "hunter": null}, true)
		var outgoing: Dictionary = c.hunterActive()
		outgoing["met"] = fixture[0]
		outgoing["seen"] = {"ion": 10}
		c._advance_sector()
		ui._modal(c.modal_d)
		var text := _text(ui.modal_box)
		_check(("ADAPTED TO YOU" in text) == fixture[2] and outgoing["adapt"].has("shields"),
			"Hunter " + fixture[3] + ": banner follows the remaining assignments; adaptation still happens")
		for child in ui.modal_box.get_children(): child.free()
	_new_run(c, "sunward")
	var n: Dictionary = c.hunterActive()
	n["weak"] = ["slow"]; n["revealed"] = []; n["traits"] = ["zeal"]
	for pair in [["f", "her"], ["n", "it"], ["m", "him"]]:
		n["g"] = pair[0]
		var lines := str(View.hunter_dossier(c))
		_check("win against %s to learn it" % pair[1] in lines and "Close assault" in lines, "Dossier renders the current Hunter pronouns and trait name: " + pair[0])


func _selection(c: Campaign, ui: UI) -> void:
	var expected := {"sunward": ["After moving 2 or more hexes", "flank guns deal 45% more damage", "Brace covers one adjacent ally facing the same way"], "meridian": ["sync", "back away", "Lose the command ship"],
		"hullbreakers": ["Boarding crews", "rocket pods", "cannot field lance"], "chorus": ["each round", "ship kills", "no shields"],
		"glasswrights": ["Shields refill", "after firing", "cannot Brace"], "eclipse": ["reassembles next round", "Fold drives", "no shields"]}
	for fac in c.RUN_FACTIONS:
		c.picked_faction = fac; c.picked_admiral = "anuket" if fac == "eclipse" else ""
		c.admiralScreen()
		ui._acts = c.page["acts"]
		var panel: Control = ui._desk()   # issue 1217: the faction and admiral desk
		var txt := _text(panel)
		_check(expected[fac].all(func(s): return s in txt) and "sets your ships and shipyards" not in txt,
			fac + ": selection shows two live mechanics and their tradeoff")
		if fac == "sunward":
			_check("premium" not in txt and "before rounding" not in txt, "Sunward desk leaves prices to the shipyard")
		if fac == "eclipse":
			_check("Every ship deals +30% damage" in txt and "Any ships carrying torpedoes" in txt,
				"Ostrel's selection text describes fleet damage and conditional reload")
		panel.free()


func _repairs_and_joins(c: Campaign, ui: UI) -> void:
	_new_run(c, "eclipse")
	c.RUN["heat"] = ["h_coffers"]
	c.RUN["credits"] = 1000
	c.RUN["map"]["cond"] = null
	c.RUN["cpCap"] = 30
	var ship: Dictionary = c.RUN["fleet"][0]
	ship["hp"] = c.derive(ship)["maxHp"] - 10
	var yard := {"id": "truth-yard", "type": "shipyard", "stock": {"hulls": ["d_scythe"], "mods": [], "sold": []}}
	c.shipyardScreen(yard)
	ui._acts = c.page["acts"]
	var panel: Control = ui._shipyard()
	_check("Repairs cost 1.25 credits per 2 hull, rounded up" in _text(panel) and ui._yard_bar.text == "Repair entire fleet for 7",
		"Lean coffers changes both the shipyard rate and the quoted repair bill")
	panel.free()
	c.act("repairAll")
	_check(c.RUN["credits"] == 993, "the displayed repair bill is the price paid")
	# Restrict the name pool to exercise the actual shop, event and prize messages without relying on a name draw.
	var names: Array = c.FNAMES["eclipse"]; var more: Array = c.MORE_SHIP_NAMES["eclipse"]
	c.FNAMES["eclipse"] = ["The Unbroken"]; c.MORE_SHIP_NAMES["eclipse"] = []
	for s in c.RUN["fleet"]: s["name"] = "Ship " + str(s["uid"])
	c.act("buyHull", "d_scythe")
	_check("The Unbroken joins the fleet." in c.toasts, "a purchased ship with The in its name joins with one article")
	c.RUN["fleet"].pop_back()
	var lines: Array = c.applyOutcome({"shipRaw": "d_scythe"})
	_check(lines.any(func(l): return l.begins_with("The Unbroken joins the fleet under ")), "an event ship joins with one article")
	c.RUN["fleet"].pop_back()
	c.FNAMES["eclipse"] = names; c.MORE_SHIP_NAMES["eclipse"] = more
	c.RUN["reward"] = {"kind": "elite", "prizes": [{"tpl": "d_scythe", "name": "The Unbroken", "cp": 1, "hpf": 1}], "prizeSel": ["add"], "wrecks": [], "stage": "prize", "modOffer": null}
	c.W["rw"] = {"k": "mod"}
	c.ACT_prizeConfirm()
	_check("The Unbroken joins." in c.toasts, "a prize ship joins with one article")


func _battle_tips(c: Campaign) -> void:
	c.rng.rnd_seed(1144)
	c.META = c.defaultMeta()
	c.META["admirals"]["anuket"] = true
	c.newRun("anuket", "eclipse")
	c.RUN["heat"] = ["h_cmd"]
	c.RUN["fleet"].append(c.newShip("harrow"))
	var api := API.new(); api.load_rules()
	api.new_battle(c.RUN, {"kind": "battle", "fac": "meridian", "seed": 1147, "enemies": [{"tpl": "h_picket"}]})
	var alive: Array = api.R.alive("player")
	var harrows: Array = alive.filter(func(u): return str(u.get("tpl", "")) == "harrow")
	var jackals: Array = alive.filter(func(u): return str(u.get("tpl", "")) == "d_jackal")
	var scythes: Array = alive.filter(func(u): return str(u.get("tpl", "")) == "d_scythe")
	var captured_torps: Array = []
	var jackal_torps: Array = []
	var other_torps: Array = []
	for u in alive:
		var tpl := str(u.get("tpl", ""))
		for w in u["weapons"]:
			if w["k"] == "torp":
				if tpl == "harrow": captured_torps.append(w)
				elif tpl == "d_jackal": jackal_torps.append(w)
				else: other_torps.append(w)
	# Issue 1988: native Eclipse destroyers (d_jackal) carry Shade torpedoes alongside captured torpedo hulls, while d_scythe frigates do not.
	_check(harrows.size() > 0 and jackals.size() > 0 and scythes.size() > 0
		and not captured_torps.is_empty() and harrows.all(func(u): return u["weapons"].any(func(w): return w["k"] == "torp"))
		and not jackal_torps.is_empty() and jackals.all(func(u): return u["weapons"].any(func(w): return w["k"] == "torp"))
		and scythes.all(func(u): return u["weapons"].all(func(w): return w["k"] != "torp"))
		and other_torps.is_empty(),
		"Ostrel's fleet carries torpedoes on both the captured Harrow and native Eclipse d_jackal destroyers (not d_scythe frigates)")
	_check(api.command_info()["next"] == "", "Slow orders correctly predicts no power increase from Round 1 to Round 2")
	c.RUN["heat"] = []
	var data := api.command_info()
	var h := HUD.new(); root.add_child(h)
	h.set_command(data.label, true, true, false, Battle._command_tip(data))
	# This exercises the real hover hit region, not just the formatter.
	h.ledger.layout()
	h.ledger._orders(20, 10, 440, 190, {})
	_check(h.ledger.hits.any(func(x): return x["act"] == "command" and "+30% damage" in x["tip"] and "Wait one round for power 2" in x["tip"] and "+45% damage" in x["tip"]),
		"the Command hover shows the present effect and the next round's stronger effect before use")
	_check(h.ledger.hits.any(func(x): return x["act"] == "command" and "Rider: Ships that land a rear-arc hit this round gain +10% critical chance." in x["tip"]),
		"issue 1651: the Command hover carries Anuket's rider line")
	for w in captured_torps: w["fired"] = true; w["cdLeft"] = 2
	for w in jackal_torps: w["fired"] = true; w["cdLeft"] = 2
	_check(api.command()
		and captured_torps.all(func(w): return w["fired"] and w["cdLeft"] == 0)
		and jackal_torps.all(func(w): return w["fired"] and w["cdLeft"] == 0),
		"Ostrel reloads both captured Harrow and native Eclipse d_jackal torpedoes")
	_check("Glasswright ships alone" in h.ledger.keyword_tip("Fired"), "Fired tooltip names the only movement exception")
	h.free()
	var b := Battle.new(); b.TBL = api.R.TB
	_check("most damaged adjacent ally facing the same way" in b._brace_tip({"fac": "sunward"})
		and "adjacent ally" not in b._brace_tip({"fac": "meridian"}) and "cannot Brace" in b._brace_tip({"fac": "glasswrights"}),
		"Brace text follows hull faction and only promises Sunward cover where it applies")
	_check(b._class_label("Tomb-ark") == "Archive-ship" and b._class_label("Bio-titan") == "Colossus" and b._class_label("Battle-barge") == "Claimship",
		"battle display class names use the existing alias table")
	b.free()


func _new_run(c: Campaign, fac: String) -> void:
	c.rng.rnd_seed(1144)
	c.META = c.defaultMeta()
	for id in c.ADMIRALS:
		if c.ADMIRALS[id]["fac"] == fac:
			c.newRun(id, fac)
			return


func _text(node: Node) -> String:
	var text := ""
	if node is Label or node is RichTextLabel: text = node.text + "\n"
	if node is Control and (node as Control).tooltip_text != "": text += (node as Control).tooltip_text + "\n"   # moved to hover still counts (R177)
	for child in node.get_children(): text += _text(child)
	return text


func _check(ok: bool, message: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + message)
	if not ok: failures += 1
