extends SceneTree
# Headless property check; --shots DIR also captures the same real UI at 1920x1080.
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const JSM = preload("res://rules/jsm.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")   # issue 3894: the debrief is on the Tier 3 kit
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
var failures := 0
var C
var ui
var shots := ""

func check(ok: bool, message: String) -> void:
	if not ok: failures += 1; printerr("FAIL: " + message)

func _initialize() -> void: run.call_deferred()

func frames(n := 4) -> void:
	for i in n: await process_frame

func fixture(state: String, fac := "voidsworn", admiral := "vex") -> void:
	C.rng.rnd_seed(805)
	C.META = C.migrateMeta(C.defaultMeta()); C.META["opts"]["playtestAll"] = false
	C.META["renown"] = 34; C.META["stats"]["losses"] = 0 if state == "first_loss" else 2
	C.META["stats"]["wins"] = 1
	C.META["mastery"][admiral] = 10
	for id in C.shadowAdmirals(fac, admiral): C.META["mastery"][id] = 2 + C.shadowAdmirals(fac, admiral).find(id) * 1.25
	C.META["heirs"][fac] = C.shadowAdmirals(fac, admiral)[0]
	C.tel_log.clear(); C.RUN = null; C.SAVED_RUN = null
	C.META["admirals"][admiral] = true
	C.newRun(admiral, fac)
	var R = C.RUN
	R["sector"] = 3 if state in ["win", "rim_loss"] else 2
	R["stats"] = {"battles": 6, "elites": 1, "bosses": 1, "kills": 24, "lost": 2}
	R["t0"] = C.now_ms() - 47 * 60000
	var flag = C.flagshipOf()
	for ship in R["fleet"]: ship["car"] = {"dealt": 612, "kills": 7, "battles": 6}
	if state in ["loss", "rim_loss", "first_loss"]:
		# Ordinary play's UI retains the last real flagship before applyBattle removes it.
		ui._end_live_run = R; ui._end_last_flagship = flag.duplicate(true)
		R["fleet"] = []
	if state == "empty": R["fleet"] = []; ui._end_last_flagship = {}
	R["fallen"] = C._migrate_fallen([{"name": "Ilse Marrow", "ship": "Last Light", "fac": fac, "rank": 1, "sector": 2}], fac, "test")
	for i in 6:
		R["sector"] = 1 + i / 2 if state in ["win", "rim_loss"] else 1 + i / 3
		C.tel("battle_end", {"kind": "boss" if i == 3 else "battle", "result": "win", "lost": 1 if i in [2, 4] else 0})
	R["sector"] = 3 if state in ["win", "rim_loss"] else 2
	var patrons = C.PATRONS.keys()
	R["coreSync"] = {patrons[0]: 9.0}; C.META["favour"][patrons[0]] = 13.0
	if state == "zero":
		R["stats"] = {"battles": 0, "elites": 0, "bosses": 0, "kills": 0, "lost": 0}
		R["sector"] = 1; R["t0"] = 0; R["coreSync"] = {}; C.tel_log.clear(); C.META["heirs"].erase(fac)
	if state in ["battle_loss", "first_battle"]:
		if state == "first_battle":
			C.META = C.migrateMeta(C.defaultMeta())
			C.META.opts.playtestAll = false
			C.tel_log.clear()
			C.newRun("vex", "voidsworn")
			R = C.RUN
		var api := preload("res://rules/battle_api.gd").new()
		check(api.load_rules() == "", "battle rules loaded")
		api.new_battle(R, {"campaign": true, "node": R["map"]["cols"][0][0]["id"], "seed": 2082, "kind": "battle",
			"obj": "rout", "col": 1, "map": "belt", "shape": "open", "arena": "strip",
			"fac": "hegemony", "enemies": [{"tpl": "h_picket"}]})
		for ship in api.R.caps("player"):
			ship["hp"] = 1.0
			api.R.B["well"] = {"q": ship["q"], "r": ship["r"]}
			api.R.wellTick(ship, [])
			api.R.flush_deferred()
		C.finish_battle("loss", api.R.B)
		return
	C.endRun(state == "win", state == "abandoned")

func lum(c: Color) -> float:
	var f = func(x): return x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)

func contrast(a: Color, b: Color) -> float:
	return (maxf(lum(a), lum(b)) + 0.05) / (minf(lum(a), lum(b)) + 0.05)

# Neon on PR 3931 (issue 3894): heir card words sit on the kit's raised command face, not the page veil, so each label is
# measured against the brightest pixel of the face under its own rows (the 9-patch mapped back to the art), in every
# state the card shows.
func _art_row(y: float, card_h: float, sb: StyleBoxTexture, img_h: int) -> int:
	var tex_h: float = sb.texture.get_size().y
	var sc: float = float(img_h) / tex_h   # art pixels per drawn pixel in the rims
	var mt := sb.texture_margin_top; var mb := sb.texture_margin_bottom
	if y < mt: return int(y * sc)
	if y > card_h - mb: return img_h - 1 - int((card_h - y) * sc)
	var t := (y - mt) / maxf(1.0, card_h - mt - mb)
	return int(mt * sc + t * (img_h - (mt + mb) * sc))

