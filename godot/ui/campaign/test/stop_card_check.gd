extends SceneTree
# Issue 4781 (Pack 2 M2): the one hover card on the sector map, headless on the real campaign UI and 3D map at 1920x1080.
# K  for every stop on the map in each Hunter state (met, possible, certain, a yard or an event he holds, his rematch, the story cards off,
#    a hurt fleet): one box at most, inside the window and clear of the left column. The outlines are the group the map drew, the squares are
#    the map's danger, the marks are what View.stop says the stop pays, and the words that must stay are words on the card;
# D  a stop that is done, a stop from an old save with no reward, a Chorus fleet's biomass and a card filled before the map has its stops;
# O  a pointer on a route row, the picked jump, the arrow keys and a fleet in flight: never a second box;
# E  a stop at each edge and corner of the map still has its whole card on screen;
# B  two hovers in one frame build one card, a resting pointer builds no more, and the old card is freed at once;
# W  every faction's ships and every core's name fit the card at 90, 100 and 130 percent.
# RULEBOOK 9.9: after each part the run, the profile and the random numbers are what they were.
#   godot --headless --path godot --script res://ui/campaign/test/stop_card_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const View = preload("res://campaign/campaign_view.gd")
const System = preload("res://ui/campaign/map3d_system.gd")
const HullGauge = preload("res://ui/theme/t3/t3_hull_gauge.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")
const SCRATCH := "user://stop_card_check.json"   # never the player's own map prefs
const FIGHTS := ["battle", "elite", "boss"]
const KINDS := ["battle", "elite", "boss", "event", "shipyard", "drydock"]
const WINDOW := Vector2(1920, 1080)
const PARTS := 6

var fails := 0
var passed := 0
var finished := 0
var seen := {}   # what the walk met: "<state>: <kind>, <hunter>"
var c
var ui
var chart


func _initialize() -> void:
	UI.prefs_path = SCRATCH
	GUARD.arm(self, "stop_card_check", 170.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if ok:
		passed += 1
		return
	fails += 1
	print("FAIL " + message)


func _frames(n := 2) -> void:
	for i in n: await process_frame


func _run() -> void:
	root.size = Vector2i(WINDOW)
	UiScale.set_player(1.0)
	c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, err); quit(1); return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	for seed_value in range(1, 400):   # a map with every kind of stop and at least two next jumps
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		var kinds := {}
		for n in _stops(): kinds[n["type"]] = true
		if c.availableNodes().size() >= 2 and kinds.has_all(KINDS): break
	c.mapScreen()
	ui = UI.new()
	root.add_child(ui)
	ui.bind(c)
	chart = ui.map3d
	await _frames(4)
	var deadline := Time.get_ticks_msec() + 60000
	while chart.loading and Time.get_ticks_msec() < deadline: await process_frame
	if chart._arrival_tween != null: chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO
	chart._cam_zoom = 1.0
	chart._live_frame(0.5)
	await _frames(4)
	_check(not chart.loading and KINDS.all(func(kind): return _stops().any(func(n): return n["type"] == kind)), "the seeded map loads with every kind of stop")
	await _states()
	await _odd_stops()
	await _one_box()
	await _edges()
	await _builds()
	await _fits()
	for want in ["battle, ", "elite, ", "boss, ", "event, ", "shipyard, ", "drydock, ", "battle, possible", "battle, certain", "event, certain", "shipyard, certain",
			"drydock, certain", "boss, certain"]:
		_check(seen.keys().any(func(k): return k.ends_with(": " + want)), "the walk met a stop of this kind and Hunter state: " + want)
	_check(finished == PARTS, "every part ran to its end (%d of %d)" % [finished, PARTS])
	_check(passed > 1500, "the check did its work (%d)" % passed)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	print("stop_card_check: %s (%d passed, %d failed)" % ["FAIL" if fails else "PASS", passed, fails])
	quit(1 if fails else 0)


