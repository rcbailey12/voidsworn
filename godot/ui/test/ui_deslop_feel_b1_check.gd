extends SceneTree
# Issue 4721 (UI-DESLOP-CRAFT-1 PR 3, slice B1): rolling figures, the sliding tab bar, folding blocks and refused presses on
# the screens that use them. The pieces alone are checked in ui/theme/test/t3_kit_check.gd (sections 12 to 15). Here real
# mouse and key events go in and the check waits for states, never for a guessed time.
#   Y1  the Shipyard's figures: credits, command points and hull count to the run's own value, through a second order, a
#       hover preview, another ship and the next yard, and nothing round them moves.
#   Y2  its tabs: the ember bar ends under the open tab by click and by key, at two window sizes and three UI scales.
#   Y3  its folds: Offer Details, Faction Catalog, Full Specs and Shipyard Details, by click and by key.
#   Y4  refusals: a blocked order and a locked choice answer once, a card just taken does not, and Enter still takes a
#       dialog's pick while a blocked button holds the focus.
#   C   Career: its tabs by click and by 1 to 5, on one row and on two, and its folds.
#   R   Progression: Renown counts down when it is spent, a tab change counts nothing, and a blocked unlock refuses.
#   H   a Chorus yard: biomass counts as credits do.
#   S   none of it changes the run or the profile (RULEBOOK 9.9), and the new parts hold no loop, timer or screen read.
# --only=Y1,R after a bare -- runs those sections alone.
#   godot --headless --path godot --script res://ui/test/ui_deslop_feel_b1_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "unsafe_property_access", "unsafe_cast")
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const StoryScript := preload("res://story/story.gd")
const CareerProfile := preload("res://story/career.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const SCRATCH := "user://ui_deslop_feel_b1.json"   # never the player's own map prefs
const OFF := Vector2(2, 2)
const SLOW := 0.25   # motion is watched at a quarter speed, so one slow frame on a busy PC cannot skip a whole one
const STOCK := {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}


class FakeMain extends Node:
	var settings := {"sound": false, "music": false, "quality": "low", "fullscreen": false, "tips": true, "ui_scale": 1.0, "reduce_motion": false}

	func has_campaign() -> bool: return false
	func _note_up() -> bool: return false
	func save_settings() -> void: pass


class Ear extends Node:   # stands in for the sound player and keeps every cue
	var cues: Array[String] = []

	func play(cue: String) -> void: cues.append(cue)

	func refusals() -> int: return cues.count("ui_cancel")


var main: FakeMain
var ear: Ear
var C: Campaign
var ui: CampaignUI
var passed := 0
var fails := 0
var finished := 0


func _initialize() -> void:
	GUARD.arm(self, "ui_deslop_feel_b1_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if ok: passed += 1
	else: fails += 1


func frames(n := 3) -> void:
	for i in n: await process_frame


func slow() -> void:
	Engine.time_scale = SLOW
	await process_frame   # the frame that sets it still runs at full speed


func until(done: Callable, each := Callable(), limit_ms := 4000) -> bool:
	var began := Time.get_ticks_msec()
	while not done.call():
		if Time.get_ticks_msec() - began > limit_ms: return false
		await process_frame
		if each.is_valid(): each.call()
	return true


func point(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)   # through the whole input path, so the engine's own idea of the mouse agrees
	Input.flush_buffered_events()


func click(at: Vector2) -> void:
	point(at)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func press(key: Key, echoes := 0) -> void:
	for step in 2 + echoes:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = step <= echoes
		event.echo = step > 0 and step <= echoes
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func centre(c: Control) -> Vector2:
	return c.get_global_rect().get_center()


func _state() -> String:
	return JSON.stringify(C.RUN) + JSON.stringify(C.META)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	CampaignUI.prefs_path = SCRATCH
	main = FakeMain.new()
	main.name = "Main"
	root.add_child(main)
	ear = Ear.new()
	root.add_child(ear)
	Kit.sound = ear
	C = Campaign.new()
	check(C.load_tables().is_empty(), "the campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	C.rng.rnd_seed(7)
	C.newRun("vex", "sunward")
	C.shipyardScreen({"id": "3-1", "type": "shipyard", "stock": STOCK.duplicate(true)})
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.bind(C)
	C.playtest_default = false
	await frames(6)
	var sections := {"Y1": _figures, "Y2": _tabs, "Y3": _folds, "Y4": _refusals, "C": _career, "R": _renown, "H": _chorus, "S": _source_rules}
	var only := Array(OS.get_cmdline_user_args()).filter(func(a): return a.begins_with("--only="))
	var wanted: Array = sections.keys() if only.is_empty() else Array(only[0].trim_prefix("--only=").split(","))
	for section in wanted:
		await sections[section].call()
		Engine.time_scale = 1.0
	check(finished == wanted.size(), "every section ran to its end (%d of %d)" % [finished, wanted.size()])
	Kit.sound = null
	ui.free()
	if FileAccess.file_exists(SCRATCH): DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	StaticCaches.clear_all()
	print("ui_deslop_feel_b1_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- the yard
func _yard() -> Yard:
	for node in ui.page_box.find_children("*", "MarginContainer", true, false):
		if node is Yard and not node.is_queued_for_deletion(): return node
	return null


# Opens a yard and waits until nothing on it moves. hurt: how much hull each ship has lost.
func _open(id := "3-1", credits := 4000.0, hurt := 0.0, tab := "drydock") -> Yard:
	point(OFF)
	C.modal_d = null
	C.RUN["credits"] = credits
	for ship: Dictionary in C.RUN["fleet"]:
		ship["hp"] = maxf(1.0, floorf(float(C.derive(ship)["maxHp"]) - hurt))
	ui._yard_state["tab"] = tab
	ui._yard_state["uid"] = C.RUN["fleet"][0]["uid"]
	C.shipyardScreen({"id": id, "type": "shipyard", "stock": STOCK.duplicate(true)})
	await frames(6)
	await until(func(): return _counting(ui.page_box).is_empty())
	return _yard()


# The yard drawn after the one with this instance id, or null if none came. (A closure on the old yard would hold a freed node.)
func _after(id: int, each := Callable()) -> Yard:
	await until(func(): return _yard() != null and _yard().get_instance_id() != id, each)
	return _yard() if _yard() != null and _yard().get_instance_id() != id else null


func _counting(under: Node) -> Array:
	return under.find_children("*", "Label", true, false).filter(func(l): return l.has_meta("t3_roll_end"))


# The figure beside a caption on the purse plate.
func _purse(yard: Yard, caption: String) -> Label:
	var labels := yard.find_child("PursePlate", true, false).find_children("*", "Label", true, false)
	for i in labels.size():
		if labels[i].text == caption: return labels[i + 1]
	return null


func _hull(yard: Yard) -> Label:
	return yard._tracks["hull"]["now"]


func _order(under: Node, act: String, arg := "") -> Control:
	for node in under.find_children("*", "Control", true, false):
		if node.get_meta("press_act", "") == act and node.get_meta("press_arg", "") == arg and node.is_visible_in_tree() and not node.is_queued_for_deletion(): return node
	return null


func _hull_words(ship: Dictionary) -> String:
	return "%s / %s" % [C.hull_text(ship["hp"]), C.hull_text(C.derive(ship)["maxHp"])]


func _figures() -> void:
	var yard := await _open("3-1", 4000.0, 40.0)
	check(_counting(yard).is_empty() and _purse(yard, "CREDITS").text == "4000" and _hull(yard).text == _hull_words(yard.selected), "Y1: a yard opens with every figure at its value")
	var flag: Dictionary = C.RUN["fleet"][0]
	yard._select(C.RUN["fleet"][1], false)   # the yard has now shown the second ship's old hull
	var worn := _hull(yard).text
	yard._select(flag, false)
	await frames(3)
	await slow()
	var places := func(y: Yard) -> Array: return [y.find_child("PursePlate", true, false).get_global_rect()] + y._tab_buttons.values().map(func(b): return b.get_global_rect())
	var still: Array = places.call(yard)
	var shown := {"credits": [], "hull": [], "still": true}
	var watch := func():
		var y := _yard()
		if y == null: return
		shown.credits.append(_purse(y, "CREDITS").text.to_int())
		shown.hull.append(_hull(y).text.to_int())
		shown.still = shown.still and places.call(y) == still
	# Repair, with the pointer left resting on the order, then Repair Fleet before the first count ends
	click(centre(_order(yard, "repair", flag["uid"])))
	yard = await _after(yard.get_instance_id())
	check(yard != null, "Y1: Repair rebuilds the yard")
	await frames(2)
	check(_purse(yard, "CREDITS").has_meta("t3_roll") and _hull(yard).has_meta("t3_roll"), "Y1: credits and hull count under a pointer that rests on the order (%s, %s)" % [_purse(yard, "CREDITS").text, _hull(yard).text])
	watch.call()
	await until(func(): return _purse(_yard(), "CREDITS").text.to_int() < 3997, watch, 1000)
	var first_bill: float = C.RUN["credits"]
	var both: bool = _purse(yard, "CREDITS").has_meta("t3_roll") and _hull(yard).has_meta("t3_roll")
	click(centre(_order(yard, "repairAll")))
	yard = await _after(yard.get_instance_id(), watch)
	check(yard != null and both and C.RUN["credits"] < first_bill, "Y1: Repair Fleet lands while both still count")
	await until(func(): return _counting(yard).is_empty(), watch)
	var falls: bool = range(1, shown.credits.size()).all(func(i): return shown.credits[i] <= shown.credits[i - 1])
	var rises: bool = range(1, shown.hull.size()).all(func(i): return shown.hull[i] >= shown.hull[i - 1])
	var values := {}
	for v in shown.credits: values[v] = true
	check(falls and rises and values.size() >= 5, "Y1: through both orders credits only fall and hull only rises (%d values, %d to %d)" % [values.size(), shown.credits.max(), shown.credits.min()])
	check(_purse(yard, "CREDITS").text == C.numstr(C.RUN["credits"]) and _hull(yard).text == _hull_words(flag), "Y1: both end on the run's own figures (%s, %s)" % [_purse(yard, "CREDITS").text, _hull(yard).text])
	check(shown.still, "Y1: the purse plate and the tabs held their places")
	# another ship, repaired while it was off the bench
	yard._select(C.RUN["fleet"][1], false)
	check(worn != _hull_words(C.RUN["fleet"][1]) and _hull(yard).text == _hull_words(C.RUN["fleet"][1]) and not _hull(yard).has_meta("t3_roll_end"), "Y1: another ship shows its new hull at once (%s, was %s)" % [_hull(yard).text, worn])
	# a preview under the pointer is newer than the count
	yard = await _open("3-1", 4000.0, 40.0)
	click(centre(_order(yard, "repair", flag["uid"])))
	yard = await _after(yard.get_instance_id())
	await frames(2)
	var counted: bool = _hull(yard).has_meta("t3_roll")
	point(centre(_order(yard, "upgradeMk", flag["uid"])))
	var preview := _hull(yard).text
	check(counted and preview != _hull_words(flag) and preview == C.hull_text(C.preview_op("upgradeMk", flag["uid"]).filter(func(r): return r["stat_key"] == "hull")[0]["new"]), "Y1: a hover preview takes over a counting hull (%s)" % preview)
	var kept := [true]
	await until(func(): return _counting(yard).is_empty(), func(): kept[0] = kept[0] and _hull(yard).text == preview)
	await frames(3)
	check(kept[0] and _hull(yard).text == preview and not _hull(yard).has_meta("t3_roll"), "Y1: and no step of the count writes over it (%s)" % _hull(yard).text)
	point(OFF)
	check(_hull(yard).text == _hull_words(flag), "Y1: leaving the order puts the ship's own hull back")
	# the next yard: another stop, and the same stop number one sector on
	for step: Array in [["4-0", 1000.0, 0], ["4-0", 2500.0, 1]]:
		C.RUN["sector"] = float(C.RUN["sector"]) + step[2]
		C.RUN["credits"] = step[1]
		C.shipyardScreen({"id": step[0], "type": "shipyard", "stock": STOCK.duplicate(true)})
		var rolled := [0]
		yard = await _after(yard.get_instance_id())
		for i in 5:
			rolled[0] += _counting(yard).size()
			await process_frame
		check(rolled[0] == 0 and _purse(yard, "CREDITS").text == C.numstr(step[1]), "Y1: a new yard counts nothing (stop %s, sector %s: %s)" % [step[0], C.numstr(C.RUN["sector"]), _purse(yard, "CREDITS").text])
	# a hull bought: command points count too
	var points: float = C.fleetCP()
	C.RUN["cpCap"] = 40.0
	yard = await _open("4-0", 4000.0)
	C.act("buyHull", "warden")
	yard = await _after(yard.get_instance_id())
	await frames(2)
	var moving := _purse(yard, "COMMAND POINTS").has_meta("t3_roll")
	await until(func(): return _counting(yard).is_empty())
	check(C.fleetCP() > points and moving and _purse(yard, "COMMAND POINTS").text == C.numstr(C.fleetCP()) + " / " + C.numstr(C.commandCap()), "Y1: command points count to %s" % _purse(yard, "COMMAND POINTS").text)
	# Reduce Motion
	main.settings["reduce_motion"] = true
	yard = await _open("4-0", 4000.0, 40.0)
	click(centre(_order(yard, "repair", flag["uid"])))
	yard = await _after(yard.get_instance_id())
	check(_counting(yard).is_empty() and _purse(yard, "CREDITS").text == C.numstr(C.RUN["credits"]) and _hull(yard).text == _hull_words(flag), "Y1: under Reduce Motion the new figures are there at once")
	main.settings["reduce_motion"] = false
	finished += 1


# Where the bar belongs under a tab, in the window's pixels.
func _bar_goal(tab: Control, k: float) -> Rect2:
	var on := tab.get_global_rect()
	var side := roundf(10.0 * k)
	var thick := roundf(3.0 * k)
	return Rect2(on.position.x + side, on.end.y - thick, on.size.x - side * 2.0, thick)


func _bar_now(bar: T3.TabSlide) -> Rect2:
	return Rect2(bar.global_position + bar.bar.position, bar.bar.size)


func _tabs() -> void:
	for row: Array in [[1080, 1.0], [1080, 1.15], [1080, 1.3], [1440, 1.0], [1440, 1.15], [1440, 1.3]]:
		root.size = Vector2i(row[0] * 16 / 9, row[0])
		UiScale.set_player(row[1])
		await frames(4)
		var yard := await _open("4-0", 4000.0)
		var before := _state()
		var slowly: bool = row in [[1080, 1.0], [1440, 1.3]]   # the slide itself is watched at the two ends of the range
		if slowly: await slow()
		else: Engine.time_scale = 1.0
		var tag := "%dp at %.2f" % row
		var bar := yard._tab_bar
		var tabs: Dictionary = yard._tab_buttons
		check(_bar_now(bar) == _bar_goal(tabs["drydock"], yard.k), "Y2: at %s the bar opens under the open tab (%s, want %s)" % [tag, _bar_now(bar), _bar_goal(tabs["drydock"], yard.k)])
		for by in ["click", "key"]:
			for id in ["market", "broker", "drydock"]:
				var places: Array = tabs.values().map(func(b): return b.get_global_rect())
				var seen := {"steps": {}, "still": true}
				if by == "click": click(centre(tabs[id]))
				else:
					tabs[id].grab_focus()
					press(KEY_ENTER)
				var there := await until(func(): return _bar_now(bar) == _bar_goal(tabs[id], yard.k), func():
					seen.steps[bar.bar] = true
					seen.still = seen.still and tabs.values().map(func(b): return b.get_global_rect()) == places)
				check(yard._active_tab == id and there and (seen.steps.size() >= 3 or not slowly) and seen.still, "Y2: at %s the bar slides to %s by %s and no tab moves (%d places)" % [tag, id, by, seen.steps.size()])
		main.settings["reduce_motion"] = true
		click(centre(tabs["market"]))
		await frames(2)
		check(_bar_now(bar) == _bar_goal(tabs["market"], yard.k), "Y2: at %s it is there at once under Reduce Motion" % tag)
		main.settings["reduce_motion"] = false
		check(_state() == before, "S: at %s the tabs changed nothing in the run or the profile" % tag)
	# a second pick while the first still slides
	await slow()
	var yard := _yard()
	click(centre(yard._tab_buttons["drydock"]))
	await until(func(): return yard._tab_bar.bar.position.x < yard._tab_buttons["market"].position.x - 10.0)
	click(centre(yard._tab_buttons["broker"]))
	check(await until(func(): return _bar_now(yard._tab_bar) == _bar_goal(yard._tab_buttons["broker"], yard.k)), "Y2: a second pick half way ends exactly under the last one")
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await frames(4)
	finished += 1


# One folding block, opened and shut twice: with the pointer, then with Enter on its focused link.
func _fold_both_ways(what: String, link: Button, box: Control, words: String, scroll: ScrollContainer, below := Callable()) -> void:
	check(link.text == words and link.is_visible_in_tree() and not box.visible, "Y3: %s starts shut and its link reads \"%s\"" % [what, link.text])
	var clip := box.get_parent() as T3.Fold
	check(clip != null and not clip.visible, "Y3: %s takes no room while it is shut" % what)
	if clip == null: return
	for by in ["click", "key"]:
		for open in [true, false]:
			if scroll != null:
				scroll.ensure_control_visible(link)
				await frames(2)
			var seen := {"steps": {}, "joined": true}
			if by == "click": click(centre(link))
			else:
				link.grab_focus()
				press(KEY_ENTER)
			check(box.visible == open, "Y3: %s is %s in the %s's own frame" % [what, "open" if open else "shut", by])
			var there := await until(func(): return clip.share == float(open) and clip.visible == open, func():
				seen.steps[clip.size.y] = true
				if below.is_valid(): seen.joined = seen.joined and below.call())
			await frames(3)
			var full := box.get_combined_minimum_size().y
			check(there and seen.steps.size() >= 3 and seen.joined and (clip.size.y == full if open else not clip.visible) and full > 10.0, "Y3: %s glides %s by %s (%d heights, full %.0f)" % [what, "open" if open else "shut", by, seen.steps.size(), full])
			if by == "key": check(link.has_focus(), "Y3: %s keeps the focus on its link" % what)


func _folds() -> void:
	var yard := await _open("4-0", 4000.0)
	var before := _state()
	await slow()
	await _fold_both_ways("Shipyard Details", yard._details_box.get_meta("opener", null), yard._details_box, "Shipyard Details", null)
	# Full Specs has its own order in the rail
	var specs := yard._full_specs_box
	var clip := specs.get_parent() as T3.Fold
	await _fold_both_ways("Full Specs", yard._full_specs_btn, specs, "Full Specs", null)
	click(centre(yard._full_specs_btn))
	await until(func(): return clip.share == 1.0)
	await frames(3)
	var view := yard.inspector_scroll.get_global_rect()
	var in_sight := view.intersection(specs.get_global_rect()).size.y
	check(in_sight >= minf(view.size.y, specs.size.y) - 2.0, "Y3: Full Specs is scrolled into sight once it is open (%.0f of %.0f, room %.0f)" % [in_sight, specs.size.y, view.size.y])
	click(centre(yard._tab_buttons["broker"]))
	check(not specs.visible and not clip.visible and clip.share == 0.0 and not yard._full_specs_btn.button_pressed, "Y3: a tab change shuts Full Specs with no room left behind")
	await frames(6)
	# the broker's list: an offer's details and the catalog under it
	var card: Control = yard._hull_cards[0]
	var toggle := yard.find_child("CatalogToggle", true, false) as Button
	var rows := yard.find_child("CatalogRows", true, false) as Control
	check(card.details.get_meta("opener", null) == card.opener and card.opener.text.to_lower() == "offer details", "Y3: the offer's link opens its details (%s)" % card.opener.text)
	var under := func() -> bool: return toggle.get_global_rect().position.y >= card.get_global_rect().end.y - 0.5
	await _fold_both_ways("Offer Details", card.opener, card.details, card.opener.text, yard.market_scroll, under)
	check(not card.body.visible, "Y3: a shut offer keeps no empty body")
	var hidden := FactionCatalogCount.of(rows)
	await _fold_both_ways("Faction Catalog", toggle, rows, "Faction Catalog (%d)" % hidden, yard.market_scroll)
	click(centre(toggle))
	check(yard.state["catalog_open"] == true, "Y3: the catalog remembers it is open in the click's own frame")
	yard = await _open("4-0", C.RUN["credits"], 0.0, "broker")
	rows = yard.find_child("CatalogRows", true, false) as Control
	check(rows.visible and (rows.get_parent() as T3.Fold).share == 1.0 and yard.find_child("CatalogToggle", true, false).button_pressed, "Y3: and a redrawn yard has it open with no glide")
	main.settings["reduce_motion"] = true
	card = yard._hull_cards[0]
	yard.market_scroll.ensure_control_visible(card.opener)
	await frames(2)
	click(centre(card.opener))
	check(card.body.visible and (card.details.get_parent() as T3.Fold).share == 1.0, "Y3: under Reduce Motion an offer opens at once")
	click(centre(card.opener))
	check(not card.body.visible, "Y3: and shuts at once")
	main.settings["reduce_motion"] = false
	check(_state() == before, "S: the folds changed nothing in the run or the profile")
	finished += 1


class FactionCatalogCount:
	static func of(rows: Control) -> int: return rows.get_children().filter(func(row): return row.has_meta("catalog")).size()


func _marked(b: Control) -> bool:
	var mark := b.get_node_or_null("T3Refused") as Node2D
	return mark != null and mark.visible


# What n clicks (or a key) on a control did: [cues, shaken, marked], once it is still again. Its rect must not move.
func _refusal(b: Control, act: Callable) -> Array:
	var home := b.get_global_rect()
	var moved := [0.0, true]
	ear.cues.clear()
	await slow()
	act.call()
	var marked := _marked(b)
	await until(func(): return not b.has_meta("t3_ot_tween"), func():
		moved[0] = maxf(moved[0], absf(b.offset_transform_position.x))
		moved[1] = moved[1] and b.get_global_rect() == home)
	Engine.time_scale = 1.0
	var out := [ear.refusals(), moved[0] > 0.5, marked]
	check(moved[1] and b.offset_transform_position == Vector2.ZERO and not b.offset_transform_enabled and moved[0] <= 4.0, "Y4: %s is exactly home and its hit area never moved (%.1f px)" % [b.get_meta("press_act", b.name), moved[0]])
	await until(func(): return not _marked(b))
	return out


func _refusals() -> void:
	var yard := await _open("4-0", 0.0, 40.0)
	var before := _state()
	var uid := str(yard.selected["uid"])
	var generation: int = yard.state["generation"]
	var mark_up := _order(yard, "upgradeMk", uid)
	check(mark_up.disabled, "Y4: with no credits the Mark upgrade is blocked")
	check(await _refusal(mark_up, func(): click(centre(mark_up))) == [1, true, true], "Y4: a click on it is refused once, with a shake and a mark")
	check(await _refusal(mark_up, func(): for i in 20: click(centre(mark_up))) == [20, true, true], "Y4: twenty clicks are refused twenty times and it ends at home")
	mark_up.grab_focus()
	check(await _refusal(mark_up, func(): press(KEY_ENTER, 4)) == [1, true, true], "Y4: a held Enter on it is refused once")
	check(await _refusal(mark_up, func(): press(KEY_SPACE)) == [1, true, true], "Y4: and so is Space")
	main.settings["reduce_motion"] = true
	check(await _refusal(mark_up, func(): click(centre(mark_up))) == [1, false, true], "Y4: under Reduce Motion it is marked and does not shake")
	main.settings["reduce_motion"] = false
	var details: Button = yard._details_box.get_meta("opener", null)
	ear.cues.clear()
	click(centre(details))
	check(ear.refusals() == 0 and not _marked(details), "Y4: a live control is never refused")
	check(_yard() == yard and yard.state["generation"] == generation and _state() == before, "S: refusals changed nothing in the run or the yard")
	# choices: one locked, one live
	var list := [["eventChoice", "0", 0], ["noSuchAct", "1", 1]]
	var locked := ui.choice("Pay the toll", "Costs 50 credits.", "eventChoice", "0", list)
	var live := ui.choice("Move on", "", "noSuchAct", "1", list)
	var column := VBoxContainer.new()
	column.position = Vector2(600, 300)
	column.size = Vector2(700, 0)
	column.add_child(locked)
	column.add_child(live)
	ui.root.add_child(column)
	await frames(3)
	check(await _refusal(locked, func(): click(centre(locked))) == [1, true, true], "Y4: a locked choice is refused once")
	var taken := [0]
	live.pressed.connect(func(): taken[0] += 1)
	click(centre(live))
	check(await _refusal(live, func(): click(centre(live))) == [0, false, false] and taken[0] == 1 and live.disabled, "Y4: a second click on a choice just taken is no refusal, and takes nothing more")
	column.free()
	# a dialog's Enter takes its pick, also while a blocked button holds the focus
	C.show_modal("boon", {"patron": "iron", "offer": [{"id": "L_iron", "r": 3}, {"id": "a_aim", "r": 0}], "rerollCost": 40}, [["takeBoon", "0", 1], ["takeBoon", "1", 1], ["boonReroll", "", 0]])
	await frames(6)
	var reroll := _order(ui.modal_box, "boonReroll")
	check(reroll != null and reroll.disabled, "Y4: the reroll is blocked")
	check(await _refusal(reroll, func(): click(centre(reroll))) == [1, true, true], "Y4: a click on it is refused")
	reroll.grab_focus()
	ear.cues.clear()
	press(KEY_ENTER)
	check(ear.refusals() == 0 and not _marked(reroll) and ui._pick.at == 0, "Y4: Enter still goes to the dialog's cards and is no refusal")
	C.modal_d = null
	# a Lineage skill the admiral has is disabled because it is theirs, one that needs a level is blocked
	var kept_run = C.RUN
	C.RUN = null   # skills are recorded between runs
	C.SAVED_RUN = null
	C.META["mastery"]["vex"] = int(C.LINEAGE_XP[5])
	check(C.lineagePick(C.lineageNodes("vex").filter(func(n): return n["state"] == "available")[0]["key"]), "Y4: a Lineage skill is recorded")
	C.act("lineage", "vex")
	await frames(6)
	var skills := {}
	for card in ui.page_box.find_children("LineageSkill*", "", true, false):
		if card.disabled and not skills.has(card.get_meta("lineage_state", "")): skills[card.get_meta("lineage_state", "")] = card
	for step: Array in [["chosen", [0, false, false]], ["future", [1, false, true]]]:   # flush with its scroll, so a shake would be cut off
		var card: Control = skills.get(step[0])
		check(card != null, "Y4: the Lineage page has a skill that is %s (%s)" % [step[0], skills.keys()])
		if card == null: continue
		ui._page_scroll.ensure_control_visible(card)
		await frames(3)
		check(await _refusal(card, func(): click(centre(card))) == step[1], "Y4: a click on a %s Lineage skill is %s" % [step[0], "no refusal" if step[0] == "chosen" else "refused by the sound and the mark alone"])
	C.RUN = kept_run
	finished += 1


# ---------------------------------------------------------------- Career
func _career() -> void:
	var story := StoryScript.new()
	root.add_child(story)
	story.career.persist = false
	story.career.P = CareerProfile.default_profile()
	story.career.P.admirals = {"vex": {"battles": 2, "runs": 1, "flagships": ["Dawnbreaker"], "titles": {}}}
	var before := var_to_str(story.career.P)
	var most_rows := []
	for size: Vector2i in [Vector2i(1920, 1080), Vector2i(560, 1080)]:
		root.size = size
		await frames(3)
		var screen = story.open_career()
		await frames(5)
		var rows := {}
		var tabs := func() -> Array: return screen.tab_row.get_children()
		await slow()
		var tag := "%d wide" % size.x
		check(tabs.call().size() == 5 and _bar_now(screen.tab_bar) == _bar_goal(tabs.call()[0], screen.k), "C: %s: the bar opens under Records" % tag)
		for i in [3, 1, 0, 4, 2, 1, 0]:
			var from: Control = tabs.call().filter(func(t): return t.name == screen.tab)[0]
			var level: bool = from.position.y == tabs.call()[i].position.y
			var steps := {}
			var places := {}
			if i % 2 == 0: click(centre(tabs.call()[i]))
			else: press(KEY_1 + i)
			var there := await until(func(): return _bar_now(screen.tab_bar) == _bar_goal(tabs.call()[i], screen.k), func():
				steps[screen.tab_bar.bar.position.y] = true
				places[screen.tab_bar.bar.position.x] = true)
			for tab: Control in tabs.call(): rows[tab.position.y] = true
			check(there and screen.tab == str(tabs.call()[i].name) and steps.size() <= (1 if level else 2) and (places.size() >= 3 or size.x < 1920), "C: %s: tab %d has the bar and it kept to its row (%s, %d places)" % [tag, i + 1, steps.keys(), places.size()])
		most_rows.append(rows.size())
		screen._close()
		await frames(3)
	check(most_rows == [1, 2], "C: the tabs stood on one row in the wide window and on two in the narrow one (%s)" % [most_rows])
	root.size = Vector2i(1920, 1080)
	await frames(3)
	var screen = story.open_career()
	await frames(5)
	for step: Array in [["records", "Full record"], ["titles", "Faction titles"]]:
		screen.set_tab(step[0])
		await frames(4)
		var links: Array = screen.body.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("disclosure", "") == step[1])
		check(not links.is_empty(), "C: %s lists %s" % [step[0], step[1]])
		var link: Button = links[0]
		var box: Control = link.get_parent().get_child(link.get_index() + 1).get_child(0)
		check(box.get_meta("opener", null) == link, "C: %s: the block still follows its link" % step[1])
		await _fold_both_ways(step[1], link, box, link.text, screen.scroll)
	check(var_to_str(story.career.P) == before, "S: Career's tabs and folds changed nothing in the profile")
	screen._close()
	await frames(2)
	story.free()
	finished += 1


# ---------------------------------------------------------------- Progression
func _renown() -> void:
	C.playtest_default = false
	C.META["renown"] = 1040.0
	C.act("progTab", "legacy")
	await frames(6)
	var figure := func() -> Label:
		var labels := ui.page_box.find_children("*", "Label", true, false).filter(func(l): return not l.is_queued_for_deletion() and l.is_visible_in_tree())
		for i in labels.size():
			if labels[i].text == "Renown": return labels[i - 1]
		return null
	check(figure.call().text == "1040" and _counting(ui.page_box).is_empty(), "R: Progression opens with Renown at its value")
	var buy: Button = ui.page_box.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyLegacy" and not b.disabled)[0]
	ui._page_scroll.ensure_control_visible(buy)
	await frames(2)
	var spot: Rect2 = figure.call().get_parent().get_global_rect()
	var seen := {"values": {}, "last": 1040, "falls": true, "still": true}
	await slow()
	click(centre(buy))
	var left: float = C.META["renown"]
	check(left < 1040.0, "R: an unlock is bought (%s left)" % C.numstr(left))
	var spent := buy.get_instance_id()
	await until(func(): return instance_from_id(spent) == null)
	var watch := func():
		var l: Label = figure.call()
		seen.values[l.text] = true
		seen.falls = seen.falls and l.text.to_int() <= seen.last
		seen.last = l.text.to_int()
		seen.still = seen.still and l.get_parent().get_global_rect().position.x == spot.position.x and l.get_parent().get_global_rect().size == spot.size
	await until(func(): return _counting(ui.page_box).is_empty(), watch)
	check(figure.call().text == C.numstr(left) and seen.values.size() >= 4 and seen.falls, "R: Renown counts down to %s (%d values)" % [figure.call().text, seen.values.size()])
	check(seen.still, "R: and the head held its place while it counted")
	# spent and gone to another tab half way: nothing counts there, now or after the next purchase from the old number
	C.META["renown"] = 5000.0
	C.act("progTab", "legacy")
	await until(func(): return _counting(ui.page_box).size() > 0)
	C.act("progTab", "mastery")
	var rolled := [0]
	await frames(1)
	for i in 6:
		await process_frame
		rolled[0] += _counting(ui.page_box).size()
	check(rolled[0] == 0 and figure.call().text == "5000" and ui._figures == {"renown": 5000.0}, "R: a tab change counts nothing and keeps no half-way number (%s)" % [ui._figures])
	# not enough: a blocked unlock
	C.META["renown"] = 0.0
	C.act("progTab", "legacy")
	await frames(6)
	await until(func(): return _counting(ui.page_box).is_empty())
	var before := _state()
	var blocked: Button = ui.page_box.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyLegacy")[0]
	ui._page_scroll.ensure_control_visible(blocked)
	await frames(2)
	check(blocked.disabled and await _refusal(blocked, func(): click(centre(blocked))) == [1, true, true], "R: an unlock you cannot pay for is refused once")
	blocked.grab_focus()
	check(await _refusal(blocked, func(): press(KEY_ENTER)) == [1, true, true], "R: by Enter too")
	check(_state() == before, "S: and nothing in the profile changed")
	finished += 1


# ---------------------------------------------------------------- a Chorus yard
func _chorus() -> void:
	C.newRun("matriarch", "chorus")
	C.RUN["bio"] = 900.0
	var yard := await _open("1-2", 0.0, 60.0)
	var ship: Dictionary = yard.selected
	check(_purse(yard, "CREDITS") == null and _purse(yard, "BIOMASS").text == "900" and _hull(yard).text == _hull_words(ship), "H: a Chorus yard opens on its biomass")
	await slow()
	click(centre(_order(yard, "repair", ship["uid"])))
	yard = await _after(yard.get_instance_id())
	await frames(2)
	var counted: bool = _purse(yard, "BIOMASS").has_meta("t3_roll") and _hull(yard).has_meta("t3_roll")
	await until(func(): return _counting(yard).is_empty())
	check(counted and C.RUN["bio"] < 900.0 and _purse(yard, "BIOMASS").text == C.numstr(C.RUN["bio"]) and _hull(yard).text == _hull_words(ship), "H: a repair counts its biomass and its hull (%s, %s)" % [_purse(yard, "BIOMASS").text, _hull(yard).text])
	finished += 1


# ---------------------------------------------------------------- S: how it is built
func _source_rules() -> void:
	for path in ["res://ui/theme/t3/t3_tab_slide.gd", "res://ui/theme/t3/t3_fold.gd"]:
		var code := FileAccess.get_file_as_string(path)
		check(code.length() > 500, "S: %s is readable" % path.get_file())
		for word in ["SCREEN_TEXTURE", "ShaderMaterial", "set_loops", "Timer.new", "create_timer", "get_tree().create_tween", "static var"]:
			check(not code.contains(word), "S: %s uses no %s" % [path.get_file(), word])
	for path in ["res://ui/campaign/shipyard.gd", "res://ui/career/career_screen.gd", "res://ui/campaign/choice_button.gd", "res://ui/campaign/ship_offer_card.gd", "res://ui/campaign/t3_dialog.gd"]:
		var code := FileAccess.get_file_as_string(path)
		check(code.length() > 500 and not code.contains("create_tween"), "S: %s leaves its motion to the kit" % path.get_file())
	finished += 1