func face_under(sb: StyleBox, card: Control, l: Label) -> Color:
	if not (sb is StyleBoxTexture) or (sb as StyleBoxTexture).texture == null: return Color("#12151a")
	var img: Image = (sb as StyleBoxTexture).texture.get_image()
	if img.is_compressed(): img.decompress()
	var r := l.get_global_rect(); var top := r.position.y - card.global_position.y
	var best := Color.BLACK
	var y0 := clampi(_art_row(top, card.size.y, sb, img.get_height()), 0, img.get_height() - 1)
	var y1 := clampi(_art_row(top + r.size.y, card.size.y, sb, img.get_height()), y0, img.get_height() - 1)
	for y in range(y0, y1 + 1):
		for x in range(int(img.get_width() * 0.25), int(img.get_width() * 0.75), 2):
			var c := img.get_pixel(x, y)
			if c.a > 0.9 and lum(c) > lum(best): best = c
	return best

func heir_card_contrast(tag: String) -> void:
	var worst := 99.0; var worst_t := ""
	for card in ui.debrief.cards:
		for l in card.get_parent().find_children("*", "Label", true, false):
			if not l.is_visible_in_tree(): continue
			for st in ["normal", "hover", "disabled"]:
				var c := contrast(l.get_theme_color("font_color"), face_under(card.get_theme_stylebox(st), card, l))
				if c < worst: worst = c; worst_t = l.text + " on " + st
	check(not ui.debrief.cards.is_empty() and worst >= 4.5, tag + ": heir card words hold 4.5:1 on the kit's button face (worst %.2f, %s)" % [worst, worst_t])

func glyph_rects(l: Label) -> Array:
	# Measure the rendered glyph rows, including wrapped longest names, rather than label boxes.
	var out = []; var font = l.get_theme_font("font"); var fs = l.get_theme_font_size("font_size")
	var text = TextParagraph.new(); text.direction = TextServer.DIRECTION_AUTO; text.alignment = l.horizontal_alignment
	text.width = l.size.x; text.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	text.add_string(l.text, font, fs)
	var y = l.global_position.y
	if l.vertical_alignment == VERTICAL_ALIGNMENT_CENTER: y += maxf(0, (l.size.y - text.get_size().y) * 0.5)
	elif l.vertical_alignment == VERTICAL_ALIGNMENT_BOTTOM: y += maxf(0, l.size.y - text.get_size().y)
	for i in text.get_line_count():
		var sz = text.get_line_size(i); var x = l.global_position.x
		if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER: x += maxf(0, (l.size.x - sz.x) * 0.5)
		out.append(Rect2(Vector2(x, y), sz)); y += sz.y
	return out

func readability(tag: String) -> void:
	var L = ui.debrief; var boxes = []; var worst = 99.0; var strengths = {}
	for item in L.ink:
		var n = item["node"]
		if not n.is_visible_in_tree(): continue
		var actual_size = n.get_theme_font_size("font_size") / L.k
		var actual_color = n.get_theme_color("font_disabled_color" if n is Button and n.disabled else "font_color")
		if not (n is Button and n.disabled): strengths[actual_color] = true   # disabled is a state, not a fourth strength
		check(actual_size >= 16.99, tag + ": 17 px floor: " + item["text"])
		if n is Label and n.get_theme_font("font") == GS.sheet_name(): check(n.get_theme_font_size("font_size") >= GS.px(28, L.k), tag + ": name face floor")
		for bg in [Color.BLACK, Color.WHITE]:
			var backing = bg.blend(Color(0, 0, 0, GS.LEDGER_VEIL_MIN))
			worst = minf(worst, contrast(actual_color, backing))
		if n is Label:
			for rect in glyph_rects(n): boxes.append({"r": rect, "text": n.text})
		elif n is Button:
			var font = n.get_theme_font("font"); var fs = n.get_theme_font_size("font_size")
			var size = font.get_string_size(n.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			var pos = n.global_position + Vector2(0, (n.size.y - size.y) * 0.5)
			if n.alignment == HORIZONTAL_ALIGNMENT_CENTER: pos.x += (n.size.x - size.x) * 0.5
			boxes.append({"r": Rect2(pos, size), "text": n.text})
	check(strengths.size() == 3, tag + ": no extra interface text colours")
	var boxes_in_ember = 0
	var ember_tex = T3.art_texture("t3_cmd_ember_normal", L.k)
	for b in L.find_children("*", "Button", true, false):
		var style = b.get_theme_stylebox("normal")
		if style is StyleBoxTexture and style.texture == ember_tex: boxes_in_ember += 1
	check(boxes_in_ember == 1, tag + ": one ember action box")
	check(strengths.has(UiF2.TEXT_PRIMARY) and strengths.has(UiF2.TEXT_SECONDARY) and strengths.has(UiF2.TEXT_MUTED), tag + ": three text strengths (the kit's text, text_quiet, text_dim)")
	check(worst >= 4.5, tag + ": contrast over black and white: " + str(worst))
	var screen = Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var scrolls_v: bool = L.sheet_scroll != null and L.sheet_content != null and L.sheet_content.size.y > screen.size.y + 1.0
	var content_rect: Rect2 = L.sheet_content.get_global_rect() if scrolls_v else screen
	if scrolls_v:
		check(L.sheet_scroll.get_h_scroll_bar().max_value <= L.sheet_scroll.size.x + 1.0, tag + ": no horizontal scroll")
		check(L.sheet_scroll.scroll_vertical == 0, tag + ": scrolled debrief starts at top headline")
		for item in L.ink:
			var n: Control = item["node"]
			if not n.is_visible_in_tree(): continue
			check(n.size.x > 0.5 and n.size.y > 0.5, tag + ": non-zero box: " + item["text"])
			if n is Label:
				check(n.get_combined_minimum_size().y <= n.size.y + 1.5, tag + ": no vertical clip: " + item["text"])
	for i in boxes.size():
		if scrolls_v:
			var r: Rect2 = boxes[i]["r"]
			check(r.position.x >= -1.0 and r.end.x <= screen.size.x + 1.0, tag + ": within horizontal viewport: " + boxes[i]["text"])
			check(content_rect.grow(1.5).encloses(r), tag + ": inside scrollable sheet: " + boxes[i]["text"])
		else:
			check(screen.grow(1).encloses(boxes[i]["r"]), tag + ": on screen: " + boxes[i]["text"])
		for j in range(i + 1, boxes.size()):
			# Keep the one-pixel inset on both rows without shrinking an empty glyph row below zero.
			var overlap: Rect2 = boxes[i]["r"].intersection(boxes[j]["r"])
			check(overlap.size.x <= 2.0 or overlap.size.y <= 2.0, tag + ": overlap: " + boxes[i]["text"] + " / " + boxes[j]["text"])
	check(contrast(GS.ON_EMBER, GS.MAP_EMBER) >= 4.5, tag + ": action hover contrast")
	print(tag + ": " + str(boxes.size()) + " text rows; contrast " + str(snapped(worst, 0.01)))

func all_text(n: Node) -> String:
	var t = str(n.text) + "\n" if n is Label or n is RichTextLabel or n is Button else ""
	for child in n.get_children(): t += all_text(child)
	return t

func all_tips(n: Node) -> String:
	var t = (str(n.tooltip_text) + "\n") if n is Control else ""
	for child in n.get_children(): t += all_tips(child)
	return t

func key(code: int) -> void:
	var e = InputEventKey.new(); e.keycode = code; e.pressed = true
	ui._unhandled_input(e)

func capture(name: String) -> void:
	if shots == "": return
	await frames(12); await RenderingServer.frame_post_draw
	if preload("res://render/placeholder_guard.gd").stop_if_any(): return
	check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), shots.path_join("DB1_" + name + ".png"), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "capture " + name)
	print("shot DB1_" + name)

