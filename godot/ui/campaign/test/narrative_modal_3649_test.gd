extends SceneTree
# Issue 3649: verifies the redesigned Sector Intro / Sector Transition / Story Beat / Event
# modal layout (story block, tactical conditions strip, comms quote box, footer Enemy Dossier
# button, choice outcome chips) and Chorus Bio-fleet / bio-ship / Growth Cradle UI terminology
# across 1920x1080, 1280x1024 Larger (1.3x), 1280x720, and 1024x768 Larger (1.3x).
# Run: godot --headless --path godot --script res://ui/campaign/test/narrative_modal_3649_test.gd

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const View := preload("res://campaign/campaign_view.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")

var fails := 0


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


func _all_text(node: Node) -> String:
	var parts := PackedStringArray()
	for ch in node.find_children("*", "Label", true, false):
		if (ch as Control).is_visible_in_tree():
			parts.append(str((ch as Label).text))
	for ch in node.find_children("*", "Button", true, false):
		if (ch as Control).is_visible_in_tree():
			parts.append(str((ch as Button).text))
	return "\n".join(parts)


func _find_meta(root_node: Node, key: String) -> Array:
	var out: Array = []
	for ch in root_node.find_children("*", "Control", true, false):
		if ch.has_meta(key):
			out.append(ch)
	return out


