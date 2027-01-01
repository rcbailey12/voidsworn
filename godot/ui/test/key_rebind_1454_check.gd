extends SceneTree
# Issue 1454 KEY-1: headless verification of real mouse-and-keyboard key rebinding.
# Verifies:
#   1. All 33 canonical InputMap actions match exact defaults with zero collisions.
#   2. Rebinding camera pan/orbit/zoom actions updates InputMap and drives camera_rig.gd under new keys (old keys stop).
#   3. Rebinding battle orders, tactical overlays and battle log updates battle.gd input routing, HUD keycaps,
#      keys_text() and the in-battle pause menu (and opens/closes the in-battle Key bindings drawer cleanly).
#   4. Title Settings -> Key bindings -> Configure opens the real KeyBindingsDrawer (not How to play) at 1920x1080
#      Normal (1.0) and Larger (1.3) with zero overlapping controls and >= 17 px text floor.
#   5. Interactive listen mode: Escape cancels without rebinding Escape or closing the drawer, modifiers are ignored,
#      conflicts swap cleanly with status feedback, single-action reset and Reset defaults restore exact defaults,
#      and Escape when not listening closes only the drawer.
#   6. Isolated temp-path save/load round-trip persists overrides cleanly, ignores unknown/invalid/reserved entries,
#      and recovers cleanly from corrupt JSON with ZERO writes to real user://.
# Run: godot --headless --path godot --script res://ui/test/key_rebind_1454_check.gd

