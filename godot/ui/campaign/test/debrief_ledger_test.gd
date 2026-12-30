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

func fixture(state: String, fac := "sunward", admiral := "vex") -> void:
	C.rng.rnd_seed(805)
	C.META = C.migrateMeta(C.defaultMeta()); C.META["opts"]["playtestAll"] = false
	C.META["renown"] = 34; C.META["stats"]["losses"] = 0 if state == "first_loss" else 2
	C.META["stats"]["wins"] = 1
	C.META["mastery"][admiral] = 10
	for id in C.benchAdmirals(fac, admiral): C.META["mastery"][id] = 2 + C.benchAdmirals(fac, admiral).find(id) * 1.25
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
	if state == "lossless":
		R["stats"]["lost"] = 0
		R["fallen"] = []
	for i in 6:
		R["sector"] = 1 + i / 2 if state in ["win", "rim_loss"] else 1 + i / 3
		C.tel("battle_end", {"kind": "boss" if i == 3 else "battle", "result": "win", "lost": 1 if state != "lossless" and i in [2, 4] else 0})
	R["sector"] = 3 if state in ["win", "rim_loss"] else 2
	var patrons = C.PATRONS.keys()
	R["coreSync"] = {patrons[0]: 9.0}; C.META["favour"][patrons[0]] = 13.0
	if state == "zero":
		R["stats"] = {"battles": 0, "elites": 0, "bosses": 0, "kills": 0, "lost": 0}
		R["sector"] = 1; R["t0"] = 0; R["coreSync"] = {}; C.tel_log.clear()
	if state in ["battle_loss", "first_battle"]:
		if state == "first_battle":
			C.META = C.migrateMeta(C.defaultMeta())
			C.META.opts.playtestAll = false
			C.tel_log.clear()
			C.newRun("vex", "sunward")
			R = C.RUN
		var api := preload("res://rules/battle_api.gd").new()
		check(api.load_rules() == "", "battle rules loaded")
		api.new_battle(R, {"campaign": true, "node": R["map"]["cols"][0][0]["id"], "seed": 2082, "kind": "battle",
			"obj": "rout", "col": 1, "map": "belt", "shape": "open", "arena": "strip",
			"fac": "meridian", "enemies": [{"tpl": "h_picket"}]})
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

# Neon on PR 3931 (issue 3894): bench card words (the heir cards before issue 4049 Package 2A) sit on the kit's raised
# command face, not the page veil, so each label is measured against the brightest pixel of the face under its own rows
# (the 9-patch mapped back to the art). A bench card is read only, so its one face is its panel.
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

