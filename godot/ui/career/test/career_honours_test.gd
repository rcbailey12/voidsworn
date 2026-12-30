extends SceneTree
# CR4: open the real screen through Story, exercise every tab without writing a profile,
# and prove that a fourth served admiral joins a second hero row. Optional GPU captures:
# --shots DIR writes the full roster, the 12-admiral reference, fourth served and every tab.

const Story := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
var fails := 0
var shots := ""


class CampaignState:
	extends RefCounted
	var RUN := {"admiral": "vex", "fleet": [{"name": "Wrath of Vesper"}], "sector": 2}
	var META := {"renown": 53, "wins": 2}


static func profile(fourth := false) -> Dictionary:
	var p := Career.default_profile()
	# A legacy snapshot can have lifetime totals beyond the named records (CR4's evidence).
	p.totals = {"runs": 4, "wins": 2, "battles": 27, "kills": 135, "flag_kills": 9, "captures": 9, "lost": 3}
	for id in ["vex", "kassar", "grax"]:
		var vex: bool = id == "vex"
		var title: String = "marksman" if vex else ("gunline" if id == "kassar" else "brawler")
		p.admirals[id] = {"runs": 1, "wins": 0 if vex else 1, "best": 1 if vex else 3,
			"battles": 3 if vex else 9, "kills": 15 if vex else 45, "lost": 0 if vex else 1,
			"titles": {title: 1}, "last_title": title,
			"flagships": [{"vex": "Wrath of Vesper", "kassar": "Order Forty-One", "grax": "Rust Bucket"}[id]]}
	p.arc_rewards.meridian = {"title": "Holder of the Anchorage", "admirals": ["kassar"]}
	p.paint_on.meridian = true
	if fourth:
		p.admirals.aelith = {"runs": 1, "wins": 0, "best": 2, "battles": 6, "kills": 30, "lost": 1, "titles": {}, "flagships": ["Glasswing"]}
	return p


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--shots"):
		shots = args[args.find("--shots") + 1]
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func settle() -> void:
	for i in 5:
		await process_frame


func descendants(n: Node, kind: String) -> Array:
	var out: Array = []
	for c in n.get_children():
		if c.is_class(kind):
			out.append(c)
		out.append_array(descendants(c, kind))
	return out


func capture(name: String) -> void:
	if shots.is_empty():
		return
	await settle()
	await RenderingServer.frame_post_draw
	check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), shots.path_join(name + ".png"), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "captured " + name)


func geometry(scr: Control, tag: String) -> void:
	var overflow: Array = []
	var last_tab_end := -1.0
	for button: Button in scr.tab_row.get_children():
		var rect := button.get_global_rect()
		if rect.position.x < last_tab_end or rect.size.x < scr.px(50):
			overflow.append("tab overlap: " + button.name)
		last_tab_end = rect.end.x
		for word: Label in descendants(button, "Label"):
			if not rect.encloses(word.get_global_rect()):
				overflow.append("tab word outside button: " + word.text)
	for l: Label in descendants(scr, "Label"):
		if not l.is_visible_in_tree():
			continue
		if l.get_global_rect().end.x > scr.size.x + 1 or l.get_global_rect().position.x < -1:
			overflow.append(l.text)
		if not l.autowrap_mode and l.get_minimum_size().x > l.size.x + 1:
			overflow.append(l.text)
		if l.get_minimum_size().y > l.size.y + 1:
			overflow.append("height: " + l.text)
		if l.get_theme_font_size("font_size") < scr.px(17):
			overflow.append("small: " + l.text)
	check(overflow.is_empty(), tag + ": no horizontal clipping and text at least 17 px: " + str(overflow))
	check(scr.scroll.get_h_scroll_bar().max_value <= scr.scroll.size.x + 1, tag + ": no horizontal scroll")


func _tap_key(code: int, ctrl := false, alt := false, meta := false, echo := false) -> void:
	var down := InputEventKey.new()
	down.keycode = code as Key
	down.physical_keycode = code as Key
	down.pressed = true
	down.ctrl_pressed = ctrl
	down.alt_pressed = alt
	down.meta_pressed = meta
	down.echo = echo
	root.push_input(down)
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code as Key
	up.physical_keycode = code as Key
	up.pressed = false
	up.ctrl_pressed = ctrl
	up.alt_pressed = alt
	up.meta_pressed = meta
	root.push_input(up)
	await process_frame


