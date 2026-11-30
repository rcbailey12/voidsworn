# Issue 2463 D2 (playtest Nov 30; R490 reach): "i get stuck when naming my flagship, i have to spam esc to get through it.
# it wont let me update it or close it". Cause: the sector I intro (campaign screens, CanvasLayer 20) attached its keyboard
# trap after the story's Name your flagship dialog (layer 40) opened over it, and the shared trap (ui/theme/modal_focus.gd)
# made the newest overlay the top one, so the intro pulled the keyboard back on every mouse down (the click was lost) and
# took typing and Esc. This walks every overlay opened over another screen or overlay, driven by real input pushed
# through the viewport (mouse moves and clicks, key presses), and checks that clicks, typing and one Esc reach the top one:
#   godot --headless --path godot --script res://ui/test/overlay_walk_2463_test.gd
#   A. Name your flagship over the live intro: one click on Keep the name or Rename closes it; typing then Rename or Enter
#      saves the name; one Esc closes it, typing or not; the intro stays and its keys work after;
#   B. a tip card (CanvasLayer 30) over the intro: one click on Got it dismisses it, the intro stays;
#   C. Career over the intro: a click on a tab switches it, one Esc closes Career only;
#   D. the run debrief's detail over the end page: one click on Close closes it, one Esc closes it and leaves the page;
#   E. Settings over the title, then Credits over Settings: a click inside works, one Esc closes Credits only, the next
#      closes Settings.
# Battle overlays have their own walks on the real battle scene: the Esc menu (scenes/battle/test/menu_modal_check.gd)
# and the end card under the menu (ui/test/modal_focus_check.gd). The battle's load cover has no controls: it is a
# mouse-stopping sheet in hud.gd loading() and holds no keyboard trap.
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
	# 5. the intro's own keys work afterwards (main chains the faction's arc card after it)
	await _key(KEY_ESCAPE); await frames(6)
	check(not (C.modal_d is Dictionary and C.modal_d.get("kind") == "intro"), "with the dialog gone, Esc closes the intro as before")
	await _walk_tip()
	await _walk_career()
	await _walk_debrief()
	await _walk_title()
	print("OVERLAY_WALK_2463 fails=%d" % fails)
	quit(1 if fails else 0)


func _top():
	return load("res://ui/theme/modal_focus.gd").top_panel()


func _focus_in(n: Node) -> bool:
	var f := root.gui_get_focus_owner()
	return f != null and (f == n or n.is_ancestor_of(f))


# B. a tip card over the intro
func _walk_tip() -> void:
	var d := await _to_intro()
	await _key(KEY_ESCAPE); await frames()   # the rename dialog closes; the intro stays
	var tips = ui.teaching
	tips.disabled = false
	# the tip options in memory only, every card unseen (CI runs this with an isolated user dir: godot_checks.txt userdir)
	var TipsScript = tips.get_script()
	TipsScript._opts = {"tips": {"start": true, "turns": true}, "tipsOff": false}
	TipsScript._opts_loaded = true
	TipsScript._opts_migrate = false
	var shown: bool = tips.try_show("c_clock")
	await frames(6)
	check(shown and tips.hud != null and is_instance_valid(tips.hud.tipcard), "B: a tip card shows over the intro")
	if not shown or tips.hud == null or not is_instance_valid(tips.hud.tipcard):
		return
	tips.hud.tipcard.show()
	await frames(2)
	var ok: Button = null
	for b2 in tips.hud.tipcard.find_children("*", "Button", true, false):
		if b2.text == "Got it": ok = b2
	check(ok != null, "B: the card has Got it")
	if ok == null: return
	await _click(ok); await frames(4)
	check(str(tips.current) == "", "B: one click on Got it dismisses the tip (%s)" % str(tips.current))
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "B: the intro is still up")


