# Issue 2463 D2 (playtest Nov 30): "i get stuck when naming my flagship, i have to spam esc to get through it. it wont let
# me update it or close it". The dialog over the live sector I intro, driven by real input (mouse clicks and keys pushed
# through the viewport, as a player gives them):
#   godot --headless --path godot --script res://ui/career/test/rename_trap_2463_test.gd
#   1. one click on Keep the name closes it, and only one dialog was ever open;
#   2. typing a name and one click on Rename saves it and closes it;
#   3. Enter saves the typed name and closes it;
#   4. one Esc closes it, typing or not;
#   5. the intro behind is still up and its own keys work after the dialog is gone.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
var C
var ui
var story
var fails := 0

class PlainUI extends CampaignUI:
	func _map() -> Control: return Control.new()   # keep the 3D map out of this test

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1

func frames(n := 4) -> void:
	for i in n: await process_frame

func _bind() -> void:
	for ch in root.get_children():
		if ch.name == "Host": ch.free()
	C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	var host := Node.new(); host.name = "Host"; root.add_child(host)
	story = load("res://story/story.gd").new(); story.name = "Story"; host.add_child(story)
	story.attach(C, false)
	ui = PlainUI.new(); ui.use_3d_map = false; host.add_child(ui); ui.bind(C)

func dialogs() -> Array:
	var out := []
	for n in root.find_children("*", "Control", true, false):
		if n.get_script() != null and str(n.get_script().resource_path).ends_with("rename_dialog.gd") and not n.is_queued_for_deletion():
			out.append(n)
	return out

# A fresh run up to the sector I intro, where story.gd opens the dialog itself.
func _to_intro() -> Control:
	_bind()
	await frames()
	C.act("newRunScreen"); await frames()
	C.act("startRun"); await frames()
	C.act("pickAspect", C.W["aspOffer"][0]); await frames(8)
	var d := dialogs()
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "the sector I intro is up")
	check(d.size() == 1, "exactly one Name your flagship dialog opens (%d)" % d.size())
	return d[0] if d.size() > 0 else null

func _click(c: Control) -> void:
	var at: Vector2 = c.get_global_rect().get_center()
	var mv := InputEventMouseMotion.new(); mv.position = at; mv.global_position = at
	root.push_input(mv); await process_frame
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT; e.pressed = pressed; e.position = at; e.global_position = at
		root.push_input(e); await process_frame

func _key(code: int, unicode := 0) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code; e.physical_keycode = code; e.unicode = unicode; e.pressed = pressed
		root.push_input(e); await process_frame

func _type(s: String) -> void:
	for ch in s:
		var code := OS.find_keycode_from_string(ch.to_upper()) if ch != " " else KEY_SPACE
		await _key(code, ch.unicode_at(0))

func _button(d: Control, txt: String) -> Button:
	for b in d.find_children("*", "Button", true, false):
		if b.text == txt: return b
	return null

func _gone(d) -> bool:
	return not is_instance_valid(d) or d.is_queued_for_deletion()

func run() -> void:
	root.size = Vector2i(1920, 1080)
	# 1. Keep the name: one click
	var d := await _to_intro()
	var before: String = story.flagship_name()
	await _click(_button(d, "Keep the name")); await frames()
	check(_gone(d) and dialogs().is_empty(), "one click on Keep the name closes it")
	check(story.flagship_name() == before, "Keep the name keeps %s (%s)" % [before, story.flagship_name()])
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "the intro is still up behind it")
	await frames(6)
	check(dialogs().is_empty(), "it does not open again")
	# 2. Rename: type, one click
	d = await _to_intro()
	await _click(d.edit); await frames(2)
	d.edit.select_all()
	await _type("Ember Oath"); await frames(2)
	check(d.edit.text == "Ember Oath", "typing reaches the name box (%s)" % d.edit.text)
	await _click(_button(d, "Rename")); await frames()
	check(_gone(d) and dialogs().is_empty(), "one click on Rename closes it")
	check(story.flagship_name() == "Ember Oath", "Rename saves the typed name (%s)" % story.flagship_name())
	# 3. Enter saves
	d = await _to_intro()
	d.edit.select_all()
	await _type("Last Light"); await frames(2)
	await _key(KEY_ENTER); await frames()
	check(_gone(d) and dialogs().is_empty(), "Enter closes it")
	check(story.flagship_name() == "Last Light", "Enter saves the typed name (%s)" % story.flagship_name())
	# 4. one Esc, straight away and after typing
	d = await _to_intro()
	await _key(KEY_ESCAPE); await frames()
	check(_gone(d) and dialogs().is_empty(), "one Esc closes it")
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "that Esc did not also close the intro behind")
	d = await _to_intro()
	before = story.flagship_name()
	await _click(d.edit); await frames(2)
	await _type("Half"); await frames(2)
	await _key(KEY_ESCAPE); await frames()
	check(_gone(d) and dialogs().is_empty(), "one Esc closes it while typing")
	check(story.flagship_name() == before, "Esc keeps the old name (%s)" % story.flagship_name())
	# 5. the intro's own keys work afterwards
	await _key(KEY_ESCAPE); await frames(6)
	check(not (C.modal_d is Dictionary), "with the dialog gone, Esc closes the intro as before")
	print("RENAME_TRAP_2463 fails=%d" % fails)
	quit(1 if fails else 0)