# ---------------------------------------------------------------- set up
func _stops() -> Array:
	var out := []
	for col in c.RUN["map"]["cols"]: out.append_array(col)
	return out


func _hunter(clock: float, strike: bool, met := 0.0) -> void:
	var N = c.ensureHunter()   # test set-up only: the screens never call this
	N["met"] = met; N["dead"] = false
	c.RUN["hunterClock"] = clock; c.RUN["hunterStrike"] = strike


func _refresh() -> void:
	c.page["data"]["avail"] = c.availableNodes()
	chart._refresh()
	ui.render()
	await _frames(4)


func _facts() -> String:
	return JSON.stringify(c.RUN) + JSON.stringify(c.META) + str(c.rng.rng_s) + str(c.UID) + str(ui.picked)


func _hover(id: String) -> void:
	chart._hot_by_key = false
	chart._set_hot("")
	chart._set_hot(id)
	await _frames()


# ---------------------------------------------------------------- what is on the card
func _on_card(kind: Variant) -> Array:
	return chart.card_box.find_children("*", "", true, false).filter(func(x): return is_instance_of(x, kind))


func _words() -> Array:
	return _on_card(Label).map(func(l): return l.text)


func _near(a: Color, b: Color) -> bool:
	return a.a > 0.5 and absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.12


func _marks() -> Array:
	return _on_card(TextureRect).filter(func(x): return x.has_meta("reward_mark")).map(func(x): return x.get_meta("reward_mark"))


func _outlines() -> Array:
	return _on_card(HullGauge).map(func(g): return [g.spec["code"], g.get_meta("length", 0.0)])


# The ships the map really put at this stop, read back from the danger level its own fleet was built with.
func _group(id: String) -> Array:
	var fleet: Node = chart._nodes[id]["obj"].get_node_or_null("EnemyFleet")
	if fleet == null or not c.findNode(id)["type"] in FIGHTS: return []   # a held stop below is a fight that this check turned into a yard
	var fac: String = chart._nodes[id]["fac"]
	return System.fight_group(c.findNode(id), int(c.RUN["sector"]), fleet.get_meta("danger_level", 0)).map(func(m):
		return [chart._code_for(fac, chart._member_class(fac, m)), m["length"]])


# View.stop's words for what the stop pays, as the marks they stand for.
func _paid(stop: Dictionary) -> Array:
	var words := str(stop["reward"]).to_lower()
	var out := []
	for pair in [["signal", "command"], ["refit", "refit"], ["credits", "coins"], ["biomass", "bio_cost"], ["repairs", "repair"]]:
		if words.contains(pair[0]): out.append(pair[1])
	for i in maxi(stop.get("salvage_offer", []).size(), 1 if words.contains("salvage") else 0): out.append("crate")
	return out


