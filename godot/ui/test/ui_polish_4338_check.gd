extends SceneTree
## Issue 4338 (Refs #4255, Refs #4328, Refs #4320): Post-Export-5 UI micro-polish, Godot 4.7 Control offset_transform_*
## zero-layout-shift feedback, and safe trial anti-slop wins, tested headless across 1920x1080 and 2560x1440 at 1.0x,
## 1.15x, and 1.3x UI scale:
##   1. Nit #1 (campaign_ui.gd:2345): map route rows with long two-piece elite salvage offers wrap across the full card
##      width without ellipsis clipping, stay inside their route cards, never collide with sibling rows, and fit cleanly.
##   2. Nit #2 (battle.gd): mouse-only _confirm() clears cmd_armed_t (both armed and lapsed Admiral Command), so an armed
##      or lapsed Command never lingers stale after a mouse click commit.
##   3. Nit #3 (hud.gd): on 10+ and 12-ship fleets, simultaneous Round Banner + 2-line and 3-line toasts (with or without
##      enemy-turn chip and pinned enemy card) stay strictly clear of beside-list comms_slot, banner_lbl, and every panel.
##   4. Godot 4.7 Control offset_transform_* (t3_kit.gd, h5_theme.gd): Container-managed enter(), enter_offset(),
##      wire_hover_offset(), press_detent(), press_hold(), H5.panel_arrive(), and H5.wire_button_offset() animate strictly
##      through offset_transform_* with offset_transform_visual_only = true, produce 0.0 px layout shift on self or
##      siblings across all 6 sizes/scales, settle cleanly on rapid interruption, and stay disabled under reduce_motion.
##   5. Safe trial audit win: Hall of the Fallen loss line uses plain prose with no pipe (" | ") separator.
##   6. Issue 4357: the Setup desk's FLAGSHIP tag stands clear of the live hull, no hover readout sits behind an open battle
##      menu, and the fleet rail prints a status word only for an exception.
## Run: godot --headless --path godot --script res://ui/test/ui_polish_4338_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const Comms := preload("res://ui/battle/comms_banner.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES: Array[float] = [1.0, 1.15, 1.3]

var _prefs_path := ""
var passed := 0
var fails := 0


func _init() -> void:
	_prefs_path = OS.get_temp_dir().path_join("campaign_map_4338_check_%d.json" % OS.get_process_id())
	CampaignUI.prefs_path = _prefs_path
	_drop_prefs()
	Guard.arm(self, "ui_polish_4338_check", 180.0)
	_run.call_deferred()


func _drop_prefs() -> void:
	if _prefs_path != "" and FileAccess.file_exists(_prefs_path):
		DirAccess.remove_absolute(_prefs_path)


func _finalize() -> void:
	_drop_prefs()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


func _wait(sec: float) -> void:
	await create_timer(sec).timeout
	await process_frame


