extends SceneTree
# Issue 1402, reward card layout A "Wreck ledger list" (Ryan's pick, Nov 29 2026). The real victory card from the campaign:
# one number chip per wreck, a number key picks a wreck without taking it, R / C / T pick the salvage, Enter confirms.
# Issue 4864 (M1A): the richest wreck's scrap is picked to start, on one line, and the prize cards open on Change.
# Fails on the old card, where every choice was its own panel and the number keys took salvage at once.
# With a picture folder: godot --path godot --resolution 1920x1080 --script res://ui/campaign/test/wreck_ledger_1402_test.gd
#   -- --shots DIR   writes RC1402_A_2_wrecks.png and RC1402_A_4_wrecks.png at 1280x720 with provenance sidecars.
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const Picture = preload("res://tools/picture_provenance.gd")

class Ear extends Node:
	var heard := []
	func play(cue: String) -> void:
		heard.append(cue)


class RewardUI extends CampaignUI:
	func _map() -> Control: return Control.new()

var C
var ui: CampaignUI
var failures := 0
var shots := ""

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if ok: print("PASS: " + message)
	else:
		failures += 1
		printerr("FAIL: " + message)

func frames(n := 5) -> void:
	for i in n: await process_frame

func setup() -> bool:
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr(err); return false
	C.fixed_clock = true
	C.teaching_tips = false
	if is_instance_valid(ui):
		root.remove_child(ui); ui.queue_free()
	ui = RewardUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	C.rng.rnd_seed(1402)
	C.newRun("vex", "sunward")
	var ship = C.newShip("penitent")
	ship["name"] = "Bright Censure"
	C.RUN["fleet"] = [ship]
	C.RUN["inventory"] = []
	C.RUN["credits"] = 500
	C.ensureFlagship()
	C.mapScreen()
	return true

func directorate(cls: String) -> String:
	for id in C.HULLS:
		if C.HULLS[id].get("fac") == "meridian" and str(C.HULLS[id].get("cls")) == cls and C.factionGate("meridian", id) == null:
			return id
	return ""

func wrecks(count: int) -> Array:
	# The mock-up's fleet (PR 2259), with the hull names from docs/ship_pipeline/FLEET.md.
	var rows := [
		{"name": "Cordon destroyer", "cls": "Destroyer", "cause": "blast", "wk": ["lance"]},
		{"name": "Meridian picket", "cls": "Frigate", "cause": "blast", "wk": ["battery"]},
		{"name": "Vanguard cruiser", "cls": "Cruiser", "cause": "big"},
		{"name": "Dominion battleship", "cls": "Battleship", "cause": "melt"},
	]
	var out := []
	for row in rows.slice(0, count):
		var tpl := directorate(row["cls"])
		var w: Dictionary = row.duplicate()
		w["tpl"] = tpl; w["fac"] = "meridian"; w["cp"] = C.HULLS[tpl]["cp"] if tpl != "" else 2; w["by"] = "Bright Censure"
		out.append(w)
	return out

func victory(count: int) -> void:
	var node = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]
	C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": count, "rounds": 3 + count, "lost": [], "xp": [], "wrecks": wrecks(count)})

func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code; e.pressed = true
	ui._unhandled_input(e)

func ledger() -> Control:
	return ui.modal_box.find_child("WreckLedger", true, false)

