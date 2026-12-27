extends SceneTree
# Issue 4766: full campaign controls, real input and clocks stepped by hand.
# H1 Abandon, H2 flagship and last ship, H3 faction words and contrast, D1 offer skips, S read-only gestures.
# godot --headless --path godot --script res://ui/test/ui_deslop_feel_b2_check.gd [-- --only=H1,D1]
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "unsafe_property_access", "unsafe_cast")
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const SCRATCH := "user://ui_deslop_feel_b2.json"
const STOCK := {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}


# Leave the 3D bay to shipyard_gantry_test. Keep the order column, selection and generation checks.
class OrderYard extends Yard:
	func _show_model(_ship: Dictionary, _candidate: bool) -> void: pass


class OrderUI extends CampaignUI:
	func _shipyard() -> Control:
		var yard := OrderYard.new()
		yard.setup(self, _yard_state)
		return yard


class Ear extends Node:
	var cues: Array[String] = []

	func play(cue: String) -> void: cues.append(cue)


var ear := Ear.new()
var C := Campaign.new()
var ui := OrderUI.new()
var passed := 0
var fails := 0
var finished := 0


func _initialize() -> void:
	GUARD.arm(self, "ui_deslop_feel_b2_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if ok: passed += 1
	else: fails += 1


func frames(n := 4) -> void:
	for i in n: await process_frame


func _state() -> String:
	return JSON.stringify(C.RUN) + JSON.stringify(C.META)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	CampaignUI.prefs_path = SCRATCH
	root.add_child(ear)
	Kit.sound = ear
	check(C.load_tables().is_empty(), "the campaign tables load")
	C.persist_on = false
	C.save_path = SCRATCH.path_join("missing/save.json")
	C.fixed_clock = true
	C.teaching_tips = false
	C.rng.rnd_seed(7)
	C.titleScreen()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	await frames()
	var sections := {"H1": _abandon, "H2": _sale, "H3": _skins, "D1": _deals, "S": _read_only}
	var only := Array(OS.get_cmdline_user_args()).filter(func(a): return a.begins_with("--only="))
	var wanted: Array = sections.keys() if only.is_empty() else Array(only[0].trim_prefix("--only=").split(","))
	for section in wanted: await sections[section].call()
	check(finished == wanted.size(), "every section ran to its end (%d of %d)" % [finished, wanted.size()])
	Kit.sound = null
	ui.free()
	if FileAccess.file_exists(SCRATCH): DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	StaticCaches.clear_all()
	print("ui_deslop_feel_b2_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


func _order(host: Node, action: String) -> Button:
	for b: Button in host.find_children("*", "Button", true, false):
		if b.get_meta("press_act", "") == action and b.is_visible_in_tree(): return b
	return null


func _send(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _key(code: Key, down: bool, echo := false) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	e.echo = echo
	_send(e)


func _mouse(at: Vector2, down: bool, button := MOUSE_BUTTON_LEFT) -> void:
	if down:
		var motion := InputEventMouseMotion.new()
		motion.position = at
		motion.global_position = at
		_send(motion)
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = down
	e.position = at
	e.global_position = at
	_send(e)


func _press(b: Button, code: Key, down: bool) -> void:
	if code == KEY_NONE: _mouse(b.get_global_rect().get_center(), down)
	else: _key(code, down)


func _advance(h: T3.Hold, steps: int) -> void:
	for i in steps: h.advance(0.02)


func _short(b: Button, code: Key, tag: String) -> void:
	var h := T3.hold_of(b)
	h.manual = true
	b.grab_focus()
	var before := _state()
	var dialog = C.modal_d
	b.pressed.emit()
	_press(b, code, true)
	_press(b, code, false)
	_press(b, code, true)
	_advance(h, 45)
	check(is_equal_approx(h.fill, 0.9) and is_same(C.modal_d, dialog) and _state() == before, tag + ": a tap and a short hold do nothing")
	_press(b, code, false)
	_advance(h, 10)
	check(h.fill == 0.0 and _state() == before, tag + ": an early release drains without a change")


func _open_abandon() -> Button:
	C.newRun("vex", "sunward")
	C.RUN["stats"]["battles"] = 2
	C.saveRun()
	C.titleScreen()
	C.act("newRunScreen")
	await frames()
	var b := _order(ui.modal_box, "abandonRun")
	check(_order(ui.modal_box, "closeModal").has_focus() and b.has_meta("destructive"), "H1: Keep It starts with focus")
	T3.hold_of(b).manual = true
	return b


func _abandon() -> void:
	for code: Key in [KEY_NONE, KEY_ENTER, KEY_SPACE, KEY_KP_ENTER]:
		var b := await _open_abandon()
		var h := T3.hold_of(b)
		var tag := "H1 " + ("mouse" if code == KEY_NONE else OS.get_keycode_string(code))
		var checkpoint: Dictionary = C.SAVED_RUN.duplicate(true)
		var before := _state()
		b.grab_focus()
		_key(KEY_ENTER, true, true)
		check(not h._on, tag + ": an Enter echo on arrival cannot start a hold")
		_key(KEY_ENTER, false)
		_short(b, code, tag)
		_press(b, code, true)
		_advance(h, 25)
		_key(KEY_ESCAPE, true)
		_key(KEY_ESCAPE, false)
		_advance(h, 25)
		_press(b, code, false)
		check(C.modal_d == null and C.SAVED_RUN == checkpoint and _state() == before, tag + ": Esc keeps the run")
		await frames()
		C.act("newRunScreen")
		await frames()
		b = _order(ui.modal_box, "abandonRun")
		b.grab_focus()
		h = T3.hold_of(b)
		h.manual = true
		C.persist_on = true
		_press(b, code, true)
		_advance(h, 50)
		check(not C.last_save_ok and C.SAVED_RUN == checkpoint and C.modal_d.kind == "abandon" and _state() == before, tag + ": a failed write keeps the checkpoint and profile")
		C.persist_on = false
		_advance(h, 100)
		_press(b, code, false)
		check(C.SAVED_RUN == checkpoint and _state() == before, tag + ": retry requires a fresh hold")
		await frames()
		b = _order(ui.modal_box, "abandonRun")
		b.grab_focus()
		h = T3.hold_of(b)
		h.manual = true
		var earned: float = C.META.renown + 4
		var fires := [0]
		h.filled.connect(func(): fires[0] += 1)
		var at := b.get_global_rect().get_center()
		_press(b, code, true)
		_advance(h, 50)
		_advance(h, 100)
		check(C.SAVED_RUN == null and C.page.kind == "end" and C.META.renown == earned and fires[0] == 1, tag + ": one full hold pays once, even two seconds later")
		await frames()
		var page: Dictionary = C.page
		if code == KEY_NONE: _mouse(at, false)
		else:
			_key(code, true, true)
			_key(code, false)
		await frames()
		check(is_same(page, C.page) and C.modal_d == null and C.META.renown == earned, tag + ": no carried input on the debrief")
	finished += 1


func _yard(fac := "sunward", funds := -1, hull := 1.0) -> Button:
	C.newRun({"sunward": "vex", "chorus": "matriarch", "eclipse": "sekhmar"}[fac], fac)
	C.modal_d = null
	if funds >= 0:
		C.RUN[C.hullKey()] = funds
		var ship: Dictionary = C.flagshipOf()
		ship.hp = floorf(float(C.derive(ship).maxHp) * hull)
	ui._yard_state = {"uid": C.flagshipOf().uid}
	C.shipyardScreen({"id": "3-1", "type": "shipyard", "stock": STOCK.duplicate(true)})
	await frames(6)
	return _order(ui.page_box, "sellShip")


func _sale() -> void:
	for code: Key in [KEY_NONE, KEY_ENTER, KEY_SPACE]:
		var sell := await _yard()
		var uid: String = C.flagshipOf().uid
		var count: int = C.RUN.fleet.size()
		var value: float = C.sellValue(C.flagshipOf())
		var funds: float = C.RUN.credits
		var tag := "H2 " + ("mouse" if code == KEY_NONE else OS.get_keycode_string(code))
		check(not sell.disabled and sell.get_meta("press_arg", "") == uid and sell.tooltip_text.contains("Its crew stands down") and sell.tooltip_text.contains(C.numstr(value) + " credits"), tag + ": the order names the return")
		ear.cues.clear()
		_short(sell, code, tag)
		check(not ear.cues.has("ui_purchase"), tag + ": an unfinished sale never chimes")
		_press(sell, code, true)
		_advance(T3.hold_of(sell), 150)
		_press(sell, code, false)
		check(C.modal_d == null and C._ship(uid) == null and C.flagshipOf().uid != uid and C.RUN.fleet.size() == count - 1 and C.RUN.credits == funds + value and ear.cues.count("ui_purchase") == 1, tag + ": one sale hands on the flag without a dialog")
		C.RUN.fleet = [C.flagshipOf()]
		C.shipyardScreen(C.yard_node)
		await frames(6)
		sell = _order(ui.page_box, "sellShip")
		var before := _state()
		ear.cues.clear()
		_mouse(sell.get_global_rect().get_center(), true)
		var h := T3.hold_of(sell)
		check(sell.disabled and not h._on and ear.cues.count("ui_cancel") == 1, tag + ": the last ship refuses a click")
		var reason := sell.get_parent().get_child(0) as Label
		check(reason != null and reason.text == "Keep at least one ship.", tag + ": the last ship still shows the reason")
		_advance(h, 60)
		_mouse(sell.get_global_rect().get_center(), false)
		if code != KEY_NONE:
			sell.grab_focus()
			_key(code, true)
			_advance(h, 60)
			_key(code, false)
		check(C.modal_d == null and _state() == before, tag + ": the last ship stays")
	# The campaign can change pages before the old buttons are freed at the end of this frame.
	var stale := await _yard()
	stale.grab_focus()
	_key(KEY_ENTER, true)
	_advance(T3.hold_of(stale), 49)
	C.shipyardScreen(C.yard_node)
	var kept := _state()
	ear.cues.clear()
	_advance(T3.hold_of(stale), 1)
	check(_state() == kept and ear.cues == ["ui_cancel"], "H2: an order from a replaced page is refused")
	_key(KEY_ENTER, false)
	finished += 1


# Sample the central face under the words, with the same wash on both ink and background.
func _contrast(b: Button, tag: String) -> void:
	var wash := Color(T3.colour(&"danger"), T3.HOLD_WASH)
	for state: String in ["hover", "pressed", "focus"]:
		var face := "normal" if state == "focus" else state
		var box := b.get_theme_stylebox(face) as StyleBoxTexture
		var ink := b.get_theme_color("font_" + state + "_color").blend(wash)
		var img := box.texture.get_image()
		var lowest := INF
		for y in range(img.get_height() / 3, img.get_height() * 2 / 3):
			for x in range(img.get_width() / 4, img.get_width() * 3 / 4):
				var c := img.get_pixel(x, y) * box.modulate_color
				if c.a > 0.8: lowest = minf(lowest, UiF2.contrast_ratio(ink, Color(c, 1.0).blend(wash)))
		check(is_finite(lowest) and lowest >= 4.5, "H3: %s %s reads %.2f:1 under the wash" % [tag, state, lowest])


# At 60 credits or biomass, measure the bottom of the order before the player scrolls.
# Main (01439c08d3) clips only the damaged Chorus case here, by 25 and 34 pixels.
func _sale_fit() -> void:
	for size: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = size
		await frames()
		for fac: String in ["sunward", "chorus"]:
			for hp: float in [1.0, 0.7]:
				C.seed_rng(4766)
				var b := await _yard(fac, 60, hp)
				var sc := b.find_parent("InspectorOuterScroll") as ScrollContainer
				var cut := maxf(0.0, b.get_global_rect().end.y - sc.get_global_rect().end.y)
				var limit := (25 if size.y == 1080 else 34) if fac == "chorus" and hp < 1.0 else 0
				check(sc.scroll_vertical == 0 and cut <= limit and (limit > 0 or not sc.get_v_scroll_bar().visible),
					"H3: %dp %s at %.0f%% hull cuts %.0f of %.0f pixels, main cut %d" % [size.y, fac, hp * 100, cut, b.size.y, limit])
	root.size = Vector2i(1920, 1080)
	await frames()


func _skins() -> void:
	await _sale_fit()
	_contrast(await _open_abandon(), "Abandon")
	for fac in ["chorus", "eclipse"]:
		var b := await _yard(fac)
		var ship: Dictionary = C.flagshipOf()
		var verb := "Reabsorb" if fac == "chorus" else "Decommission"
		var how := "Hold to " + verb.to_lower() + "."
		var words := "Its refits return to the hold and you recover " if fac == "chorus" else "Its mind-core returns to the Archive and its refits return to the hold. You recover "
		words += C.numstr(C.sellValue(ship)) + " " + C.hullWord() + "."
		check(b.text.begins_with(verb) and b.tooltip_text == words + "\n" + how and b.get_parent().get_child_count() == 1, "H3: %s keeps the hold hint and full sale terms on hover" % fac)
		_contrast(b, fac)
		C.act("sellShip", ship.uid)
		await frames()
		var confirm := _order(ui.modal_box, "sellConfirm")
		var before := _state()
		confirm.pressed.emit()
		check(T3.hold_of(confirm) != null and _state() == before and C.modal_d != null, "H3: the rules' %s dialog also ignores a tap" % fac)
		check(ui.modal_box.find_children("*", "Label", true, false).any(func(l): return l.text == words), "H3: %s hover and dialog agree" % fac)
		C.act("closeModal")
		await frames()
		b = _order(ui.page_box, "sellShip")
		var purse: String = C.hullKey()
		var after: float = C.RUN[purse] + C.sellValue(ship)
		b.grab_focus()
		_key(KEY_SPACE, true)
		_advance(T3.hold_of(b), 50)
		_key(KEY_SPACE, false)
		check(C._ship(ship.uid) == null and C.modal_d == null and C.RUN[purse] == after, "H3: %s pays the quoted %s" % [verb, C.hullWord()])
	finished += 1


func _offer(kind: String) -> Array:
	C.show_page("battle", {}, [])
	match kind:
		"boon":
			C.RUN.reward = {"kind": "elite", "stage": "pick", "boonOffer": [{"id": "L_iron", "r": 3}, {"id": "a_aim", "r": 0}], "shortPaid": 1}
			C.boonStep("iron", 0)
		"relic":
			var ids: Array = C.RELICS.keys().slice(0, 2)
			C.W.relicChoice = ids
			C.show_modal(kind, {"opts": ids, "boss": true}, ids.map(func(r): return ["takeRelic", r, 1]))
		"promotions":
			var ship: Dictionary = C.RUN.fleet[0]
			ship.cap.pending = 1
			ship.cap.offer = ["steady", "laststand"]
			C.show_modal(kind, {"ships": [ship]}, ship.cap.offer.map(func(p): return ["takePerk", ship.uid + ":" + p, 1]))
		"mod":
			var ids: Array = C.MODULES.keys().slice(0, 2)
			C.W.modOffer = ids
			C.show_modal(kind, {"opts": ids}, ids.map(func(m): return ["takeMod", m, 1]))
	await frames()
	return ui._dialog_keys.cards.values() if kind == "mod" else ui._pick.options


func _picked(kind: String) -> int:
	if kind == "mod": return ui._dialog_keys.opts.find(ui._dialog_keys.module)
	return ui._pick.at


func _deal() -> T3.Deal:
	return ui.modal_box.find_child("T3Deal", true, false) as T3.Deal


func _manual(node: Node) -> void:
	if node is T3.Deal: node.manual = true


func _armed_skip(kind: String, target: String, key: Key) -> void:
	C.newRun("vex", "sunward")
	C.RUN.credits = 500
	var cards := await _offer(kind)
	var md: Dictionary = C.modal_d
	var before := _state()
	var tag := "D1 %s %s on %s" % [kind, OS.get_keycode_string(key), target]
	if target == "reroll":
		_order(ui.modal_box, "boonReroll").grab_focus()
	else:
		cards[1].grab_focus()   # focus selects even when the card has not landed
		if target == "footer":
			var footer: Button = ui._dialog_keys.first_focus() if kind == "mod" else ui._pick.commit
			footer.grab_focus()
	var want := -1 if target == "reroll" else 1
	check(_picked(kind) == want and cards[1].modulate.a == 0.0, tag + ": card two is still hidden")
	_key(key, true)
	_key(key, false)
	check(is_same(md, C.modal_d) and before == _state() and _picked(kind) == want and cards[1].modulate.a == 1.0, tag + ": the skip cannot take or reroll")
	if is_same(md, C.modal_d):
		_key(key, true)
		_key(key, false)
		check(not is_same(md, C.modal_d) and before != _state(), tag + ": the next press really can commit or spend")


func _deals() -> void:
	C.newRun("vex", "sunward")
	C.RUN.credits = 500
	node_added.connect(_manual)
	for kind in ["boon", "relic", "promotions", "mod"]:
		for way in ["hidden", "shown", "footer", "backdrop", "right", "middle", "enter", "space", "kp_enter", "reroll", "other", "digit", "keypad", "tab", "arrow", "esc", "resize"]:
			var cards := await _offer(kind)
			var tag := "D1 %s %s" % [kind, way]
			check(cards.size() == 2 and cards[0].modulate.a == 1.0 and cards[1].modulate.a == 0.0 and _picked(kind) == -1, tag + ": only card one has landed")
			var md: Dictionary = C.modal_d
			var credits: float = C.RUN.credits
			var before := _state()
			var first: Vector2 = cards[0].get_global_rect().get_center()
			var footer: Button = ui._dialog_keys.fit if kind == "mod" else ui._pick.commit
			if kind == "boon" and way == "reroll": check(not _order(ui.modal_box, "boonReroll").disabled, "D1: reroll can spend credits")
			if way == "resize":
				_deal().advance(0.025)
				root.size = Vector2i(2560, 1440) if root.size.x == 1920 else Vector2i(1920, 1080)
				await frames(6)
				var rebuilt: Array = ui._dialog_keys.cards.values() if kind == "mod" else ui._pick.options
				check(not is_instance_valid(cards[0]) and _deal() == null and rebuilt.all(func(c): return c.modulate.a == 1.0), tag + ": resize never re-deals")
			elif way in ["hidden", "shown", "footer", "backdrop", "right", "middle"]:
				var at: Vector2 = {"hidden": cards[1].get_global_rect().get_center(), "footer": footer.get_global_rect().get_center(), "backdrop": Vector2(2, 2)}.get(way, first)
				var mouse: MouseButton = {"right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE}.get(way, MOUSE_BUTTON_LEFT)
				_mouse(at, true, mouse)
				_mouse(at, false, mouse)
			else:
				var key: Key = {"enter": KEY_ENTER, "space": KEY_SPACE, "kp_enter": KEY_KP_ENTER, "reroll": KEY_R, "other": KEY_H, "digit": KEY_2, "keypad": KEY_KP_2, "tab": KEY_TAB, "arrow": KEY_UP, "esc": KEY_ESCAPE}[way]
				_key(key, true)
				_key(key, false)
			if way != "resize": check(cards.all(func(c): return c.modulate.a == 1.0 and c.offset_transform_position == Vector2.ZERO), tag + ": all cards land now")
			check(is_same(md, C.modal_d) and credits == C.RUN.credits and _state() == before, tag + ": no reward taken or credits spent")
			if way not in ["tab", "arrow"]:
				var want := 0 if way in ["shown", "enter", "space", "kp_enter"] else (1 if way in ["digit", "keypad"] else -1)
				check(_picked(kind) == want, tag + ": selection is %d" % want)
			if way == "hidden":
				_key(KEY_2, true)
				_key(KEY_2, false)
				check(_picked(kind) == 1, tag + ": the next input works normally")
		for key: Key in [KEY_ENTER, KEY_SPACE, KEY_KP_ENTER]:
			await _armed_skip(kind, "card", key)
			await _armed_skip(kind, "footer", key)
			if kind == "boon": await _armed_skip(kind, "reroll", key)
	node_added.disconnect(_manual)
	finished += 1


func _read_only() -> void:
	var b := await _yard()
	var before := _state()
	_short(b, KEY_ENTER, "S")
	check(_state() == before, "S: an unfinished hold leaves run and profile intact")
	node_added.connect(_manual)
	before = _state()
	var cards := await _offer("relic")
	check(_state() == before, "S: opening an offer leaves run and profile intact")
	_deal().advance(0.05)
	await frames()
	check(cards.all(func(c): return c.modulate.a == 1.0) and _state() == before, "S: a complete deal leaves run and profile intact")
	node_added.disconnect(_manual)
	for path in ["res://ui/theme/t3/t3_hold.gd", "res://ui/theme/t3/t3_deal.gd"]:
		var code := FileAccess.get_file_as_string(path)
		for word in ["SCREEN_TEXTURE", "ShaderMaterial", "set_loops", "Timer.new", "create_timer", "create_tween", "static var"]:
			check(code.length() > 500 and not code.contains(word), "S: %s uses no %s" % [path.get_file(), word])
	finished += 1
