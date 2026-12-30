extends SceneTree
## Issue 4907: PT10 Campaign UI Quick-Polish Bundle (note_002, note_008, note_021, note_027, note_036, Save and Quit height).
## Verifies all four fixes across 1920x1080 and 2560x1440 at 1.0x and 1.3x UI scale with zero orphan Control leaks.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Bar := preload("res://ui/campaign/map_status_bar.gd")
const Briefing := preload("res://ui/campaign/sector_briefing.gd")
const ExplainChip := preload("res://ui/campaign/explain_chip.gd")
const Story := preload("res://story/story.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Scale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const HD := preload("res://ui/theme/help_diagrams.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.3]
const SCRATCH_PREFS := "user://pt10_campaign_ui_polish_check.json"
const REQUIRED_KEYS := ["turn_left", "turn_right", "confirm", "weapons", "end_ship", "next_ship", "brace", "firing_arcs", "command", "ability", "ram", "undo"]

class ErrorCapture extends Logger:
	var lines: Array[String] = []
	func _log_error(fn: String, _file: String, _line: int, code: String, rationale: String, _ed: bool, kind: int, _bt: Array) -> void:
		var msg := rationale if rationale != "" else code
		if kind != Logger.ERROR_TYPE_WARNING and not msg.begins_with("placeholder hull: "):
			lines.append("%s: %s" % [fn, msg])

var errors := ErrorCapture.new()
var C: Campaign
var ui: UI
var story: Story
var checks := 0
var fails := 0


func _init() -> void:
	OS.add_logger(errors)
	UI.prefs_path = SCRATCH_PREFS
	Guard.arm(self, "pt10_campaign_ui_polish_check", 180.0)
	_run.call_deferred()


func _cleanup_scratch() -> void:
	if FileAccess.file_exists(SCRATCH_PREFS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH_PREFS))


func _finalize() -> void:
	_cleanup_scratch()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 40:
			printerr("FAIL: " + what)


func _frames(n := 5) -> void:
	for _i in n:
		await process_frame


func _loose() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _resize(sz: Vector2i, sc: float) -> void:
	root.size = sz
	Scale.set_player(sc)
	ui._rescale()
	await _frames(3)


func _new_run(fac := "sunward", admiral := "vex", seed_v := 4907) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.modal_d = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["admirals"][admiral] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(seed_v)
	C.newRun(admiral, fac)
	C.modal_d = null