func bench_card_contrast(tag: String) -> void:
	var worst := 99.0; var worst_t := ""
	for card in ui.debrief.cards:
		for l in card.find_children("*", "Label", true, false):
			if not l.is_visible_in_tree(): continue
			var c := contrast(l.get_theme_color("font_color"), face_under(card.get_theme_stylebox("panel"), card, l))
			if c < worst: worst = c; worst_t = l.text
	check(not ui.debrief.cards.is_empty() and worst >= 4.5, tag + ": bench card words hold 4.5:1 on the kit's command face (worst %.2f, %s)" % [worst, worst_t])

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
		worst = minf(worst, contrast(actual_color, T3.GUNMETAL))
		if n is Label:
			for rect in glyph_rects(n): boxes.append({"r": rect, "text": n.text, "node": n})
		elif n is Button:
			var font = n.get_theme_font("font"); var fs = n.get_theme_font_size("font_size")
			var size = font.get_string_size(n.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			var pos = n.global_position + Vector2(0, (n.size.y - size.y) * 0.5)
			if n.alignment == HORIZONTAL_ALIGNMENT_CENTER: pos.x += (n.size.x - size.x) * 0.5
			boxes.append({"r": Rect2(pos, size), "text": n.text, "node": n})
	check(strengths.size() == 3, tag + ": no extra interface text colours")
	var boxes_in_ember = 0
	var ember_tex = T3.art_texture("t3_cmd_ember_normal", L.k)
	for b in L.find_children("*", "Button", true, false):
		var style = b.get_theme_stylebox("normal")
		if style is StyleBoxTexture and style.texture == ember_tex: boxes_in_ember += 1
	check(boxes_in_ember == 1, tag + ": one ember action box")
	var sheet: Control = L.find_child("DebriefSheet", true, false)
	check(sheet is PanelContainer and sheet.get_meta("t3_style", &"") == T3.IDENTITY, tag + ": framed Tier 3 IDENTITY sheet")
	check(strengths.has(UiF2.TEXT_PRIMARY) and strengths.has(UiF2.TEXT_SECONDARY) and strengths.has(UiF2.TEXT_MUTED), tag + ": three text strengths (the kit's text, text_quiet, text_dim)")
	check(worst >= 4.5, tag + ": contrast over black and white: " + str(worst))
	var screen = Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var sc_rect: Rect2 = L.sheet_scroll.get_global_rect() if L.sheet_scroll != null else screen
	var scrolls_v: bool = L.sheet_scroll != null and L.sheet_scroll.get_v_scroll_bar().max_value > L.sheet_scroll.size.y + 1.0
	var body_rect: Rect2 = L.sheet_body.get_global_rect() if (scrolls_v and L.sheet_body != null) else screen
	if scrolls_v:
		check(L.sheet_scroll.get_h_scroll_bar().max_value <= L.sheet_scroll.size.x + 1.0, tag + ": no horizontal scroll")
		check(L.sheet_scroll.scroll_vertical == 0, tag + ": scrolled debrief starts at top headline")
		for item in L.ink:
			var n: Control = item["node"]
			if not n.is_visible_in_tree(): continue
			check(n.size.x > 0.5 and n.size.y > 0.5, tag + ": non-zero box: " + item["text"])
			if n is Label:
				check(n.get_combined_minimum_size().y <= n.size.y + 1.5, tag + ": no vertical clip: " + item["text"])
	var vis_boxes: Array = []
	for i in boxes.size():
		var r: Rect2 = boxes[i]["r"]
		var in_scroll: bool = L.sheet_scroll != null and L.sheet_scroll.is_ancestor_of(boxes[i]["node"])
		if scrolls_v and in_scroll:
			check(r.position.x >= -1.0 and r.end.x <= screen.size.x + 1.0, tag + ": within horizontal viewport: " + boxes[i]["text"])
			check(body_rect.grow(1.5).encloses(r), tag + ": inside scrollable sheet: " + boxes[i]["text"])
			var clipped := r.intersection(sc_rect)
			if clipped.size.x > 1.0 and clipped.size.y > 1.0:
				vis_boxes.append({"r": clipped, "text": boxes[i]["text"]})
		else:
			check(screen.grow(1.5).encloses(r), tag + ": on screen: " + boxes[i]["text"])
			vis_boxes.append({"r": r, "text": boxes[i]["text"]})
	for i in vis_boxes.size():
		for j in range(i + 1, vis_boxes.size()):
			# Keep the one-pixel inset on both rows without shrinking an empty glyph row below zero.
			var overlap: Rect2 = vis_boxes[i]["r"].intersection(vis_boxes[j]["r"])
			check(overlap.size.x <= 2.0 or overlap.size.y <= 2.0, tag + ": overlap: " + vis_boxes[i]["text"] + " / " + vis_boxes[j]["text"])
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

func _check_earned_hover(outcome: String, finale := false) -> void:
	var run_d: Dictionary = C.page.data.run; var carry: Dictionary = run_d.carry; var ren_str: String = str(C.numstr(carry.ren)); var full_tip := ""
	if outcome == "death":
		var ov: Node = ui.debrief.overlay if is_instance_valid(ui.debrief.overlay) else null
		var hits: Array = ui.debrief.find_children("KeepRenown", "Control", true, false).filter(func(n: Node) -> bool: return (ov == null or not ov.is_ancestor_of(n)) and (n as Control).is_visible_in_tree())
		var pill: Control = hits[0] as Control if hits.size() == 1 else null
		var fig: Label = pill.find_child("PillFigure", true, false) as Label if pill != null else null
		check(pill != null and pill == ui.debrief._keep_renown and pill.mouse_filter == Control.MOUSE_FILTER_PASS and fig != null and fig.text == "+" + ren_str, outcome + ": visible KeepRenown shell accepts hover and shows +" + ren_str)
		check(ui.debrief.find_children("*", "Label", true, false).all(func(n: Node) -> bool: return not (n as Label).tooltip_text.begins_with("What this ")), outcome + ": no bare label holds the defeat breakdown")
		var rec_pill: Control = ov.find_child("KeepRenown", true, false) as Control if ov != null else null
		check(rec_pill == null or not rec_pill.tooltip_text.begins_with("What this "), outcome + ": Record KeepRenown copy never takes the breakdown")
		full_tip = pill.tooltip_text if pill != null else ""
		if float(carry.ren) == 0.0: check(not full_tip.to_lower().contains("spend") and full_tip.contains("No Renown earned this run."), outcome + ": zero Renown has no spend promise")
	else:
		for node: Node in ui.debrief.find_children("*", "Label", true, false):
			var label: Label = node as Label
			if label.tooltip_text.begins_with("What this "):
				check(label.mouse_filter == Control.MOUSE_FILTER_PASS and label.text == ren_str, outcome + ": earned figure accepts hover and matches the receipt")
				full_tip = label.tooltip_text
	check(full_tip.contains("Full receipt B."), outcome + ": hover names Full receipt B.")
	var tip: String = full_tip.get_slice("\nFull receipt B.", 0)
	check(tip.begins_with("What this %s bought:\n" % outcome), outcome + ": earned hover heading")
	# Only the leading amounts in each component count, never the Threat level, multiplier or unlock prices.
	var amounts := RegEx.new()
	amounts.compile("(?:\\n|, )\\+?(\\d+) ")
	var total := 0
	for part in amounts.search_all(tip):
		total += int(part.get_string(1))
	check(total == carry.ren, "%s: hover sums to %d of %s Renown\n%s" % [outcome, total, carry.ren, tip])
	var hl: float = float(C.z0(carry.get("hl"))); var base: float = float(C.runRenownOf(run_d))
	var threat_paid: bool = hl > 0.0 and not is_equal_approx(float(C.jsround(base * (1.0 + 0.1 * hl))), base)
	var part_ren: float = float(C.z0(carry.get("participation"))); var part_line: String = "+%s Renown for combat participation." % str(C.numstr(part_ren))
	check(tip.contains("for Threat ") == threat_paid and (tip.contains(part_line) if part_ren > 0.0 else not tip.contains("combat participation")) and (not (threat_paid and part_ren > 0.0) or tip.find("for Threat ") < tip.find(part_line)), outcome + ": Threat and participation order")
	var payoff := "Renown from the victory payoff."
	check(tip.count(payoff) == (1 if finale else 0), outcome + ": only a known finale pays once")
	if finale:
		var reward: Dictionary = C.VICTORY_REWARDS[C.VICTORY_REWARD_ID]
		check(tip.ends_with("+%s " % C.numstr(reward.ren) + payoff), "the finale pays last")
		check(tip.contains("for Threat ") == (carry.hl > 0), "Threat appears only when paid")

func _check_bench_hover(compact: bool, carry: Dictionary) -> void:
	var tag := "compact=%s Threat=%s" % [compact, carry.hl]
	check(ui.debrief._compact == compact, tag + ": selected layout")
	var rule := ""
	for label in ui.debrief.find_children("*", "Label", true, false):
		if label.text == "BENCHED ADMIRALS" and label.mouse_filter == Control.MOUSE_FILTER_PASS:
			rule = label.tooltip_text
	check(rule.contains("25% of the run's mastery XP before the Threat bonus") and rule.contains("up to their cap"),
		tag + ": the heading explains the bench share and cap")
	for row in carry.shadow:
		var card: Control = ui.debrief.find_child("Bench_" + str(row.id), true, false)
		var gain: String = "+%s XP" % C.numstr(snappedf(float(row.xp), 0.1))
		check(card != null and card.tooltip_text.contains(gain + " this run while benched"), tag + ": paid share for " + str(row.id))
		if compact: check(card is Label and card.text.contains(gain), tag + ": compact receipt for " + str(row.id))

func _finale_hovers() -> void:
	UiScale.set_player(1.0)
	var bench: Array = C.benchAdmirals("sunward", "vex")
	check(bench.size() > 1, "need capped and uncapped bench admirals")
	if bench.size() < 2: return
	var capped: String = bench[0]
	for threat in [false, true]:
		C.META = C.migrateMeta(C.defaultMeta())
		C.META.opts.playtestAll = false
		C.META.stats.wins = 1
		C.META.mastery[capped] = C.masteryXPCap(capped) - 1.0
		C.newRun("vex", "sunward", {"heat": ["h_coffers"] if threat else []})
		C.RUN.sector = 3
		C.RUN.map = C.genSector(3)
		var boss: Dictionary = C.RUN.map.cols.back()[0]
		C.RUN.pos = boss.id
		C.RUN.curNode = boss.id
		C.rewardFlow({"cfg": {"kind": "boss", "node": boss.id}, "kills": 0, "rounds": 4, "lost": [], "xp": []})
		C.act("rewardNext", C.VICTORY_REWARD_ID)
		await frames()
		check(C.page.kind == "end", "claiming the finale opens the debrief")
		if C.page.kind != "end": return
		var carry: Dictionary = C.page.data.run.carry
		check(carry.get("victoryReward") == C.VICTORY_REWARD_ID and (carry.hl > 0) == threat, "finale receipt and Threat")
		_check_earned_hover("victory", true)
		var mastery := 5 + 10 + int(C.VICTORY_REWARDS[C.VICTORY_REWARD_ID].flown) # Boss, win and finale
		check(carry.mxGain == mastery + 2 * carry.hl, "only the flown admiral gets the Threat bonus")
		check(carry.shadow.size() == bench.size(), "one receipt per benched admiral")
		for row in carry.shadow:
			check(row.xp == (1.0 if row.id == capped else mastery * C.BENCH_SHARE), "bench shares finale XP up to the cap")
		_check_bench_hover(false, carry)
		root.size = Vector2i(800, 1000)
		await frames()
		_check_bench_hover(true, carry)
		root.size = Vector2i(1920, 1080)
		await frames()
	# A pre-payoff victory has no reward ID. Retired choices must not grant the current payoff either.
	fixture("win")
	await frames()
	check(not C.page.data.run.carry.has("victoryReward"), "legacy victory has no reward ID")
	_check_earned_hover("victory")
	var retired: Dictionary = C.page.data.duplicate(true)
	retired.run.carry.victoryReward = C.RETIRED_VICTORY_PICKS[0]
	C.show_page("end", retired, C.page.acts)
	await frames()
	_check_earned_hover("victory")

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
		, "closing defeat report restores mandatory recovery")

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
		var dim_exits: bool = ui.debrief.exits.all(func(b):
			return b.get_theme_color("font_disabled_color") == T3.colour(&"disabled") and b.mouse_default_cursor_shape == Control.CURSOR_ARROW)
		check(dim_exits, state + ": disabled exits show dim ink and an arrow")
		ui.debrief.advance()
		C.act("closeModal")
		for action in ["title", "newRunScreen", "nextFac", "progTab"]:
			ui._campaign_action(action)
		ui._campaign_action("retrySave")
		check(C.page["kind"] == "end" and C.save_failure_open()
			and C.save_text() == result, state + " blocks exits and a failed retry pays nothing twice")
		C.save_path = path
		ui._campaign_action("retrySave")
		await frames()
		check(C.last_save_ok and C.modal_d == null and FileAccess.get_file_as_string(path) == result
			and C.META["renown"] == 34 + carry["ren"] and run["carry"] == carry and not Campaign.has_saved_run(path),
			state + " retry saves the exact profile, log and completed checkpoint once")
		# Issue 4049 Package 2A: no heir to confirm, so the exit works as soon as the save lands
		ui._campaign_action("title")
		check(C.page["kind"] == "title", state + " allows exit once the save lands")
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

