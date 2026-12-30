extends SceneTree
# Pack F Axis 1 + Issue 5162 (BUG-A1-01, BUG-A1-02): Opening/victory-hold skip consumption + input mash chaos.
# Run: godot --headless --path godot --script res://scenes/battle/test/chaos_input_mash_check.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Sfx := preload("res://audio/sfx.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const Caches := preload("res://render/static_caches.gd")
const SEEDS: int = 8
const OPEN_KEYS: Array[Key] = [KEY_SPACE, KEY_G, KEY_B, KEY_X, KEY_1]
const HOLD_KEYS: Array[Key] = [KEY_SPACE, KEY_ENTER, KEY_G, KEY_B, KEY_TAB, KEY_Z]
const MASH_KEYS: Array[Key] = [KEY_SPACE, KEY_ENTER, KEY_G, KEY_1, KEY_2, KEY_3, KEY_B, KEY_X, KEY_TAB, KEY_Q, KEY_E, KEY_BACKSPACE]
class ErrorSink extends Logger:
	var lock := Mutex.new(); var rows: Array[String] = []
	func _log_error(fn: String, file: String, line: int, code: String, why: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == Logger.ERROR_TYPE_WARNING: return
		var msg: String = why if why != "" else code
		if not msg.contains("placeholder hull:"): lock.lock(); rows.append("%s:%d %s: %s" % [file.get_file(), line, fn, msg]); lock.unlock()
	func _log_message(_m: String, _err: bool) -> void: pass
class Deck extends CanvasLayer:
	var menu: Variant = null; var menu_tag: String = ""; var ask_panel: Variant = null
	func show_menu(_t: Variant, _items: Variant, _row: Variant, _body: String = "", tag: String = "") -> void: menu = RefCounted.new(); menu_tag = tag
	func hide_menu() -> void: menu = null; menu_tag = ""
	func show_ask(_a: Dictionary) -> void: ask_panel = RefCounted.new()
	func hide_ask() -> void: ask_panel = null
	func toast(_m: String) -> void: pass
	func set_cinematic_mode(_on: bool) -> void: pass
	func over_ui(_p: Vector2) -> bool: return false
class Bare extends Battle:
	signal tick
	var cmd_calls: int = 0; var key_events: int = 0
	func _ready() -> void: set_process(false)
	func _refresh_ui() -> void: _refresh_state()
	func _overlay() -> void: pass
	func _clear_overlay() -> void: pass
	func _clear_fire_feedback() -> void: pass
	func _frame_planning() -> void: pass
	func _on_hover(_p: Vector2) -> void: pass
	func _ray_hex(_p: Vector2, _plate_hover: bool = false) -> Vector2i: return hover
	func _play_log_out(_res: String) -> void: pass
	func _end_flow() -> void: ended = true
	func _quit(_code: int = 0) -> void: quitting = true
	func _sync(view: Dictionary) -> void: V = view; _index_view()
	func _play_batch(bt: Dictionary) -> void:
		if not (bt.get("events", []) as Array).is_empty(): await tick
	func _think() -> Variant: return {"events": api.step(), "view": api.view()}
	func _worker_owns_rules() -> bool: return _threat_busy
	func _api_join() -> bool:
		if _threat_busy and _ptr_depth == 0: _threat_done()
		return super._api_join()
	func _cmd(f: Callable) -> bool: cmd_calls += 1; return super._cmd(f)
	func _on_key_event(e: InputEventKey) -> void: key_events += 1; super._on_key_event(e)
	func unspent() -> Array:
		var out: Array = []
		for s: Dictionary in api.R.alive("player"):
			if not api.R.jt(s.get("activated")) and not api.R.jt(s.get("isSq")): out.append(s["id"])
		return out
	func settle() -> void:
		if _threat_busy: _threat_done()
		for _i: int in 32:
			tick.emit(); _replay_threat_inputs(_gen)
			if not busy and not thinking and _threat_inputs.is_empty(): break
var kit := KIT.new("chaos_input_mash", "res://scenes/battle/test/chaos_input_mash_check.gd")
var sink := ErrorSink.new(); var fails: int = 0; var checks: int = 0
func _init() -> void: GUARD.arm(self, "chaos_input_mash_check", 60.0); OS.add_logger(sink); _run.call_deferred()
func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: fails += 1; printerr("FAIL: " + what)
func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new(); e.keycode = code; e.physical_keycode = code; e.pressed = true; return e
func _mouse(btn: MouseButton, down: bool, pos: Vector2 = Vector2(400.0, 400.0), dbl: bool = false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new(); e.button_index = btn; e.pressed = down; e.position = pos; e.global_position = pos; e.double_click = dbl; return e
func _shuffle_keys(rng: RandomNumberGenerator, src: Array[Key]) -> Array[Key]:
	var out: Array[Key] = src.duplicate()
	for i: int in range(out.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i); var tmp: Key = out[i]; out[i] = out[j]; out[j] = tmp
	return out
func _deal_battle(seed_n: int) -> Bare:
	kit.deal({"seed": 514100 + seed_n, "admiral": "vex", "fleet": ["warden", "penitent", "i_blade"], "fac": "meridian", "enemies": ["h_picket", "h_picket"], "alt": true})
	for s: Dictionary in kit.P: s["speed"] = 3; s["mp"] = 3
	for i: int in kit.E.size(): kit.E[i]["weapons"] = []; kit.E[i]["speed"] = 0; kit.settle(kit.E[i], int(kit.P[i]["q"]) + 3, int(kit.P[i]["r"]), 3)
	var b := Bare.new(); b.api = kit.api; b.api.take_events(); b.api.set_undo(true); b._sync_handoff()
	b.PACE = b._api_tables()["PACE"]; b.can_retreat = true; b.danger_on = false; b.threat_on = false; b.hud = Deck.new(); b.sfx = Sfx.new(); b.board = Battle.Board.new(); b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]: b.add_child(part)
	root.add_child(b); b._sync(b.api.view()); b._hand_over(); return b
func _open_blue(b: Bare) -> Array:
	var out: Array = []
	for st: Dictionary in b.reach_map.values():
		if b._unit_at(int(st["q"]), int(st["r"])).is_empty(): out.append(st)
	return out
func _assert_open_skip_key(b: Bare, k: Key, start_n: int, tag: String) -> void:
	var ke: int = b.key_events; b.cam.home_r = 170.0; b.cam.r = 300.0; b.opening = true; b._opening_live = true; b.handed_t = -1.0; b.cmd_calls = 0; b._unhandled_input(_key(k)); b.settle()
	var u0: Dictionary = b.api.unit(b.sel)
	_check(not b.opening and not b._opening_live and is_equal_approx(b.cam.r, b.cam.home_r) and b.unspent().size() == start_n and b.cmd_calls == 0 and b.key_events == ke and b.armed == -1 and b.mode == "" and not bool(u0.get("braced", false)) and b._just_handed(), "%s: opening %s skip consumed" % [tag, OS.get_keycode_string(k)])
func _assert_open_lmb(b: Bare, dst: Dictionary, tag: String) -> void:
	b.hover = Vector2i(int(dst["q"]), int(dst["r"])); b.cam.home_r = 170.0; b.cam.r = 300.0; b.opening = true; b._opening_live = true; b.handed_t = -1.0; b.cmd_calls = 0; var dn: InputEventMouseButton = _mouse(MOUSE_BUTTON_LEFT, true); var up: InputEventMouseButton = _mouse(MOUSE_BUTTON_LEFT, false)
	b._input(dn); b._unhandled_input(dn); b._input(up); b._unhandled_input(up); _check(not b.opening and is_equal_approx(b.cam.r, b.cam.home_r) and b.plan == null and b.cmd_calls == 0, "%s: opening LMB consumed" % tag)
func _check_skip_leaks() -> void:
	var b: Bare = _deal_battle(99); var start_n: int = b.unspent().size()
	for k: Key in [KEY_SPACE, KEY_G, KEY_B]: _assert_open_skip_key(b, k, start_n, "BUG-A1-01")
	b._unhandled_input(_key(KEY_SPACE)); b.settle(); _check(b.unspent().size() == start_n and b.cmd_calls == 0, "BUG-A1-01: immediate Space double-tap spends 0 ships")
	var prev_sel: String = b.sel; b._unhandled_input(_key(KEY_TAB)); _check(b.sel != "" and b.sel != prev_sel, "BUG-A1-01: Tab cycles ship immediately after opening skip")
	prev_sel = b.sel; b.opening = true; b._opening_live = true; b._unhandled_input(_key(KEY_TAB)); _check(not b.opening and b.sel != "" and b.sel != prev_sel, "BUG-A1-01: Tab during opening ends opening and switches ship")
	var blue: Array = _open_blue(b); _check(not blue.is_empty(), "BUG-A1-01: opening LMB fixture has open blue hex")
	if not blue.is_empty(): _assert_open_lmb(b, blue[0], "BUG-A1-01")
	b.opening = true; b.hud.hide_menu(); b._unhandled_input(_key(KEY_ESCAPE)); _check(not b.opening and b.hud.menu != null, "BUG-A1-01: Esc during opening opens Pause Menu")
	b.opening = true; b._unhandled_input(_key(KEY_ESCAPE)); _check(b.hud.menu == null and b.opening, "BUG-A1-01: Esc closes open Pause Menu while opening")
	b.cam.home_r = 170.0; b.cam.r = 300.0; b.opening = true; b._opening_live = false; b.select(b.sel, "roster"); _check(b.opening and is_equal_approx(b.cam.r, 300.0), "BUG-A1-01: bare opening stays intact on roster pick")
	b._opening_live = true; b.select(b.sel, "roster"); _check(not b.opening and not b._opening_live and is_equal_approx(b.cam.r, b.cam.home_r), "BUG-A1-01: live opening roster pick clears opening and resets cam.r to home_r")
	b.ended = true; b._final_visual_hold = true; b.hud.hide_menu(); b._unhandled_input(_key(KEY_ESCAPE)); _check(b.hud.menu != null and b._final_visual_hold, "BUG-A1-02: Esc during _final_visual_hold opens Pause Menu")
	b.hud.hide_menu(); var ke: int = b.key_events; b._unhandled_input(_key(KEY_SPACE)); _check(not b._final_visual_hold and b.key_events == ke and b.hud.menu == null, "BUG-A1-02: Space clears hold and is consumed"); b._final_visual_hold = true; b._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true)); _check(not b._final_visual_hold and b.hud.menu == null, "BUG-A1-02: LMB clears hold cleanly"); b.sfx.free(); b.free()
