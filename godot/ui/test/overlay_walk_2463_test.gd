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
#   E. Settings over the title, then Credits over Settings: one Esc or one click on Done closes Credits only and Settings
#      gets the keyboard back; the next closes Settings; Career from the real title's own link: a tab click works, one
#      Esc closes it, the title gets the keyboard back;
#   F. Name your flagship over the fleet manifest (its Rename Flagship link), the victory receipt, the Dossier and the Map
#      key slide-overs: Keep, Rename with typing, and Esc each act on the dialog only, the screen behind keeps its place
#      and gets the keyboard back;
#   G. the setup desk's Run options drawer: a click inside works; Career over it, one Esc closes Career only;
#   H. the sector map's real "Preparing the sector" cover (main/load_screen.gd, CanvasLayer 100) over Name your flagship:
#      Esc, typing and Enter never reach the dialog under it; when it lifts the dialog has the keyboard and works again;
#      over the bare map page Enter and Space reach the cover's confirm (the queued Jump, issue 1448) and Esc does nothing;
#   D also: a loss record (killmail) over the debrief detail closes on one click or one Esc, the detail stays.
# Every overlay closing hands the keyboard to the one still open below it (modal_focus.gd _restore).
# The battle's overlays (the load cover, the warm-up, the Esc menu over a tip card) walk on the real battle scene in
# scenes/battle/test/battle_overlay_walk_2463_check.gd; the menu over the end card is in menu_modal_check.gd.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")

# the real sector map's Jump queue (fly_to under loading, issue 1448) without its 3D scene
class MapProbe extends Map3D:
	func _ready() -> void: pass
	func _process(_delta: float) -> void: pass
var C
var ui
var story
var fails := 0

class PlainUI extends CampaignUI:
	pass   # the real map page (with use_3d_map off) so the Dossier and Map key slide-overs are built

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

# A fresh run up to the sector I intro. Issue 3616 stopped auto-stacking Name your flagship over the intro;
# verify it stays clear on launch, then open it explicitly via story.open_rename() to test overlay focus rules.
func _to_intro() -> Control:
	_bind()
	await frames()
	C.act("newRunScreen"); await frames()
	C.act("startRun"); await frames()
	C.act("pickAspect", C.W["aspOffer"][0]); await frames(8)
	check(C.modal_d is Dictionary and C.modal_d.get("kind") == "intro", "the sector I intro is up")
	check(dialogs().is_empty(), "sector I intro does not auto-stack Name your flagship over itself")
	story.open_rename(); await frames(4)
	var d := dialogs()
	check(d.size() == 1, "exactly one Name your flagship dialog opens (%d)" % d.size())
	return d[0] if d.size() > 0 else null

# A point that really clicks c: c scrolled into view, its rect unchanged for two frames (a slow CI runner can still be
# laying out the drawer), the point inside both c and its scroll box, and the mouse there hovers c. Vector2(-1, -1) if never.
func _settled(c: Control) -> Vector2:
	var n: Node = c.get_parent()
	while n != null and not (n is ScrollContainer): n = n.get_parent()
	var box: Control = n as Control
	var last := Rect2()
	var same := 0
	for i in 120:
		if box is ScrollContainer: (box as ScrollContainer).ensure_control_visible(c)
		await process_frame
		var r := c.get_global_rect()
		same = same + 1 if r == last else 0
		last = r
		if same < 2: continue
		var vis := r.intersection(box.get_global_rect()) if box != null else r
		if vis.size.x < 2 or vis.size.y < 2: continue
		var at := vis.get_center()
		var mv := InputEventMouseMotion.new(); mv.position = at; mv.global_position = at
		root.push_input(mv); await process_frame
		var h := root.gui_get_hovered_control()
		if h != null and (h == c or c.is_ancestor_of(h)): return at
	return Vector2(-1, -1)