func _snapshot() -> String:
	return JSON.stringify([C.RUN, C.META]) + "|" + str(C.rng.rng_s)


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[0]
	Scale.set_player(1.0)
	C = Campaign.new()
	check(C.load_tables() == "", "campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	C.arcs_on = true
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	await _frames(3)

	_check_danger_floor()
	_check_help_copy()
	await _check_field_manual()
	await _check_layout_matrix()
	await _check_hunter_pursuit_and_conditions()
	await _check_orphans()

	Scale.set_player(1.0)
	ui.queue_free()
	story.queue_free()
	await _frames(4)
	StaticCaches.clear_all()
	check(errors.lines.is_empty(), "zero engine errors (%d: %s)" % [errors.lines.size(), "; ".join(errors.lines.slice(0, 3))])
	OS.remove_logger(errors)
	_cleanup_scratch()
	print("pt10_campaign_ui_polish_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


# A: note_021, note_027 - ordinary battles keep Easy, while Elite, Boss, and Hunter stops floor at Even (level 2).
func _check_danger_floor() -> void:
	_new_run("sunward", "vex", 4907)
	# Overpower player fleet so raw threat/power ratio is far below 0.8 on every Sector 1 stop.
	while C.RUN["fleet"].size() < 8:
		C.RUN["fleet"].append(C.newShip("ascendant"))
	for sh in C.RUN["fleet"]:
		sh["mk"] = 3
		sh["hp"] = C.derive(sh)["maxHp"]
	var intel := MapIntel.new(C)
	var before := _snapshot()
	var battle_n := {"id": "b1", "type": "battle", "col": 1}
	var elite_n := {"id": "e1", "type": "elite", "col": 2}
	var boss_n := {"id": "bs", "type": "boss", "col": 6}
	var event_n := {"id": "ev", "type": "event", "col": 4}

	var d_battle := intel._danger(battle_n, false)
	check(float(d_battle["ratio"]) < 0.8 and d_battle["band"] == "Easy" and int(d_battle["level"]) == 1,
		"ordinary battle with strong fleet keeps Easy (got %s)" % str(d_battle))
	var d_elite := intel._danger(elite_n, false)
	check(float(d_elite["ratio"]) < 0.8 and d_elite["band"] == "Even" and int(d_elite["level"]) == 2,
		"elite stop floors at Even/2 when ratio < 0.8 (got %s)" % str(d_elite))
	var d_boss := intel._danger(boss_n, false)
	check(float(d_boss["ratio"]) < 0.8 and d_boss["band"] == "Even" and int(d_boss["level"]) == 2,
		"boss flagship stop floors at Even/2 when ratio < 0.8 (got %s)" % str(d_boss))
	var d_hunter_battle := intel._danger(battle_n, true)
	check(float(d_hunter_battle["ratio"]) < 0.8 and d_hunter_battle["band"] == "Even" and int(d_hunter_battle["level"]) == 2,
		"Hunter battle meeting floors at Even/2 when ratio < 0.8 (got %s)" % str(d_hunter_battle))
	var d_hunter_event := intel._danger(event_n, true)
	check(float(d_hunter_event["ratio"]) < 0.8 and d_hunter_event["band"] == "Even" and int(d_hunter_event["level"]) == 2,
		"Hunter non-battle stop meeting floors at Even/2 when ratio < 0.8 (got %s)" % str(d_hunter_event))
	check(_snapshot() == before, "danger estimation is strictly read-only")

	# Weakened fleet still reaches Hard/Deadly normally.
	C.RUN["fleet"] = [C.RUN["fleet"][0]]
	C.RUN["fleet"][0]["mk"] = 1
	C.RUN["fleet"][0]["hp"] = 1.0
	var d_hard_boss := intel._danger(boss_n, false)
	check(d_hard_boss["band"] in ["Hard", "Deadly"] and int(d_hard_boss["level"]) >= 3,
		"weakened fleet still sees Hard/Deadly on boss (got %s)" % str(d_hard_boss))


# C: note_036 - concise pure-ASCII Help entries with Armory/Doctrine/Triumphs, 6A Hunter pursuit, and intact key placeholders.
func _check_help_copy() -> void:
	var joined := ""
	var max_len := 0
	var non_ascii := []
	var bad_words := []
	for entry in UI.HELP:
		var text := str(entry[1])
		joined += text + "\n"
		max_len = maxi(max_len, text.length())
		for i in text.length():
			var code := text.unicode_at(i)
			if code > 127:
				non_ascii.append("%s (U+%04X)" % [text.substr(maxi(0, i - 8), 16), code])
		if text.to_lower().contains("squadron"):
			bad_words.append(text.left(48))
	check(non_ascii.is_empty(), "HELP is pure ASCII with zero em/en dashes or degree signs (%s)" % str(non_ascii))
	check(max_len <= 340, "HELP entries stay concise and scannable (max %d chars <= 340)" % max_len)
	check(bad_words.is_empty(), "HELP uses canonical Wing term, never squadron (%s)" % str(bad_words))
	var bindings: Dictionary = ui._help_bindings()
	var topics: Dictionary = ui._help_topics(bindings)
	for key in REQUIRED_KEYS:
		check(joined.contains("{" + key + "}"), "HELP retains key placeholder {%s}" % key)
	for topic_name in topics:
		for line in topics[topic_name]:
			check(not str(line).contains("{") and not str(line).contains("}"), "HELP topic %s formats all placeholders cleanly" % topic_name)
	var run_text := " ".join(PackedStringArray(topics["The run"]))
	for pillar in ["Armory", "Doctrine", "Triumphs"]:
		check(run_text.contains(pillar), "HELP Progression names %s" % pillar)
	var turn_text := " ".join(PackedStringArray(topics["Your turn"]))
	check(turn_text.contains("Each ready gun can fire once per round."),
		"HELP Your turn states per-weapon firing rule")
	var hunter_text := " ".join(PackedStringArray(topics["Losing and the Hunter"])).to_lower()
	check(hunter_text.contains("pursues") and hunter_text.contains("until destroyed") and hunter_text.contains("eclipse") and hunter_text.contains("rebuilds once"),
		"HELP Hunter topic explains 6A persistent pursuit and Eclipse single rebuild")


func _tap_key(code: Key, ctrl := false) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new(); e.keycode = code; e.physical_keycode = code; e.ctrl_pressed = ctrl; e.pressed = down; root.push_input(e)
	await _frames(2)

func _check_field_manual() -> void:
	await _resize(SIZES[0], 1.3); _new_run("sunward", "vex", 4907); C.titleScreen(); ui.render(); await _frames(3)
	var snap := _snapshot(); C.helpScreen(); ui.render(); await _frames(4)
	var topics: Dictionary = ui._help_topics(ui._help_bindings()); var tabs: Array = ui.page_box.find_children("Help_*", "Button", true, false)
	var man: Control = ui.page_box.find_child("FieldManualUpper", true, false) as Control; var sc: ScrollContainer = ui._page_scroll
	var caps: Array = ui.page_box.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and l.has_meta("help_caption")).map(func(l: Node) -> String: return (l as Label).text)
	check(ui._help_topic == HD.TOPIC and topics.size() == 13 and tabs.size() == 13 and str(topics.keys()[0]) == HD.TOPIC and str(topics.keys()[-1]) == "Rules reference", "fresh Help opens on Field manual with 13 topics")
	check(caps == [HD.CAPTION_A1, HD.CAPTION_A2, HD.CAPTION_B1, HD.CAPTION_B2] and man != null and sc != null and man.get_global_rect().position.x >= sc.get_global_rect().position.x - 2.0 and man.get_global_rect().end.x <= sc.get_global_rect().end.x + 2.0 and not man.find_children("*", "Control", true, false).any(func(n: Node) -> bool: return (n as Control).focus_mode != Control.FOCUS_NONE or (n as Control).mouse_filter != Control.MOUSE_FILTER_IGNORE) and man.accessibility_description.contains("Flank weapons") and man.accessibility_description.contains("120 degree front cone") and man.accessibility_description.contains("Stern hits"), "Field manual renders 4 captions, quiet art in well, and accessibility copy")
	check(str(UI.HELP[7][1]).contains("Stationary ships") and not str(UI.HELP[7][1]).contains("Flank weapons") and str(UI.HELP[8][1]).length() == 169 and str(UI.HELP[8][1]).contains("amber for torpedoes and rockets") and not str(UI.HELP[8][1]).contains("120 degree") and str(UI.HELP[13][1]).contains("Null weapons") and not str(UI.HELP[13][1]).contains("Stern hits"), "trimmed HELP cuts only the 3 duplicate sentences")
	var mod_v := 0; var pd_v := 0; var end_v := 0; var pu_v := 0
	await _tap_key(KEY_PAGEDOWN, true); mod_v = sc.scroll_vertical
	await _tap_key(KEY_PAGEDOWN); pd_v = sc.scroll_vertical
	await _tap_key(KEY_END); end_v = sc.scroll_vertical
	var b2: Array = ui.page_box.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and str(l.get_meta("help_caption", "")) == "B2")
	var b2_ok: bool = b2.size() == 1 and sc.get_global_rect().grow(2.0).encloses((b2[0] as Control).get_global_rect())
	await _tap_key(KEY_PAGEUP); pu_v = sc.scroll_vertical
	await _tap_key(KEY_HOME)
	check(mod_v == 0 and pd_v > 0 and end_v >= pd_v and pu_v < end_v and sc.scroll_vertical == 0 and b2_ok, "PageDown/End/PageUp/Home scroll manual cleanly and reach B2")
	var last_tab: Button = ui.page_box.find_child("Help_Rules_reference", true, false) as Button; var rail: Control = ui.page_box.find_child("HelpTopics", true, false) as Control
	if last_tab != null:
		last_tab.grab_focus(); await _frames(2)
	var tab_ok: bool = last_tab != null and rail != null and rail.get_global_rect().grow(2.0).encloses(last_tab.get_global_rect())
	var scale_ok := false; var kept_keys := false; var deep_keys := false; var fb: Dictionary = {}
	await _resize(SIZES[1], 1.0); ui.render(); await _frames(3); scale_ok = ui._help_topic == HD.TOPIC and ui.page_box.find_child("FieldManualUpper", true, false) != null
	await _resize(Vector2i(800, 1080), 1.0); ui.render(); await _frames(3)
	check(tab_ok and scale_ok and ui._help_topic == HD.TOPIC and ui.page_box.find_child("HelpTopics", true, false) == null and ui._page_scroll != null and ui._page_scroll.get_h_scroll_bar().max_value <= ui._page_scroll.size.x + 2.0, "last tab, scale change, and compact <880 flow keep manual overflow-free")
	await _resize(SIZES[0], 1.0); ui._select_help("Keys"); ui.render(); await _frames(3); await _resize(SIZES[1], 1.3); ui.render(); await _frames(3); kept_keys = ui._help_topic == "Keys"
	C.titleScreen(); ui.render(); await _frames(2); ui._help_topic = "Keys"; C.helpScreen(); ui.render(); await _frames(3); deep_keys = ui._help_topic == "Keys"
	C.titleScreen(); ui.render(); await _frames(2); C.helpScreen(); ui.render(); await _frames(3)
	check(kept_keys and deep_keys and ui._help_topic == HD.TOPIC and ui._page_scroll != null and ui._page_scroll.scroll_vertical == 0 and _snapshot() == snap, "resize retention, Keys deep link, and reopened fresh Help stay read-only")
	UI.help_manual_disabled = true; ui._help_topic = HD.TOPIC; C.helpScreen(); ui.render(); await _frames(3); fb = ui._help_topics(ui._help_bindings())
	check(ui._help_topic == "The run" and not fb.has(HD.TOPIC) and fb.size() == 12 and str(fb["Your turn"]).contains("Flank weapons deal 10%") and str(fb["Firing arcs"]).contains("120 degree front cone") and str(fb["Shields and flanking"]).contains("Stern hits halve armor"), "fallback omits manual, restores 3 sentences, resolves stale topic")
	UI.help_manual_disabled = false; await _resize(SIZES[0], 1.0)


