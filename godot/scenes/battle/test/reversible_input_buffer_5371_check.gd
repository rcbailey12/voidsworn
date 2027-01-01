extends SceneTree
# Issue #5371 (Carry-Through Order 2): Single-slot reversible tactics input buffering.
# Proves all four invariants on a bare battle using the real rules, runner, and input gates:
#   A. Valid reversible intents (Q/E facing, move-hex preview click, ship selection click, unit cycle)
#      pressed within <= 400 ms of player playback reopen cleanly execute once (latest-wins single slot).
#   B. Stale (> 400 ms) buffered intents drop silently on reopen.
#   C. Invalidated buffers (round change, ship/handover change, modal/pause/debrief/pin open,
#      illegal hex, active-ship lock, no turns left, enemy phase) drop silently.
#   D. Hard safety rule: irreversible inputs (Fire/enemy click, Confirm, Space/Enter, End-Turn,
#      Ability, Ram, Brace, Command, Undo, Weapon key, Kill-skip) and Escape/cancel are NEVER
#      buffered and immediately clear any pending buffered reversible intent.
# Run: godot --headless --path godot --script res://scenes/battle/test/reversible_input_buffer_5371_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")


class Bare extends Battle:
	signal tick
	var now_ms := 1000
	var cmd_calls := 0
	var pause_all_batches := false
	var forced_ask = null
	var hold_worker_on_reopen := false
	var held_gate: Semaphore = null

	static func _wait_at_gate(gate: Semaphore) -> void:
		gate.wait()

	func _ready() -> void:
		set_process(false)

	func _rev_buffer_now_ms() -> int:
		return now_ms

	func _refresh_ui() -> void:
		_refresh_state()

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _clear_fire_feedback() -> void:
		pass

	func _frame_planning() -> void:
		if hold_worker_on_reopen:
			hold_worker_on_reopen = false
			held_gate = Semaphore.new()
			_threat_tid = WorkerThreadPool.add_task(_wait_at_gate.bind(held_gate))
			_threat_busy = true
			_threat_gen = _gen
			_threat_pending_version = int(api.version)

	func _on_hover(_p: Vector2) -> void:
		pass

	func _ray_hex(_p: Vector2, _plate_hover := false) -> Vector2i:
		return hover

	func _play_log_out(_res: String) -> void:
		pass

	func _sync(view: Dictionary) -> void:
		V = view
		if forced_ask != null:
			V["ask"] = forced_ask
		_index_view()

	func _play_batch(bt: Dictionary) -> void:
		if pause_all_batches or not (bt.get("events", []) as Array).is_empty():
			await tick

	func _cmd(f: Callable) -> bool:
		cmd_calls += 1
		return super._cmd(f)


var failures := 0
var faults: Array[String] = []
var tables := API.TableCache.new()


