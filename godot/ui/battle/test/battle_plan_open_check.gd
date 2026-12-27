extends "res://scenes/battle/test/deck_feed_check.gd"
## EDA-3. Real rules, refresh, viewport input and HUD. Inherit the feed check's model-free battle and error guard.
## --proof DIR writes 1:1 views of the boss encounter at both player scales.
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")

const Scale := preload("res://ui/ui_scale.gd")
const PillCheck := preload("res://ui/battle/test/threat_pill_check.gd")
const Caches := preload("res://render/static_caches.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const WINDOWS := [[1920, 1080, 0.9], [1920, 1080, 1.0], [1920, 1080, 1.15], [1920, 1080, 1.3],
	[1280, 720, 1.0], [1280, 720, 1.3], [2560, 1440, 1.0], [1280, 1024, 1.0], [1280, 1024, 1.15],
	[1280, 1024, 1.3], [1024, 768, 1.3], [3440, 1440, 1.0]]
var actions := []
var behind := PillCheck.Behind.new()


# Exercise the real encounter reset, then stop before loading any models.
class RestartBoard extends Battle.Board:
	func build(_rules, _slice := false, _saved_wrecks := {}) -> void:
		get_parent().stop_build()


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	var b := await _battle(["penitent", "harrow", "cathedral"], ["d_boss", "d_jackal"])
	var h: Hud = b.hud
	h.comms_still = true
	h.action.connect(func(n, arg): actions.append([n, arg]))
	root.add_child(behind)
	b.opening = false
	b.roles_opened = true
	var R = b.api.R
	b.api.new_battle_scenario({"seed": 4813, "sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow", "cathedral", "d_totality"],
		"fac": "eclipse", "enemies": ["d_boss", "d_jackal"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss"})
	b.boss_fight = b._api_battle_kind() == "boss"
	_show(b, R.caps("player")[0].id)
	for u in R.B.units: b.views[u.id].code = Hud.BattlePlanCard._code(u)
	_feed(b)
	_check(not h.plan_card.visible, "closed at first handover")
	PillCheck._warn(R)
	_show(b, b.sel)
	b._watch_hold = true
	await b._play_event(R.events.filter(func(e): return e.t == "command_warning").back())
	_check(h._plan_spec.threat == h.threat_pill.info and h.threat_pill.info.get("kind") == &"command", "warning and plan update in the same batch")
	b._watch_hold = false
	_feed(b)
	await _settled_hud()
	_check(h.watch_rect().has_area() and not h.plan_card.visible, "a warning never opens the plan")
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--proof":
		await _proof(h, args[1])
	else:
		await _entries(b, true)
		await _pinned_log(b)
		await _layers(b)
		await _matrix(b)
		await _stack(b)
		await _departure(b, false)
		await _hunter(b)
		await _restart(b)
		_check(actions.is_empty() and behind.clicks == 0, "board clicks %d, battle actions %s" % [behind.clicks, actions])
		_item("INPUT", "all clicks stayed on the HUD")
	behind.free()
	_close(b)
	Caches.clear_all()
	OS.remove_logger(sink)
	_check(sink.errors.is_empty(), str(sink.errors.slice(0, 3)))
	_item("LOG", "no engine or script errors")
	print("battle_plan_open_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


func _settled_hud() -> void:
	for i in 3: await process_frame


func _click(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		root.push_input(e)


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.pressed = down
		root.push_input(e)


func _bytes(b: Bare) -> PackedByteArray:
	var R = b.api.R
	return var_to_bytes([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, b.api.phase, b.api.version,
		b.sel, b.armed, b.mode, b.plan, b.aims, b._threat_inputs.size()])


func _entries(b: Bare, boss: bool) -> void:
	var h: Hud = b.hud
	var l: Hud.Ledger = h.ledger
	var row := l.plan_row
	var name := "Sector boss" if boss else "Hunter"
	_check(row.has_area() and l.foe_r.encloses(row) and l.hits[l.hit_at(row.get_center())].act == "plan", name + " row takes clicks")
	_check(l.items.any(func(it): return it.t == name), name + " label")
	if boss:
		_check(l.marks.any(func(m): return m.get("id") == "crown" and row.encloses(m.r)), "KEEL crown inside the boss row")
	else:
		_check(l.hits[l.hit_at(row.get_center())].tip == l._hunter_tip(), "Hunter hover retained")
		h.set_watch({})
		h.label_blockers()   # cache a clean ledger before opening the card alone
		_check(h._lb_simple, "no other overlay to invalidate the label cache")
	var before := _bytes(b)
	var entries := [[l, row, name]]
	if boss: entries.append([h.threat_pill, h.watch_rect(), "warning"])
	for entry in entries:
		var at: Vector2 = entry[1].get_center()
		_check(h.over_ui(at), entry[2] + " stops board input")
		_click(at)
		await _settled_hud()
		_check(h.plan_card.visible and h.plan_card.spec.kind == (&"boss" if boss else &"hunter"), entry[2] + " opens by click")
		var card := h.plan_card.get_global_rect()
		_check(h.over_ui(card.get_center()), "card stops board input")
		_check(card in h.label_blockers() and not h._lb_simple, "labels avoid the plan even on a bare ledger")
		_click(card.get_center())
		_check(h.plan_card.visible, "the diagram is read only")
		_click(card.position + h.plan_card.layout.boxes.close.get_center() * h.k)
		_check(not h.plan_card.visible and not h.plan_card.hot, "close X clears hover")
		entry[0].grab_focus()
		_key(KEY_ENTER)
		_check(h.plan_card.visible, entry[2] + " opens with focus and Enter")
		_key(KEY_ENTER)
		_check(not h.plan_card.visible and not entry[0].has_focus(), "toggle clears focus")
		entry[0].grab_focus()
		_key(KEY_SPACE)
		h.plan_card.grab_focus()
		_key(KEY_SPACE)
		_check(not h.plan_card.visible, "focused close X")
	_check(_bytes(b) == before, "battle, events and RNG byte-equal after clicks, hover and keys")
	_item(name, "click, focus, Enter, close and purity")


func _pinned_log(b: Bare) -> void:
	var h: Hud = b.hud
	var l: Hud.Ledger = h.ledger
	_check(root.size == Vector2i(1920, 1080) and h.k == 1.0 and l.ship.weapons.size() == 3 and l._armed().is_empty(), "default three-gun layout")
	for already_open in [false, true]:
		h.pin_target(b._ship_card_info(b._plan_last.unit), Vector2(700, 400))
		await _settled_hud()
		var folded := l.log_r.size.y
		if already_open:
			_click(l.log_r.get_center())
			await _settled_hud()
		_check(l.pin_log_open == already_open and (l.log_r.size.y > folded) == already_open, "starting pinned log state")
		_click(h.watch_rect().get_center())
		await _settled_hud()
		# Issue 4830: over the live deck the plan opens beside a log that is already open. Opening the log always puts the plan away.
		_check(h.plan_card.visible and not l.plan_compact and not l.plan_folds_log and (l.log_r.size.y > folded) == already_open, "the plan opens beside the log without compacting the deck")
		if not already_open:
			_click(l.log_r.get_center())
			await _settled_hud()
		_check(h.plan_card.visible == already_open and h.is_target_pinned() and l.pin_log_open and l.log_r.size.y > folded and not h._plan_rect().intersects(l.log_r), "one click expands the pinned log and puts the plan away, previously open %s" % already_open)
		_check(not l.log_collapsed and not h.log_collapsed, "saved log setting unchanged")
		if h.plan_card.visible: h._close_plan()
		h.unpin_target()
	_item("PINNED LOG", "first click restores the full log from either pin state")


func _layers(b: Bare) -> void:
	var h: Hud = b.hud
	var R = b.api.R
	h.pin_target(b._ship_card_info(b._plan_last.unit), Vector2(700, 400))
	_click(h.watch_rect().get_center())
	_check(h.plan_card.visible and h.is_target_pinned(), "plan and pin together")
	_key(KEY_ESCAPE)
	_check(not h.plan_card.visible and h.is_target_pinned(), "live Esc closes the plan before the pin")
	_key(KEY_ESCAPE)
	_check(not h.is_target_pinned(), "second Esc unpins the target")
	b.api.phase = "enemy"
	_feed(b)
	await _settled_hud()
	var before := _bytes(b)
	_click(h.watch_rect().get_center())
	_check(h.plan_card.visible and _bytes(b) == before and not b.skip, "enemy turn inspection never hurries play")
	b.api.phase = "player"
	var old: String = h.plan_card.spec.player
	var other: Dictionary = R.caps("player")[-1]
	_show(b, other.id)
	b.batches.append({})
	_check(b._plan_info().player == old, "waiting batch keeps last pick")
	b.batches.clear()
	b._watch_hold = true
	_check(b._plan_info().player == old, "playing batch keeps last pick")
	b._watch_hold = false
	b.thinking = true
	_check(b._plan_info().player == old, "worker owns rules")
	b.thinking = false
	_feed(b)
	_check(h.plan_card.visible and h.plan_card.spec.player != old and h.plan_card.spec.player == Hud.BattlePlanCard._code(other), "picked hull updates live")
	for layer in ["cut", "cinematic", "end", "skill", "log"]:
		match layer:
			"cut": h.letterbox(true)
			"cinematic": h.set_cinematic_mode(true)
			"end": h.show_end("Victory", "The enemy command ship is gone.", true)
			"skill": h.show_ask({"kind": "skill_target", "key": "ally", "n": "Choose a ship", "opts": []})
			"log": h.toggle_log()
		await _settled_hud()
		_check(not h.plan_card.visible and (layer == "log" or not h.threat_pill.visible), layer + " keeps the plan away")
		match layer:
			"cut": h.letterbox(false)
			"cinematic": h.set_cinematic_mode(false)
			"end": h.hide_end()
			"skill": h.hide_ask()
			"log": h.toggle_log()
		await _settled_hud()
		_check(h.plan_card.visible, layer + " restores open plan")
	var main := PillCheck.StandInMain.new()
	root.add_child(main)
	var pause := PillCheck.PauseMenu.open(main, {"pause": true, "exits": []})
	h.hold_menu(pause)
	_check(h.plan_card.visible and pause.layer > h.layer, "Pause above plan")
	pause.close()
	await _settled_hud()
	main.free()
	_item("LAYERS", "live Esc, worker, batch, selection, enemy, cut, Cinema, end, skill and pause")


func _matrix(b: Bare) -> void:
	var h: Hud = b.hud
	var second_row := false
	var pin: Dictionary = b._ship_card_info(b._plan_last.unit)
	h.set_legend("Engagement", PillCheck.AIM, PillCheck.KEY)
	h.show_tipcard("plan", "Tactical notice", "Click an enemy to aim.")
	for pair in WINDOWS:
		root.size = Vector2i(pair[0], pair[1])
		Scale.set_player(pair[2])
		h._rebuild()
		await _settled_hud()
		_check(h.plan_card.visible and h.plan_card.k == Scale.k_for(root.size), "rebuild keeps open and scaled " + str(pair))
		for pinned in [false, true]:
			if pinned: h.pin_target(pin, Vector2(root.size) * 0.5)
			else: h.unpin_target()
			h.toast("The enemy fleet is moving.")
			await _settled_hud()
			var l: Hud.Ledger = h.ledger
			var card := h.plan_card.get_global_rect()
			var pill := h.watch_rect()
			var where := "%s pin %s" % [pair, pinned]
			# Issue 4830: over the live deck the whole plan fits here. deck_live_check.gd has the short form, beside an aimed enemy's card.
			_check(h.plan_card.size.y >= h.plan_card.full_height, where + " whole plan")
			_check(not h.deck_collapsed and not h.log_collapsed, where + " saved preferences unchanged")
			_check(h.is_target_pinned() == pinned and h.legend.visible and h.tipcard.visible, where + " neighbours visible")
			_check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(card), where + " in bounds")
			_check(h.over_ui(card.get_center()) and h.over_ui(pill.get_center()), where + " HUD owns both")
			var obstacles: Array = l.blockers + [h.target_card.pinned_rect(), h.legend.get_global_rect(), h.tipcard.get_global_rect(), h.toast_lbl.get_global_rect(), pill]
			for r: Rect2 in obstacles:
				if r.has_area() and r.intersects(card):
					_check(false, where + " plan %s overlaps %s" % [card, r])
			if pill.position.y > l.turn_r.end.y:
				second_row = true
				var fitted := h.threat_pill.spec
				h._layout()
				_check(is_same(fitted, h.threat_pill.spec), "second row keeps its fitted marks")
				_click(pill.get_center())
				_check(not h.plan_card.visible, "second row closes by click")
				_click(pill.get_center())
				_check(h.plan_card.visible, "second row reopens by click")
			if pair == [1920, 1080, 1.0]:
				_check(card.end.x == 1902 and card.position.y == l.foe_r.end.y + 10, "right aligned beneath foe")
	_check(second_row, "narrow window seats pill in row two")
	h.unpin_target()
	h.hide_tipcard()
	h.set_legend("", "", [])
	_item("MATRIX", "12 window and scale pairs with and without target")


func _stack(b: Bare) -> void:
	var h: Hud = b.hud
	var pin: Dictionary = b._ship_card_info(b._plan_last.unit)
	var spec: Dictionary = b._plan_last.duplicate(true)
	spec.threat = {}
	var expanded := false
	var log_only := false
	for armed in [-1, 0]:
		b.armed = armed
		_feed(b)
		for pair in WINDOWS:
			root.size = Vector2i(pair[0], pair[1])
			Scale.set_player(pair[2])
			h._rebuild()
			await _settled_hud()
			var l: Hud.Ledger = h.ledger
			_check(l.ship.weapons.size() == 5 and l._armed().is_empty() == (armed < 0), "five-gun fixture and prompt")
			for hunter in [false, true]:
				h.set_hunter({"name": "Marshal Valk"} if hunter else {})
				for warned in [false, true]:
					h.set_watch(b._watch_last if warned else {})
					h.set_plan(b._plan_last if warned else spec)
					for pinned in [false, true]:
						if pinned: h.pin_target(pin, Vector2(root.size) * 0.5)
						else: h.unpin_target()
						var where := "%s armed %d hunter %s warning %s pin %s" % [pair, armed, hunter, warned, pinned]
						_stack_case(h, false, where + " closed")
						var guns := l.weapons_r
						_stack_case(h, true, where + " open")
						if l.plan_folds_log and not l.plan_compact:
							_check(guns == l.weapons_r, where + " folding the log alone suffices")
							log_only = true
						if pinned and l.plan_compact and not expanded:
							var button := l.log_r.position + Vector2(12, 12)
							_check("Expand the battle log" in l.hits[l.hit_at(button)].tip, "pinned compact log button")
							_click(button)
							h._layout()
							_check(not h.plan_card.visible and h.is_target_pinned() and l.pin_log_open and not l.plan_compact, "one click opens the log, restores the stack and keeps the pin")
							expanded = true
	_check(expanded, "exercised the pinned log button")
	_check(log_only, "exercised folding only the log")
	h.unpin_target()
	b.armed = -1
	_feed(b)
	if not h.plan_card.visible: h._toggle_plan()
	_item("STACK", "five guns, armed prompt, both enemy rows, warning and pin combinations")


func _stack_case(h: Hud, opened: bool, where: String) -> void:
	if h.plan_card.visible != opened: h._toggle_plan()
	h._layout()
	var l: Hud.Ledger = h.ledger
	var rect := h._plan_rect()
	var pill := h.watch_rect()
	_check(rect.has_area() == opened and l.log_r.has_area(), where + " plan and log visibility")
	# Issue 4830: the live deck's groups differ in height, and with the plan open the log may stand on the ones right under it.
	var floor_y := l.right_deck_top_raw()
	if opened and l.plan_compact:
		floor_y = [l.rail_r, l.weapons_r, l.orders_r, l.end_r].filter(func(r: Rect2) -> bool: return r.has_area() and r.end.x > l.log_r.position.x) \
			.reduce(func(y: float, r: Rect2) -> float: return minf(y, r.position.y), INF)
	_check(l.log_r.end.y <= floor_y and not l.log_r.intersects(l.foe_r), where + " log between foe and guns")
	for obstacle: Rect2 in l.blockers + [h.target_card.pinned_rect()]:
		if not obstacle.has_area(): continue
		_check(not pill.intersects(obstacle), where + " pill overlaps " + str(obstacle))
		_check(not rect.intersects(obstacle), where + " plan overlaps " + str(obstacle))
	if opened:
		_check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(rect) and not rect.intersects(pill), where + " plan in bounds and clear of pill")


func _departure(b: Bare, fled: bool) -> void:
	var h: Hud = b.hud
	var foe: Dictionary = b.api.R._unitById(b._plan_last.unit)
	_check(h.plan_card.visible, "plan open before departure")
	foe.dead = true
	foe.fled = fled
	_show(b, b.sel)
	_feed(b)
	await _settled_hud()
	_check(b._plan_last.is_empty() and not h.plan_card.visible, "departure closes the plan")
	_check(not h.ledger.plan_compact and not h.ledger.plan_row.has_area(), "departure restores deck and removes entry")
	_item("DEPARTURE", "Hunter fled" if fled else "boss destroyed")


func _hunter(b: Bare) -> void:
	var h: Hud = b.hud
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	h.reset_encounter()
	b.api.new_battle_scenario({"seed": 4813, "sector": 1, "admiral": "vex", "fleet": ["harrow", "penitent"],
		"fac": "meridian", "enemies": ["h_picket", "h_interdictor"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "hunter": {"fac": "meridian", "name": "Valk", "title": "Marshal",
			"persona": "proud", "traits": [], "weak": [], "revealed": [], "adapt": [], "scars": 0}})
	_show(b, b.api.R.caps("player")[0].id)
	_feed(b)
	await _settled_hud()
	_check(not h.plan_card.visible and b._plan_last.kind == &"hunter", "Hunter waits for click")
	await _entries(b, false)
	_click(h.ledger.plan_row.get_center())
	_check(h.plan_card.visible, "open before reset")
	h.reset_encounter()
	_check(not h.plan_card.visible and h._plan_spec.is_empty() and not h._watch_hot, "reset clears the plan and hover")
	_feed(b)
	await _settled_hud()
	_check(not h.plan_card.visible, "next encounter starts closed")
	_click(h.ledger.plan_row.get_center())
	_item("RESET", "no plan leaks across encounters")
	await _departure(b, true)


func _restart(b: Bare) -> void:
	b.board.free()
	b.board = RestartBoard.new()
	b.fx = Battle.Fx.new()
	b.add_child(b.board)
	b.add_child(b.fx)
	b._plan_last = {"unit": "old"}
	b._watch_hold = true
	await b._begin(b.api)
	_check(b._plan_last.is_empty() and not b._watch_hold, "battle start drops the last plan and playback hold")
	_item("RESTART", "no stale warning or plan at the next board build")


func _proof(h: Hud, dir: String) -> void:
	RenderingServer.set_default_clear_color(Color("#10151e"))
	DirAccess.make_dir_recursive_absolute(dir)
	_click(h.watch_rect().get_center())
	for sc in [1.0, 1.3]:
		Scale.set_player(sc)
		h._rebuild()
		await _settled_hud()
		await RenderingServer.frame_post_draw
		var path := dir.path_join("E4_plan_open_%d.png" % roundi(100 * sc))
		var shot := root.get_texture().get_image()
		_check(h.plan_card.visible and shot.get_size() == Vector2i(1920, 1080), "live boss layout at " + str(sc))
		_check(Picture.save_png(shot, path, "cloud direction check", true) == OK, "save " + path)
	_item("PROOF", "1:1 boss HUD on " + RenderingServer.get_video_adapter_name())
