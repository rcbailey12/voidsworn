extends SceneTree
# Issue 2463 D2 (R490 reach, Neon on PR 2470): the battle's overlays over each other, in the real battle scene (test battle
# s1), driven by real input through Viewport.push_input:
#   1. the "Preparing the battle" cover: no key reaches the battle under it (Esc opens no menu, B braces nothing), and both
#      work once it lifts; the same while the battle is still warming up;
#   2. the Esc menu over a teaching tip card: the menu has the keyboard, one click on Resume closes the menu only, one Esc
#      closes it only, and one click on the card's Got it then dismisses the card.
# Run: godot --headless --path godot --script res://scenes/battle/test/battle_overlay_walk_2463_check.gd
const BattleScene = preload("res://scenes/battle/battle.tscn")
var b
var fails := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_idle(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not _idle() and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	for k in 10:
		await process_frame


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _key(code: int) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e)
		await process_frame


func _click(c: Control) -> void:
	var p: Vector2 = c.get_global_rect().get_center()
	var mv := InputEventMouseMotion.new()
	mv.position = p
	mv.global_position = p
	root.push_input(mv)
	await process_frame
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = p
		e.global_position = p
		e.pressed = pressed
		root.push_input(e)
		await process_frame


func _menu_up() -> bool:
	return b.hud.menu != null and is_instance_valid(b.hud.menu) and not b.hud.menu.is_queued_for_deletion()


func _braced(id: String) -> bool:
	for u in b.V["units"]:
		if str(u["id"]) == id:
			return bool(u.get("braced", false))
	return false


func _button(n: Node, txt: String) -> Button:
	for c in n.find_children("*", "Button", true, false):
		if (c as Button).text == txt:
			return c
	return null


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(120000)
	if not _idle():
		_check(false, "the battle reached the player's turn")
		quit(1)
		return
	var ship := ""
	for u in b.V["units"]:
		if u["side"] == "player" and not u["dead"] and not u["activated"] and not u["squadron"] and ship == "":
			ship = str(u["id"])
	b.select(ship, "roster")
	await _wait_idle(5000)
	# 1. the load cover, then the warm-up flag
	for how in ["cover", "warming"]:
		if how == "cover":
			b.hud.loading(true)
		else:
			b.warming = true
		await _frames(2)
		await _key(KEY_ESCAPE)
		await _frames(3)
		_check(not _menu_up(), "%s: Esc opens no menu behind it" % how)
		await _key(KEY_B)
		await _frames(3)
		_check(not _braced(ship), "%s: B braces nothing behind it" % how)
		if how == "cover":
			b.hud.loading(false)
		else:
			b.warming = false
		await _frames(3)
	await _key(KEY_ESCAPE)
	await _frames(4)
	_check(_menu_up(), "with the cover gone, Esc opens the menu")
	await _key(KEY_ESCAPE)
	await _frames(4)
	_check(not _menu_up(), "and Esc closes it")
	# 2. the menu over a tip card
	b.tip_current = "select"   # as _tutorial() shows it (CI runs this with an isolated user dir: Got it saves the tip options)
	b.hud.show_tipcard("select", "Your ship", "A test card.")
	b.hud.tipcard.show()
	await _frames(3)
	var card = b.hud.tipcard
	_check(card != null and is_instance_valid(card), "a tip card is up")
	await _key(KEY_ESCAPE)
	await _frames(4)
	_check(_menu_up(), "Esc opens the menu over the tip card")
	var fo: Control = root.gui_get_focus_owner()
	_check(fo != null and b.hud.menu.is_ancestor_of(fo), "the menu has the keyboard over the card")
	var resume := _button(b.hud.menu, "Resume")
	_check(resume != null, "the menu has Resume")
	if resume != null:
		await _click(resume)
		await _frames(4)
		_check(not _menu_up() and is_instance_valid(card) and b.hud.tipcard == card, "one click on Resume closes the menu only")
	await _key(KEY_ESCAPE)
	await _frames(4)
	await _key(KEY_ESCAPE)
	await _frames(4)
	_check(not _menu_up() and is_instance_valid(card) and b.hud.tipcard == card, "one Esc closes the menu only, the card stays")
	var ok := _button(card, "Got it") if is_instance_valid(card) else null
	_check(ok != null, "the card has Got it")
	if ok != null:
		await _click(ok)
		await _frames(4)
		_check(b.tip_current == "" and (b.hud.tipcard == null or not is_instance_valid(card) or not card.visible), "one click on Got it dismisses the card")
	print("BATTLE_OVERLAY_WALK_2463 fails=%d" % fails)
	quit(1 if fails else 0)
