extends SceneTree
# Issue 4681: exercise the battle's input dispatch, camera rig, music feed and watchdog.
const Battle := preload("res://scenes/battle/battle.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const RulesApi := preload("res://rules/battle_api.gd")
const Guard := preload("res://tools/ci/check_guard.gd")
const HOME := Vector3(-50, 0, 25)
const CUT := Vector3(20, 2, 15)
const CENTRE := Vector2(480, 270)

class Deck extends CanvasLayer:
	var menu
	var ask_panel
	func over_ui(_at: Vector2) -> bool: return false
	func letterbox(_on: bool) -> void: pass
	func banner(_text: String, _col: Color, _duration: float) -> void: pass
	func toast(_text: String) -> void: pass


class Effects extends Node:
	var skips := 0
	func skip_death_slowmo() -> void: skips += 1
	func rift_in(_id: String, _scale: float, _delay: float) -> float: return 1.0
	func play(_name: String, _args: Dictionary) -> void: pass


class Score extends "res://music/music_player.gd":
	var last := {}
	func feed(data: Dictionary) -> float:
		last = data
		return super.feed(data)


class Stage extends Battle:
	var orders := 0
	var stops := 0
	var releases := 0

	func _ready() -> void:
		set_process(false)
		cam = CamRig.new()
		cam.manual_input.connect(_on_manual_camera)
		board = Board.new()
		hud = Deck.new()
		sfx = Effects.new()
		gfx = sfx
		for child in [cam, board, hud, sfx]:
			add_child(child)
		cam.set_process(false)
		recording_cue.connect(func(kind: String, _label: String):
			if kind == "cut_end": releases += 1)

	func _make_view(_u: Dictionary) -> void: pass
	func _float(_id, _text: String, _col: Color, _dy := 0.0) -> void: pass
	func _on_hover(_p: Vector2) -> void: pass
	func _on_click() -> void: orders += 1
	func _on_key_event(_e: InputEventKey) -> void: orders += 1
	func _show_recovery(_message: String, _reason: String) -> void: stops += 1
	func _error(_message: String) -> void: pass
	func _finish(_result: Dictionary) -> void: pass


var failures := 0


func _initialize() -> void:
	Guard.arm(self, "dd14_battle_ux_lock_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	root.size = Vector2i(960, 540)
	var b := Stage.new()
	b.api = RulesApi.new()
	root.add_child(b)
	_check(b.api.load_rules() == "", "load battle rules")
	b.api.new_battle_scenario("s1")
	b.V = b.api.view()
	_check_pause(b)
	_check_kill(b)
	await _check_arrival(b)
	_check_music(b)
	_check_sleep(b)
	b.free()
	await _check_pause_settings()
	if failures == 0:
		print("PASS: DD14 held cut input, friendly arrival, flagship urgency, sleep and F9 replay")
	quit(0 if failures == 0 else 1)


func _check_pause(b: Stage) -> void:
	b._threat_busy = true
	b._queue_threat_input(b._on_click)
	b._threat_busy = false
	paused = true
	b._replay_threat_inputs(b._gen)
	_check(b.orders == 0 and b._threat_inputs.size() == 1, "F9 holds the waiting press")
	paused = false
	b._replay_threat_inputs(b._gen)
	b._replay_threat_inputs(b._gen)
	_check(b.orders == 1 and b._threat_inputs.is_empty(), "one press plays on resume")
	b._threat_busy = true
	b._queue_threat_input(func(): paused = true)
	b._queue_threat_input(b._on_click)
	b._threat_busy = false
	b._replay_threat_inputs(b._gen)
	_check(paused and b.orders == 1 and b._threat_inputs.size() == 1, "pause between two presses stops replay immediately")
	paused = false
	b._replay_threat_inputs(b._gen)
	_check(b.orders == 2 and b._threat_inputs.is_empty(), "the second press survives a mid-replay pause")
	b.orders = 0


func _check_pause_settings() -> void:
	root.size = Vector2i(1920, 1080)
	var b := BattleScene.instantiate() as Battle
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 1001, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.start_default()
	while not b._ready_for_input() or b.opening:
		await process_frame
	b.select("x04")
	var key: String = b.board.key(6, 11)
	var reach := b.reach_map.duplicate()
	var orders: Array = b.hud.ledger.ship.orders
	_check(reach.has(key) and orders.any(func(o): return o.act == "brace" and o.on), "fixture has a move and Brace")
	var version: int = b.api.version
	paused = true
	b._pause_setting_changed("speed")
	await process_frame
	_check(b.reach_map == reach and b.board.style_over.has(key) and b.hud.ledger.ship.orders == orders,
		"changing speed while paused preserves the blue hexes and ready orders")
	b.hover = Vector2i(6, 11)
	b._on_key(KEY_E)
	b._on_click()
	b._on_hud_action("brace", null)
	_check(b.api.version == version and b.plan == null and b.hover_pick.is_empty() and b._threat_inputs.is_empty(),
		"live orders cannot plan, queue or act behind Pause")
	paused = false
	_check(b.reach_map == reach and b.hud.ledger.ship.orders == orders, "Resume needs no extra refresh")
	b.hover = Vector2i(6, 11)
	b._on_click()
	_check(b.plan_k == key, "the first click after Resume plans the move")
	b.queue_free()
	await process_frame


func _cut(b: Stage) -> void:
	b.cam_director.reset()
	b.cam.t = HOME
	b.cam.r = 170.0
	b.cam.snap()
	b._cine_enter({"a": 0.4, "b": 0.8, "r": 60.0, "t": CUT}, true)
	b.cam.snap()
	b._kill_hold()
	b.releases = 0
	b.gfx.skips = 0
	b.orders = 0


func _mouse(button: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = CENTRE
	event.pressed = down
	root.push_input(event, true)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)


func _released(b: Stage, label: String) -> void:
	_check(not b._kill_cut_holding() and b.cine_saved.is_empty() and b.releases == 1 and b.gfx.skips == 1,
		label + " ends the cut and slow motion once")
	_check(b.orders == 0 and not b._board_press and not b._rmb_press and not b._kill_panning,
		label + " sends no key or click to battle")


func _check_kill(b: Stage) -> void:
	for code in [KEY_ESCAPE, KEY_SPACE, KEY_K, KEY_G]:
		_cut(b)
		_key(code)
		_check(root.is_input_handled(), "skip key consumed " + str(code))
		_released(b, str(code))
		_check(b.cam.t == HOME, "skip restores the saved pose")
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		_cut(b)
		_mouse(button, true)
		_check(root.is_input_handled(), "skip click consumed")
		_mouse(button, false)
		_released(b, "click")
	for code in [KEY_W, KEY_LEFT]:
		_cut(b)
		_key(code)
		var action := &"vs_cam_up" if code == KEY_W else &"vs_cam_left"
		Input.action_press(action)
		b.cam._process(0.05)
		Input.action_release(action)
		_released(b, "keyboard pan")
		_check(b.cam.r == 60.0 and b.cam.t != CUT and b.cam_director.manual_active(b.game_t), "pan moves from the cut")
	_cut(b)
	Input.action_press(&"vs_cam_right")
	b.cam._process(0.05)
	Input.action_release(&"vs_cam_right")
	_released(b, "pan already held")
	_check(b.cam.r == 60.0 and b.cam.t != CUT, "an already-held pan also moves from the cut")
	_cut(b)
	_mouse(MOUSE_BUTTON_WHEEL_UP, true)
	_released(b, "zoom")
	_check(b.cam.r < 60.0 and b.cam_director.manual_active(b.game_t), "wheel zooms from the close view")
	_cut(b)
	_mouse(MOUSE_BUTTON_LEFT, true)
	var drag := InputEventMouseMotion.new()
	drag.relative = Vector2(50, 0)
	drag.position = CENTRE + drag.relative
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(drag, true)
	_check(not b._board_press and b._kill_panning, "a skip drag never arms a board order")
	_mouse(MOUSE_BUTTON_LEFT, false)
	_released(b, "drag")
	_check(b.cam.r == 60.0 and b.cam.t != CUT and b.cam_director.manual_active(b.game_t), "drag pans from the cut")


func _check_arrival(b: Stage) -> void:
	var ally := {"id": "friend", "name": "Escort", "q": 3, "r": 6, "side": "player"}
	b._arrival_keys = {"5,0": true}
	b.board.set_arrival(b._arrival_keys, "enemy")
	for mode in ["off", "on", "manual", "already manual"]:
		b.cam_director.reset()
		b.follow = mode != "off"
		b.cam.t = HOME
		b.cam.snap()
		if mode == "already manual":
			b._on_manual_camera()
		b._arrive([ally])
		if mode == "off":
			_check(b.cam.t == HOME and b.board.arrival_key == "player|3,6" and b.board.arrival_edge.visible,
				"Follow off keeps framing and marks the arrival")
		elif mode == "already manual":
			_check(b.cam.t == HOME, "manual camera control also blocks the initial glide")
		else:
			_check(b.cam.t == b.board.hex_world(3, 6), "Follow on glides to the ally")
		if mode == "manual":
			b.cam.pan_by(20, 0)
		var expected: Vector3 = b.cam.t if mode == "manual" else HOME
		await create_timer(1.65).timeout
		_check(b.cam.t == expected and b.board.arrival_key == "enemy|5,0", "arrival preserves the next warning and respects " + mode)
	_check(b.releases == 1 and b.gfx.skips == 1, "expired kill timers never release a skipped cut again")


func _check_music(b: Stage) -> void:
	var score := Score.new()
	b.music = score
	var flag := {"side": "player", "flagship": true, "dead": false, "squadron": false, "hp": 20, "maxHp": 100, "q": 1, "r": 0}
	var escort := flag.duplicate()
	escort.merge({"flagship": false, "hp": 100}, true)
	var foe := escort.duplicate()
	foe.merge({"side": "enemy", "q": 12}, true)
	b.V = {"units": [flag, escort, foe]}
	b._music_feed()
	var damaged := score.intensity
	flag.merge({"dead": true, "rising": 3}, true)
	b._music_feed()
	_check(score.intensity > damaged and score.last.hull == 0.5 and score.last.flagship == 0.0 and score.last.mine == 1,
		"a destroyed flagship contributes zero hull but still weighs in the mix")
	var lost := score.last
	escort.dead = true
	var relief := escort.duplicate()
	relief.dead = false
	b.V.units.append(relief)
	b._music_feed()
	_check(is_equal_approx(score.last.hull, 1.0 / 3.0) and score.last.mine == 1, "a lost escort still counts against fleet hull")
	b.V.units.pop_back()
	escort.dead = false
	for field in ["fled", "treeOff", "squadron"]:
		var extra := escort.duplicate()
		extra[field] = true
		extra["q"] = foe.q
		b.V.units.append(extra)
	b._music_feed()
	_check(score.last == lost, "fled ships, reserves and wings add neither hull nor contact")
	flag.merge({"dead": false, "hp": 80, "rising": null}, true)
	b._music_feed()
	_check(score.last.mine == 2 and score.last.hull == 0.9 and score.last.flagship == 0.8 and score.intensity < damaged,
		"Eclipse revival restores living hull once")
	b.music = null
	score.free()


func _check_sleep(b: Stage) -> void:
	b.busy = true
	b.softlock_s = 60.0
	# Vary where suspension lands. Only the sum of awake steps determines recovery.
	for elapsed in range(61):
		var start := 100.0 + elapsed * 2000.0
		b.last_progress = start
		_check(not b._watch_progress(start + elapsed) and not b._watch_progress(start + elapsed + 900.0),
			"sleep after %d s is harmless" % elapsed)
		_check(not b._watch_progress(start + 960.0) and b._watch_progress(start + 961.0),
			"recover after 61 awake seconds including the first %d" % elapsed)
	_check(b.stops == 61, "one recovery for every multi-frame stall")
	b.bot = true
	b.last_progress = 200000.0
	_check(b._watch_progress(200061.0) and b.result.get("result") == "softlock", "bot deadline still counts a single large gap")