func _keyboard_nav_test() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await settle()
	var s := Story.new()
	root.add_child(s)
	s.C = CampaignState.new()
	s.career.persist = true
	s.career.save_path = OS.get_environment("TEMP").path_join("career5090_kb_%d.json" % OS.get_process_id())
	s.career.P = profile()
	for i in 40:
		s.career.P.history.append({
			"t": 1700000000 + i * 3600,
			"fac": "sunward",
			"admiral": "vex",
			"admiral_name": "Admiral Roderic Vex",
			"title": "marksman",
			"title_name": "of the Long Line",
			"flagship": "Wrath of Vesper",
			"sector": 3,
			"battles": 9,
			"kills": 45,
			"lost": 1,
			"mins": 42,
			"victory": i % 2 == 0,
		})
	var before := var_to_bytes(s.career.P)
	var run_before := var_to_bytes(s.C.RUN)
	var meta_before := var_to_bytes(s.C.META)
	var scr = s.open_career()
	await settle()
	check(scr != null, "kb: Career opens cleanly")
	if scr == null:
		s.queue_free()
		await settle()
		return
	var sc: ScrollContainer = scr.scroll
	var close_btn := scr.find_child("Close", true, false) as Control
	var last_tab := scr.tab_row.get_node(NodePath(scr.TABS[scr.TABS.size() - 1][0])) as Control
	var rec_tab := scr.tab_row.get_node("records") as Control
	check(sc.focus_mode == Control.FOCUS_ALL and sc.follow_focus, "kb: Career scroll has FOCUS_ALL and follow_focus")
	# Starting from Close focused: Left moves to the last tab (not scroll), Right returns to Close, and Down reaches Full record.
	check(root.gui_get_focus_owner() == close_btn, "kb: opening focus starts on Close")
	await _tap_key(KEY_LEFT)
	await settle()
	check(root.gui_get_focus_owner() == last_tab and root.gui_get_focus_owner() != sc, "kb: Left from Close moves to last tab instead of scroll")
	await _tap_key(KEY_RIGHT)
	await settle()
	check(root.gui_get_focus_owner() == close_btn, "kb: Right from last tab returns focus to Close")
	var rec_discs: Array = descendants(scr.body, "Button")
	check(rec_discs.size() >= 1, "kb: Records tab has Full record disclosure buttons")
	if not rec_discs.is_empty():
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == rec_discs[0] and root.gui_get_focus_owner() != sc, "kb: Down from Close on Records focuses first Full record instead of scroll")
		await _tap_key(KEY_UP)
		await settle()
		check(root.gui_get_focus_owner() == rec_tab, "kb: Up from first Full record returns focus to Records tab")
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == rec_discs[0], "kb: Down from Records tab focuses first Full record instead of scroll")
		if rec_discs.size() >= 2:
			await _tap_key(KEY_RIGHT)
			await settle()
			check(root.gui_get_focus_owner() == rec_discs[1], "kb: Right moves across Records disclosure columns")
			await _tap_key(KEY_UP)
			await settle()
			check(root.gui_get_focus_owner() == rec_tab, "kb: Up from second column Full record returns focus to Records tab")
	# Numpad 1..5 switch every tab and keep focus on the active tab button.
	for i in scr.TABS.size():
		await _tap_key(KEY_KP_1 + i)
		await settle()
		check(scr.tab == scr.TABS[i][0], "kb: numpad tab %d selects %s" % [i + 1, str(scr.TABS[i][0])])
		check(root.gui_get_focus_owner() == scr.tab_row.get_node(NodePath(scr.TABS[i][0])), "kb: numpad tab %d keeps tab focus" % (i + 1))
	# Switch back to records, then verify Ctrl/Alt/Meta modified tab keys and key echo are ignored.
	await _tap_key(KEY_KP_1)
	await settle()
	await _tap_key(KEY_2, true)
	await _tap_key(KEY_KP_2, true)
	await _tap_key(KEY_2, false, true)
	await _tap_key(KEY_2, false, false, true)
	await _tap_key(KEY_KP_2, false, false, false, true)
	await settle()
	check(scr.tab == "records", "kb: Ctrl/Alt/Meta and echo tab presses do not switch tabs")
	# Press 3 (Titles): Down from tab and from Close focuses Faction titles, Enter toggles it open, Down steps to next row.
	await _tap_key(KEY_3)
	await settle()
	var titles_tab := scr.tab_row.get_node("titles") as Control
	var discs: Array = descendants(scr.body, "Button")
	check(scr.tab == "titles" and root.gui_get_focus_owner() == titles_tab and discs.size() >= 2, "kb: KEY_3 opens Titles with focusable disclosure buttons")
	if discs.size() >= 2:
		var disc0 := discs[0] as Button
		var fold0 := disc0.get_parent().get_child(disc0.get_index() + 1).get_child(0) as Control
		check(not fold0.visible, "kb: first Faction titles disclosure starts closed")
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == disc0 and root.gui_get_focus_owner() != sc, "kb: Down from Titles tab focuses first Faction titles instead of scroll")
		await _tap_key(KEY_ENTER)
		await settle()
		check(fold0.visible and disc0.button_pressed, "kb: Enter toggles focused Faction titles disclosure open")
		await _tap_key(KEY_UP)
		await settle()
		check(root.gui_get_focus_owner() == titles_tab, "kb: Up from first Faction titles returns to Titles tab")
		await _tap_key(KEY_UP)
		await settle()
		check(root.gui_get_focus_owner() == close_btn, "kb: Up from Titles tab focuses Close")
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == disc0, "kb: Down from Close on Titles focuses first Faction titles instead of scroll")
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == discs[1], "kb: Down moves focus between disclosure children instead of being stolen by scroll")
	# Switch to overflowing static Medals tab via numpad 2; focused tab keeps arrows (even partway down) without jumping scroll.
	await _tap_key(KEY_KP_2)
	await settle()
	var bar: VScrollBar = sc.get_v_scroll_bar()
	var max_y: int = maxi(0, int(ceilf(bar.max_value - bar.page)))
	var line_step: int = maxi(1, int(scr.px(72.0)))
	var page_step: int = maxi(line_step, int(roundf(sc.size.y * 0.8)))
	check(scr.tab == "medals" and max_y > line_step, "kb: Medals static tab overflows for scroll assertions (max_y=%d)" % max_y)
	var medals_tab := scr.tab_row.get_node("medals") as Control
	check(root.gui_get_focus_owner() == medals_tab and sc.scroll_vertical == 0, "kb: Medals tab button starts focused at top")
	await _tap_key(KEY_LEFT)
	await settle()
	check(root.gui_get_focus_owner() == scr.tab_row.get_node("records") and sc.scroll_vertical == 0, "kb: Left keeps native tab button navigation")
	# PageDown/Home still scroll once via _unhandled_input while a tab button holds focus; Up/Down partway down move focus without changing scroll.
	medals_tab.grab_focus()
	await settle()
	await _tap_key(KEY_PAGEDOWN)
	await settle()
	var tab_pgdn: int = sc.scroll_vertical
	check(absi(tab_pgdn - mini(max_y, page_step)) <= 1 and root.gui_get_focus_owner() == medals_tab,
		"kb: PageDown from focused tab scrolls once and keeps tab focus (got %d, want %d)" % [tab_pgdn, mini(max_y, page_step)])
	await _tap_key(KEY_UP)
	await settle()
	check(root.gui_get_focus_owner() == close_btn and sc.scroll_vertical == tab_pgdn,
		"kb: Up on focused tab partway down moves focus to Close without scrolling (got %d, want %d)" % [sc.scroll_vertical, tab_pgdn])
	medals_tab.grab_focus()
	await settle()
	await _tap_key(KEY_DOWN)
	await settle()
	check(root.gui_get_focus_owner() == sc and sc.scroll_vertical == tab_pgdn,
		"kb: Down on static tab focuses scroll without jumping scroll position (got %d, want %d)" % [sc.scroll_vertical, tab_pgdn])
	await _tap_key(KEY_HOME)
	await settle()
	check(sc.scroll_vertical == 0 and sc.has_focus(), "kb: Home resets scroll to top")
	# Focused scroll enables Down, Up, echo Down, End, PageUp, PageDown and Home cleanly once per press, ignoring modifiers.
	await _tap_key(KEY_PAGEDOWN, true)
	await _tap_key(KEY_END, false, true)
	await _tap_key(KEY_DOWN, false, false, true)
	await settle()
	check(sc.scroll_vertical == 0, "kb: modified scroll keys are ignored")
	await _tap_key(KEY_DOWN)
	await settle()
	var after_down: int = sc.scroll_vertical
	check(after_down == line_step and sc.has_focus(),
		"kb: focused scroll Down steps once without double-scroll (got %d, want %d)" % [after_down, line_step])
	await _tap_key(KEY_UP)
	await settle()
	check(sc.scroll_vertical == 0 and sc.has_focus(), "kb: focused scroll Up steps back once and keeps scroll focus")
	await _tap_key(KEY_DOWN, false, false, false, true)
	await settle()
	check(sc.scroll_vertical == line_step, "kb: held Down echo scrolls smoothly")
	await _tap_key(KEY_END)
	await settle()
	var after_end: int = sc.scroll_vertical
	check(after_end > line_step and absi(after_end - max_y) <= 1 and sc.has_focus(),
		"kb: focused scroll End reaches bottom (got %d, want %d)" % [after_end, max_y])
	await _tap_key(KEY_PAGEUP)
	await settle()
	var after_pgup: int = sc.scroll_vertical
	check(absi(after_pgup - maxi(0, after_end - page_step)) <= 1 and sc.has_focus(),
		"kb: focused scroll PageUp steps up once (got %d, want %d)" % [after_pgup, maxi(0, after_end - page_step)])
	await _tap_key(KEY_HOME)
	await settle()
	check(sc.scroll_vertical == 0 and sc.has_focus(), "kb: focused scroll Home returns to top")
	await _tap_key(KEY_PAGEDOWN)
	await settle()
	var after_pgdn: int = sc.scroll_vertical
	check(absi(after_pgdn - mini(max_y, page_step)) <= 1 and sc.has_focus(),
		"kb: focused scroll PageDown steps once (got %d, want %d)" % [after_pgdn, mini(max_y, page_step)])
	await _tap_key(KEY_HOME)
	await settle()
	await _tap_key(KEY_UP, false, false, false, true)
	await settle()
	check(sc.scroll_vertical == 0 and sc.has_focus(), "kb: held Up echo at top stays on scroll without overshooting")
	await _tap_key(KEY_UP)
	await settle()
	check(root.gui_get_focus_owner() == medals_tab and sc.scroll_vertical == 0, "kb: Up tap at top of scroll returns focus to active tab")
	# Switch to History via numpad 4: Down from tab reaches HistoryFilterAll, Right reaches HistoryFilterVictories.
	await _tap_key(KEY_KP_4)
	await settle()
	var hist_tab := scr.tab_row.get_node("history") as Control
	var f_all := scr.body.find_child("HistoryFilterAll", true, false) as Control
	var f_win := scr.body.find_child("HistoryFilterVictories", true, false) as Control
	check(scr.tab == "history" and root.gui_get_focus_owner() == hist_tab and f_all != null and f_win != null,
		"kb: numpad 4 opens History with filter buttons")
	if f_all != null and f_win != null:
		await _tap_key(KEY_DOWN)
		await settle()
		check(root.gui_get_focus_owner() == f_all, "kb: Down from History tab focuses All filter")
		await _tap_key(KEY_RIGHT)
		await settle()
		check(root.gui_get_focus_owner() == f_win, "kb: Right moves from All to Victories filter")
		await _tap_key(KEY_UP)
		await settle()
		check(root.gui_get_focus_owner() == hist_tab, "kb: Up from filter returns to History tab")
	# Fully load all 40 History rows and verify full multi-page single-step scroll coverage (PageDown distinct from End).
	sc.grab_focus()
	await settle()
	await _tap_key(KEY_END)
	await settle()
	await _tap_key(KEY_HOME)
	await settle()
	var bar_40: VScrollBar = sc.get_v_scroll_bar()
	var max_y_40: int = maxi(0, int(ceilf(bar_40.max_value - bar_40.page)))
	check(max_y_40 > page_step + line_step and sc.scroll_vertical == 0 and sc.has_focus(),
		"kb: fully loaded 40-row History overflows past one page + line (max_y=%d, need>%d)" % [max_y_40, page_step + line_step])
	await _tap_key(KEY_PAGEDOWN)
	await settle()
	var h_pgdn: int = sc.scroll_vertical
	check(absi(h_pgdn - page_step) <= 1 and h_pgdn < max_y_40 - line_step and sc.has_focus(),
		"kb: 40-row History PageDown steps one page with room below (got %d, want %d, max %d)" % [h_pgdn, page_step, max_y_40])
	await _tap_key(KEY_DOWN)
	await settle()
	var h_down: int = sc.scroll_vertical
	check(h_down - h_pgdn == line_step and sc.has_focus(),
		"kb: 40-row History Down steps once after PageDown without double-scroll (delta %d, want %d)" % [h_down - h_pgdn, line_step])
	await _tap_key(KEY_UP)
	await settle()
	check(sc.scroll_vertical == h_pgdn and sc.has_focus(), "kb: 40-row History Up steps back once")
	await _tap_key(KEY_DOWN, false, false, false, true)
	await settle()
	check(sc.scroll_vertical == h_pgdn + line_step, "kb: 40-row History held Down echo steps smoothly")
	await _tap_key(KEY_END)
	await settle()
	var h_end: int = sc.scroll_vertical
	check(h_end > h_down and absi(h_end - max_y_40) <= 1 and sc.has_focus(),
		"kb: 40-row History End reaches bottom (got %d, want %d)" % [h_end, max_y_40])
	await _tap_key(KEY_PAGEUP)
	await settle()
	var h_pgup: int = sc.scroll_vertical
	check(absi(h_pgup - maxi(0, h_end - page_step)) <= 1 and h_pgup > 0 and sc.has_focus(),
		"kb: 40-row History PageUp steps up one page from bottom (got %d, want %d)" % [h_pgup, maxi(0, h_end - page_step)])
	await _tap_key(KEY_HOME)
	await settle()
	check(sc.scroll_vertical == 0 and sc.has_focus(), "kb: 40-row History Home returns to top")
	hist_tab.grab_focus()
	await settle()
	await _tap_key(KEY_PAGEDOWN)
	await settle()
	check(absi(sc.scroll_vertical - page_step) <= 1 and root.gui_get_focus_owner() == hist_tab,
		"kb: 40-row History PageDown from focused tab scrolls one page and keeps tab focus")
	# Echo Escape does not close; plain Escape closes cleanly, with zero profile mutation or save writes.
	await _tap_key(KEY_ESCAPE, false, false, false, true)
	await settle()
	check(is_instance_valid(scr) and not scr.is_queued_for_deletion(), "kb: echo Escape does not close Career")
	check(var_to_bytes(s.career.P) == before and var_to_bytes(s.C.RUN) == run_before and var_to_bytes(s.C.META) == meta_before,
		"kb: keyboard navigation leaves profile, run and meta unchanged")
	check(not FileAccess.file_exists(s.career.save_path), "kb: keyboard navigation never writes a save")
	await _tap_key(KEY_ESCAPE)
	await settle()
	check(not is_instance_valid(scr), "kb: plain Escape closes Career")
	s.queue_free()
	await settle()


