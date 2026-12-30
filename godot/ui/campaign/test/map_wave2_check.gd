extends SceneTree
# Issue 4012 (Tier 3 UI Wave 2C, campaign map D2 Option B) headless check, on the real campaign UI and 3D map at 1920x1080:
# P  map_intel.gd's look-ahead matches campaign.gd's own rules (hunterNodeIs, hunterClockProjection and the meeting reset) stop by
#    stop: the meeting stop, the stop that arms the strike and the hunt clock, with no meeting ahead, a jump that fills the
#    clock, and a strike already armed; repair_before_boss matches the route planner;
# H  a route row pointed at or focused lights its stop, its lane (wider) and its ways on (brighter) on the map and mutes the
#    branches only its sibling jumps reach; the map's pointer on a next jump lights the matching row and the look-ahead
#    line; leaving restores every lane exactly;
# N  the filled diamond stays on the stops he holds now; a hollow diamond marks the projected meeting further on; the rail's
#    Hunter line shows the clock now, after and full, the kit's delta when it rises and its warning when the jump arms him;
# W  a hurt fleet with no repair stop before the flagship gets the kit's warning shape and No repair before boss, on the
#    rail, beside the stop on the map and in the stop's tip card;
# R  R177: the trimmed sentences are off the cards and the screen and live on the hovers (tooltip_text, MOUSE_FILTER_PASS);
# I  RULEBOOK 9.9: pointing at, focusing and leaving every stop and row changes no save byte, random number, uid or the
#    unresolved Hunter;
# S  17 px floor, 4.5:1 and no overlaps at 90, 100, 110, 120 and 130 percent UI scale at 1080p.
# G  issue 4485: arriving at a stop headless starts no threaded hull load, even with the fleet's hull installed.
#   godot --headless --path godot --script res://ui/campaign/test/map_wave2_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const View = preload("res://campaign/campaign_view.gd")
const Frames = preload("res://ui/campaign/map_frames.gd")
const Tips = preload("res://ui/campaign/campaign_tips.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const SCALES := [0.9, 1.0, 1.1, 1.2, 1.3]
const SCRATCH := "user://map_wave2_check.json"   # never the player's own map prefs
const SV = preload("res://render/ship_view.gd")
const STUB := "user://map_wave2_hull.tscn"

var fails := 0
var c
var ui
var intel
var ghost_id := ""   # a next fight whose jump, with the clock one win from full, puts the meeting on an earlier stop


func _initialize() -> void:
	UI.prefs_path = SCRATCH
	GUARD.arm(self, "map_wave2_check", 420.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: fails += 1


func _frames(n := 4) -> void:
	for i in n: await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, err); quit(1); return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	intel = Map3D.Intel.new(c)
	for seed_value in range(1, 80):
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		if c.availableNodes().size() < 2: continue
		_hunter(0.0, false)
		ghost_id = _find_ghost()
		_hunter(0.0, false)
		if ghost_id != "": break
	_check(ghost_id != "", "a seeded map has a next fight whose jump arms the strike before column 4")
	c.mapScreen()
	_parity()
	_write_pref()
	await _new_ui()
	if ui.map3d.loading or ui._routes.size() < 2:
		_check(false, "the seeded map loads with at least two routes"); _finish(); return
	await _hover_sync()
	await _diamonds()
	await _invariance()
	_ambush_once()
	await _r177()
	await _scales()
	await _hurt()
	_headless_prefetch()
	_finish()


# ---------------------------------------------------------------- set up
func _hunter(clock: float, strike: bool, met := 0.0) -> void:
	var N = c.ensureHunter()   # test set-up only: the screens never call this (ui_spec_tests.js)
	N["met"] = met; N["dead"] = false
	c.RUN["hunterClock"] = clock; c.RUN["hunterStrike"] = strike


func _mult() -> float:
	return float(c.or_(c.hunterBeh(c.hunterRead()).get("clock"), 1))


func _find_ghost() -> String:
	_hunter(float(c.HUNTER_CLOCK) - _mult(), false)
	var c4 := int(c.RUN["map"]["cols"].size() - 3)
	for id in c.availableNodes():
		var n = c.findNode(id)
		if not (n["type"] in ["battle", "elite"]) or int(n["col"]) >= c4: continue
		var L: Dictionary = intel.lookahead(str(id))
		if L.is_empty() or not L["arms"] or not L["hunter_ahead"]: continue
		var m = c.findNode(L["hunter_node_id"])
		if int(m["col"]) < c4: return str(id)
	return ""


func _new_ui() -> void:
	ui = UI.new()
	root.add_child(ui)
	ui.bind(c)
	await _frames()
	var deadline := Time.get_ticks_msec() + 60000
	while ui.map3d.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	if ui.map3d._arrival_tween != null: ui.map3d._arrival_tween.kill()
	ui.map3d._cam_focus = Vector3.ZERO
	ui.map3d._cam_zoom = 1.0
	ui.map3d._live_frame(0.5)
	await _frames(6)


func _refresh() -> void:
	ui.map3d._refresh()
	ui.render()   # the route list (View.routes) is read when the map page is built
	await _frames(4)
	ui.map3d.overlay.queue_redraw()
	await _frames(2)


# ---------------------------------------------------------------- P: parity with campaign.gd
# The reference walk: campaign.gd's own functions on the live run, with the meeting reset hunterAfterBattle makes, then
# everything put back. (Set-up code: the map itself never writes; section I proves that.)
func _rules_walk(path: Array) -> Dictionary:
	var N = c.hunterRead()
	var keep := [c.RUN["hunterClock"], c.RUN["hunterStrike"], N["met"]]
	var out := {"hunter": "", "armed": "", "clocks": []}
	for id in path:
		var n = c.findNode(id)
		if c.hunterNodeIs(n, N):
			if out["hunter"] == "": out["hunter"] = str(id)
			N["met"] = c.RUN["sector"]; c.RUN["hunterStrike"] = false; c.RUN["hunterClock"] = 0
		elif n["type"] in ["battle", "elite"]:
			var p: Dictionary = c.hunterClockProjection(1, N)
			c.RUN["hunterClock"] = p["value"]
			if p["strike"]:
				c.RUN["hunterStrike"] = true
				if out["armed"] == "": out["armed"] = str(id)
		out["clocks"].append(c.hunterClockGet())
		if n["type"] == "boss": break
	c.RUN["hunterClock"] = keep[0]; c.RUN["hunterStrike"] = keep[1]; N["met"] = keep[2]
	return out


func _parity() -> void:
	var cmax := float(c.HUNTER_CLOCK)
	var seen := {"plain": 0, "arms": 0, "here": 0, "ahead": 0, "ways": 0}
	for sc in [["no meeting yet", 0.0, false], ["one win from full", cmax - _mult(), false], ["strike armed", 1.0, true]]:
		_hunter(sc[1], sc[2])
		var N = c.hunterRead()
		for id in c.availableNodes():
			id = str(id)
			var n = c.findNode(id)
			var L: Dictionary = intel.lookahead(id)
			if L.is_empty():
				_check(false, "P %s: %s has a look-ahead" % [sc[0], id]); continue
			var here: bool = c.hunterNodeIs(n, N)
			_check(L["hunter_here"] == here, "P %s: %s hunter_here matches hunterNodeIs (%s)" % [sc[0], id, str(here)])
			_check(is_equal_approx(float(L["clock_now"]), c.hunterClockGet()) and is_equal_approx(float(L["clock_max"]), cmax), "P %s: %s clock now and full read the run" % [sc[0], id])
			if here:
				seen["here"] += 1
				_check(is_zero_approx(float(L["clock_after"])) and not L["arms"], "P %s: %s a meeting resets the clock" % [sc[0], id])
			elif n["type"] in ["battle", "elite"]:
				var proj: Dictionary = c.hunterClockProjection(1, N)
				_check(is_equal_approx(float(L["clock_after"]), float(proj["value"])) and L["arms"] == proj["strike"],
					"P %s: %s clock_after %s and arms %s match hunterClockProjection (%s, %s)" % [sc[0], id, str(L["clock_after"]), str(L["arms"]), str(proj["value"]), str(proj["strike"])])
				seen["arms" if L["arms"] else "plain"] += 1
			else:
				_check(is_equal_approx(float(L["clock_after"]), float(L["clock_now"])) and not L["arms"], "P %s: %s a stop with no fight leaves the clock" % [sc[0], id])
			for way in L["routes"]:
				seen["ways"] += 1
				var ref := _rules_walk(way["path"])
				var walk: Dictionary = way["hunter"]
				var clocks: Array = walk["steps"].map(func(s): return float(s["clock"]))
				_check(walk["hunter_node_id"] == ref["hunter"] and walk["armed_id"] == ref["armed"] and clocks == ref["clocks"],
					"P %s: %s %s way: meeting %s, armed %s, clocks %s match the rules (%s, %s, %s)" % [sc[0], id, way["name"], walk["hunter_node_id"], walk["armed_id"], str(clocks), ref["hunter"], ref["armed"], str(ref["clocks"])])
				var repair := false
				for sid in way["path"]:
					var s = c.findNode(sid)
					if s["type"] != "boss" and intel.is_repair(s): repair = true
				_check(repair == bool(way["st"]["repair_before_boss"]), "P %s: %s %s way repair_before_boss matches its stops" % [sc[0], id, way["name"]])
			if L["hunter_ahead"]: seen["ahead"] += 1
			_check(L["repair_before_boss"] == L["routes"].any(func(w): return bool(w["st"]["repair_before_boss"])), "P %s: %s repair_before_boss is any way's" % [sc[0], id])
	_check(seen["plain"] > 0 and seen["arms"] > 0 and seen["here"] > 0 and seen["ahead"] > 0 and seen["ways"] > 0,
		"P the three scenarios cover a plain fight, an arming jump, a meeting here and one ahead %s" % str(seen))
	_hunter(0.0, false)


# ---------------------------------------------------------------- H: two-way hover
func _lanes() -> Dictionary:
	var out := {}
	for key in ui.map3d._lanes:
		var L = ui.map3d._lanes[key]
		out[key] = [L["mat"].get_shader_parameter("col"), L["mat"].get_shader_parameter("px"), L["mi"].visible if L.has("mi") else true]
	return out


func _row(id: String) -> Button:
	for r in ui._rows:
		if r["id"] == id and is_instance_valid(r["btn"]): return r["btn"]
	return null


func _hover_sync() -> void:
	var chart = ui.map3d
	var pos := str(c.RUN.get("pos"))
	var base := _lanes()
	var cut_seen := 0
	for r in ui._routes:
		var id := str(r["id"])
		var b := _row(id)
		if b == null:
			_check(false, "H route %s has a row" % id); continue
		b.mouse_entered.emit()
		await _frames(2)
		_check(chart._hot == id and chart._hot_by_row and ui.lit_route == id, "H pointing at row %s lights its stop on the map (hot %s)" % [id, chart._hot])
		var strip: Control = ui._rail_host.find_child("LookAhead", true, false)
		_check(strip != null and strip.get_meta("look_id", "") == id, "H the look-ahead line reads the row pointed at")
		var lanes := _lanes()
		var k := float(ui.k)
		var key := pos + ">" + id
		_check(lanes.has(key) and is_equal_approx(float(lanes[key][1]), Map3D.LANE_HOT * k), "H its own lane is drawn wider (%s)" % key)
		var look: Dictionary = chart._look
		var brighter := 0
		for lk in look.get("lanes", {}):
			if lanes.has(lk) and not str(lk).begins_with(pos + ">") and lanes[lk][2]:
				if is_equal_approx((lanes[lk][0] as Color).a, chart.pale(Map3D.LANE_LOOK).a): brighter += 1
		_check(brighter > 0 or look.get("lanes", {}).size() <= 1, "H its ways on read brighter (%d lanes)" % brighter)
		for lk in lanes:
			var la = chart._lanes[lk]
			if la["a"] == "@" or str(la["a"]) == pos: continue
			if not look["keep"].has(la["a"]) and chart._reachable.has(la["a"]):
				_check(is_equal_approx((lanes[lk][0] as Color).a, chart.pale(GS.PALE_CUT).a), "H a branch only a sibling reaches is muted (%s)" % lk)
				cut_seen += 1
		chart._update_card()
		_check(not chart.card.visible, "H one popup: no tip card on the map while a row is pointed at")
		b.mouse_exited.emit()
		await _frames(2)
		_check(chart._hot == "" and ui.lit_route == "" and _lanes() == base, "H leaving row %s lets go and restores every lane" % id)
		b.focus_entered.emit()
		await _frames(1)
		_check(chart._hot == id and ui.lit_route == id, "H focusing row %s lights its stop too" % id)
		b.focus_exited.emit()
		await _frames(1)
		_check(chart._hot == "" and _lanes() == base, "H losing focus lets go")
	_check(cut_seen > 0, "H pointing at one jump mutes what only another jump reaches (%d lanes)" % cut_seen)
	# the map's pointer on a next jump lights its row
	chart.overlay.queue_redraw()
	await _frames(2)
	var id0 := str(ui._routes[1]["id"])
	_check(chart._caption_hits.has(id0), "H the second next jump has a caption on the map")
	if chart._caption_hits.has(id0):
		var ev := InputEventMouseMotion.new()
		ev.position = (chart._caption_hits[id0] as Rect2).get_center()
		chart._gui_input(ev)
		await _frames(2)
		var strip: Control = ui._rail_host.find_child("LookAhead", true, false)
		_check(chart._hot == id0 and not chart._hot_by_row and ui.lit_route == id0 and strip.get_meta("look_id", "") == id0,
			"H the map's pointer on a next jump lights its row and the look-ahead line")
		chart.mouse_exited.emit()
		await _frames(2)
		_check(chart._hot == "" and ui.lit_route == "" and strip.get_meta("look_id", "") == str(ui.picked) and _lanes() == base,
			"H leaving the map lets go: the line reads the picked jump again")
	var deeper := ""
	for nid in chart._reachable:
		if not ui._routes.any(func(r): return str(r["id"]) == str(nid)): deeper = str(nid); break
	if deeper != "":
		chart._set_hot(deeper)
		_check(ui.lit_route == "", "H a stop further on lights no row")
		chart._set_hot("")


# ---------------------------------------------------------------- N: hollow and filled diamonds, the hunt clock
func _hunt_parts() -> Dictionary:
	return ui._look_ui.get("hunt_parts", {})


func _diamonds() -> void:
	var chart = ui.map3d
	_hunter(float(c.HUNTER_CLOCK) - _mult(), false)
	await _refresh()
	var L: Dictionary = intel.lookahead(ghost_id)
	var b := _row(ghost_id)
	_check(b != null and L["arms"] and L["hunter_ahead"], "N the arming jump %s has its row" % ghost_id)
	if b == null: return
	b.mouse_entered.emit()
	await _frames(2)
	chart.overlay.queue_redraw()
	await _frames(2)
	var nid := str(L["hunter_node_id"])
	_check(chart._hunter_marks.has(nid) and chart.hunter_possible_marks.has(nid) and not chart.hunter_certain_marks.has(nid) and not chart.hunter_ghost_marks.has(nid),
		"N a standing hollow (possible) diamond marks the pre-strike intercept at %s, not a filled or duplicate ghost one" % nid)
	_check(not chart._hunter_marks.is_empty() and chart._hunter_marks.keys().all(func(x): return chart._nodes[x]["hunter"]), "N the Hunter marks stay on the stops he holds now")
	_check(not chart.hunter_possible_marks.is_empty() and chart.hunter_certain_marks.is_empty(), "N with hunterStrike false and downstream c4 stops, Hunter diamonds are hollow (possible), not filled (certain)")
	var P := _hunt_parts()
	_check(not P.is_empty(), "N the rail has the Hunter line")
	if not P.is_empty():
		_check(P["now"].text == c.numstr(L["clock_now"]) and P["after"].text == c.numstr(L["clock_after"]) and P["max"].text == "/ " + c.numstr(c.HUNTER_CLOCK),
			"N the hunt clock reads now %s, after %s, full %s" % [P["now"].text, P["after"].text, P["max"].text])
		_check(P["up"].get_meta("mark") == &"up" and P["warn"].get_meta("mark") == &"warn" and P["mark"].get_meta("mark") == &"hunter_hollow",
			"N a jump that fills the clock shows the kit's delta, its warning and the hollow diamond")
		_check(P["word"].text == "Strike armed" and ui._look_ui["hunt"].get_meta("arms") == true, "N its words: Strike armed")
	b.mouse_exited.emit()
	await _frames(2)
	chart.overlay.queue_redraw()
	await _frames(2)
	_check(chart.hunter_ghost_marks.is_empty(), "N no hollow diamond once nothing is pointed at")
	# a strike already armed: the next fight is his, the filled diamond, Hunter here
	_hunter(1.0, true)
	await _refresh()
	var fight := ""
	for r in ui._routes:
		if r["fight"] and r.get("hunter", false): fight = str(r["id"]); break
	_check(fight != "", "N with the strike armed a next fight is his")
	if fight != "":
		_row(fight).mouse_entered.emit()
		await _frames(2)
		chart.overlay.queue_redraw()
		await _frames(2)
		P = _hunt_parts()
		_check(P["mark"].get_meta("mark") == &"hunter" and P["word"].text == "Hunter here" and chart._hunter_marks.has(fight) and not chart.hunter_ghost_marks.has(fight),
			"N a meeting here is the filled diamond and Hunter here")
		_check(chart.hunter_certain_marks.has(fight) and not chart.hunter_possible_marks.has(fight),
			"N an immediately reachable Hunter strike stop draws a filled (certain) diamond")
		var downstream_hunter: Array = chart._hunter_marks.keys().filter(func(x): return not c.availableNodes().has(x))
		_check(downstream_hunter.all(func(x): return chart.hunter_possible_marks.has(x) and not chart.hunter_certain_marks.has(x)),
			"N downstream Hunter stops under hunterStrike draw hollow (possible) diamonds, not filled (%d)" % downstream_hunter.size())
		_check(P["after"].text == "0" and P["up"].get_meta("mark") == &"", "N the meeting resets the clock: no rising delta")
		_row(fight).mouse_exited.emit()
		await _frames(2)
	# no meeting on the way: a plain fight shows the rise and no warning
	_hunter(0.0, false)
	await _refresh()
	for r in ui._routes:
		var L2: Dictionary = intel.lookahead(str(r["id"]))
		if not r["fight"] or L2["hunter_here"] or L2["arms"]: continue
		_row(str(r["id"])).mouse_entered.emit()
		await _frames(2)
		P = _hunt_parts()
		_check(P["up"].get_meta("mark") == &"up" and P["warn"].get_meta("mark") == &"", "N a plain win ticks the clock up with no warning")
		_row(str(r["id"])).mouse_exited.emit()
		await _frames(2)
		break

	# Issue 4388 R2 Hunter certainty edge cases (cut-off stops, revived Eclipse boss, clock-3-of-4 downstream false-filled)
	var saved_edges: Array = c.RUN["map"]["edges"].duplicate(true)
	var saved_pos = c.RUN.get("pos")
	var c4_nodes: Array = c.RUN["map"]["cols"][c.RUN["map"]["cols"].size() - 3]
	var boss_node: Dictionary = c.RUN["map"]["cols"][c.RUN["map"]["cols"].size() - 1][0]
	# (1) Cut-off / unreachable col-4 stop: zero Hunter diamond, no Hunter fleet wording or Hunter danger boost.
	var cut_node: Dictionary = c4_nodes[0]
	var keep_c4: Dictionary = c4_nodes[-1]
	if cut_node["id"] != keep_c4["id"]:
		c.RUN["map"]["edges"] = saved_edges.filter(func(e): return str(e[1]) != str(cut_node["id"]))
		_hunter(0.0, false)
		await _refresh()
		chart.overlay.queue_redraw()
		await _frames(2)
		var h_full := str(c.hunterFull(c.hunterRead()))
		_check(View.hunter_node_certainty(c, cut_node) == "" and not chart._hunter_marks.has(str(cut_node["id"])),
			"N cut-off col-4 stop %s gets no Hunter certainty and no diamond" % str(cut_node["id"]))
		chart._fill_card(cut_node)
		var cut_txt := "\n".join(PackedStringArray(chart.card_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
		_check(cut_txt.contains("Cut off") and not cut_txt.contains("Possible Hunter intercept") and not cut_txt.contains("Hunter meeting") and not cut_txt.contains(h_full),
			"N cut-off col-4 hover card omits Hunter intercept line and Hunter name (%s)" % h_full)
		_check(intel.danger(cut_node) == intel._danger(cut_node, false),
			"N cut-off col-4 stop uses ordinary danger pips without Hunter threat boost")
		c.RUN["map"]["edges"] = saved_edges.duplicate(true)

	# (1b) Bypassed fight with hunterStrike armed: when every path to a downstream battle passes an immediately available
	#      strike fight first, the bypassed stop gets no Hunter diamond, ordinary stop text, and ordinary danger pips.
	_hunter(1.0, true)
	var first_fight := ""
	for aid in c.availableNodes():
		var an = c.findNode(str(aid))
		if an != null and str(an["type"]) in ["battle", "elite"]:
			first_fight = str(aid); break
	var byp_node: Dictionary = {}
	if first_fight != "":
		for e in saved_edges:
			if str(e[0]) == first_fight:
				var cand = c.findNode(str(e[1]))
				if cand != null and str(cand["type"]) in ["battle", "elite"]:
					byp_node = cand; break
	if not byp_node.is_empty():
		var bid_byp := str(byp_node["id"])
		c.RUN["map"]["edges"] = saved_edges.filter(func(e): return str(e[1]) != bid_byp or str(e[0]) == first_fight)
		await _refresh()
		chart.overlay.queue_redraw()
		await _frames(2)
		var h_full_byp := str(c.hunterFull(c.hunterRead()))
		_check(c.hunterNodeIs(byp_node, c.hunterRead()) and View.hunter_node_certainty(c, byp_node) == "" and not chart._hunter_marks.has(bid_byp),
			"N bypassed strike fight %s past forced meeting %s gets no Hunter certainty or diamond" % [bid_byp, first_fight])
		chart._fill_card(byp_node)
		var byp_txt := "\n".join(PackedStringArray(chart.card_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
		_check(not byp_txt.contains(h_full_byp) and not byp_txt.contains("Hunter meeting") and not byp_txt.contains("Possible Hunter intercept"),
			"N bypassed strike fight hover card omits Hunter name and intercept line")
		_check(intel.danger(byp_node) == intel._danger(byp_node, false),
			"N bypassed strike fight uses ordinary danger pips without Hunter threat boost")
		c.RUN["map"]["edges"] = saved_edges.duplicate(true)

	# (2) Clock-3-of-4 downstream false-filled case: even when only ONE col-4 stop is reachable, if an earlier reachable
	#     fight can arm strike before col 4, that sole col-4 stop MUST be "possible" (hollow), NEVER "certain" (filled).
	var sole_c4: Dictionary = c4_nodes[0]
	var c4_ids := {}
	for cn in c4_nodes: c4_ids[str(cn["id"])] = true
	var pruned_edges: Array = []
	for e in saved_edges:
		var dst := str(e[1])
		if c4_ids.has(dst) and dst != str(sole_c4["id"]):
			pruned_edges.append([e[0], str(sole_c4["id"])])
		elif c4_ids.has(str(e[0])) and str(e[0]) != str(sole_c4["id"]):
			continue
		else:
			pruned_edges.append(e)
	c.RUN["map"]["edges"] = pruned_edges
	_hunter(float(c.HUNTER_CLOCK) - _mult(), false)
	await _refresh()
	chart.overlay.queue_redraw()
	await _frames(2)
	var sole_cert := View.hunter_node_certainty(c, sole_c4)
	_check(sole_cert != "certain" and not chart.hunter_certain_marks.has(str(sole_c4["id"])),
		"N clock-near-full sole col-4 stop %s is not marked certain/filled when earlier fights can trigger strike (got '%s')" % [str(sole_c4["id"]), sole_cert])
	c.RUN["map"]["edges"] = saved_edges.duplicate(true)

	# (3) Revived Eclipse boss (hunterBossOnly): boss 6 columns away in Sector 3 is "certain" (filled diamond),
	#     says "confirmed" (never "guaranteed next"), and LookAhead tooltip says "filled diamond".
	var saved_sector = c.RUN["sector"]
	var saved_assign = c.RUN["hunterAssign"].duplicate(true)
	var saved_hunters = c.RUN["hunters"].duplicate(true)
	var saved_hcache = c.RUN.get("hunter")
	c.RUN["sector"] = 3
	c.RUN["hunterAssign"] = ["eclipse", "eclipse", "eclipse"]
	var rev_h: Dictionary = c.newHunter("eclipse")
	rev_h["revived"] = true
	rev_h["met"] = 0
	c.RUN["hunters"] = {"eclipse": rev_h}
	c.RUN["hunter"] = rev_h
	_hunter(0.0, false)
	await _refresh()
	chart.overlay.queue_redraw()
	await _frames(2)
	var bid := str(boss_node["id"])
	_check(View.hunter_node_certainty(c, boss_node) == "certain" and chart.hunter_certain_marks.has(bid) and not c.availableNodes().has(bid),
		"N revived Eclipse boss %s draws filled (certain) diamond even when non-adjacent" % bid)
	chart._fill_card(boss_node)
	var boss_txt := "\n".join(PackedStringArray(chart.card_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
	_check(boss_txt.contains(str(View.hunter(c)["full"])) and boss_txt.contains("Hunter flagship rematch (confirmed)") and not boss_txt.contains("Elite fight against") and not boss_txt.contains("guaranteed next") and not boss_txt.contains("1 per sector"),
		"N non-adjacent revived Eclipse boss stop names him and the flagship rematch (confirmed), never Elite fight or guaranteed next")
	var la_tip := (str(ui._look_ui["hunt"].tooltip_text) if ui._look_ui.has("hunt") else "").replace("\n", " ")
	_check(la_tip.contains("filled diamond") and la_tip.contains("flagship rematch") and not la_tip.contains("hollow diamond") and not la_tip.contains("1 per sector") and not la_tip.contains("one meeting for this sector"),
		"N LookAhead tooltip names filled diamond and flagship rematch without 1-per-sector claim (%s)" % la_tip)
	var rev_P := _hunt_parts()
	var rev_mark: StringName = rev_P["mark"].get_meta("mark", &"") if not rev_P.is_empty() else &""
	_check(not rev_P.is_empty() and rev_mark == &"hunter",
		"N rail Hunter mark uses filled diamond for confirmed revived Eclipse boss (got %s)" % str(rev_mark))
	var rev_row_btn := _row(str(ui._routes[0]["id"]))
	var rev_row_tip := ""
	if rev_row_btn != null:
		rev_row_btn.mouse_entered.emit()
		await _frames(1)
		var rh = ui.find_child("RowHoverCard", true, false)
		rev_row_tip = (str(rh._label.text) if rh != null else str(rev_row_btn.tooltip_text)).replace("\n", " ")
		rev_row_btn.mouse_exited.emit()
		await _frames(1)
	_check(rev_row_tip.contains("Hunter flagship rematch confirmed ahead") and not rev_row_tip.contains("Possible") and not rev_row_tip.contains("1 per sector") and not rev_row_tip.contains("Elite fight"),
		"N route row tooltip says flagship rematch confirmed ahead without Possible or 1-per-sector (%s)" % rev_row_tip)
	# Also verify the revived Eclipse boss when directly adjacent (standing on a col-5 predecessor of the boss).
	var boss_pred := ""
	for e in c.RUN["map"]["edges"]:
		if str(e[1]) == bid:
			boss_pred = str(e[0]); break
	var saved_avail: Array = c.page["data"]["avail"].duplicate()
	if boss_pred != "":
		c.RUN["pos"] = boss_pred
		c.page["data"]["avail"] = c.availableNodes()
		await _refresh()
		chart.overlay.queue_redraw()
		await _frames(2)
		_check(c.availableNodes().has(bid) and View.hunter_node_certainty(c, boss_node) == "certain" and chart.hunter_certain_marks.has(bid),
			"N adjacent revived Eclipse boss %s stays certain with filled diamond" % bid)
		chart._fill_card(boss_node)
		var adj_boss_txt := "\n".join(PackedStringArray(chart.card_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
		_check(adj_boss_txt.contains(str(View.hunter(c)["full"])) and adj_boss_txt.contains("Hunter flagship rematch (guaranteed next)") and not adj_boss_txt.contains("Elite fight against") and not adj_boss_txt.contains("1 per sector"),
			"N adjacent revived Eclipse boss card names him and the flagship rematch (guaranteed next), never Elite fight or 1 per sector")
		var adj_btn := _row(bid)
		var adj_row_tip := ""
		if adj_btn != null:
			adj_btn.mouse_entered.emit()
			await _frames(1)
			var rh2 = ui.find_child("RowHoverCard", true, false)
			adj_row_tip = (str(rh2._label.text) if rh2 != null else str(adj_btn.tooltip_text)).replace("\n", " ")
			adj_btn.mouse_exited.emit()
			await _frames(1)
		_check(adj_row_tip.contains("Hunter flagship rematch") and not adj_row_tip.contains("Elite fight") and not adj_row_tip.contains("1 per sector"),
			"N adjacent revived Eclipse route row tooltip says flagship rematch without Elite fight or 1-per-sector (%s)" % adj_row_tip)
		var adj_la_tip := (str(ui._look_ui["hunt"].tooltip_text) if ui._look_ui.has("hunt") else "").replace("\n", " ")
		_check(adj_la_tip.contains("filled diamond") and adj_la_tip.contains("flagship rematch") and not adj_la_tip.contains("1 per sector") and not adj_la_tip.contains("one meeting for this sector"),
			"N adjacent revived Eclipse clock hover names filled diamond and flagship rematch without 1-per-sector claim (%s)" % adj_la_tip)
	c.RUN["sector"] = saved_sector
	c.RUN["hunterAssign"] = saved_assign
	c.RUN["hunters"] = saved_hunters
	c.RUN["hunter"] = saved_hcache
	c.RUN["pos"] = saved_pos
	c.page["data"]["avail"] = saved_avail
	await _pre_strike_certainty()


func _settle_chart() -> void:
	var chart = ui.map3d; await _refresh()
	var dl: int = Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < dl: await process_frame
	if chart._arrival_tween != null: chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO; chart._cam_zoom = 1.0; chart._live_frame(0.5); chart.overlay.queue_redraw(); await _frames(2)


func _pre_strike_certainty() -> void:
	# Issue 5226 (L1B-06): pre-strike Col 2/3 Hunter certainty when every Col 1 jump fills the clock.
	var chart = ui.map3d; var cols: Array = c.RUN["map"]["cols"]
	var saved_edges: Array = c.RUN["map"]["edges"].duplicate(true); var saved_sector: int = int(c.RUN["sector"])
	var saved_pos: Variant = c.RUN.get("pos"); var saved_avail: Array = c.page["data"]["avail"].duplicate()
	var saved_hunters: Dictionary = c.RUN["hunters"].duplicate(true); var saved_hcache: Variant = c.RUN.get("hunter"); var saved_rng: int = c.rng.rng_s
	var saved_types: Dictionary = {}; var c1_ids: Dictionary = {}; var c2_ids: Dictionary = {}
	for ci: int in [1, 2, 3]:
		for nd: Dictionary in cols[ci]: saved_types[str(nd["id"])] = str(nd["type"])
	var c1_nodes: Array = cols[1]; var c2_nodes: Array = cols[2]; var c3_nodes: Array = cols[3]; var c4_nodes: Array = cols[cols.size() - 3]
	for c1: Dictionary in c1_nodes: c1["type"] = "battle"; c1_ids[str(c1["id"])] = true
	for c2: Dictionary in c2_nodes: c2_ids[str(c2["id"])] = true
	var sole_c2: Dictionary = c2_nodes[0]; var sole_c2_id: String = str(sole_c2["id"])
	var b3_a: Dictionary = c3_nodes[0]; var b3_b: Dictionary = c3_nodes[1]
	var b3_a_id: String = str(b3_a["id"]); var b3_b_id: String = str(b3_b["id"])
	sole_c2["type"] = "battle"
	var sole_edges: Array = saved_edges.filter(func(e: Array) -> bool: return not c1_ids.has(str(e[0])))
	for c1: Dictionary in c1_nodes: sole_edges.append([str(c1["id"]), sole_c2_id])
	c.RUN["map"]["edges"] = sole_edges; c.RUN["pos"] = saved_pos; c.page["data"]["avail"] = c.availableNodes()
	for sec: int in [2, 3]:
		c.RUN["sector"] = sec; var hn: Dictionary = c.ensureHunter(); hn["revived"] = false
		_hunter(float(c.HUNTER_CLOCK) - _mult(), false, float(sec - 1)); await _settle_chart()
		_check(not c.hunterNodeIs(sole_c2, c.hunterRead()) and View.hunter_node_certainty(c, sole_c2) == "certain"
			and chart._hunter_marks.has(sole_c2_id) and chart.hunter_certain_marks.has(sole_c2_id) and chart._hunter_marks.size() == 1
			and c4_nodes.all(func(cn: Dictionary) -> bool: return View.hunter_node_certainty(c, cn) == "" and not chart._hunter_marks.has(str(cn["id"]))),
			"N L1B-06 S%d sole pre-strike Col 2 intercept %s is certain with filled diamond (marks=%s)" % [sec, sole_c2_id, str(chart._hunter_marks.keys())])
	for c2: Dictionary in c2_nodes: c2["type"] = "event"
	b3_a["type"] = "battle"; b3_b["type"] = "battle"
	var branch_edges: Array = saved_edges.filter(func(e: Array) -> bool: return not c1_ids.has(str(e[0])) and not c2_ids.has(str(e[0])))
	for c1: Dictionary in c1_nodes: branch_edges.append([str(c1["id"]), sole_c2_id])
	branch_edges.append([sole_c2_id, b3_a_id]); branch_edges.append([sole_c2_id, b3_b_id])
	c.RUN["map"]["edges"] = branch_edges; c.RUN["pos"] = saved_pos; c.page["data"]["avail"] = c.availableNodes()
	for sec: int in [2, 3]:
		c.RUN["sector"] = sec; var hn2: Dictionary = c.ensureHunter(); hn2["revived"] = false
		_hunter(float(c.HUNTER_CLOCK) - _mult(), false, float(sec - 1)); await _settle_chart()
		_check(View.hunter_node_certainty(c, b3_a) == "possible" and View.hunter_node_certainty(c, b3_b) == "possible"
			and View.hunter_node_certainty(c, sole_c2) == "" and chart._hunter_marks.size() == 2
			and chart._hunter_marks.has(b3_a_id) and chart._hunter_marks.has(b3_b_id)
			and chart.hunter_possible_marks.has(b3_a_id) and chart.hunter_possible_marks.has(b3_b_id) and chart.hunter_certain_marks.is_empty()
			and c4_nodes.all(func(cn: Dictionary) -> bool: return View.hunter_node_certainty(c, cn) == "" and not chart._hunter_marks.has(str(cn["id"]))),
			"N L1B-06 S%d branched pre-strike Col 3 intercepts %s/%s are possible with hollow diamonds (marks=%s)" % [sec, b3_a_id, b3_b_id, str(chart._hunter_marks.keys())])
	for ci: int in [1, 2, 3]:
		for nd: Dictionary in cols[ci]: nd["type"] = str(saved_types[str(nd["id"])])
	c.RUN["map"]["edges"] = saved_edges; c.RUN["sector"] = saved_sector; c.RUN["hunters"] = saved_hunters
	c.RUN["hunter"] = saved_hcache; c.RUN["pos"] = saved_pos; c.page["data"]["avail"] = saved_avail; c.rng.rng_s = saved_rng
	_hunter(0.0, false); await _settle_chart()


# ---------------------------------------------------------------- I: RULEBOOK 9.9
func _snapshot() -> String:
	return c.save_text() + "|" + str(c.rng.rng_s) + "|" + str(c.UID) + "|" + JSON.stringify([c.RUN.get("hunter"), c.RUN.get("hunters"),
		c.RUN.get("hunterClock"), c.RUN.get("hunterStrike")]) + "|" + str(ui.picked)


func _invariance() -> void:
	var chart = ui.map3d
	for sc in [[0.0, false], [float(c.HUNTER_CLOCK) - _mult(), false], [1.0, true]]:
		_hunter(sc[0], sc[1])
		await _refresh()
		var before := _snapshot()
		var n := 0
		for id in chart._nodes:
			chart._set_hot(str(id)); chart._update_card(); chart.overlay.queue_redraw()
			await process_frame
			n += 1
		chart._set_hot("")
		for r in ui._rows:
			var b: Button = r["btn"]
			b.mouse_entered.emit(); b.focus_entered.emit()
			await process_frame
			b.mouse_exited.emit(); b.focus_exited.emit()
		_check(n > 3 and _snapshot() == before, "I hovering, focusing and leaving every stop (%d) and row changes no save, random number, uid or Hunter (clock %s, strike %s)" % [n, str(sc[0]), str(sc[1])])
	_hunter(0.0, false)
	await _refresh()


# ---------------------------------------------------------------- A: issue 5153 single-use ambush route intel
func _ambush_fixture(src_c, src_intel) -> Array:
	var fc = Campaign.new(); var ferr: String = fc.load_tables()
	_check(ferr == "", "A isolated fixture loads tables (%s)" % ferr)
	if ferr != "": return []
	fc.persist_on = false; fc.fixed_clock = true; fc.teaching_tips = false
	fc.RUN = src_c.RUN.duplicate(true)
	fc.SAVED_RUN = src_c.SAVED_RUN.duplicate(true) if src_c.SAVED_RUN != null else null
	fc.rng.rng_s = src_c.rng.rng_s; fc.UID = src_c.UID
	fc.RUN["sector"] = 2; fc.RUN["heat"] = []; fc.RUN["eventQueue"] = []; fc.RUN.erase("teachingGate")
	var fi = Map3D.Intel.new(fc); fi.ai_level = src_intel.ai_level
	return [fc, fi]
func _set_ambush_map(col_types: Array, edges: Array, ambush, pos := "1-0") -> void:
	var cols := []
	for ci in col_types.size():
		var col := []; var ts: Array = col_types[ci]
		for ri in ts.size():
			col.append({"id": "%d-%d" % [ci, ri], "col": ci, "row": ri, "n": ts.size(), "y": (float(ri) + 0.5) / float(ts.size()), "type": str(ts[ri]), "done": false})
		cols.append(col)
	c.RUN["map"] = {"fac": c.RUN["map"]["fac"], "cols": cols, "edges": edges.duplicate(true)}; c.RUN["pos"] = pos
	if ambush == null: c.RUN.erase("ambush")
	else: c.RUN["ambush"] = ambush
func _ambush_snap() -> Array: return [_snapshot(), JSON.stringify(c._enc(c.RUN)), c.RUN.duplicate(true)]
func _ambush_same(b: Array) -> bool: return _snapshot() == b[0] and JSON.stringify(c._enc(c.RUN)) == b[1] and c.RUN == b[2]
func _ambush_counts(st: Dictionary, f: int, e: int, r: int, v: int) -> bool: return st["fights"] == f and st["elites"] == e and st["relics"] == r and st["value"] == v
func _ambush_inc(st: Dictionary, i: int) -> float: return float(st["running"][i]["danger"]) - (float(st["running"][i - 1]["danger"]) if i > 0 else 0.0)
func _ambush_stats(path: Array, tag: String) -> Dictionary:
	var s0 := _ambush_snap(); var a: Dictionary = intel.path_stats(path); var ok1 := _ambush_same(s0)
	var b: Dictionary = intel.path_stats(path)
	_check(ok1 and _ambush_same(s0) and a == b, "A %s: two path_stats reads match and keep snapshot/RUN/RNG invariant" % tag)
	return a
func _ambush_walk_ok(path: Array, want_id: String, tag: String) -> void:
	var s0 := _ambush_snap(); var walk: Dictionary = intel.hunter_walk(path); var ok_ro := _ambush_same(s0)
	var ref := _rules_walk(path)
	var clocks: Array = walk["steps"].map(func(s): return float(s["clock"]))
	var meets: int = walk["steps"].filter(func(s): return bool(s["meeting"])).size()
	_check(ok_ro and walk["hunter_node_id"] == want_id and walk["hunter_node_id"] == ref["hunter"] and walk["armed_id"] == ref["armed"] and clocks == ref["clocks"] and meets == 1,
		"A %s: hunter_walk matches rules with 1 meeting at %s" % [tag, want_id])
func _danger_ro(id: String) -> Dictionary:
	var s0: Array = _ambush_snap()
	var d: Dictionary = intel.danger(c.findNode(id))
	_check(_ambush_same(s0), "A danger(%s) keeps snapshot/RUN/RNG invariant" % id)
	return d
func _ambush_once() -> void:
	var orig_c = c; var orig_intel = intel; var orig_snap := _snapshot(); var orig_run := JSON.stringify(c._enc(c.RUN))
	var pair := _ambush_fixture(orig_c, orig_intel)
	if pair.is_empty(): return
	c = pair[0]; intel = pair[1]
	var lin := [["0-0", "1-0"], ["1-0", "2-0"], ["2-0", "3-0"], ["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"]]
	var fork_e := [["0-0", "1-0"], ["1-0", "2-0"], ["1-0", "2-1"], ["2-0", "3-0"], ["2-1", "3-0"], ["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"]]
	var base := [["shipyard"], ["battle"], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	var el_cols := [["shipyard"], ["battle"], ["elite"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	var full := ["2-0", "3-0", "4-0", "5-0", "6-0"]; var p_ev := ["2-1", "3-0", "4-0", "5-0", "6-0"]
	_hunter(0.0, false, 2.0)
	var hr = c.hunterRead()
	_check(hr is Dictionary and is_equal_approx(float(hr["met"]), 2.0), "A Sector 2 fixture has met == 2 commander")
	# 1. Clear baseline B_2/B_3 via public danger(n) before armed snapshot, then clear (false and absent) prefix.
	_set_ambush_map(base, lin, false)
	var b2 := float(intel.danger(c.findNode("2-0"))["ratio"]); var b3 := float(intel.danger(c.findNode("3-0"))["ratio"])
	_check(b2 > 0.0 and b3 > 0.0, "A clear Sector 2 patrols yield positive baseline ratios")
	for cv in [false, null]:
		_set_ambush_map(base, lin, cv)
		var sc := _ambush_stats(["2-0", "3-0"], "clear %s" % str(cv))
		_check(_ambush_counts(sc, 2, 0, 0, 0) and is_equal_approx(_ambush_inc(sc, 0), b2) and is_equal_approx(_ambush_inc(sc, 1), b3),
			"A clear (%s) prefix prices B_2 then B_3 with 0 elites/relics/value" % str(cv))
	# 2. Armed prefix, standalone danger(n), and full route via routes_through.
	_set_ambush_map(base, lin, true)
	var st_pre := _ambush_stats(["2-0", "3-0"], "armed prefix")
	_check(_ambush_counts(st_pre, 2, 1, 1, 4) and c.RUN.get("ambush") == true and is_equal_approx(_ambush_inc(st_pre, 0), 1.3125 * b2) and is_equal_approx(_ambush_inc(st_pre, 1), b3),
		"A armed prefix: 1.3125 B_2 then B_3, 1 elite/relic, value 4, live flag armed")
	var sd0: Array = _ambush_snap()
	var d2_arm: Dictionary = intel.danger(c.findNode("2-0")); var d3_arm: Dictionary = intel.danger(c.findNode("3-0"))
	_check(_ambush_same(sd0) and is_equal_approx(float(d2_arm["ratio"]), 1.3125 * b2) and is_equal_approx(float(d3_arm["ratio"]), b3)
		and d2_arm == intel._danger(c.findNode("2-0"), false, "elite") and d3_arm == intel._danger(c.findNode("3-0"), false, "battle"),
		"A armed linear danger(n): 2-0 projects elite (1.3125 B_2), downstream 3-0 stays ordinary battle (B_3)")
	var st_full := _ambush_stats(full, "armed full")
	var sr0 := _ambush_snap(); var rts: Array = intel.routes_through("2-0")
	var ww: int = maxi(int(intel.band_index(intel._danger(c.findNode("2-0"), false, "elite")["band"])), int(intel.band_index(intel._danger(c.findNode("3-0"), false, "battle")["band"])))
	_check(_ambush_same(sr0) and rts.size() == 1 and rts[0]["name"] == "Safest" and rts[0]["st"] == st_full and _ambush_counts(st_full, 2, 1, 1, 6)
		and st_full["repairs"] == 2 and st_full["shops"] == 1 and bool(st_full["repair_before_boss"]) and is_equal_approx(_ambush_inc(st_full, 0), 1.3125 * b2)
		and is_equal_approx(_ambush_inc(st_full, 1), b3) and ww >= 0 and st_full["worst"] == ww and st_full["worst_name"] == Map3D.Intel.BANDS[ww][1],
		"A full armed route: Safest only, value 6, 2 repairs, 1 shop, repair_before_boss, worst band")
	# 3. Shared 3-0 after ordinary vs event sibling in both orders.
	_set_ambush_map([["shipyard"], ["battle"], ["battle", "event"], ["battle"], ["drydock"], ["shipyard"], ["boss"]], fork_e, true)
	for run_ord in [[full, p_ev, "ord-first"], [p_ev, full, "ev-first"]]:
		var m := {}
		for p in [run_ord[0], run_ord[1]]: m[p[0]] = _ambush_stats(p, "sibling %s %s" % [run_ord[2], p[0]])
		var so: Dictionary = m["2-0"]; var se: Dictionary = m["2-1"]
		_check(_ambush_counts(so, 2, 1, 1, 6) and is_equal_approx(_ambush_inc(so, 0), 1.3125 * b2) and is_equal_approx(_ambush_inc(so, 1), b3)
			and _ambush_counts(se, 1, 1, 1, 7) and se["events"] == 1 and is_zero_approx(_ambush_inc(se, 0)) and is_equal_approx(_ambush_inc(se, 1), 1.3125 * b3),
			"A shared 3-0 (%s): ordinary pays at 2-0, event pays at 3-0" % run_ord[2])
	# 4. Native Elite then ordinary preserves ambush (2 opportunities).
	_set_ambush_map(el_cols, lin, true)
	var st_el := _ambush_stats(["2-0", "3-0"], "native elite then patrol")
	_check(_ambush_counts(st_el, 2, 2, 2, 8) and is_equal_approx(_ambush_inc(st_el, 0), 1.3125 * b2) and is_equal_approx(_ambush_inc(st_el, 1), 1.3125 * b3),
		"A native Elite preserves pending ambush for ordinary 3-0")
	# 5. Early Hunter strike on ordinary then ordinary (2 opportunities, 1 Hunter) and Hunter on native Elite counts once.
	_set_ambush_map(base, lin, true); _hunter(1.0, true, 1.0); _ambush_walk_ok(full, "2-0", "early strike")
	var h2 := float(intel._danger(c.findNode("2-0"), true)["ratio"]); var h3 := float(intel._danger(c.findNode("3-0"), true)["ratio"])
	var st_hs := _ambush_stats(["2-0", "3-0"], "hunter strike then patrol")
	_check(_ambush_counts(st_hs, 2, 2, 2, 8) and h2 > 1.3125 * b2 and is_equal_approx(_ambush_inc(st_hs, 0), h2)
		and is_equal_approx(_ambush_inc(st_hs, 1), 1.3125 * b3) and _ambush_inc(st_hs, 1) < h3, "A early Hunter strike owns 2-0 with Hunter modifiers, ambush owns 3-0 without them")
	_set_ambush_map(el_cols, lin, true)
	var st_he := _ambush_stats(["2-0"], "hunter on native elite"); var st_he2 := _ambush_stats(["2-0", "3-0"], "hunter native elite then patrol")
	_check(_ambush_counts(st_he, 1, 1, 1, 4) and _ambush_counts(st_he2, 2, 2, 2, 8) and is_equal_approx(_ambush_inc(st_he2, 0), h2) and is_equal_approx(_ambush_inc(st_he2, 1), 1.3125 * b3),
		"A Hunter on native Elite counts once and preserves ambush")
	# 6. Unmet Hunter at column-4 Drydock, then yard and gate.
	_set_ambush_map(base, lin, true, "3-0"); _hunter(0.0, false, 1.0); _ambush_walk_ok(["4-0", "5-0", "6-0"], "4-0", "col4 drydock")
	var h4 := float(intel._danger(c.findNode("4-0"), true)["ratio"]); var st_d4 := _ambush_stats(["4-0", "5-0", "6-0"], "col4 hunter drydock")
	_check(_ambush_counts(st_d4, 1, 1, 1, 6) and st_d4["repairs"] == 2 and st_d4["shops"] == 1 and bool(st_d4["repair_before_boss"])
		and is_equal_approx(_ambush_inc(st_d4, 0), h4) and is_zero_approx(_ambush_inc(st_d4, 1)) and is_zero_approx(_ambush_inc(st_d4, 2)),
		"A unmet Hunter at col-4 Drydock keeps repairs/shop with no extra Elite at yard or gate")
	# 7. Repair or event then ordinary, gate alone, and retreat rearm on a fresh fixture.
	_hunter(0.0, false, 2.0)
	_set_ambush_map([["shipyard"], ["battle"], ["drydock", "event"], ["battle"], ["drydock"], ["shipyard"], ["boss"]], fork_e, true)
	for svc in [["2-0", 1, 0, 4, "repair"], ["2-1", 0, 1, 5, "event"]]:
		var ss := _ambush_stats([svc[0], "3-0"], "%s then patrol" % svc[4])
		_check(_ambush_counts(ss, 1, 1, 1, svc[3]) and ss["repairs"] == svc[1] and ss["events"] == svc[2]
			and is_zero_approx(_ambush_inc(ss, 0)) and is_equal_approx(_ambush_inc(ss, 1), 1.3125 * b3), "A %s then ordinary consumes ambush on 3-0" % svc[4])
	var st_gate := _ambush_stats(["6-0"], "gate alone")
	_check(_ambush_counts(st_gate, 0, 0, 0, 0) and is_zero_approx(float(st_gate["danger"])) and st_gate["worst_name"] == "None" and c.RUN.get("ambush") == true,
		"A gate alone adds zero fights and keeps ambush armed")
	var pair2 := _ambush_fixture(orig_c, orig_intel)
	if not pair2.is_empty():
		c = pair2[0]; intel = pair2[1]; _hunter(0.0, false, 2.0); _set_ambush_map(base, lin, false); c.RUN["ambush"] = true
		var st_re := _ambush_stats(["2-0", "3-0"], "retreat rearm")
		_check(st_re == st_pre and c.RUN.get("ambush") == true, "A rearming a fresh fixture reproduces the armed prefix")
	_ambush_node_parity(base, lin)
	c = orig_c; intel = orig_intel
	_check(_snapshot() == orig_snap and JSON.stringify(c._enc(c.RUN)) == orig_run, "A original harness run, RNG, UID and picked state stay untouched")


func _ambush_node_parity(base: Array, lin: Array) -> void:
	# Issue 5195 (L1B-04): per-node danger(n) ambush projection parity with path_stats().
	var fork1: Array = [["0-0", "1-0"], ["0-0", "1-1"], ["1-0", "2-0"], ["1-1", "2-0"], ["2-0", "3-0"], ["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"]]
	var el_1: Array = [["shipyard"], ["elite"], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	# (a) Forced Col 1 patrol consumes ambush; downstream Col 2 and Col 3 stay ordinary battle matching path_stats.
	_hunter(0.0, false, 2.0); _set_ambush_map(base, lin, true, "0-0")
	var d1a: Dictionary = _danger_ro("1-0"); var d2a: Dictionary = _danger_ro("2-0"); var d3a: Dictionary = _danger_ro("3-0")
	var e1a: Dictionary = intel._danger(c.findNode("1-0"), false, "elite")
	var b1a: Dictionary = intel._danger(c.findNode("1-0"), false, "battle")
	var b2a: Dictionary = intel._danger(c.findNode("2-0"), false, "battle")
	var b3a: Dictionary = intel._danger(c.findNode("3-0"), false, "battle")
	var sta: Dictionary = _ambush_stats(["1-0", "2-0", "3-0"], "node parity forced col1")
	_check(d1a == e1a and float(d1a["ratio"]) > float(b1a["ratio"]) and d2a == b2a and d3a == b3a
		and is_equal_approx(_ambush_inc(sta, 0), float(d1a["ratio"])) and is_equal_approx(_ambush_inc(sta, 1), float(d2a["ratio"]))
		and is_equal_approx(_ambush_inc(sta, 2), float(d3a["ratio"])),
		"A 5195(a): Col 1 patrol projects elite; downstream Col 2 and Col 3 stay ordinary battle matching path_stats")
	# (b) Fork bypassing Col 1 patrol via event/elite/shipyard keeps Col 2 patrol elite while Col 3 stays ordinary battle.
	for bypass in ["event", "elite", "shipyard"]:
		var fcols: Array = [["shipyard"], ["battle", bypass], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
		_set_ambush_map(fcols, fork1, true, "0-0")
		var f1: Dictionary = _danger_ro("1-0"); var f2: Dictionary = _danger_ro("2-0"); var f3: Dictionary = _danger_ro("3-0")
		_check(f1 == intel._danger(c.findNode("1-0"), false, "elite") and f2 == intel._danger(c.findNode("2-0"), false, "elite")
			and f3 == intel._danger(c.findNode("3-0"), false, "battle"),
			"A 5195(b): %s bypass keeps Col 2 patrol elite while Col 3 stays ordinary battle" % str(bypass))
	# (c1) Col 1 Hunter meeting on ordinary patrol does not consume ambush; Col 2 projects elite, Col 3 ordinary battle.
	_set_ambush_map(base, lin, true, "0-0"); _hunter(1.0, true, 1.0)
	var c1_1: Dictionary = _danger_ro("1-0"); var c1_2: Dictionary = _danger_ro("2-0"); var c1_3: Dictionary = _danger_ro("3-0")
	_check(c1_1 == intel._danger(c.findNode("1-0"), true) and c1_2 == intel._danger(c.findNode("2-0"), false, "elite")
		and c1_3 == intel._danger(c.findNode("3-0"), false, "battle"),
		"A 5195(c1): Col 1 Hunter meeting preserves ambush for Col 2 patrol; Col 3 stays ordinary battle")
	# (c2) Clock-fill strike at Col 2 ordinary patrol projects Hunter danger and does not consume ambush; Col 3 projects elite matching path_stats.
	_set_ambush_map(el_1, lin, true, "0-0"); _hunter(float(c.HUNTER_CLOCK) - _mult(), false, 1.0)
	var c2_2: Dictionary = _danger_ro("2-0"); var c2_3: Dictionary = _danger_ro("3-0")
	var st_cf: Dictionary = _ambush_stats(["1-0", "2-0", "3-0"], "node parity clock-fill")
	_check(_ambush_counts(st_cf, 3, 3, 3, 12) and c2_2 == intel._danger(c.findNode("2-0"), true)
		and is_equal_approx(_ambush_inc(st_cf, 1), float(c2_2["ratio"]))
		and c2_3 == intel._danger(c.findNode("3-0"), false, "elite") and is_equal_approx(_ambush_inc(st_cf, 2), float(c2_3["ratio"])),
		"A 5195(c2): clock-fill strike at Col 2 projects Hunter danger and preserves ambush for Col 3 patrol matching path_stats")
	# (d) Behind-pos, unreachable, and done patrols stay unpromoted; done battle passes ambush downstream.
	_hunter(0.0, false, 2.0)
	var cut_cols: Array = [["shipyard"], ["battle"], ["battle", "battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	_set_ambush_map(cut_cols, lin, true, "1-0")
	var d_pos: Dictionary = _danger_ro("1-0"); var d_cut: Dictionary = _danger_ro("2-1")
	c.findNode("2-0")["done"] = true
	var d_done: Dictionary = _danger_ro("2-0"); var d_after: Dictionary = _danger_ro("3-0")
	_check(d_pos == intel._danger(c.findNode("1-0"), false, "battle") and d_cut == intel._danger(c.findNode("2-1"), false, "battle")
		and d_done == intel._danger(c.findNode("2-0"), false, "battle") and d_after == intel._danger(c.findNode("3-0"), false, "elite"),
		"A 5195(d): behind-pos, unreachable, and done patrols stay unpromoted; done battle passes ambush to Col 3")
	# (e) With RUN["ambush"] false or absent, patrols stay ordinary; native elite and boss stay unchanged either way.
	for av in [false, null]:
		_set_ambush_map(base, lin, av, "0-0")
		_check(_danger_ro("1-0") == intel._danger(c.findNode("1-0"), false, "battle")
			and _danger_ro("2-0") == intel._danger(c.findNode("2-0"), false, "battle")
			and _danger_ro("3-0") == intel._danger(c.findNode("3-0"), false, "battle"),
			"A 5195(e): ambush=%s keeps Col 1 to 3 patrols ordinary battle" % str(av))
	_set_ambush_map(el_1, lin, false, "0-0")
	var el_off: Dictionary = _danger_ro("1-0"); var boss_off: Dictionary = _danger_ro("6-0")
	c.RUN["ambush"] = true
	_check(_danger_ro("1-0") == el_off and _danger_ro("6-0") == boss_off,
		"A 5195(e): native elite and boss danger unchanged between ambush false and true")


# ---------------------------------------------------------------- R: R177 Say Less
static func _flat(t: String) -> String: return t.replace("\n", " ")


func _texts(n: Node, out: Array) -> void:
	if n is Label and n.is_visible_in_tree() and n.text != "": out.append(n.text)
	for ch in n.get_children(): _texts(ch, out)


func _r177() -> void:
	var cards := {}
	for card in Tips.CARDS: cards[card[0]] = card[2]
	var moved := ["At least one route leads to a harder, better-paying elite fight.", "You cannot visit every stop.",
		"It does not add another meeting.", "A full clock can bring your one meeting for this sector forward.", UI.REPAIR_MORE]
	for s in moved:
		_check(not str(cards["c_map"]).contains(s) and not str(cards["c_clock"]).contains(s), "R the teaching cards no longer carry: " + s)
	_check(Tips.MAP_MORE.contains(moved[0]) and Tips.CLOCK_MORE.contains(moved[2]), "R the trimmed card words are kept for the hovers")
	var b := _row(str(ui._routes[0]["id"]))
	b.mouse_entered.emit()
	await _frames(2)
	var shown: Array = []
	_texts(ui._rail_host, shown)
	for s in moved:
		_check(not shown.any(func(t): return str(t).contains(s)), "R nothing on the column reads: " + s)
	var next_l: Label = null
	for l in ui._rail_host.find_children("*", "Label", true, false):
		if l.text == "NEXT JUMP": next_l = l
	_check(next_l != null and _flat(next_l.tooltip_text) == Tips.MAP_MORE and next_l.mouse_filter == Control.MOUSE_FILTER_PASS,
		"R the map card's longer words are the NEXT JUMP heading's hover")
	var hunt: Control = ui._look_ui.get("hunt")
	_check(hunt != null and _flat(hunt.tooltip_text).contains(Tips.CLOCK_MORE) and hunt.mouse_filter == Control.MOUSE_FILTER_PASS,
		"R the clock card's longer words are the Hunter line's hover")
	var route: Control = ui._look_ui.get("route")
	_check(route != null and _flat(route.tooltip_text).contains("Safest way on from") and route.mouse_filter == Control.MOUSE_FILTER_PASS,
		"R the full ways on are the Ahead line's hover")
	# Issue 4030 R3: the look-ahead lines are hidden from NEXT JUMP; their sentences are the Route details hover (set on
	# the real child Button as well as its wrapper so Godot's viewport tooltip lookup displays it).
	var det: Control = ui._rail_host.find_child("RouteDetails", true, false)
	var det_btn: Control = det.get_meta("button", null) if det != null else null
	var look_host: Control = ui._rail_host.find_child("LookAheadHost", true, false)
	_check(det != null and det_btn is Button and _flat(det.tooltip_text).contains("Safest way on from")
		and _flat(det_btn.tooltip_text).contains("Safest way on from") and look_host != null and not look_host.visible,
		"R NEXT JUMP shows no look-ahead lines; the ways on are the Route details child button's hover")
	var strip: Control = ui._rail_host.find_child("HunterStrip", true, false)
	if strip != null:
		var on_strip := strip.find_children("*", "HBoxContainer", true, false).any(func(h): return _flat(h.tooltip_text).contains(Tips.CLOCK_MORE))
		_check(on_strip, "R the Hunter strip's clock carries the clock words on hover")
	b.mouse_exited.emit()
	await _frames(2)


# ---------------------------------------------------------------- W: a hurt fleet and no repair before the flagship
func _hurt() -> void:
	var chart = ui.map3d
	_hunter(0.0, false, float(c.RUN["sector"]))   # met this sector: no Hunter lines on the stop card
	for s in c.RUN["fleet"]: s["hp"] = floor(float(c.derive(s)["maxHp"]) * 0.3)
	await _refresh()
	_check(intel.fleet_condition()["hurt"], "W the fleet is hurt")
	var rep: Control = ui._look_ui.get("repair")
	_check(rep != null, "W a hurt fleet adds the repair mark to the Ahead line")
	var ok_id := ""
	for r in ui._routes:
		if intel.lookahead(str(r["id"]))["repair_before_boss"]: ok_id = str(r["id"]); break
	if ok_id != "" and rep != null:
		_row(ok_id).mouse_entered.emit()
		await _frames(2)
		_check(ui._look_ui["repair_mark"].get_meta("mark") == &"full" and not ui._look_ui["repair_words"].visible and ui._look_ui["route_words"].text.contains("repair"),
			"W a way with a repair stop shows the O mark and its repair count, no warning")
		_row(ok_id).mouse_exited.emit()
		await _frames(2)
	# take every repair stop off the map (set-up), so no way on has one
	for col in c.RUN["map"]["cols"]:
		for n in col:
			if n["type"] in ["shipyard", "drydock"]: n["type"] = "event"
			if n.get("rw") is Dictionary and n["rw"].get("k") == "repair": n.erase("rw")
	await _refresh()
	rep = ui._look_ui.get("repair")
	var id := str(ui._routes[0]["id"])
	_row(id).mouse_entered.emit()
	await _frames(2)
	chart.overlay.queue_redraw()
	await _frames(2)
	_check(rep != null and rep.get_meta("warn") == true and ui._look_ui["repair_mark"].get_meta("mark") == &"warn" and ui._look_ui["repair_words"].text == Map3D.NO_REPAIR,
		"W the rail shows the kit's warning shape and No repair before boss")
	_check(rep != null and _flat(rep.tooltip_text).contains(UI.REPAIR_MORE) and rep.mouse_filter == Control.MOUSE_FILTER_PASS, "W the full sentence is its hover")
	_check(chart.warn_marks.has(id), "W the warning shape sits beside the stop on the map")
	_row(id).mouse_exited.emit()
	await _frames(2)
	var deeper := ""
	for nid in chart._reachable:
		var n = c.findNode(nid)
		if not ui._routes.any(func(r): return str(r["id"]) == str(nid)) and not c.jt(n.get("done")) and n["type"] != "boss": deeper = str(nid); break
	_check(deeper != "", "W a stop further on to point at")
	if deeper != "":
		chart._set_hot(deeper)
		chart._update_card()
		await _frames(2)
		var row: Control = chart.card_box.find_child("NoRepair", true, false)
		var words: Array = []
		_texts(chart.card_box, words)
		_check(row != null and row.find_child("Mark", true, false).get_meta("mark") == &"warn" and words.has(Map3D.NO_REPAIR) and not words.has(UI.REPAIR_MORE),
			"W the stop's tip card says No repair before boss with the warning shape, not the old sentence")
		var two_ways: Array = [
			{"name": "Safest", "st": {"fights": 2, "elites": 0, "repairs": 0, "shops": 0, "boons": 0, "refits": 0, "relics": 0, "worst_name": "Hard", "repair_before_boss": false}},
			{"name": "Richest", "st": {"fights": 3, "elites": 1, "repairs": 0, "shops": 0, "boons": 1, "refits": 1, "relics": 1, "worst_name": "Deadly", "repair_before_boss": false}},
		]
		Map3D.StopCard.fill(chart.card_box, ui, c.findNode(deeper), {"danger": {}, "ships": [], "next": false, "cut_off": false, "routes": two_ways, "no_repair": Map3D.NO_REPAIR})
		await _frames(1)
		var dedup_rows: Array = chart.card_box.find_children("NoRepair", "", true, false)
		var dedup_words: Array = []
		_texts(chart.card_box, dedup_words)
		_check(dedup_rows.size() == 1 and dedup_words.count(Map3D.NO_REPAIR) == 1
			and dedup_words.filter(func(w: String) -> bool: return w.contains(" way on: ")).size() == 2,
			"W two routes lacking repair before boss render exactly one NoRepair row (%d)" % dedup_rows.size())
		chart._card_key = ""
		chart._set_hot("")


# ---------------------------------------------------------------- S: 17 px, 4.5:1, no overlaps at 90 to 130 percent
static func _lum(col: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(col.r) + 0.7152 * f.call(col.g) + 0.0722 * f.call(col.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a); var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _overlaps(rects: Array) -> int:
	var n := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if (rects[i] as Rect2).grow(-1.0).intersects((rects[j] as Rect2).grow(-1.0)): n += 1
	return n


func _scales() -> void:
	for s in c.RUN["fleet"]: s["hp"] = floor(float(c.derive(s)["maxHp"]) * 0.3)   # the repair mark on the Ahead line
	# the busiest Hunter line (the arming jump, its delta and warning), then the busiest column (his strip is in it)
	for state in [["arming", float(c.HUNTER_CLOCK) - _mult(), false], ["strike", 1.0, true]]:
		_hunter(state[1], state[2])
		for scale: float in SCALES:
			await _scale_pass(scale, str(state[0]))
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	await _frames(6)


func _scale_pass(scale: float, state: String) -> void:
		UiScale.set_player(scale)
		ui._rescale()
		ui.render()
		await _frames(8)
		var tag := "%s %d%%" % [state, int(round(scale * 100.0))]
		var b := _row(ghost_id)
		if b != null: b.mouse_entered.emit()
		await _frames(3)
		var floor_px: int = ui.px(17)
		var labels: Array = ui._rail_host.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree() and l.text != "")
		var small := labels.filter(func(l): return l.get_theme_font_size("font_size") < floor_px)
		_check(labels.size() > 10 and small.is_empty(), tag + ": nothing on the column below 17 px " + str(small.map(func(l): return l.text)))
		var strip: Control = ui._rail_host.find_child("LookAhead", true, false)
		var lines: Array = strip.get_children().filter(func(x): return x is HBoxContainer)
		var his: Control = ui._rail_host.find_child("HunterStrip", true, false)
		var hunt_line: Control = ui._rail_host.find_child("LookHunt", true, false)
		_check(hunt_line != null and strip.find_child("LookRepair", true, false) != null and (hunt_line.get_parent() == strip) == (his == null),
			tag + ": the look-ahead shows its Ahead line with the repair mark, and the Hunter line (in his strip when it shows)")
		if hunt_line != null and hunt_line.get_parent() != strip: lines.append(hunt_line)
		var dim: Array = []
		for line in lines:
			var kids: Array = []
			for x in line.get_children(): kids.append_array(x.get_children() if x is HBoxContainer else [x])
			var parts: Array = kids.filter(func(x): return x.is_visible_in_tree() and (not (x is Label) or x.text != "") and (x is Label or x.get_meta("mark", &"") != &""))
			_check(_overlaps(parts.map(func(x): return x.get_global_rect())) == 0, tag + ": inside %s nothing overlaps" % line.name)
			for x in parts:
				if x is Label:
					var ink: Color = x.get_theme_color("font_color")
					if _contrast(ink, T3.colour(&"face")) < 4.5 or _contrast(ink, T3.colour(&"groove")) < 4.5: dim.append(x.text)
					if x.size.x + 0.5 < x.get_minimum_size().x and not x.clip_text: dim.append("cut: " + x.text)
				else:
					_check(x.size.x >= float(T3.px(T3.MARK_SIZE, ui.k)) - 0.5, tag + ": a %s mark keeps the 17 px glyph box" % str(x.get_meta("mark")))
		_check(dim.is_empty(), tag + ": the look-ahead words hold 4.5:1 on the frame and fit " + str(dim))
		var rb: Control = ui._rail_host.find_child("RouteBlock", true, false)
		var sc: Control = ui._rail_host.find_child("OrdersScroll", true, false)
		var jump: Control = ui._rail_host.find_child("JumpAction", true, false)
		var vp := Rect2(Vector2.ZERO, Vector2(1920, 1080))
		var shown_words: Array = rb.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return str(l.text))
		_check(not strip.is_visible_in_tree() and _overlaps([sc.get_global_rect(), jump.get_global_rect()]) == 0
			and not shown_words.any(func(t): return t == "Ahead" or t == "Met this sector" or t == Map3D.NO_REPAIR),
			tag + ": NEXT JUMP holds the routes and Jump only (R3: no Ahead, Met this sector or No repair before boss lines)")
		var boxes: Array = []
		for nm in ["SectorHeader", "FleetBlock", "HunterStrip", "RouteBlock"]:
			var n: Control = ui._rail_host.find_child(nm, true, false)
			if n != null and n.is_visible_in_tree():
				boxes.append(n.get_global_rect())
				_check(vp.grow(1.0).encloses(n.get_global_rect()), tag + ": %s stays on screen" % nm)
		_check(_overlaps(boxes) == 0, tag + ": the column's blocks do not overlap")
		var want: float = sc.get_child(0).get_combined_minimum_size().y
		if his != null and scale > 1.25:
			# With his strip at 130 percent the route list already scrolled before issue 4012 (215 of 240 px on this seed);
			# the Ahead line adds one line to that scroll. Every route stays reachable.
			_check(want > sc.size.y + 1.0 == sc.get_v_scroll_bar().visible, tag + ": with his strip the routes scroll when they must (%d of %d px)" % [want, sc.size.y])
		else:
			_check(want <= sc.size.y + 1.0, tag + ": every route row still fits (%d of %d px; look-ahead %d px)" % [want, sc.size.y, strip.size.y])
		var rows: Array = ui._rows.map(func(r): return (r["btn"] as Control).get_global_rect())
		_check(_overlaps(rows) == 0, tag + ": the route rows do not overlap")
		if b != null: b.mouse_exited.emit()
		await _frames(2)


# ---------------------------------------------------------------- G: no threaded hull loads headless (issue 4485)
func _headless_prefetch() -> void:
	var node := Node3D.new()
	var scene := PackedScene.new()
	scene.pack(node)
	node.free()
	var saved := ResourceSaver.save(scene, STUB)
	var tpl := str(c.RUN["fleet"][0]["tpl"])
	var manifest = SV._manifest
	SV._manifest = {"ships": {tpl: {"res": STUB}}}
	_check(DisplayServer.get_name() == "headless" and saved == OK and SV.hull_path({"tpl": tpl}) == STUB, "G headless, with a stub hull installed for %s" % tpl)
	ui.map3d._arrive(false)
	_check(ui.map3d._prefetched_fleet_scenes.is_empty() and SV._prefetched_loads.is_empty(),
		"G arriving headless starts no threaded hull load (%s, %s)" % [ui.map3d._prefetched_fleet_scenes, SV._prefetched_loads.keys()])
	ui.map3d._settle_arrival()
	ui.map3d._retire_fleet_prefetches()
	SV.drain_build()
	SV._manifest = manifest
	DirAccess.remove_absolute(ProjectSettings.globalize_path(STUB))


func _write_pref() -> void:
	var f = FileAccess.open(SCRATCH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"quality": "low", "fleet_hidden": false}))
	f.close()


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	print("MAP_WAVE2 fails=%d" % fails)
	quit(1 if fails else 0)
