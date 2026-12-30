extends SceneTree
# Issue 4781 (Pack 2 M2): the one hover card on the sector map, headless on the real campaign UI and 3D map at 1920x1080.
# K  for every stop on the map in each Hunter state (met, possible, certain, a yard or an event he holds, his rematch, the story cards off,
#    a hurt fleet): one box at most, inside the window and clear of the left column. The outlines are the group the map drew, the squares are
#    the map's danger, the marks are what the real victory pays (rewardFlow, played on a copy of the run), and the words that must stay are
#    words on the card. A fight further off than one jump also says who holds it, where it is and a rare or better signal;
# D  a stop that is done, a stop from an old save with no reward, a Chorus fleet's biomass and a card filled before the map has its stops;
# O  a pointer on a route row, the picked jump, the arrow keys (beside a row's open card too) and a fleet in flight: never a second box, and a
#    next jump's row and Route details hold the words its card leaves out;
# E  a stop at each edge and corner of the map still has its whole card on screen;
# B  two hovers in one frame build one card, a resting pointer builds no more, and the old card is freed at once;
# P  in a wide, a small and a square window with larger text, no card hides under the legend or the buttons, which are drawn over it;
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
const PARTS := 8

var fails := 0
var passed := 0
var finished := 0
var facts_seen := {}   # the words of distant fights that some card said
var flagships := {}   # "<state>": the marks its flagship card showed
var seen := {}   # what the walk met: "<state>: <kind>, <hunter>"
var c
var ui
var chart
var probe   # a second campaign, for playing a victory without touching this one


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
	probe = Campaign.new()
	probe.load_tables()
	probe.persist_on = false
	for seed_value in range(1, 400):   # a map with every kind of stop, a rival raider and at least two next jumps
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		var kinds := {}
		for n in _stops(): kinds[n["type"]] = true
		var has_rival := _stops().any(func(n): return n["type"] == "battle" and int(n["col"]) >= 1 and c.nodeFaction(n) != c.RUN["map"]["fac"])
		if c.availableNodes().size() >= 2 and kinds.has_all(KINDS) and has_rival: break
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
	await _hunter_fork_cases()
	await _odd_stops()
	await _one_box()
	await _edges()
	await _builds()
	await _places()
	await _fits()
	for want in ["battle, ", "elite, ", "boss, ", "event, ", "shipyard, ", "drydock, ", "battle, possible", "battle, certain", "event, certain", "shipyard, certain",
			"drydock, certain", "boss, certain"]:
		_check(seen.keys().any(func(k): return k.ends_with(": " + want)), "the walk met a stop of this kind and Hunter state: " + want)
	for want in ["Rare or better signal", "rival raiders"]: _check(facts_seen.has(want), "some distant fight said: " + want)
	_check(c.MAP_NAME.values().any(func(place): return facts_seen.has(place)) and c.FACTIONS.values().any(func(f): return facts_seen.has(f["n"].trim_prefix("The "))),
		"some distant fight named its place and who holds it")
	_check(seen.has("next fight") and seen.has("distant fight"), "both distances were read")
	for tag in ["rematch far off", "rematch next", "the last flagship without him", "the second flagship", "his second flagship"]:   # a card that never opened is a gap, not a pass
		_check(flagships.get(tag) == (["command"] if tag.contains("second") else []), "a flagship pays a signal in Sector 2 and none in Sector 3: %s (%s)" % [tag, flagships.get(tag)])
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


func _same_ships(a: Array, b: Array) -> bool:
	if a.size() != b.size(): return false
	for i in a.size():
		if str(a[i][0]) != str(b[i][0]) or absf(float(a[i][1]) - float(b[i][1])) > 0.01: return false
	return true


# Independently determine whether a confirmed living Hunter owns stop n, without reading chart._nodes.
func _expected_hunter_fac(n: Dictionary) -> String:
	if c.jt(n.get("done")) or c.jt(n.get("hunterCleared")) or str(n["type"]) == "boss": return ""
	var h = c.hunterRead()
	if not (h is Dictionary) or c.jt(h.get("dead")) or float(c.z0(h.get("met"))) >= float(c.RUN["sector"]) or c.hunterBossOnly(h): return ""
	if View.hunter_node_certainty(c, n, h) != "certain": return ""
	var hf := str(h.get("fac", ""))
	return hf if c.FACTIONS.has(hf) else ""