static func _hist_row(t: int, fac: String, won: bool, build: Variant = null, flagship := "Wrath of Vesper", abandoned := false) -> Dictionary:
	var r := {
		"t": t, "fac": fac, "admiral": "vex", "admiral_name": "Admiral Roderic Vex",
		"title": "marksman", "title_name": "of the Long Line", "flagship": flagship,
		"sector": 3 if won else 2, "battles": 9, "kills": 45, "lost": 1, "mins": 42, "victory": won,
	}
	if abandoned:
		r["abandoned"] = true
	if build != null:
		r["build"] = build
	return r


static func _sunward_build(score := 9, diff := "veteran", pt := false) -> Dictionary:
	return {
		"v": 1, "aspect": "lancer", "difficulty": diff, "playtest_all": pt,
		"heat": {"score": score, "mods": []},
		"boons": [{"id": "i_broad", "tier": 2}, {"id": "i_plate", "tier": 1}],
		"top_boon": {"id": "i_broad", "count": 18},
		"relics": ["martyr"],
		"fleet": [
			{"hull": "cathedral", "name": "Wrath of Vesper", "mk": 3, "refits": ["prow", "auspex"], "survived": true},
			{"hull": "penitent", "name": "Vigilant", "mk": 2, "refits": ["drive"], "survived": true},
			{"hull": "warden", "name": "Aegis", "mk": 1, "refits": ["gyro"], "survived": false},
		],
	}