# Deterministic wait for offset_transform / kit motion tweens to settle, safe under low FPS (e.g. --fixed-fps 15).
func _wait_settled(nodes: Array, max_frames := 60) -> void:
	for _i in max_frames:
		var busy := false
		for n in nodes:
			if not is_instance_valid(n):
				continue
			if n.has_meta("t3_ot_tween") or n.has_meta("t3_motion") or n.get_meta("t3_ot_holding", false) or n.get_meta("t3_press_hold", false):
				busy = true
				break
		if not busy:
			break
		await process_frame
	await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	await _check_transform_offsets()
	await _check_press_exit_and_pause_menu()
	await _check_campaign_route_salvage()
	await _check_hud_comms_banner_toast()
	await _check_menu_hides_hover()
	await _check_fleet_strip_status()
	await _check_fleet_rail_status()
	await _check_setup_flagship_tag()
	await _check_battle_mouse_confirm_clears_cmd()
	UiScale.set_player(1.0)
	Kit.force_reduce_motion = null
	StaticCaches.clear_all()
	print("ui_polish_4338_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


# A bare stand-in for main.gd, with what PauseMenu reads from it.
func _pause_host() -> Node:
	var stub_src := GDScript.new()
	stub_src.source_code = """extends Node
var settings := {"reduce_motion": false, "sound": false, "volume": 0.8, "effects_volume": 1.0, "ui_scale": 1.0, "battle_aa": "fxaa", "tips": true}
var playtest_notes = null
func _note_up() -> bool: return false
func save_settings() -> void: pass
func apply_volumes() -> void: pass
func world_bc7_available() -> bool: return true
"""
	stub_src.reload()
	var host := Node.new()
	host.set_script(stub_src)
	root.add_child(host)
	return host


# Regression for R1 Blockers (Astra #2 & Opus #2):
#   1. Hover (NOTIFICATION_MOUSE_ENTER + mouse_entered) -> press -> immediate mouse exit mid-hold -> after 350 ms
#      is_hovered() is false, offset_transform_position == Vector2.ZERO, and offset_transform_enabled == false.
#   2. Real PauseMenu: hover + click Settings or How to Play (hiding PauseCard mid-hold) -> press Esc -> button rests at
#      offset_transform_position == Vector2.ZERO and offset_transform_enabled == false.
func _check_press_exit_and_pause_menu() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	Kit.force_reduce_motion = false

	# Part 1: immediate mouse exit during PRESS_HOLD on Kit.button, Kit.wire_press, and H5.wire_button_offset.
	var box := VBoxContainer.new()
	box.position = Vector2(80, 80)
	box.custom_minimum_size = Vector2(260, 0)
	root.add_child(box)
	var btn_cmd := Kit.button(Button.new(), 1.0)
	btn_cmd.text = "Kit Command"
	var btn_well := Kit.wire_press(Button.new(), Kit.IDENTITY, 1.0)
	btn_well.text = "Kit Well"
	var btn_h5 := Button.new()
	btn_h5.text = "H5 Button"
	H5.wire_button_offset(btn_h5, 1.0)
	for b: Button in [btn_cmd, btn_well, btn_h5]:
		box.add_child(b)
	await _frames(3)

	for b: Button in [btn_cmd, btn_well, btn_h5]:
		b.notification(Control.NOTIFICATION_MOUSE_ENTER)
		b.mouse_entered.emit()
		await _wait_settled([b])
		check(b.is_hovered(), "press-exit %s: hovered before press" % b.text)
		b.pressed.emit()
		await _frames(1)
		b.notification(Control.NOTIFICATION_MOUSE_EXIT)
		b.mouse_exited.emit()
		await _wait_settled([b])
		check(not b.is_hovered() and b.offset_transform_position.is_equal_approx(Vector2.ZERO)
			and b.offset_transform_scale.is_equal_approx(Vector2.ONE) and not b.offset_transform_enabled,
			"press-exit %s: immediate exit mid-hold settles cleanly to zero offset and disabled" % b.text)

	# Part 2: pointer exits mid-rebound (right after PRESS_HOLD) -> single tween owner settles cleanly to zero.
	btn_cmd.notification(Control.NOTIFICATION_MOUSE_ENTER)
	btn_cmd.mouse_entered.emit()
	await _wait_settled([btn_cmd])
	btn_cmd.pressed.emit()
	await _wait(Kit.PRESS_HOLD + 0.015)
	btn_cmd.notification(Control.NOTIFICATION_MOUSE_EXIT)
	btn_cmd.mouse_exited.emit()
	await _wait_settled([btn_cmd])
	check(not btn_cmd.is_hovered() and btn_cmd.offset_transform_position.is_equal_approx(Vector2.ZERO)
		and not btn_cmd.offset_transform_enabled,
		"press-exit mid-rebound: settles cleanly to zero offset and disabled")
	box.queue_free()
	await _frames(2)

	# Part 3: Real PauseMenu Settings & How to Play click -> Esc -> no stuck lifted buttons.
	var host := _pause_host()
	var pm = PauseMenu.open(host, {"pause": false, "exits": []})
	await _frames(5)
	for btn_id in ["Settings", "HowToPlay"]:
		var b: Button = pm.button(btn_id)
		check(b != null, "PauseMenu has %s button" % btn_id)
		if b == null:
			continue
		b.notification(Control.NOTIFICATION_MOUSE_ENTER)
		b.mouse_entered.emit()
		await _frames(2)
		b.pressed.emit()
		await _frames(3)
		b.notification(Control.NOTIFICATION_MOUSE_EXIT)
		b.mouse_exited.emit()
		if btn_id == "Settings":
			pm.close_settings()
		else:
			pm.close_help()
		await _wait_settled([b])
		check(b.offset_transform_position.is_equal_approx(Vector2.ZERO) and not b.offset_transform_enabled,
			"PauseMenu %s: zero offset and disabled after drawer open + close (got %s, enabled=%s)" % [btn_id, str(b.offset_transform_position), str(b.offset_transform_enabled)])
	pm.close()
	host.queue_free()
	await _frames(3)
	Kit.force_reduce_motion = null


# ---------------------------------------------------------------- 4: Godot 4.7 offset_transform_* & zero layout shift

func _check_transform_offsets() -> void:
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			var tag := "ot %dx%d@%.2f" % [size.x, size.y, scale]
			root.size = size
			UiScale.set_player(scale)
			var k := UiScale.k_for(Vector2(size))
			var host := VBoxContainer.new()
			host.position = Vector2(40, 40)
			host.custom_minimum_size = Vector2(Kit.px(420, k), 0)
			host.add_theme_constant_override("separation", Kit.px(10, k))
			root.add_child(host)

			var panel := PanelContainer.new()
			Kit.frame(panel, Kit.IDENTITY, k)
			var inner := VBoxContainer.new()
			inner.add_theme_constant_override("separation", Kit.px(8, k))
			panel.add_child(inner)
			var b1 := Kit.button(Button.new(), k)
			b1.text = "Confirm Plan"
			var b2 := Kit.wire_pick(Button.new(), false, k)
			b2.text = "Route Alpha"
			var b3 := Kit.wire_press(Button.new(), Kit.UTILITY, k)
			b3.text = "Hold Station"
			var b4 := Button.new()
			b4.text = "Hud Action"
			H5.wire_button_offset(b4, k)
			for b in [b1, b2, b3, b4]:
				inner.add_child(b)
			host.add_child(panel)

			var sibling := PanelContainer.new()
			Kit.frame(sibling, Kit.UTILITY, k)
			var sl := Label.new()
			sl.text = "Sibling Block"
			sibling.add_child(sl)
			host.add_child(sibling)
			await _frames(3)

			var p_rect0 := panel.get_global_rect()
			var p_pos0 := panel.position
			var s_rect0 := sibling.get_global_rect()
			var b1_rect0 := b1.get_global_rect()
			var b2_rect0 := b2.get_global_rect()
			var b3_rect0 := b3.get_global_rect()
			var b4_rect0 := b4.get_global_rect()

			# Container child Kit.enter() uses offset_transform_position (zero layout shift on self & sibling).
			Kit.force_reduce_motion = false
			var tw_enter := Kit.enter(panel, k, false)
			check(tw_enter != null and panel.offset_transform_enabled and panel.offset_transform_visual_only,
				"%s: Container enter enables visual-only offset_transform" % tag)
			check(panel.offset_transform_position.y < 0.0 and panel.position == p_pos0
				and panel.get_global_rect().is_equal_approx(p_rect0)
				and sibling.get_global_rect().is_equal_approx(s_rect0),
				"%s: Container enter shifts visual offset only (0.0 px layout shift on panel and sibling)" % tag)

			# Hover lift on b1 & b4 keeps layout rects identical and visual_only = true.
			# Pair NOTIFICATION_MOUSE_ENTER with mouse_entered so is_hovered() is true (deterministic at 15 FPS and under load).
			b1.notification(Control.NOTIFICATION_MOUSE_ENTER)
			b1.mouse_entered.emit()
			b4.notification(Control.NOTIFICATION_MOUSE_ENTER)
			b4.mouse_entered.emit()
			await _wait_settled([b1, b4])
			check(b1.is_hovered() and b1.offset_transform_enabled and b1.offset_transform_visual_only and b1.offset_transform_position.y < 0.0,
				"%s: Kit.button hover applies visual-only upward lift" % tag)
			check(b4.is_hovered() and b4.offset_transform_enabled and b4.offset_transform_visual_only and b4.offset_transform_position.y < 0.0,
				"%s: H5.wire_button_offset hover applies visual-only upward lift" % tag)
			check(b1.get_global_rect().is_equal_approx(b1_rect0) and b2.get_global_rect().is_equal_approx(b2_rect0)
				and b3.get_global_rect().is_equal_approx(b3_rect0) and b4.get_global_rect().is_equal_approx(b4_rect0),
				"%s: hover produces 0.0 px layout shift across all buttons" % tag)

			# Press detent on b1 & b3 & b4 shifts visual offset down + micro-scales centered with 0.0 px layout shift.
			b1.pressed.emit()
			b3.pressed.emit()
			b4.pressed.emit()
			check(b1.offset_transform_enabled and b1.offset_transform_visual_only
				and b1.offset_transform_position.y > 0.0 and b1.offset_transform_scale.x < 1.0
				and b1.offset_transform_pivot_ratio.is_equal_approx(Vector2(0.5, 0.5)),
				"%s: press detent applies downward visual nudge + centered micro-scale" % tag)
			check(b1.get_global_rect().is_equal_approx(b1_rect0) and b3.get_global_rect().is_equal_approx(b3_rect0)
				and b4.get_global_rect().is_equal_approx(b4_rect0),
				"%s: press detent produces 0.0 px layout shift" % tag)

			# Selection toggle via Kit.wire_pick produces 0.0 px layout shift.
			Kit.wire_pick(b2, true, k)
			await _frames(2)
			check(b2.get_global_rect().is_equal_approx(b2_rect0) and b3.get_global_rect().is_equal_approx(b3_rect0),
				"%s: wire_pick selection produces 0.0 px layout shift" % tag)

			# Hover exit + press settle returns cleanly to rest (offset_transform_enabled == false).
			b1.notification(Control.NOTIFICATION_MOUSE_EXIT)
			b1.mouse_exited.emit()
			b4.notification(Control.NOTIFICATION_MOUSE_EXIT)
			b4.mouse_exited.emit()
			await _wait_settled([panel, b1, b3, b4])
			check(not panel.offset_transform_enabled and panel.offset_transform_position.is_equal_approx(Vector2.ZERO),
				"%s: panel arrival settles to zero offset and disables offset_transform" % tag)
			check(not b1.offset_transform_enabled and b1.offset_transform_position.is_equal_approx(Vector2.ZERO)
				and b1.offset_transform_scale.is_equal_approx(Vector2.ONE),
				"%s: b1 settles cleanly to rest" % tag)
			check(not b4.offset_transform_enabled and b4.offset_transform_position.is_equal_approx(Vector2.ZERO)
				and b4.offset_transform_scale.is_equal_approx(Vector2.ONE),
				"%s: b4 settles cleanly to rest" % tag)

			# H5.panel_arrive + Reduce Motion strict disable.
			Kit.force_reduce_motion = false
			var tw_h5 := H5.panel_arrive(sibling, k, false, false)
			check(tw_h5 != null and sibling.offset_transform_enabled and sibling.offset_transform_visual_only
				and sibling.get_global_rect().is_equal_approx(s_rect0),
				"%s: H5.panel_arrive animates visual offset with 0.0 px shift" % tag)
			# Interrupt with reduce_motion = true.
			Kit.force_reduce_motion = true
			check(H5.panel_arrive(sibling, k, true, false) == null and not sibling.offset_transform_enabled
				and sibling.offset_transform_position.is_equal_approx(Vector2.ZERO),
				"%s: reduce_motion = true disables H5.panel_arrive immediately" % tag)
			b1.mouse_entered.emit()
			b1.pressed.emit()
			check(not b1.offset_transform_enabled and b1.offset_transform_position.is_equal_approx(Vector2.ZERO)
				and b1.offset_transform_scale.is_equal_approx(Vector2.ONE),
				"%s: reduce_motion = true strictly disables hover and press offset_transform" % tag)
			# Disabled button never lifts on hover even when reduce_motion is false.
			Kit.force_reduce_motion = false
			b2.disabled = true
			b2.mouse_entered.emit()
			check(not b2.offset_transform_enabled and b2.offset_transform_position.is_equal_approx(Vector2.ZERO),
				"%s: disabled button never lifts on hover" % tag)

			host.queue_free()
			await _frames(2)
	Kit.force_reduce_motion = null


# ---------------------------------------------------------------- 1: Nit #1 (campaign_ui.gd:2345) & safe audit win

func _check_campaign_route_salvage() -> void:
	var C := Campaign.new()
	var err: String = C.load_tables()
	check(err == "", "campaign tables loaded (%s)" % err)
	if err != "":
		return
	C.persist_on = false
	C.fixed_clock = true
	C.arcs_on = true

	var ui := CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	var story := Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	await _frames(3)

	# Safe Rule 3 win: Hall of the Fallen loss line uses plain prose with no pipe separator.
	var loss_line: String = ui._fallen_loss_line({
		"sector": 1,
		"loss": {"battle": 2, "round": 4, "killer_ship_name": "Ashfall Cutter", "weapon_name": "Flank battery"},
	})
	check(not loss_line.contains(" | ") and loss_line.contains("Ashfall Cutter with Flank battery"),
		"fallen loss line drops pipe separator while preserving killer and weapon (%s)" % loss_line)

	C.META = C.defaultMeta()
	C.META["admirals"]["vex"] = true
	C.seed_rng(4338)
	C.newRun("vex", "sunward")
	C.modal_d = null
	# Pick a stop with 2+ outgoing routes so we exercise multi-route collision checks as well as salvage wrapping.
	var out_counts := {}
	for edge in C.RUN["map"]["edges"]:
		var src := str(edge[0])
		out_counts[src] = int(out_counts.get(src, 0)) + 1
	for col in C.RUN["map"]["cols"]:
		var found_branch := false
		for nd in col:
			if int(out_counts.get(str(nd["id"]), 0)) >= 2:
				C.RUN["pos"] = nd["id"]
				nd["done"] = true
				found_branch = true
				break
		if found_branch:
			break
	C.mapScreen()

	# Force elite stops among the available jumps to carry the two longest salvage relic names in tables.json.
	var avail: Array = C.page["data"]["avail"]
	check(avail.size() >= 2, "seeded map has at least 2 routes (%d)" % avail.size())
	var rids: Array = C.RELICS.keys()
	rids.sort_custom(func(a, b) -> bool: return str(C.RELICS[a]["n"]).length() > str(C.RELICS[b]["n"]).length())
	var longest_ids := [rids[0], rids[1]]
	var first_name := str(C.RELICS[longest_ids[0]]["n"])
	var second_name := str(C.RELICS[longest_ids[1]]["n"])
	var target_node = C.findNode(str(avail[0]))
	target_node["type"] = "elite"
	target_node["done"] = false
	target_node["relicOffer"] = longest_ids.duplicate()
	if avail.size() >= 2:
		var n2 = C.findNode(str(avail[1]))
		n2["type"] = "elite"
		n2["done"] = false
		n2["relicOffer"] = [longest_ids[1], longest_ids[0]]

	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			var tag := "map %dx%d@%.2f" % [size.x, size.y, scale]
			root.size = size
			UiScale.set_player(scale)
			ui._rescale()
			ui._rebuild_rail()
			await _frames(6)
			var row_rects: Array[Rect2] = []
			var found_salvage := false
			for row_d in ui._rows:
				var btn: Button = row_d["btn"]
				var br := btn.get_global_rect()
				row_rects.append(br)
				for l in btn.find_children("*", "Label", true, false):
					var lbl := l as Label
					if lbl.text.begins_with("Salvage offer:"):
						found_salvage = true
						check(lbl.text.contains(first_name) and lbl.text.contains(second_name),
							"%s: route salvage line carries both relic names (%s)" % [tag, lbl.text])
						check(lbl.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART and not lbl.clip_text
							and lbl.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING,
							"%s: route salvage line wraps across full width without ellipsis trimming" % tag)
						check(lbl.get_visible_line_count() == lbl.get_line_count(),
							"%s: all wrapped lines of salvage offer are visible (%d of %d)" % [tag, lbl.get_visible_line_count(), lbl.get_line_count()])
						check(br.grow(1.0).encloses(lbl.get_global_rect()),
							"%s: wrapped salvage label stays inside its route button (%s in %s)" % [tag, lbl.get_global_rect(), br])
						var diag: String = OrdersKit.text_issue(lbl.text, str(lbl.get_meta("text_screen", "")), str(lbl.get_meta("text_role", "")),
							lbl.get_theme_font("font"), lbl.get_theme_font_size("font_size"), lbl.size.x)
						check(diag == "", "%s: route salvage passes B3 text_issue budget (%s)" % [tag, diag])
			check(found_salvage, "%s: tested elite salvage route row" % tag)
			for i in row_rects.size():
				for j in range(i + 1, row_rects.size()):
					check(not row_rects[i].grow(-0.5).intersects(row_rects[j]),
						"%s: route rows %d and %d do not collide (%s vs %s)" % [tag, i, j, row_rects[i], row_rects[j]])

	ui.queue_free()
	story.queue_free()
	await _frames(3)


# ---------------------------------------------------------------- 3: Nit #3 (hud.gd Round Banner + 2-line toast vs comms_slot)

func _roster(n: int) -> Array:
	return range(n).map(func(i: int) -> Dictionary: return {
		"id": "p%d" % i, "name": "Unyielding Oath %d" % (i + 1), "cls": "Cruiser", "code": "V15_37",
		"hp": 135, "maxHp": 135, "shMax": 55, "shp": 40, "status": "Up", "sel": i == 0,
		"done": false, "flag": i == 0, "new": false, "danger": 0})


func _feed_hud(h, ship_count: int) -> void:
	h.set_info({"foe_name": "Eclipse", "foe_ships": 4, "heat": 0, "heat_tip": "", "strength": {"now": 14, "start": 20, "breaks": 7}})
	h.set_command("Fire for effect", true)
	h.set_top(2, "Your turn (%d ready)" % ship_count, "Break fleet", "End ship", true, false, false, "Cut the enemy fleet to 7 CP or less.")
	h.set_roster(_roster(ship_count))
	h.set_panel({
		"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true,
		"hp": 135, "maxHp": 135, "sh": [12, 15, 20, 11], "shMax": 40, "shp": 40, "code": "V15_37",
		"sections": [{"label": "PROW", "fraction": 1.0, "lost": false}, {"label": "MID", "fraction": 1.0, "lost": false},
			{"label": "ENG", "fraction": 1.0, "lost": false}],
		"stats": "", "captain": "", "move": [4, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 0, "flags": "",
		"weapons": Deck.with_specs([{"i": 0, "name": "Heavy sear battery", "arc": "P", "kind": "battery", "range": 5, "distance": 4,
			"hit": 82, "why": "", "ready": true, "dmg": 14, "cost": "free", "desc": ""}]),
		"orders": [{"text": "Brace", "act": "brace", "on": true, "tip": ""}, {"text": "Turn left", "act": "rotl", "on": true}]})
	h.set_card({"name": "Unyielding Oath", "buttons": [{"text": "End ship", "act": "end", "on": true, "big": true, "primary": true}]})
	h.set_phase("player", "", -1.0, {})
	h.set_legend("Relay", "", [["Relay (gold hex)", "#ffc759", ""], ["Ion storm", "#2e8ff5", ""], ["Debris", "#dbc48f", ""], ["Asteroids, Wreck", "#f28f3d", ""]])
	h.add_log("Contact: Eclipse. 4 ships on the scanners.", "x")
	h.set_log_preferences(true, false)


func _check_hud_comms_banner_toast() -> void:
	var two_line := "Reinforcements jump in at the far edge of the field next round, and a solar flare will knock every shield offline."
	var undo_line := "Nothing to undo. A move can be taken back only until the ship fires, rams or uses an ability."
	var three_line := "Reinforcements: Ashfall Breaker, Ashfall Breaker, Ashfall Cutter, Ashfall Cutter, Ashfall Hulk, Ashfall Hulk, Ashfall Tender and two wings of strike craft join the enemy line next round."
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			root.size = size
			UiScale.set_player(scale)
			var h = HUD.new()
			root.add_child(h)
			await _frames(3)
			h.comms_still = true
			h.comms.set_process(false)
			for count: int in [10, 12]:
				_feed_hud(h, count)
				h.comms.clear()
				h.comms.enqueue(Comms.Kind.HAIL, {"id": "adm", "name": "Admiral Roderic Vex"},
					"The lane is clear and the guns are warm. Hold formation and stay close now.")
				h.comms._process(0.0)
				for case_i in 6:
					var with_chip := case_i in [2, 4]
					var with_tip := case_i in [3, 4, 5]
					var toast_txt := undo_line if case_i == 5 else (three_line if case_i >= 1 else two_line)
					var tag := "hud %dx%d@%.2f %d-ship case %d" % [size.x, size.y, scale, count, case_i]
					if with_tip:
						h.show_tipcard("t4338", "Tactical notice", "Click an enemy beyond weapon range to plan a burn into range before committing.")
					else:
						h.hide_tipcard()
					h.set_chip("Enemy fleet moving..." if with_chip else "")
					h.banner("Round 2", Color.WHITE, 2.0)
					h.toast(toast_txt)
					await _frames(2)
					var slot: Rect2 = h.ledger.comms_slot
					var br: Rect2 = h.banner_lbl.get_global_rect()
					var tr: Rect2 = h.toast_lbl.get_global_rect()
					var cr: Rect2 = h.comms.get_global_rect()
					var vp := Rect2(Vector2.ZERO, Vector2(size))
					check(slot.has_area() and h.comms.visible, "%s: beside-list comms_slot is active (%s)" % [tag, slot])
					check(tr.has_area() and br.has_area(), "%s: banner and toast are visible" % tag)
					# R2 regression (Opus blocker): narrowed wrapped toast must draw ALL lines with 0 clipped lines.
					check(h.toast_lbl.get_visible_line_count() == h.toast_lbl.get_line_count(),
						"%s: toast draws all wrapped lines (%d of %d, size %s)" % [tag, h.toast_lbl.get_visible_line_count(), h.toast_lbl.get_line_count(), str(h.toast_lbl.size)])
					check(not tr.intersects(slot), "%s: toast clears comms_slot (%s vs %s)" % [tag, tr, slot])
					check(not tr.intersects(cr), "%s: toast clears comms banner (%s vs %s)" % [tag, tr, cr])
					check(not tr.intersects(br), "%s: toast clears Round Banner (%s vs %s)" % [tag, tr, br])
					check(not br.intersects(slot), "%s: Round Banner clears comms_slot (%s vs %s)" % [tag, br, slot])
					check(vp.grow(1.0).encloses(tr) and vp.grow(1.0).encloses(br),
						"%s: banner and toast stay on screen (%s, %s)" % [tag, br, tr])
					# R1 regression (Astra #1 & Opus #3): verify 0.0 px overlap against EVERY ledger blocker, log_r, legend, and tipcard.
					for blk in h.ledger.blockers:
						var blk_r: Rect2 = blk
						if blk_r.has_area():
							check(not tr.intersects(blk_r), "%s: toast clears ledger blocker (%s vs %s)" % [tag, tr, blk_r])
					if h.ledger.log_r.has_area():
						check(not tr.intersects(h.ledger.log_r), "%s: toast clears ledger.log_r (%s vs %s)" % [tag, tr, h.ledger.log_r])
					if h.legend != null and h.legend.visible:
						check(not tr.intersects(h.legend.get_global_rect()), "%s: toast clears terrain legend (%s vs %s)" % [tag, tr, h.legend.get_global_rect()])
					if with_tip and h.tipcard != null and h.tipcard.visible:
						check(not tr.intersects(h.tipcard.get_global_rect()), "%s: toast clears teaching tipcard (%s vs %s)" % [tag, tr, h.tipcard.get_global_rect()])
				# R3 regression (Astra blocker): verify subsequent short toast resets autowrap_mode and
				# custom_minimum_size cleanly while comms, Round 2 banner, tipcard, legend, and ledger.log_r
				# are all still active (before obstacle removal).
				h.toast("Hull braced.")
				await _frames(4)
				var short_tr: Rect2 = h.toast_lbl.get_global_rect()
				check(h.toast_lbl.autowrap_mode == TextServer.AUTOWRAP_OFF and h.toast_lbl.custom_minimum_size.is_equal_approx(Vector2.ZERO)
					and h.toast_lbl.get_visible_line_count() == 1 and h.toast_lbl.get_line_count() == 1,
					"hud %dx%d@%.2f %d-ship: short toast resets wrap state cleanly in crowded layout (mode=%d min=%s)" % [size.x, size.y, scale, count, h.toast_lbl.autowrap_mode, str(h.toast_lbl.custom_minimum_size)])
				check(not short_tr.intersects(h.ledger.comms_slot) and not short_tr.intersects(h.banner_lbl.get_global_rect())
					and (not h.ledger.log_r.has_area() or not short_tr.intersects(h.ledger.log_r))
					and (h.legend == null or not h.legend.visible or not short_tr.intersects(h.legend.get_global_rect()))
					and (h.tipcard == null or not h.tipcard.visible or not short_tr.intersects(h.tipcard.get_global_rect())),
					"hud %dx%d@%.2f %d-ship: short toast clears comms, banner, log_r, legend, and tipcard (%s)" % [size.x, size.y, scale, count, short_tr])
				h.hide_tipcard()
				h.set_chip("")
				h.banner_lbl.text = ""
				h.banner_lbl.modulate.a = 0.0
				h.toast("")
			h.comms.set_process(true)
			h.queue_free()
			await _frames(2)


# ---------------------------------------------------------------- 6: issue 4357

func _check_menu_hides_hover() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var h = HUD.new()
	root.add_child(h)
	await _frames(3)
	_feed_hud(h, 4)
	var foe := {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "hunter": false, "hp": 26.0, "maxHp": 26.0,
		"shp": 9.0, "shMax": 9.0, "hit": 54}
	var hover := func() -> void: h.set_hover_ship(foe, Vector2(960, 420), Rect2(910, 385, 100, 70))
	var shown := func() -> bool: return h.target_card.hover_pill.visible and not h.target_card.hover_data.is_empty()
	var gone := func() -> bool: return not h.target_card.hover_pill.visible and h.target_card.hover_data.is_empty()
	hover.call()
	check(shown.call(), "menu hover: the readout shows with no menu up")
	h.show_menu("Menu", [["Resume", "menu_close"], ["Quit the game", "quit"]])
	check(gone.call(), "menu hover: show_menu clears the readout at once")
	hover.call()
	await _frames(2)
	check(gone.call(), "menu hover: pointer motion while the menu is up brings nothing back")
	h.hide_menu()
	check(gone.call(), "menu hover: closing the menu restores no stale readout")
	hover.call()
	check(shown.call(), "menu hover: the readout works again once the menu closes")

	# The game's own pause menu stands in for the HUD's menu (hold_menu), under the same rule.
	var host := _pause_host()
	var pm = PauseMenu.open(host, {"pause": false, "exits": []})
	await _frames(3)
	h.hold_menu(pm)
	check(gone.call(), "pause menu hover: hold_menu clears the readout at once")
	hover.call()
	check(gone.call(), "pause menu hover: pointer motion while it is up brings nothing back")
	h.hide_menu()
	await _frames(2)
	hover.call()
	check(shown.call(), "pause menu hover: the readout works again once it closes")
	host.queue_free()
	h.queue_free()
	await _frames(2)


# The rail's drawn words inside one ship's row, and that row's hover, found by the ship's name.
func _rail_row(h, ship_name: String) -> Dictionary:
	for hit in h.ledger.hits:
		if str(hit.tip).begins_with(ship_name + "\n"):
			var r: Rect2 = hit.r
			var words := []
			var name_y := -1.0
			for it in h.ledger.items:
				if r.has_point(Vector2(it.x, it.y)):
					words.append(str(it.t))
					if str(it.t) == ship_name:
						name_y = it.y - r.position.y
			return {"words": words, "tip": str(hit.tip), "name_y": name_y}
	return {}


# Issue 4830: a tile on the live strip has no room for a name, so its hover opens with it.
func _tile(h, ship_name: String) -> Dictionary:
	for hit in h.ledger.hits:
		var tip := str(hit.tip).trim_prefix("Flagship\n")
		if tip.begins_with(ship_name + "\n"):
			var r: Rect2 = hit.r
			return {"r": r, "tip": tip, "words": h.ledger.items.filter(func(it): return r.has_point(Vector2(it.x, it.y))).map(func(it): return str(it.t)),
				"ticks": h.ledger.marks.filter(func(m): return m.k == "glyph" and m.id == "check" and r.encloses(m.r)).size()}
	return {}


func _check_fleet_strip_status() -> void:
	for size: Vector2i in SIZES:
		for scale: float in [1.0, 1.3]:
			root.size = size
			UiScale.set_player(scale)
			var h = HUD.new()
			root.add_child(h)
			await _frames(2)
			_feed_hud(h, 3)
			check(h.ledger.range_deck, "strip: the live deck is on")
			var seats := {}
			for trio: Array in [["Up", "Ready", "Done"], ["Acting", "Lost", "Escaped"]]:
				var rows := _roster(3)
				for i in 3:
					rows[i].merge({"name": "Oath %d" % i, "status": trio[i], "done": trio[i] in ["Done", "Lost", "Escaped"]}, true)
				h.set_roster(rows)
				await _frames(2)
				h.ledger.ensure_layout()
				for i in 3:
					var st: String = trio[i]
					var tag := "strip %dx%d@%.2f %s" % [size.x, size.y, scale, st]
					var tile := _tile(h, "Oath %d" % i)
					check(not tile.is_empty(), "%s: the ship has a tile, and its hover opens with its name" % tag)
					if tile.is_empty():
						continue
					seats[tile.r] = true
					check(tile.words == (["Lost"] if st == "Lost" else ["135"]) and tile.ticks == int(st in ["Done", "Escaped"]),
						"%s: a status shows only for an exception, a tick once a ship is done and a word once it is lost (%s, %d ticks)" % [tag, tile.words, tile.ticks])
					check(tile.tip.contains("Cruiser. %s." % st), "%s: the hover still names the state (%s)" % [tag, tile.tip])
					if st != "Lost":
						check(tile.tip.contains("Hull 135 / 135.") and tile.tip.contains("Shield pool 40 / 55."), "%s: the hover keeps its hull and shield (%s)" % [tag, tile.tip])
			check(seats.size() == 3, "strip %dx%d@%.2f: no tile moves when a ship is done (%s)" % [size.x, size.y, scale, seats.keys()])
			h.queue_free()
			await _frames(2)


# The old deck's rail, until D6.
func _check_fleet_rail_status() -> void:
	for size: Vector2i in SIZES:
		for scale: float in [1.0, 1.3]:
			root.size = size
			UiScale.set_player(scale)
			var h = HUD.new()
			root.add_child(h)
			await _frames(2)
			h.ledger.range_deck = false
			_feed_hud(h, 3)
			var name_ys := {}
			for trio: Array in [["Up", "Ready", "Done"], ["Acting", "Lost", "Escaped"]]:
				var rows := _roster(3)
				for i in 3:
					rows[i].name = "Oath %d" % i
					rows[i].status = trio[i]
					rows[i].done = trio[i] in ["Done", "Lost", "Escaped"]
				h.set_roster(rows)
				await _frames(2)
				h.ledger.ensure_layout()
				for i in 3:
					var st: String = trio[i]
					var tag := "rail %dx%d@%.2f %s" % [size.x, size.y, scale, st]
					var row := _rail_row(h, "Oath %d" % i)
					check(not row.is_empty() and row.words.has("Oath %d" % i), "%s: the row is drawn with its name" % tag)
					if row.is_empty():
						continue
					name_ys[row.name_y] = true
					check(row.words.has(st) == (st in ["Done", "Lost", "Escaped"]),
						"%s: a status word prints only for an exception (%s)" % [tag, row.words])
					check(row.tip.contains("Cruiser. %s." % st), "%s: the hover still names the state (%s)" % [tag, row.tip])
					if st != "Lost":
						check(row.words.has("135") and row.tip.contains("Hull 135 / 135.") and row.tip.contains("Shield pool 40 / 55."),
							"%s: the row keeps its hull figure, the hover its hull and shield (%s)" % [tag, row.words])
			check(name_ys.size() == 1, "rail %dx%d@%.2f: names keep one line, so no row shifts when a ship is done (%s)" % [size.x, size.y, scale, name_ys.keys()])
			h.queue_free()
			await _frames(2)


# The New Run page's Flagship flag (issue 4829): over the first ship and clear of it, with the whole fleet in line beside it.
func _check_setup_flagship_tag() -> void:
	var C := Campaign.new()
	var err: String = C.load_tables()
	check(err == "", "setup: campaign tables loaded (%s)" % err)
	if err != "":
		return
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	C.playtest_default = true
	C.META["stats"]["runs"] = 1
	var host := Node.new()
	root.add_child(host)
	var story := Story.new()
	story.name = "Story"
	host.add_child(story)
	story.attach(C, false)
	var ui := CampaignUI.new()
	ui.use_3d_map = false
	host.add_child(ui)
	ui.bind(C)
	C.act("newRunScreen")
	await _frames(3)
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			root.size = size
			UiScale.set_player(scale)
			ui._rescale()
			ui._dirty = true
			await _frames(4)
			for fac in C.RUN_FACTIONS:
				C.act("pickFaction", str(fac))
				await _frames(3)
				var tag := "setup %dx%d@%.2f %s" % [size.x, size.y, scale, fac]
				var well: Control = ui.page_box.find_child("StartingFleet", true, false)
				var flag: Control = well.find_child("FlagshipFlag", true, false) if well != null else null
				var ships: Array = well.find_children("Ship*", "TextureRect", true, false) if well != null else []
				check(flag != null and ships.size() == well.get_meta("roster", []).size(), "%s: the flag and every hull are there" % tag)
				if flag == null or ships.is_empty():
					continue
				var word: Label = flag.find_children("*", "Label", true, false)[0]
				var fr := flag.get_global_rect()
				var first: Rect2 = ships[0].get_global_rect()
				check(ships[0].name == "Ship%d" % well.get_meta("roster", []).find(well.get_meta("flag_hid", "")), "%s: the flagship is the first hull" % tag)
				check(fr.has_area() and first.has_area() and fr.end.y <= first.position.y, "%s: the Flagship flag is clear of the first hull (%s vs %s)" % [tag, fr, first])
				check(absf(fr.get_center().x - first.get_center().x) <= 2.0 and well.get_global_rect().encloses(fr), "%s: it stands over that hull, inside the well" % tag)
				check(word.text == "Flagship" and word.size.x >= word.get_minimum_size().x, "%s: the flag draws its whole word" % tag)
				var edge: float = well.global_position.x
				var fits := true
				var gap := INF
				for s: TextureRect in ships:
					var sr := s.get_global_rect()
					fits = fits and well.get_global_rect().encloses(sr)
					gap = minf(gap, sr.position.x - edge)
					edge = sr.end.x
				check(fits and gap >= 4.0 * ui.k, "%s: every silhouette stands in line with air between (%.1f px)" % [tag, gap])
				var sc: ScrollContainer = ui.page_box.find_children("*", "ScrollContainer", true, false)[0]
				check(sc.get_v_scroll_bar().max_value - sc.size.y <= 1.0, "%s: the desk still fits with no scroll" % tag)
	host.queue_free()
	await _frames(3)


# ---------------------------------------------------------------- 2: Nit #2 (battle.gd mouse-only _confirm clears cmd_armed_t)

func _idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() \
		and b.api.phase == "player" and not b._threat_busy


func _wait_idle(b, ms := 30000) -> void:
	var t0 := Time.get_ticks_msec()
	while not _idle(b) and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	await _frames(4)


func _check_battle_mouse_confirm_clears_cmd() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(b, 60000)
	check(_idle(b), "battle s1 reached player turn")
	if not _idle(b):
		b.queue_free()
		return
	var can_cmd: bool = b.api.has_method("can_command") and b.api.can_command()
	check(can_cmd, "battle s1 starts with Admiral Command available")
	var u: Dictionary = b._sel_unit()
	check(not u.is_empty(), "player ship is selected")

	# Case A: actively armed Command + planned turn -> mouse-only _confirm() clears cmd_armed_t.
	var now := Time.get_ticks_msec() / 1000.0
	b.cmd_armed_t = now
	check(b._command_armed(), "case A: Command is actively armed before mouse _confirm")
	b._rotate(1)
	await _frames(2)
	check(b.plan != null, "case A: turn in place is planned")
	b._confirm()
	await _wait_idle(b, 30000)
	check(b.cmd_armed_t <= -8.0 and not b._command_armed() and not b._command_lapsed(),
		"case A: mouse-only _confirm() cleared actively armed cmd_armed_t (%.2f)" % b.cmd_armed_t)

	# Case B: lapsed Command (> 3.0s ago) + planned move -> mouse-only _confirm() clears cmd_armed_t so Space does not report lapsed.
	if b._usable(b._sel_unit()):
		var reach_keys: Array = b.reach_map.keys()
		var move_key := ""
		var cur_k: String = b.board.key(int(b._sel_unit()["q"]), int(b._sel_unit()["r"]))
		for rk in reach_keys:
			if str(rk) != cur_k:
				move_key = str(rk)
				break
		if move_key != "":
			b.cmd_armed_t = Time.get_ticks_msec() / 1000.0 - 5.0
			check(b._command_lapsed(), "case B: Command is lapsed before mouse _confirm")
			b.plan = b._hover_state(move_key)
			b.plan_k = move_key
			b._confirm()
			await _wait_idle(b, 30000)
			check(b.cmd_armed_t <= -8.0 and not b._command_lapsed(),
				"case B: mouse-only _confirm() cleared lapsed cmd_armed_t (%.2f)" % b.cmd_armed_t)
			# Next Space must NOT trigger the stale "not given in time" toast.
			b.hud.toast("")
			b.handed_t = -9.0
			b._on_smart_space()
			await _frames(3)
			check(not b.hud.toast_lbl.text.contains("not given in time"),
				"case B: subsequent Space does not show stale lapsed Command toast (%s)" % b.hud.toast_lbl.text)
		else:
			check(false, "case B: found a reachable hex to test mouse _confirm")
	else:
		check(false, "case B: selected ship still usable after turn in place")

	b.queue_free()
	await _frames(4)