func close_failed_defeat_report() -> void:
	check(C.modal_d != null and C.modal_d["kind"] == "defeat_report"
		and not C.modal_d["data"]["summary"]["ship_rollups"].is_empty()
		and C.save_failure_open(), "defeat report covers a pending failed save")
	ui._campaign_action("title")
	ui._campaign_action("closeModal")
	await frames()
	check(C.page["kind"] == "end" and C.modal_d != null and C.modal_d["kind"] == "saveFailed"
		and not ui._end_confirmed, "closing defeat report restores mandatory recovery")

func save_failure_checks() -> void:
	var path := "user://debrief_3697_%d.json" % OS.get_process_id()
	var blocked := path.path_join("no_such_folder/save.json")
	C.persist_on = true
	for state in ["win", "loss", "battle_loss"]:
		C.save_path = blocked
		fixture(state)
		await frames()
		var result: String = C.save_text()
		if state == "battle_loss": await close_failed_defeat_report()
		var run: Dictionary = C.page["data"]["run"]
		var carry: Dictionary = run["carry"].duplicate(true)
		check(C.save_failure_open() and not C.last_save_ok and ui.debrief.primary.disabled
			and ui.debrief.exits.all(func(b): return b.disabled), state + " holds the unsaved result")
		ui.debrief.advance()
		ui._end_confirm()
		C.act("closeModal")
		for action in ["title", "newRunScreen", "nextFac", "progTab"]:
			ui._campaign_action(action)
		ui._campaign_action("retrySave")
		check(not ui._end_confirmed and C.page["kind"] == "end" and C.save_failure_open()
			and C.save_text() == result, state + " blocks exits and a failed retry pays nothing twice")
		C.save_path = path
		ui._campaign_action("retrySave")
		await frames()
		check(C.last_save_ok and C.modal_d == null and FileAccess.get_file_as_string(path) == result
			and C.META["renown"] == 34 + carry["ren"] and run["carry"] == carry and not Campaign.has_saved_run(path),
			state + " retry saves the exact profile, log and completed checkpoint once")
		ui._campaign_action("title")
		check(C.page["kind"] == "end" and not ui._end_confirmed, "saving alone does not confirm training")
		if state == "win":
			var heir = C.shadowAdmirals("voidsworn", "vex").back()
			ui.debrief.choose_heir(heir)
			C.save_path = blocked
			ui._end_confirm()
			check(C.save_failure_open() and not ui._end_confirmed, "a failed priority change keeps exits locked")
			C.save_path = path
			ui._campaign_action("retrySave")
			check(JSON.parse_string(FileAccess.get_file_as_string(path))["meta"]["heirs"]["voidsworn"] == heir,
				"retry includes the selected priority admiral")
		else:
			ui._end_confirm()
		ui._campaign_action("title")
		check(C.page["kind"] == "title", state + " allows exit after save and confirmation")
	var previous := FileAccess.get_file_as_string(path)
	C.save_path = blocked
	for state in ["win", "battle_loss"]:
		fixture(state)
		await frames()
		if state == "battle_loss": await close_failed_defeat_report()
		C.save_path = path
		ui._campaign_action("quitWithoutSaving")
		check(C.page["kind"] == "title" and not C.save_failure_open() and FileAccess.get_file_as_string(path) == previous,
			state + " explicit discard leaves the prior profile intact")
		C.save_path = blocked
	C.persist_on = false