func _expected_ships(n: Dictionary) -> Array:
	if c.jt(n.get("done")): return []
	var kind := str(n["type"])
	var hfac := _expected_hunter_fac(n)
	if kind in FIGHTS:
		var fac := hfac if hfac != "" else str(c.or_(c.nodeFaction(n), c.RUN["map"]["fac"]))
		var lv := int(chart._danger[n["id"]].get("level", 1)) if chart._danger.has(n["id"]) else int(chart.intel.danger(n).get("level", 1))
		return System.fight_group(n, int(c.RUN["sector"]), lv).map(func(m):
			return [chart._code_for(fac, chart._member_class(fac, m)), float(m["length"])])
	if hfac != "":
		var code: String = chart._code_for(hfac, "Cruiser")
		return [] if code == "" else [[code, Map3D.GUARD_LEN]]
	return []


# The ships the map really put at this stop, read directly from its built 3D ShipView nodes.
func _group(id: String) -> Array:
	if not chart._nodes.has(id): return []
	var obj: Node = chart._nodes[id]["obj"]
	var kind := str(c.findNode(id)["type"])
	if kind in FIGHTS:
		var fleet: Node = obj.get_node_or_null("EnemyFleet")
		if fleet == null: return []
		var out := []
		for ship in fleet.get_children():
			if ship.get_child_count() == 0: continue
			var sv = ship.get_child(0)
			out.append([str(sv.code), float(sv.L) * float(ship.scale.x)])
		return out
	var guard: Node = obj.get_node_or_null("HunterGuard")
	if guard == null or guard.get_child_count() == 0: return []
	var gsv = guard.get_child(0)
	return [[str(gsv.code), float(gsv.L) * float(guard.scale.x)]]


# View.stop's words for what the stop pays, as the marks they stand for.
func _paid(stop: Dictionary) -> Array:
	var words := str(stop["reward"]).to_lower()
	var out := []
	for pair in [["signal", "command"], ["keystone", "command"], ["refit", "refit"], ["credits", "coins"], ["biomass", "bio_cost"], ["repairs", "repair"]]:
		if words.contains(pair[0]): out.append(pair[1])
	for i in maxi(stop.get("salvage_offer", []).size(), 1 if words.contains("salvage") else 0): out.append("crate")
	return out