# Everything one open card must hold, whatever the stop.
func _card(id: String, tag: String) -> void:
	var n = c.findNode(id)
	var stop := View.stop(c, n)
	var words := _words()
	var text := "\n".join(PackedStringArray(words))
	var box := Rect2(chart.card.position, chart.card.size)
	var where := "%s: %s %s" % [tag, n["type"], id]
	seen["%s: %s, %s" % [tag, n["type"], "" if not stop["hunter"] else ("certain" if stop["hunter_certain"] else "possible")]] = true
	_check(Rect2(Vector2.ZERO, WINDOW).encloses(box), where + ": the card is inside the window " + str(box))
	_check(box.position.x >= ui.px(UI.COL_W), where + ": the card is clear of the left column " + str(box))
	_check(chart.hunter_callout_rect == (box if stop["hunter"] else Rect2()), where + ": the Hunter's box is this card and no other (%s, %s)" % [chart.hunter_callout_rect, box])
	_check(chart.card_box.get_child_count() == 1 and is_equal_approx(chart.card_box.size.x, ui.px(372)), where + ": one card, 372 px wide (%s)" % chart.card_box.size.x)
	_check(words[0] == stop["name"], where + ": the name leads: " + words[0])
	var hex: TextureRect = chart.card_box.find_child("Hex", true, false)
	var rim: Color = GS.HUNTER if stop["hunter"] else T3.colour(&"edge_lit")
	_check(hex.size == Vector2.ONE * ui.px(56) and hex.texture.get_size() == hex.size and _near(hex.texture.get_image().get_pixel(int(hex.size.x) / 2, 1), rim),
		where + ": a 56 px hex, its rim in the Hunter's colour at his stops only (%s, %s)" % [hex.size, hex.texture.get_size()])
	for l: Label in _on_card(Label):
		_check(l.get_theme_font_size("font_size") >= ui.px(17) and (l.max_lines_visible < 0 or l.get_line_count() <= l.max_lines_visible), where + ": every word is whole and 17 px or more: " + l.text)
	# the picture
	var danger: Dictionary = {} if stop["done"] else chart.intel.danger(n)
	var squares: Array = _on_card(Control).filter(func(x): return x.has_meta("lit"))
	_check(squares.size() == int(not danger.is_empty()), where + ": danger squares only at a fight ahead")
	if not danger.is_empty():
		_check(squares.size() == 1 and squares[0].get_meta("lit", -1.0) == float(danger["level"]) and danger["level"] in [1, 2, 3, 4] and words.has("%s (estimate)" % danger["band"]),
			where + ": %d of 4 squares and the band's word (%s)" % [danger["level"], text])
	_check(_outlines() == ([] if stop["done"] else _group(id)), where + ": the outlines are the ships on the map (%s, %s)" % [_outlines(), _group(id)])
	_check(n["type"] in FIGHTS or _outlines().is_empty(), where + ": no ships where the map has none")
	_check(_marks() == _paid(stop), where + ": the marks are what it pays (%s, %s)" % [_marks(), stop["reward"]])
	_check(words.count("/") == maxi(0, _marks().count("crate") - 1), where + ": a slash between the two of a pair")
	var diamonds: Array = _on_card(Control).map(func(x): return x.get_meta("mark", &"")).filter(func(m): return m in [&"hunter", &"hunter_hollow"])
	var sure: StringName = &"hunter" if stop["hunter_certain"] else &"hunter_hollow"
	_check(diamonds == ([] if not stop["hunter"] else ([sure] if n["type"] in FIGHTS else [sure, sure])), where + ": every diamond is filled for certain and hollow for possible (%s)" % [diamonds])
	# the words
	var named := str(stop["reward"]).get_slice("Signal of ", 1).get_slice(" ", 0) if str(stop["reward"]).begins_with("Signal of ") else ""
	_check(named == "" or words.has(named), where + ": the core has its name: " + named)
	for salvage in stop.get("salvage_offer", []): _check(text.contains(salvage), where + ": the salvage is named: " + str(salvage))
	_check(text.contains("You pick one: ") == (stop.get("salvage_offer", []).size() == 2), where + ": a pair says you pick one")
	_check(words.has("You cannot retreat.") == (n["type"] == "boss" and not stop["done"]), where + ": no retreat, on a flagship stop only")
	_check(words.has("Cut off: no route leads here now") == (not stop["done"] and not chart._reachable.has(id)), where + ": a stop no route reaches says so")
	_check(text.contains(c.hunterFull(c.hunterRead())) == stop["hunter"], where + ": the Hunter has his name here and nowhere else")
	var lines := words.filter(func(w): return w.contains("Hunter"))
	var his: Array = []
	if stop["hunter"] and not stop["hunter_certain"]: his = ["Possible Hunter intercept (1 meeting per sector)"]
	elif stop["hunter"] and not n["type"] in FIGHTS: his = ["Hunter fight, then use the stop"]
	elif stop["hunter"]:
		his = [("Hunter flagship rematch" if n["type"] == "boss" else "Hunter meeting") + (" (guaranteed next)" if c.availableNodes().has(id) else " (confirmed)")]
	_check(lines == his, where + ": one Hunter line, and the right one (%s, %s)" % [lines, his])
	var ways: Array = chart._routes.map(func(r): return "%s way on" % r["name"]) if not stop["done"] and chart._reachable.has(id) else []
	_check(words.filter(func(w): return w.contains(" way on: ")).map(func(w): return w.get_slice(":", 0)) == ways, where + ": the ways on are words (%s)" % text)
	for gone in ["Reward", " against ", " board", "Fight:", "rival raiders", str(stop["place"]) if stop["place"] != "" else "Reward"]:
		_check(not text.contains(gone), where + ": this moved off the card: " + gone)