func _progression_guidance() -> void:
	fixture("loss")
	await frames()
	var run_data = C.page.data.run
	for id in C.LEGACY: C.META.unlocked[id] = true
	for id in C.HULL_VARIANTS: C.META.variants[id] = true
	C.META.opts.playtestAll = true
	check(ui._end_afford(run_data)[0].is_empty(), "no line reset on an untouched line or paid admirals in playtest")
	ui.debrief.open_detail("admirals"); await frames()
	check(not all_text(ui.debrief.overlay).contains("Unlock for "), "no paid unlock buttons for owned admirals")
	ui.debrief.close_detail()
	C.META.mastery.vex = 75
	check(C.lineagePick("vex:A:0:0") and ui._end_afford(run_data)[0].get("tab") == "mastery", "a purchased pick allows reset guidance")
	C.META.opts.playtestAll = false
	ui.debrief.open_detail("admirals"); await frames()
	check(all_text(ui.debrief.overlay).contains("Unlock for "), "admiral purchase buttons return with progression enabled")
	ui.debrief.close_detail()
	C.META.stats.wins = 0; C.META.stats.losses = 0
	C.admiralScreen()
	var opts = ui._run_options()
	check(all_text(opts).contains("victory or defeat to unlock Threat"), "Threat explains both qualifying outcomes")
	opts.free()