func _click_at(at: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT; e.pressed = pressed; e.position = at; e.global_position = at
		root.push_input(e); await process_frame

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

func _button(d: Node, txt: String) -> Button:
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
	check(_focus_in(ui.modal_box), "the intro has the keyboard again (Neon on PR 2470: focus never drops to nothing)")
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
	await _walk_rename_over_screens()
	await _walk_run_options()
	await _walk_cover()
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
	check(not tips.try_show("c_clock"), "B: Hunter clock waits for the first win")
	C.RUN.stats.battles = 1
	# issue 4565: and for the Hunter strip, the one place on the map that shows the clock
	check(not ui.hunter_strip_shown() and not tips.try_show("c_clock"), "B: Hunter clock waits for the Hunter strip")
	C.RUN.hunterStrike = true
	ui.render(); await frames(4)
	check(ui.hunter_strip_shown(), "B: a strike that is due puts the Hunter strip on the map")
	var shown: bool = tips.try_show("c_clock")
	await frames(6)
	check(shown and tips.hud != null and is_instance_valid(tips.hud.tipcard), "B: the Hunter clock shows over the intro once the strip does")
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
	C.newRun("vex", "sunward")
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
	# a loss record (killmail) over the detail
	ui.debrief.open_detail("record"); await frames(4)
	ov = ui.debrief.overlay
	var rec := {"captain": {"portrait_id": "", "full_name": "Ilse Marrow", "callsign": ""}, "ship_name": "Last Light",
		"ship_class": "frigate", "hazard_name": "", "killer_ship_name": "Red Wake", "killer_ship_class": "cruiser",
		"weapon_name": "Lance", "round": 2, "battle": 1, "final_damage": 30, "assists": []}
	for attempt in ["click", "esc"]:
		ui.debrief._open_killmail(rec); await frames(4)
		var km = _top()
		check(km != null and km != ov and _focus_in(km), "D (%s): the loss record opens over the detail with the keyboard" % attempt)
		if attempt == "click":
			var kclose: Button = null
			for b2 in km.find_children("*", "Button", true, false):
				if b2.text.begins_with("Close"): kclose = b2
			check(kclose != null, "D: the loss record has Close")
			if kclose != null: await _click(kclose)
		else:
			await _key(KEY_ESCAPE)
		await frames(4)
		check((not is_instance_valid(km) or km.is_queued_for_deletion()) and is_instance_valid(ov) and not ov.is_queued_for_deletion(),
			"D (%s): one %s closes the loss record only" % [attempt, "click on Close" if attempt == "click" else "Esc"])
		check(_focus_in(ov), "D (%s): the detail has the keyboard again" % attempt)
	ui.debrief.close_detail(); await frames(3)


# Name your flagship over each screen it can open over: one click on Keep the name, typing then one click on Rename, and
# one Esc each act on the dialog only; the screen behind stays (still_up) and gets the keyboard back (holder, or null for
# a page that keeps none, as the fleet manifest does).
func _rename_over(what: String, opener: Callable, still_up: Callable, holder: Callable) -> void:
	for attempt in ["keep", "rename", "esc"]:
		await opener.call(); await frames(4)
		var ds := dialogs()
		check(ds.size() == 1 and _top() == ds[0] and _focus_in(ds[0]), "%s (%s): Name your flagship opens on top with the keyboard" % [what, attempt])
		if ds.is_empty(): return
		var d = ds[0]
		var before: String = story.flagship_name()
		match attempt:
			"keep":
				await _click(_button(d, "Keep the name"))
			"rename":
				await _click(d.edit); await frames(2)
				d.edit.select_all()
				await _type("Iron Vow"); await frames(2)
				await _click(_button(d, "Rename"))
			"esc":
				await _click(d.edit); await frames(2)
				await _type("Nope"); await frames(2)
				await _key(KEY_ESCAPE)
		await frames(4)
		var want := "Iron Vow" if attempt == "rename" else before
		check(_gone(d) and dialogs().is_empty() and still_up.call(), "%s (%s): one go closes the dialog only" % [what, attempt])
		check(story.flagship_name() == want, "%s (%s): the name is %s (%s)" % [what, attempt, want, story.flagship_name()])
		var h = holder.call()
		if h != null:
			await frames(2)
			check(_focus_in(h), "%s (%s): the screen behind has the keyboard again" % [what, attempt])


# F. Name your flagship over the fleet manifest (its own Rename Flagship link), the victory receipt and the map's two slide-overs
func _walk_rename_over_screens() -> void:
	var d := await _to_intro()
	d._close(); await frames(2)
	await _finish_intro()
	C.fleetScreen("map"); C.changed.emit(); await frames(6)
	check(str(C.page.get("kind", "")) == "fleet", "F: the fleet manifest is up")
	var open_from_fleet := func() -> void:
		var link := _button(ui.page_box, "Rename Flagship")
		if link != null: await _click(link)
		else: story.open_rename()
	check(_button(ui.page_box, "Rename Flagship") != null, "F: the fleet manifest has Rename Flagship")
	await _rename_over("F fleet", open_from_fleet, func() -> bool: return str(C.page.get("kind", "")) == "fleet", func(): return null)
	# A saved victory returns to the same receipt after renaming.
	C.modal_d = null
	C.mapScreen()
	C.RUN["reward"] = {"kind": "battle", "stage": "victory", "rw": {"k": "cred"}, "wrecks": []}
	C.resumeReward(); C.changed.emit(); await frames(6)
	var victory_up := func() -> bool: return C.modal_d is Dictionary and str(C.modal_d.get("kind", "")) == "victory"
	check(victory_up.call(), "F: the victory receipt is up")
	await _rename_over("F victory", func() -> void: story.open_rename(), victory_up, func(): return ui.modal_box)
	# the Dossier and the Map key slide-overs on the map
	C.RUN["reward"] = null
	C.modal_d = null
	C.mapScreen(); C.changed.emit(); await frames(6)
	for which in ["dossier", "key"]:
		ui._open_overlay(which); await frames(6)
		check(ui._overlay == which and _top() != null and ui.is_ancestor_of(_top()), "F: the %s slide-over is up" % which)
		await _rename_over("F " + which, func() -> void: story.open_rename(), func() -> bool: return ui._overlay == which, func(): return _top() if _top() != null and ui.is_ancestor_of(_top()) else ui)   # a rename re-renders the page: the rebuilt slide-over
		# Career over the slide-over (Neon round 2 on PR 2470): it takes the keyboard, one Esc closes Career only, and the
		# slide-over has the keyboard again
		var car = story.open_career(); await frames(6)
		check(car != null and _top() == car and _focus_in(car), "F: Career opens over the %s slide-over with the keyboard" % which)
		await _key(KEY_ESCAPE); await frames(4)
		check((not is_instance_valid(car) or car.is_queued_for_deletion()) and ui._overlay == which, "F: one Esc closes Career only, the %s slide-over stays" % which)
		await frames(3)
		var back = _top()
		check(back != null and ui.is_ancestor_of(back) and _focus_in(back), "F: the %s slide-over has the keyboard again" % which)
		await _key(KEY_ESCAPE); await frames(6)
		check(ui._overlay == "", "F: one Esc then closes the %s slide-over" % which)


func _finish_intro() -> void:
	C.act("closeModal"); await frames()
	if C.modal_d is Dictionary and C.modal_d.get("kind") == "event":
		for action in C.modal_d["acts"]:
			if action[0] == "eventChoice" and action[2] == 1:
				C.act("eventChoice", action[1]); await frames()
				break
	if not (C.modal_d is Dictionary and C.modal_d.get("kind") == "event_result"):
		check(false, "an enabled intro choice opens its result")
		return
	C.act("closeModal"); await frames(6)
	check(C.modal_d == null and not C.RUN.has("pendingArc") and C.page.get("kind") == "map", "the answered intro leaves the bare map")


# H. the sector map's loading cover owns the keyboard (Astra on PR 2470)
func _walk_cover() -> void:
	var d := await _to_intro()
	await _click(d.edit); await frames(2)
	d.edit.select_all(); await _type("Kept"); await frames(2)
	var before: String = story.flagship_name()
	var confirms := [0]
	var cover = load("res://main/load_screen.gd").new()
	cover.on_confirm = func() -> void: confirms[0] += 1
	root.add_child(cover); await frames(4)
	check(not _focus_in(d), "H: the loading cover takes the keyboard off Name your flagship")
	await _key(KEY_ESCAPE); await frames(4)
	check(not _gone(d) and dialogs().size() == 1, "H: Esc under the cover does not close Name your flagship")
	await _type("zz"); await frames(2)
	check(d.edit.text == "Kept", "H: typing under the cover does not reach the name box (%s)" % d.edit.text)
	await _key(KEY_ENTER); await _key(KEY_SPACE); await frames(4)
	check(not _gone(d) and story.flagship_name() == before, "H: Enter under the cover does not rename (%s)" % story.flagship_name())
	check(confirms[0] == 0, "H: with a dialog under the cover, Enter and Space queue no Jump (%d)" % confirms[0])
	cover.queue_free(); await frames(4)
	check(_focus_in(d), "H: when the cover lifts, Name your flagship has the keyboard again")
	await _type("Ash"); await frames(2)
	check(d.edit.text.ends_with("Ash"), "H: and typing reaches the name box again (%s; the box selects its name on focus)" % d.edit.text)
	await _key(KEY_ESCAPE); await frames(4)
	check(_gone(d) and dialogs().is_empty(), "H: one Esc then closes it")
	# over the bare map (no overlay open): Enter queues the real Jump for the pick (issue 1448: map3d.fly_to remembers the
	# stop, the Jump label reads JUMPING WHEN READY), and Esc does nothing under the cover
	await _finish_intro()
	check(ui._routes.size() > 0, "H: the map offers a route")
	if ui._routes.is_empty(): return
	var want := str(ui._routes[ui._routes.size() - 1]["id"])
	ui.pick_route(want); await frames(2)
	var map = MapProbe.new()
	map.ui = ui
	root.add_child(map)
	map.loading = true
	ui.map3d = map
	cover = load("res://main/load_screen.gd").new()
	cover.on_confirm = ui.cover_confirm
	root.add_child(cover); await frames(4)
	await _key(KEY_ENTER); await frames(2)
	check(map._queued_jump and map._queued_id == want and ui.picked == want, "H: over the map, Enter under the cover queues the Jump to the pick (%s, wanted %s)" % [map._queued_id, want])
	check(is_instance_valid(ui._jump_lbl) and ui._jump_lbl.text == "JUMPING WHEN READY", "H: the Jump button says it will jump when ready (%s)" % (ui._jump_lbl.text if is_instance_valid(ui._jump_lbl) else "no Jump label"))
	map.cancel_queued_jump()
	await _key(KEY_SPACE); await frames(2)
	check(map._queued_jump and map._queued_id == want, "H: Space queues it too (%s)" % map._queued_id)
	map.cancel_queued_jump()
	await _key(KEY_ESCAPE); await frames(4)
	check(str(C.page.get("kind", "")) == "map" and C.modal_d == null and is_instance_valid(cover) and not map._queued_jump, "H: Esc under the cover changes nothing")
	ui.map3d = null
	map.queue_free()
	cover.queue_free(); await frames(4)


# G. the Run options drawer on the setup desk, and Career over it
func _walk_run_options() -> void:
	_bind()
	await frames()
	C.act("newRunScreen"); await frames(4)
	ui.desk_opts_open = true; ui.render(); await frames(8)
	var dr = ui.page_box.find_child("RunOptionsDrawer", true, false)
	check(dr != null and _top() != null and _focus_in(_top()), "G: the Run options drawer is up with the keyboard")
	if dr == null: return
	var tg: CheckBox = dr.find_child("MapTrialToggle", true, false)
	check(tg != null, "G: the drawer has its Experimental mode toggle to click")
	if tg != null:
		var was: bool = tg.button_pressed
		var at := await _settled(tg)
		check(at.x >= 0, "G: the drawer's toggle settles at a point the mouse hovers (%s)" % at)
		if at.x >= 0: await _click_at(at)
		await frames(4)
		check(C.map_trial_choice != was, "G: one click inside the drawer works (at %s)" % at)
		tg = ui.page_box.find_child("MapTrialToggle", true, false)
		if tg != null: await _click(tg); await frames(4)
	var car = story.open_career(); await frames(6)
	check(car != null and _top() == car and _focus_in(car), "G: Career opens over the drawer with the keyboard")
	await _key(KEY_ESCAPE); await frames(4)
	check((not is_instance_valid(car) or car.is_queued_for_deletion()) and ui.desk_opts_open, "G: one Esc closes Career only")
	await frames(3)
	var top = _top()
	check(top != null and _focus_in(top), "G: the drawer has the keyboard again")
	await _key(KEY_ESCAPE); await frames(6)
	check(not ui.desk_opts_open, "G: one Esc then closes the drawer")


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
	await _key(KEY_ESCAPE); await frames(4)
	check(not is_instance_valid(t.credits_panel) and is_instance_valid(t.settings_panel), "E: one Esc closes Credits only")
	await frames(3)
	check(_focus_in(t.settings_panel), "E: Settings has the keyboard again")
	t._credits(); await frames(5)
	await create_timer(0.4).timeout
	cp = t.credits_panel
	var cdone: Button = _button(cp, "Done") if is_instance_valid(cp) else null
	check(cdone != null, "E: Credits has Done")
	if cdone != null:
		await _click(cdone); await frames(4)
		check(not is_instance_valid(t.credits_panel) and is_instance_valid(t.settings_panel), "E: one click on Credits' Done closes Credits only")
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
	# Career over the real title, from its own menu link
	var career_link := _button(t, "Career")
	check(career_link != null, "E: the title has Career")
	if career_link != null:
		await _click(career_link); await frames(6)
		var car = _top()
		check(car != null and car.get_script() != null and str(car.get_script().resource_path).ends_with("career_screen.gd") and _focus_in(car),
			"E: one click opens Career over the title with the keyboard")
		if car != null and car.has_method("open"):
			var medals: Button = car.find_child("medals", true, false)
			if medals != null:
				await _click(medals); await frames(4)
				check(str(car.tab) == "medals", "E: a click on a Career tab over the title switches it")
			await _key(KEY_ESCAPE); await frames(4)
			check(not is_instance_valid(car) or car.is_queued_for_deletion(), "E: one Esc closes Career")
			await frames(3)
			check(_focus_in(t), "E: the title has the keyboard again")
	t.queue_free(); m.queue_free()