# ---------------------------------------------------------------- K: every stop in every Hunter state
func _walk(tag: String) -> void:
	await _refresh()
	var before := _facts()
	var opened := 0
	for id: String in chart._nodes:
		await _hover(id)
		var picked_plain: bool = id == str(ui.picked) and not chart._nodes[id]["hunter"]
		_check(chart.card.visible == (id != str(c.RUN["pos"]) and not picked_plain), "%s: %s opens its card, except where the fleet is and the plain picked jump" % [tag, id])
		if chart.card.visible:
			opened += 1
			_card(id, tag)
	await _hover("")
	_check(opened > 5 and not chart.card.visible and not chart.hunter_callout_rect.has_area(), tag + ": the card goes with the pointer (%d opened)" % opened)
	_check(_facts() == before, tag + ": hovering every stop changes no run, profile or dice")


func _states() -> void:
	var cols: Array = c.RUN["map"]["cols"]
	var start = c.RUN["pos"]
	_hunter(0.0, false, float(c.RUN["sector"]))
	await _walk("met")
	_hunter(0.0, false)
	await _walk("ahead")
	c.arcs_on = false
	await _walk("ahead, story cards off")
	c.arcs_on = true
	_hunter(1.0, true)
	await _walk("strike")
	# a jump away from a stop he holds, which is a yard, a dock or an event
	_hunter(0.0, false)
	var held: Dictionary = cols[-3][0]
	var kind: String = held["type"]
	for edge in c.RUN["map"]["edges"]:
		if edge[1] == held["id"]: c.RUN["pos"] = edge[0]
	for yard in ["shipyard", "drydock", "event"]:
		held["type"] = yard
		await _walk("his " + yard)
	held["type"] = kind
	# the revived Eclipse Hunter waits at the last flagship, from afar and from the next stop
	var keep := {}
	for key in ["sector", "hunterAssign", "hunters", "hunter"]: keep[key] = c.RUN.get(key)
	var back: Dictionary = c.newHunter("eclipse")
	back["revived"] = true
	c.RUN.merge({"sector": 3, "hunterAssign": ["eclipse", "eclipse", "eclipse"], "hunters": {"eclipse": back}, "hunter": back}, true)
	_hunter(0.0, false)
	await _walk("rematch far off")
	c.RUN["pos"] = cols[-2][0]["id"]
	await _walk("rematch next")
	for key in keep: c.RUN[key] = keep[key]
	c.RUN["pos"] = start
	# a hurt fleet and no repair on the way
	_hunter(0.0, false)
	var types := {}
	for n in _stops():
		types[n["id"]] = [n["type"], n.get("rw")]
		if n["type"] in ["shipyard", "drydock"]: n["type"] = "event"
		if n.get("rw") is Dictionary and n["rw"]["k"] == "repair": n["rw"] = {"k": "mod"}
	var hulls: Array = c.RUN["fleet"].map(func(s): return s["hp"])
	for s in c.RUN["fleet"]: s["hp"] = floorf(float(c.derive(s)["maxHp"]) * 0.3)
	await _walk("hurt")
	var warned := 0
	for id: String in chart._nodes:
		await _hover(id)
		if not chart.card.visible: continue
		var rows: int = _on_card(Control).filter(func(x): return x.get_meta("mark", &"") == &"warn").size()
		_check(rows == _words().count(Map3D.NO_REPAIR) and rows == _words().filter(func(w): return w.contains(" way on: ")).size(), "hurt: %s warns under each way on that has no repair (%d)" % [id, rows])
		warned += rows
	_check(warned > 0, "hurt: some stop warns")
	for i in hulls.size(): c.RUN["fleet"][i]["hp"] = hulls[i]
	for n in _stops():
		n["type"] = types[n["id"]][0]
		if types[n["id"]][1] != null: n["rw"] = types[n["id"]][1]
	await _refresh()
	finished += 1