func _progression_checks() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	fixture("first_battle")
	C.act("closeModal")
	await frames()
	var run_data: Dictionary = C.page.data.run
	check(run_data.stats.battles == 0 and run_data.stats.kills < 4 and C.META.renown == 8 and C.masteryXP("vex") == 2,
		"an actual Battle 1 loss pays 8 Renown and 2 XP")
	var progress := all_text(ui.debrief)
	var goal: Dictionary = ui._end_afford(run_data)[3]
	check(progress.contains("Next perk: Alternate fleet in 4 XP") and progress.contains("%s Renown to go" % C.numstr(float(goal.cost) - 8)), "exact first loss targets")
	for entry in [["NextMastery", 2, 6], ["NextUnlock", 8, goal.cost]]:
		var bar = ui.debrief.find_child(entry[0], true, false)
		check(bar != null and bar.get_meta("value") == entry[1] and bar.get_meta("total") == entry[2], "first loss progress " + str(entry[0]))
	C.newRun("vex", "voidsworn")
	C.RUN.last_battle_report = run_data.last_battle_report
	C.endRun(false, true)
	check(C.META.renown == 8 and C.masteryXP("vex") == 2, "abandon cannot claim participation even with a report")
	C.newRun("vex", "voidsworn")
	C.endRun(false)
	check(C.META.renown == 8 and C.masteryXP("vex") == 2, "unplayed loss earns no floor")

	# Attach in production order. A run can earn a medal before the final reward is saved.
	ui.queue_free()
	await frames()
	C = Campaign.new()
	check(C.load_tables() == "", "load finale tables")
	C.arcs_on = true
	C.teaching_tips = false
	C.META.opts.playtestAll = false
	C.META.renown = 200
	var story = preload("res://story/story.gd").new()
	story.name = "Story"
	root.add_child(story)
	story.attach(C, false)
	C.bind_story_arcs(story)
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	C.newRun("vex", "voidsworn")
	C.tel("run_start")
	C.RUN.sector = 3
	C.RUN.stats.battles = 4
	C.RUN.flags.arc_voidsworn_3 = true
	C.show_page("battle", {}, [])
	C.arcComplete("voidsworn")
	C.RUN.fleet[0].cap.pending = 1
	C.rewardFlow({"cfg": {"kind": "boss"}, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": [{}], "prizes": [{}]})
	for scale_val in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(scale_val)
		await frames(8)
		var text := all_text(ui.modal_box)
		check(text.contains("PERSISTENT VICTORY REWARD") and not text.contains("Battle pay"), "only permanent spoils")
		for reward in C.VICTORY_REWARDS.values(): check(text.contains(reward.n), "choice visible " + str(reward.n))
		var box = ui.modal_box.find_child("CampaignDialog", true, false)
		check(box != null and root.get_visible_rect().grow(1).encloses(box.get_global_rect()), "reward dialog fits at %s" % scale_val)
		for label in ui.modal_box.find_children("*", "Label", true, false):
			check(label.size.y >= label.get_combined_minimum_size().y - 1 and label.size.x > 0, "reward label fits " + label.text)
	key(KEY_2)
	await frames()
	var hull: Dictionary = C.HULL_VARIANTS[C.ARC_VARIANT.voidsworn]
	var command: Dictionary = C.altCommand("vex")
	# Issue 4030: each award is one line on the ledger; what it grants is that line's hover.
	var awards := all_text(ui.debrief)
	var award_tips := all_tips(ui.debrief)
	for phrase in ["Victory reward: +12 Admiral Mastery XP", "Medal: Oath Kept", "Title: the Steadfast", "Breaker of the Siphon", hull.n]:
		check(awards.contains(phrase), "award on the ledger: " + str(phrase))
	for phrase in ["Burn out the siphon relay", "Balanced fleet doctrine", hull.d, C.MASTERY_PERKS[1].d,
			C.MASTERY_PERKS[2].d, command.n, ui._cmd_text(command, "voidsworn")]:
		check(award_tips.contains(phrase) and not awards.contains(phrase), "award detail on hover, not the ledger: " + str(phrase))
	var locked: String = C.ADMIRALS.keys().filter(func(id): return not C.admiralOwned(id))[0]
	ui._campaign_action("buyAdmiral", locked)
	await frames()
	check(all_text(ui.debrief).contains("%s · Admiral unlocked" % C.ADMIRALS[locked].n) and all_tips(ui.debrief).contains(C.ADMIRALS[locked].d),
		"purchased admiral on return, its effect on hover")
	# Blocker 3: spending Renown updates both main ledger and full receipt guidance from current balance.
	var second_locked: String = C.ADMIRALS.keys().filter(func(id): return not C.admiralOwned(id))[0]
	var second_cost := float(C.ADMIRALS[second_locked]["cost"])
	C.META.renown = second_cost
	ui._campaign_action("buyAdmiral", second_locked)
	await frames()
	var after_spend_aff: Array = ui._end_afford(C.page.data.run)
	var after_goal: Dictionary = after_spend_aff[3]
	check(float(C.META.renown) == 0.0 and not after_goal.is_empty(), "post-spend fixture leaves zero renown with next unlock")
	ui.debrief.open_detail("renown")
	await frames()
	var receipt_txt := all_text(ui.debrief.overlay)
	check(receipt_txt.contains("0 in the vault.") and receipt_txt.contains("%s more renown." % C.numstr(after_goal.cost)) and not receipt_txt.contains("0 more renown."),
		"renown receipt uses live balance after spending")
	ui.debrief.close_detail()
	await frames()
	C.META.opts.playtestAll = true
	ui.debrief.open_detail("renown")
	await frames()
	var playtest_receipt := all_text(ui.debrief.overlay)
	check(not playtest_receipt.contains("Playtest: everything unlocked"), "playtest receipt reflects actual unowned doctrines instead of contradicting Next unlock")
	ui.debrief.close_detail()
	await frames()
	# Blocker 4: early capstone selection in playtest still shows the earliest earned mastery threshold (6 XP).
	C.META.mastery["vex"] = 2
	C.META["lineage"] = {"vex": {"picks": ["A:0:0", "B:0:0", "C:0:0"], "capstone": 0, "respecs": 0}}
	var early_line: Dictionary = C.inheritanceLine("vex")
	check(early_line.hasCap and not C.inheritanceNextIsCap(early_line) and int(early_line.next) == 6 and int(early_line.remaining) == 4,
		"early capstone in playtest keeps level 1 (6 XP) as next earned mastery threshold")
	var early_run: Dictionary = C.page.data.run.duplicate(true)
	early_run["carry"] = early_run["carry"].duplicate(true)
	early_run["carry"]["inheritance"] = C.inheritanceSummary(early_run)
	var orig_end_data: Dictionary = C.page.data
	var early_data: Dictionary = orig_end_data.duplicate(true)
	early_data["run"] = early_run
	C.show_page("end", early_data, C.page.acts)
	await frames()
	var early_txt := all_text(ui.debrief)
	check(early_txt.contains("Next perk: Alternate fleet in 4 XP") and not early_txt.contains("320"),
		"playtest debrief with early capstone shows Alternate fleet in 4 XP, not 320 XP")
	C.META.opts.playtestAll = false
	C.META["lineage"].erase("vex")
	C.show_page("end", orig_end_data, C.page.acts)
	for scale_val in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(scale_val)
		await frames(8)
		readability("earned rewards %s" % scale_val)
	C.newRun("vex", "voidsworn")
	C.tel("run_start")
	C.endRun(false)
	await frames()
	var later := all_text(ui.debrief)
	for phrase in ["Victory reward:", "Medal:", "Title:", hull.d, C.MASTERY_PERKS[2].d, C.ADMIRALS[locked].d]:
		check(not later.contains(phrase), "no stale distinction " + str(phrase))
	story.queue_free()
	UiScale.set_player(1.0)

func run() -> void:
	var args = OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		shots = args[1]; DirAccess.make_dir_recursive_absolute(shots); root.gui_embed_subwindows = true
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED); DisplayServer.window_set_size(Vector2i(1920, 1080))
	root.size = Vector2i(1920, 1080); root.content_scale_size = Vector2i.ZERO
	C = Campaign.new(); var error = C.load_tables()
	if error != "": printerr(error); quit(1); return
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	ui = UI.new(); root.add_child(ui); ui.bind(C)
	await frames()
	await _progression_guidance()
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		for scale in [0.9, 1.0, 1.1, 1.2, 1.3]:
			UiScale.set_player(scale)
			ui._rescale()
			fixture("loss")
			await frames()
			var admiral := ui.debrief.find_child("DebriefAdmiral", true, false) as TextureRect
			check(admiral != null and admiral.size.x > ui.px(84) and admiral.size.y > ui.px(84), "larger debrief portrait %s @ %s" % [size, scale])
			check(ui.debrief.find_child("LossCross", true, false) == null, "loss without a saved killmail is not clickable")
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await frames()
	if shots != "":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED); DisplayServer.window_set_size(Vector2i(1920, 1080)); await frames()
	for state in ["win", "loss", "first_loss", "abandoned", "zero", "empty"]:
		fixture(state); await frames()
		var before = C.save_text(); ui.render(); await frames()
		check(C.save_text() == before, state + ": drawing does not write run, profile or log")
		check(ui.debrief.timeline.size() == (0 if state == "zero" else 6), state + ": actual battle history, never invented")
		readability(state)
		# Neon on PR 3931 (issue 3894): the whole DB1 page, flagship slot and exits included, fits one 1080 screen
		var page_h: float = ui.debrief.sheet_content.size.y if ui.debrief.sheet_content != null else 0.0
		print("DB1 page height %s: %.0f" % [state, page_h])
		check(page_h > 0.0 and page_h <= 1080.0 + 1.0, state + ": the whole page fits 1920x1080 without scrolling (%.0f px)" % page_h)
		if not ui.debrief.cards.is_empty(): heir_card_contrast(state)
		await capture(state)
		if shots != "" and state == "win":
			Input.warp_mouse(Vector2(110, 780))
			var motion = InputEventMouseMotion.new(); motion.position = Vector2(110, 780); motion.global_position = motion.position; Input.parse_input_event(motion)
			await create_timer(0.8).timeout; await capture("portrait_hover")
			Input.warp_mouse(Vector2(10, 400)); await frames()
		if shots != "" and state == "first_loss":
			for entry in [[KEY_S, "core_sync"], [KEY_L, "nemesis"], [KEY_R, "record"], [KEY_B, "receipt"]]:
				key(entry[0]); await frames(); await capture(entry[1]); key(KEY_ESCAPE); await frames()
		if shots != "":
			check(ui.debrief.ship_portrait == null or ui.debrief.ship_portrait.installed, state + ": capture uses installed model")
	# Issue 1559 item 3 and Issue 3005 (Astra UX07): at Large (1.15) and Larger (1.3) UI scale,
	# on 1080p, 4:3, and 1280x1024, keep the full debrief sheet intact (portraits, meters, timeline)
	# while text genuinely grows and reflows cleanly with zero overlaps or clipping.
	for case in [[1.15, Vector2i(1920, 1080), "large"], [1.3, Vector2i(1920, 1080), "larger"], [1.0, Vector2i(1440, 1080), "four_three"], [1.3, Vector2i(1440, 1080), "four_three_larger"]]:
		UiScale.set_player(case[0]); root.size = case[1]
		if shots != "": DisplayServer.window_set_size(case[1])
		await frames(); ui._rescale(); fixture("loss"); ui.render(); await frames()
		check(not ui.debrief._compact, "loss_" + str(case[2]) + ": full debrief sheet kept (never plain list)")
		readability("loss_" + str(case[2]))
		await capture("loss_" + str(case[2]))
	for sz in [Vector2i(1920, 1080), Vector2i(1280, 1024)]:
		var prev_fs := {}
		var prev_lh := {}
		for scale_val in [1.0, 1.15, 1.3]:
			UiScale.set_player(scale_val); root.size = sz
			await frames(); ui._rescale(); fixture("loss"); ui.render(); await frames()
			var L = ui.debrief
			var stag := "ux07_%dx%d_%.2f" % [sz.x, sz.y, scale_val]
			check(not L._compact, stag + ": keeps full debrief sheet")
			readability(stag)
			var tl = L.find_child("RunTimeline", true, false)
			check(tl != null and tl.size.x > 100.0 and tl.size.y > 0.0, stag + ": battle timeline visible")
			check(L.ship_portrait != null and L.ship_portrait.size.x > 50.0 and L.ship_portrait.size.y > 0.0, stag + ": flagship portrait visible")
			var portraits := 0
			for tr in L.find_children("*", "TextureRect", true, false):
				if tr.visible and tr.texture != null and tr.texture != GS.ledger_veil() and tr.size.x > 20.0 and tr.size.y > 20.0:
					portraits += 1
			check(portraits >= 3, stag + ": admiral portrait and heir crests visible (%d)" % portraits)
			var meters := 0
			var renown_hover := false
			for m in L.find_children("*", "Control", true, false):
				if m.visible and m.has_meta("value") and m.has_meta("total") and m.size.x > 20.0 and m.size.y > 0.0:
					meters += 1
					if m.tooltip_text.contains("Spend renown"):
						renown_hover = m.mouse_filter == Control.MOUSE_FILTER_PASS
						for child in m.get_children():
							if child is Control and child.mouse_filter != Control.MOUSE_FILTER_IGNORE: renown_hover = false
			check(renown_hover, stag + ": the renown track accepts hover through its decoration")
			check(meters >= 4, stag + ": renown and XP meters visible (%d)" % meters)
			var samples := {"headline": null, "section": null, "outcome": null, "caption": null}
			for item in L.ink:
				var node = item["node"]
				if not (node is Label): continue
				var txt: String = node.text
				if txt == "THE FLEET IS LOST": samples["headline"] = node
				elif txt == "WHAT IT BOUGHT": samples["section"] = node
				elif txt.begins_with("The last hull goes dark"): samples["outcome"] = node
				elif txt == "RUN TIMELINE": samples["caption"] = node
			for key_name in samples:
				var lbl_node: Label = samples[key_name]
				check(lbl_node != null, stag + ": found sample label " + key_name)
				if lbl_node == null: continue
				var fs: int = lbl_node.get_theme_font_size("font_size")
				var rects := glyph_rects(lbl_node)
				var lh: float = rects[0].size.y if not rects.is_empty() else 0.0
				check(lh > 0.0, stag + ": rendered line height > 0 for " + key_name)
				if prev_fs.has(key_name):
					check(fs > int(prev_fs[key_name]), "%s: %s font_size grew (%d -> %d)" % [stag, key_name, int(prev_fs[key_name]), fs])
					check(lh > float(prev_lh[key_name]), "%s: %s line height grew (%.1f -> %.1f)" % [stag, key_name, float(prev_lh[key_name]), lh])
				prev_fs[key_name] = fs
				prev_lh[key_name] = lh
			if L.sheet_scroll != null and L.sheet_content.size.y > float(sz.y) + 1.0:
				L.sheet_scroll.scroll_vertical = int(ceil(L.sheet_content.size.y))
				await frames(2)
				check(L.sheet_scroll.scroll_vertical > 0, stag + ": vertical scroll reaches lower sections")
				var screen_rect := Rect2(Vector2.ZERO, Vector2(sz))
				check(not L.exits.is_empty() and screen_rect.grow(1.5).encloses(L.exits[0].get_global_rect()), stag + ": bottom exits reachable after scroll")
				L.sheet_scroll.scroll_vertical = 0
				await frames(2)
			key(KEY_R); await frames()
			var detail_panel: PanelContainer = L.overlay.find_children("*", "PanelContainer", true, false)[0] if is_instance_valid(L.overlay) else null
			check(detail_panel != null and Rect2(Vector2.ZERO, Vector2(sz)).grow(1.5).encloses(detail_panel.get_global_rect()), stag + ": detail modal fits viewport")
			key(KEY_ESCAPE); await frames()
	UiScale.set_player(1.0); root.size = Vector2i(1920, 1080)
	if shots != "": DisplayServer.window_set_size(Vector2i(1920, 1080))
	await frames(); ui._rescale(); fixture("loss"); ui.render(); await frames()
	# Exercise every moved item through the actual keys and buttons.
	for code in [KEY_S, KEY_L, KEY_R, KEY_B, KEY_A, KEY_F]:
		var before_open = C.save_text(); key(code); await frames()
		check(is_instance_valid(ui.debrief.overlay), "key opens detail " + str(code))
		check(C.save_text() == before_open, "detail is read only " + str(code))
		var text = all_text(ui.debrief.overlay)
		var expected = {KEY_S: "crossed into", KEY_L: "Hunter", KEY_R: "sector", KEY_B: "from battles", KEY_A: "XP", KEY_F: "No ships"}
		check(text.contains(expected[code]), "moved receipt reachable " + str(code))
		var run_data = C.page["data"]["run"]; var paid = run_data["carry"]["inheritance"]
		if code == KEY_B:
			for part in ["from battles", "from elites", "from flagships", "from kills", "sectors reached", "View hull rewards", "admirals"]: check(text.contains(part), "renown route keeps " + part)
		if code == KEY_A:
			check(text.contains(str(C.ADMIRALS[run_data["admiral"]]["n"])), "lineage keeps flown admiral")
			for row in paid["shadow"]:
				if float(row["xp"]) > 0: check(text.contains(str(C.ADMIRALS[row["id"]]["n"])) and text.contains(C.numstr(snapped(float(row["xp"]), 0.01))), "lineage keeps shadow earnings for " + str(row["id"]))
		if code == KEY_S:
			for row in paid["cores"]: check(text.contains(str(C.PATRONS[row["id"]]["n"])) and text.contains(C.numstr(row["total"])), "sync keeps count for " + str(row["id"]))
		if code == KEY_R:
			check(not text.contains(str(C.TB.STORY_BEAT3[run_data["fac"]]["learning"])), "record does not invent a story payoff for this Sector II run")
			for card in UI.CampaignTips.CARDS:
				if card[0] == "c_loss": check(text.contains(str(card[2])), "record keeps original next-run teaching card")
		if code == KEY_F:
			for fallen in run_data["fallen"]: check(text.contains(str(fallen["cap"]["full_name"])), "fleet keeps each lost captain")
		key(KEY_ESCAPE); await frames()
	key(KEY_P); await frames(); check(C.page["kind"] == "legacy" and C.prog_tab == "legacy", "P opens actual renown spending")
	ui._campaign_action("title"); await frames()
	key(KEY_V); await frames(); check(C.page["kind"] == "legacy" and C.prog_tab == "variants", "V opens real hull rewards")
	ui._campaign_action("title"); await frames(); check(C.page["kind"] == "end", "rewards return to ledger")
	for action in ["title", "newRunScreen", "nextFac"]:
		ui._campaign_action(action, "corsair"); check(C.page["kind"] == "end", "unconfirmed exit blocked: " + action)
	check(ui.debrief.exits.all(func(b): return b.disabled), "both exit words inert")
	var dim_exits: bool = ui.debrief.exits.all(func(b):
		return b.get_theme_color("font_disabled_color") == T3.colour(&"disabled") and b.mouse_default_cursor_shape == Control.CURSOR_ARROW)
	check(dim_exits, "disabled exits show dim ink and an arrow")
	var original = C.META["heirs"]["voidsworn"]
	var ids = C.shadowAdmirals("voidsworn", "vex"); var chosen = str(ids[-1])
	var last_card: Button = ui.debrief.cards[-1]
	var xp_point := last_card.get_global_rect().position + Vector2(last_card.size.x * 0.5, 235 * ui.k)
	for down in [true, false]:
		var click := InputEventMouseButton.new(); click.button_index = MOUSE_BUTTON_LEFT; click.position = xp_point; click.pressed = down
		root.push_input(click)
	check(ui._end_heir_pick == chosen and C.META["heirs"]["voidsworn"] == original, "clicking the Heir XP strip selects without confirming")
	var other_card: Button = ui.debrief.cards[0]   # the picked card rests on the kit's active art; an unpicked one lights on hover
	check(other_card.get_theme_stylebox("hover").texture != other_card.get_theme_stylebox("normal").texture
		and last_card.get_theme_stylebox("normal").texture == T3.art_texture("t3_cmd_active", ui.k)
		and last_card.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND, "heir card highlights on hover and the pick rests on the active art")
	ui.debrief.choose_heir(chosen)
	ui.debrief.open_detail("record"); await frames()
	var ignored := InputEventKey.new(); ignored.keycode = KEY_X; ignored.pressed = true
	check(not ui.debrief.handle_key(ignored) and is_instance_valid(ui.debrief.overlay), "detail ignores unrelated keys")
	ui.debrief.close_detail(); await frames()
	var enter := InputEventAction.new(); enter.action = "ui_accept"; enter.pressed = true
	ui.debrief.primary.grab_focus()
	root.push_input(enter); await frames()
	var P: Button = ui.debrief.primary
	check(P.get_theme_color("font_color") == P.get_theme_color("font_pressed_color") and P.get_theme_color("font_focus_color") == P.get_theme_color("font_pressed_color"),
		"debrief go action keeps one dark ink on its ember face while pressed by keyboard (mode %s)" % P.get_draw_mode())
	enter.pressed = false
	root.push_input(enter); await frames()
	check(ui._end_confirmed and C.META["heirs"]["voidsworn"] == chosen, "Enter confirms selected heir")
	check(ui.debrief.exits.all(func(b): return not b.disabled), "exits enabled after confirmation")
	var confirmed_h: float = ui.debrief.sheet_content.size.y
	print("DB1 page height confirmed: %.0f" % confirmed_h)
	check(confirmed_h <= 1080.0 + 1.0, "confirmed: the whole page fits 1920x1080 without scrolling (%.0f px)" % confirmed_h)
	await capture("confirmed")
	var confirmed = C.save_text(); ui.render(); await frames(); check(C.save_text() == confirmed, "redraw does not reconfirm or repay")
	ui._campaign_action("title"); check(C.page["kind"] == "title", "confirmed title exit works")
	fixture("win"); await frames(); key(KEY_ENTER); await frames()
	check(C.META["heirs"]["voidsworn"] == C.shadowAdmirals("voidsworn", "vex")[0], "confirm keeps preselected current heir")
	key(KEY_ENTER); await frames(); check(C.page["kind"] == "admiral", "second Enter opens next faction")
	fixture("win"); await frames()
	var long_run = C.page["data"]["run"]
	for ship in long_run["fleet"]:
		if ship["uid"] == long_run["flagUid"]: ship["name"] = "Sunward Martyr of the Ninth Pyre"
	for i in 20: long_run["fallen"].append({"cap": {"full_name": "Fallen captain " + str(i)}})
	for i in range(20 - long_run["fleet"].size()):
		var ship = C.newShip(long_run["fleet"][0]["tpl"]); ship["name"] = "Ledger escort " + str(i); long_run["fleet"].append(ship)
	ui.render(); await frames(); readability("long flagship, 20 ships")
	key(KEY_F); await frames()
	var roster = all_text(ui.debrief.overlay)
	for ship in long_run["fleet"]: check(roster.contains(ship["name"]), "full roster keeps " + ship["name"])
	key(KEY_ESCAPE); await frames()
	# All factions, the longest authored names, and both required reading sizes.
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = sz; await frames()
		for fac in C.RUN_FACTIONS:
			var adm = ""
			for id in C.ADMIRALS:
				if C.ADMIRALS[id].get("fac", "voidsworn") == fac and (adm == "" or str(C.ADMIRALS[id]["n"]).length() > str(C.ADMIRALS[adm]["n"]).length()): adm = id
			for state in ["win", "loss", "rim_loss"]:   # 2732: each full faction ending is one action away, in The record.
				fixture(state, fac, adm); await frames(); readability(str(sz) + " " + fac + " " + state)
				var ending: String = C.runEnding({"fac": fac, "sector": 2 if state == "loss" else 3}, state == "win")
				check(ending.count(". ") + 1 == 2 and ending.ends_with("."), fac + " " + state + " ending is two sentences")
				check(all_text(ui).replace("\n", " ").contains(ending), fac + " " + state + " ending shows directly on the main debrief screen")
				key(KEY_R); await frames()
				check(all_text(ui.debrief.overlay).replace("\n", " ").contains(ending), fac + " " + state + " full ending in The record")
				key(KEY_ESCAPE); await frames()
			for p in C.TB["RUN_ENDING"][fac].get("paths", []):   # PR 2020 review: an arc path's own ending follows the same shape
				for state in ["win", "loss"]:
					if p.has(state):
						var alt: String = str(p[state])
						check(alt.count(". ") + 1 == 2 and alt.ends_with("."), fac + " " + state + " path ending (" + str(p.get("if")) + ") is two sentences")
						var set_flags := {}   # the first alternative of every positive term, so the path's own condition holds
						for term in str(p.get("if")).split("&"):
							var atom: String = term.split("|")[0].strip_edges()
							if atom.begins_with("flag:"): set_flags[atom.trim_prefix("flag:")] = true
						check(C.runEnding({"fac": fac, "flags": set_flags}, state == "win") == alt, fac + " " + state + " path ending is chosen by its flag")
	# Artoo on PR 2355: the Sunward sale ending must give way once the beat 3 buyback (the choice key, as the card saves it) was taken.
	var owed: String = str(C.TB.STORY_BEAT3["voidsworn"]["id"])
	var base_win: String = str(C.TB["RUN_ENDING"]["voidsworn"]["win"])
	check(C.runEnding({"fac": "voidsworn", "flags": {"vs_sold": 1}}, true) != base_win, "voidsworn: a sold shard without buyback gets the sale ending")
	check(C.runEnding({"fac": "voidsworn", "flags": {"vs_sold": 1, owed: "vs_bought"}}, true) == base_win, "voidsworn: buying back your standing at beat 3 restores the plain win")
	if shots == "":
		await save_failure_checks()
		await _progression_checks()
	print("DB1: " + ("PASS" if failures == 0 else "FAIL " + str(failures)))
	ui.queue_free(); await frames(); preload("res://render/ship_view.gd").clear_static()
	quit(0 if failures == 0 else 1)