func _check_timeline(state: String) -> void:
	var ledger = ui.debrief
	check(all_text(ledger).countn("Run timeline") == 1, state + ": one run timeline heading across labels and buttons")
	var count: int = ledger.loss_records.size()
	check(count > 1 if state == "first_battle" else count == 0, state + ": expected saved loss records")
	var caption := "Loss records (%d)" % count if count else "Battle log"
	var links: Array = ledger.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree() and b.text == caption)
	check(links.size() == 1, state + ": one visible " + caption + " link")
	if links.size() != 1: return
	links[0].pressed.emit()
	await frames()
	check(ledger.section == "losses" and is_instance_valid(ledger.overlay), state + ": link opens the detail sheet")
	if not is_instance_valid(ledger.overlay): return
	var detail := all_text(ledger.overlay)
	for event in ledger.timeline:
		check(detail.contains(ledger._event_line(event)), state + ": detail lists the battle")
	for record in ledger.loss_records:
		check(detail.contains(record.ship_name), state + ": detail lists the lost ship")
	key(KEY_ESCAPE)
	await frames()
	check(not is_instance_valid(ledger.overlay), state + ": Escape returns to the ledger")

func _salvage_promotions() -> void:
	# Older battle summaries have XP but no ship rollups. Captains can differ from the run's faction.
	C.newRun("vex", "sunward")
	for fac in ["hullbreakers", "glasswrights", "chorus", "eclipse", "meridian", "sunward"]:
		var cap: Dictionary = C.newCaptain(false, fac, fac)
		# Meridian and Sunward share their lower ranks.
		var xp = C.RANK_XP.back()
		C.addXp({"cap": cap}, xp)
		var summary := {"xp": [{"cap": cap, "ship": C.shipName(fac), "xp": xp, "up": true}]}
		var data := {"kind": "battle", "credits": 0, "wrecks": [], "summary": summary}
		var card := VBoxContainer.new()
		UI.VictorySalvage.build(ui, card, {"kind": "victory", "data": data}, [], 900, "Modals")
		var expected: String = C.CAPTAINS[fac]["ranks"].back()
		check(all_text(card).contains("promoted to " + expected), fac + ": promotion without a ship table uses " + expected)
		card.free()