# ---------------------------------------------------------------- D: done, an old save, biomass
func _ahead(kind: String) -> Dictionary:
	return _stops().filter(func(n): return n["type"] == kind and n["id"] != c.RUN["pos"] and not c.jt(n.get("done")) and not c.availableNodes().has(n["id"]))[-1]


func _odd_stops() -> void:
	_hunter(0.0, false)
	await _refresh()
	for kind in ["elite", "battle", "boss", "shipyard"]:
		var n: Dictionary = _ahead(kind)
		n["done"] = true
		await _refresh()
		await _hover(n["id"])
		_check(_words() == [View.stop_name(c, n), "Passed"] and _marks().is_empty() and _outlines().is_empty() and chart.card_box.find_child("Well", true, false) == null,
			"done: a passed %s shows its name and Passed, and pays nothing (%s, %s)" % [kind, _words(), _marks()])
		_card(n["id"], "done")
		n.erase("done")
	await _refresh()
	for kind in FIGHTS:
		var n: Dictionary = _ahead(kind)
		var rw: Dictionary = n["rw"]
		for old in [null, {}, {"k": "boon", "p": "nobody"}]:
			if old == null: n.erase("rw")
			else: n["rw"] = old
			await _hover(n["id"])
			chart._fill_card(n)
			chart.card.reset_size()
			_check(not _marks().has("command") and _outlines() == _group(n["id"]), "old save: a %s with reward %s shows its ships and no core (%s)" % [kind, old, _marks()])
			_check(_marks() == _paid(View.stop(c, n)), "old save: the marks are still View.stop's reward")
		n["rw"] = rw
	var stop: Dictionary = _ahead("battle")
	var pays: Dictionary = stop["rw"]
	for pair in [["mod", "refit"], ["cred", "coins"], ["repair", "repair"]]:
		stop["rw"] = {"k": pair[0]}
		chart._fill_card(stop)
		_check(_marks()[0] == pair[1] and _marks() == _paid(View.stop(c, stop)), "a stop that pays %s wears the %s mark" % pair)
	var fac: String = c.RUN["fac"]
	stop["rw"] = {"k": "cred"}
	c.RUN["fac"] = "chorus"
	chart._fill_card(stop)
	_check(_marks()[0] == "bio_cost" and View.stop(c, stop)["reward"] == "Biomass", "a Chorus fleet is paid in biomass, so the mark is biomass")
	c.RUN["fac"] = fac
	stop["rw"] = pays
	var built: Dictionary = chart._nodes
	chart._nodes = {}
	chart._fill_card(stop)
	chart._nodes = built
	_check(_outlines() == _group(stop["id"]) and _marks() == _paid(View.stop(c, stop)), "a card filled before the map has built its stops is the same card (%s)" % [_outlines()])
	await _refresh()
	finished += 1


# ---------------------------------------------------------------- O: one box at most
func _boxes() -> int:
	var row_card: Control = ui.find_child("RowHoverCard", true, false)
	return int(chart.card.visible) + int(row_card != null and row_card.is_visible_in_tree()) + int(chart.hunter_callout_rect.has_area() and chart.hunter_callout_rect != Rect2(chart.card.position, chart.card.size))