func _run_battle_mash() -> void:
	for n: int in range(1, SEEDS + 1):
		var rng := RandomNumberGenerator.new(); rng.seed = 516200 + n; var b: Bare = _deal_battle(n); var start_n: int = b.unspent().size(); var blue0: Array = _open_blue(b); var oseq: Array[Key] = _shuffle_keys(rng, OPEN_KEYS)
		for oi: int in 2: _assert_open_skip_key(b, oseq[oi], start_n, "seed %d" % n)
		if not blue0.is_empty(): _assert_open_lmb(b, blue0[rng.randi() % blue0.size()], "seed %d" % n)
		b.cam.home_r = 170.0; b.cam.r = 290.0; b.opening = true; b._opening_live = true; var s0: String = b.sel
		if n % 2 == 1: b._unhandled_input(_key(KEY_TAB)); _check(not b.opening and is_equal_approx(b.cam.r, b.cam.home_r) and b.sel != "" and b.sel != s0, "seed %d: opening Tab switched ship" % n)
		else: b._unhandled_input(_key(KEY_ESCAPE)); _check(not b.opening and is_equal_approx(b.cam.r, b.cam.home_r) and b.hud.menu != null, "seed %d: opening Esc opened Pause" % n); b._unhandled_input(_key(KEY_ESCAPE))
		b.handed_t = Time.get_ticks_msec() / 1000.0
		for k: Key in [KEY_SPACE, KEY_SPACE, KEY_G, KEY_G]: b._unhandled_input(_key(k))
		b._on_hud_action("end", null); b._on_hud_action("end", null); b.settle(); _check(b.unspent().size() == start_n, "seed %d: handover guard blocked early End Ship" % n)
		b.handed_t = -1.0; b._unhandled_input(_key(KEY_SPACE)); b._unhandled_input(_key(KEY_SPACE)); b.settle(); _check(b.unspent().size() == start_n - 1, "seed %d: double Space ended 1 ship" % n)
		var blue: Array = _open_blue(b)
		if not blue.is_empty():
			var dst: Dictionary = blue[rng.randi() % blue.size()]; b.hover = Vector2i(int(dst["q"]), int(dst["r"])); b._on_click(); b._unhandled_input(_key(KEY_ENTER)); var cmds_busy: int = b.cmd_calls; b._threat_busy = true; b._threat_pending_version = int(b.api.version)
			for k: Key in _shuffle_keys(rng, MASH_KEYS): b._unhandled_input(_key(k))
			b._unhandled_input(_key(KEY_ESCAPE))
			for down: bool in [true, false, true, false]:
				var lm: InputEventMouseButton = _mouse(MOUSE_BUTTON_LEFT, down, Vector2(400.0, 400.0), true); var rm: InputEventMouseButton = _mouse(MOUSE_BUTTON_RIGHT, down); b._input(lm); b._unhandled_input(lm); b._input(rm); b._unhandled_input(rm)
			b.hud.hide_menu(); b.settle(); _check(not b.busy and b.cmd_calls == cmds_busy and b.api.halted == "", "seed %d: playback mash settled cleanly" % n)
		b.hud.show_menu("Menu", [], 0); var cm: int = b.cmd_calls
		for k: Key in _shuffle_keys(rng, MASH_KEYS): b._unhandled_input(_key(k))
		_check(b.cmd_calls == cm and b.hud.menu != null, "seed %d: Esc menu blocked order keys" % n); b._unhandled_input(_key(KEY_ESCAPE)); _check(b.hud.menu == null, "seed %d: Esc closed menu" % n)
		b.hud.show_ask({"kind": "may", "opts": [{"id": "yes"}, {"id": "no"}]}); cm = b.cmd_calls
		for k: Key in [KEY_SPACE, KEY_G, KEY_B, KEY_X]: b._unhandled_input(_key(k))
		_check(b.cmd_calls == cm, "seed %d: Ask prompt blocked order keys" % n); b.hud.hide_ask()
		var vk: Key = HOLD_KEYS[rng.randi() % HOLD_KEYS.size()]; var ke2: int = b.key_events; b.ended = true; b._final_visual_hold = true; b._unhandled_input(_key(vk))
		_check(not b._final_visual_hold and b.key_events == ke2 and b.hud.menu == null, "seed %d: victory hold %s consumed" % [n, OS.get_keycode_string(vk)])
		b._final_visual_hold = true; b._unhandled_input(_key(KEY_ESCAPE)); _check(b.hud.menu != null and b._final_visual_hold, "seed %d: victory hold Esc opened Pause" % n); b.sfx.free(); b.free()
