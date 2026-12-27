extends SceneTree
# Issue 3597: headless verification of tightened campaign story arc prose and upgraded event modal
# formatting/readability across all six factions (Beats 1, 2, 3, event_result, relic_pick, map event)
# at 1920x1080, 1280x720, and 1024x768 Larger (1.3x).
# Run: godot --headless --path godot --script res://ui/campaign/test/event_modal_readability_3597_test.gd

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const ChoiceScript := preload("res://ui/campaign/choice_button.gd")

const B1_FLAGS := {
	"sunward": ["vs_hand", "vs_sold"],
	"meridian": ["hg_offbook", "hg_orders"],
	"hullbreakers": ["cs_rigged", "cs_party"],
	"chorus": ["ch_ate", "ch_smell"],
	"glasswrights": ["it_song", "it_mercy"],
	"eclipse": ["dd_writ", "dd_patient"],
}

var fails := 0
var checked_modals := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + what)


func settle(n := 4) -> void:
	for _i in n:
		await process_frame


func _visible_labels(node: Node) -> Array:
	var out: Array = []
	for ch in node.find_children("*", "Label", true, false):
		if (ch as Control).is_visible_in_tree():
			out.append(ch)
	return out


func _inspect_modal(ui: CanvasLayer, tag: String, expect_choices := true, strict_choice_chars := true, expect_gate_tag := false, expect_locked := false) -> void:
	checked_modals += 1
	var view := root.get_visible_rect()
	var dlg := ui.modal_box.find_child("CampaignDialog", true, false) as Control
	check(dlg != null and dlg.is_visible_in_tree(), tag + ": CampaignDialog is visible")
	if dlg == null:
		return
	var drect := dlg.get_global_rect()
	check(drect.position.x >= -1.0 and drect.end.x <= view.size.x + 1.0,
		"%s: dialog fits horizontally (%.1f..%.1f in %.0f)" % [tag, drect.position.x, drect.end.x, view.size.x])
	check(drect.position.y >= -1.0 and drect.end.y <= view.size.y + 1.0,
		"%s: dialog fits vertically (%.1f..%.1f in %.0f)" % [tag, drect.position.y, drect.end.y, view.size.y])
	var sc := ui._modal_scroll as ScrollContainer
	check(sc != null and sc.is_visible_in_tree(), tag + ": modal ScrollContainer is visible")
	var sc_rect := sc.get_global_rect() if sc != null else drect
	var content := (sc.get_child(0) as Control) if (sc != null and sc.get_child_count() > 0) else dlg
	var content_rect := content.get_global_rect()
	check(content_rect.position.x >= sc_rect.position.x - 1.0 and content_rect.end.x <= sc_rect.end.x + 1.0,
		"%s: modal content fits horizontally in scroll area (%.1f..%.1f in %.1f..%.1f)" % [
			tag, content_rect.position.x, content_rect.end.x, sc_rect.position.x, sc_rect.end.x])
	var floor_px := Kit.px(17, ui.k)
	var choice_px := Kit.px(19, ui.k)
	var story_labels := 0
	var choice_titles := 0
	var gate_tags := 0
	var locked_tags := 0
	var labels := _visible_labels(dlg)
	var label_rects: Array[Rect2] = []
	for l: Label in labels:
		check(not l.text.contains("{") and not l.text.contains("}"), tag + ": no unresolved token in " + l.text.left(60))
		check(not l.text.contains("\u2014") and not l.text.contains("\u2013"), tag + ": no em/en dash in " + l.text.left(60))
		if l.text.strip_edges() == "LOCKED":
			locked_tags += 1
		var rect := l.get_global_rect()
		label_rects.append(rect)
		if not l.text.is_empty():
			check(rect.size.x > 0.0 and rect.size.y > 0.0, "%s: label '%s' has positive bounds" % [tag, l.text.left(32)])
		check(rect.position.x >= -1.0 and rect.end.x <= view.size.x + 1.0,
			"%s: label '%s' stays horizontally inside viewport (%.1f..%.1f in %.0f)" % [tag, l.text.left(32), rect.position.x, rect.end.x, view.size.x])
		check(rect.position.x >= drect.position.x - 1.0 and rect.end.x <= drect.end.x + 1.0,
			"%s: label '%s' stays horizontally inside dialog (%.1f..%.1f in %.1f..%.1f)" % [tag, l.text.left(32), rect.position.x, rect.end.x, drect.position.x, drect.end.x])
		if sc != null and sc.is_ancestor_of(l):
			check(rect.position.x >= sc_rect.position.x - 1.0 and rect.end.x <= sc_rect.end.x + 1.0,
				"%s: label '%s' stays horizontally inside scroll viewport (%.1f..%.1f in %.1f..%.1f)" % [tag, l.text.left(32), rect.position.x, rect.end.x, sc_rect.position.x, sc_rect.end.x])
			check(rect.position.x >= content_rect.position.x - 1.0 and rect.end.x <= content_rect.end.x + 1.0 and rect.position.y >= content_rect.position.y - 1.0 and rect.end.y <= content_rect.end.y + 1.0,
				"%s: label '%s' stays inside modal content area (%s in %s)" % [tag, l.text.left(32), str(rect), str(content_rect)])
		else:
			check(rect.position.y >= drect.position.y - 1.0 and rect.end.y <= drect.end.y + 1.0,
				"%s: label '%s' stays vertically inside dialog (%s in %s)" % [tag, l.text.left(32), str(rect), str(drect)])
		if l.get_parent() is Control:
			var prect := (l.get_parent() as Control).get_global_rect()
			check(rect.position.x >= prect.position.x - 1.0 and rect.end.x <= prect.end.x + 1.0 and rect.position.y >= prect.position.y - 1.0 and rect.end.y <= prect.end.y + 1.0,
				"%s: label '%s' stays inside parent bounds (%s in %s)" % [tag, l.text.left(32), str(rect), str(prect)])
		if not l.has_meta("text_role") or l.text.is_empty():
			continue
		var screen: String = l.get_meta("text_screen")
		var role: String = l.get_meta("text_role")
		var fs := l.get_theme_font_size("font_size")
		check(fs >= floor_px, "%s: %s/%s font size %d >= %d" % [tag, screen, role, fs, floor_px])
		if role == "choice":
			choice_titles += 1
			check(fs >= choice_px, "%s: choice title font size %d >= %d" % [tag, fs, choice_px])
		if role == "requirement" and l.text.begins_with("["):
			gate_tags += 1
		if role == "story":
			story_labels += 1
			check(l.get_theme_constant("line_spacing") >= ui.px(4), "%s: story label has comfortable line spacing" % tag)
		check(l.autowrap_mode != TextServer.AUTOWRAP_OFF, "%s: %s/%s enables word wrapping" % [tag, screen, role])
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			check(l.get_combined_minimum_size().y <= l.size.y + 1.0,
				"%s: %s/%s has no clipped lines (min %.1f vs %.1f)" % [tag, screen, role, l.get_combined_minimum_size().y, l.size.y])
			var font := l.get_theme_font("font")
			var para := TextParagraph.new()
			para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			para.width = maxf(1.0, l.size.x)
			para.add_string(l.text, font, fs)
			var used_x := 0.0
			for line_i in para.get_line_count():
				used_x = maxf(used_x, para.get_line_size(line_i).x)
			check(used_x <= l.size.x + 1.0,
				"%s: %s/%s wrapped text fits label width (%.1f <= %.1f)" % [tag, screen, role, used_x, l.size.x])
			var issue := Kit.text_issue(l.text, screen, role, font, fs, l.size.x)
			if strict_choice_chars or role != "choice":
				check(issue == "", "%s: %s" % [tag, issue])
			else:
				# Beat 3 choice labels in campaign_tables.json are parity-locked; enforce <= 2 lines and width fit.
				check(para.get_line_count() <= 2, "%s: beat3 choice fits in <= 2 lines (got %d)" % [tag, para.get_line_count()])
	# Issue 4299: the confirm button stands under the scrolling words, so a scrolled label counts only where it is drawn.
	for i in range(labels.size()):
		if sc != null and sc.is_ancestor_of(labels[i]): label_rects[i] = label_rects[i].intersection(sc_rect)
	for i in range(labels.size()):
		for j in range(i + 1, labels.size()):
			check(not label_rects[i].intersects(label_rects[j]),
				"%s: labels do not overlap ('%s' %s vs '%s' %s)" % [
					tag, (labels[i] as Label).text.left(28), str(label_rects[i]), (labels[j] as Label).text.left(28), str(label_rects[j])])
	if expect_choices:
		check(choice_titles >= 2, "%s: renders at least two choice titles (got %d)" % [tag, choice_titles])
		check(ui._pick != null and ui._pick.commit.is_visible_in_tree() and drect.encloses(ui._pick.commit.get_global_rect()) and not sc.is_ancestor_of(ui._pick.commit),
			tag + ": the confirm button stays in reach while the story scrolls")
		for node in dlg.find_children("*", "PanelContainer", true, false):
			if node.get_script() != ChoiceScript:
				continue
			var sb := (node as PanelContainer).get_theme_stylebox("panel")
			if sb is StyleBoxTexture and (sb as StyleBoxTexture).texture != null:
				var path := (sb as StyleBoxTexture).texture.resource_path
				if path.contains("btn_primary_"):
					# Issue 4780: an event row starts with its number, so its words no longer start at the box's padding. Measure the words.
					var words: Label = labels.filter(func(l: Label) -> bool: return node.is_ancestor_of(l) and l.get_meta("text_role", "") == "choice")[0]
					var clear := words.get_global_rect().position.x - (node as Control).get_global_rect().position.x
					check(clear >= float(Kit.px(26.0, ui.k)), "%s: accented choice clears left ember bar (L=%.1f)" % [tag, clear])
	check(story_labels >= 1 or not expect_choices, "%s: renders story text" % tag)
	# Issue 4388 (note_033): zero nested drawn PanelContainer inside event story well (no frame-inside-frame).
	for well in dlg.find_children("*", "Control", true, false):
		if not well.has_meta("story_block"):
			continue
		var nested_drawn: Array = well.find_children("*", "PanelContainer", true, false).filter(func(p):
			return p.is_visible_in_tree() and not (p.get_theme_stylebox("panel") is StyleBoxEmpty))
		check(nested_drawn.is_empty(), "%s: zero nested drawn PanelContainer inside event story well (%d)" % [tag, nested_drawn.size()])
		for q in well.find_children("*", "Control", true, false):
			if q.has_meta("comms_box"):
				check(not (q is PanelContainer), "%s: comms quote uses unboxed accent bar, not PanelContainer" % tag)
	if expect_gate_tag:
		check(gate_tags >= 1, "%s: renders gated requirement tag (got %d)" % [tag, gate_tags])
	if expect_locked:
		check(locked_tags >= 1, "%s: renders locked badge on silenced option (got %d)" % [tag, locked_tags])