func _one_box() -> void:
	_hunter(1.0, true)
	await _refresh()
	var before := _facts()
	var tried := 0
	for row in ui._rows:
		var id := str(row["id"])
		var his: bool = chart._nodes[id]["hunter"]
		tried += int(his)
		row["btn"].grab_focus()   # the keyboard on a row lights its stop, and the row itself says it all
		await _frames()
		_check(chart._hot == id and _boxes() == 0, "row %s: the keyboard on it opens no box on the map (%d)" % [id, _boxes()])
		row["btn"].release_focus()
		ui._row_tips.manual = true   # its clock would look for a real pointer
		ui._row_tips.show_now(row["btn"])
		await _frames()
		_check(chart._hot == id and _boxes() == 1 and not chart.card.visible, "row %s: its own card is the only box (%d)" % [id, _boxes()])
		ui._row_tips.dismiss()
		await _frames()
		_check(_boxes() == 0, "row %s: leaving it leaves no box" % id)
		chart._hot_by_key = true
		chart._set_hot(id)
		await _frames()
		_check(chart.card.visible == his and _boxes() == int(his), "the arrow keys on next jump %s open a card only for the Hunter" % id)
		await _hover(id)
		_check(chart.card.visible == (his or id != str(ui.picked)) and _boxes() == int(chart.card.visible), "the pointer on next jump %s opens one box" % id)
	_check(tried > 0, "a next jump is his")
	var his_id: String = chart._nodes.keys().filter(func(id): return chart._nodes[id]["hunter"])[0]
	await _hover(his_id)
	_check(chart.card.visible and _boxes() == 1, "his stop is open")
	chart.set_process(false)   # no route to fly, so only the card's own step runs
	chart._flying = true
	chart._update_card()
	_check(_boxes() == 0, "a fleet in flight has no box over it")
	chart._flying = false
	chart.set_process(true)
	await _hover(his_id)
	_check(chart.card.visible and _boxes() == 1, "and it opens again afterwards")
	ui._open_overlay("key")
	await _frames()
	_check(not chart.card.visible and not chart.hunter_callout_rect.has_area(), "the Map key covers the map, and the card goes")
	ui._close_overlay()
	await _hover("")
	_check(_facts() == before, "none of this changes the run, the profile or the dice")
	finished += 1


# ---------------------------------------------------------------- E: a stop at the edge
func _edges() -> void:
	_hunter(0.0, false)
	await _refresh()
	chart.set_process(false)   # the camera stays where this puts it
	var home: Transform3D = chart.cam.global_transform
	var boss: String = c.RUN["map"]["cols"].back()[0]["id"]
	var his: String = chart._nodes.keys().filter(func(id): return chart._nodes[id]["hunter"] and not c.availableNodes().has(id))[0]
	for id: String in [boss, his]:
		chart._set_hot("")
		chart._set_hot(id)
		var pos: Vector3 = chart._nodes[id]["pos"]
		for at in [Vector2(1915, 540), Vector2(1915, 5), Vector2(1915, 1075), Vector2(1200, 1075), Vector2(1200, 5), Vector2(550, 540), Vector2(550, 5), Vector2(550, 1075)]:
			chart.cam.global_transform = home
			for i in 3: chart.cam.global_position += pos - chart.cam.project_position(at, -chart.cam.to_local(pos).z)
			_check(chart._screen(pos).distance_to(at) < 3.0, "edge: the stop stands at %s (%s)" % [at, chart._screen(pos)])
			chart._update_card()
			_check(chart.card.visible, "edge: the card is open at %s" % at)
			_card(id, "edge %s" % at)
	chart.cam.global_transform = home
	chart._set_hot("")
	chart.set_process(true)
	await _refresh()
	finished += 1