# C. Career over the intro
func _walk_career() -> void:
	var d := await _to_intro()
	await _key(KEY_ESCAPE); await frames()
	var car = story.open_career()
	await frames(6)
	check(car != null and _top() == car and _focus_in(car), "C: Career is the top overlay and has the keyboard")
	var medals: Button = car.find_child("medals", true, false)
	if medals != null:
		await _click(medals); await frames(4)
		car = story.open_career()   # the open one (issue 1559 item 14)
		check(str(car.tab) == "medals", "C: one click on a Career tab switches it (%s)" % str(car.tab))
	else:
		check(false, "C: Career has a Medals tab")
	await _key(KEY_ESCAPE); await frames(4)
	check(not is_instance_valid(car) or car.is_queued_for_deletion(), "C: one Esc closes Career")
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "C: and leaves the intro up")


# D. the debrief's detail over the end page
func _walk_debrief() -> void:
	_bind()
	await frames()
	C.newRun("vex", "voidsworn")
	C.endRun(false, true)
	await frames(8)
	check(str(C.page.get("kind", "")) == "end" and is_instance_valid(ui.debrief), "D: the run debrief is up")
	if not is_instance_valid(ui.debrief): return
	ui.debrief.open_detail("record"); await frames(4)
	var ov = ui.debrief.overlay
	check(is_instance_valid(ov) and _top() == ov and _focus_in(ov), "D: the detail is the top overlay and has the keyboard")
	var close: Button = null
	for b2 in ov.find_children("*", "Button", true, false):
		if b2.text.begins_with("Close"): close = b2
	if close != null:
		await _click(close); await frames(4)
		check(not is_instance_valid(ov) or ov.is_queued_for_deletion(), "D: one click on Close closes the detail")
	ui.debrief.open_detail("record"); await frames(4)
	ov = ui.debrief.overlay
	await _key(KEY_ESCAPE); await frames(4)
	check(not is_instance_valid(ov) or ov.is_queued_for_deletion(), "D: one Esc closes the detail")
	check(str(C.page.get("kind", "")) == "end", "D: and leaves the debrief page")


class FakeMain extends Node:
	var settings := {"volume": 0.8, "sound": true, "reduce_flashing": false, "shake": 1.0, "speed": 1.0, "tips": true, "fullscreen": true, "quality": "max", "ai": "standard", "follow": true, "music": true, "music_volume": 0.7, "cine": "key", "brisk_camera": false, "movement": "cinematic", "taa": false, "ui_scale": 1.0, "reduce_motion": false}
	var args := {}
	func has_campaign() -> bool: return false
	func campaign_has_save() -> bool: return false
	func save_settings() -> void: pass
	func new_run(_o := {}) -> void: pass
	func quick_battle() -> void: pass
	func quit_clean(_c := 0) -> void: pass


# E. Settings over the title, Credits over Settings
func _walk_title() -> void:
	for ch in root.get_children():
		if ch.name == "Host": ch.free()
	var m := FakeMain.new(); root.add_child(m)
	var t = load("res://main/title.gd").new(); t.main = m; root.add_child(t)
	await frames(4)
	t._settings(); await frames(5)
	await create_timer(0.4).timeout
	var sp = t.settings_panel
	check(is_instance_valid(sp) and _focus_in(sp), "E: Settings has the keyboard over the title")
	t._credits(); await frames(5)
	await create_timer(0.4).timeout
	var cp = t.credits_panel
	check(is_instance_valid(cp) and _focus_in(cp), "E: Credits over Settings has the keyboard")
	var sc: ScrollContainer = cp.find_children("*", "ScrollContainer", true, false)[0] if cp.find_children("*", "ScrollContainer", true, false).size() > 0 else null
	await _key(KEY_ESCAPE); await frames(4)
	check(not is_instance_valid(t.credits_panel) and is_instance_valid(t.settings_panel), "E: one Esc closes Credits only")
	var done: Button = null
	for b2 in t.settings_panel.find_children("*", "Button", true, false):
		if b2.text == "Done": done = b2
	check(done != null, "E: Settings has Done")
	if done != null:
		await _click(done); await frames(4)
		check(not is_instance_valid(t.settings_panel), "E: one click on Done closes Settings")
	t._settings(); await frames(5)
	await create_timer(0.4).timeout
	await _key(KEY_ESCAPE); await frames(4)
	check(not is_instance_valid(t.settings_panel), "E: one Esc closes Settings")
	t.queue_free(); m.queue_free()