func _check_geometry(ui: CanvasLayer, tag: String) -> void:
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
	var sc := ui._modal_scroll as ScrollContainer
	var sc_rect := sc.get_global_rect() if sc != null else drect
	var labels := _visible_labels(dlg)
	var vis_labels: Array[Label] = []
	var rects: Array[Rect2] = []
	for l: Label in labels:
		var r := l.get_global_rect()
		check(not l.text.contains("\u2014") and not l.text.contains("\u2013"), tag + ": zero em/en dashes in " + l.text.left(48))
		check(not l.text.contains(";"), tag + ": zero semicolons in " + l.text.left(48))
		check(l.get_theme_font_size("font_size") >= floor_px, "%s: >=17px floor for '%s'" % [tag, l.text.left(32)])
		check(r.position.x >= drect.position.x - 1.0 and r.end.x <= drect.end.x + 1.0,
			"%s: label '%s' stays inside dialog horizontally" % [tag, l.text.left(32)])
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			check(l.get_combined_minimum_size().y <= l.size.y + 1.0,
				"%s: label '%s' has no clipped lines" % [tag, l.text.left(32)])
		var vr := r.intersection(sc_rect) if (sc != null and sc.is_ancestor_of(l)) else r
		if vr.size.x > 0.5 and vr.size.y > 0.5:
			vis_labels.append(l)
			rects.append(vr)
	for i in range(vis_labels.size()):
		for j in range(i + 1, vis_labels.size()):
			check(not rects[i].intersects(rects[j]),
				"%s: labels do not overlap ('%s' vs '%s')" % [tag, vis_labels[i].text.left(24), vis_labels[j].text.left(24)])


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

	var sizes := [
		["1080p", Vector2i(1920, 1080), 1.0],
		["1280x1024_larger", Vector2i(1280, 1024), 1.3],
		["720p", Vector2i(1280, 720), 1.0],
		["1024x768_larger", Vector2i(1024, 768), 1.3],
	]

	for sz in sizes:
		root.size = sz[1]
		UiScale.set_player(sz[2])
		await settle()

		# 1. Sector I Intro (Sunward Crusade, Scarcity condition)
		c.META = c.defaultMeta()
		c.META["admirals"]["vex"] = true
		c.rng.rnd_seed(3649)
		c.newRun("vex", "voidsworn")
		c.RUN["map"]["cond"] = "scarce"
		c.introModal()
		await settle()

		var dlg := ui.modal_box.find_child("CampaignDialog", true, false) as Control
		_check_geometry(ui, "sector_intro_vs " + sz[0])
		var stories := _find_meta(dlg, "story_block")
		check(stories.size() == 1, sz[0] + ": Sector Intro has dedicated story_block")
		if not stories.is_empty():
			var s_txt := _all_text(stories[0])
			check(not s_txt.contains("%"), sz[0] + ": story block keeps raw % modifiers out of prose")
			check(s_txt.contains("holding the jump gate"), sz[0] + ": story block keeps jump gate guidance")
		var strips := _find_meta(dlg, "conditions_strip")
		check(strips.size() == 1, sz[0] + ": Sector Intro has dedicated conditions_strip")
		if not strips.is_empty():
			var c_txt := _all_text(strips[0])
			var chips := _find_meta(strips[0], "tactical_chip")
			check(chips.size() >= 4, sz[0] + ": Scarcity conditions strip renders >= 4 tactical chips (got %d)" % chips.size())
			check(c_txt.contains("HELD BY ") and c_txt.contains("YARD PRICES +20%") and c_txt.contains("REPAIRS -25%") and c_txt.contains("BATTLE PAY +25%"),
				sz[0] + ": Scarcity conditions strip renders holder and semantic modifier chips")
		var comms := _find_meta(dlg, "comms_box")
		check(comms.size() >= 1, sz[0] + ": Sector Intro separates commander quote into comms_box")
		if not comms.is_empty():
			var q_lbls := _visible_labels(comms[0])
			check(q_lbls.size() >= 2, sz[0] + ": comms_box splits uppercase speaker header and dialogue body")
			check(not q_lbls[0].text.contains("\""), sz[0] + ": comms speaker header is separated from quote text")
		var dossier_btns := _find_meta(dlg, "dossier_footer_btn")
		var footer_rows := _find_meta(dlg, "modal_actions")
		var drawers := _find_meta(dlg, "enemy_dossier_drawer")
		check(dossier_btns.size() == 1 and footer_rows.size() == 1 and drawers.size() == 1,
			sz[0] + ": Enemy dossier button lives in modal footer alongside drawer")
		if not dossier_btns.is_empty() and not footer_rows.is_empty() and not drawers.is_empty():
			var btn := dossier_btns[0] as Button
			var foot := footer_rows[0] as Control
			var drawer := drawers[0] as Control
			check(foot.is_ancestor_of(btn) and not ui._modal_scroll.is_ancestor_of(btn),
				sz[0] + ": Enemy dossier button sits inside modal footer bar, not loose in scroll body")
			check(not drawer.visible, sz[0] + ": Enemy dossier drawer starts collapsed")
			btn.pressed.emit()
			await settle()
			check(drawer.visible, sz[0] + ": clicking footer Enemy dossier opens drawer")
			_check_geometry(ui, "sector_intro_vs_dossier " + sz[0])
			btn.pressed.emit()
			await settle()
			check(not drawer.visible, sz[0] + ": clicking footer Enemy dossier again closes drawer")

		# 2. Story Beat 1 (THE EMBER SHARD): crisp prose + semantic choice chips
		var b1: Dictionary = story.arc_beat(1)
		c.show_event(b1)
		await settle()
		_check_geometry(ui, "ember_shard " + sz[0])
		dlg = ui.modal_box.find_child("CampaignDialog", true, false) as Control
		var ev_chips := _find_meta(dlg, "tactical_chip")
		check(ev_chips.size() >= 3, sz[0] + ": Ember Shard choices render semantic outcome chips (got %d)" % ev_chips.size())
		var ev_txt := _all_text(dlg)
		check(ev_txt.contains("VAULT SALVAGE") and ev_txt.contains("HUNTER CLOCK +1") and ev_txt.contains("+100 CREDITS"),
			sz[0] + ": Ember Shard renders VAULT SALVAGE, HUNTER CLOCK +1, and +100 CREDITS chips")
		check(not ev_txt.contains("+100 credits"),
			sz[0] + ": Ember Shard sell sublabel does not duplicate +100 credits chip")
		check(not ev_txt.contains(", hunting this sector,") and not ev_txt.contains("Then belt wardens hail:"),
			sz[0] + ": Ember Shard removes AI colon/comma cadence")

		# 3. Story Beat 2 (THE DAWN HORN): rival comms quote separated into comms_box
		c.RUN["flags"] = {"vs_hand": 1}
		c.show_event(story.arc_beat(2))
		await settle()
		_check_geometry(ui, "dawn_horn " + sz[0])
		dlg = ui.modal_box.find_child("CampaignDialog", true, false) as Control
		check(_find_meta(dlg, "comms_box").size() >= 1, sz[0] + ": Beat 2 renders rival hail in comms_box")

	# 4. Chorus Terminology Consistency: Growth Cradle, Bio-fleet, bio-ships, ZERO brood/spawning dock
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()
	c.META = c.defaultMeta()
	c.META["admirals"]["matriarch"] = true
	c.rng.rnd_seed(3649)
	c.newRun("matriarch", "chorus")
	c.RUN["bio"] = 500.0
	c.RUN["map"]["cond"] = "scarce"

	# 4a. Chorus Sector Intro shows Cradle costs +20% and Regrowth -25%, and b_drone avoids drone-spawn
	check(str(c.HULLS.get("b_drone", {}).get("n", "")) == "Chorus bud-drone",
		"Chorus frigate b_drone uses Chorus bud-drone (got '%s')" % str(c.HULLS.get("b_drone", {}).get("n", "")))
	c.introModal()
	await settle()
	var ch_intro_txt := _all_text(ui.modal_box)
	check(ch_intro_txt.contains("CRADLE COSTS +20%") and ch_intro_txt.contains("REGROWTH -25%"),
		"Chorus Sector Intro uses Cradle costs / Regrowth chips")
	check(not ch_intro_txt.to_lower().contains("brood") and not ch_intro_txt.to_lower().contains("spawning dock"),
		"Chorus Sector Intro contains zero brood or spawning dock")

	# 4a2. Chorus Beat 2 uses Chorus bud-drone (zero drone-spawn) and shows SILENCES MEMORY chip
	c.RUN["flags"] = {"ch_ate": 1}
	c.show_event(story.arc_beat(2))
	await settle()
	var ch_b2_txt := _all_text(ui.modal_box)
	check(ch_b2_txt.contains("Chorus bud-drone") and not ch_b2_txt.to_lower().contains("drone-spawn"),
		"Chorus Beat 2 names Chorus bud-drone with zero drone-spawn")
	check(ch_b2_txt.contains("SILENCES MEMORY") and ch_b2_txt.contains("BIO-FLEET -10% CARAPACE"),
		"Chorus Beat 2 renders SILENCES MEMORY and bio-fleet carapace chips")

	# 4b. Chorus map node view labels Shipyard as Growth Cradle
	var n = c.RUN["map"]["cols"][0][0]
	n["type"] = "shipyard"; n.erase("stock"); n.erase("enc")
	var st := View.stop(c, n)
	check(st["name"] == "Growth Cradle" and st["kind_word"] == "Growth Cradle",
		"Chorus map stop names Shipyard as Growth Cradle (got '%s')" % str(st["name"]))

	# 4c. Chorus Growth Cradle screen
	c.modal_d = null
	c.RUN["curNode"] = n["id"]
	c.shipyardScreen(n)
	ui.render()
	await settle()
	var cradle_txt := _all_text(ui.page_box)
	check(cradle_txt.contains("GROWTH CRADLE") and cradle_txt.contains("LEAVE GROWTH CRADLE"),
		"Chorus shipyard screen shows GROWTH CRADLE and LEAVE GROWTH CRADLE")
	check(cradle_txt.contains("BIO-SHIPS IN YOUR BIO-FLEET") and cradle_txt.contains("BIO-SHIPS TO GROW") and cradle_txt.contains("Grow bio-ship"),
		"Chorus Growth Cradle uses Bio-fleet and bio-ship terminology")
	check(not cradle_txt.to_lower().contains("shipyard") and not cradle_txt.to_lower().contains("spawning dock") and not cradle_txt.to_lower().contains("brood"),
		"Chorus Growth Cradle contains zero shipyard, spawning dock, or brood")

	# 4d. Chorus eatCore modal
	c.show_modal("eatCore", {"cores": [c.PATRONS.keys()[0]]}, [["eatCore", c.PATRONS.keys()[0], 1], ["refuseCoreEat", "", 1]])
	ui.render()
	await settle()
	var eat_txt := _all_text(ui.modal_box)
	check(eat_txt.contains("THE BIO-FLEET HUNGERS.") and eat_txt.contains("bio-ship") and not eat_txt.to_lower().contains("swarm") and not eat_txt.to_lower().contains("brood"),
		"Chorus eatCore modal uses bio-fleet and bio-ship")

	# 4e. Derelict retreat outcome chips (non-Chorus and Chorus, including 1280x1024 Larger)
	var derelict_ev: Dictionary = {}
	for ev_row in c.EVENTS:
		if ev_row is Dictionary and str(ev_row.get("id", "")) == "derelict":
			derelict_ev = ev_row
			break
	check(not derelict_ev.is_empty(), "campaign_tables.json includes 'derelict' event")
	if not derelict_ev.is_empty():
		for d_sz in [["1080p", Vector2i(1920, 1080), 1.0], ["1280x1024_larger", Vector2i(1280, 1024), 1.3]]:
			root.size = d_sz[1]
			UiScale.set_player(d_sz[2])
			await settle()

			c.META = c.defaultMeta()
			c.META["admirals"]["vex"] = true
			c.rng.rnd_seed(3649)
			c.newRun("vex", "voidsworn")
			c.show_event(c._event_for_faction(derelict_ev))
			await settle()
			_check_geometry(ui, "derelict_vs " + d_sz[0])
			var d_vs_txt := _all_text(ui.modal_box)
			check(d_vs_txt.contains("60%: REFIT +40 CREDITS") and d_vs_txt.contains("40%: +20 CREDITS") and d_vs_txt.contains("40%: 1 SHIP -25% HULL"),
				d_sz[0] + ": non-Chorus derelict chips show +40, +20 credits payout, and 1 ship -25% hull warning")

			c.META = c.defaultMeta()
			c.META["admirals"]["matriarch"] = true
			c.rng.rnd_seed(3649)
			c.newRun("matriarch", "chorus")
			c.show_event(c._event_for_faction(derelict_ev))
			await settle()
			_check_geometry(ui, "derelict_chorus " + d_sz[0])
			var d_ch_txt := _all_text(ui.modal_box)
			check(d_ch_txt.contains("60%: REFIT +40 BIOMASS") and d_ch_txt.contains("40%: +20 BIOMASS") and d_ch_txt.contains("40%: 1 BIO-SHIP -25% CARAPACE"),
				d_sz[0] + ": Chorus derelict chips show +40, +20 biomass payout, and 1 bio-ship -25% carapace warning")
			check(not d_ch_txt.to_lower().contains("credits") and not d_ch_txt.to_lower().contains("brood"),
				d_sz[0] + ": Chorus derelict modal stays free of credits and brood")

	# 4f. Non-Chorus control: Sunward Crusade still sees SHIPYARD & Leave shipyard
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()
	c.META["admirals"]["vex"] = true
	c.newRun("vex", "voidsworn")
	c.modal_d = null
	var n2 = c.RUN["map"]["cols"][0][0]
	n2["type"] = "shipyard"; n2.erase("stock")
	c.RUN["curNode"] = n2["id"]
	c.shipyardScreen(n2)
	ui.render()
	await settle()
	var vs_yard_txt := _all_text(ui.page_box)
	check(vs_yard_txt.contains("SHIPYARD") and vs_yard_txt.contains("LEAVE SHIPYARD"),
		"Non-Chorus faction keeps SHIPYARD and LEAVE SHIPYARD")

	UiScale.set_player(1.0)
	host.queue_free()
	await settle()
	print("narrative_modal_3649: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