# ---------------------------------------------------------------- B: one build for each stop
func _builds() -> void:
	var built := [0]
	var count := func(_x): built[0] += 1
	var ids: Array = chart._nodes.keys().filter(func(id): return id != c.RUN["pos"] and not c.availableNodes().has(id) and not c.jt(c.findNode(id).get("done")))
	await _hover(ids[0])
	chart.card_box.child_entered_tree.connect(count)
	chart._set_hot(ids[1])
	chart._set_hot(ids[2])
	await _frames(1)
	await _frames(1)
	_check(built[0] == 1 and _words()[0] == View.stop_name(c, c.findNode(ids[2])), "two hovers in one frame build one card, the last one's (%d)" % built[0])
	await _frames(6)
	_check(built[0] == 1, "a resting pointer builds nothing more (%d)" % built[0])
	chart.card_box.child_entered_tree.disconnect(count)
	var old: Array = [chart.card_box.get_child(0)]
	old.append_array(old[0].find_children("*", "", true, false))
	var ids_old: Array = old.map(func(x): return x.get_instance_id())
	old.clear()
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	chart._fill_card(c.findNode(ids[0]))
	_check(ids_old.size() > 8 and not ids_old.any(is_instance_id_valid), "the old card's %d parts are gone at once" % ids_old.size())
	_check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) == orphans, "and none of them is left without a parent")
	await _hover("")
	finished += 1


# ---------------------------------------------------------------- W: every fleet and every core fits
func _fits() -> void:
	var before := _facts()
	var stops := {}
	for kind in FIGHTS: stops[kind] = _ahead(kind)
	var paid := {}
	for kind in stops: paid[kind] = stops[kind]["rw"].duplicate()
	_check(View.stop(c, stops["elite"])["hunter"], "the elite fight is his, so its header has the diamond too")
	var foes = c.RUN.get("foes")
	var sector: String = c.RUN["map"]["fac"]
	c.RUN["foes"] = null   # no guests: each stop is the sector's own faction
	var tried := 0
	for scale: float in [0.9, 1.0, 1.3]:
		UiScale.set_player(scale)
		ui._rescale()
		for kind in stops:
			var n: Dictionary = stops[kind]
			var fac: String = chart._nodes[n["id"]]["fac"]
			var rw: Dictionary = n["rw"]
			for theirs in c.FACTIONS:
				chart._nodes[n["id"]]["fac"] = theirs
				c.RUN["map"]["fac"] = theirs
				for core in c.PATRONS:
					n["rw"] = {"k": "boon", "p": core}
					chart._fill_card(n)
					tried += 1
					_check(chart.card_box.get_combined_minimum_size().x == ui.px(372) and _outlines() == _group(n["id"]) and _outlines().all(func(o): return o[0] != ""),
						"%d%%: a %s %s for %s fits the card (%s of %d, %s)" % [int(scale * 100), theirs, kind, core, chart.card_box.get_combined_minimum_size().x, ui.px(372), _outlines()])
			chart._nodes[n["id"]]["fac"] = fac
			c.RUN["map"]["fac"] = sector
			n["rw"] = rw
	# every window size is a scale of its own: the widest stops, with the Hunter's diamond in the header, between the named ones
	for step in 81:
		ui.k = 0.6 + step * 0.02
		for kind in stops:
			var n: Dictionary = stops[kind]
			n["rw"]["p"] = "hunger"
			chart._fill_card(n)
			_check(chart.card_box.get_combined_minimum_size().x == ui.px(372), "scale %.2f: a %s fits the card (%s of %d)" % [ui.k, kind, chart.card_box.get_combined_minimum_size().x, ui.px(372)])
	UiScale.set_player(1.0)
	ui._rescale()
	_check(tried >= 300, "every faction and core was tried (%d)" % tried)
	for kind in stops: stops[kind]["rw"] = paid[kind]
	if foes != null: c.RUN["foes"] = foes
	else: c.RUN.erase("foes")
	_check(_facts() == before, "trying them put everything back")
	finished += 1
