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
	"voidsworn": ["vs_hand", "vs_sold"],
	"hegemony": ["hg_offbook", "hg_orders"],
	"corsair": ["cs_rigged", "cs_party"],
	"chorus": ["ch_ate", "ch_smell"],
	"ithar": ["it_song", "it_mercy"],
	"deathless": ["dd_writ", "dd_patient"],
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


func _inspect_modal(ui: CanvasLayer, tag: String, expect_choices := true, strict_choice_chars := true) -> void:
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
	var floor_px := Kit.px(17, ui.k)
	var choice_px := Kit.px(19, ui.k)
	var story_labels := 0
	var choice_titles := 0
	for l: Label in _visible_labels(dlg):
		check(not l.text.contains("{") and not l.text.contains("}"), tag + ": no unresolved token in " + l.text.left(60))
		check(not l.text.contains("\u2014") and not l.text.contains("\u2013"), tag + ": no em/en dash in " + l.text.left(60))
		if not l.has_meta("text_role") or l.text.is_empty():
			continue
		var screen: String = l.get_meta("text_screen")
		var role: String = l.get_meta("text_role")
		var fs := l.get_theme_font_size("font_size")
		check(fs >= floor_px, "%s: %s/%s font size %d >= %d" % [tag, screen, role, fs, floor_px])
		if role == "choice":
			choice_titles += 1
			check(fs >= choice_px, "%s: choice title font size %d >= %d" % [tag, fs, choice_px])
		if role == "story":
			story_labels += 1
			check(l.get_theme_constant("line_spacing") >= ui.px(4), "%s: story label has comfortable line spacing" % tag)
		var rect := l.get_global_rect()
		check(rect.position.x >= -1.0 and rect.end.x <= view.size.x + 1.0,
			"%s: %s/%s stays horizontally inside viewport" % [tag, screen, role])
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			check(l.get_combined_minimum_size().y <= l.size.y + 1.0,
				"%s: %s/%s has no clipped lines (min %.1f vs %.1f)" % [tag, screen, role, l.get_combined_minimum_size().y, l.size.y])
			if view.size.x >= 1920.0:
				var issue := Kit.text_issue(l.text, screen, role, l.get_theme_font("font"), fs, l.size.x)
				if strict_choice_chars or role != "choice":
					check(issue == "", "%s: %s" % [tag, issue])
				else:
					# Beat 3 choice labels in campaign_tables.json are parity-locked; enforce <= 2 lines and width fit.
					var para := TextParagraph.new()
					para.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
					para.width = maxf(1.0, l.size.x)
					para.add_string(l.text, l.get_theme_font("font"), fs)
					check(para.get_line_count() <= 2, "%s: beat3 choice fits in <= 2 lines (got %d)" % [tag, para.get_line_count()])
	if expect_choices:
		check(choice_titles >= 2, "%s: renders at least two choice titles (got %d)" % [tag, choice_titles])
		for node in dlg.find_children("*", "PanelContainer", true, false):
			if node.get_script() != ChoiceScript:
				continue
			var sb := (node as PanelContainer).get_theme_stylebox("panel")
			if sb is StyleBoxTexture and (sb as StyleBoxTexture).texture != null:
				var path := (sb as StyleBoxTexture).texture.resource_path
				if path.contains("btn_primary_"):
					check(sb.get_margin(SIDE_LEFT) >= float(Kit.px(26.0, ui.k)),
						"%s: accented choice clears left ember bar (L=%.1f)" % [tag, sb.get_margin(SIDE_LEFT)])
	check(story_labels >= 1 or not expect_choices, "%s: renders story text" % tag)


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
		var b1_cap := 85 if fac == "voidsworn" else 95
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

	# 2. Responsive check on The Ember Shard, Beat 2, relic_pick, and event_result at 1080p, 720p, and 1024x768 Larger.
	c.META = c.defaultMeta()
	c.META["admirals"]["vex"] = true
	c.rng.rnd_seed(3597)
	c.newRun("vex", "voidsworn")
	c.RUN["credits"] = 200.0
	c.RUN["relics"] = [c.RELICS.keys()[0], c.RELICS.keys()[1]]
	c.mapScreen()
	var ember: Dictionary = story.arc_beat(1)
	var cases := [
		["1080p", Vector2i(1920, 1080), 1.0],
		["720p", Vector2i(1280, 720), 1.0],
		["1024x768_larger", Vector2i(1024, 768), 1.3],
	]
	for cs in cases:
		root.size = cs[1]
		UiScale.set_player(cs[2])
		await settle()
		c.show_event(ember)
		await settle()
		_inspect_modal(ui, "ember_shard " + cs[0], true)

		c.relic_pick_modal(0)
		await settle()
		_inspect_modal(ui, "relic_pick " + cs[0], true)

		c.show_modal("event_result", {"ev": ember, "lines": [ember["outs"]["carry"], "Gain salvage: Seren's shard.", "Nemesis clock moves on 1."]}, [["closeModal", "", 1]])
		await settle()
		_inspect_modal(ui, "event_result " + cs[0], false)

	UiScale.set_player(1.0)
	host.queue_free()
	await settle()
	print("event_modal_readability_3597: %s (%d modals checked, %d failed)" % ["PASS" if fails == 0 else "FAIL", checked_modals, fails])
	quit(0 if fails == 0 else 1)