func texts(node: Node) -> String:
	var out := PackedStringArray()
	for l in node.find_children("*", "Label", true, false): out.append(l.text)
	for r in node.find_children("*", "RichTextLabel", true, false): out.append(r.get_parsed_text())
	return "\n".join(out)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--shots")
	if at >= 0:
		shots = args[at + 1] if at + 1 < args.size() else ""
		if shots == "" or DisplayServer.get_name() == "headless":
			printerr("FAIL: --shots needs a folder and a window"); quit(1); return
		await capture()
		quit(1 if failures > 0 else 0)
		return
	if not setup(): quit(1); return
	for cls in ["Destroyer", "Frigate", "Cruiser", "Battleship"]:
		check(directorate(cls) != "", "the fixture has a Directorate " + cls)
	check(HT.code_for("meridian", "Battleship") == "H10_23", "the Dominion battleship is hull H10_23 (FLEET.md)")
	victory(4)
	var before := JSON.stringify(C.RUN)
	await frames()
	key(KEY_2)
	key(KEY_1)
	await frames()
	check(JSON.stringify(C.RUN) == before, "opening the card and picking wrecks changes nothing in the run (RULEBOOK 9.9)")
	var l := ledger()
	check(l != null, "the victory card shows the wreck ledger (layout A)")
	if l == null: quit(1); return
	var list: Node = l.find_child("WreckList", true, false)
	check(list != null and list.get_child_count() == 4, "one number chip per wreck")
	l.select(l.best)
	l.choose("cred")
	check(l.wrecks.all(func(w): return w["yield"]["cred"] <= l.wrecks[l.best]["yield"]["cred"]) and texts(l.line).begins_with("AUTO-SCRAP\n" + l.wrecks[l.best]["name"]),
		"the default is the wreck that pays the most scrap (%s)" % texts(l.line).replace("\n", " / "))
	var ear := Ear.new()
	var old_sound = Kit.sound
	Kit.sound = ear
	list.get_child(0).pressed.emit()
	l.find_child("Pick_mod", true, false).pressed.emit()
	Kit.sound = old_sound
	check(ear.heard == ["ui_click", "ui_click"], "wreck and salvage presses each click once without hover")
	ear.free()
	var names := ["Cordon destroyer", "Meridian picket", "Vanguard cruiser", "Dominion battleship"]
	for i in 4:
		# The chip names its own refit and pay on hover. The selected wreck shows its hull below.
		var yields: Dictionary = l.wrecks[i]["yield"]
		var row_words: String = list.get_child(i).tooltip_text
		check(row_words.contains(names[i]), "the ledger lists the " + names[i])
		check(row_words.contains(l.T3.title_case(C.modName(yields["mod"]))) and row_words.contains("+%s credits" % C.numstr(yields["cred"])),
			"row %d names its refit and its credits (%s)" % [i + 1, row_words.replace("\n", " / ")])
		check(texts(list.get_child(i)).contains(str(i + 1)), "row %d shows its number key" % (i + 1))
	var card := texts(ui.modal_box)
	# Issue 4030 R3: battle pay and the node's spoils read as one credit total; the split is the line's hover.
	var tally: Control = ui.modal_box.find_child("VictoryPay", true, false)
	check(tally != null and not card.contains("Battle pay +") and not card.contains("Spoils: +")
		and tally.tooltip_text.contains("Battle pay +") and tally.tooltip_text.contains("Spoils +"),
		"battle pay and the node's spoils read as one total, the split on hover (%s)" % (tally.tooltip_text if tally != null else "none"))
	check(l.selected == 0 and l.pick == "mod", "the first wreck and its refit are picked by the two presses")
	var keep: Button = l.footer.find_child("ConfirmSalvage", true, false)
	check(not texts(l.footer).contains("goes to the hold.") and keep != null and keep.get_meta("go_text", "") == "Send to Hold" and keep.get_meta("go_key", "") == "Enter",
		"the confirm says where the refit goes (Send to Hold, issue 4077: the label is the verb); no extra hold line (R3)")
	var faction = C.RUN["fac"]
	C.RUN["fac"] = "chorus"
	check(l.pick_words("cred") == "Digest " + l.wrecks[0]["name"] and l.summary().ends_with(" biomass"), "the Chorus card and purse name the actual resource")
	C.RUN["fac"] = faction
	var credits: float = C.RUN["credits"]
	key(KEY_4)
	await frames()
	check(C.modal_d != null and C.modal_d["kind"] == "victory" and C.RUN["credits"] == credits, "key 4 picks the fourth wreck without taking salvage")
	l = ledger()
	check(l != null and l.selected == 3 and "mod" in l.options(3) and "cred" in l.options(3), "the Dominion battleship offers a refit and credits")
	check(l.choose("mod"), "the fallback refit can be selected")
	key(KEY_1)
	await frames()
	key(KEY_C)
	await frames()
	check(ledger().pick == "cred" and C.RUN["credits"] == credits, "C picks credits and still takes nothing")
	var paid: float = C.W["wrecks"][0]["yield"]["cred"] if C.W.get("wrecks") is Array else 0.0
	var conf: Button = ledger().footer.find_child("ConfirmSalvage", true, false)
	check(conf != null and conf.get_meta("press_act", "") == "takeSalvage" and conf.get_meta("press_arg", "") == "0:cred" and conf.get_meta("go_text", "") == "Continue"
		and texts(ledger().line).contains(names[0] + "\n+" + C.numstr(paid)), "the line names the pick and its pay, and the confirm takes exactly that pick")
	key(KEY_ENTER)
	await frames()
	check(C.RUN["credits"] == credits + paid and C.RUN["inventory"].is_empty(), "Enter confirms: credits paid once, no refit")
	check(ledger() == null, "the ledger closes after the salvage is taken")
	await pinned_check()
	await missing_row_check()
	await real_input_check()
	await blocked_tow_check()
	await preview_refit_check()
	print("Wreck ledger 1402: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)

func capture() -> void:
	DirAccess.make_dir_recursive_absolute(shots)
	for count in [2, 4]:
		if not setup(): failures += 1; return
		root.size = Vector2i(1920, 1080)
		victory(count)
		await frames(12)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.resize(1280, 720, Image.INTERPOLATE_LANCZOS)
		var file := "RC1402_A_%d_wrecks.png" % count
		check(preload("res://tools/picture_provenance.gd").save_png(img, shots.path_join(file), Picture.capture_stage()) == OK, "saved " + file)


func click(c: Control) -> void:
	# Through the control's own GUI handler, as a mouse press and release inside it.
	for down in [true, false]:
		var m := InputEventMouseButton.new()
		m.button_index = MOUSE_BUTTON_LEFT; m.pressed = down; m.position = c.size * 0.5
		c._gui_input(m)
	await frames()

func push_key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code; e.physical_keycode = code; e.pressed = true
	root.push_input(e)
	await frames()
	var up := e.duplicate(); up.pressed = false
	root.push_input(up)
	await frames()

func pinned_check() -> void:
	var scale_api = preload("res://ui/ui_scale.gd")
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		for scale in [0.9, 1.0, 1.1, 1.2, 1.3]:
			scale_api.set_player(scale)
			if not setup(): return
			victory(4)
			await frames()
			var l := ledger()
			var sc: ScrollContainer = ui._modal_scroll
			var rect: Rect2 = l.confirm.get_global_rect()
			check(root.get_visible_rect().encloses(rect) and rect.position.y >= sc.get_global_rect().end.y and not l.confirm.disabled, "salvage above fold %s at %s" % [size, scale])
			sc.scroll_vertical = 100000
			await frames()
			check(l.confirm.get_global_rect() == rect, "confirmation stays fixed when scrolling")
	scale_api.set_player(1.0)

func missing_row_check() -> void:
	if not setup(): failures += 1; return
	victory(1)
	C.W["wrecks"][0]["yield"]["mod"] = "cogitator"
	C.victoryCard()
	await frames()
	var before := JSON.stringify(C.RUN)
	var l := ledger()
	check(l != null and l.pick == "cred" and l.options(0) == ["mod", "cred"]
		and l.dest_cards.values().any(func(b): return b.get_meta("press_act", "") == "fitWreckRefit"),
		"the single wreck has both choices and a compatible ship")
	if l == null: return
	l.choose("mod")
	for code in [KEY_2, KEY_KP_2]:
		var e := InputEventKey.new()
		e.keycode = code
		check(l.handle_key(e), "the ledger consumes missing row " + OS.get_keycode_string(code))
		await push_key(code)
		check(JSON.stringify(C.RUN) == before and ledger() == l and l.pick == "mod",
			"missing wreck numbers cannot spend the choice")
		if ledger() != l: return
	for i in 2:
		await push_key(KEY_R)
		await push_key(KEY_C)
	check(l.pick == "cred" and ui._modal_acts == C.modal_d["acts"] and ui._number_actions(ui._modal_acts).is_empty(),
		"credits preview keeps no stale fit actions or generic number shortcuts")
	await push_key(KEY_3)
	await push_key(KEY_KP_3)
	check(JSON.stringify(C.RUN) == before and ledger() == l and l.pick == "cred",
		"a digit after C cannot fit the previous refit or claim credits")

func real_input_check() -> void:
	# Artoo on e78dc68c: rows are previews (pickable again), and Enter after a click still confirms.
	if not setup(): failures += 1; return
	victory(4)
	await frames()
	var list: Node = ledger().find_child("WreckList", true, false)
	for i in 4:
		ledger().select(i)
		var art: TextureRect = ledger().detail.find_child("Hull", true, false)
		check(art != null and art.texture != null and texts(ledger().detail).contains(ledger().wrecks[i]["name"]), "row %d shows its hull outline" % (i + 1))
	await click(list.get_child(0))
	await click(list.get_child(1))
	await click(list.get_child(0))
	check(ledger().selected == 0, "click A, B, then A again picks A (rows stay pickable)")
	await click(ledger().find_child("Pick_cred", true, false))
	check(ledger().pick == "cred", "clicking the Scrap card picks it")
	var credits: float = C.RUN["credits"]
	var paid: float = C.W["wrecks"][0]["yield"]["cred"]
	await push_key(KEY_ENTER)
	check(C.RUN["credits"] == credits + paid and ledger() == null, "Enter after clicks confirms the shown pick through the real input path")

func blocked_tow_check() -> void:
	if not setup(): failures += 1; return
	C.RUN["fac"] = "hullbreakers"
	var towable: Array = C.HULLS.keys().filter(func(id):
		return C.HULLS[id].get("fac") == "hullbreakers" and float(C.HULLS[id]["cp"]) <= 2 and C.factionGate("hullbreakers", id) == null)
	check(not towable.is_empty(), "the fixture has a towable Hullbreaker hull")
	if towable.is_empty(): return
	var hull: String = towable[0]
	C.RUN["cpCap"] = C.fleetCP() + float(C.HULLS[hull]["cp"])
	var node = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]; C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": [{"name": "Broken Crown", "tpl": hull, "cp": C.HULLS[hull]["cp"], "cause": "blast"}]})
	await frames()
	check("tow" in ledger().options(0), "a wreck can be towed while there is room")
	C.RUN["cpCap"] = C.fleetCP()
	C.victoryCard()
	await frames()
	var l := ledger()
	check(not "tow" in l.options(0) and not l.choose("tow"), "a tow over the command-point cap cannot be picked")
	check(texts(l).contains("No command points left to tow this wreck."), "the ledger still says why the tow is blocked")


