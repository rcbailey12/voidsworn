extends SceneTree
## Issue 4513 (Refs 4366, 4482), headless:
##   1. Route details promises only wins the battle pays: no 35% CP rout from a Hunter whose fleet never breaks. Which
##      Hunters those are is read from a real battle (rules.gd hunterNoRout), never from a list here.
##   2. The shared button builders show Title Case, on the button's own words and its measured width.
##   3. A button's text stays as its caller wrote it where checks and the playtest driver find it by that text.
##   4. Event and repair choices are sentences and print as the rules write them.
## Run: godot --headless --path godot --script res://ui/test/button_casing_burn4_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const View := preload("res://campaign/campaign_view.gd")
const Debrief := preload("res://ui/campaign/debrief_ledger.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const LAST := "This Hunter fights to the last ship."

var C: Campaign
var ui: CampaignUI
var fails := 0


func _init() -> void:
	Guard.arm(self, "button_casing_burn4_check", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok: fails += 1


func _run() -> void:
	C = Campaign.new()
	check(C.load_tables() == "", "the campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.seed_rng(4513)
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	C.newRun("vex", "sunward")
	var last: Array = C.HUNTER_FAC.keys().filter(_hunter)
	last.sort()
	check(last == ["eclipse", "sunward"], "only Sunward and Eclipse Hunters fight to the last ship: %s" % [last])
	_buttons()
	await _hud()
	_choices()
	ui.free()
	print("button_casing_burn4_check: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


# True when a real battle against this faction's Hunter has no rout. Every encounter's short line must agree with it.
func _hunter(fac: String) -> bool:
	var others: Array = C.HUNTER_FAC.keys().filter(func(f: String) -> bool: return f != fac)
	C.RUN["hunterAssign"] = [fac, others[0], others[1]]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["hunterStrike"] = true
	var active: Dictionary = C.hunterActive()
	var api := API.new()
	check(active["fac"] == fac and api.load_rules() == "", "%s Hunter holds this sector" % fac)
	api.new_battle(C.RUN, {"kind": "elite", "fac": fac, "hunter": C.hunterBattleCfg(), "col": 3, "seed": 7, "obj": "rout", "shape": "open", "map": "belt", "dep": "line"})
	var no_rout: bool = api.R.jt(api.R.B["hunterNoRout"])
	var stop: Dictionary = C.findNode(C.availableNodes()[0])
	stop["type"] = "battle"
	for enc: String in C.ENCOUNTERS:
		stop["enc"] = enc
		var row := View.stop(C, stop)
		var said := ui._objective_line(row)
		row["hunter"] = false
		var plain := ui._objective_line(row)
		var routs := plain.contains("35% CP") or plain.contains("break their fleet")
		if no_rout and routs:
			check(said.begins_with(LAST) and said.to_lower().contains("destroy every enemy ship.") and not said.contains("35%") and not said.contains("break their fleet") and said.length() <= Kit.text_cap("Campaign map", "objective")[0],
				"%s Hunter, %s: no rout promised: %s" % [fac, enc, said])
		else:
			check(said == plain and said != "", "%s Hunter, %s: the encounter's own words stand: %s" % [fac, enc, said])
		if no_rout and enc == "rout": check(said == LAST + " Destroy every enemy ship.", "%s Hunter: the plain engagement is two short sentences" % fac)
	return no_rout


# What the player reads, which is also what the button measures. raw: the text finders look the button up by.
func _reads(b: Button, want: String, raw := "") -> void:
	var probe := Button.new()
	probe.text = want
	probe.add_theme_font_override("font", b.get_theme_font("font"))
	probe.add_theme_font_size_override("font_size", b.get_theme_font_size("font_size"))
	for state: String in ["normal", "hover", "pressed", "disabled", "focus", "hover_pressed"]: probe.add_theme_stylebox_override(state, b.get_theme_stylebox(state))
	probe.custom_minimum_size = b.custom_minimum_size
	root.add_child(probe)
	check(b.atr(b.text) == want and is_equal_approx(probe.get_combined_minimum_size().x, b.get_combined_minimum_size().x), "a button reads \"%s\", want \"%s\"" % [b.atr(b.text), want])
	if raw != "": check(b.text == raw, "its text is still \"%s\"" % raw)
	probe.free()


func _buttons() -> void:
	var box := VBoxContainer.new()
	root.add_child(box)
	var made := [[Kit.button("View loss record", 1.0), "View Loss Record"], [Kit.link("New run", 1.0), "New Run"],
		[Kit.tab_button("Hall of the fallen", 1.0, true, Color.WHITE), "Hall of the Fallen"], [Kit.button("Save and Quit", 1.0), "Save and Quit"]]
	for pair: Array in made:
		box.add_child(pair[0])
		_reads(pair[0], pair[1], (pair[0] as Button).text)
	Kit.disclosure(box, "Offer details", "Shipyard list", 1.0)
	var fold := box.get_child(-2) as Button
	_reads(fold, "Offer Details", "Offer details")
	check(fold.get_meta("disclosure", "") == "Offer details", "a disclosure keeps its key")
	var page := Debrief.new()
	root.add_child(page)
	_reads(page._link_in(box, "Core sync S", Callable(self, "_noop")), "Core Sync", "Core sync")
	_reads(page._exit_in(box, "Pick a faction", Callable(self, "_noop")), "Pick a Faction")
	for made_ui: Array in [[ui._desk_button("Run options: alternate fleet", Callable(self, "_noop"), "quiet"), "Run Options: Alternate Fleet"], [ui._chrome_button("Map key", Callable(self, "_noop")), "Map Key"]]:
		box.add_child(made_ui[0])
		_reads(made_ui[0], made_ui[1])
	page.free()
	box.free()


func _noop() -> void: pass


func _hud() -> void:
	var h := HUD.new()
	root.add_child(h)
	for _i in 3: await process_frame
	h.show_tipcard("t", "Tip", "Words.")
	_reads(h.tipcard.find_children("*", "Button", true, false)[0], "Got It", "Got it")
	for brief: bool in [true, false]:
		h.show_end("Victory", "They broke.\n3 enemy ships destroyed, 0 of yours lost, in 6 rounds.\n\nWell fought." if brief else "Won.", true, true, "Continue to battle rewards")
		_reads(h._end_first, "Continue to Battle Rewards", "Continue to battle rewards")
	h.show_end("Defeat", "Lost.", false)
	_reads(h._end_first, "Fight Again", "Fight again")
	h.free()


func _choices() -> void:
	for act: String in ["eventChoice", "repairStop"]:
		var row := ui.choice("Tow the wreck and pay the crew.", "It costs a jump.", act, 0, [[act, "0", 1]])
		var words := row.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.atr(l.text))
		check("Tow the wreck and pay the crew." in words and "It costs a jump." in words, "%s: a choice prints as the rules write it: %s" % [act, words])
		row.free()