# What winning at this stop really pays: the marks, the core of its signal and whether that is rare or better.
func _earned(id: String) -> Dictionary:
	var out := {"marks": [], "core": "", "grade": false}
	probe.RUN = c.RUN.duplicate(true)
	probe.META = c.META.duplicate(true)
	var n = probe.findNode(id)
	var his: bool = View.stop(c, c.findNode(id)).get("hunter", false)   # the map's own word: a strike is spent on the first fight he takes
	if c.jt(n.get("done")) or not (n["type"] in FIGHTS or his): return out
	var cfg := {"kind": probe.battle_node_kind(n, his), "fac": probe.nodeFaction(n), "col": n["col"], "node": id}
	if his: cfg["hunter"] = probe.hunterBattleCfg()
	if cfg["kind"] == "elite": n["relicOffer"] = probe.eliteRelicOffer(n)   # as _enter_battle_node locks it
	probe.rewardFlow({"cfg": cfg, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	var won: Dictionary = probe.RUN["reward"]
	if won.get("stage") == "finale": return out   # the run is won: no signal follows
	var rw: Dictionary = won["rw"]
	out["marks"].append({"boon": "command", "keystone": "command", "mod": "refit", "repair": "repair", "cred": "bio_cost" if c.RUN["fac"] == "chorus" else "coins"}[rw["k"]])
	out["keystone"] = rw["k"] == "keystone"
	if rw["k"] == "boon" and n["type"] in FIGHTS: out["core"] = c.PATRONS[rw["p"]]["short"]
	out["grade"] = c.jt(rw.get("min"))
	if cfg["kind"] == "elite":
		for relic in won["relics"]: out["marks"].append("crate")
	return out


# Everything one open card must hold, whatever the stop.
func _card(id: String, tag: String) -> void:
	var n = c.findNode(id)
	var stop := View.stop(c, n)
	var next: bool = c.availableNodes().has(id)
	var earned := _earned(id)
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
	_check(([chart.card, chart.card_box] + _on_card(Control)).all(func(x): return x.mouse_filter == Control.MOUSE_FILTER_IGNORE), where + ": the card takes no pointer, so it may lie over its stop")
	for l: Label in _on_card(Label):
		_check(l.get_theme_font_size("font_size") >= ui.px(17) and (l.max_lines_visible < 0 or l.get_line_count() <= l.max_lines_visible), where + ": every word is whole and 17 px or more: " + l.text)
	# the picture
	var danger: Dictionary = {} if stop["done"] else chart.intel.danger(n)
	var squares: Array = _on_card(Control).filter(func(x): return x.has_meta("lit"))
	_check(squares.size() == int(not danger.is_empty()), where + ": danger squares only at a fight ahead")
	if not danger.is_empty():
		_check(squares.size() == 1 and squares[0].get_meta("lit", -1.0) == float(danger["level"]) and danger["level"] in [1, 2, 3, 4] and words.has("%s (estimate)" % danger["band"]),
			where + ": %d of 4 squares and the band's word (%s)" % [danger["level"], text])
	var want_ships := [] if stop["done"] else _expected_ships(n)
	var chart_ships := [] if stop["done"] else _group(id)
	var card_ships := _outlines()
	_check(_same_ships(card_ships, chart_ships), where + ": the outlines are the ships on the map (%s, %s)" % [card_ships, chart_ships])
	_check(_same_ships(chart_ships, want_ships) and _same_ships(card_ships, want_ships), where + ": chart and card match expected faction and lengths (%s, %s, %s)" % [chart_ships, card_ships, want_ships])
	var hfac := _expected_hunter_fac(n)
	var guarded_service: bool = not (n["type"] in FIGHTS) and hfac != "" and not want_ships.is_empty()
	if not (n["type"] in FIGHTS) and chart._nodes.has(id):
		var obj: Node = chart._nodes[id]["obj"]
		_check(obj.get_node_or_null("EnemyFleet") == null, where + ": a service never gets an EnemyFleet node")
		var guard: Node = obj.get_node_or_null("HunterGuard")
		_check((guard != null) == guarded_service, where + ": HunterGuard present only on confirmed guarded service")
		if guarded_service:
			var gauges: Array = _on_card(HullGauge)
			_check(gauges.size() == 1 and is_equal_approx(float(gauges[0].custom_minimum_size.x), float(ui.px(49))) and is_equal_approx(float(gauges[0].get_meta("length", 0.0)), Map3D.GUARD_LEN),
				where + ": guarded service shows one 49 px (3.5-unit) Hunter proxy silhouette")
			_check(guard.find_children("*", "Light3D", true, false).is_empty(), where + ": HunterGuard adds no extra light")
			var vis_nodes: Array = guard.find_children("*", "VisualInstance3D", true, false).filter(func(v): return not (v is Light3D))
			_check(chart._nodes[id].has("parts") and vis_nodes.all(func(v): return chart._nodes[id]["parts"]["vis"].has(v)),
				where + ": HunterGuard is cached in _parts for tier layer and dimming")
			_check(_guard_clears(obj as Node3D, guard as Node3D), where + ": HunterGuard clears service and docked hull meshes")
	if n["type"] == "boss": flagships[tag] = _marks()
	_check(_marks() == earned["marks"], where + ": the marks are what the victory pays (%s, %s)" % [_marks(), earned["marks"]])
	_check(words.has("Keystone") == earned.get("keystone", false), where + ": only a Keystone pick bears its name")
	if earned.get("keystone", false):
		_check(stop["reward"] == "Flagship Keystone" and not stop.has("core_hint"), where + ": the route promises no unrelated Core")
	_check(words.count("/") == maxi(0, _marks().count("crate") - 1), where + ": a slash between the two of a pair")
	var diamonds: Array = _on_card(Control).map(func(x): return x.get_meta("mark", &"")).filter(func(m): return m in [&"hunter", &"hunter_hollow"])
	var sure: StringName = &"hunter" if stop["hunter_certain"] else &"hunter_hollow"
	var want_diamonds: Array = [] if not stop["hunter"] else ([sure] if (n["type"] in FIGHTS or guarded_service) else [sure, sure])
	_check(diamonds == want_diamonds, where + ": every diamond is filled for certain and hollow for possible (%s, want %s)" % [diamonds, want_diamonds])
	# the words
	var cores: Array = c.PATRONS.values().map(func(p): return p["short"])
	_check(words.filter(func(w): return cores.has(w)) == ([] if earned["core"] == "" else [earned["core"]]), where + ": the core that pays has its name, and no other (%s, %s)" % [earned["core"], text])
	_facts_ahead(stop, next, earned["grade"], where, text)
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
	for gone in ["Reward", "Fight:"]:
		_check(not text.contains(gone), where + ": this moved off the card: " + gone)


# Who holds a fight, where it is and how good its signal is. Route details has them for a next jump, and for no other stop, so the card says
# them at every fight further off and never twice.
func _facts_ahead(stop: Dictionary, next: bool, grade: bool, where: String, text: String) -> void:
	var fight: bool = stop["fight"] and not stop["done"]
	var foe: String = str(stop["fac_name"]).trim_prefix("The ")
	var kept := {foe: fight and not next and not stop["hunter"], str(stop["arch"]).to_lower(): fight and not next and not stop["hunter"],
		"rival raiders": stop["rival"] and fight and not next and not stop["hunter"],
		stop["place"]: fight and not next, "Rare or better signal": fight and not next and grade}
	for fact: String in kept:
		if fact == "": continue
		_check(text.to_lower().contains(fact.to_lower()) == kept[fact], where + ": %s \"%s\" (%s)" % ["the card says" if kept[fact] else "the card leaves out", fact, text])
		if kept[fact]: facts_seen[fact] = true
	if fight: seen["%s fight" % ("next" if next else "distant")] = true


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
	var held_pay = held["rw"]
	held.erase("rw")   # only a fight has a reward of its own
	for yard in ["shipyard", "drydock", "event"]:
		held["type"] = yard
		await _walk("his " + yard)
	held["type"] = kind
	held["rw"] = held_pay
	# the revived Eclipse Hunter waits at the last flagship, from afar and from the next stop
	var keep := {}
	for key in ["sector", "hunterAssign", "hunters", "hunter"]: keep[key] = c.RUN.get(key)
	var keep_map_fac: String = str(c.RUN["map"]["fac"])
	var boss_fac: String = "meridian" if keep_map_fac == "eclipse" else keep_map_fac
	c.RUN["map"]["fac"] = boss_fac
	var back: Dictionary = c.newHunter("eclipse")
	back["revived"] = true
	c.RUN.merge({"sector": 3, "hunterAssign": ["eclipse", "eclipse", "eclipse"], "hunters": {"eclipse": back}, "hunter": back}, true)
	_hunter(0.0, false)
	await _walk("rematch far off")
	var boss_id := str(cols[-1][0]["id"])
	_check(_group(boss_id)[0][0] == chart._code_for(boss_fac, chart._member_class(boss_fac, {"cls": "capital"})) and _group(boss_id)[0][0] != chart._code_for("eclipse", chart._member_class("eclipse", {"cls": "capital"})),
		"rematch far off: Sector 3 boss keeps sector holder capital, never Eclipse Tomb-ark (%s)" % str(_group(boss_id)))
	c.RUN["pos"] = cols[-2][0]["id"]
	await _walk("rematch next")
	_hunter(0.0, false, 3.0)
	c.RUN["pos"] = start   # one jump away the flagship is the only pick, and a plain pick opens no card
	await _walk("the last flagship without him")
	c.RUN["sector"] = 2
	await _walk("the second flagship")
	c.RUN["keystone"] = "L_iron"
	c.RUN.boons.append({"id": "L_iron", "r": 3})
	_hunter(0.0, false)
	await _walk("his second flagship")
	c.RUN.boons.pop_back()
	c.RUN.erase("keystone")
	c.RUN["map"]["fac"] = keep_map_fac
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


# ---------------------------------------------------------------- H: P6-01 confirmed Hunter fork transitions
func _hunter_fork_cases() -> void:
	var before := _facts()
	var saved_pos = c.RUN.get("pos")
	var saved_picked := str(ui.picked)
	var saved_assign = c.RUN["hunterAssign"].duplicate(true)
	var saved_hunters = c.RUN["hunters"].duplicate(true)
	var saved_hunter = c.RUN.get("hunter")
	var saved_clock = c.RUN.get("hunterClock")
	var saved_strike = c.RUN.get("hunterStrike")
	var base_hunter: Dictionary = (saved_hunter as Dictionary).duplicate(true) if saved_hunter is Dictionary else c.hunterRead().duplicate(true)
	var map_fac := str(c.RUN["map"]["fac"])
	var alt_fac := "hullbreakers" if map_fac != "hullbreakers" else "eclipse"

	# 1) Genuine rival raider vs early Hunter strike on that rival stop (hides linked patrol, keeps ambient patrols and nodeFaction).
	var rival_stop: Dictionary = {}
	for n in _stops():
		if n["type"] == "battle" and int(n["col"]) >= 1 and c.nodeFaction(n) != map_fac:
			rival_stop = n; break
	_check(not rival_stop.is_empty(), "seeded map has a genuine rival raider stop")
	if not rival_stop.is_empty():
		var rid := str(rival_stop["id"])
		var rival_fac := str(c.nodeFaction(rival_stop))
		var r_parent := ""
		for e in c.RUN["map"]["edges"]:
			if str(e[1]) == rid: r_parent = str(e[0]); break
		var hunter_fac := alt_fac if alt_fac != rival_fac else ("glasswrights" if rival_fac != "glasswrights" else "chorus")
		var rh: Dictionary = base_hunter.duplicate(true)
		rh["fac"] = hunter_fac; rh["dead"] = false; rh["revived"] = false
		c.RUN["hunterAssign"] = [hunter_fac, hunter_fac, hunter_fac]
		c.RUN["hunters"] = {hunter_fac: rh}
		c.RUN["hunter"] = rh
		c.RUN["pos"] = r_parent
		_hunter(0.0, false, float(c.RUN["sector"]))
		await _refresh()
		var linked: Array = chart._patrols.filter(func(pt): return pt.size() > 5 and str(pt[5]) == rid)
		var ambient: Array = chart._patrols.filter(func(pt): return pt.size() <= 5 or str(pt[5]) == "")
		_check(not linked.is_empty() and linked.all(func(pt): return pt[0].visible) and ambient.size() >= 1 and ambient.all(func(pt): return pt[0].visible),
			"genuine raider %s shows its linked rival patrol and ambient patrols" % rid)
		var r_lead_fac: String = str(chart._nodes[rid]["obj"].get_node("EnemyFleet").get_child(0).get_child(0).u["fac"])
		_check(r_lead_fac == rival_fac and _same_ships(_group(rid), _expected_ships(rival_stop)),
			"genuine raider %s uses rival faction ships (%s vs %s)" % [rid, r_lead_fac, rival_fac])
		_hunter(1.0, true, 0.0)
		await _refresh()
		var h_lead_fac: String = str(chart._nodes[rid]["obj"].get_node("EnemyFleet").get_child(0).get_child(0).u["fac"])
		_check(h_lead_fac == hunter_fac and str(c.nodeFaction(rival_stop)) == rival_fac,
			"early strike swaps chart fleet to Hunter faction %s without mutating C.nodeFaction %s" % [h_lead_fac, rival_fac])
		_check(linked.all(func(pt): return not pt[0].visible) and ambient.all(func(pt): return pt[0].visible),
			"confirmed early strike on %s hides its rival patrol while keeping ambient patrols" % rid)
		await _hover(rid)
		_card(rid, "early strike on rival")
		_hunter(0.0, false, float(c.RUN["sector"]))
		await _refresh()
		_check(linked.all(func(pt): return pt[0].visible), "after Hunter clears, genuine rival patrol on %s returns" % rid)

	# 2) Possible-to-certain transition with MATCHING factions (Hunter faction == sector holder) on a service stop.
	var same_h: Dictionary = base_hunter.duplicate(true)
	same_h["fac"] = map_fac; same_h["dead"] = false; same_h["revived"] = false
	c.RUN["hunterAssign"] = [map_fac, map_fac, map_fac]
	c.RUN["hunters"] = {map_fac: same_h}
	c.RUN["hunter"] = same_h
	var cols: Array = c.RUN["map"]["cols"]
	var c4_stop: Dictionary = cols[-3][0]
	for cand in cols[-3]:
		if c.nodeFaction(cand) == map_fac:
			c4_stop = cand; break
	var c4_id := str(c4_stop["id"])
	var c4_kind := str(c4_stop["type"])
	var c4_rw = c4_stop.get("rw")
	var c4_parent := ""
	for e in c.RUN["map"]["edges"]:
		if str(e[1]) == c4_id: c4_parent = str(e[0]); break
	c4_stop["type"] = "shipyard"
	c4_stop.erase("rw")
	c.RUN["pos"] = saved_pos
	_hunter(0.0, false)
	await _refresh()
	_check(View.hunter_node_certainty(c, c4_stop) == "possible" and chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") == null,
		"matching-fac possible service %s has no HunterGuard" % c4_id)
	await _hover(c4_id)
	_card(c4_id, "matching possible yard")
	c.RUN["pos"] = c4_parent
	await _refresh()
	_check(View.hunter_node_certainty(c, c4_stop) == "certain" and chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") != null,
		"matching-fac possible->certain service %s rebuilds and attaches HunterGuard" % c4_id)
	await _hover(c4_id)
	_card(c4_id, "matching certain yard")

	# 3) Cleared service removes HunterGuard while keeping the service intact.
	c4_stop["hunterCleared"] = true
	await _refresh()
	chart._fill_card(c4_stop)
	_check(chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") == null and chart._nodes[c4_id]["obj"].get_node_or_null("EnemyFleet") == null,
		"cleared service %s drops HunterGuard and stays readable" % c4_id)
	_check(_outlines().is_empty(), "cleared service card shows zero silhouettes")
	c4_stop.erase("hunterCleared")

	# 4) Ordinary retreat + suspended return keeps confirmed HunterGuard and card estimate; delayed remake after clear drops it.
	var alt_h: Dictionary = base_hunter.duplicate(true)
	alt_h["fac"] = alt_fac; alt_h["dead"] = false; alt_h["revived"] = false
	c.RUN["hunterAssign"] = [alt_fac, alt_fac, alt_fac]
	c.RUN["hunters"] = {alt_fac: alt_h}
	c.RUN["hunter"] = alt_h
	_hunter(0.0, false)
	alt_h["gloat"] = "retreat"
	await _refresh()
	_check(chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") != null, "retreat keeps HunterGuard on %s" % c4_id)
	chart.release_for_battle()
	chart.restore_after_battle()
	chart.sync()
	var deadline := Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < deadline: await process_frame
	if chart._arrival_tween != null: chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO; chart._cam_zoom = 1.0; chart._live_frame(0.2)
	await _frames(4)
	_check(chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") != null, "suspended return after retreat restores HunterGuard on %s" % c4_id)
	await _hover(c4_id)
	_card(c4_id, "retreat suspend yard")
	# Blocked clearance omits the 3D guard while keeping intact service, filled diamond, and card estimate.
	var saved_sun: Vector3 = chart.sys.sun_pos
	chart.sys.sun_pos = chart._pos(c4_stop)
	chart._remake_stop(c4_id)
	await _frames(2)
	var blocked_obj: Node3D = chart._nodes[c4_id]["obj"]
	var blocked_ships: Array = chart._card_ships(c4_stop)
	_check(blocked_obj.get_node_or_null("HunterGuard") == null and blocked_obj.find_child("MapShipyard", false, false) != null
			and bool(chart._nodes[c4_id].get("hunter_certain", false)) and blocked_ships.size() == 1
			and is_equal_approx(float(blocked_ships[0]["length"]), Map3D.GUARD_LEN),
		"blocked clearance omits 3D HunterGuard while keeping intact service, filled diamond, and card estimate")
	chart.sys.sun_pos = saved_sun
	chart._remake_stop(c4_id)
	await _frames(2)
	var restored_guard: Node3D = chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") as Node3D
	_check(restored_guard != null and _guard_clears(chart._nodes[c4_id]["obj"] as Node3D, restored_guard),
		"restored clearance re-attaches clear HunterGuard on %s" % c4_id)
	alt_h["met"] = float(c.RUN["sector"])
	chart._remake_stop(c4_id)
	await _frames(2)
	_check(chart._nodes[c4_id]["obj"].get_node_or_null("HunterGuard") == null, "late remake after Hunter is gone drops HunterGuard")
	c4_stop["type"] = c4_kind
	if c4_rw != null: c4_stop["rw"] = c4_rw

	# 5) 3D clearance across Eclipse S1 4-1 repro and all 6 yards + drydock + event across Sectors 1-3 and column-4 rows (2, 3, 4).
	_check_guard_clearance_matrix()

	# Restore run state cleanly.
	await _hover("")
	c.RUN["pos"] = saved_pos
	c.RUN["hunterAssign"] = saved_assign
	c.RUN["hunters"] = saved_hunters
	c.RUN["hunter"] = saved_hunter
	c.RUN["hunterClock"] = saved_clock
	c.RUN["hunterStrike"] = saved_strike
	ui.picked = saved_picked
	await _refresh()
	_check(_facts() == before, "hunter fork checks restore run, profile and dice")
	finished += 1


func _guard_bounds(obj: Node3D, guard: Node3D) -> Array:
	var pieces: Array = []
	for ch in obj.get_children():
		if ch == guard or not (ch is Node3D): continue
		pieces.append_array(Map3D._solid_pieces(ch as Node3D, (ch as Node3D).transform))
	var gbb := AABB()
	for pc in Map3D._solid_pieces(guard, Transform3D(Basis.from_scale(guard.scale), Vector3.ZERO)):
		var bb: AABB = (pc[0] as Transform3D) * (pc[1] as AABB)
		gbb = bb if gbb.size == Vector3.ZERO else gbb.merge(bb)
	return [pieces, gbb]


func _guard_clears(obj: Node3D, guard: Node3D) -> bool:
	if obj == null or guard == null: return false
	var pair := _guard_bounds(obj, guard)
	var pieces: Array = pair[0]
	var gbb: AABB = pair[1]
	if pieces.is_empty() or gbb.size == Vector3.ZERO: return false
	return Map3D._guard_clear(pieces, gbb, guard.position, guard.rotation.y, 0.0)


func _drop_probe_stop(pid: String) -> void:
	if not chart._nodes.has(pid): return
	var old: Node3D = chart._nodes[pid]["obj"]
	var stays := func(part): return is_instance_valid(part[0]) and not old.is_ancestor_of(part[0])
	chart._drones = chart._drones.filter(stays)
	if chart.props != null: chart.props.blinkers = chart.props.blinkers.filter(stays)
	if old.get_parent() == chart.root3: chart.root3.remove_child(old)
	old.free()
	chart._nodes.erase(pid)


func _check_guard_clearance_matrix() -> void:
	var saved_fac: String = str(c.RUN["fac"])
	var saved_sector: int = int(c.RUN["sector"])
	var pid := "__p6_01_clear"
	# Exact R1 repro: Eclipse player, Sector 1, Sunward Hunter, Shipyard at 4-1 in a 4-stop column 4.
	c.RUN["fac"] = "eclipse"; c.RUN["sector"] = 1; chart.sys.set_sector(1)
	var e_node := {"id": pid, "col": 4, "row": 1, "n": 4, "y": 1.5 / 4.0, "type": "shipyard", "done": false}
	var e_desc := {"type": "shipyard", "role": "hunter_guard", "certainty": "certain", "fac": "sunward", "base_fac": "eclipse", "danger": 0, "done": false}
	chart._add_node(e_node, e_desc)
	var e_obj: Node3D = chart._nodes[pid]["obj"]
	var e_guard: Node3D = e_obj.get_node_or_null("HunterGuard") as Node3D
	_check(e_obj.find_child("MapShipyard", false, false) != null and e_guard != null and _guard_clears(e_obj, e_guard),
		"Eclipse S1 4-1 Shipyard places HunterGuard clear of monolith pillars and docked hull")
	if e_guard != null:
		var e_pair := _guard_bounds(e_obj, e_guard)
		var ap: Dictionary = chart._approach_heading(e_node)
		var fwd: Vector3 = ap["toward"]
		var side := Vector3.UP.cross(fwd).normalized()
		var old_cand := fwd * 1.4 + side * 3.5 + Vector3(0.0, 1.8, 0.0)
		_check(not Map3D._guard_clear(e_pair[0] as Array, e_pair[1] as AABB, old_cand, float(ap["heading"]), 0.0),
			"Eclipse S1 4-1 clearance test rejects old 3.5-unit offset collision")
	_drop_probe_stop(pid)

	# Full column-4 sweep: all 3 sectors, 2/3/4-stop column-4 rows, all 6 player yards + drydock + event.
	var facs: Array[String] = ["sunward", "meridian", "hullbreakers", "chorus", "eclipse", "glasswrights"]
	var checked := 0
	var bad: Array[String] = []
	for sec: int in [1, 2, 3]:
		c.RUN["sector"] = sec
		chart.sys.set_sector(sec)
		var sun_r: float = float(chart.sys.sun_core_radius(Map3D.SUN_R)) * float(chart.sys.approach["disc_outer"]) + float(Map3D.GUARD_LEN) * 0.5 + 1.0
		for rows: int in [2, 3, 4]:
			for ri: int in range(rows):
				var y_val := (float(ri) + 0.5) / float(rows)
				for slot: int in range(8):
					var kind := "shipyard" if slot < 6 else ("drydock" if slot == 6 else "event")
					var pfac := facs[slot] if slot < 6 else facs[(sec + rows + ri) % facs.size()]
					var hfac := "sunward" if pfac == "eclipse" else facs[(slot + sec + ri) % facs.size()]
					c.RUN["fac"] = pfac
					var pn := {"id": pid, "col": 4, "row": ri, "n": rows, "y": y_val, "type": kind, "done": false}
					var pdesc := {"type": kind, "role": "hunter_guard", "certainty": "certain", "fac": hfac, "base_fac": pfac, "danger": 0, "done": false}
					chart._add_node(pn, pdesc)
					var pobj: Node3D = chart._nodes[pid]["obj"]
					var pg: Node3D = pobj.get_node_or_null("HunterGuard") as Node3D
					var ppos: Vector3 = chart._pos(pn)
					var sun_pos: Vector3 = chart.sys.sun_pos
					var has_yard: bool = kind != "shipyard" or pobj.find_child("MapShipyard", false, false) != null
					var clear_ok: bool = pg != null and has_yard and _guard_clears(pobj, pg) \
						and (ppos + pg.position).distance_to(sun_pos) >= sun_r
					if not clear_ok:
						bad.append("S%d %d-%d %s/%s/%s" % [sec, rows, ri, kind, pfac, hfac])
					_drop_probe_stop(pid)
					checked += 1
	_check(checked == 216 and bad.is_empty(),
		"HunterGuard clears all 216 column-4 stops (6 yards + drydock + event x 3 sectors x 2/3/4 rows); bad=%s" % str(bad.slice(0, 6)))
	c.RUN["fac"] = saved_fac
	c.RUN["sector"] = saved_sector
	chart.sys.set_sector(saved_sector)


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
			var guaranteed: bool = kind == "boss"
			_check(_marks().has("command") == guaranteed and _words().has("Keystone") == guaranteed and _same_ships(_outlines(), _group(n["id"])),
				"old save: only the flagship guarantees a Keystone with reward %s (%s)" % [old, _marks()])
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
	_check(_same_ships(_outlines(), _group(stop["id"])) and _marks() == _paid(View.stop(c, stop)), "a card filled before the map has built its stops is the same card (%s)" % [_outlines()])
	await _refresh()
	finished += 1


# ---------------------------------------------------------------- O: one box at most
func _boxes() -> int:
	var row_card: Control = ui.find_child("RowHoverCard", true, false)
	return int(chart.card.visible) + int(row_card != null and row_card.is_visible_in_tree()) + int(chart.hunter_callout_rect.has_area() and chart.hunter_callout_rect != Rect2(chart.card.position, chart.card.size))


# What a next jump's card leaves out is on its row's hover (who) and in Route details (where, and how good the signal is).
func _next_jump_words(id: String) -> void:
	var stop: Dictionary = ui._routes.filter(func(r): return r["id"] == id)[0]
	if not stop["fight"]: return
	var tip: String = ui.find_child("RowHoverCard", true, false)._label.text.replace("\n", " ")
	var pick = ui.picked
	ui.picked = id
	var details: Control = ui._route_details()
	ui.picked = pick
	var said := " ".join(PackedStringArray(details.find_children("*", "Label", true, false).map(func(l): return l.text)))
	details.free()
	_check(stop["hunter"] or tip.contains(stop["fac_name"].trim_prefix("The ")), "next jump %s: the row's hover names who holds it (%s)" % [id, tip])
	for fact: String in [stop["place"], "rare or better" if stop["reward_min"] else ""]:
		_check(fact == "" or said.to_lower().contains(fact.to_lower()), "next jump %s: Route details says %s (%s)" % [id, fact, said])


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
		_next_jump_words(id)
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
	# the arrow keys while the pointer rests on a row and its card is open
	var pick = ui.picked
	var opened := 0
	for i in ui._rows.size():
		for key: Key in [KEY_RIGHT, KEY_LEFT]:
			ui._row_tips.show_now(ui._rows[i]["btn"])
			await _frames()
			_check(_boxes() == 1 and not chart.card.visible, "row %d: its card is open" % i)
			for step in 3:
				var press := InputEventKey.new()
				press.keycode = key
				press.pressed = true
				chart._gui_input(press)
				await _frames()
				var id: String = chart._hot
				opened += int(chart.card.visible)
				_check(_boxes() <= 1 and (chart.card.visible or c.availableNodes().has(id) or id == c.RUN["pos"]), "arrow key from row %d to %s: the stop's card is the one box (%d)" % [i, id, _boxes()])
	_check(opened > 3, "the arrow keys opened the cards further on (%d)" % opened)
	ui._row_tips.dismiss()
	ui.pick_route(pick)
	await _hover("")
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


# ---------------------------------------------------------------- P: clear of the page's own controls
func _places() -> void:
	_hunter(0.0, false)
	for at: Array in [[Vector2i(1920, 1080), 1.3], [Vector2i(1280, 720), 1.4], [Vector2i(1280, 1024), 1.3]]:
		root.size = at[0]
		UiScale.set_player(at[1])
		ui._rescale()
		await _refresh()
		chart._live_frame(5.0)   # the camera settles
		await _frames(4)
		var opened := 0
		for id: String in chart._nodes:
			await _hover(id)
			if not chart.card.visible: continue
			opened += 1
			var box := Rect2(chart.card.position, chart.card.size)
			var over: Array = chart.chrome.filter(func(bar): return is_instance_valid(bar) and bar.is_visible_in_tree() and box.intersects(bar.get_global_rect()))
			_check(over.is_empty() and Rect2(Vector2.ZERO, at[0]).encloses(box) and box.position.x >= ui.px(UI.COL_W), "%s at %d%%: the card of %s is clear of the page's controls (%s, %s)" % [at[0], int(at[1] * 100), id, box, over])
			_check(at[0].x < at[0].y * 1.5 or not box.has_point(chart._screen(chart._nodes[id]["pos"])), "%s at %d%%: and it leaves %s itself in sight" % [at[0], int(at[1] * 100), id])
		_check(opened > 10 and chart.chrome.size() >= 3, "%s: the cards opened beside the page's controls (%d)" % [at[0], opened])
	root.size = Vector2i(WINDOW)
	UiScale.set_player(1.0)
	ui._rescale()
	await _refresh()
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
					_check(chart.card.get_combined_minimum_size().y <= WINDOW.y - 2 * ui.px(8), "%d%%: the card of a %s is not taller than the window (%s)" % [int(scale * 100), kind, chart.card.get_combined_minimum_size().y])
					_check(chart.card_box.get_combined_minimum_size().x == ui.px(372) and _same_ships(_outlines(), _expected_ships(n)) and _outlines().all(func(o): return o[0] != ""),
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
