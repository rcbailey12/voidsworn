extends SceneTree
## Issue 4990 (SWARM Stage 5-UI): behavioral guards for live battle ledger armed copy and
## skill_target click-through, fleet_manifest right-edge CP bounds, debrief_ledger detail
## overlay scroll/click blocking with focus return, reward_card RowHoverCard lookup cache,
## and explain_chip null _scroll safety.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const FleetManifest := preload("res://ui/campaign/fleet_manifest.gd")
const DebriefLedger := preload("res://ui/campaign/debrief_ledger.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const ExplainChip := preload("res://ui/campaign/explain_chip.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const EXPECTED_ARMED_HINT := "Click enemy in arc to aim"


class ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(fn: String, _file: String, _line: int, code: String, rationale: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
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
	Guard.arm(self, "stage5_ui_guards_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		printerr("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _move_mouse(at: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.global_position = at
	root.push_input(ev)
	await _frames(1)


func _mouse_button(at: Vector2, button: MouseButton) -> void:
	await _move_mouse(at)
	for pressed: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = button
		ev.factor = 1.0
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		root.push_input(ev)
		await _frames(1)


func _tap_key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = pressed
		root.push_input(ev)
		await _frames(1)


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	C = Campaign.new()
	var err: String = C.load_tables()
	check(err == "", "campaign tables load (%s)" % err)
	if err != "":
		OS.remove_logger(errors)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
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
	await _frames(3)
	var base_orphans := _orphans()

	await _check_ledger_armed_and_skill_target()
	await _check_fleet_manifest_overhang()
	await _check_debrief_overlay_guards()
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	ui.queue_free()
	story.queue_free()
	await _frames(5)
	await _check_reward_card_hover_cache()
	await _check_explain_chip_null_scroll()

	StaticCaches.clear_all()
	var end_orphans := _orphans()
	check(end_orphans <= base_orphans, "zero orphan node leaks (%d -> %d)" % [base_orphans, end_orphans])
	check(errors.lines.is_empty(), "zero engine errors (%d: %s)" % [errors.lines.size(), "; ".join(errors.lines.slice(0, 3))])
	OS.remove_logger(errors)
	print("stage5_ui_guards_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _sample_weapon() -> Dictionary:
	return {
		"i": 0, "name": "Lance battery", "arc": "F", "kind": "lance", "range": 6, "distance": 4,
		"hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": "Forward lance.",
		"spec": {
			"name": "Lance battery", "kind": "lance", "arc": "F", "shots": 1, "dmg": 14,
			"range": 6, "best": 4, "cd": 0, "pierce": 10, "plate": 0, "ion": 0.0,
			"burn": false, "acid": false, "stop": false, "guard": 0,
		},
	}


func _check_ledger_armed_and_skill_target() -> void:
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 2, "heat": 2, "heat_tip": "Heat 2 of 9."})
	h.set_top(1, "Your turn (2 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([
		{"id": "p0", "name": "Unyielding Oath", "cls": "Cruiser", "code": "V15_37", "hp": 120, "maxHp": 120, "shMax": 50, "shp": 50, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0},
		{"id": "p1", "name": "Vigilant Ash", "cls": "Frigate", "code": "V16_37", "hp": 80, "maxHp": 80, "shMax": 30, "shp": 30, "status": "Ready", "sel": false, "done": false, "flag": false, "new": false, "danger": 0},
	])
	h.set_panel({
		"name": "Unyielding Oath", "cls": "Cruiser", "side": "player", "flag": true, "hp": 120, "maxHp": 120,
		"sh": [12, 12, 13, 13], "shMax": 50, "shp": 50, "code": "V15_37", "stats": "Hull 120/120",
		"captain": "Captain Ilsa Marr", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 0, "flags": "",
		"weapons": [_sample_weapon()],
		"orders": [{"text": "Turn left (Q)", "act": "rotl", "on": true}],
	})
	h.set_card({
		"name": "Unyielding Oath", "cls": "Cruiser", "flag": true, "tag": "ACTING", "planned": true,
		"armed": {"i": 0, "name": "Lance battery"},
		"buttons": [
			{"text": "Move here (Enter)", "act": "confirm", "on": true, "primary": true},
			{"text": "Clear plan (Esc)", "act": "cancel", "on": true},
			{"text": "End ship (Space)", "act": "end", "on": true, "big": true},
		],
	})
	h.set_phase("player", "", -1.0, {})
	await _frames(2)

	var led: Ledger = h.ledger as Ledger
	for use_range: bool in [true, false]:
		led.range_deck = use_range
		led.mark()
		led.ensure_layout()
		var hints: Array = led.items.filter(func(it: Dictionary) -> bool: return str(it.get("role", "")) == "armed_hint")
		var got := str(hints[0].get("t", "")) if hints.size() == 1 else ""
		check(hints.size() == 1 and got == EXPECTED_ARMED_HINT and not got.contains("red-ringed") and not got.ends_with("..."),
			"ledger armed hint (range_deck=%s): expected '%s', got '%s'" % [str(use_range), EXPECTED_ARMED_HINT, got])

		led.ask = {
			"kind": "skill_target", "key": "deploy", "id": "p0", "n": "Sworn Deployment",
			"q": "Choose a ship.", "opts": [{"id": "skip_skill_target", "n": "Skip", "d": "Skip with Esc."}],
		}
		led.mark()
		led.ensure_layout()
		var skip_hits: Array = led.hits.filter(func(x: Dictionary) -> bool: return str(x.get("act", "")) == "ask" and str(x.get("arg", "")) == "skip_skill_target")
		var ally_hits: Array = led.hits.filter(func(x: Dictionary) -> bool: return str(x.get("act", "")) == "pick" and str(x.get("arg", "")) == "p1")
		check(skip_hits.size() == 1 and led._has_point(Rect2(skip_hits[0]["r"]).get_center()),
			"skill_target Skip hit blocks click (range_deck=%s)" % str(use_range))
		check(ally_hits.size() == 1 and led._has_point(Rect2(ally_hits[0]["r"]).get_center()),
			"skill_target ally row hit blocks click (range_deck=%s)" % str(use_range))
		check(led.rail_r.has_area() and led._has_point(led.rail_r.get_center()),
			"skill_target populates rail_r for fleet wheel/clicks (range_deck=%s)" % str(use_range))
		var phantom := Vector2(led.sheet_r.end.x - 16.0, led.sheet_r.end.y - 16.0)
		check(led.sheet_r.has_point(phantom) and not led.rail_r.has_point(phantom) and not led._has_point(phantom),
			"skill_target hidden sheet_r does not intercept board/deploy-grid clicks (range_deck=%s)" % str(use_range))
		check(not led._has_point(Vector2(1100.0, 540.0)),
			"skill_target center board stays pass-through (range_deck=%s)" % str(use_range))
		led.ask = {}

	led.range_deck = false
	led.mark()
	led.ensure_layout()
	check(led._has_point(led.sheet_r.get_center()), "non-skill_target H8-1 ship sheet still blocks board clicks")
	h.queue_free()
	await _frames(3)


func _check_fleet_manifest_overhang() -> void:
	C.RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["admirals"]["vex"] = true
	C.rng.rnd_seed(4990)
	C.newRun("vex", "sunward")
	C.modal_d = null
	C.RUN["fleet"] = []
	for i in 14:
		var tpl: String = ["penitent", "harrow", "warden"][i % 3]
		var ship: Dictionary = C.newShip(tpl)
		ship["name"] = "Sunward Spear %d" % i
		if i < 2:
			ship["hp"] = round(float(C.derive(ship)["maxHp"]) * 0.4)
		C.RUN["fleet"].append(ship)
	C.RUN["flagUid"] = str(C.RUN["fleet"][0]["uid"])

	for cfg: Array in [[Vector2i(1920, 1080), 1.0], [Vector2i(1920, 1080), 1.3], [Vector2i(1280, 720), 1.3]]:
		var sz: Vector2i = cfg[0]
		var sc: float = float(cfg[1])
		root.size = sz
		UiScale.set_player(sc)
		ui._rescale()
		C.fleetScreen("")
		await _frames(4)
		var fm: FleetManifest = ui.fleet_manifest as FleetManifest
		var tag := "FL5 %dx%d@%.1fx" % [sz.x, sz.y, sc]
		check(fm != null and fm.rows.size() == 14, tag + ": 14 fleet rows rendered")
		if fm == null:
			continue
		var limit_px: float = fm.manifest_w * fm.k + 0.5
		var over_row := ""
		for row: Dictionary in fm.rows:
			var btn: Button = row["button"] as Button
			for node: Node in btn.find_children("*", "Label", true, false):
				var lbl: Label = node as Label
				if lbl.position.x + lbl.size.x > limit_px:
					over_row = "%s (%s end=%.1f > %.1f)" % [str(row["ship"]["name"]), lbl.text, lbl.position.x + lbl.size.x, limit_px]
					break
			if over_row != "":
				break
		check(over_row == "", tag + ": all fleet row labels stay inside manifest_w (%s)" % over_row)
		var over_head := ""
		var cp_head_aligned := true
		for node: Node in fm.manifest_scroll.find_children("*", "Label", true, false):
			var lbl: Label = node as Label
			if lbl.get_parent() != null and not (lbl.get_parent() is Button):
				if lbl.position.x + lbl.size.x > limit_px:
					over_head = "%s (end=%.1f > %.1f)" % [lbl.text, lbl.position.x + lbl.size.x, limit_px]
					break
				if lbl.text == "Command points" and fm.manifest_w >= 310.0 and lbl.horizontal_alignment != HORIZONTAL_ALIGNMENT_RIGHT:
					cp_head_aligned = false
		check(over_head == "", tag + ": group heading labels stay inside manifest_w (%s)" % over_head)
		check(cp_head_aligned, tag + ": Command points heading right-aligns with CP figures")

	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	ui._rescale()
	await _frames(2)


func _check_debrief_overlay_guards() -> void:
	C.RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["admirals"]["vex"] = true
	C.tel_log.clear()
	C.rng.rnd_seed(4991)
	C.newRun("vex", "sunward")
	C.endRun(false, false)
	await _frames(5)
	var dl: DebriefLedger = ui.debrief as DebriefLedger
	check(dl != null and dl.sheet_scroll != null and dl.sheet_body != null and dl.primary != null, "debrief page ready")
	if dl == null or dl.sheet_scroll == null or dl.sheet_body == null or dl.primary == null:
		return

	# Ensure the background sheet genuinely overflows so wheel-leak assertions are non-vacuous.
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(10.0, 1600.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dl.sheet_body.add_child(spacer)
	await _frames(3)
	var bg_scroll: ScrollContainer = dl.sheet_scroll
	var bg_rect := bg_scroll.get_global_rect()
	var shade_over_scroll := Vector2(bg_rect.position.x + 24.0, bg_rect.get_center().y)
	check(bg_scroll.get_v_scroll_bar().max_value > bg_scroll.size.y + 100.0, "debrief background sheet is scrollable")

	bg_scroll.scroll_vertical = 0
	await _frames(1)
	await _mouse_button(shade_over_scroll, MOUSE_BUTTON_WHEEL_DOWN)
	check(bg_scroll.scroll_vertical > 0, "background sheet scrolls normally when detail overlay is closed")
	bg_scroll.scroll_vertical = 0
	await _frames(1)

	dl.primary.grab_focus()
	await _frames(2)
	check(root.gui_get_focus_owner() == dl.primary, "primary button owns focus before detail overlay opens")

	dl.open_detail("record")
	await _frames(4)
	var ov: Control = dl.overlay
	check(is_instance_valid(ov), "detail overlay opens")
	if not is_instance_valid(ov):
		return
	var shade: ColorRect = ov.find_child("DetailShade", false, false) as ColorRect
	var panel: PanelContainer = ov.find_child("DetailPanel", true, false) as PanelContainer
	var sc_nodes: Array[Node] = panel.find_children("*", "ScrollContainer", true, false) if panel != null else []
	var inner_sc: ScrollContainer = sc_nodes[0] as ScrollContainer if not sc_nodes.is_empty() else null
	check(ov.mouse_filter == Control.MOUSE_FILTER_STOP and not ov.mouse_force_pass_scroll_events,
		"detail overlay root stops clicks and scroll pass-through")
	check(shade != null and shade.mouse_filter == Control.MOUSE_FILTER_STOP and not shade.mouse_force_pass_scroll_events,
		"detail shade stops clicks and scroll pass-through")
	check(panel != null and panel.mouse_filter == Control.MOUSE_FILTER_STOP and not panel.mouse_force_pass_scroll_events,
		"detail panel stops clicks and scroll pass-through")
	check(inner_sc != null and not inner_sc.mouse_force_pass_scroll_events,
		"detail inner scroll stops scroll pass-through")

	check(panel != null and not panel.get_global_rect().has_point(shade_over_scroll),
		"shade test point lies outside detail panel and over background scroll")
	await _move_mouse(shade_over_scroll)
	check(root.gui_get_hovered_control() == shade, "DetailShade directly receives pointer outside panel (center is ignore)")
	await _mouse_button(shade_over_scroll, MOUSE_BUTTON_WHEEL_DOWN)
	check(bg_scroll.scroll_vertical == 0, "wheel over detail shade does not scroll background sheet")

	if panel != null:
		await _mouse_button(panel.get_global_rect().position + Vector2(24.0, 24.0), MOUSE_BUTTON_WHEEL_DOWN)
		check(bg_scroll.scroll_vertical == 0, "wheel over detail panel header does not scroll background sheet")
	if inner_sc != null:
		await _mouse_button(inner_sc.get_global_rect().get_center(), MOUSE_BUTTON_WHEEL_DOWN)
		check(bg_scroll.scroll_vertical == 0, "wheel inside detail scroll does not leak to background sheet")

	var click_pt := dl.primary.get_global_rect().get_center()
	if panel != null and panel.get_global_rect().has_point(click_pt):
		click_pt = shade_over_scroll
	await _mouse_button(click_pt, MOUSE_BUTTON_LEFT)
	await _frames(2)
	check(str(C.page.get("kind", "")) == "end" and is_instance_valid(dl.overlay),
		"click on detail shade does not leak to background debrief buttons")

	await _tap_key(KEY_ESCAPE)
	await _frames(4)
	check(not is_instance_valid(dl.overlay), "Esc closes detail overlay")
	check(root.gui_get_focus_owner() == dl.primary, "focus returns to prior debrief control after Esc close")

	dl.open_detail("record")
	await _frames(4)
	var close_btn: Button = null
	for node: Node in dl.overlay.find_children("*", "Button", true, false):
		var b: Button = node as Button
		if b.text.begins_with("Close"):
			close_btn = b
			break
	check(close_btn != null, "detail overlay Close button present")
	if close_btn != null:
		await _mouse_button(close_btn.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
		await _frames(4)
		check(not is_instance_valid(dl.overlay), "Close button closes detail overlay")
		check(root.gui_get_focus_owner() == dl.primary, "focus returns to prior debrief control after Close button")


func _check_reward_card_hover_cache() -> void:
	await _move_mouse(Vector2(2.0, 2.0))
	var host := Control.new()
	host.name = "Stage5RewardHost"
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.size = Vector2(root.size)
	root.add_child(host)
	var page := Control.new()
	page.name = "Stage5RewardPage"
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.size = Vector2(root.size)
	host.add_child(page)
	var btn := Button.new()
	btn.text = "Test Reward"
	btn.position = Vector2(120.0, 120.0)
	btn.size = Vector2(220.0, 48.0)
	btn.focus_mode = Control.FOCUS_ALL
	page.add_child(btn)
	var other_btn := Button.new()
	other_btn.text = "Sibling Order"
	other_btn.position = Vector2(400.0, 320.0)
	other_btn.size = Vector2(160.0, 48.0)
	page.add_child(other_btn)
	var rh := PanelContainer.new()
	rh.name = "RowHoverCard"
	rh.visible = false
	host.add_child(rh)

	RewardCard.for_keys(btn, "Full rule hover text for cache verification.", 1.0)
	var ft: RewardCard.FullText = btn.find_child("RewardFull", false, false) as RewardCard.FullText
	check(ft != null, "FullText attached to reward control")
	if ft == null:
		host.queue_free()
		await _frames(2)
		return

	await _frames(2)
	btn.grab_focus()
	await _frames(3)
	check(ft.visible and ft._hover_scans == 1 and ft._button_scans == 1,
		"FullText scans RowHoverCard and BaseButtons once on focus (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])
	for _i in 10:
		ft._process(0.0)
	check(ft._hover_scans == 1 and ft._button_scans == 1,
		"repeated visible _process frames perform zero descendant scans (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])

	other_btn.position = ft.get_global_rect().position
	ft._process(0.0)
	check(ft._button_scans == 1 and not ft.get_global_rect().intersects(other_btn.get_global_rect()),
		"moving a cached button repositions tooltip clear of it with zero rescan (buttons=%d)" % ft._button_scans)

	rh.visible = true
	ft._process(0.0)
	check(not ft.visible and ft._hover_scans == 1 and ft._button_scans == 1,
		"visible cached RowHoverCard hides FullText with zero rescan (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])
	rh.visible = false
	ft._process(0.0)
	check(ft.visible and ft._hover_scans == 1 and ft._button_scans == 1,
		"hidden cached RowHoverCard restores FullText with zero rescan (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])

	var extra_btn := Button.new()
	extra_btn.text = "Dynamic Button"
	extra_btn.position = ft.get_global_rect().position
	extra_btn.size = Vector2(160.0, 48.0)
	page.add_child(extra_btn)
	await _frames(2)
	check(ft.visible and ft._button_scans == 2 and not ft.get_global_rect().intersects(extra_btn.get_global_rect())
		and not ft.get_global_rect().intersects(other_btn.get_global_rect()),
		"adding a button invalidates button cache once and repositions tooltip clear of all buttons (buttons=%d)" % ft._button_scans)
	for _i in 5:
		ft._process(0.0)
	check(ft._button_scans == 2 and ft._hover_scans == 1,
		"post-add visible frames stay cached (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])

	extra_btn.queue_free()
	await _frames(2)
	ft._process(0.0)
	check(ft._button_scans == 3 and ft._page_buttons.size() == 1,
		"freeing a cached button refreshes button cache cleanly (buttons=%d, cached=%d)" % [ft._button_scans, ft._page_buttons.size()])

	rh.queue_free()
	await _frames(2)
	ft._process(0.0)
	var scans_after_free: int = ft._hover_scans
	check(scans_after_free == 2 and ft._hover_cards.is_empty() and ft._button_scans == 3,
		"freeing RowHoverCard invalidates hover cache only (hover=%d, buttons=%d)" % [scans_after_free, ft._button_scans])

	var rh2 := PanelContainer.new()
	rh2.name = "RowHoverCard"
	rh2.visible = true
	host.add_child(rh2)
	await _frames(2)
	check(not ft.visible and ft._hover_scans == 3 and ft._hover_cards.size() == 1 and ft._button_scans == 3,
		"rebuilt RowHoverCard invalidates hover cache and hides FullText (hover=%d, cards=%d, buttons=%d)" % [ft._hover_scans, ft._hover_cards.size(), ft._button_scans])
	for _i in 5:
		ft._process(0.0)
	check(ft._hover_scans == 3 and ft._button_scans == 3,
		"post-rebuild frames stay cached (hover=%d, buttons=%d)" % [ft._hover_scans, ft._button_scans])

	btn.release_focus()
	await _frames(2)
	check(ft._hover_cards.is_empty() and ft._hover_host == null and ft._page_buttons.is_empty()
		and ft._buttons_page == null and not node_added.is_connected(ft._on_tree_node_added),
		"unfocusing clears hover and button caches and disconnects tree listener")

	btn.grab_focus()
	await _frames(2)
	check(node_added.is_connected(ft._on_tree_node_added), "re-focusing reconnects tree listener")
	host.remove_child(page)
	check(ft._hover_cards.is_empty() and ft._hover_host == null and ft._page_buttons.is_empty()
		and ft._buttons_page == null and not node_added.is_connected(ft._on_tree_node_added),
		"exiting tree clears hover and button caches and disconnects tree listener")
	page.free()
	host.free()
	await _frames(2)


func _check_explain_chip_null_scroll() -> void:
	for y_pos: float in [220.0, 980.0]:
		var choice := Control.new()
		choice.name = "Stage5EventChoice"
		choice.set_meta("press_act", "eventChoice")
		choice.position = Vector2(200.0, y_pos)
		choice.size = Vector2(420.0, 72.0)
		root.add_child(choice)
		var chip := ExplainChip.new()
		chip.position = Vector2(24.0, 18.0)
		chip.size = Vector2(120.0, 32.0)
		var lbl := Label.new()
		lbl.text = "+20 CR"
		chip.setup(lbl, "Gain 20 credits without any scroll container ancestor.", 1.0)
		choice.add_child(chip)
		await _frames(2)
		check(chip._scroll == null and chip._whole == choice,
			"explain_chip at y=%.0f detects eventChoice ancestor with null _scroll" % y_pos)
		chip.grab_focus()
		chip._set_hover(true)
		chip._process(0.0)
		await _frames(2)
		var tip_r := chip._tip.get_global_rect()
		check(chip._tip.visible and Rect2(Vector2.ZERO, Vector2(root.size)).grow(1.0).encloses(tip_r),
			"explain_chip at y=%.0f places explanation safely in viewport with null _scroll (%s)" % [y_pos, str(tip_r)])
		var detached := Control.new()
		chip._whole = detached
		chip._process(0.0)
		check(chip._tip.visible, "explain_chip at y=%.0f safely ignores detached _whole" % y_pos)
		detached.free()
		choice.free()
		await _frames(1)
