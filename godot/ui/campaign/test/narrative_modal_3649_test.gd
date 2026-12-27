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
	for pill in _find_meta(node, "outcome_words"):   # an event pill draws its effect, and these are the words it stands for (issue 4780)
		if pill.is_visible_in_tree():
			parts.append(str(pill.get_meta("outcome_words", "")).to_upper())
	for tip in node.find_children("Explanation", "PanelContainer", true, false):   # and a label's own hover holds its supporting line
		if tip.get_parent().get_parent().has_node("Equation") and tip.get_parent().is_visible_in_tree():
			parts.append(str(tip.get_parent().accessibility_description))
	return "\n".join(parts)


# The facts in the briefing's framed pills, each as it reads (issue 4595).
func _pills(node: Node) -> Array:
	return _find_meta(node, "t3_e3_pill").filter(func(p): return p.is_visible_in_tree()).map(func(p): return " ".join(_visible_labels(p).map(func(l): return l.text)))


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
		c.newRun("vex", "sunward")
		c.RUN["map"]["cond"] = "scarce"
		c.introModal()
		await settle()

		var dlg := ui.modal_box.find_child("CampaignDialog", true, false) as Control
		_check_geometry(ui, "sector_intro_vs " + sz[0])
		var stories := _find_meta(dlg, "story_block")
		check(stories.size() == 1, sz[0] + ": Sector Intro has dedicated story_block")
		if not stories.is_empty():
			check(not stories[0].is_visible_in_tree(), sz[0] + ": the lore waits in the Enemy dossier (issue 4269)")
			var toggle := _find_meta(dlg, "dossier_footer_btn")[0] as Button
			toggle.pressed.emit()
			await settle()
			var s_txt := _all_text(stories[0])
			check(not s_txt.contains("%"), sz[0] + ": story block keeps raw % modifiers out of prose")
			check(s_txt.contains("holding the jump gate"), sz[0] + ": story block keeps jump gate guidance")
			toggle.pressed.emit()
			await settle()
		var strips := _find_meta(dlg, "conditions_strip")
		check(strips.size() == 1, sz[0] + ": Sector Intro has dedicated conditions_strip")
		if not strips.is_empty():
			var c_txt := _all_text(strips[0])
			check(_find_meta(strips[0], "tactical_chip").is_empty(), sz[0] + ": the intel rows carry no boxed chips (issue 4269)")
			var gate_fac_name := str(c.FACTIONS[c.RUN["map"]["fac"]]["n"])
			check(c_txt.contains("GATE FLEET") and c_txt.contains(gate_fac_name) and not c_txt.contains("holds the gate") and not c_txt.contains("hold the gate")
				and c_txt.contains("SCARCITY") and ["+20% shop prices", "-25% hull repaired", "+25% pay"].all(func(said): return _pills(strips[0]).has(said)),
				"%s: Scarcity says each modifier in a pill of its own (%s)" % [sz[0], _pills(strips[0])])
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
		for chip: PanelContainer in ev_chips:
			check(chip.get_theme_stylebox("panel") is StyleBoxTexture, "outcome chip uses authored recess")
			var head: Node = chip
			while not head.has_node("Equation"): head = head.get_parent()   # the row's label and its equation
			for label in head.get_parent().get_children():
				if label.get_meta("text_role", "") == "consequence":
					check(head.get_index() < label.get_index(), "outcome precedes supporting prose")
		var ev_txt := _all_text(dlg)
		check(ev_txt.contains("VAULT SALVAGE") and ev_txt.contains("DRAWS THE HUNTER") and ev_txt.contains("+100 CREDITS"),
			sz[0] + ": Ember Shard renders VAULT SALVAGE, DRAWS THE HUNTER, and +100 CREDITS chips")
		# Issue 4299 B8: the Hunter's clock is taught after the first battle, so no figure on it is shown before then.
		check(not ev_txt.contains("HUNTER CLOCK +1"), sz[0] + ": no Hunter clock figure before the first battle")
		var fought: float = c.RUN["stats"]["battles"]
		c.RUN["stats"]["battles"] = 1.0
		c.show_event(b1)
		await settle()
		check(_all_text(ui.modal_box).contains("HUNTER CLOCK +1"), sz[0] + ": after a battle the same choice gives the clock's figure")
		c.RUN["stats"]["battles"] = fought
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

	# 4a. Chorus Sector Intro shows +20% cradle prices and -25% hull regrown, and b_drone avoids drone-spawn
	check(str(c.HULLS.get("b_drone", {}).get("n", "")) == "Chorus bud-drone",
		"Chorus frigate b_drone uses Chorus bud-drone (got '%s')" % str(c.HULLS.get("b_drone", {}).get("n", "")))
	c.introModal()
	await settle()
	var ch_intro_txt := _all_text(ui.modal_box)
	check(["+20% cradle prices", "-25% hull regrown", "+25% pay"].all(func(said): return _pills(ui.modal_box).has(said)),
		"Chorus Sector Intro uses cradle and regrowth terms (%s)" % [_pills(ui.modal_box)])
	check(not ch_intro_txt.to_lower().contains("brood") and not ch_intro_txt.to_lower().contains("spawning dock"),
		"Chorus Sector Intro contains zero brood or spawning dock")

	# 4a2. Chorus Beat 2 uses Chorus bud-drone (zero drone-spawn) and shows SILENCES MEMORY chip
	c.RUN["flags"] = {"ch_ate": 1}
	c.show_event(story.arc_beat(2))
	await settle()
	var ch_b2_txt := _all_text(ui.modal_box)
	check(ch_b2_txt.contains("Chorus bud-drone") and not ch_b2_txt.to_lower().contains("drone-spawn"),
		"Chorus Beat 2 names Chorus bud-drone with zero drone-spawn")
	check(ch_b2_txt.contains("SILENCES MEMORY") and ch_b2_txt.contains("EACH BIO-SHIP LOSES UP TO 10% CARAPACE"),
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
	check(cradle_txt.contains("GROWTH CRADLE") and cradle_txt.contains("Leave Growth Cradle"),
		"Chorus shipyard screen shows GROWTH CRADLE and Leave Growth Cradle")
	# Growth Bay holds the grafts and Bio-ship Broker holds the ships.
	check(cradle_txt.contains("GROWTH BAY") and cradle_txt.contains("BIO-SHIP BROKER") and not cradle_txt.contains("GRAFT MARKET") and cradle_txt.to_lower().contains("regrow") and cradle_txt.contains("Fit Graft"),
		"Chorus Growth Cradle tabs and orders use bio-ship, graft and regrowth terminology")
	var cradle_yard: Node = null
	for ch in ui.page_box.get_children():
		if ch.has_method("_set_tab"): cradle_yard = ch
	var broker_txt := ""
	var graft_txt := ""
	if cradle_yard != null:
		cradle_yard._set_tab("broker")
		await settle()
		broker_txt = _all_text(ui.page_box)
		cradle_yard._set_tab("drydock")
		await settle()
		var offers: Control = cradle_yard._offers
		check(offers.is_visible_in_tree() and not offers.hexes.is_empty(), "Growth Bay has graft offers")
		offers.hexes[0].pressed.emit()
		await settle()
		graft_txt = _all_text(offers)
		check(graft_txt.contains("GRAFTS") and graft_txt.contains("Store graft"), "Growth Bay offers graft storage")
	check(broker_txt.contains("BIO-SHIPS TO GROW") and broker_txt.contains("Grow "),
		"Chorus Bio-ship Broker lists BIO-SHIPS TO GROW with Grow orders")
	for pair in [[cradle_txt, "Growth Bay"], [broker_txt, "Bio-ship Broker"], [graft_txt, "Graft offers"]]:
		var low := str(pair[0]).to_lower()
		check(not low.contains("shipyard") and not low.contains("spawning dock") and not low.contains("brood") and not low.contains("refit"),
			"Chorus %s tab contains zero shipyard, refit, spawning dock, or brood" % pair[1])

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
			c.newRun("vex", "sunward")
			c.show_event(c._event_for_faction(derelict_ev))
			await settle()
			_check_geometry(ui, "derelict_vs " + d_sz[0])
			var d_vs_txt := _all_text(ui.modal_box)
			check(d_vs_txt.contains("60%: REFIT +40 CREDITS") and d_vs_txt.contains("40%: +20 CREDITS") and d_vs_txt.contains("40%: 1 SHIP LOSES UP TO 25% HULL"),
				d_sz[0] + ": non-Chorus derelict chips show +40, +20 credits payout, and 1 ship -25% hull warning")

			c.META = c.defaultMeta()
			c.META["admirals"]["matriarch"] = true
			c.rng.rnd_seed(3649)
			c.newRun("matriarch", "chorus")
			c.show_event(c._event_for_faction(derelict_ev))
			await settle()
			_check_geometry(ui, "derelict_chorus " + d_sz[0])
			var d_ch_txt := _all_text(ui.modal_box)
			check(d_ch_txt.contains("60%: REFIT +40 BIOMASS") and d_ch_txt.contains("40%: +20 BIOMASS") and d_ch_txt.contains("40%: 1 BIO-SHIP LOSES UP TO 25% CARAPACE"),
				d_sz[0] + ": Chorus derelict chips show +40, +20 biomass payout, and 1 bio-ship -25% carapace warning")
			check(not d_ch_txt.to_lower().contains("credits") and not d_ch_txt.to_lower().contains("brood"),
				d_sz[0] + ": Chorus derelict modal stays free of credits and brood")

	# 4f. Non-Chorus control: Sunward Crusade still sees SHIPYARD & Leave shipyard
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()
	c.META["admirals"]["vex"] = true
	c.newRun("vex", "sunward")
	c.modal_d = null
	var n2 = c.RUN["map"]["cols"][0][0]
	n2["type"] = "shipyard"; n2.erase("stock")
	c.RUN["curNode"] = n2["id"]
	c.shipyardScreen(n2)
	ui.render()
	await settle()
	var vs_yard_txt := _all_text(ui.page_box)
	check(vs_yard_txt.contains("SHIPYARD") and vs_yard_txt.contains("Leave Shipyard"),
		"Non-Chorus faction keeps SHIPYARD and Leave Shipyard")

	# 5. Incoming sector transit repair rate readout (issue 3649 Artoo follow-up: campaign.gd:1055-1057, 4524-4528)
	var find_sector2_seed := func(fac: String, adm: String, want_scarce: bool) -> int:
		for sd in range(1, 300):
			c.META = c.defaultMeta()
			c.META["admirals"][adm] = true
			c.rng.rnd_seed(sd)
			c.newRun(adm, fac)
			c.modal_d = null
			c._advance_sector()
			var cond = c.sectorCond()
			var is_scarce: bool = cond is Dictionary and str(cond.get("n", "")) == "Scarcity"
			if is_scarce == want_scarce:
				return sd
		return -1

	var seed_vs_normal: int = find_sector2_seed.call("sunward", "vex", false)
	var seed_vs_scarce: int = find_sector2_seed.call("sunward", "vex", true)
	var seed_ch_scarce: int = find_sector2_seed.call("chorus", "matriarch", true)
	check(seed_vs_normal > 0 and seed_vs_scarce > 0 and seed_ch_scarce > 0,
		"Found deterministic seeds for normal (%d), Scarcity (%d), and Chorus Scarcity (%d) Sector II transitions" % [seed_vs_normal, seed_vs_scarce, seed_ch_scarce])

	var transit_cases := [
		["vs_normal", "sunward", "vex", seed_vs_normal, [], "+40% hull", "+30% hull"],
		["vs_scarce", "sunward", "vex", seed_vs_scarce, [], "+30% hull", "+40% hull"],
		["vs_normal_heat", "sunward", "vex", seed_vs_normal, ["h_repair"], "+20% hull", "+40% hull"],
		["vs_scarce_heat", "sunward", "vex", seed_vs_scarce, ["h_repair"], "+15% hull", "+40% hull"],
		["ch_scarce", "chorus", "matriarch", seed_ch_scarce, [], "+30% carapace", "+40% carapace"],
		["ch_scarce_heat", "chorus", "matriarch", seed_ch_scarce, ["h_repair"], "+15% carapace", "+40% carapace"],
	]
	for tc in transit_cases:
		var t_tag: String = tc[0]
		var t_fac: String = tc[1]
		var t_adm: String = tc[2]
		var t_seed: int = tc[3]
		var t_heat: Array = tc[4]
		var want_chip: String = tc[5]
		var forbid_chip: String = tc[6]
		if t_seed <= 0:
			continue
		for t_sz in [["1080p", Vector2i(1920, 1080), 1.0], ["1024x768_larger", Vector2i(1024, 768), 1.3]]:
			root.size = t_sz[1]
			UiScale.set_player(t_sz[2])
			await settle()
			c.META = c.defaultMeta()
			c.META["admirals"][t_adm] = true
			c.rng.rnd_seed(t_seed)
			c.newRun(t_adm, t_fac)
			c.RUN["heat"] = t_heat.duplicate()
			c.modal_d = null
			for sh in c.RUN["fleet"]:
				sh["hp"] = 1.0
			c._advance_sector()
			await settle()
			var expected_rate: float = 0.4 * c.repairMult()
			var expected_pct: String = c.pct(expected_rate)
			check(want_chip.begins_with("+%s " % expected_pct),
				"%s %s: expected chip '%s' matches campaign.gd 0.4 * repairMult() (%s)" % [t_tag, t_sz[0], want_chip, expected_pct])
			for sh in c.RUN["fleet"]:
				var max_hp := float(c.derive(sh)["maxHp"])
				var want_hp := minf(max_hp, 1.0 + float(c.jsround(max_hp * expected_rate)))
				check(is_equal_approx(float(sh["hp"]), want_hp),
					"%s %s: real _advance_sector HP %.1f matches %.1f" % [t_tag, t_sz[0], float(sh["hp"]), want_hp])
			var sec_dlg := ui.modal_box.find_child("CampaignDialog", true, false) as Control
			_check_geometry(ui, "transit_" + t_tag + "_" + t_sz[0])
			var sec_strips := _find_meta(sec_dlg, "conditions_strip")
			check(sec_strips.size() == 1, t_tag + " " + t_sz[0] + ": sector transition has conditions_strip")
			if not sec_strips.is_empty():
				var st_txt := _all_text(sec_strips[0])
				var st_pills := _pills(sec_strips[0])
				check(st_pills.has(want_chip) and not st_pills.has(forbid_chip),
					"%s %s: sector strip shows '%s' and not '%s' (got '%s')" % [t_tag, t_sz[0], want_chip, forbid_chip, " | ".join(st_pills)])
				if t_fac == "chorus":
					check(not st_txt.to_lower().contains("repaired") and not st_txt.to_lower().contains("credits"),
						t_tag + " " + t_sz[0] + ": Chorus sector transition strip avoids repairs and credits")

	# 5b. Read-only preview of an incoming Scarcity sector never mutates live run state
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()
	c.META = c.defaultMeta()
	c.META["admirals"]["vex"] = true
	c.rng.rnd_seed(3649)
	c.newRun("vex", "sunward")
	c.RUN["map"]["cond"] = null
	c.RUN["heat"] = []
	c.RUN["fleet"][0]["hp"] = 10.0
	var pre_cond = c.RUN["map"].get("cond")
	var pre_hp: float = float(c.RUN["fleet"][0]["hp"])
	var pre_cred: float = float(c.RUN["credits"])
	var pre_cap: float = float(c.RUN["cpCap"])
	var preview_strip := ui._sector_conditions_strip("meridian", c.FACTIONS["meridian"], c.SECTOR_CONDS["scarce"], false, false)
	host.add_child(preview_strip)
	await settle()
	check(_pills(preview_strip).has("+30% hull") and not _pills(preview_strip).has("+40% hull"),
		"Incoming Scarcity preview computes +30% without installing Scarcity on RUN.map")
	check(c.RUN["map"].get("cond") == pre_cond and is_equal_approx(float(c.RUN["fleet"][0]["hp"]), pre_hp)
		and is_equal_approx(float(c.RUN["credits"]), pre_cred) and is_equal_approx(float(c.RUN["cpCap"]), pre_cap),
		"Incoming Scarcity preview does not mutate live run state")
	preview_strip.queue_free()
	await settle()

	# 6. Conditional ship-grant and relic outcome chips (issue 3649 Artoo follow-up: campaign.gd:3825-3830, 3768-3774, 3756-3761)
	var find_event := func(ev_id: String) -> Dictionary:
		for ev_row in c.EVENTS:
			if ev_row is Dictionary and str(ev_row.get("id", "")) == ev_id:
				return ev_row
		return {}

	var tombhome_ev: Dictionary = find_event.call("tombhome")
	var haven_ev: Dictionary = find_event.call("haven")
	var merc_ev: Dictionary = find_event.call("merc")
	var wright_ev: Dictionary = find_event.call("wright")
	check(not tombhome_ev.is_empty() and not haven_ev.is_empty() and not merc_ev.is_empty() and not wright_ev.is_empty(),
		"campaign_tables.json includes tombhome, haven, merc, and wright events")

	# 6a. Eclipse reserve berth (tombhome) below cap vs at cap across 1080p and 1024x768 Larger
	if not tombhome_ev.is_empty():
		for e_sz in [["1080p", Vector2i(1920, 1080), 1.0], ["1024x768_larger", Vector2i(1024, 768), 1.3]]:
			root.size = e_sz[1]
			UiScale.set_player(e_sz[2])
			await settle()

			# Below cap: fleet can fit d_scythe (1 CP) -> shows +1 SHIP, executing adds ship with +0 credits
			c.META = c.defaultMeta()
			c.META["admirals"]["nekhet"] = true
			c.rng.rnd_seed(3649)
			c.newRun("nekhet", "eclipse")
			c.RUN["cpCap"] = c.fleetCP() + 1.0
			var pre_n_below: int = c.RUN["fleet"].size()
			var pre_c_below: float = float(c.RUN["credits"])
			c.show_event(c._event_for_faction(tombhome_ev))
			await settle()
			_check_geometry(ui, "tombhome_below_" + e_sz[0])
			var tb_below_txt := _all_text(ui.modal_box)
			check(tb_below_txt.contains("+1 SHIP") and not tb_below_txt.contains("+40 CREDITS") and not tb_below_txt.contains("NO COMMAND POINTS"),
				e_sz[0] + ": Eclipse tombhome below cap shows +1 SHIP and not +40 CREDITS")
			check(c.RUN["fleet"].size() == pre_n_below and is_equal_approx(float(c.RUN["credits"]), pre_c_below),
				e_sz[0] + ": Eclipse tombhome below cap preview leaves live state untouched")
			c.act("eventChoice", "0")
			check(c.RUN["fleet"].size() == pre_n_below + 1 and is_equal_approx(float(c.RUN["credits"]), pre_c_below),
				e_sz[0] + ": Eclipse tombhome below cap execution adds 1 ship and 0 credits")

			# At cap: fleet cannot fit d_scythe (1 CP) -> shows NO COMMAND POINTS + +40 CREDITS (NOT +1 SHIP), executing pays +40 credits
			c.META = c.defaultMeta()
			c.META["admirals"]["nekhet"] = true
			c.rng.rnd_seed(3649)
			c.newRun("nekhet", "eclipse")
			c.RUN["cpCap"] = c.fleetCP()
			var pre_n_cap: int = c.RUN["fleet"].size()
			var pre_c_cap: float = float(c.RUN["credits"])
			c.show_event(c._event_for_faction(tombhome_ev))
			await settle()
			_check_geometry(ui, "tombhome_atcap_" + e_sz[0])
			var tb_cap_txt := _all_text(ui.modal_box)
			check(tb_cap_txt.contains("+40 CREDITS") and tb_cap_txt.contains("NO COMMAND POINTS") and not tb_cap_txt.contains("+1 SHIP"),
				e_sz[0] + ": Eclipse tombhome at cap shows NO COMMAND POINTS and +40 CREDITS, not +1 SHIP")
			check(c.RUN["fleet"].size() == pre_n_cap and is_equal_approx(float(c.RUN["credits"]), pre_c_cap),
				e_sz[0] + ": Eclipse tombhome at cap preview leaves live state untouched")
			c.act("eventChoice", "0")
			check(c.RUN["fleet"].size() == pre_n_cap and is_equal_approx(float(c.RUN["credits"]), pre_c_cap + 40.0),
				e_sz[0] + ": Eclipse tombhome at cap execution adds 0 ships and +40 credits")

	# 6b. Eclipse Story Beat 3 lawful perimeter guard mote (shipRaw: d_scythe) below cap vs at cap
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await settle()
	for at_cap in [false, true]:
		c.META = c.defaultMeta()
		c.META["admirals"]["nekhet"] = true
		c.rng.rnd_seed(3649)
		c.newRun("nekhet", "eclipse")
		c.RUN["sector"] = 3.0
		c.RUN["flags"] = {"dd_lawful": 1}
		c.RUN["cpCap"] = c.fleetCP() + (0.0 if at_cap else 1.0)
		var b3_pre_n: int = c.RUN["fleet"].size()
		var b3_pre_c: float = float(c.RUN["credits"])
		check(c.showBeat3(), "Eclipse Beat 3 opens (at_cap=%s)" % str(at_cap))
		await settle()
		_check_geometry(ui, "eclipse_beat3_" + ("atcap" if at_cap else "below"))
		var b3_txt := _all_text(ui.modal_box)
		if at_cap:
			check(b3_txt.contains("+40 CREDITS") and b3_txt.contains("NO COMMAND POINTS") and not b3_txt.contains("+1 SHIP"),
				"Eclipse Beat 3 reserve guard at cap shows NO COMMAND POINTS and +40 CREDITS, not +1 SHIP")
		else:
			check(b3_txt.contains("+1 SHIP") and not b3_txt.contains("+40 CREDITS") and not b3_txt.contains("NO COMMAND POINTS"),
				"Eclipse Beat 3 reserve guard below cap shows +1 SHIP and not +40 CREDITS")
		var guard_idx := -1
		for oi in range(c.cur_event["o"].size()):
			if str(c.cur_event["o"][oi].get("k", "")) == "dd_guard":
				guard_idx = oi
				break
		check(guard_idx >= 0, "Eclipse Beat 3 includes dd_guard option")
		if guard_idx >= 0:
			c.act("eventChoice", str(guard_idx))
			if at_cap:
				check(c.RUN["fleet"].size() == b3_pre_n and is_equal_approx(float(c.RUN["credits"]), b3_pre_c + 40.0),
					"Eclipse Beat 3 reserve guard at cap executes +40 credits and 0 ships")
			else:
				check(c.RUN["fleet"].size() == b3_pre_n + 1 and is_equal_approx(float(c.RUN["credits"]), b3_pre_c),
					"Eclipse Beat 3 reserve guard below cap executes +1 ship and 0 credits")

	# 6c. Audit regressions: Chorus shipRaw biomass fallback, 2-CP ship with cost refund (merc), ship without cost (Eclipse Beat 2), exhausted relic pool, Chorus upgradeOne
	if not haven_ev.is_empty():
		c.META = c.defaultMeta()
		c.META["admirals"]["matriarch"] = true
		c.rng.rnd_seed(3649)
		c.newRun("matriarch", "chorus")
		c.RUN["cpCap"] = c.fleetCP()
		c.show_event(c._event_for_faction(haven_ev))
		await settle()
		var haven_txt := _all_text(ui.modal_box)
		check(not haven_txt.contains("Pull a stray hunter") and not haven_txt.contains("+40 BIOMASS") and not haven_txt.contains("+1 VETERAN BIO-SHIP"),
			"Chorus hides the Hullbreaker-only hire and its reward chips")
		var raw_chips := str(ui._event_outcome_chips({"r": {"shipRaw": "c_raider", "vet": 1}}))
		check("No command points" in raw_chips and "+40 biomass" in raw_chips and "credits" not in raw_chips,
			"An available Chorus shipRaw offer at cap pays biomass")

	if not merc_ev.is_empty():
		c.META = c.defaultMeta()
		c.META["admirals"]["vex"] = true
		c.rng.rnd_seed(3649)
		c.newRun("vex", "sunward")
		c.RUN["credits"] = 200.0
		# 1 CP free cannot fit 2-CP harrow destroyer
		c.RUN["cpCap"] = c.fleetCP() + 1.0
		var m_pre_n: int = c.RUN["fleet"].size()
		var m_pre_c: float = float(c.RUN["credits"])
		c.show_event(c._event_for_faction(merc_ev))
		await settle()
		var merc_cap_txt := _all_text(ui.modal_box)
		check(merc_cap_txt.contains("NO COMMAND POINTS") and merc_cap_txt.contains("80 CREDITS RETURNED") and not merc_cap_txt.contains("-80 CREDITS") and not merc_cap_txt.contains("+1 VETERAN SHIP"),
			"Merc 2-CP ship with 1 CP free shows NO COMMAND POINTS and 80 CREDITS RETURNED, not -80 CREDITS or +1 VETERAN SHIP")
		c.act("eventChoice", "0")
		check(c.RUN["fleet"].size() == m_pre_n and is_equal_approx(float(c.RUN["credits"]), m_pre_c),
			"Merc at insufficient CP refunds 80 credits and adds 0 ships")

		c.RUN["cpCap"] = c.fleetCP() + 2.0
		c.show_event(c._event_for_faction(merc_ev))
		await settle()
		var merc_ok_txt := _all_text(ui.modal_box)
		check(merc_ok_txt.contains("-80 CREDITS") and merc_ok_txt.contains("+1 VETERAN SHIP") and not merc_ok_txt.contains("RETURNED"),
			"Merc 2-CP ship with 2 CP free shows -80 CREDITS and +1 VETERAN SHIP")

	# Eclipse Beat 2 (ship without cost, plus hunterClock +1)
	c.META = c.defaultMeta()
	c.META["admirals"]["nekhet"] = true
	c.rng.rnd_seed(3649)
	c.newRun("nekhet", "eclipse")
	c.RUN["flags"] = {"dd_patient": 1}
	c.RUN["stats"]["battles"] = 1.0   # the clock's figure waits for the first battle (issue 4299 B8)
	c.RUN["cpCap"] = c.fleetCP()
	c.show_event(story.arc_beat(2))
	await settle()
	var dd_b2_cap_txt := _all_text(ui.modal_box)
	check(dd_b2_cap_txt.contains("NO COMMAND POINTS") and dd_b2_cap_txt.contains("HUNTER CLOCK +1") and not dd_b2_cap_txt.contains("+1 SHIP") and not dd_b2_cap_txt.contains("+40 CREDITS"),
		"Eclipse Beat 2 ship choice at cap shows NO COMMAND POINTS and HUNTER CLOCK +1, not +1 SHIP or +40 CREDITS")
	c.RUN["cpCap"] = c.fleetCP() + 1.0
	c.show_event(story.arc_beat(2))
	await settle()
	var dd_b2_ok_txt := _all_text(ui.modal_box)
	check(dd_b2_ok_txt.contains("+1 SHIP") and dd_b2_ok_txt.contains("HUNTER CLOCK +1") and not dd_b2_ok_txt.contains("NO COMMAND POINTS"),
		"Eclipse Beat 2 ship choice below cap shows +1 SHIP and HUNTER CLOCK +1")

	# Relic fallback when all relics are owned (+80 credits / +80 biomass): preview + real execution parity
	var astropath_ev: Dictionary = find_event.call("astropath")
	check(not astropath_ev.is_empty(), "campaign_tables.json includes astropath event")
	if not astropath_ev.is_empty():
		for rel_case in [
			["sunward", "vex", "credits", "+80 CREDITS"],
			["chorus", "matriarch", "bio", "+80 BIOMASS"],
		]:
			var r_fac: String = rel_case[0]
			var r_adm: String = rel_case[1]
			var r_key: String = rel_case[2]
			var r_chip: String = rel_case[3]
			c.META = c.defaultMeta()
			c.META["admirals"][r_adm] = true
			c.rng.rnd_seed(3649)
			c.newRun(r_adm, r_fac)
			c.RUN["relics"] = []
			c.show_event(c._event_for_faction(astropath_ev))
			await settle()
			var rel_avail_txt := _all_text(ui.modal_box)
			check(rel_avail_txt.contains("VAULT SALVAGE") and not rel_avail_txt.contains(r_chip),
				r_fac + ": available relic pool previews VAULT SALVAGE and not " + r_chip)

			c.RUN["relics"] = c.RELICS.keys()
			var pre_rel_n: int = c.RUN["relics"].size()
			var pre_rel_cur: float = float(c.RUN.get(r_key, 0.0))
			c.show_event(c._event_for_faction(astropath_ev))
			await settle()
			var rel_empty_txt := _all_text(ui.modal_box)
			check(rel_empty_txt.contains(r_chip) and not rel_empty_txt.contains("VAULT SALVAGE"),
				r_fac + ": exhausted relic pool previews " + r_chip + " instead of VAULT SALVAGE")
			if r_fac == "chorus":
				check(not rel_empty_txt.to_lower().contains("credits"),
					"Chorus exhausted relic modal stays free of credits")
			check(c.RUN["relics"].size() == pre_rel_n and is_equal_approx(float(c.RUN.get(r_key, 0.0)), pre_rel_cur),
				r_fac + ": exhausted relic preview leaves live state untouched")
			c.act("eventChoice", "0")
			check(c.RUN["relics"].size() == pre_rel_n and is_equal_approx(float(c.RUN.get(r_key, 0.0)), pre_rel_cur + 80.0),
				r_fac + ": exhausted relic execution adds 0 relics and +80 " + r_key)

	# Directorate Beat 3 paid shipRaw (hg_support, cost 40): below cap vs at cap across 1080p and 1024x768 Larger
	for h_sz in [["1080p", Vector2i(1920, 1080), 1.0], ["1024x768_larger", Vector2i(1024, 768), 1.3]]:
		root.size = h_sz[1]
		UiScale.set_player(h_sz[2])
		await settle()
		for at_cap in [false, true]:
			c.META = c.defaultMeta()
			c.META["admirals"]["kassar"] = true
			c.rng.rnd_seed(3649)
			c.newRun("kassar", "meridian")
			c.RUN["sector"] = 3.0
			c.RUN["flags"] = {"hg_orders": 1}
			c.RUN["credits"] = 200.0
			c.RUN["cpCap"] = c.fleetCP() + (0.0 if at_cap else 1.0)
			var hg_pre_n: int = c.RUN["fleet"].size()
			var hg_pre_c: float = float(c.RUN["credits"])
			check(c.showBeat3(), h_sz[0] + ": Directorate Beat 3 opens (at_cap=%s)" % str(at_cap))
			await settle()
			_check_geometry(ui, "hegemony_beat3_" + ("atcap_" if at_cap else "below_") + h_sz[0])
			var hg_txt := _all_text(ui.modal_box)
			if at_cap:
				check(hg_txt.contains("-40 CREDITS") and hg_txt.contains("NO COMMAND POINTS") and hg_txt.contains("+40 CREDITS") and not hg_txt.contains("+1 VETERAN SHIP") and not hg_txt.contains("+1 SHIP"),
					h_sz[0] + ": Directorate Beat 3 hg_support at cap shows -40 CREDITS, NO COMMAND POINTS, and +40 CREDITS without ship grant")
			else:
				check(hg_txt.contains("-40 CREDITS") and hg_txt.contains("+1 VETERAN SHIP") and not hg_txt.contains("NO COMMAND POINTS") and not hg_txt.contains("+40 CREDITS"),
					h_sz[0] + ": Directorate Beat 3 hg_support below cap shows -40 CREDITS and +1 VETERAN SHIP")
			var hg_idx := -1
			for oi in range(c.cur_event["o"].size()):
				if str(c.cur_event["o"][oi].get("k", "")) == "hg_support":
					hg_idx = oi
					break
			check(hg_idx >= 0, h_sz[0] + ": Directorate Beat 3 includes hg_support option")
			if hg_idx >= 0:
				c.act("eventChoice", str(hg_idx))
				if at_cap:
					check(c.RUN["fleet"].size() == hg_pre_n and is_equal_approx(float(c.RUN["credits"]), hg_pre_c),
						h_sz[0] + ": Directorate Beat 3 hg_support at cap nets 0 credits and 0 ships")
				else:
					check(c.RUN["fleet"].size() == hg_pre_n + 1 and is_equal_approx(float(c.RUN["credits"]), hg_pre_c - 40.0),
						h_sz[0] + ": Directorate Beat 3 hg_support below cap deducts 40 credits and adds 1 ship")

	# upgradeOne (EV wright) when most-damaged ship is < Mk III vs already Mk III (non-Chorus and Chorus)
	if not wright_ev.is_empty():
		for u_sz in [["1080p", Vector2i(1920, 1080), 1.0], ["1024x768_larger", Vector2i(1024, 768), 1.3]]:
			root.size = u_sz[1]
			UiScale.set_player(u_sz[2])
			await settle()
			for u_case in [
				["sunward", "vex", "MK UPGRADE + REPAIR", "FULL REPAIR (MK III)"],
				["chorus", "matriarch", "MK UPGRADE + REGROWTH", "FULL REGROWTH (MK III)"],
			]:
				var u_fac: String = u_case[0]
				var u_adm: String = u_case[1]
				var mk_chip: String = u_case[2]
				var cap_chip: String = u_case[3]

				# Below Mk III on most-damaged ship (while another ship is Mk III at full HP)
				c.META = c.defaultMeta()
				c.META["admirals"][u_adm] = true
				c.rng.rnd_seed(3649)
				c.newRun(u_adm, u_fac)
				check(c.RUN["fleet"].size() >= 2, u_fac + ": starting fleet has >= 2 ships for upgradeOne test")
				if c.RUN["fleet"].size() >= 2:
					var sh_low: Dictionary = c.RUN["fleet"][0]
					var sh_hi: Dictionary = c.RUN["fleet"][1]
					sh_low["mk"] = 1.0
					sh_low["hp"] = 1.0
					sh_hi["mk"] = 3.0
					sh_hi["hp"] = float(c.derive(sh_hi)["maxHp"])
					c.show_event(c._event_for_faction(wright_ev))
					await settle()
					_check_geometry(ui, "wright_mk1_" + u_fac + "_" + u_sz[0])
					var wr_mk1_txt := _all_text(ui.modal_box)
					check(wr_mk1_txt.contains(mk_chip) and not wr_mk1_txt.contains(cap_chip),
						"%s %s: upgradeOne below Mk III previews %s and not %s" % [u_fac, u_sz[0], mk_chip, cap_chip])
					if u_fac == "chorus":
						check(not wr_mk1_txt.contains("MK UPGRADE + REPAIR"),
							u_sz[0] + ": Chorus upgradeOne avoids REPAIR wording")
					c.act("eventChoice", "0")
					check(is_equal_approx(float(sh_low["mk"]), 2.0) and is_equal_approx(float(sh_low["hp"]), float(c.derive(sh_low)["maxHp"])),
						"%s %s: upgradeOne below Mk III execution upgrades to Mk II and fully heals" % [u_fac, u_sz[0]])

				# Already Mk III on most-damaged ship (while healthier ship is still Mk I)
				c.META = c.defaultMeta()
				c.META["admirals"][u_adm] = true
				c.rng.rnd_seed(3649)
				c.newRun(u_adm, u_fac)
				if c.RUN["fleet"].size() >= 2:
					var sh_max: Dictionary = c.RUN["fleet"][0]
					var sh_other: Dictionary = c.RUN["fleet"][1]
					sh_max["mk"] = 3.0
					sh_max["hp"] = 1.0
					sh_other["mk"] = 1.0
					sh_other["hp"] = float(c.derive(sh_other)["maxHp"])
					c.show_event(c._event_for_faction(wright_ev))
					await settle()
					_check_geometry(ui, "wright_mk3_" + u_fac + "_" + u_sz[0])
					var wr_mk3_txt := _all_text(ui.modal_box)
					check(wr_mk3_txt.contains(cap_chip) and not wr_mk3_txt.contains(mk_chip),
						"%s %s: upgradeOne at Mk III previews %s and not %s" % [u_fac, u_sz[0], cap_chip, mk_chip])
					c.act("eventChoice", "0")
					check(is_equal_approx(float(sh_max["mk"]), 3.0) and is_equal_approx(float(sh_other["mk"]), 1.0)
						and is_equal_approx(float(sh_max["hp"]), float(c.derive(sh_max)["maxHp"])),
						"%s %s: upgradeOne at Mk III execution keeps Mk III/I unchanged and fully heals damaged ship" % [u_fac, u_sz[0]])

	# Exhausted free Hunter intel (Rival Defector): shows explicit No new intel chip and truthful exhausted prose.
	var defector_ev: Dictionary = {}
	for ev in c.EVENTS:
		if str(ev.get("id", "")) == "defector":
			defector_ev = ev
			break
	check(not defector_ev.is_empty(), "defector event exists in EVENTS")
	if not defector_ev.is_empty():
		root.size = Vector2i(1920, 1080)
		UiScale.set_player(1.0)
		await settle()
		c.META = c.defaultMeta()
		c.rng.rnd_seed(3649)
		c.newRun("vex", "sunward")
		while c.hunterReveal() != null:
			pass
		c.show_event(c._event_for_faction(defector_ev))
		await settle()
		_check_geometry(ui, "defector_intel_exhausted")
		var def_txt := _all_text(ui.modal_box)
		check(def_txt.contains("NO NEW INTEL") and def_txt.contains(c.INTEL_EXHAUSTED),
			"exhausted Rival Defector shows NO NEW INTEL chip and exhausted detail text")
		check(not def_txt.contains("HUNTER WEAKNESS"),
			"exhausted Rival Defector does not promise a Hunter weakness chip")
	# Mixed-effect exhausted Hunter intel (Chorus Sabotage): removes false intel promise while keeping carapace damage warning.
	var saboteur_ev: Dictionary = {}
	for ev in c.EVENTS:
		if str(ev.get("id", "")) == "saboteur":
			saboteur_ev = ev
			break
	check(not saboteur_ev.is_empty(), "saboteur event exists in EVENTS")
	if not saboteur_ev.is_empty():
		c.META = c.defaultMeta()
		c.META["admirals"]["matriarch"] = true
		c.rng.rnd_seed(3649)
		c.newRun("matriarch", "chorus")
		while c.hunterReveal() != null:
			pass
		c.show_event(c._event_for_faction(saboteur_ev))
		await settle()
		_check_geometry(ui, "saboteur_chorus_intel_exhausted")
		var sab_txt := _all_text(ui.modal_box)
		check(sab_txt.contains(c.INTEL_EXHAUSTED)
			and sab_txt.contains("Remaining effect: 1 bio-ship loses up to 10%.")
			and not sab_txt.contains("HUNTER WEAKNESS") and not sab_txt.contains("reveals a hunter flaw"),
			"exhausted Chorus Sabotage removes false intel promise and keeps exact remaining damage outcome")

	UiScale.set_player(1.0)
	host.queue_free()
	await settle()
	print("narrative_modal_3649: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