func _progression_checks() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	fixture("first_battle")
	C.act("closeModal")
	await frames()
	await _check_timeline("first_battle")
	var run_data: Dictionary = C.page.data.run
	check(run_data.stats.battles == 0 and run_data.stats.kills < 4 and C.META.renown == 15 and C.masteryXP("vex") == 6,
		"an actual first Battle 1 loss pays 15 Renown and 6 XP")
	var progress := all_text(ui.debrief)
	var goal: Dictionary = ui._end_afford(run_data)[3]
	check(progress.contains("Next perk: Wider counsel in 8 XP") and progress.contains("%s Renown to go" % C.numstr(float(goal.cost) - 15)), "exact first loss targets")
	for entry in [["NextMastery", 6, 14], ["NextUnlock", 15, goal.cost]]:
		var bar = ui.debrief.find_child(entry[0], true, false)
		check(bar != null and bar.get_meta("value") == entry[1] and bar.get_meta("total") == entry[2], "first loss progress " + str(entry[0]))
	C.newRun("vex", "sunward")
	C.RUN.last_battle_report = run_data.last_battle_report
	C.endRun(false, true)
	check(C.META.renown == 15 and C.masteryXP("vex") == 6, "abandon cannot claim participation even with a report")
	C.newRun("vex", "sunward")
	C.endRun(false)
	check(C.META.renown == 15 and C.masteryXP("vex") == 6, "unplayed loss earns no floor")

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
	C.newRun("vex", "sunward")
	C.tel("run_start")
	C.RUN.sector = 3
	C.RUN.stats.battles = 4
	C.RUN.flags.arc_voidsworn_3 = true
	C.show_page("battle", {}, [])
	C.arcComplete("sunward")
	C.RUN.fleet[0].cap.pending = 1
	C.rewardFlow({"cfg": {"kind": "boss"}, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": [{}], "prizes": [{}]})
	for scale_val in [0.9, 1.0, 1.15, 1.3]:
		UiScale.set_player(scale_val)
		await frames(8)
		var text := all_text(ui.modal_box)
		check(text.contains("VICTORY PAYOFF") and not text.contains("Battle pay"), "only the one permanent payoff")
		for reward in C.VICTORY_REWARDS.values(): check(text.containsn(reward.n), "choice visible " + str(reward.n))
		var box = ui.modal_box.find_child("CampaignDialog", true, false)
		check(box != null and root.get_visible_rect().grow(1).encloses(box.get_global_rect()), "reward dialog fits at %s" % scale_val)
		for label in ui.modal_box.find_children("*", "Label", true, false):
			check(label.size.y >= label.get_combined_minimum_size().y - 1 and label.size.x > 0, "reward label fits " + label.text)
	key(KEY_1)   # issue 4049 Package 2A: the one victory payoff is the only choice
	await frames()
	check(C.modal_d != null, "a digit selects the payoff and takes nothing (issue 4299)")
	key(KEY_ENTER)
	await frames()
	var hull: Dictionary = C.HULL_VARIANTS[C.ARC_VARIANT.sunward]
	var command: Dictionary = C.altCommand("vex")
	# Issue 4030: each award is one line on the ledger; what it grants is that line's hover.
	var awards := all_text(ui.debrief)
	var award_tips := all_tips(ui.debrief)
	for phrase in [str(C.VICTORY_REWARDS[C.VICTORY_REWARD_ID].n), "Medal: Oath Kept", "Title: the Steadfast", "Breaker of the Siphon", hull.n]:
		check(awards.contains(phrase), "award on the ledger: " + str(phrase))
	for phrase in ["Burn out the siphon relay", "Balanced fleet doctrine", hull.d, C.MASTERY_PERKS[1].d,
			C.MASTERY_PERKS[2].d, command.n, ui._cmd_text(command, "sunward")]:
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
	C.newRun("vex", "sunward")
	C.tel("run_start")
	C.endRun(false)
	await frames()
	var later := all_text(ui.debrief)
	for phrase in ["Victory payoff:", "Medal:", "Title:", hull.d, C.MASTERY_PERKS[2].d, C.ADMIRALS[locked].d]:
		check(not later.contains(phrase), "no stale distinction " + str(phrase))
	story.queue_free()
	UiScale.set_player(1.0)

func _playtime_checks() -> void:
	# Issue 4388 (note_002): active playtime ignores overnight pauses, clamps sleep spikes, formats >= 60m as 1h 12m,
	# and guards legacy > 6h wall-clock t0 fallbacks as "--" instead of printing 2853m.
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	C.fixed_clock = false
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["opts"]["playtestAll"] = false
	C.META["admirals"]["vex"] = true
	C.tel_log.clear()
	C.newRun("vex", "sunward")
	C.RUN["t0"] = C.now_ms() - 2853.0 * 60000.0
	C.tick_active_play(99999.0)   # OS sleep spike clamps to 1.0s
	check(is_equal_approx(C.run_active_ms, 1000.0), "playtime: dt spike clamps to 1s (got %.1f ms)" % C.run_active_ms)
	for _i in 1079:
		C.tick_active_play(1.0)
	C.endRun(false)
	await frames()
	var txt18 := all_text(ui.debrief)
	check(is_equal_approx(float(C.page["data"].get("mins", -1.0)), 18.0) and txt18.contains("18m") and not txt18.contains("2853m"),
		"playtime: overnight wall-clock gap with 18m active ticks reports 18m (got %s)" % str(C.page["data"].get("mins")))
	# 72 minutes active play formats as "1h 12m"
	C.newRun("vex", "sunward")
	for _i in 4320:
		C.tick_active_play(1.0)
	C.endRun(false)
	await frames()
	var txt72 := all_text(ui.debrief)
	check(is_equal_approx(float(C.page["data"].get("mins", -1.0)), 72.0) and txt72.contains("1h 12m"),
		"playtime: 72m active play formats as 1h 12m")
	# Tracked 0-tick post-patch run formats cleanly as "0m", distinct from unknown "--"
	C.newRun("vex", "sunward")
	C.endRun(false)
	await frames()
	var txt0 := all_text(ui.debrief)
	check(C.page["data"].get("mins") != null and is_zero_approx(float(C.page["data"]["mins"])) and txt0.contains("0m"),
		"playtime: tracked 0-tick run reports 0m cleanly (got %s)" % str(C.page["data"].get("mins")))
	# Legacy pre-patch save with > 6h wall-clock gap and 0 active ticks shows "--" instead of 2853m
	C.newRun("vex", "sunward")
	C.RUN["t0"] = C.now_ms() - 2853.0 * 60000.0
	C.endRun(false)
	await frames()
	var txt_legacy := all_text(ui.debrief)
	check(C.page["data"].get("mins") == null and txt_legacy.contains("--") and not txt_legacy.contains("2853m"),
		"playtime: legacy >6h gap with 0 active ticks omits inflation and shows --")
	C.fixed_clock = true

func _payout_dedup_checks() -> void:
	var cap: float = float(C.masteryXPCap("vex")); var heats: Array = [[], ["h_coffers"], ["h_hunted"]]; var m_pick: Array = [0.0, 10.0, cap - 1.25, cap - 0.04, cap]
	for compact: bool in [false, true]:
		var rng := RandomNumberGenerator.new(); rng.seed = 5177
		UiScale.set_player(1.0); root.size = Vector2i(800, 1000) if compact else Vector2i(1920, 1080)
		await frames(2); ui._rescale()
		for i: int in 12:
			C.META = C.migrateMeta(C.defaultMeta()); C.META["opts"]["playtestAll"] = false
			C.META["renown"] = rng.randi_range(0, 60); C.META["stats"]["losses"] = 0 if i < 6 else 2; C.META["stats"]["wins"] = 1 if (i % 4) == 0 else 0
			var kind: int = i % 6; var zero_c: bool = i == 0; var set_th: bool = i == 8
			C.META["mastery"]["vex"] = 0.0 if zero_c else float(m_pick[i % 5])
			C.tel_log.clear(); C.RUN = null; C.SAVED_RUN = null; C.META["admirals"]["vex"] = true
			var heat: Array = [] if zero_c else (["h_hunted"] if set_th else heats[rng.randi_range(0, 2)])
			C.newRun("vex", "sunward", {"heat": heat})
			var R_run: Dictionary = C.RUN
			R_run["sector"] = 1 if (zero_c or set_th) else (3 if kind == 4 else rng.randi_range(1, 3))
			var b: int = 0 if (zero_c or set_th) else rng.randi_range(1, 5)
			var e: int = 0 if b == 0 else rng.randi_range(0, mini(2, b))
			var bo: int = 0 if b - e == 0 else rng.randi_range(0, mini(1, b - e))
			R_run["stats"] = {"battles": b, "elites": e, "bosses": bo, "kills": 0 if zero_c else (24 if set_th else rng.randi_range(0, 28)), "lost": 0 if kind in [1, 4] else rng.randi_range(1, 3)}
			if kind == 0: R_run["fleet"] = []; ui._end_last_flagship = {}
			if kind == 2: R_run["last_battle_report"] = {"result": "loss"}
			C.endRun(kind == 4, kind == 5); ui.render(); await frames(2)
			var L = ui.debrief; var carry: Dictionary = C.page.data.run.carry; var tag: String = "p5177_%s_%d" % ["c" if compact else "f", i]
			var xp_g: float = snappedf(float(C.z0(carry.get("mxGain"))), 0.1); var xp_s: String = str(C.numstr(xp_g)); var txt: String = all_text(L)
			var keep_row: Control = L.find_child("RunKeeps", true, false) as Control; var keep_xp: Control = keep_row.find_child("KeepXp", false, false) as Control if keep_row != null else null
			var out_n: String = "victory" if kind == 4 else ("run" if kind == 5 else "death")
			check(L._compact == compact and ((keep_row != null and (keep_xp != null) == (xp_g > 0.0)) if kind < 4 else keep_row == null), tag + ": layout and RunKeeps")
			if kind < 4:
				check(not txt.contains("Renown earned this run") and not txt.contains("Renown +") and (compact or txt.contains("Renown in the vault")), tag + ": no lower duplicate")
				check(txt.contains("Mastery XP") and (not txt.contains("+%s Mastery XP" % xp_s) if xp_g > 0.0 else txt.contains("+0 Mastery XP")), tag + ": mastery gain wording")
				_check_earned_hover("death")
			else:
				check(txt.contains("+%s Mastery XP" % xp_s) and (txt.contains("Renown +" + str(C.numstr(carry.ren))) if compact else (txt.contains("Renown earned this run") and txt.contains("Renown in the vault"))), tag + ": non-defeat preserved")
				if not compact: _check_earned_hover(out_n)
			L.open_detail("record"); await frames(2)
			if kind < 4: _check_earned_hover("death")
			elif not compact: _check_earned_hover(out_n)
			L.close_detail(); await frames(2)
	root.size = Vector2i(1920, 1080); UiScale.set_player(1.0); await frames(2); ui._rescale()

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
	if shots == "": await _finale_hovers()
	await _progression_guidance()
	_salvage_promotions()
	fixture("lossless")
	await frames()
	await _check_timeline("lossless")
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
		if state == "win": await _check_timeline(state)
		if state == "abandoned":
			check(all_text(ui.debrief).contains("RUN ABANDONED"), "abandon keeps its own headline")
			_check_earned_hover("run")
		if state == "loss": _check_earned_hover("death")
		readability(state)
		# Neon on PR 3931 (issue 3894): the whole DB1 page, flagship slot and exits included, fits one 1080 screen
		var sc_max: float = ui.debrief.sheet_scroll.get_v_scroll_bar().max_value if ui.debrief.sheet_scroll != null else 0.0
		var sc_vis: float = ui.debrief.sheet_scroll.size.y if ui.debrief.sheet_scroll != null else 0.0
		var page_h: float = ui.debrief.sheet_body.size.y + ui.debrief.sheet_footer.size.y + 60.0 if (ui.debrief.sheet_body != null and ui.debrief.sheet_footer != null) else 0.0
		print("DB1 page height %s: %.0f (scroll %.0f / %.0f)" % [state, page_h, sc_max, sc_vis])
		check(sc_max <= sc_vis + 1.0, state + ": the whole page fits 1920x1080 without scrolling (body %.0f in %.0f px)" % [sc_max, sc_vis])
		if state == "first_loss":
			# RULEBOOK 9.12: headline precedes first loss, and What it bought precedes RunTally and RunTimeline.
			var head_lbl: Control = null
			var bought_lbl: Control = null
			for item in ui.debrief.ink:
				if str(item["text"]) == "THE FLEET IS LOST": head_lbl = item["node"]
				elif str(item["text"]) == "WHAT IT BOUGHT": bought_lbl = item["node"]
			var first_lbl: Control = ui.debrief.find_child("FirstLossNotice", true, false) as Control
			var tally_node: Control = ui.debrief.find_child("RunTally", true, false) as Control
			var tl_node: Control = ui.debrief.find_child("RunTimeline", true, false) as Control
			check(head_lbl != null and first_lbl != null and head_lbl.get_global_rect().position.y < first_lbl.get_global_rect().position.y,
				"first_loss: headline precedes first-loss notice (RULEBOOK 9.12)")
			check(bought_lbl != null and tally_node != null and tl_node != null
				and bought_lbl.get_global_rect().position.y < tally_node.get_global_rect().position.y
				and tally_node.get_global_rect().position.y < tl_node.get_global_rect().position.y,
				"first_loss: What it bought precedes RunTally and RunTimeline (RULEBOOK 9.12)")
		if not ui.debrief.cards.is_empty(): bench_card_contrast(state)
		await capture(state)
		if shots != "" and state == "win":
			Input.warp_mouse(Vector2(110, 780))
			var motion = InputEventMouseMotion.new(); motion.position = Vector2(110, 780); motion.global_position = motion.position; Input.parse_input_event(motion)
			await create_timer(0.8).timeout; await capture("portrait_hover")
			Input.warp_mouse(Vector2(10, 400)); await frames()
		if shots != "" and state == "first_loss":
			for entry in [[KEY_S, "core_sync"], [KEY_L, "hunter"], [KEY_R, "record"], [KEY_B, "receipt"]]:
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
			check(portraits >= 3, stag + ": admiral portrait and bench crests visible (%d)" % portraits)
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
				elif txt == L._last_words(): samples["outcome"] = node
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
			var screen_rect := Rect2(Vector2.ZERO, Vector2(sz))
			check(L.primary != null and screen_rect.grow(1.5).encloses(L.primary.get_global_rect()),
				stag + ": Next Run primary button stays visible above the fold without scrolling")
			var tally_grid: GridContainer = L.find_child("RunTally", true, false) as GridContainer
			check(tally_grid != null and tally_grid.columns == 5,
				stag + ": RunTally keeps 5 columns (got %d)" % (tally_grid.columns if tally_grid != null else -1))
			if L.sheet_scroll != null and L.sheet_scroll.get_v_scroll_bar().max_value > L.sheet_scroll.size.y + 1.0:
				L.sheet_scroll.scroll_vertical = int(ceil(L.sheet_scroll.get_v_scroll_bar().max_value))
				await frames(2)
				check(L.sheet_scroll.scroll_vertical > 0, stag + ": vertical scroll reaches lower sections")
				check(not L.exits.is_empty() and screen_rect.grow(1.5).encloses(L.exits[0].get_global_rect()), stag + ": bottom exits reachable after scroll")
				L.sheet_scroll.scroll_vertical = 0
				await frames(2)
			key(KEY_R); await frames()
			var detail_panel: PanelContainer = L.overlay.find_children("*", "PanelContainer", true, false)[0] if is_instance_valid(L.overlay) else null
			check(detail_panel != null and Rect2(Vector2.ZERO, Vector2(sz)).grow(1.5).encloses(detail_panel.get_global_rect()), stag + ": detail modal fits viewport")
			key(KEY_ESCAPE); await frames()
	# Issue 4388 R2: Next Run primary button stays above the fold without scrolling at 1080p and 1440p across 1.0x, 1.15x, 1.3x (win and loss).
	for sz2 in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		for sc2 in [1.0, 1.15, 1.3]:
			UiScale.set_player(sc2); root.size = sz2
			await frames(); ui._rescale()
			for st2 in ["win", "loss"]:
				fixture(st2); ui.render(); await frames()
				var L2 = ui.debrief
				var vp2 := Rect2(Vector2.ZERO, Vector2(sz2))
				var tag2 := "fold_%dx%d_%.2f_%s" % [sz2.x, sz2.y, sc2, st2]
				check(L2.sheet_scroll != null and L2.sheet_scroll.scroll_vertical == 0, tag2 + ": opens at top without scrolling")
				check(L2.primary != null and vp2.grow(1.5).encloses(L2.primary.get_global_rect()),
					tag2 + ": Next Run CTA visible above the fold (%s in %s)" % [str(L2.primary.get_global_rect()), str(vp2)])
				readability(tag2)
	# Issue 4388 R4: Flagships destroyed hover stays attached on BATTLES across both the full sheet and the compact page, including 0 flagship kills.
	# Issue 4597 (P2-9): the page is chosen by design px. 1152x648 holds 1920 x 1080 of them, so it gets the full sheet; 800x1000 holds 864.
	for cfg_f in [[Vector2i(1280, 1024), false], [Vector2i(1152, 648), false], [Vector2i(1024, 768), false], [Vector2i(800, 1000), true]]:
		UiScale.set_player(1.0); root.size = cfg_f[0]
		await frames(); ui._rescale()
		fixture("win"); ui.render(); await frames()
		var ftag := "flagship_hover_%dx%d" % [cfg_f[0].x, cfg_f[0].y]
		check(ui.debrief._compact == bool(cfg_f[1]), ftag + ": expected compact=%s (got %s)" % [str(cfg_f[1]), str(ui.debrief._compact)])
		check(all_tips(ui.debrief).contains("Flagships destroyed: 1."), ftag + ": win keeps Flagships destroyed: 1. hover on BATTLES")
		fixture("loss")
		C.page["data"]["run"]["stats"]["bosses"] = 0
		ui.render(); await frames()
		check(all_tips(ui.debrief).contains("Flagships destroyed: 0."), ftag + ": zero flagship kills still exposes Flagships destroyed: 0. hover on BATTLES")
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
			for part in ["from battles", "from elites", "from flagships", "from kills", "sectors reached", "View Hull Rewards", "Admirals"]: check(text.contains(part), "renown route keeps " + part)
		if code == KEY_A:
			check(text.contains(str(C.ADMIRALS[run_data["admiral"]]["n"])), "lineage keeps flown admiral")
			for row in paid["shadow"]:
				if float(row["xp"]) > 0: check(text.contains(str(C.ADMIRALS[row["id"]]["n"])) and text.contains(C.numstr(snapped(float(row["xp"]), 0.1))), "lineage keeps bench earnings for " + str(row["id"]))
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
	# Issue 4049 Package 2A: the bench is read only, there is no heir pick and no confirm step, so the exits work at once
	check(ui.debrief.exits.all(func(b): return not b.disabled), "exits are live as soon as the debrief opens")
	var bench_ids: Array = C.benchAdmirals("sunward", "vex")
	check(ui.debrief.cards.size() == bench_ids.size() and ui.debrief.cards.all(func(card): return card is PanelContainer and not (card is Button)),
		"one read-only card per benched admiral (%d cards, %d benched)" % [ui.debrief.cards.size(), bench_ids.size()])
	var share_lbl = ui.debrief.find_child("BenchShare", true, false)
	check(share_lbl != null and str(share_lbl.text).contains("25%"), "a bench card names the flat 25% share")
	check(ui.debrief.find_child("BenchThreshold", true, false) != null, "a bench card shows its own bar's next threshold")
	ui.debrief.open_detail("record"); await frames()
	var ignored := InputEventKey.new(); ignored.keycode = KEY_X; ignored.pressed = true
	check(not ui.debrief.handle_key(ignored) and is_instance_valid(ui.debrief.overlay), "detail ignores unrelated keys")
	ui.debrief.close_detail(); await frames()
	var ready_max: float = ui.debrief.sheet_scroll.get_v_scroll_bar().max_value if ui.debrief.sheet_scroll != null else 0.0
	var ready_vis: float = ui.debrief.sheet_scroll.size.y if ui.debrief.sheet_scroll != null else 0.0
	print("DB1 page height bench: scroll %.0f / %.0f" % [ready_max, ready_vis])
	check(ready_max <= ready_vis + 1.0, "bench: the whole page fits 1920x1080 without scrolling (%.0f in %.0f px)" % [ready_max, ready_vis])
	await capture("bench")
	var steady = C.save_text(); ui.render(); await frames(); check(C.save_text() == steady, "redraw does not repay")
	var enter := InputEventAction.new(); enter.action = "ui_accept"; enter.pressed = true
	ui.debrief.primary.grab_focus()
	root.push_input(enter); await frames()
	var P: Button = ui.debrief.primary
	check(P.get_theme_color("font_color") == P.get_theme_color("font_pressed_color") and P.get_theme_color("font_focus_color") == P.get_theme_color("font_pressed_color"),
		"debrief go action keeps one dark ink on its ember face while pressed by keyboard (mode %s)" % P.get_draw_mode())
	enter.pressed = false
	root.push_input(enter); await frames()
	check(C.page["kind"] == "admiral", "releasing Enter on the go action opens the next faction at once")
	fixture("loss"); await frames()
	ui._campaign_action("title"); check(C.page["kind"] == "title", "the title exit works at once")
	fixture("win"); await frames()
	key(KEY_ENTER); await frames(); check(C.page["kind"] == "admiral", "one Enter opens the next faction")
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
				if C.ADMIRALS[id].get("fac", "sunward") == fac and (adm == "" or str(C.ADMIRALS[id]["n"]).length() > str(C.ADMIRALS[adm]["n"]).length()): adm = id
			for state in ["win", "loss", "rim_loss"]:   # 2732: each full faction ending is one action away, in The record.
				fixture(state, fac, adm); await frames(); readability(str(sz) + " " + fac + " " + state)
				var ending: String = C.runEnding({"fac": fac, "sector": 2 if state == "loss" else 3}, state == "win")
				check(ending.count(". ") + 1 == 2 and ending.ends_with("."), fac + " " + state + " ending is two sentences")
				# Issue 4597: a win keeps its ending on the page. A defeat shows its lead line and what you keep, with the ending in The record.
				check(all_text(ui).replace("\n", " ").contains(ending) == (state == "win"), fac + " " + state + " ending is on the page only after a win")
				var kept: Control = ui.debrief.find_child("RunKeeps", true, false)
				check((kept != null) == (state != "win"), fac + " " + state + " shows what you keep only on a defeat")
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
	var owed: String = str(C.TB.STORY_BEAT3["sunward"]["id"])
	var base_win: String = str(C.TB["RUN_ENDING"]["sunward"]["win"])
	check(C.runEnding({"fac": "sunward", "flags": {"vs_sold": 1}}, true) != base_win, "voidsworn: a sold shard without buyback gets the sale ending")
	check(C.runEnding({"fac": "sunward", "flags": {"vs_sold": 1, owed: "vs_bought"}}, true) == base_win, "voidsworn: buying back your standing at beat 3 restores the plain win")
	if shots == "":
		await save_failure_checks()
		await _progression_checks()
		await _playtime_checks()
		await _payout_dedup_checks()
	print("DB1: " + ("PASS" if failures == 0 else "FAIL " + str(failures)))
	ui.queue_free(); await frames(); preload("res://render/ship_view.gd").clear_static()
	quit(0 if failures == 0 else 1)