func _run_campaign_mash() -> void:
	root.size = Vector2i(1920, 1080); var c := Campaign.new(); _check(c.load_tables() == "", "campaign tables load"); c.persist_on = false; c.fixed_clock = true; c.teaching_tips = false
	for s: int in range(1, 20):
		c.rng.rnd_seed(s); c.newRun("vex", "sunward", {}, false); c.ACT_enterNode(str(c.availableNodes()[0]))
		if c.availableNodes().size() >= 2: break
	c.modal_d = null; c.B = null; c.mapScreen(); var ui := CampaignUI.new(); ui.use_3d_map = false; root.add_child(ui); ui.bind(c); ui.teaching.disabled = true; ui.map3d.intel = CampaignUI.Map3D.Intel.new(c); ui.render(); await process_frame
	var p0: String = ui.picked; _check(ui._routes.size() >= 2 and p0 != "", "campaign map fixture has >= 2 routes"); ui.map3d.visible = true; ui.map3d.backdrop = false; ui.map3d._flying = true
	for k: Key in [KEY_1, KEY_2, KEY_ENTER, KEY_SPACE, KEY_ESCAPE]: ui._unhandled_input(_key(k))
	ui._route_click_id = p0; ui._route_click_rect = Rect2(0.0, 0.0, 1920.0, 1080.0); ui._input(_mouse(MOUSE_BUTTON_LEFT, true, Vector2(120.0, 220.0), true))
	_check(ui.picked == p0 and str(c.page.get("kind", "")) == "map", "map: _flying blocked route switch and double jump")
	ui.map3d._flying = false; ui.map3d.loading = true; ui._unhandled_input(_key(KEY_2)); _check(ui.picked == p0, "map: loading cover blocked blind digit route pick"); ui.map3d.loading = false; ui.map3d.visible = false
	c.show_modal("retreat", {}, [["c3retreatNo", "", 1], ["c3retreatYes", "", 1]])
	for k: Key in [KEY_1, KEY_ENTER, KEY_SPACE, KEY_ESCAPE]: ui._unhandled_input(_key(k))
	_check(c.modal_d != null and str(c.modal_d["kind"]) == "retreat", "modal: stale-modal guard swallowed unrendered input")
	ui.render(); await process_frame; ui._unhandled_input(_key(KEY_ESCAPE)); _check(c.modal_d == null, "modal: Esc dismissed rendered modal"); ui.queue_free(); await process_frame; await process_frame
func _run() -> void:
	KeyBindings.reset_all(); _check(kit.load_rules() == "", "battle rules load"); _check_skip_leaks(); _run_battle_mash(); await _run_campaign_mash()
	KeyBindings.reset_all(); Caches.clear_all(); kit.close(); OS.remove_logger(sink); _check(sink.rows.is_empty(), "zero engine errors (%d: %s)" % [sink.rows.size(), sink.rows.slice(0, 3)])
	print("chaos_input_mash_check: %d checks, %d failed" % [checks, fails]); quit(1 if fails > 0 else 0)