func preview_refit_check() -> void:
	if not setup(): failures += 1; return
	victory(1); C.W["wrecks"][0]["yield"]["mod"] = "crystal"; C.victoryCard(); await frames()
	var before: String = JSON.stringify(C.RUN)
	var l: Control = ledger(); var p: Button = l.preview_refit
	check(p != null and p.is_visible_in_tree() and p.text == l.T3.title_case(C.modName("crystal")) and p.icon != null and not p.get_meta("commit", false) and not p.get_meta("finish", false), "single collapsed wreck shows PreviewRefit")
	var ear := Ear.new(); var old_sound = Kit.sound; Kit.sound = ear
	for down: bool in [true, false]:
		var m := InputEventMouseButton.new()
		m.button_index = MOUSE_BUTTON_LEFT; m.pressed = down; m.position = p.get_global_rect().get_center(); m.global_position = m.position
		root.push_input(m, true)
	await frames(); Kit.sound = old_sound
	check(ear.heard.filter(func(c): return c != "ui_hover") == ["ui_click"], "PreviewRefit plays one quiet click")
	ear.free()
	check(l.open and l.pick == "mod" and not p.is_visible_in_tree() and p.icon == null and l.change.text == "Hide" and l.change.icon == null and l.confirm.get_meta("go_text", "") == "Send to Hold" and l.confirm.has_focus() and JSON.stringify(C.RUN) == before, "PreviewRefit opens chooser without committing")
	await click(l.find_child("Pick_cred", true, false))
	l.change.pressed.emit(); await frames()
	check(not l.open and l.pick == "cred" and p.is_visible_in_tree() and l.change.icon == null and l.confirm.get_meta("go_text", "") == "Continue" and JSON.stringify(C.RUN) == before, "toggling back restores 2A and clears stale state")
	var credits: float = float(C.RUN["credits"]); var paid: float = float(C.W["wrecks"][0]["yield"]["cred"])
	l.confirm.pressed.emit(); await frames()
	check(C.RUN["credits"] == credits + paid and C.RUN["inventory"].is_empty() and ledger() == null, "1-click scrap confirm still pays once")