func _label_texts(n: Node) -> Array[String]:
	var out: Array[String] = []
	for l: Label in descendants(n, "Label"):
		out.append(l.text)
	return out


func _detail_of(btn: Button) -> Control:
	return btn.get_parent().get_child(btn.get_index() + 1).get_child(0) as Control


func _in_scroll(scr: Control, ctrl: Control) -> bool:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_visible_in_tree():
		return false
	var vp_r: Rect2 = scr.scroll.get_global_rect()
	var cr: Rect2 = ctrl.get_global_rect()
	return cr.size.y > 0.0 and cr.position.y >= vp_r.position.y - 1.0 and cr.end.y <= vp_r.end.y + 1.0


func _history_builds_test() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await settle()
	# 1. Kit.disclosure_lazy builds once on first open before fold measure and never duplicates on reopen.
	var host := VBoxContainer.new()
	root.add_child(host)
	var calls := [0]
	var toggles: Array[bool] = []
	var build_lazy := func(b: VBoxContainer) -> void:
		calls[0] = int(calls[0]) + 1
		b.add_child(Kit.label("Lazy body", 18, 1.0))
	var toggle_lazy := func(_b: Control, opening: bool) -> void:
		toggles.append(opening)
	var lbox := Kit.disclosure_lazy(host, "Build details", "Career", 1.0, build_lazy, toggle_lazy)
	var lopener := lbox.get_meta("opener", null) as Button
	await settle()
	check(lopener != null and not lbox.visible and lbox.get_child_count() == 0 and int(calls[0]) == 0,
		"lazy: disclosure_lazy starts folded with 0 children and 0 builds")
	if lopener != null:
		lopener.pressed.emit()
		await settle()
		check(lbox.visible and lbox.get_child_count() == 1 and int(calls[0]) == 1 and lopener.button_pressed and lbox.get_combined_minimum_size().y > 0.0,
			"lazy: first open builds once before fold measure and syncs button state")
		lopener.pressed.emit()
		await settle()
		check(not lbox.visible and not lopener.button_pressed, "lazy: second press closes disclosure")
		lopener.pressed.emit()
		await settle()
		check(lbox.visible and lbox.get_child_count() == 1 and int(calls[0]) == 1 and toggles == [true, false, true],
			"lazy: reopen never duplicates children or re-runs builder")
	host.queue_free()
	await settle()
	# 2. Sole victory at oldest row 40 (39 newer defeats + 1 invalid row): counts over all 40, Victories reaches it, End loads page 4.
	var s := Story.new()
	root.add_child(s)
	s.C = CampaignState.new()
	s.career.persist = true
	s.career.save_path = OS.get_environment("TEMP").path_join("career5102_builds_%d.json" % OS.get_process_id())
	s.career.P = profile()
	s.career.P.history = [_hist_row(1700000000, "sunward", true, _sunward_build(9, "veteran", false))]
	for i in range(1, 40):
		s.career.P.history.append(_hist_row(1700000000 + i * 3600, "sunward", i == 39, null, "Wrath of Vesper", i == 39))
	s.career.P.history.append({"fac": ""})   # invalid row ignored by Career.valid_history_row
	var before_a := var_to_bytes(s.career.P)
	var run_before_a := var_to_bytes(s.C.RUN)
	var meta_before_a := var_to_bytes(s.C.META)
	var scr = s.open_career()
	await settle()
	await _tap_key(KEY_4)
	await settle()
	var f_all := scr.body.find_child("HistoryFilterAll", true, false) as Button
	var f_win := scr.body.find_child("HistoryFilterVictories", true, false) as Button
	var rows := scr.body.find_child("HistoryRows", true, false) as VBoxContainer
	var more := scr.body.find_child("HistoryLoadMore", true, false) as Button
	check(f_all != null and f_all.text == "All  40" and f_win != null and f_win.text == "Victories  1",
		"hist5102: counts span all 40 validated rows and ignore invalid/abandoned rows")
	check(rows != null and rows.get_child_count() == 10 and more != null and more.visible and "30 left" in more.text,
		"hist5102: default All starts at HISTORY_PAGE = 10")
	# Keyboard traversal to Show More (4, Down, Down): PageDown moves focus to scroll preserving page step so next Down scrolls (keeps 20 rows); direct Down on Show More reveals row 21 with scroll focus.
	if more != null and rows != null:
		await _tap_key(KEY_DOWN)
		await settle()
		await _tap_key(KEY_DOWN)
		await settle()
		var sv_before_pgdn: int = scr.scroll.scroll_vertical
		check(root.gui_get_focus_owner() == more, "hist5102: Down, Down from History tab reaches Show More on summary-only page 1")
		await _tap_key(KEY_PAGEDOWN)
		await settle()
		var sv_pgdn: int = scr.scroll.scroll_vertical
		check(rows.get_child_count() == 20 and more.visible and root.gui_get_focus_owner() == scr.scroll and sv_pgdn > sv_before_pgdn,
			"hist5102: PageDown from Show More appends to 20 rows, moves focus to scroll and preserves page step")
		await _tap_key(KEY_DOWN)
		await settle()
		check(rows.get_child_count() == 20 and scr.scroll.scroll_vertical > sv_pgdn and root.gui_get_focus_owner() == scr.scroll,
			"hist5102: Down after PageDown from Show More scrolls page 2 without re-firing unseen Load More")
		# PageUp while Show More is focused transfers focus to scroll so Down scrolls one line and keeps 20 rows.
		var line_step_a: int = maxi(1, int(scr.px(72.0)))
		more.grab_focus()
		await settle()
		var sv_at_more: int = scr.scroll.scroll_vertical
		await _tap_key(KEY_PAGEUP)
		await settle()
		var sv_pgup: int = scr.scroll.scroll_vertical
		check(rows.get_child_count() == 20 and scr.scroll.has_focus() and sv_pgup < sv_at_more,
			"hist5102: PageUp while Show More is focused moves focus to scroll and scrolls up")
		await _tap_key(KEY_DOWN)
		await settle()
		check(rows.get_child_count() == 20 and scr.scroll.has_focus() and scr.scroll.scroll_vertical - sv_pgup == line_step_a,
			"hist5102: Down after PageUp from Show More moves one line and keeps 20 rows (delta %d, want %d)" % [scr.scroll.scroll_vertical - sv_pgup, line_step_a])
		# Offscreen Show More belt-and-suspenders guard (e.g. mouse-wheel scroll away): Down moves focus to scroll and scrolls one line instead of loading.
		more.grab_focus()
		await settle()
		scr.scroll.scroll_vertical = 0
		await settle()
		await _tap_key(KEY_DOWN)
		await settle()
		check(rows.get_child_count() == 20 and scr.scroll.has_focus() and scr.scroll.scroll_vertical == line_step_a,
			"hist5102: Down on offscreen Show More moves focus to scroll and scrolls one line instead of loading")
		more.grab_focus()
		await settle()
		await _tap_key(KEY_DOWN)
		await settle()
		var first_sum: Control = rows.get_child(20) as Control if rows.get_child_count() > 20 else null
		check(rows.get_child_count() == 30 and root.gui_get_focus_owner() == scr.scroll and _in_scroll(scr, first_sum),
			"hist5102: Down on Show More on summary-only page moves focus to scroll and reveals row 21 in viewport")
		var sv_sum: int = scr.scroll.scroll_vertical
		await _tap_key(KEY_DOWN)
		await settle()
		check(rows.get_child_count() == 30 and scr.scroll.scroll_vertical > sv_sum and root.gui_get_focus_owner() == scr.scroll,
			"hist5102: Down after summary-only append scrolls page 3 without re-firing unseen Load More")
	if f_win != null:
		f_win.pressed.emit()
		await settle()
		rows = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
		more = scr.body.find_child("HistoryLoadMore", true, false) as Button
		var sole_op := scr.body.find_child("HistoryOpen_0", true, false) as Button
		check(rows != null and rows.get_child_count() == 1 and sole_op != null and not more.visible,
			"hist5102: Victories filter surfaces sole victory from row 40 on page 1")
		if sole_op != null:
			var sole_det := _detail_of(sole_op)
			check(not sole_det.visible and sole_det.get_child_count() == 0, "hist5102: filtered win starts folded with 0 children")
	f_all = scr.body.find_child("HistoryFilterAll", true, false) as Button
	if f_all != null:
		f_all.pressed.emit()
		await settle()
		f_all = scr.body.find_child("HistoryFilterAll", true, false) as Button
		f_all.grab_focus()
		await settle()
		await _tap_key(KEY_END)
		await settle()
		rows = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
		var op0 := scr.body.find_child("HistoryOpen_0", true, false) as Button
		check(rows != null and rows.get_child_count() == 40 and op0 != null and root.gui_get_focus_owner() == op0 and scr.scroll.scroll_vertical > 0 and _in_scroll(scr, op0),
			"hist5102: End from page 1 appends all 40 rows and reaches oldest victory inside viewport")
		await _tap_key(KEY_HOME)
		await settle()
		f_all = scr.body.find_child("HistoryFilterAll", true, false) as Button
		check(scr.scroll.scroll_vertical == 0 and root.gui_get_focus_owner() == f_all,
			"hist5102: Home returns scroll to 0 and focus to top")
		# Stale scroll across tab switch: End on History then 2 (Medals) before the second frame keeps Medals at scroll 0.
		f_win = scr.body.find_child("HistoryFilterVictories", true, false) as Button
		f_win.pressed.emit()
		await settle()
		f_all = scr.body.find_child("HistoryFilterAll", true, false) as Button
		f_all.pressed.emit()
		await settle()
		var hist_tab_a := scr.tab_row.get_node("history") as Control
		hist_tab_a.grab_focus()
		await settle()
		var end_ev := InputEventKey.new()
		end_ev.keycode = KEY_END
		end_ev.physical_keycode = KEY_END
		end_ev.pressed = true
		root.push_input(end_ev)
		await process_frame
		await _tap_key(KEY_2)
		await settle()
		check(scr.tab == "medals" and scr.scroll.scroll_vertical == 0,
			"hist5102: End on History then 2 before settle keeps Medals at scroll 0 (got %d)" % scr.scroll.scroll_vertical)
	check(var_to_bytes(s.career.P) == before_a and var_to_bytes(s.C.RUN) == run_before_a and var_to_bytes(s.C.META) == meta_before_a and not FileAccess.file_exists(s.career.save_path),
		"hist5102: sole-win browsing leaves profile/run/meta unchanged and writes no save")
	scr._close()
	await settle()
	# 3. Mixed 40 rows: same-day wins, legacy Playtest 10 wins, Chorus localization + consumed top_boon, max-1 open, paging & resize.
	var chorus_build := {
		"v": 1, "aspect": "bulwark", "difficulty": "standard", "playtest_all": false,
		"heat": {"score": 6, "mods": []},
		"boons": [{"id": "i_still", "tier": 1}],
		"top_boon": {"id": "i_brace", "count": 7},
		"relics": ["martyr"],
		"fleet": [
			{"hull": "cathedral", "name": "Spore Queen", "mk": 2, "refits": ["prow"], "survived": true},
			{"hull": "penitent", "name": "Spore Queen", "mk": 1, "refits": [], "survived": true},
		],
	}
	s.career.P.history = []
	for i in 33:
		var is_win := (i % 2 == 0)
		s.career.P.history.append(_hist_row(1705000000 + i * 3600, "sunward", is_win, _sunward_build(3, "standard") if is_win else null))
	s.career.P.history.append(_hist_row(1709000000, "sunward", true, _sunward_build(0, "standard")))          # 33: Bronze Threat 0
	s.career.P.history.append(_hist_row(1709100000, "meridian", true, _sunward_build(3, "standard")))         # 34: Silver Threat 3
	s.career.P.history.append(_hist_row(1709200000, "sunward", true, {"v": 1, "difficulty": "nightmare", "heat": {}, "fleet": []}))  # 35: empty fleet + missing score + unknown diff
	s.career.P.history.append(_hist_row(1709300000, "sunward", true, {"v": 0, "heat": {"score": 0}, "fleet": []}))                   # 36: legacy v=0
	s.career.P.history.append(_hist_row(1709400000, "sunward", true, null))                                                          # 37: legacy missing build
	s.career.P.history.append(_hist_row(1710000000, "chorus", true, chorus_build, "Spore Queen"))             # 38: same-day Chorus win
	s.career.P.history.append(_hist_row(1710000000, "sunward", true, _sunward_build(9, "veteran", true)))     # 39: same-day Sunward win + Playtest
	var before_b := var_to_bytes(s.career.P)
	scr = s.open_career()
	await settle()
	await _tap_key(KEY_4)
	await settle()
	f_all = scr.body.find_child("HistoryFilterAll", true, false) as Button
	f_win = scr.body.find_child("HistoryFilterVictories", true, false) as Button
	rows = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
	more = scr.body.find_child("HistoryLoadMore", true, false) as Button
	check(f_all.text == "All  40" and f_win.text == "Victories  24" and rows.get_child_count() == 10,
		"hist5102: mixed 40 rows report exact All/Victories counts and 10 initial rows")
	# Legacy Playtest 10 wins stay summary-only with zero opener, zero fabricated seal, and omitted unknown difficulty.
	for leg_i in [37, 36, 35]:
		var leg_row := scr.body.find_child("HistoryRow_%d" % leg_i, true, false) as Node
		var leg_op := scr.body.find_child("HistoryOpen_%d" % leg_i, true, false) as Node
		var leg_txt: Array[String] = []
		if leg_row != null: leg_txt = _label_texts(leg_row)
		var has_seal := leg_row != null and descendants(leg_row, "Control").any(func(c): return (c as Control).has_meta("seal"))
		check(leg_row != null and leg_op == null and not has_seal and not leg_txt.has("Threat 0") and not leg_txt.has("Nightmare"),
			"hist5102: legacy win %d stays summary-only with no opener or fabricated seal" % leg_i)
	# Verify Threat seals (crown/gold/silver/bronze) + Playtest label on summary headers.
	var seals_ok := true
	for pair in [[39, "crown"], [38, "gold"], [34, "silver"], [33, "bronze"]]:
		var rnode := scr.body.find_child("HistoryRow_%d" % int(pair[0]), true, false) as Node
		var found := rnode != null and descendants(rnode, "Control").any(func(c): return str((c as Control).get_meta("seal", "")) == str(pair[1]))
		seals_ok = seals_ok and found
	var row39 := scr.body.find_child("HistoryRow_39", true, false) as Node
	var row38 := scr.body.find_child("HistoryRow_38", true, false) as Node
	check(seals_ok and row39 != null and row38 != null and _label_texts(row39).has("Playtest") and not _label_texts(row38).has("Playtest"),
		"hist5102: Threat seals (bronze/silver/gold/crown) and Playtest flag render accurately")
	# All folded wins on page 1 have 0 detail children (lazy build).
	var op39 := scr.body.find_child("HistoryOpen_39", true, false) as Button
	var op38 := scr.body.find_child("HistoryOpen_38", true, false) as Button
	var det39 := _detail_of(op39)
	var det38 := _detail_of(op38)
	check(op39 != null and op38 != null and not det39.visible and det39.get_child_count() == 0 and not det38.visible and det38.get_child_count() == 0,
		"hist5102: same-day wins have distinct openers and 0 detail children while folded")
	# Expand row 39: check surviving fleet, unique flagship chip, lost group + refit, loadout, protocols + trigger count, salvage, no dup on reopen.
	op39.pressed.emit()
	await settle()
	var t39 := _label_texts(det39)
	var flag_chips := t39.filter(func(x: String): return x == "Flagship").size()
	check(det39.visible and flag_chips == 1 and t39.has("SURVIVING FLEET") and t39.has("LOST")
		and t39.has("Bastion-class battleship  Mark III") and t39.has("Reinforced fore plating")
		and t39.has("Gyro-stabilizers") and t39.has("FLAGSHIP LOADOUT") and t39.has("Spearhead Refit")
		and t39.has("PROTOCOLS") and t39.has("Thunder Flank") and t39.has("Triggered 18 times")
		and t39.has("SALVAGE") and t39.has("The Chalked Roll"),
		"hist5102: expanded Sunward build shows fleet, flagship, lost group, loadout, protocols and salvage")
	geometry(scr, "hist5102 expanded 39")
	var cnt39 := det39.get_child_count()
	var lcnt39 := t39.size()
	op39.pressed.emit()
	await settle()
	op39.pressed.emit()
	await settle()
	check(det39.visible and det39.get_child_count() == cnt39 and _label_texts(det39).size() == lcnt39,
		"hist5102: closing and reopening row 39 never duplicates detail tree")
	# Max-1 expanded: opening same-day row 38 folds row 39; verify Chorus localization, consumed top_boon and suppressed ambiguous flagship.
	op38.grab_focus()
	op38.pressed.emit()
	await settle()
	var t38 := _label_texts(det38)
	check(det38.visible and not det39.visible and not op39.button_pressed,
		"hist5102: expanding row 38 folds row 39 (max-1 expanded)")
	check(t38.has("Chitin layers") and t38.has("Heart of the first bio-ship") and t38.has("EARLIER PROTOCOL")
		and t38.has("Iron Discipline") and t38.has("Triggered 7 times") and not t38.has("Flagship"),
		"hist5102: Chorus localization, consumed earlier protocol and ambiguous flagship suppression work")
	geometry(scr, "hist5102 expanded 38")
	# Resize preserves filter, shown count, open row, focus and rewires neighbors.
	root.size = Vector2i(1440, 900)
	await settle()
	scr.relayout()
	await settle()
	op38 = scr.body.find_child("HistoryOpen_38", true, false) as Button
	rows = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
	check(op38 != null and _detail_of(op38).visible and root.gui_get_focus_owner() == op38 and rows.get_child_count() == 10
		and op38.get_node_or_null(op38.focus_neighbor_top) != null and op38.get_node_or_null(op38.focus_neighbor_bottom) != null,
		"hist5102: resize preserves open row, focus, page count and focus neighbors")
	root.size = Vector2i(1920, 1080)
	await settle()
	scr.relayout()
	await settle()
	# Load More retains row identity + scroll; accordion collapse keeps opener in viewport; Down and Enter on Load More focus + reveal new opener.
	rows = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
	more = scr.body.find_child("HistoryLoadMore", true, false) as Button
	var first_row_node: Node = rows.get_child(0)
	var sv_keep: int = scr.scroll.scroll_vertical
	more.pressed.emit()
	await settle()
	check(rows.get_child_count() == 20 and rows.get_child(0) == first_row_node and scr.scroll.scroll_vertical == sv_keep,
		"hist5102: Load More appends 10 rows retaining row identity and scroll")
	# Accordion collapse with motion on: open row 39, scroll row 38 near viewport top (with rows below), click row 38, verify row 38 stays in viewport after row 39 settles.
	op39 = scr.body.find_child("HistoryOpen_39", true, false) as Button
	op38 = scr.body.find_child("HistoryOpen_38", true, false) as Button
	det39 = _detail_of(op39)
	det38 = _detail_of(op38)
	op39.pressed.emit()
	await create_timer(0.22).timeout
	await settle()
	var vp_top: float = scr.scroll.get_global_rect().position.y
	scr.scroll.scroll_vertical = maxi(0, scr.scroll.scroll_vertical + int(roundf(op38.get_global_rect().position.y - vp_top - 40.0)))
	await settle()
	op38.pressed.emit()
	await create_timer(0.25).timeout
	await settle()
	check(det38.visible and not det39.visible and _in_scroll(scr, op38),
		"hist5102: collapsing previous fold above keeps newly selected opener inside scroll viewport")
	# Rapid win switching (motion on): coalesced layout callback keeps latest opener visible without duplicate connection errors.
	var op34 := scr.body.find_child("HistoryOpen_34", true, false) as Button
	var det34 := _detail_of(op34)
	op39.pressed.emit()
	op38.pressed.emit()
	op34.pressed.emit()
	await create_timer(0.25).timeout
	await settle()
	check(det34.visible and not det39.visible and not det38.visible and _in_scroll(scr, op34),
		"hist5102: rapid win switching under motion coalesces to latest opener inside viewport")
	# Reduce Motion instant folds + rapid switching: zero duplicate callbacks and opener stays visible.
	var prev_rm: Variant = T3.force_reduce_motion
	T3.force_reduce_motion = true
	op39.pressed.emit()
	await settle()
	scr.scroll.scroll_vertical = maxi(0, scr.scroll.scroll_vertical + int(roundf(op38.get_global_rect().position.y - vp_top - 40.0)))
	await settle()
	op38.pressed.emit()
	await settle()
	check(det38.visible and not det39.visible and _in_scroll(scr, op38),
		"hist5102: Reduce Motion instant collapse keeps newly selected opener inside viewport")
	op39.pressed.emit()
	op34.pressed.emit()
	await settle()
	check(det34.visible and not det39.visible and not det38.visible and _in_scroll(scr, op34),
		"hist5102: Reduce Motion rapid win switching coalesces cleanly to latest opener")
	op34.pressed.emit()
	await settle()
	T3.force_reduce_motion = prev_rm
	more.grab_focus()
	await settle()
	await _tap_key(KEY_DOWN)
	await settle()
	var focused_p3 := root.gui_get_focus_owner()
	check(rows.get_child_count() == 30 and focused_p3 != null and str(focused_p3.name) == "HistoryOpen_18" and _in_scroll(scr, focused_p3),
		"hist5102: Down on HistoryLoadMore crosses into page 3 and focuses HistoryOpen_18 inside scroll viewport")
	more.grab_focus()
	await settle()
	await _tap_key(KEY_ENTER)
	await settle()
	var focused_p4 := root.gui_get_focus_owner()
	check(rows.get_child_count() == 40 and not more.visible and focused_p4 != null and str(focused_p4.name) == "HistoryOpen_8" and _in_scroll(scr, focused_p4),
		"hist5102: Enter on HistoryLoadMore loads final page and focuses HistoryOpen_8 inside scroll viewport")
	var op0_b := scr.body.find_child("HistoryOpen_0", true, false) as Button
	op39 = scr.body.find_child("HistoryOpen_39", true, false) as Button
	if op0_b != null and op39 != null:
		op0_b.grab_focus()
		await settle()
		await _tap_key(KEY_HOME)
		await settle()
		check(root.gui_get_focus_owner() == op39 and scr.scroll.scroll_vertical == 0,
			"hist5102: Home from bottom opener returns to first opener at top")
	check(var_to_bytes(s.career.P) == before_b and not FileAccess.file_exists(s.career.save_path),
		"hist5102: mixed build browsing/expanding/resizing writes zero profile changes")
	scr._close()
	await settle()
	# 4. Empty Victories filter state (defeats only).
	s.career.P.history = [_hist_row(1710000100, "sunward", false), _hist_row(1710000200, "meridian", false)]
	scr = s.open_career()
	await settle()
	await _tap_key(KEY_4)
	await settle()
	f_win = scr.body.find_child("HistoryFilterVictories", true, false) as Button
	f_win.pressed.emit()
	await settle()
	check(_label_texts(scr.body).has("No victories in recent history."), "hist5102: empty Victories filter shows plain message")
	scr._close()
	s.queue_free()
	await settle()
	# 5. Standalone Title entry point (Story.open_standalone, story.C == null) expands builds with zero writes.
	var standalone = Story.open_standalone(root)
	await settle()
	check(standalone != null and standalone.story.C == null, "hist5102: Story.open_standalone opens without campaign C")
	if standalone != null:
		standalone.story.career.save_path = OS.get_environment("TEMP").path_join("career5102_standalone_%d.json" % OS.get_process_id())
		standalone.story.career.P = profile()
		standalone.story.career.P.history = [_hist_row(1710000000, "sunward", true, _sunward_build(9, "veteran", false))]
		var before_st := var_to_bytes(standalone.story.career.P)
		standalone.set_tab("history")
		await settle()
		var st_op := standalone.body.find_child("HistoryOpen_0", true, false) as Button
		check(st_op != null, "hist5102: standalone History exposes victory opener")
		if st_op != null:
			st_op.pressed.emit()
			await settle()
			var st_txt := _label_texts(_detail_of(st_op))
			check(st_txt.has("Bastion-class battleship  Mark III") and st_txt.has("Spearhead Refit") and st_txt.has("Thunder Flank") and st_txt.has("The Chalked Roll"),
				"hist5102: standalone Title entry resolves catalog labels with C == null")
			geometry(standalone, "hist5102 standalone")
		check(var_to_bytes(standalone.story.career.P) == before_st and not FileAccess.file_exists(standalone.story.career.save_path),
			"hist5102: standalone History leaves profile unchanged and writes no save")
		standalone._close()
		await settle()