# B + C + D layout checks at 1920x1080 and 2560x1440 at 1.0x and 1.3x UI scale.
func _check_layout_matrix() -> void:
	for sz: Vector2i in SIZES:
		for sc: float in SCALES:
			var tag := "%dx%d@%.1fx" % [sz.x, sz.y, sc]
			await _resize(sz, sc)
			_new_run("sunward", "vex", 4907)
			C.RUN["map"]["cond"] = "scarce"
			C.RUN["stats"]["battles"] = 1
			C.RUN["hunterStrike"] = true
			C.RUN["hunterClock"] = 2.0
			C.ensureHunter().met = 0
			C.mapScreen()
			C.modal_d = null
			ui.render()
			await _frames(5)

			var links: Control = ui.page_box.find_child("MapLinks", true, false)
			var map_key := links.find_child("MapKey", true, false) as Button
			var save_quit := links.find_child("SaveandQuit", true, false) as Button
			var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
			var win := Rect2(Vector2.ZERO, Vector2(sz))
			check(save_quit != null and map_key != null, tag + ": MapKey and SaveandQuit present")
			if save_quit != null and map_key != null:
				check(save_quit.size_flags_vertical == Control.SIZE_SHRINK_BEGIN and map_key.size_flags_vertical == Control.SIZE_SHRINK_BEGIN,
					tag + ": chrome buttons use SIZE_SHRINK_BEGIN vertically")
				var min_h: float = save_quit.get_combined_minimum_size().y
				check(save_quit.size.y <= min_h + 1.0,
					"%s: Save and Quit never stretches taller than command button height (%.1f <= %.1f, MapKey=%.1f)" % [tag, save_quit.size.y, min_h, map_key.size.y])
				check(absf(save_quit.global_position.y - map_key.global_position.y) <= 1.0,
					tag + ": Save and Quit top-aligns cleanly with Map Key")
				check(win.grow(1.0).encloses(links.get_global_rect()) and not bar.get_global_rect().intersects(links.get_global_rect()),
					tag + ": MapLinks stays inside window and clear of MapStatusBar")

			# SectorCondition pill hierarchy in MapStatusBar
			var cond_chip: PanelContainer = bar.find_child("SectorCondition", true, false)
			check(cond_chip != null and cond_chip.get_theme_stylebox("panel") is StyleBoxTexture,
				tag + ": SectorCondition wears framed t3_pill stylebox")
			var pursuit_lbl: Label = bar.find_child("HunterPursuit", true, false)
			check(pursuit_lbl != null and pursuit_lbl.is_visible_in_tree() and pursuit_lbl.get_line_count() == 1
				and bar.get_global_rect().grow(1.0).encloses(pursuit_lbl.get_global_rect()),
				tag + ": HunterPursuit cue fits on one line inside MapStatusBar")

			# Sector Briefing hierarchy & fit
			C.show_modal("sector", {"fac": "eclipse", "cond": C.sectorCond(), "region": C.RUN["map"]["region"],
				"adapt": null, "adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["closeModal", "", 1]])
			await _frames(4)
			var dlg: Control = ui.modal_box.find_child("CampaignDialog", true, false)
			var cond_rows := dlg.find_children("*", "", true, false).filter(func(n): return n.has_meta("sector_condition") and n.is_visible_in_tree())
			var jump_rows := dlg.find_children("*", "", true, false).filter(func(n): return n.has_meta("jump_gains") and n.is_visible_in_tree())
			check(cond_rows.size() == 1 and jump_rows.size() == 1, tag + ": briefing renders condition and jump rows")
			if cond_rows.size() == 1 and jump_rows.size() == 1:
				var cond_lbl := cond_rows[0].find_children("*", "Label", true, false)[0] as Label
				var jump_lbl := jump_rows[0].find_children("*", "Label", true, false)[0] as Label
				var cond_mark := cond_rows[0].get_node("RowMark") as Control
				check(cond_lbl.get_theme_color("font_color").is_equal_approx(T3.colour(&"text"))
					and jump_lbl.get_theme_color("font_color").is_equal_approx(T3.colour(&"text_dim")),
					tag + ": sector condition title lifts above secondary dim row labels")
				check(cond_mark.modulate.is_equal_approx(T3.colour(&"warn")),
					tag + ": sector condition mark uses amber warn tone")
			check(win.grow(1.0).encloses(dlg.get_global_rect()), tag + ": sector briefing fits window")
			C.modal_d = null

			# Help screen renders cleanly with zero clipping across primary topics
			for topic in ["The run", "Losing and the Hunter"]:
				ui._help_topic = topic
				C.helpScreen()
				ui.render()
				await _frames(4)
				for l: Label in ui.page_box.find_children("*", "Label", true, false):
					if not l.is_visible_in_tree(): continue
					check(l.get_visible_line_count() == l.get_line_count() and win.grow(1.0).encloses(l.get_global_rect()),
						"%s Help/%s: label fits without clipping (%s)" % [tag, topic, l.text.left(28)])


# D: note_008 persistent Hunter pursuit states aligned with campaign_view.gd 6A state (read-only).
func _check_hunter_pursuit_and_conditions() -> void:
	await _resize(SIZES[0], 1.0)
	var pursuit_cues: Array[String] = ["Pursues until destroyed", "Rebuilds once when destroyed", "Final hunt"]
	var cases := [
		["hullbreakers", 1, 0, false, false, true, "Pursues until destroyed"],
		["glasswrights", 2, 2, false, false, false, "Pursues until destroyed"],
		["glasswrights", 3, 3, false, false, false, ""],
		["eclipse", 1, 0, false, false, true, "Rebuilds once when destroyed"],
		["eclipse", 3, 2, true, false, true, "Final hunt"],
		["eclipse", 3, 3, true, false, false, ""],
		["hullbreakers", 1, 0, false, true, false, ""],
	]
	for row in cases:
		var fac: String = row[0]
		var sector: int = row[1]
		var met: int = row[2]
		var revived: bool = row[3]
		var dead: bool = row[4]
		var strike: bool = row[5]
		var want: String = row[6]
		var tag := "%s(s%d,met=%d,revived=%s,dead=%s)" % [fac, sector, met, revived, dead]
		_new_run("sunward", "vex", 4907)
		C.RUN["sector"] = sector
		C.RUN["hunterAssign"] = [fac, fac, fac]
		C.RUN["hunters"] = {fac: C.newHunter(fac)}
		C.RUN["hunter"] = C.RUN["hunters"][fac]
		C.RUN["hunter"]["revived"] = revived
		C.RUN["hunter"]["dead"] = dead
		C.RUN["hunter"]["met"] = met
		C.RUN["hunterStrike"] = strike
		C.RUN["hunterClock"] = 2.0
		C.RUN["stats"]["battles"] = 1
		C.RUN["map"]["cond"] = "scarce"
		C.mapScreen()
		C.modal_d = null
		var before := _snapshot()
		var bar_script: Script = Bar
		var brf_script: Script = Briefing
		var bar_hp := str(bar_script.call("hunter_pursuit", C)) if bar_script.get_script_method_list().any(func(m): return m["name"] == "hunter_pursuit") else "__MISSING__"
		var brf_hp := str(brf_script.call("hunter_pursuit", C)) if brf_script.get_script_method_list().any(func(m): return m["name"] == "hunter_pursuit") else "__MISSING__"
		check(bar_hp == want, tag + ": Bar.hunter_pursuit == '%s' (got '%s')" % [want, bar_hp])
		check(brf_hp == want, tag + ": Briefing.hunter_pursuit == '%s' (got '%s')" % [want, brf_hp])
		check(Briefing.route_hunter(C).get("pursuit", null) == want, tag + ": route_hunter.pursuit == '%s'" % want)
		ui.render()
		await _frames(4)
		var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
		var cue: Label = bar.find_child("HunterPursuit", true, false)
		if want != "" and strike:
			check(cue != null and cue.text == want, tag + ": MapStatusBar shows '%s' (got %s)" % [want, cue.text if cue != null else "null"])
			var clock: Control = bar.find_child("HunterClock", true, false)
			check(clock != null and clock.tooltip_text.replace("\n", " ").contains(want), tag + ": HunterClock tooltip carries pursuit cue")
			var strip: Control = ui.page_box.find_child("HunterStrip", true, false)
			check(strip != null and strip.tooltip_text.replace("\n", " ").contains(want), tag + ": HunterStrip tooltip carries pursuit cue")
		else:
			check(cue == null, tag + ": MapStatusBar shows no pursuit cue")
		# Dossier overlay carries the pursuit cue while the Hunter can return, and hides it after Sector 3 flight or death.
		ui._open_overlay("dossier")
		await _frames(3)
		var dossier: Control = ui._map_overlay_panel
		check(is_instance_valid(dossier), tag + ": Dossier overlay opens")
		var found_cues: Array[String] = []
		if is_instance_valid(dossier):
			for dl in dossier.find_children("*", "Label", true, false):
				var d_lbl: Label = dl as Label
				if d_lbl != null and d_lbl.is_visible_in_tree() and pursuit_cues.has(d_lbl.text):
					found_cues.append(d_lbl.text)
		if want != "":
			check(found_cues.size() == 1 and found_cues[0] == want,
				tag + ": Dossier shows pursuit cue '%s' (got %s)" % [want, str(found_cues)])
		else:
			check(found_cues.is_empty(), tag + ": Dossier hides pursuit cue when chase is over (got %s)" % str(found_cues))
		ui._close_overlay()
		await _frames(3)
		if want != "" and strike:
			# Briefing route_hunter hover carries the pursuit cue
			C.show_modal("sector", {"fac": "meridian", "cond": C.sectorCond(), "region": C.RUN["map"]["region"],
				"adapt": null, "adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["beat3" if sector == 3 else "closeModal", "", 1]])
			await _frames(4)
			var dlg: Control = ui.modal_box.find_child("CampaignDialog", true, false)
			var hrows := dlg.find_children("*", "", true, false).filter(func(n): return n.has_meta("route_hunter") and n.is_visible_in_tree())
			check(hrows.size() == 1, tag + ": sector briefing renders route_hunter row")
			if hrows.size() == 1:
				var hrow: Control = hrows[0]
				var chips: Array = hrow.find_children("*", "PanelContainer", true, false).filter(func(p): return p is ExplainChip)
				check(chips.size() == 1 and str(chips[0].accessibility_description).replace("\n", " ").contains(want),
					tag + ": sector briefing Hunter hover includes '%s'" % want)
			C.modal_d = null
		check(_snapshot() == before, tag + ": rendering pursuit cues is read-only")

	# Verify semantic colors on Scarcity marks in MapStatusBar.
	_new_run("sunward", "vex", 4907)
	C.RUN["map"]["cond"] = "scarce"
	C.mapScreen()
	ui.render()
	await _frames(4)
	var cond_chip: Control = ui.page_box.find_child("SectorCondition", true, false)
	var price_icon := cond_chip.find_child("shop_price", true, false) as TextureRect
	var repair_icon := cond_chip.find_child("repair", true, false) as TextureRect
	var coins_icon := cond_chip.find_child("coins", true, false) as TextureRect
	check(price_icon != null and price_icon.self_modulate.is_equal_approx(T3.colour(&"danger"))
		and repair_icon != null and repair_icon.self_modulate.is_equal_approx(T3.colour(&"danger"))
		and coins_icon != null and coins_icon.self_modulate.is_equal_approx(T3.colour(&"money")),
		"Scarcity condition pill uses danger tone for penalties and money tone for pay")


# Zero orphan Control leaks across repeated renders of map, briefing, dossier, and help.
func _check_orphans() -> void:
	await _resize(SIZES[0], 1.0)
	_new_run("sunward", "vex", 4907)
	C.RUN["map"]["cond"] = "scarce"
	C.RUN["stats"]["battles"] = 1
	C.RUN["hunterStrike"] = true
	C.ensureHunter().met = 0
	C.mapScreen()
	ui.render()
	await _frames(5)
	ui.render()
	await _frames(5)
	var base := _loose()
	for _i in 4:
		C.mapScreen()
		ui.render()
		await _frames(4)
		ui._open_overlay("dossier")
		await _frames(3)
		ui._close_overlay()
		await _frames(3)
		C.show_modal("sector", {"fac": "eclipse", "cond": C.sectorCond(), "region": C.RUN["map"]["region"],
			"adapt": null, "adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["closeModal", "", 1]])
		await _frames(4)
		C.modal_d = null
		C.helpScreen()
		ui.render()
		await _frames(4)
	C.mapScreen()
	ui.render()
	await _frames(5)
	check(_loose() == base, "repeated map/dossier/briefing/help renders leak zero orphan Controls (%d -> %d)" % [base, _loose()])