func _run() -> void:
	var c := Campaign.new()
	var err := c.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.arcs_on = true

	var host := Node.new()
	root.add_child(host)
	var ui := UI.new()
	ui.use_3d_map = false
	host.add_child(ui)
	var story := Story.new()
	story.name = "Story"
	story.C = c
	story.career.persist = false
	host.add_child(story)
	ui.bind(c)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(c)

	# 1. All six factions: Beat 1, Beat 2 (both flag branches), Beat 3 at 1080p.
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()

	for fac in c.RUN_FACTIONS:
		var adm_id: String = c.TB.STORY_BEAT3[fac]["spotlights"].keys()[0]
		c.META = c.defaultMeta()
		c.META["admirals"][adm_id] = true
		c.rng.rnd_seed(3597)
		c.newRun(adm_id, fac)
		c.RUN["credits"] = 300.0
		c.RUN["relics"] = [c.RELICS.keys()[0], c.RELICS.keys()[1]]
		c.RUN["inventory"] = [c.MODULES.keys()[0]]
		c.mapScreen()

		# Beat 1
		var b1: Dictionary = story.arc_beat(1)
		check(not b1.is_empty(), fac + " beat 1 loads")
		check(str(b1.get("arc_name", "")) != "", fac + " beat 1 carries arc_name eyebrow")
		check(str(b1.get("charge", "")) != "", fac + " beat 1 carries charge directive")
		check(str(b1.get("b", "")).contains("\n\n"), fac + " beat 1 separates beats with paragraph breaks")
		var b1_words := str(b1.get("b", "")).split(" ", false).size()
		var b1_cap := 85 if fac == "sunward" else 95
		check(b1_words <= b1_cap, "%s beat 1 prose is crisp (%d words <= %d)" % [fac, b1_words, b1_cap])
		c.show_event(b1)
		await settle()
		_inspect_modal(ui, "%s beat1 1080p" % fac, true)

		# Beat 2 across both Beat 1 flag branches
		for b1_flag in B1_FLAGS[fac]:
			c.RUN["flags"] = {b1_flag: 1}
			var b2: Dictionary = story.arc_beat(2)
			check(not b2.is_empty(), fac + " beat 2 loads for " + b1_flag)
			check(str(b2.get("b", "")).contains("\n\n"), fac + " beat 2 separates beats with paragraph breaks")
			var b2_words := str(b2.get("b", "")).split(" ", false).size()
			check(b2_words <= 100, "%s beat 2 (%s) prose is crisp (%d words <= 100)" % [fac, b1_flag, b2_words])
			if fac == "chorus" and b1_flag == "ch_ate":
				var hunger_preview := ""
				for opt in b2.get("o", []):
					if opt is Dictionary and str(opt.get("k", "")) == "hunger":
						hunger_preview = str(opt.get("s", ""))
				check(hunger_preview.contains("Memory goes silent for this run."),
					"chorus beat 2 hunger choice keeps run-long lock preview (got '%s')" % hunger_preview)
			var has_quote := false
			for line in str(b2.get("b", "")).split("\n", false):
				if ui._is_comms_quote(line.strip_edges()):
					has_quote = true
			check(has_quote, "%s beat 2 (%s) formats rival comms line as quote" % [fac, b1_flag])
			c.show_event(b2)
			await settle()
			_inspect_modal(ui, "%s beat2(%s) 1080p" % [fac, b1_flag], true)

		# Beat 3
		c.RUN["sector"] = 3
		c.RUN["flags"] = {B1_FLAGS[fac][0]: 1}
		c.showBeat3()
		await settle()
		_inspect_modal(ui, "%s beat3 1080p" % fac, true, false)

	# 2. Responsive check on The Ember Shard, real map events (campaign_tables.json), gated Beat 2/3 cards,
	# relic_pick, and event_result at 1080p, 720p, and 1024x768 Larger (1.3x).
	var map_event_shrine: Dictionary = {}
	var map_event_derelict: Dictionary = {}
	for ev_row in c.EVENTS:
		if ev_row is Dictionary:
			if str(ev_row.get("id", "")) == "shrine":
				map_event_shrine = ev_row
			elif str(ev_row.get("id", "")) == "derelict":
				map_event_derelict = ev_row
	check(not map_event_shrine.is_empty(), "campaign_tables.json includes real map event 'shrine'")
	check(not map_event_derelict.is_empty(), "campaign_tables.json includes real map event 'derelict'")

	var cases := [
		["1080p", Vector2i(1920, 1080), 1.0],
		["1080p_larger", Vector2i(1920, 1080), 1.3],
		["720p", Vector2i(1280, 720), 1.0],
		["1024x768_larger", Vector2i(1024, 768), 1.3],
	]
	for cs in cases:
		root.size = cs[1]
		UiScale.set_player(cs[2])
		await settle()

		# Sunward Crusade run: Ember Shard (Beat 1), gated Beat 2, gated Beat 3, real map events, relic picker, result.
		c.META = c.defaultMeta()
		c.META["admirals"]["vex"] = true
		c.rng.rnd_seed(3597)
		c.newRun("vex", "sunward")
		c.RUN["credits"] = 200.0
		c.RUN["relics"] = [c.RELICS.keys()[0], c.RELICS.keys()[1]]
		c.RUN["inventory"] = [c.MODULES.keys()[0]]
		c.mapScreen()

		var ember: Dictionary = story.arc_beat(1)
		c.show_event(ember)
		await settle()
		_inspect_modal(ui, "ember_shard " + cs[0], true)

		c.RUN["flags"] = {"vs_hand": 1}
		var vs_b2: Dictionary = story.arc_beat(2)
		check(not vs_b2.is_empty(), "voidsworn gated beat 2 loads at " + cs[0])
		c.show_event(vs_b2)
		await settle()
		_inspect_modal(ui, "voidsworn_beat2_gated " + cs[0], true, true, true)

		c.RUN["sector"] = 3
		check(c.showBeat3(), "voidsworn gated beat 3 opens at " + cs[0])
		await settle()
		_inspect_modal(ui, "voidsworn_beat3_gated " + cs[0], true, false, true)

		if not map_event_shrine.is_empty():
			c.show_event(c._event_for_faction(map_event_shrine))
			await settle()
			_inspect_modal(ui, "map_event_shrine " + cs[0], true, true, true)

		if not map_event_derelict.is_empty():
			c.show_event(c._event_for_faction(map_event_derelict))
			await settle()
			_inspect_modal(ui, "map_event_derelict " + cs[0], true, true, true)

		c.show_event(ember)
		await settle()
		c.relic_pick_modal(0)
		await settle()
		_inspect_modal(ui, "relic_pick " + cs[0], true)

		c.show_modal("event_result", {"ev": ember, "lines": [ember["outs"]["carry"], "Gain salvage: Seren's shard.", "Hunter clock moves on 1."]}, [["closeModal", "", 1]])
		await settle()
		_inspect_modal(ui, "event_result " + cs[0], false)

		# Chorus run: gated Beat 2 (Hunger choice preview) and gated/locked Beat 3 (Memory silenced by Hunger).
		var ch_adm: String = c.TB.STORY_BEAT3["chorus"]["spotlights"].keys()[0]
		c.META = c.defaultMeta()
		c.META["admirals"][ch_adm] = true
		c.rng.rnd_seed(3597)
		c.newRun(ch_adm, "chorus")
		c.RUN["credits"] = 200.0
		c.RUN["relics"] = [c.RELICS.keys()[0]]
		c.mapScreen()

		c.RUN["flags"] = {"ch_ate": 1}
		var ch_b2: Dictionary = story.arc_beat(2)
		check(not ch_b2.is_empty(), "chorus gated beat 2 loads at " + cs[0])
		c.show_event(ch_b2)
		await settle()
		_inspect_modal(ui, "chorus_beat2_gated " + cs[0], true, true, true)

		c.RUN["sector"] = 3
		c.RUN["flags"] = {"ch_ate": 1, "ch_hunger": 1}
		check(c.showBeat3(), "chorus gated/locked beat 3 opens at " + cs[0])
		await settle()
		_inspect_modal(ui, "chorus_beat3_gated " + cs[0], true, false, true, true)

	# 3. Null-safety check: an event option omitting the "r" key renders cleanly without crashing.
	root.size = Vector2i(1280, 720)
	UiScale.set_player(1.0)
	await settle()
	var no_r_event := {
		"id": "test_no_r",
		"t": "Silent Relay",
		"b": "A drifting beacon repeats an empty carrier wave.",
		"o": [
			{"k": "listen", "l": "Log the frequency", "s": "Nothing happens."},
			{"k": "leave", "l": "Move on", "s": "Nothing happens.", "r": {}},
		],
	}
	c.show_event(no_r_event)
	await settle()
	_inspect_modal(ui, "option_without_r 720p", true)

	UiScale.set_player(1.0)
	host.queue_free()
	await settle()
	print("event_modal_readability_3597: %s (%d modals checked, %d failed)" % ["PASS" if fails == 0 else "FAIL", checked_modals, fails])
	quit(0 if fails == 0 else 1)