func _run() -> void:
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]:
		root.size = sz
		root.content_scale_size = Vector2i.ZERO
		await settle()
		var tag := "%dx%d" % [sz.x, sz.y]
		var s := Story.new()
		root.add_child(s)
		s.C = CampaignState.new()
		s.career.persist = true
		s.career.save_path = OS.get_environment("TEMP").path_join("career869_readonly_%d_%s.json" % [OS.get_process_id(), tag])
		for scenario in ["empty", "three", "four", "all", "long"]:
			s.career.P = Career.default_profile() if scenario == "empty" else profile(scenario == "four")
			if scenario == "all":
				for id in s.ADM:
					s.career.P.admirals[id] = profile().admirals.vex.duplicate(true)
			if scenario == "long":
				s.ADM.vex.n = "Admiral Roderic Vex Keeper of Every Oath Across the Hollow Sun"
				s.career.P.admirals.vex.flagships = ["Wrath of Vesper and the Unbroken Oath of the Last Anchorage", "Second Oath", "Third Oath"]
				s.career.P.admirals.vex.kills = 1234567
			var before := var_to_bytes(s.career.P)
			var run_before := var_to_bytes(s.C.RUN)
			var meta_before := var_to_bytes(s.C.META)
			var scr = s.open_career()
			await settle()
			check(scr != null, "%s %s: opens through Story.open_career" % [tag, scenario])
			if scr == null:
				continue
			var heroes: GridContainer = scr.body.get_node("Heroes")
			var count := 0 if scenario == "empty" else (4 if scenario == "four" else (s.ADM.size() if scenario == "all" else 3))
			check(heroes.get_child_count() == count, "%s %s: %d heroes" % [tag, scenario, count])
			for hero in heroes.get_children():
				var stats: GridContainer = hero.get_node("Figures")
				var record: Dictionary = s.career.P.admirals[hero.get_meta("admiral")]
				var values := [str(record.runs), str(record.wins), scr.ROMAN[clampi(int(record.best), 0, 5)], str(record.battles), str(record.kills), str(record.lost)]
				var labels := ["RUNS", "WON", "BEST SECTOR", "BATTLES", "KILLS", "SHIPS LOST"]
				check(stats.get_child_count() == 6, tag + ": six figures for " + hero.name)
				check(hero.has_node("PictureBand"), tag + ": picture band for " + hero.name)
				for i in stats.get_child_count():
					var group := stats.get_child(i)
					check(group.get_child(0).text == values[i] and group.get_child(1).text == labels[i], tag + ": saved figure has the correct label and value")
					check(group.get_child(0).get_global_rect().end.y <= group.get_child(1).get_global_rect().position.y + 1, tag + ": figure clears its label")
			if scenario == "three":
				var roster: GridContainer = scr.body.get_node("Unserved")
				check(roster.get_child_count() == 6, tag + ": all six factions remain reachable")
				var unserved := 0
				var crests := 0
				for row in descendants(roster, "HBoxContainer"):
					if row.has_meta("admiral"):
						unserved += 1
						if row.has_node("Crest"):
							crests += 1
				check(unserved == s.ADM.size() - 3 and crests == 3, tag + ": all unserved entries, just three Sunward crests")
				if sz.y != 1440:
					await capture("CR4_roster_" + tag)
					if not shots.is_empty():
						scr.scroll.scroll_vertical = int(scr.body.size.y)
						await capture("CR4_roster_lower_" + tag)
						scr.scroll.scroll_vertical = 0
			if scenario == "four":
				check(heroes.get_child(3).position.y >= heroes.get_child(0).position.y + heroes.get_child(0).size.y, tag + ": fourth served starts second row")
				if sz.y != 1440:
					await capture("CR4_four_top_" + tag)
					scr.scroll.scroll_vertical = int(heroes.get_child(3).position.y)
					await capture("CR4_four_second_row_" + tag)
			geometry(scr, tag + " " + scenario)
			var boxes := 0
			for button: Button in descendants(scr, "Button"):
				# issue 3894: the one action box is the Tier 3 kit's ember-barred primary
				var nb := button.get_theme_stylebox("normal")
				if nb is StyleBoxTexture and (nb as StyleBoxTexture).texture == T3.art_texture("t3_cmd_primary_normal", scr.k):
					boxes += 1
			check(boxes == 1, tag + ": Close is the one action box")
			if scenario == "empty" and sz.y == 1080:
				await capture("CR4_empty_" + tag)
			if scenario == "long" and sz.y == 1080:
				await capture("CR4_long_" + tag)
			if scenario == "three" and sz.y == 1080:
				var close: Button = scr.find_child("Close", true, false)
				if not shots.is_empty():
					Input.warp_mouse(close.get_global_rect().get_center())
				await capture("CR4_close_hover_" + tag)
				if not shots.is_empty():
					Input.warp_mouse(Vector2(root.size.x - 4, root.size.y - 4))
			if scenario == "three" or scenario == "empty":
				for i in scr.TABS.size():
					var key := InputEventKey.new()
					key.pressed = true
					key.keycode = KEY_1 + i
					scr._unhandled_input(key)
					await settle()
					check(scr.tab == scr.TABS[i][0], tag + ": tab key " + str(i + 1))
					check(root.gui_get_focus_owner() == scr.tab_row.get_node(NodePath(scr.TABS[i][0])), tag + ": chosen Career tab keeps keyboard focus")
					if scenario == "three" and scr.tab == "chronicle":
						check(descendants(scr.body, "Label").any(func(l): return "Holder of the Anchorage" in l.text)
							and not descendants(scr.body, "Button").any(func(b): return b.text in ["Flying it", "Not flying it"]),
							tag + ": earned arc title remains visible and saved paint has no toggle")
					geometry(scr, tag + " " + scr.tab)
					if scenario == "three" and sz.y == 1080 and i > 0:
						await capture("CR4_" + scr.tab + "_" + tag)
			check(var_to_bytes(s.career.P) == before and var_to_bytes(s.C.RUN) == run_before and var_to_bytes(s.C.META) == meta_before, tag + ": opening and browsing leaves profile, run and meta unchanged")
			check(not FileAccess.file_exists(s.career.save_path), tag + ": drawing never writes a save")
			var closed := [false]
			scr.closed.connect(func(): closed[0] = true)
			scr._close()
			await settle()
			check(closed[0] and not is_instance_valid(scr), tag + ": Close emits and frees")
		# The exact CR4 mockup roster, using real data names for its two unknown Ashfall rows.
		s.ADM.vex.n = "Admiral Roderic Vex"
		s.ADM = s.ADM.duplicate()
		for id in s.ADM.keys():
			if s.admiral_fac(id) not in ["sunward", "meridian", "hullbreakers"]:
				s.ADM.erase(id)
		s.career.P = profile()
		var reference = s.open_career()
		await settle()
		if sz.y != 1440:
			await capture("CR4_reference_" + tag)
		print("CR4 layout: body=", reference.body.size, " available=", reference.scroll.size, " heroes=", reference.body.get_node("Heroes").size, " unserved=", reference.body.get_node("Unserved").size)
		check(reference.scroll.get_v_scroll_bar().max_value <= reference.scroll.size.y + 1, tag + ": twelve-admiral CR4 profile fits without scrolling")
		reference._close()
		s.queue_free()
		await settle()
	await _keyboard_nav_test()
	await _history_builds_test()
	print("career honours: %d checks failed" % fails)
	quit(1 if fails else 0)