const PlayerSettings := preload("res://main/player_settings.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const KeyBindingsDrawer := preload("res://ui/theme/key_bindings_drawer.gd")
const Title := preload("res://main/title.gd")
const CamRig := preload("res://render/camera_rig.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const UiScale := preload("res://ui/ui_scale.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const BL := preload("res://world/board_look.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")

var fails := 0


class MockMain extends Node:
	var settings := {
		"volume": 0.8, "sound": true, "reduce_flashing": false, "shake": 1.0,
		"speed": 1.0, "tips": true, "fullscreen": false, "quality": "low",
		"ai": "standard", "follow": true, "music": true, "music_volume": 0.7,
		"effects_volume": 1.0, "tactical_volume": 1.0, "cine": "key",
		"brisk_camera": false, "movement": "cinematic", "taa": false,
		"ui_scale": 1.0, "reduce_motion": true, "nebula_wake_on": true,
		"battle_deck_collapsed": false, "render_scale": 1.0, "fps_cap": 0.0,
		"vsync": true, "battle_aa": "default", "world_bc7": false, "colorblind": false,
	}
	var saves := 0
	var runs: Array = []

	func has_campaign() -> bool:
		return true

	func campaign_has_save() -> bool:
		return false

	func save_settings() -> void:
		saves += 1
		UiScale.set_player(float(settings.get("ui_scale", 1.0)))

	func apply_volumes() -> void:
		pass

	func new_run(opts := {}) -> void:
		runs.append(opts)

	func quick_battle_from_title() -> void:
		pass

	func quit_clean(_code := 0, _route := "menu") -> void:
		pass


class SafeTitle extends Title:
	func _save_summary() -> Dictionary:
		return {"has_run": false, "brokenRun": false, "preview": "", "used_backup": false, "playtest": true}


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _push_key(code: int, pressed := true, physical := false) -> void:
	var e := InputEventKey.new()
	if physical:
		e.physical_keycode = code as Key
	else:
		e.keycode = code as Key
		e.physical_keycode = code as Key
	e.pressed = pressed
	root.push_input(e)


func _tap_key(code: int) -> void:
	_push_key(code, true)
	await _frames(2)
	_push_key(code, false)
	await _frames(2)


func _hold_key(code: int, down: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code as Key
	e.physical_keycode = code as Key
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	KeyBindings.reset_all()
	_check_defaults()
	_check_smart_space()
	await _check_camera_rebinding()
	await _check_battle_rebinding()
	await _check_title_drawer_and_layout()
	_check_persistence_temp_file()
	KeyBindings.reset_all()
	UiScale.set_player(1.0)
	print("KEY_REBIND_1454 fails=%d" % fails)
	quit(1 if fails else 0)


func _check_defaults() -> void:
	KeyBindings.reset_all()
	var specs := KeyBindings.all_specs()
	_check(specs.size() == 33, "33 canonical rebindable actions registered (got %d)" % specs.size())
	var expected := {
		&"vs_confirm": KEY_ENTER,
		&"vs_end_ship": KEY_G,
		&"vs_next_ship": KEY_TAB,
		&"vs_undo": KEY_BACKSPACE,
		&"vs_turn_left": KEY_Q,
		&"vs_turn_right": KEY_E,
		&"vs_brace": KEY_B,
		&"vs_ability": KEY_H,
		&"vs_ram": KEY_X,
		&"vs_command": KEY_C,
		&"vs_weapon_1": KEY_1,
		&"vs_weapon_2": KEY_2,
		&"vs_weapon_3": KEY_3,
		&"vs_weapon_4": KEY_4,
		&"vs_weapon_5": KEY_5,
		&"vs_weapon_6": KEY_6,
		&"vs_cam_up": KEY_W,
		&"vs_cam_down": KEY_S,
		&"vs_cam_left": KEY_A,
		&"vs_cam_right": KEY_D,
		&"vs_cam_orbit_left": KEY_BRACKETLEFT,
		&"vs_cam_orbit_right": KEY_BRACKETRIGHT,
		&"vs_cam_zoom_in": KEY_EQUAL,
		&"vs_cam_zoom_out": KEY_MINUS,
		&"vs_cam_topdown": KEY_T,
		&"vs_cam_focus": KEY_F,
		&"vs_cam_reset": KEY_HOME,
		&"vs_cam_skip": KEY_K,
		&"vs_threat_map": KEY_R,
		&"vs_firing_arcs": KEY_V,
		&"vs_tactical_grid": KEY_Z,
		&"vs_battle_log": KEY_L,
		&"vs_cinematic_mode": KEY_U,
	}
	var seen := {}
	var all_ok := true
	for act in expected:
		var got := KeyBindings.current_key(act)
		if got != int(expected[act]) or not InputMap.has_action(act) or seen.has(got):
			all_ok = false
		seen[got] = true
	_check(all_ok and seen.size() == 33 and seen.size() == specs.size() and not KeyBindings.has_custom_bindings(),
		"all 33 default bindings match expected keys with zero collisions")
	# Keypad Enter works alongside Enter when vs_confirm is default.
	var kp_enter := InputEventKey.new()
	kp_enter.keycode = KEY_KP_ENTER
	kp_enter.pressed = true
	_check(kp_enter.is_action_pressed(&"vs_confirm", false, false),
		"default vs_confirm accepts KP_ENTER alongside Enter")
	_check(not KeyBindings.is_bindable_key(KEY_ESCAPE) and not KeyBindings.is_bindable_key(KEY_SHIFT),
		"Escape and modifier keys are rejected as bindable targets")
	var f9_res := KeyBindings.set_binding(&"vs_brace", KEY_F9)
	_check(not KeyBindings.is_bindable_key(KEY_F9) and not bool(f9_res.get("ok", true)) and KeyBindings.current_key(&"vs_brace") == KEY_B,
		"F9 is reserved for Playtest Notes and rejected by is_bindable_key and set_binding")

	# Blocker 2: rebinding another action with KP_ENTER moves the KP_ENTER alias to that action and drops it from vs_confirm.
	KeyBindings.set_binding(&"vs_threat_map", KEY_KP_ENTER)
	var kp_ev := InputEventKey.new()
	kp_ev.keycode = KEY_KP_ENTER
	kp_ev.physical_keycode = KEY_KP_ENTER
	kp_ev.pressed = true
	_check(KeyBindings.current_key(&"vs_threat_map") == KEY_ENTER
		and KeyBindings.current_key(&"vs_confirm") == KEY_R
		and kp_ev.is_action_pressed(&"vs_threat_map", false, false)
		and not kp_ev.is_action_pressed(&"vs_confirm", false, false),
		"binding vs_threat_map with KP_ENTER assigns KP_ENTER alias to vs_threat_map and drops it from vs_confirm")
	KeyBindings.reset_all()

	# Cache sentinel: erasing vs_confirm from InputMap triggers automatic recovery on next lookup.
	InputMap.erase_action(&"vs_confirm")
	_check(KeyBindings.current_key(&"vs_confirm") == KEY_ENTER and InputMap.has_action(&"vs_confirm"),
		"KeyBindings recovers cleanly if InputMap action is erased externally")


# Issue 4320 (R593): Space confirms or ends the ship and End ship has its own key, G. Saves from before keep their keys.
func _check_smart_space() -> void:
	var cases := [
		["no save", {}, KEY_G, KEY_R, true],
		["an unrelated change", {"vs_brace": "N"}, KEY_G, KEY_R, true],
		["G already on another order", {"vs_threat_map": "G"}, KEY_SPACE, KEY_G, true],
		["Space swapped to another order", {"vs_threat_map": "Space", "vs_end_ship": "R"}, KEY_R, KEY_SPACE, false],
		["End ship on a key of its own", {"vs_end_ship": "J"}, KEY_J, KEY_R, true],
		["End ship put back on Space", {"vs_end_ship": "Space"}, KEY_SPACE, KEY_R, true]]
	for case: Array in cases:
		var kept := KeyBindings.apply(case[1])
		var keys := KeyBindings.resolve_map(case[1]).values()
		_check(KeyBindings.current_key(&"vs_end_ship") == case[2] and KeyBindings.current_key(&"vs_threat_map") == case[3],
			"a save with %s: End ship is on %s" % [case[0], KeyBindings.key_label(&"vs_end_ship")])
		_check(KeyBindings.space_is_smart() == case[4], "a save with %s: Space %s" % [case[0], "confirms or ends the ship" if case[4] else "belongs to that order alone"])
		_check(keys.all(func(k): return keys.count(k) == 1), "a save with %s: no key does two things" % case[0])
		_check(KeyBindings.resolve_map(kept) == KeyBindings.resolve_map(case[1]), "a save with %s: it reads back the same" % case[0])
	# Issue 4407: U was free until Cinematic view took it. A save that already gave U to an order keeps it there.
	for held: Dictionary in [{"vs_cam_orbit_left": "U"}, {"vs_brace": "U"}, {"vs_threat_map": "U", "vs_brace": "R"}]:
		KeyBindings.apply(held)
		var keys := KeyBindings.resolve_map(held).values()
		_check(held.keys().all(func(act): return KeyBindings.key_label(StringName(act)) == held[act]) and keys.all(func(k): return keys.count(k) == 1)
			and KeyBindings.current_key(&"vs_cinematic_mode") != KEY_U, "a save with %s keeps it, and Cinematic view moves to %s" % [str(held), KeyBindings.key_label(&"vs_cinematic_mode")])
	KeyBindings.reset_all()
	_check(KeyBindings.confirm_keys() == "Enter or Space" and KeyBindings.end_ship_keys() == "Space or G", "the hovers name both keys (%s, %s)" % [KeyBindings.confirm_keys(), KeyBindings.end_ship_keys()])
	KeyBindings.set_binding(&"vs_threat_map", KEY_SPACE)
	_check(KeyBindings.confirm_keys() == "Enter" and KeyBindings.end_ship_keys() == "G", "with Space bound elsewhere they name one each (%s, %s)" % [KeyBindings.confirm_keys(), KeyBindings.end_ship_keys()])
	KeyBindings.reset_all()


func _check_camera_rebinding() -> void:
	KeyBindings.reset_all()
	var cam := CamRig.new()
	root.add_child(cam)
	await _frames(2)

	# Default W pans up; I does not.
	_hold_key(KEY_W, true)
	var pan_def := CamRig.keyboard_pan(root)
	_hold_key(KEY_W, false)
	_hold_key(KEY_I, true)
	var pan_i_before := CamRig.keyboard_pan(root)
	_hold_key(KEY_I, false)
	_check(pan_def.y > 0.5 and pan_i_before == Vector2.ZERO,
		"camera pan responds to default W and ignores unbound I")

	# Rebind pan up -> I, orbit left -> U, zoom in -> O.
	KeyBindings.set_binding(&"vs_cam_up", KEY_I)
	KeyBindings.set_binding(&"vs_cam_orbit_left", KEY_U)
	KeyBindings.set_binding(&"vs_cam_zoom_in", KEY_O)

	# Old W no longer pans and is_pan_key(W) is false.
	var ev_w := InputEventKey.new()
	ev_w.keycode = KEY_W
	ev_w.physical_keycode = KEY_W
	var ev_i := InputEventKey.new()
	ev_i.keycode = KEY_I
	ev_i.physical_keycode = KEY_I
	_hold_key(KEY_W, true)
	var pan_w_after := CamRig.keyboard_pan(root)
	_hold_key(KEY_W, false)
	_check(pan_w_after == Vector2.ZERO and not CamRig.is_pan_key(ev_w) and CamRig.is_pan_key(ev_i),
		"old W stops panning after rebind and is_pan_key follows the live InputMap binding")

	# New I pans camera target t.
	var t0 := cam.t
	_hold_key(KEY_I, true)
	var pan_i_after := CamRig.keyboard_pan(root)
	cam._process(0.1)
	_hold_key(KEY_I, false)
	_check(pan_i_after.y > 0.5 and cam.t.distance_to(t0) > 0.1,
		"rebound pan up (I) moves camera target t via InputMap")

	# New U orbits camera azimuth a; old '[' stops orbiting.
	_hold_key(KEY_BRACKETLEFT, true)
	var orb_old := CamRig.keyboard_orbit(root)
	_hold_key(KEY_BRACKETLEFT, false)
	var a0 := cam.a
	_hold_key(KEY_U, true)
	var orb_new := CamRig.keyboard_orbit(root)
	cam._process(0.1)
	_hold_key(KEY_U, false)
	_check(orb_old == 0.0 and orb_new < -0.5 and absf(cam.a - a0) > 0.01,
		"rebound orbit left (U) rotates camera azimuth a while old [ stops")

	# New O zooms in (reduces r); old '=' stops zooming.
	_hold_key(KEY_EQUAL, true)
	var zm_old := CamRig.keyboard_zoom(root)
	_hold_key(KEY_EQUAL, false)
	var r0 := cam.r
	_hold_key(KEY_O, true)
	var zm_new := CamRig.keyboard_zoom(root)
	cam._process(0.1)
	_hold_key(KEY_O, false)
	_check(zm_old == 0.0 and zm_new < -0.5 and cam.r < r0 - 0.5,
		"rebound zoom in (O) pulls camera r closer while old = stops")

	# Blocker 1 regression: idle CamRig.keyboard_pan over 200 iterations stays well under 100 us/call (no ms-level InputMap scan).
	KeyBindings.reset_all()
	var _warm := CamRig.keyboard_pan(root)
	var bench_n := 200
	var bench_t0 := Time.get_ticks_usec()
	for _bi in bench_n:
		CamRig.keyboard_pan(root)
	var avg_us := float(Time.get_ticks_usec() - bench_t0) / float(bench_n)
	_check(avg_us < 100.0,
		"idle CamRig.keyboard_pan averages %.2f us/call over %d iterations (< 100.0 us)" % [avg_us, bench_n])

	# Blocker 3 regression: AZERTY-style logical/physical mismatch (vs_cam_up=Z, vs_tactical_grid=W).
	KeyBindings.set_binding(&"vs_cam_up", KEY_Z)
	var az_w := InputEventKey.new()
	az_w.keycode = KEY_W
	az_w.physical_keycode = KEY_Z
	az_w.pressed = true
	var az_z := InputEventKey.new()
	az_z.keycode = KEY_Z
	az_z.physical_keycode = KEY_W
	az_z.pressed = true
	_check(KeyBindings.current_key(&"vs_cam_up") == KEY_Z and KeyBindings.current_key(&"vs_tactical_grid") == KEY_W
		and not CamRig.is_pan_key(az_w) and CamRig.is_pan_key(az_z)
		and KeyBindings.match_pressed(az_w, KeyBindings.BATTLE_ORDER_ACTIONS) == &"vs_tactical_grid"
		and KeyBindings.match_pressed(az_z, KeyBindings.BATTLE_ORDER_ACTIONS) == &"",
		"AZERTY logical W / physical Z resolves solely to vs_tactical_grid and never matches vs_cam_up")

	cam.queue_free()
	await _frames(2)
	KeyBindings.reset_all()


func _idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() \
		and b.api.phase == "player" and not b._threat_busy


func _wait_idle(b, ms := 120000) -> void:
	var t0 := Time.get_ticks_msec()
	while not _idle(b) and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	await _frames(8)


func _check_battle_rebinding() -> void:
	KeyBindings.reset_all()
	BL.set_look("cine", false)
	BL.tactical = false
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(b)
	if not _idle(b):
		_check(false, "battle reached player turn")
		b.queue_free()
		await _frames(3)
		return
	var ship := ""
	for u in b.V["units"]:
		if u["side"] == "player" and not u["dead"] and not u["activated"] and not u["squadron"]:
			ship = str(u["id"])
			break
	b.select(ship, "roster")
	await _wait_idle(b)

	# Rebind Brace -> N, Threat map -> M, Firing arcs -> J, Tactical grid -> P, Battle log -> Y.
	KeyBindings.set_binding(&"vs_brace", KEY_N)
	KeyBindings.set_binding(&"vs_threat_map", KEY_M)
	KeyBindings.set_binding(&"vs_firing_arcs", KEY_J)
	KeyBindings.set_binding(&"vs_tactical_grid", KEY_P)
	KeyBindings.set_binding(&"vs_battle_log", KEY_Y)
	b._refresh_ui()
	await _frames(3)

	# Dynamic HUD labels and keys_text reflect live bindings.
	var kt: String = b.hud.keys_text(false)
	_check(kt.contains("[b]N[/b] brace") and kt.contains("[b]M[/b] threat map")
		and kt.contains("[b]J[/b] firing arcs") and kt.contains("[b]P[/b] tactical grid")
		and kt.contains("[b]Y[/b] full log"),
		"HUD keys_text updates dynamically to show rebound battle shortcuts")
	var orders: Array = b.hud.ledger._collect_orders(b.hud.ledger._action())
	var brace_order := {}
	for o in orders:
		if str(o.get("act", "")) == "brace":
			brace_order = o
			break
	_check(str(brace_order.get("key", "")) == "N",
		"battle HUD ledger Brace keycap updates dynamically to N (got %s)" % str(brace_order.get("key", "")))

	# Blocker 4 regression: queue a ship plan in battle, open Pause -> Controls -> Key bindings,
	# assert modal guard blocks queued-order replay and camera keyboard, then close back to battle with plan intact.
	var move_opts: Array = b.api.reach(ship).filter(func(st): return int(st.get("cost", 0)) > 0)
	var queued_plan := {}
	if not move_opts.is_empty():
		queued_plan = move_opts[0]
		b.plan = queued_plan
		b.plan_k = b.board.key(int(queued_plan["q"]), int(queued_plan["r"]))
		b._refresh_ui()
		await _frames(2)
	var queued_plan_k: String = b.plan_k
	var threat_replay_ran := [false]
	b._threat_inputs.append(func() -> void: threat_replay_ran[0] = true)

	# In-battle pause menu reflects rebound grid key, and Controls -> Key bindings opens real KeyBindingsDrawer.
	b._open_menu()
	await _frames(4)
	var controls_btn: Button = null
	var grid_btn: Button = null
	for btn in b.hud.menu.find_children("*", "Button", true, false):
		var bt := btn as Button
		if bt.text == "Controls":
			controls_btn = bt
		elif bt.text.begins_with("Tactical grid"):
			grid_btn = bt
	_check(grid_btn != null and grid_btn.text == "Tactical grid: off" and controls_btn != null,
		"in-battle pause menu shows the grid switch with no key on it, and the Controls entry")
	if controls_btn != null:
		controls_btn.pressed.emit()
		await _frames(4)
		var kb_btn: Button = null
		if b.hud.menu != null:
			for btn in b.hud.menu.find_children("*", "Button", true, false):
				var bt := btn as Button
				if bt.text == "Key bindings":
					kb_btn = bt
		_check(kb_btn != null, "in-battle Controls sub-menu exposes Key bindings entry")
		if kb_btn != null:
			kb_btn.pressed.emit()
			await _frames(4)
			_check(b.hud.is_key_bindings_open() and b.hud.menu == null and b._battle_modal_open()
				and not b.cam.keyboard_enabled and not threat_replay_ran[0],
				"in-battle Controls -> Key bindings sets _battle_modal_open(), holds queued _threat_inputs and disables camera keys")
			await _tap_key(KEY_ESCAPE)
			await _frames(4)
			_check(not b.hud.is_key_bindings_open() and b.hud.menu != null and not threat_replay_ran[0],
				"Esc closes in-battle KeyBindingsDrawer back to the Controls menu")
	b._threat_inputs.clear()
	b.hud.hide_menu()
	# Issue 4328: on a loaded PC a threat worker or a playback can outlast four frames, and the HUD is only current after it.
	await _wait_idle(b)
	_check(_idle(b), "the battle is ready again after the menu and Key bindings close")
	_check(not queued_plan.is_empty() and b.plan != null and b.plan_k == queued_plan_k
		and int(b.plan.get("q", -999)) == int(queued_plan.get("q", -998))
		and int(b.plan.get("r", -999)) == int(queued_plan.get("r", -998)),
		"queued ship plan survives Pause -> Controls -> Key bindings -> close back to battle intact")

	# Blocker 5 regression: rebinding Turn left -> I updates live plan prompt (I/E, never Q/E), weapon arc_tip and log close tooltip.
	KeyBindings.set_binding(&"vs_turn_left", KEY_I)
	b._refresh_ui()
	await _frames(2)
	var move_hint: String = str(b._plan_text(ship).get("hint", ""))
	b._plan_clear()
	# A turn given while the threat worker runs is only queued, so there would be no plan to read yet: wait for the worker.
	await _wait_idle(b)
	if b.sel != ship:
		b.select(ship, "roster")
		await _wait_idle(b)
	_check(_idle(b) and b._can_act() and b.sel == ship, "the ship is up and ready before it plans a turn with the new key")
	b.hover = Vector2i(99999, 99999)
	b._rotate(1)
	b._refresh_ui()
	await _frames(2)
	var turn_hint: String = str(b._plan_text(ship).get("hint", ""))
	b._plan_clear()
	var panel_info: Dictionary = b._panel_info()
	var arc_tip: String = str(panel_info.get("weapons", [{}])[0].get("arc_tip", ""))
	_check(move_hint.contains("I/E") and not move_hint.contains("Q/E")
		and turn_hint.contains("I/E") and not turn_hint.contains("Q/E")
		and arc_tip.contains("I / E") and not arc_tip.contains("Q / E")
		and b.hud._log_close_btn.tooltip_text.contains("(Y)"),
		"live plan prompt, weapon arc tip and full log close tooltip update dynamically for rebound keys (move=%s turn=%s log_tip=%s)" % [
			str(move_hint.contains("I/E")), str(turn_hint.contains("I/E")), b.hud._log_close_btn.tooltip_text])
	KeyBindings.set_binding(&"vs_turn_left", KEY_Q)
	b._refresh_ui()
	await _frames(2)

	# Old keys must NOT trigger actions.
	var th0: bool = b.threat_on
	var ar0: bool = b.arcs_on
	var gr0: bool = BL.tactical
	var lg0: bool = b.hud.log_open
	var br0: bool = bool(b.VU[ship].get("braced", false))
	for old_code in [KEY_R, KEY_V, KEY_Z, KEY_L, KEY_B]:
		await _tap_key(old_code)
	_check(b.threat_on == th0 and b.arcs_on == ar0 and BL.tactical == gr0
		and b.hud.log_open == lg0 and bool(b.VU[ship].get("braced", false)) == br0,
		"old keys R/V/Z/L/B do nothing after rebinding in live battle.gd")

	# New keys MUST trigger actions through InputMap.
	await _tap_key(KEY_M)
	_check(b.threat_on != th0, "rebound Threat map key (M) toggles threat_on in live battle")
	await _tap_key(KEY_J)
	_check(b.arcs_on != ar0, "rebound Firing arcs key (J) toggles arcs_on in live battle")
	await _tap_key(KEY_P)
	_check(BL.tactical != gr0, "rebound Tactical grid key (P) toggles tactical grid in live battle")
	BL.tactical = false
	b.board.apply_look(false)
	_check(b.board.show_grid and b._ov["ov_grid"], "the grid key leaves the Tactical Grid switch on")

	# Issue 4407: Cinematic view is the 33rd key, and it moves to a new key like any other.
	_check(kt.contains("[b]U[/b] Cinematic view"), "HUD keys_text names the Cinematic view key")
	await _tap_key(KEY_U)
	_check(b._cinematic_mode and b.hud.cinematic and b.hud.toast_lbl.text == "Cinematic view on (U to restore)", "U hides the HUD in live battle (%s)" % b.hud.toast_lbl.text)
	await _tap_key(KEY_U)
	_check(not b._cinematic_mode and not b.hud.cinematic and b.hud.ledger.modulate.a == 1.0, "U again brings the HUD back")
	KeyBindings.set_binding(&"vs_cinematic_mode", KEY_O)
	await _tap_key(KEY_U)
	_check(not b._cinematic_mode, "the old Cinematic view key does nothing after rebinding")
	await _tap_key(KEY_O)
	_check(b._cinematic_mode and b.hud.toast_lbl.text == "Cinematic view on (O to restore)", "the rebound key (O) turns it on, and the message names it (%s)" % b.hud.toast_lbl.text)
	await _tap_key(KEY_ESCAPE)
	_check(not b._cinematic_mode and b.hud.menu == null, "Escape leaves Cinematic view and opens no menu")
	var grid_was: bool = BL.tactical
	await _tap_key(KEY_Z)
	_check(BL.tactical == grid_was, "after Cinematic view the old grid key (Z) still does nothing: the board never listens for itself")
	await _tap_key(KEY_P)
	_check(BL.tactical != grid_was, "after Cinematic view the rebound grid key (P) moves the grid once")
	BL.tactical = false
	b.board.apply_look(false)

	# Blocker 2 live battle regression: rebind Threat map via KP_ENTER and verify KP_ENTER triggers Threat map, not Confirm.
	KeyBindings.set_binding(&"vs_threat_map", KEY_KP_ENTER)
	b._refresh_ui()
	await _frames(2)
	var th_kp0: bool = b.threat_on
	b.hud.toast("")
	await _tap_key(KEY_KP_ENTER)
	_check(b.threat_on != th_kp0 and not b.hud.toast_lbl.text.begins_with("Nothing planned"),
		"live battle dispatches KP_ENTER to rebound vs_threat_map and never to vs_confirm")
	b.threat_on = false
	KeyBindings.reset_all()
	b._refresh_ui()
	await _frames(2)

	# Blocker 3 live battle regression: rebind Pan up -> Z (swapping Tactical grid -> W), send AZERTY logical W / physical Z.
	KeyBindings.set_binding(&"vs_cam_up", KEY_Z)
	BL.tactical = false
	b.board.apply_look(false)
	var cam_t_az: Vector3 = b.cam.t
	var az_down := InputEventKey.new()
	az_down.keycode = KEY_W
	az_down.physical_keycode = KEY_Z
	az_down.pressed = true
	var az_up := InputEventKey.new()
	az_up.keycode = KEY_W
	az_up.physical_keycode = KEY_Z
	az_up.pressed = false
	root.push_input(az_down)
	await _frames(2)
	root.push_input(az_up)
	await _frames(2)
	_check(BL.tactical and b.cam.t.distance_to(cam_t_az) < 0.001,
		"live battle toggles Tactical grid on AZERTY logical W / physical Z without panning camera")
	BL.tactical = false
	b.board.apply_look(false)

	# Opus note 3 polish: vs_tactical_grid still toggles during the ended victory beat (before endcard).
	b.ended = true
	root.push_input(az_down)
	await _frames(2)
	root.push_input(az_up)
	await _frames(2)
	_check(BL.tactical, "vs_tactical_grid still toggles during the ended victory beat before endcard")
	BL.tactical = false
	b.board.apply_look(false)
	b.ended = false
	KeyBindings.reset_all()
	KeyBindings.set_binding(&"vs_brace", KEY_N)
	KeyBindings.set_binding(&"vs_battle_log", KEY_Y)
	b._refresh_ui()
	await _frames(2)

	await _tap_key(KEY_Y)
	_check(b.hud.log_open, "rebound Battle log key (Y) opens full battle log")
	await _tap_key(KEY_ESCAPE)
	_check(not b.hud.log_open and b.hud.menu == null, "Escape still dismisses battle log first")
	await _wait_idle(b, 20000)
	await _tap_key(KEY_N)
	var deadline := Time.get_ticks_msec() + 15000
	while not bool(b.api.unit(ship).get("braced", false)) and Time.get_ticks_msec() < deadline:
		await process_frame
	var braced_now: bool = bool(b.api.unit(ship).get("braced", false))
	_check(braced_now, "rebound Brace key (N) executes Brace order in live battle (sel=%s opening=%s busy=%s threat=%s)" % [
		b.sel, str(b.opening), str(b.busy), str(b._threat_busy)
	])

	b.queue_free()
	await _frames(4)
	KeyBindings.reset_all()


func _check_no_drawer_overlaps(drawer: Control, scale_name: String) -> void:
	var vs := root.get_visible_rect().size
	var screen := Rect2(Vector2.ZERO, vs).grow(1.0)
	var pr: Rect2 = drawer.panel.get_global_rect()
	_check(screen.encloses(pr) and drawer.panel.get_meta("t3_style", &"") == T3.UTILITY,
		"%s KeyBindingsDrawer sits inside 1920x1080 in the Tier 3 utility frame (%s)" % [scale_name, str(pr)])
	var footer_btns: Array[Button] = [drawer.back_button(), drawer.reset_all_button(), drawer.done_button()]
	var footer_ok := true
	for i in footer_btns.size():
		var bi := footer_btns[i]
		if bi == null or not screen.encloses(bi.get_global_rect()):
			footer_ok = false
			continue
		for j in range(i + 1, footer_btns.size()):
			var bj := footer_btns[j]
			if bj != null and bi.get_global_rect().intersects(bj.get_global_rect()):
				footer_ok = false
	_check(footer_ok, "%s drawer footer buttons (Esc Back, Reset defaults, Done) stay on screen with zero overlap" % scale_name)

	# Check status label does not intersect scroll or footer.
	var st_r: Rect2 = drawer.status_lbl.get_global_rect()
	var sc_r: Rect2 = drawer.scroll.get_global_rect()
	_check(not st_r.intersects(sc_r) and sc_r.end.y <= drawer.done_button().get_global_rect().position.y + 1.0,
		"%s drawer header/status, scroll list and footer do not overlap" % scale_name)

	# Check every row's label, bind button and reset button have zero overlaps and >= 17 px font size.
	var row_overlap := 0
	var font_floor_bad := 0
	var row_count := 0
	var min_font_px := int(floor(17.0 * UiScale.k_for(vs)))
	for fr in drawer.panel.find_children("KeyRow_*", "PanelContainer", true, false):
		row_count += 1
		var h: HBoxContainer = fr.get_meta("row")
		var lbl := h.get_child(0) as Label
		var bind_b := h.get_child(1) as Button
		var rst_b := h.get_child(2) as Button
		var lr := lbl.get_global_rect()
		var br := bind_b.get_global_rect()
		var rr := rst_b.get_global_rect()
		if lr.intersects(br) or br.intersects(rr) or lr.intersects(rr):
			row_overlap += 1
		if lr.size.x < 40.0 or br.size.x < 40.0 or rr.size.x < 30.0:
			row_overlap += 1
		for c in [lbl, bind_b, rst_b]:
			if c.get_theme_font_size("font_size") < min_font_px:
				font_floor_bad += 1
	_check(row_count == 33 and row_overlap == 0 and font_floor_bad == 0,
		"%s all %d keybinding rows have zero control overlaps and hold the 17 px floor (overlaps=%d font_bad=%d)" % [scale_name, row_count, row_overlap, font_floor_bad])

	# Issue 5369: dynamic bind button width fits "Press key...", "Backspace" and "PageDown" plus button margins without clipping.
	var sample_btn: Button = drawer.bind_button(&"vs_brace")
	if sample_btn != null:
		var bw: float = sample_btn.get_global_rect().size.x
		var font_b: Font = sample_btn.get_theme_font("font")
		var fs_b: int = sample_btn.get_theme_font_size("font_size")
		var sb_b: StyleBox = sample_btn.get_theme_stylebox("normal")
		var pad_b: float = (sb_b.content_margin_left + sb_b.content_margin_right) if sb_b != null else 0.0
		var need_w := 0.0
		for txt in ["Press key...", "Backspace", "PageDown"]:
			need_w = maxf(need_w, font_b.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs_b).x + pad_b)
		_check(bw >= need_w and bw >= floor(KeyBindingsDrawer.BIND_BTN_W * float(drawer.get("k"))),
			"%s bind button width %.1f fits Press key.../Backspace/PageDown (need %.1f)" % [scale_name, bw, need_w])


func _check_title_drawer_and_layout() -> void:
	KeyBindings.reset_all()
	var m := MockMain.new()
	root.add_child(m)
	for scale_pair in [[1.0, "Normal 1.0"], [1.3, "Larger 1.3"]]:
		var sc: float = scale_pair[0]
		var tag: String = scale_pair[1]
		m.settings["ui_scale"] = sc
		UiScale.set_player(sc)
		var t := SafeTitle.new()
		t.main = m
		root.add_child(t)
		await _frames(4)
		t._settings()
		await _frames(5)
		var kb_nav: Button = null
		for c in t.settings_panel.find_children("*", "Button", true, false):
			if c.get_meta("setting_key", "") == "key_bindings":
				kb_nav = c as Button
		_check(kb_nav != null and kb_nav.text == "Configure",
			"%s Settings -> Key bindings shows Configure" % tag)
		m.runs.clear()
		if kb_nav != null:
			kb_nav.pressed.emit()
		await _frames(5)
		var drawer: Control = t.key_bindings_drawer
		_check(drawer != null and is_instance_valid(drawer) and m.runs.is_empty(),
			"%s Settings -> Key bindings -> Configure opens KeyBindingsDrawer (not How to play)" % tag)
		if drawer != null:
			_check_no_drawer_overlaps(drawer, tag)
			if is_equal_approx(sc, 1.0):
				await _check_interactive_rebind_flow(t, m, drawer)
		t._close_settings()
		t.queue_free()
		await _frames(3)
	# Polish check: drawer clamps k <= 0 cleanly and handles immediate free before deferred focus without errors.
	var tiny_host := Control.new()
	root.add_child(tiny_host)
	var d_clamp := KeyBindingsDrawer.open(tiny_host, 0.0, true, false)
	var clamped_ok: bool = float(d_clamp.get("k")) >= 0.1
	d_clamp.close()
	tiny_host.queue_free()
	await _frames(3)
	_check(clamped_ok, "KeyBindingsDrawer clamps non-positive scale k >= 0.1 and closes before deferred focus cleanly")
	m.queue_free()
	await _frames(3)


func _check_interactive_rebind_flow(t: Title, m: MockMain, drawer: Control) -> void:
	# 1. Start listening on Brace, press Esc -> cancels listening WITHOUT closing drawer or binding Esc.
	var brace_btn: Button = drawer.bind_button(&"vs_brace")
	var w_before_listen: float = brace_btn.get_global_rect().size.x
	brace_btn.pressed.emit()
	await _frames(2)
	var w_while_listen: float = brace_btn.get_global_rect().size.x
	_check(drawer.is_listening() and drawer.listening_action() == &"vs_brace" and brace_btn.text == "Press key..."
		and absf(w_while_listen - w_before_listen) <= 1.0,
		"clicking Brace bind button enters listening mode with zero horizontal layout jump (%.1f -> %.1f)" % [w_before_listen, w_while_listen])
	await _tap_key(KEY_ESCAPE)
	_check(is_instance_valid(t.key_bindings_drawer) and not drawer.is_listening()
		and KeyBindings.current_key(&"vs_brace") == KEY_B and brace_btn.text == "B"
		and drawer.status_text().contains("Esc"),
		"Escape while listening cancels without rebinding Escape or closing the drawer")

	# 2. Listening ignores pure modifier keys (Shift), then swaps cleanly on conflict (G -> Ram).
	brace_btn.pressed.emit()
	await _frames(2)
	await _tap_key(KEY_SHIFT)
	_check(drawer.is_listening() and drawer.listening_action() == &"vs_brace",
		"pressing Shift while listening is ignored safely")
	var saves_before := m.saves
	await _tap_key(KEY_X)
	var ram_btn: Button = drawer.bind_button(&"vs_ram")
	_check(not drawer.is_listening() and KeyBindings.current_key(&"vs_brace") == KEY_X
		and KeyBindings.current_key(&"vs_ram") == KEY_B
		and brace_btn.text == "X" and ram_btn.text == "B"
		and drawer.status_text().contains("swapped with Ram")
		and not drawer.reset_button(&"vs_brace").disabled
		and not drawer.reset_all_button().disabled
		and m.saves == saves_before + 1
		and m.settings.get("key_bindings", {}).get("vs_brace") == "X"
		and m.settings.get("key_bindings", {}).get("vs_ram") == "B",
		"binding Brace to X swaps Ram to B cleanly, updates status, buttons, InputMap and settings")

	# 3. Single-action reset swaps back cleanly.
	drawer.reset_button(&"vs_brace").pressed.emit()
	await _frames(2)
	_check(KeyBindings.current_key(&"vs_brace") == KEY_B and KeyBindings.current_key(&"vs_ram") == KEY_X
		and drawer.reset_button(&"vs_brace").disabled and drawer.reset_all_button().disabled,
		"single-action Reset on Brace restores Brace=B and swaps Ram back to G")

	# 4. Bind Tab / Space through capture (verifying ModalFocus does not steal Tab while listening), then Reset defaults.
	drawer.bind_button(&"vs_turn_left").pressed.emit()
	await _frames(2)
	await _tap_key(KEY_I)
	drawer.bind_button(&"vs_next_ship").pressed.emit()
	await _frames(2)
	await _tap_key(KEY_TAB)
	_check(KeyBindings.current_key(&"vs_turn_left") == KEY_I and KeyBindings.current_key(&"vs_next_ship") == KEY_TAB,
		"listening captures Tab cleanly without ModalFocus stealing it")
	drawer.reset_all_button().pressed.emit()
	await _frames(2)
	_check(not KeyBindings.has_custom_bindings() and KeyBindings.current_key(&"vs_turn_left") == KEY_Q
		and m.settings.get("key_bindings", {}).is_empty() and drawer.reset_all_button().disabled,
		"Reset defaults restores all actions to canonical defaults and persists empty overrides")

	# 5. Pressing Esc when NOT listening closes ONLY the Key bindings drawer, leaving Settings open.
	await _tap_key(KEY_ESCAPE)
	await _frames(3)
	_check(t.key_bindings_drawer == null and t.settings_panel != null and is_instance_valid(t.settings_panel),
		"Esc when not listening closes only KeyBindingsDrawer and returns to Settings")


func _check_persistence_temp_file() -> void:
	var tmp_dir := OS.get_temp_dir().path_join("vs_key_rebind_1454_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var cfg_path := tmp_dir.path_join("settings.json")

	# 1. Save & reload round-trip.
	KeyBindings.reset_all()
	KeyBindings.set_binding(&"vs_brace", KEY_N)
	KeyBindings.set_binding(&"vs_cam_up", KEY_I)
	var overrides := KeyBindings.current_overrides()
	var payload := {"sound": true, "volume": 0.6, "key_bindings": overrides}
	var saved_ok := PlayerSettings.save_file(cfg_path, payload)
	KeyBindings.reset_all()
	_check(KeyBindings.current_key(&"vs_brace") == KEY_B and KeyBindings.current_key(&"vs_cam_up") == KEY_W,
		"reset before reload restores defaults in InputMap")
	var loaded := PlayerSettings.load_and_apply_key_bindings(cfg_path)
	_check(saved_ok and loaded.get("vs_brace") == "N" and loaded.get("vs_cam_up") == "I"
		and KeyBindings.current_key(&"vs_brace") == KEY_N and KeyBindings.current_key(&"vs_cam_up") == KEY_I,
		"save/load round-trip on isolated temp file restores custom bindings into InputMap")

	# 2. Second save rotates previous valid file to .bak; corrupting primary recovers from .bak.
	KeyBindings.set_binding(&"vs_brace", KEY_M)
	KeyBindings.set_binding(&"vs_cam_up", KEY_U)
	var saved_ok2 := PlayerSettings.save_file(cfg_path, {"sound": true, "volume": 0.6, "key_bindings": KeyBindings.current_overrides()})
	var bak_path := cfg_path + ".bak"
	var has_bak := FileAccess.file_exists(bak_path)
	var f_corrupt := FileAccess.open(cfg_path, FileAccess.WRITE)
	f_corrupt.store_string("{corrupt primary json")
	f_corrupt.close()
	KeyBindings.reset_all()
	var recovered := PlayerSettings.load_and_apply_key_bindings(cfg_path)
	_check(saved_ok2 and has_bak and recovered.get("vs_brace") == "N" and recovered.get("vs_cam_up") == "I"
		and KeyBindings.current_key(&"vs_brace") == KEY_N and KeyBindings.current_key(&"vs_cam_up") == KEY_I,
		"save_file rotates .bak and load_and_apply_key_bindings recovers prior bindings on corrupt primary JSON")
	if FileAccess.file_exists(bak_path):
		DirAccess.remove_absolute(bak_path)

	# 3. Unknown actions, reserved Escape/F9 and invalid keycodes are ignored cleanly while valid ones survive.
	var mixed := {
		"sound": false,
		"key_bindings": {
			"vs_threat_map": "M",
			"vs_unknown_action": "N",
			"vs_brace": "Escape",
			"vs_confirm": "F9",
			"vs_end_ship": KEY_F9,
			"vs_ram": 99999999,
			"vs_board": "B",
			"vs_firing_arcs": "NotARealKeyName",
		},
	}
	var f_mix := FileAccess.open(cfg_path, FileAccess.WRITE)
	f_mix.store_string(JSON.stringify(mixed, "  "))
	f_mix.close()
	var read_mix: Variant = PlayerSettings.read_file(cfg_path)
	var applied_mix := PlayerSettings.load_and_apply_key_bindings(cfg_path)
	_check(read_mix is Dictionary and read_mix["sound"] == false
		and applied_mix.size() == 1 and applied_mix.get("vs_threat_map") == "M"
		and KeyBindings.current_key(&"vs_threat_map") == KEY_M
		and KeyBindings.current_key(&"vs_brace") == KEY_B
		and KeyBindings.current_key(&"vs_confirm") == KEY_ENTER
		and KeyBindings.current_key(&"vs_end_ship") == KEY_G
		and KeyBindings.current_key(&"vs_ram") == KEY_X
		and KeyBindings.current_key(&"vs_ram") == KEY_X
		and KeyBindings.current_key(&"vs_firing_arcs") == KEY_V,
		"load validation keeps valid bindings and ignores unknown actions, Escape, F9 and invalid keycodes")

	# 3. Wrong-type key_bindings fails strict read, salvages other valid fields, and falls back to defaults.
	var bad_type := '{"sound": false, "key_bindings": "corrupt_string"}'
	var f_bt := FileAccess.open(cfg_path, FileAccess.WRITE)
	f_bt.store_string(bad_type)
	f_bt.close()
	var strict_bt: Variant = PlayerSettings.read_file(cfg_path, false)
	var salvage_bt: Variant = PlayerSettings.read_file(cfg_path, true)
	var applied_bt := PlayerSettings.load_and_apply_key_bindings(cfg_path)
	_check(strict_bt == null and salvage_bt is Dictionary and salvage_bt.get("sound") == false
		and not salvage_bt.has("key_bindings") and applied_bt.is_empty()
		and KeyBindings.current_key(&"vs_threat_map") == KEY_R,
		"corrupt key_bindings type salvages other settings and falls back to exact default bindings")

	# 4. Completely corrupt JSON falls back cleanly to defaults.
	var f_bad := FileAccess.open(cfg_path, FileAccess.WRITE)
	f_bad.store_string("{not valid json")
	f_bad.close()
	var applied_bad := PlayerSettings.load_and_apply_key_bindings(cfg_path)
	_check(applied_bad.is_empty() and not KeyBindings.has_custom_bindings()
		and KeyBindings.current_key(&"vs_brace") == KEY_B,
		"unparseable JSON falls back cleanly to canonical defaults")

	# Cleanup isolated temp files.
	for fn in ["settings.json", "settings.json.bak", "settings.json.tmp"]:
		var p := tmp_dir.path_join(fn)
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(tmp_dir)