func _init() -> void:
	GUARD.arm(self, "reversible_input_buffer_5371_check", 60.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	if faults.is_empty():
		print("PASS %s: %s" % [id, what])
	else:
		failures += 1
		printerr("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 3))])
	faults.clear()


func _bare(scenario := "s1") -> Bare:
	var b := Bare.new()
	b.api = API.new()
	var err: String = b.api.load_rules(API.TABLES_PATH, tables)
	if err != "":
		printerr("FAIL: ", err)
		b.free()
		quit(1)
		return null
	b.api.new_battle_scenario(scenario)
	b.api.set_undo(true)
	b.api.take_events()
	b.PACE = b._api_tables()["PACE"]
	b.can_retreat = true
	b.danger_on = false
	b.threat_on = false
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.opening = false
	b.roles_opened = true
	b._sync(b.api.view())
	b.plog = PlayLog.new()
	b.sel = ""
	b.up_idx = -1
	b._hand_over()
	b.handed_t = -1.0
	b._update_reach()
	return b


func _free_bare(b: Bare) -> void:
	if b == null:
		return
	b.sfx.free()
	b.free()


func _finish_playback(b: Bare) -> void:
	for _i in 16:
		b.tick.emit()
		await process_frame
		if not b.busy and not b.thinking and b.batches.is_empty():
			break


func _start_one_hex_move(b: Bare) -> bool:
	var ship := b.sel
	var ru = b.api.unit(ship)
	if ru == null:
		return false
	if int(ru.get("mp", 0)) < 4:
		ru["mp"] = 4
		ru["speed"] = maxi(int(ru.get("speed", 0)), 4)
		b.api.version += 1
		b._sync(b.api.view())
		b._update_reach()
	var step := {}
	for st in b.api.reach(ship):
		if st.path.size() == 1 and not bool(st.path[0].get("rot", false)) and int(st.cost) >= 1 and int(st.cost) <= 2:
			step = st
			break
	if step.is_empty():
		return false
	b.pause_all_batches = true
	var ok := b._cmd(func(): return b.api.move(ship, step))
	return ok and b.busy


func _find_post_move_hex(b: Bare, multi_facing := false) -> Vector2i:
	var ru = b.api.unit(b.sel)
	if ru == null:
		return Vector2i(99999, 99999)
	var post_hex := Vector2i(int(ru["q"]), int(ru["r"]))
	var counts := {}
	for st in b.api.reach(b.sel):
		var k: String = b.board.key(int(st.q), int(st.r))
		counts[k] = int(counts.get(k, 0)) + 1
	for st in b.api.reach(b.sel):
		var cand := Vector2i(int(st.q), int(st.r))
		var k: String = b.board.key(cand.x, cand.y)
		if cand == post_hex:
			continue
		if not b._unit_at(cand.x, cand.y).is_empty():
			continue
		if multi_facing and int(counts.get(k, 0)) < 2:
			continue
		return cand
	return Vector2i(99999, 99999)


func _start_undo_playback(b: Bare) -> bool:
	if not _start_one_hex_move(b):
		return false
	await _finish_playback(b)
	var ship := b.sel
	if b._active_id() != ship or not bool(b.VU.get(ship, {}).get("undo", false)):
		return false
	b.pause_all_batches = true
	var ok := b._cmd(func(): return b.api.undo(ship))
	return ok and b.busy and b._active_id() == ship


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	KeyBindings.reset_all()
	await _test_valid_reversible_replays()
	await _test_stale_window_drops()
	await _test_invalidated_drops()
	await _test_irreversible_exclusions_and_cancel()
	await _test_double_click_across_reopen_safety()
	await _test_threat_worker_pending_buffer_races()
	await _test_mid_frame_reap_direct_input_race()
	KeyBindings.reset_all()
	print("reversible input buffer check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- A. Valid <= 400 ms reversible replays

func _test_valid_reversible_replays() -> void:
	# 1. Q and E facing rotation in place (within <= 400 ms, including exact 400 ms boundary)
	for case_row: Array in [[KEY_E, 1, 200], [KEY_Q, -1, 400]]:
		var b := _bare()
		_check(_start_one_hex_move(b), "rotate fixture starts move playback")
		var cmds := b.cmd_calls
		b.hover = Vector2i(99999, 99999)
		b.now_ms = 2000
		b._on_key(int(case_row[0]))
		_check(not b._rev_buffer.is_empty() and str(b._rev_buffer.get("rev_kind", "")) == "rotate",
			"Q/E during playback populates single-slot reversible buffer")
		_check(b.plan == null and b.cmd_calls == cmds, "Q/E does not act before playback finishes")
		b.now_ms = 2000 + int(case_row[2])
		await _finish_playback(b)
		_check(b._rev_buffer.is_empty(), "buffer clears immediately on consumption")
		_check(b.plan != null and int(b.plan.get("rot", 0)) == int(case_row[1]) and b.cmd_calls == cmds,
			"Q/E within %d ms replays once as reversible turn plan (%s)" % [int(case_row[2]), str(b.plan)])
		var snap = b.plan.duplicate(true)
		b._replay_rev_buffer(b._gen)
		_check(b.plan == snap and b.cmd_calls == cmds, "consumed buffer never fires twice")
		_free_bare(b)

	# 2. HUD rotl / rotr buttons
	var b_hud := _bare()
	_check(_start_one_hex_move(b_hud), "rotr fixture starts move playback")
	b_hud.hover = Vector2i(99999, 99999)
	b_hud.now_ms = 3000
	var hud_cmds := b_hud.cmd_calls
	b_hud._on_action("rotr", null)
	_check(str(b_hud._rev_buffer.get("rev_kind", "")) == "rotate", "HUD rotr buffers during playback")
	b_hud.now_ms = 3250
	await _finish_playback(b_hud)
	_check(b_hud.plan != null and int(b_hud.plan.get("rot", 0)) == 1 and b_hud.cmd_calls == hud_cmds and b_hud._rev_buffer.is_empty(),
		"HUD rotr replays once on reopen")
	_free_bare(b_hud)

	# 3. E over a hovered blue move hex rotates hover preview facing
	var b_hov := _bare()
	_check(_start_one_hex_move(b_hov), "hover-rotate fixture starts move playback")
	var multi_hex := _find_post_move_hex(b_hov, true)
	_check(multi_hex.x != 99999, "hover-rotate fixture finds multi-facing hex")
	var hov_cmds := b_hov.cmd_calls
	b_hov.hover = multi_hex
	b_hov.now_ms = 4000
	b_hov._on_key(KEY_E)
	_check(str(b_hov._rev_buffer.get("rev_kind", "")) == "rotate", "E over blue hex buffers rotate")
	b_hov.now_ms = 4150
	await _finish_playback(b_hov)
	var mk: String = b_hov.board.key(multi_hex.x, multi_hex.y)
	_check(b_hov.plan == null and b_hov.hover_pick.has(mk) and b_hov.cmd_calls == hov_cmds and b_hov._rev_buffer.is_empty(),
		"buffered E over hovered hex rotates hover preview without committing")
	_free_bare(b_hov)

	# 4. Move-hex preview click within <= 400 ms previews once and never commits
	var b_mv := _bare()
	_check(_start_one_hex_move(b_mv), "move-preview fixture starts move playback")
	var dst := _find_post_move_hex(b_mv)
	_check(dst.x != 99999, "move-preview fixture finds legal post-move hex")
	var mv_cmds := b_mv.cmd_calls
	b_mv.hover = dst
	b_mv.now_ms = 5000
	b_mv._on_click()
	_check(str(b_mv._rev_buffer.get("rev_kind", "")) == "move_preview" and b_mv.plan == null,
		"move-hex click during playback buffers move_preview")
	b_mv.now_ms = 5300
	await _finish_playback(b_mv)
	var dk: String = b_mv.board.key(dst.x, dst.y)
	_check(b_mv.plan != null and b_mv.plan_k == dk and b_mv.cmd_calls == mv_cmds and b_mv._rev_buffer.is_empty(),
		"buffered move-hex click previews once on reopen without committing")
	_free_bare(b_mv)

	# 5. Ship selection click during Undo playback selects ready ship once on reopen
	var b_sel := _bare()
	_check(await _start_undo_playback(b_sel), "select-ship fixture starts undo playback")
	var orig := b_sel.sel
	var other_u: Dictionary = {}
	for u in b_sel.V["units"]:
		if u["side"] == "player" and not u["squadron"] and not u["dead"] and str(u["id"]) != orig:
			other_u = u
			break
	_check(not other_u.is_empty(), "select-ship fixture finds another player warship")
	var sel_cmds := b_sel.cmd_calls
	b_sel.hover = Vector2i(int(other_u["q"]), int(other_u["r"]))
	b_sel.now_ms = 6000
	b_sel._on_click()
	_check(str(b_sel._rev_buffer.get("rev_kind", "")) == "select_ship" and b_sel.sel == orig,
		"player ship click during playback buffers select_ship")
	b_sel.now_ms = 6200
	await _finish_playback(b_sel)
	_check(b_sel.sel == str(other_u["id"]) and b_sel.cmd_calls == sel_cmds and b_sel._rev_buffer.is_empty(),
		"buffered ship selection click selects ship once on reopen (%s)" % b_sel.sel)
	_free_bare(b_sel)

	# 6. Unit cycle (Tab) during active-ship Undo playback cycles once on reopen
	var b_tab := _bare()
	_check(await _start_undo_playback(b_tab), "unit-cycle fixture starts undo playback")
	var tab_orig := b_tab.sel
	var tab_cmds := b_tab.cmd_calls
	b_tab.now_ms = 7000
	b_tab._on_key(KEY_TAB)
	_check(str(b_tab._rev_buffer.get("rev_kind", "")) == "next_ship" and b_tab.sel == tab_orig,
		"Tab during active-ship playback buffers next_ship")
	b_tab.now_ms = 7350
	await _finish_playback(b_tab)
	_check(b_tab.sel != tab_orig and b_tab.sel != "" and b_tab.cmd_calls == tab_cmds and b_tab._rev_buffer.is_empty(),
		"buffered Tab cycles to next ready ship once on reopen (%s -> %s)" % [tab_orig, b_tab.sel])
	_free_bare(b_tab)

	# 7. Single-slot latest-wins: earlier reversible intent is overwritten by latest reversible intent
	var b_slot := _bare()
	_check(_start_one_hex_move(b_slot), "single-slot fixture starts move playback")
	var slot_hex := _find_post_move_hex(b_slot)
	var slot_cmds := b_slot.cmd_calls
	b_slot.hover = slot_hex
	b_slot.now_ms = 8000
	b_slot._on_click()
	_check(str(b_slot._rev_buffer.get("rev_kind", "")) == "move_preview", "first reversible click occupies slot")
	b_slot.hover = Vector2i(99999, 99999)
	b_slot.now_ms = 8100
	b_slot._on_key(KEY_Q)
	_check(str(b_slot._rev_buffer.get("rev_kind", "")) == "rotate" and int(b_slot._rev_buffer.get("dir", 0)) == -1,
		"latest reversible Q overwrites single slot")
	b_slot.now_ms = 8300
	await _finish_playback(b_slot)
	_check(b_slot.plan != null and int(b_slot.plan.get("rot", 0)) == -1 and b_slot.plan_k == b_slot._own_hex() and b_slot.cmd_calls == slot_cmds,
		"only the latest single-slot reversible intent executes on reopen")
	_free_bare(b_slot)

	_item("A", "valid reversible intents within <= 400 ms replay once cleanly with single-slot latest-wins")


# ---------------------------------------------------------------- B. Stale > 400 ms buffers drop silently

func _test_stale_window_drops() -> void:
	# Stale rotate (401 ms)
	var b_rot := _bare()
	_check(_start_one_hex_move(b_rot), "stale rotate fixture")
	b_rot.hover = Vector2i(99999, 99999)
	b_rot.now_ms = 1000
	b_rot._on_key(KEY_E)
	_check(not b_rot._rev_buffer.is_empty(), "stale rotate buffered before timeout")
	b_rot.now_ms = 1401
	await _finish_playback(b_rot)
	_check(b_rot.plan == null and b_rot._rev_buffer.is_empty(), "401 ms rotate drops silently")
	_free_bare(b_rot)

	# Stale move preview (500 ms)
	var b_mv := _bare()
	_check(_start_one_hex_move(b_mv), "stale move fixture")
	b_mv.hover = _find_post_move_hex(b_mv)
	b_mv.now_ms = 1000
	b_mv._on_click()
	_check(not b_mv._rev_buffer.is_empty(), "stale move preview buffered before timeout")
	b_mv.now_ms = 1500
	await _finish_playback(b_mv)
	_check(b_mv.plan == null and b_mv._rev_buffer.is_empty(), "500 ms move preview drops silently")
	_free_bare(b_mv)

	# Stale unit cycle (401 ms)
	var b_tab := _bare()
	_check(await _start_undo_playback(b_tab), "stale tab fixture")
	var orig := b_tab.sel
	b_tab.now_ms = 1000
	b_tab._on_key(KEY_TAB)
	b_tab.now_ms = 1401
	await _finish_playback(b_tab)
	_check(b_tab.sel == orig and b_tab._rev_buffer.is_empty(), "401 ms Tab drops silently")
	_free_bare(b_tab)

	_item("B", "stale buffers (> 400 ms) drop silently on reopen")


# ---------------------------------------------------------------- C. Invalidated buffers drop silently

func _test_invalidated_drops() -> void:
	# 1. Round changed before reopen
	var b_rnd := _bare()
	_check(_start_one_hex_move(b_rnd), "round-change fixture")
	b_rnd.hover = Vector2i(99999, 99999)
	b_rnd.now_ms = 1000
	b_rnd._on_key(KEY_E)
	b_rnd._rev_buffer["round"] = int(b_rnd.V.get("round", 0)) - 1
	_check(not b_rnd._press_stands(b_rnd._rev_buffer), "round mismatch fails _press_stands")
	b_rnd.now_ms = 1100
	await _finish_playback(b_rnd)
	_check(b_rnd.plan == null and b_rnd._rev_buffer.is_empty(), "round mismatch drops buffer silently")
	_free_bare(b_rnd)

	# 2. Ship / turn handover changed during playback (ship ends and hands over to next ship)
	var b_hand := _bare()
	for foe in b_hand.api.R.alive("enemy"):
		foe["activated"] = true
	b_hand.api.version += 1
	b_hand._sync(b_hand.api.view())
	var ended_ship := b_hand.sel
	b_hand.pause_all_batches = true
	_check(b_hand._cmd(func(): b_hand.api.end_activation(ended_ship); return true) and b_hand.busy,
		"handover fixture plays end_activation")
	b_hand.hover = Vector2i(99999, 99999)
	b_hand.now_ms = 1000
	b_hand._on_key(KEY_E)
	_check(not b_hand._rev_buffer.is_empty(), "handover fixture buffers E during ending playback")
	b_hand.now_ms = 1150
	await _finish_playback(b_hand)
	_check(b_hand.sel != ended_ship and b_hand.plan == null and b_hand._rev_buffer.is_empty(),
		"buffered E drops on ship handover and never leaks to next ship")
	_free_bare(b_hand)

	# 3. Modals / pause / debrief / pinned target card open on reopen drop and clear buffer permanently
	for modal_kind: String in ["menu", "ask", "endcard", "pinned", "paused", "cinematic"]:
		var b_m := _bare()
		_check(_start_one_hex_move(b_m), modal_kind + " fixture")
		b_m.hover = Vector2i(99999, 99999)
		b_m.now_ms = 1000
		b_m._on_key(KEY_E)
		_check(not b_m._rev_buffer.is_empty(), modal_kind + ": E buffered before modal")
		var temp_panel: PanelContainer = null
		match modal_kind:
			"menu": b_m.hud.show_menu("Menu", [["Resume", "menu_close"]], 0)
			"ask":
				b_m.forced_ask = {"kind": "may", "opts": [{"id": "yes"}]}
				b_m.hud.show_ask(b_m.forced_ask)
			"endcard":
				temp_panel = PanelContainer.new()
				b_m.hud.add_child(temp_panel)
				b_m.hud.endcard = temp_panel
			"pinned": b_m._pinned_uid = str(b_m.api.R.alive("enemy")[0]["id"])
			"paused": paused = true
			"cinematic": b_m._cinematic_mode = true
		b_m.now_ms = 1100
		if modal_kind == "paused":
			b_m.tick.emit()
			await process_frame
			b_m._replay_rev_buffer(b_m._gen)
			_check(b_m.plan == null and b_m._rev_buffer.is_empty(),
				"paused: pause drops and clears buffer immediately")
			paused = false
			await _finish_playback(b_m)
		else:
			await _finish_playback(b_m)
			_check(b_m.plan == null and b_m._rev_buffer.is_empty(),
				modal_kind + ": modal/blocker drops and clears buffer on reopen")
		match modal_kind:
			"menu": b_m.hud.hide_menu()
			"ask":
				b_m.forced_ask = null
				b_m.V["ask"] = null
				b_m.hud.hide_ask()
			"endcard": b_m.hud.endcard = null
			"pinned": b_m._pinned_uid = ""
			"paused": paused = false
			"cinematic": b_m._cinematic_mode = false
		b_m._replay_rev_buffer(b_m._gen)
		_check(b_m.plan == null, modal_kind + ": dropped buffer never replays after modal closes")
		_free_bare(b_m)

	# 4. Illegal / unreachable move hex drops silently
	var b_bad := _bare()
	_check(_start_one_hex_move(b_bad), "illegal-hex fixture")
	b_bad.hover = Vector2i(99, 99)
	b_bad.now_ms = 1000
	b_bad._on_click()
	b_bad.now_ms = 1100
	await _finish_playback(b_bad)
	_check(b_bad.plan == null and b_bad._rev_buffer.is_empty(), "unreachable move hex drops silently")
	_free_bare(b_bad)

	# 5. Ship selection click dropped when acting ship remains active on reopen
	var b_act := _bare()
	_check(_start_one_hex_move(b_act), "active-lock fixture")
	var act_ship := b_act.sel
	var other_ship: Dictionary = {}
	for u in b_act.V["units"]:
		if u["side"] == "player" and not u["squadron"] and not u["dead"] and str(u["id"]) != act_ship:
			other_ship = u
			break
	b_act.hover = Vector2i(int(other_ship["q"]), int(other_ship["r"]))
	b_act.now_ms = 1000
	b_act._on_click()
	b_act.now_ms = 1100
	await _finish_playback(b_act)
	_check(b_act.sel == act_ship and b_act._rev_buffer.is_empty(),
		"ship selection click drops silently when moved ship stays active")
	_free_bare(b_act)

	# 6. Turn in place when ship cannot turn anymore (already fired non-Glasswright) drops silently
	var b_noturn := _bare()
	_check(_start_one_hex_move(b_noturn), "no-turn fixture")
	var fired_u = b_noturn.api.unit(b_noturn.sel)
	if fired_u != null:
		fired_u["postFire"] = true
	_check(not b_noturn._turns_ok(1), "no-turn fixture cannot rotate in place after postFire")
	b_noturn.hover = Vector2i(99999, 99999)
	b_noturn.now_ms = 1000
	b_noturn._on_key(KEY_E)
	b_noturn.now_ms = 1100
	await _finish_playback(b_noturn)
	_check(b_noturn.plan == null and b_noturn._rev_buffer.is_empty(),
		"illegal turn in place after firing drops silently")
	_free_bare(b_noturn)

	# 7. Enemy phase never buffers
	var b_en := _bare()
	b_en.busy = true
	b_en.api.phase = "enemy"
	b_en.now_ms = 1000
	b_en._on_key(KEY_E)
	b_en.hover = Vector2i(6, 11)
	b_en._on_click()
	_check(b_en._rev_buffer.is_empty(), "enemy phase never buffers reversible intents")
	_free_bare(b_en)

	_item("C", "invalidated buffers (round, handover, modals/pause/pin, illegal hex, active lock, enemy turn) drop silently")


# ---------------------------------------------------------------- D. Hard safety: irreversible exclusions & cancel clear

func _test_irreversible_exclusions_and_cancel() -> void:
	var cases := [
		"enter", "space", "g", "hud_confirm", "hud_end",
		"enemy_click", "own_click", "offboard_click",
		"h_ability", "hud_ability", "x_ram", "hud_ram",
		"b_brace", "hud_brace", "c_command", "hud_command",
		"backspace_undo", "hud_undo", "weapon_1",
		"escape", "rmb", "hud_cancel", "kill_skip_click", "kill_skip_key",
	]
	for kind: String in cases:
		var b := _bare()
		_check(_start_one_hex_move(b), kind + " fixture starts move playback")
		var cmds := b.cmd_calls
		# Prime a valid reversible buffer first so we prove the excluded input clears it!
		b.hover = Vector2i(99999, 99999)
		b.now_ms = 1000
		b._on_key(KEY_E)
		_check(not b._rev_buffer.is_empty(), kind + ": fixture primed reversible buffer")
		b.now_ms = 1050
		match kind:
			"enter": b._on_key(KEY_ENTER)
			"space": b._on_key(KEY_SPACE)
			"g": b._on_key(KEY_G)
			"hud_confirm": b._on_hud_action("confirm", null)
			"hud_end": b._on_hud_action("end", null)
			"enemy_click":
				var foe: Dictionary = b.api.R.alive("enemy")[0]
				b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
				b._on_click()
			"own_click":
				var me: Dictionary = b._sel_unit()
				b.hover = Vector2i(int(me["q"]), int(me["r"]))
				b._on_click()
			"offboard_click":
				b.hover = Vector2i(99999, 99999)
				b._on_click()
			"h_ability": b._on_key(KEY_H)
			"hud_ability": b._on_hud_action("ability", null)
			"x_ram": b._on_key(KEY_X)
			"hud_ram": b._on_hud_action("ram", null)
			"b_brace": b._on_key(KEY_B)
			"hud_brace": b._on_hud_action("brace", null)
			"c_command": b._on_key(KEY_C)
			"hud_command": b._on_hud_action("command", null)
			"backspace_undo": b._on_key(KEY_BACKSPACE)
			"hud_undo": b._on_hud_action("undo", null)
			"weapon_1": b._on_key(KEY_1)
			"escape": b._on_key(KEY_ESCAPE)
			"rmb":
				for down: bool in [true, false]:
					var rm := InputEventMouseButton.new()
					rm.button_index = MOUSE_BUTTON_RIGHT
					rm.pressed = down
					rm.position = Vector2(400.0, 400.0)
					b._input(rm)
			"hud_cancel": b._on_hud_action("cancel", null)
			"kill_skip_click":
				b.kill_hold_until = 9999.0
				var lm := InputEventMouseButton.new()
				lm.button_index = MOUSE_BUTTON_LEFT
				lm.pressed = true
				lm.position = Vector2(400.0, 400.0)
				_check(b._take_kill_press(lm), "kill_skip_click consumed by _take_kill_press")
			"kill_skip_key":
				b.kill_hold_until = 9999.0
				var ke := InputEventKey.new()
				ke.keycode = KEY_E
				ke.pressed = true
				_check(b._take_kill_press(ke), "kill_skip_key consumed by _take_kill_press")
		_check(b._rev_buffer.is_empty(), kind + ": NEVER buffered and immediately cleared pending reversible buffer")
		if b.hud.menu != null:
			b.hud.hide_menu()
		b.now_ms = 1100
		await _finish_playback(b)
		_check(b.plan == null and b.cmd_calls == cmds and b.mode == "" and b._rev_buffer.is_empty(),
			kind + ": zero commands and zero stale replay on reopen (cmds %d vs %d, plan %s)" % [b.cmd_calls, cmds, str(b.plan)])
		_free_bare(b)

	# Hard safety: even if a hex is already planned, buffered move_preview NEVER commits _confirm()
	var b_dbl := _bare()
	var first_hex := Vector2i(99999, 99999)
	for st in b_dbl.api.reach(b_dbl.sel):
		var c := Vector2i(int(st.q), int(st.r))
		if b_dbl.board.key(c.x, c.y) != b_dbl._own_hex() and b_dbl._unit_at(c.x, c.y).is_empty():
			first_hex = c
			break
	_check(first_hex.x != 99999, "double-preview safety fixture finds hex")
	var fk: String = b_dbl.board.key(first_hex.x, first_hex.y)
	b_dbl.hover = first_hex
	b_dbl._on_click()
	_check(b_dbl.plan != null and b_dbl.plan_k == fk, "first click plans move")
	var dbl_cmds := b_dbl.cmd_calls
	b_dbl.busy = true
	b_dbl.now_ms = 2000
	b_dbl._on_click()
	_check(str(b_dbl._rev_buffer.get("rev_kind", "")) == "move_preview", "second click while busy buffers move_preview")
	b_dbl.busy = false
	b_dbl.now_ms = 2100
	b_dbl._replay_rev_buffer(b_dbl._gen)
	_check(b_dbl.cmd_calls == dbl_cmds and b_dbl.plan != null and b_dbl.plan_k == fk and b_dbl._rev_buffer.is_empty(),
		"buffered move_preview on already-planned hex NEVER commits _confirm()")
	_free_bare(b_dbl)

	_item("D", "irreversible inputs, kill-skip, and Escape/cancel are NEVER buffered and immediately clear pending buffer")


# ---------------------------------------------------------------- E. Double-click across reopen & camera drag safety

func _lmb(pressed: bool, pos := Vector2(960.0, 540.0), dbl := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = pos
	e.global_position = pos
	e.double_click = dbl
	return e


func _send_mouse(b: Bare, e: InputEvent) -> void:
	b._input(e)
	b._unhandled_input(e)


static func _wait_at(gate: Semaphore) -> void:
	gate.wait()


func _hold_threat_worker(b: Battle) -> Semaphore:
	var gate := Semaphore.new()
	b._threat_tid = WorkerThreadPool.add_task(_wait_at.bind(gate))
	b._threat_busy = true
	b._threat_gen = b._gen
	b._threat_pending_version = int(b.api.version)
	return gate


func _release_threat_worker(b: Battle, gate: Semaphore) -> void:
	gate.post()
	b._threat_reap()
	await process_frame
	await process_frame


func _test_double_click_across_reopen_safety() -> void:
	# 1. Exact Astra PR #5373 blocker: Click 1 down+up while busy buffers move_preview; Click 2 down
	# while busy; playback finishes and _replay_rev_buffer creates plan_k; Click 2 up without dragging
	# MUST NOT confirm api.move. Fresh Click 3 down+up after preview creation confirms normally.
	var b := _bare()
	_check(_start_one_hex_move(b), "cross-reopen fixture starts move playback")
	var dst := _find_post_move_hex(b)
	_check(dst.x != 99999, "cross-reopen fixture finds legal post-move hex")
	var dk: String = b.board.key(dst.x, dst.y)
	var cmds := b.cmd_calls
	b.hover = dst
	b.now_ms = 5000
	# Click 1 press + release while busy -> buffers move_preview
	_send_mouse(b, _lmb(true))
	_send_mouse(b, _lmb(false))
	_check(str(b._rev_buffer.get("rev_kind", "")) == "move_preview" and b.plan == null and b.cmd_calls == cmds,
		"Click 1 while busy buffers move_preview without acting")
	# Click 2 press down while STILL busy
	b.now_ms = 5100
	_send_mouse(b, _lmb(true, Vector2(960.0, 540.0), true))
	_check(b._board_press and b._board_press_busy, "Click 2 down while busy records busy board press")
	# Playback finishes -> _replay_rev_buffer creates move preview
	b.now_ms = 5200
	await _finish_playback(b)
	_check(not b.busy and b.plan != null and b.plan_k == dk and b.cmd_calls == cmds and b._rev_buffer.is_empty(),
		"reopen replays move_preview cleanly before Click 2 release")
	# Click 2 release right after control returns (no drag) -> MUST NOT confirm!
	_send_mouse(b, _lmb(false))
	_check(not b.busy and b.cmd_calls == cmds and b.plan != null and b.plan_k == dk,
		"Click 2 release from pre-reopen press does NOT commit api.move (cmds %d vs %d)" % [b.cmd_calls, cmds])
	# Fresh Click 3 press + release AFTER preview exists -> normal click-to-confirm works cleanly
	_send_mouse(b, _lmb(true))
	_send_mouse(b, _lmb(false))
	_check(b.cmd_calls == cmds + 1 and b.busy,
		"fresh Click 3 press+release on preview confirms move normally (cmds %d vs %d)" % [b.cmd_calls, cmds + 1])
	await _finish_playback(b)
	_free_bare(b)

	# 2. Busy press down on an already-planned hex released after reopen MUST NOT confirm
	var b_pre := _bare()
	var h1 := Vector2i(99999, 99999)
	for st in b_pre.api.reach(b_pre.sel):
		var c := Vector2i(int(st.q), int(st.r))
		if b_pre.board.key(c.x, c.y) != b_pre._own_hex() and b_pre._unit_at(c.x, c.y).is_empty():
			h1 = c
			break
	_check(h1.x != 99999, "pre-planned busy press fixture finds hex")
	var k1: String = b_pre.board.key(h1.x, h1.y)
	b_pre.hover = h1
	_send_mouse(b_pre, _lmb(true))
	_send_mouse(b_pre, _lmb(false))
	_check(b_pre.plan != null and b_pre.plan_k == k1, "initial fresh click plans hex")
	var pre_cmds := b_pre.cmd_calls
	b_pre.busy = true
	_send_mouse(b_pre, _lmb(true))
	b_pre.busy = false
	_send_mouse(b_pre, _lmb(false))
	_check(b_pre.cmd_calls == pre_cmds and b_pre.plan != null and b_pre.plan_k == k1,
		"press started while busy on already-planned hex never confirms on reopen release")
	_free_bare(b_pre)

	# 3. Camera drag started during busy across reopen releases cleanly without sticking or committing
	var b_drag := _bare()
	_check(_start_one_hex_move(b_drag), "camera drag fixture starts move playback")
	var d_hex := _find_post_move_hex(b_drag)
	var d_cmds := b_drag.cmd_calls
	b_drag.hover = d_hex
	b_drag.now_ms = 6000
	_send_mouse(b_drag, _lmb(true, Vector2(960.0, 540.0)))
	_send_mouse(b_drag, _lmb(false, Vector2(960.0, 540.0)))
	_send_mouse(b_drag, _lmb(true, Vector2(960.0, 540.0)))
	b_drag.now_ms = 6150
	await _finish_playback(b_drag)
	var drag_motion := InputEventMouseMotion.new()
	drag_motion.position = Vector2(1200.0, 540.0)
	drag_motion.relative = Vector2(240.0, 0.0)
	drag_motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	_send_mouse(b_drag, drag_motion)
	_send_mouse(b_drag, _lmb(false, Vector2(1200.0, 540.0)))
	_check(not b_drag.cam._left_down and not b_drag._board_press and b_drag.cmd_calls == d_cmds,
		"camera drag started during playback across reopen releases cleanly without committing")
	_free_bare(b_drag)

	# 4. E2 (Astra Round 2 blocker): Click 2 pressed before reopen and released AFTER preview appears
	# while the threat worker is calculating (_threat_inputs queues _click_replay). Draining _threat_inputs
	# after _click_from_pre_plan_press has been cleared MUST NOT commit api.move; fresh Click 3 commits.
	var b_tw := _bare()
	_check(_start_one_hex_move(b_tw), "E2 threat-worker fixture starts move playback")
	var tw_dst := _find_post_move_hex(b_tw)
	_check(tw_dst.x != 99999, "E2 fixture finds legal post-move hex")
	var tw_dk: String = b_tw.board.key(tw_dst.x, tw_dst.y)
	var tw_cmds := b_tw.cmd_calls
	b_tw.hover = tw_dst
	b_tw.now_ms = 7000
	# Click 1 press + release while busy -> buffers move_preview
	_send_mouse(b_tw, _lmb(true))
	_send_mouse(b_tw, _lmb(false))
	_check(str(b_tw._rev_buffer.get("rev_kind", "")) == "move_preview" and b_tw.plan == null,
		"E2: Click 1 while busy buffers move_preview")
	# Click 2 press down while STILL busy
	b_tw.now_ms = 7100
	_send_mouse(b_tw, _lmb(true, Vector2(960.0, 540.0), true))
	_check(b_tw._board_press and b_tw._board_press_busy, "E2: Click 2 down while busy records busy press")
	# Playback finishes -> _replay_rev_buffer creates move preview
	b_tw.now_ms = 7200
	await _finish_playback(b_tw)
	_check(not b_tw.busy and b_tw.plan != null and b_tw.plan_k == tw_dk and b_tw.cmd_calls == tw_cmds,
		"E2: reopen replays move_preview cleanly")
	# Threat worker is now running when Click 2 releases -> queues _click_replay into _threat_inputs
	var gate := _hold_threat_worker(b_tw)
	_send_mouse(b_tw, _lmb(false))
	_check(b_tw._threat_inputs.size() == 1 and bool(b_tw._click_q.get("from_pre_plan", false)) and not b_tw._click_from_pre_plan_press,
		"E2: Click 2 release behind threat worker queues _click_replay with from_pre_plan=true and clears transient flag")
	# Drain _threat_inputs after threat worker completes -> MUST NOT commit!
	await _release_threat_worker(b_tw, gate)
	_check(b_tw._threat_inputs.is_empty() and not b_tw.busy and b_tw.cmd_calls == tw_cmds and b_tw.plan != null and b_tw.plan_k == tw_dk and not b_tw._click_from_pre_plan_press,
		"E2: queued pre-plan Click 2 replay behind threat worker produces zero commands and preserves plan_k (cmds %d vs %d)" % [b_tw.cmd_calls, tw_cmds])
	# Fresh Click 3 press + release AFTER reopen commits normally
	_send_mouse(b_tw, _lmb(true))
	_send_mouse(b_tw, _lmb(false))
	_check(b_tw.cmd_calls == tw_cmds + 1 and b_tw.busy,
		"E2: fresh Click 3 press+release after reopen confirms move normally (cmds %d vs %d)" % [b_tw.cmd_calls, tw_cmds + 1])
	await _finish_playback(b_tw)
	_free_bare(b_tw)

	_item("E", "cross-reopen double-click (direct and behind threat worker) never confirms from pre-preview/busy press; fresh click confirms; camera drag stays clean")


# ---------------------------------------------------------------- E3. Pending _rev_buffer races while _threat_busy after reopen + focus loss

func _find_two_post_move_hexes(b: Bare) -> Array[Vector2i]:
	var ru = b.api.unit(b.sel)
	var out: Array[Vector2i] = []
	if ru == null:
		return out
	var post_hex := Vector2i(int(ru["q"]), int(ru["r"]))
	var seen := {}
	for st in b.api.reach(b.sel):
		var cand := Vector2i(int(st.q), int(st.r))
		var k: String = b.board.key(cand.x, cand.y)
		if cand == post_hex or seen.has(k):
			continue
		if not b._unit_at(cand.x, cand.y).is_empty():
			continue
		seen[k] = true
		out.append(cand)
		if out.size() >= 2:
			break
	return out


func _test_threat_worker_pending_buffer_races() -> void:
	# (a) Buffered Hex A during playback, then newer Hex B click while busy==false & _threat_busy==true:
	#     Hex B clears _rev_buffer and wins after threat worker drains (never overwritten by older Hex A).
	var b_hex := _bare()
	_check(_start_one_hex_move(b_hex), "E3(a) fixture starts move playback")
	var pair := _find_two_post_move_hexes(b_hex)
	_check(pair.size() == 2, "E3(a) fixture finds two distinct legal post-move hexes")
	var hex_a: Vector2i = pair[0]
	var hex_b: Vector2i = pair[1]
	var kb: String = b_hex.board.key(hex_b.x, hex_b.y)
	var cmds_a := b_hex.cmd_calls
	b_hex.hover = hex_a
	b_hex.now_ms = 8000
	b_hex._on_click()
	_check(str(b_hex._rev_buffer.get("rev_kind", "")) == "move_preview", "E3(a): Hex A buffered during playback")
	b_hex.hold_worker_on_reopen = true
	b_hex.now_ms = 8100
	await _finish_playback(b_hex)
	_check(not b_hex.busy and b_hex._threat_busy and b_hex.held_gate != null and not b_hex._rev_buffer.is_empty(),
		"E3(a): Hex A remains pending while threat worker runs after reopen")
	b_hex.hover = hex_b
	b_hex._on_click()
	_check(b_hex._rev_buffer.is_empty() and b_hex._threat_inputs.size() == 1,
		"E3(a): newer Hex B click clears _rev_buffer and queues behind threat worker")
	await _release_threat_worker(b_hex, b_hex.held_gate)
	_check(b_hex._threat_inputs.is_empty() and b_hex.plan != null and b_hex.plan_k == kb and b_hex.cmd_calls == cmds_a,
		"E3(a): Hex B wins on drain and is not overwritten by older Hex A (plan_k=%s, want=%s)" % [b_hex.plan_k, kb])
	_free_bare(b_hex)

	# (b) Buffered E during playback, then newer E while busy==false & _threat_busy==true:
	#     newer E clears _rev_buffer so only 1 rotation step applies (never double-turns to 2).
	var b_rot := _bare()
	_check(_start_one_hex_move(b_rot), "E3(b) fixture starts move playback")
	var cmds_b := b_rot.cmd_calls
	b_rot.hover = Vector2i(99999, 99999)
	b_rot.now_ms = 8200
	b_rot._on_key(KEY_E)
	_check(str(b_rot._rev_buffer.get("rev_kind", "")) == "rotate", "E3(b): E buffered during playback")
	b_rot.hold_worker_on_reopen = true
	b_rot.now_ms = 8300
	await _finish_playback(b_rot)
	_check(not b_rot.busy and b_rot._threat_busy and b_rot.held_gate != null and not b_rot._rev_buffer.is_empty(),
		"E3(b): buffered E remains pending while threat worker runs after reopen")
	b_rot._on_key(KEY_E)
	_check(b_rot._rev_buffer.is_empty() and b_rot._threat_inputs.size() == 1,
		"E3(b): newer E clears _rev_buffer and queues once behind threat worker")
	await _release_threat_worker(b_rot, b_rot.held_gate)
	_check(b_rot._threat_inputs.is_empty() and b_rot.plan != null and int(b_rot.plan.get("rot", 0)) == 1 and b_rot.cmd_calls == cmds_b,
		"E3(b): only 1 facing step applies on drain (plan=%s)" % str(b_rot.plan))
	_free_bare(b_rot)

	# (c) Enter, Space (guarded and unguarded), and Weapon key 1 while busy==false & _threat_busy==true:
	#     each clears _rev_buffer immediately so older buffered E NEVER replays after threat worker drains.
	for case_name: String in ["enter", "space_guarded", "space_unguarded", "weapon_1"]:
		var b_irr := _bare()
		if case_name == "space_unguarded":
			for foe in b_irr.api.R.alive("enemy"):
				foe["activated"] = true
			b_irr.api.version += 1
			b_irr._sync(b_irr.api.view())
		_check(_start_one_hex_move(b_irr), "E3(c) " + case_name + " fixture starts move playback")
		var cmds_c := b_irr.cmd_calls
		b_irr.hover = Vector2i(99999, 99999)
		b_irr.now_ms = 8400
		b_irr._on_key(KEY_E)
		b_irr.hold_worker_on_reopen = true
		b_irr.now_ms = 8500
		await _finish_playback(b_irr)
		_check(not b_irr.busy and b_irr._threat_busy and b_irr.held_gate != null and not b_irr._rev_buffer.is_empty(),
			"E3(c) " + case_name + ": buffered E pending behind threat worker after reopen")
		match case_name:
			"enter": b_irr._on_key(KEY_ENTER)
			"space_guarded":
				b_irr.handed_t = Time.get_ticks_msec() / 1000.0
				b_irr._on_key(KEY_SPACE)
			"space_unguarded":
				b_irr.handed_t = -1.0
				b_irr._on_key(KEY_SPACE)
			"weapon_1": b_irr._on_key(KEY_1)
		_check(b_irr._rev_buffer.is_empty(), "E3(c) " + case_name + ": clears _rev_buffer immediately while busy==false & _threat_busy==true")
		await _release_threat_worker(b_irr, b_irr.held_gate)
		if case_name == "space_unguarded":
			await _finish_playback(b_irr)
			_check(b_irr.plan == null and b_irr._rev_buffer.is_empty(),
				"E3(c) space_unguarded: buffered E never replayed after drain")
		else:
			_check(b_irr.plan == null and b_irr.cmd_calls == cmds_c and b_irr._rev_buffer.is_empty(),
				"E3(c) " + case_name + ": buffered E never replays after threat worker drains (plan=%s, cmds=%d vs %d)" % [str(b_irr.plan), b_irr.cmd_calls, cmds_c])
		_free_bare(b_irr)

	# (d) Window/application focus loss clears pending _rev_buffer cleanly
	for notif: int in [Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT, Node.NOTIFICATION_APPLICATION_FOCUS_OUT]:
		var b_foc := _bare()
		_check(_start_one_hex_move(b_foc), "E3(d) focus-out fixture starts move playback")
		b_foc.hover = Vector2i(99999, 99999)
		b_foc.now_ms = 8600
		b_foc._on_key(KEY_E)
		_check(not b_foc._rev_buffer.is_empty(), "E3(d): E buffered before focus loss")
		b_foc.notification(notif)
		_check(b_foc._rev_buffer.is_empty(), "E3(d): focus loss notification %d clears _rev_buffer" % notif)
		b_foc.now_ms = 8700
		await _finish_playback(b_foc)
		_check(b_foc.plan == null and b_foc._rev_buffer.is_empty(), "E3(d): no replay after focus loss")
		_free_bare(b_foc)

	_item("E3", "threat-worker races after reopen clear older _rev_buffer on newer clicks/turns/irreversible keys, and focus loss clears _rev_buffer")


# ---------------------------------------------------------------- E4. Mid-frame _api_free() reap before _process (direct non-busy path)

func _reap_mid_frame_without_await(b: Bare) -> bool:
	var tid := b._threat_tid
	if tid < 0 or b.held_gate == null:
		return false
	b.held_gate.post()
	var t0 := Time.get_ticks_msec()
	while not WorkerThreadPool.is_task_completed(tid) and Time.get_ticks_msec() - t0 < 2000:
		OS.delay_msec(1)
	if not WorkerThreadPool.is_task_completed(tid):
		return false
	# Exact hover path: _api_free() -> _worker_owns_rules() -> _threat_reap() -> _threat_done()
	# drops _threat_busy to false synchronously BEFORE _process or deferred replay runs.
	return b._api_free() and not b._threat_busy and b._threat_tid == -1


func _test_mid_frame_reap_direct_input_race() -> void:
	# (a) Buffered Hex A pending while _threat_busy -> worker finishes and _api_free() reaps before _process ->
	#     direct non-busy click on Hex B clears _rev_buffer so _replay_rev_buffer never overwrites Hex B with Hex A.
	var b_a := _bare()
	_check(_start_one_hex_move(b_a), "E4(a) fixture starts move playback")
	var pair := _find_two_post_move_hexes(b_a)
	_check(pair.size() == 2, "E4(a) fixture finds two distinct post-move hexes")
	var hex_a: Vector2i = pair[0]
	var hex_b: Vector2i = pair[1]
	var kb: String = b_a.board.key(hex_b.x, hex_b.y)
	var cmds_a := b_a.cmd_calls
	b_a.hover = hex_a
	b_a.now_ms = 9000
	b_a._on_click()
	_check(str(b_a._rev_buffer.get("rev_kind", "")) == "move_preview", "E4(a): Hex A buffered during playback")
	b_a.hold_worker_on_reopen = true
	b_a.now_ms = 9100
	await _finish_playback(b_a)
	_check(not b_a.busy and b_a._threat_busy and not b_a._rev_buffer.is_empty(),
		"E4(a): Hex A pending while threat worker runs after reopen")
	_check(_reap_mid_frame_without_await(b_a) and not b_a._rev_buffer.is_empty(),
		"E4(a): _api_free() reaps threat worker mid-frame with _rev_buffer still pending")
	b_a.hover = hex_b
	b_a._on_click()
	_check(b_a._rev_buffer.is_empty() and b_a.plan != null and b_a.plan_k == kb,
		"E4(a): direct non-busy Hex B click clears _rev_buffer and plans Hex B")
	b_a._replay_rev_buffer(b_a._gen)
	await process_frame
	_check(b_a.plan != null and b_a.plan_k == kb and b_a.cmd_calls == cmds_a and b_a._rev_buffer.is_empty(),
		"E4(a): Hex B is preserved after _replay_rev_buffer and deferred frame (plan_k=%s, want=%s)" % [b_a.plan_k, kb])
	_free_bare(b_a)

	# (b) Buffered E pending while _threat_busy -> mid-frame _api_free() reap -> direct E or HUD rotr
	#     clears _rev_buffer so only 1 facing step applies (never double-turns to 2).
	for route: String in ["key_e", "hud_rotr"]:
		var b_r := _bare()
		_check(_start_one_hex_move(b_r), "E4(b) " + route + " fixture starts move playback")
		var cmds_r := b_r.cmd_calls
		b_r.hover = Vector2i(99999, 99999)
		b_r.now_ms = 9200
		b_r._on_key(KEY_E)
		b_r.hold_worker_on_reopen = true
		b_r.now_ms = 9300
		await _finish_playback(b_r)
		_check(not b_r.busy and b_r._threat_busy and not b_r._rev_buffer.is_empty(),
			"E4(b) " + route + ": buffered E pending while threat worker runs")
		_check(_reap_mid_frame_without_await(b_r) and not b_r._rev_buffer.is_empty(),
			"E4(b) " + route + ": _api_free() reaps mid-frame before _process")
		if route == "key_e":
			b_r._on_key(KEY_E)
		else:
			b_r._on_action("rotr", null)
		_check(b_r._rev_buffer.is_empty() and b_r.plan != null and int(b_r.plan.get("rot", 0)) == 1,
			"E4(b) " + route + ": direct non-busy rotate clears _rev_buffer and applies 1 step")
		b_r._replay_rev_buffer(b_r._gen)
		await process_frame
		_check(b_r.plan != null and int(b_r.plan.get("rot", 0)) == 1 and b_r.cmd_calls == cmds_r and b_r._rev_buffer.is_empty(),
			"E4(b) " + route + ": only 1 facing step remains after _replay_rev_buffer (plan=%s)" % str(b_r.plan))
		_free_bare(b_r)

	# (c) Lapsed Command Space branch clears _rev_buffer unconditionally
	var b_sp := _bare()
	_check(_start_one_hex_move(b_sp), "E4(c) lapsed-Space fixture starts move playback")
	var cmds_sp := b_sp.cmd_calls
	b_sp.hover = Vector2i(99999, 99999)
	b_sp.now_ms = 9400
	b_sp._on_key(KEY_E)
	b_sp.hold_worker_on_reopen = true
	b_sp.now_ms = 9500
	await _finish_playback(b_sp)
	_check(_reap_mid_frame_without_await(b_sp) and not b_sp._rev_buffer.is_empty(),
		"E4(c): mid-frame reap leaves _rev_buffer pending")
	b_sp.cmd_armed_t = Time.get_ticks_msec() / 1000.0 - 5.0
	_check(b_sp._command_lapsed(), "E4(c): fixture enters lapsed Command branch")
	b_sp._on_key(KEY_SPACE)
	_check(b_sp._rev_buffer.is_empty(), "E4(c): lapsed-Command Space clears _rev_buffer")
	b_sp._replay_rev_buffer(b_sp._gen)
	await process_frame
	_check(b_sp.plan == null and b_sp.cmd_calls == cmds_sp and b_sp._rev_buffer.is_empty(),
		"E4(c): buffered E does not replay after lapsed-Command Space")
	_free_bare(b_sp)

	_item("E4", "mid-frame _api_free() reap before _process lets direct clicks, turns, and lapsed-Command Space clear _rev_buffer with zero overwrite")
