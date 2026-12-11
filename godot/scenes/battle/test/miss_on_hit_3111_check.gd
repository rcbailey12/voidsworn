extends SceneTree
# Issue 3111 (Ryan, Dec 6 2026 playtest): "i had a weapon effect say miss when it hit and did damage" and "sometimes the
# longest and furthest ship is easiest and it's not always clear why".
#   1. The battle scene groups a volley's own events after its fire event (volley_end). An ignite callout before the first
#      hit, a shooter's rider callout ("+10% flank") or a system hit between two hits ended that group early, so the volley
#      played with no hits ("Miss") while its hits landed afterwards one by one. Real rules streams, then live fires.
#   2. A torpedo volley that misses but bursts (Spread Pattern) still damages the target: it reads "Near miss", and the
#      burst's own hits stay outside the volley.
#   3. The target hover's hit breakdown (rules hitWhy) adds up to the hit chance for every gun and target on many boards.
# A bot scan of 43 rules scenarios found 25 split volleys in 3084 before the fix, one with all its hits shown as a miss.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const HUD := preload("res://ui/battle/hud.gd")
const SFX := preload("res://audio/sfx.gd")
const LEDGER := preload("res://ui/battle/ledger.gd")


class TestBoard extends "res://render/board.gd":
	func _init() -> void:
		blocker_highlights = Node3D.new()
		add_child(blocker_highlights)

	func refresh() -> void:
		pass


class TestBattle extends BATTLE:
	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		_overlay()


var failures := 0


func _init() -> void:
	GUARD.arm(self, "miss_on_hit_3111_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok    ", message)


func _hits(evs: Array, i: int) -> int:
	var n := 0
	for g in evs.slice(i + 1, BATTLE.volley_end(evs, i)):
		if g["t"] == "hit" and not g.get("shield_short", false):
			n += 1
	return n


func _hit(by: String, tgt: String, hull := 9.0) -> Dictionary:
	return {"t": "hit", "unit": by, "target": tgt, "quad": 0, "section": "prow", "shield": 0.0, "hull": hull, "crit": false}


func _run() -> void:
	# 1. Event streams copied from the bot scan (rules scenarios s10, s5, s2), cut to the volley and what follows it.
	var fire_a := {"t": "fire", "unit": "x06", "target": "x018", "kind": "battery", "shots": [true, false, true, false], "quad": 0}
	var ignite := [fire_a, {"t": "float", "unit": "x018", "text": "Flank Inferno: ignited", "color": "#ff9f3a", "dy": -28},
		{"t": "burning", "unit": "x018"}, _hit("x06", "x018"), _hit("x06", "x018", 10.0),
		{"t": "section_down", "unit": "x018", "section": "prow"}, {"t": "float", "unit": "x018", "text": "Fore destroyed"},
		{"t": "log", "text": "Chorus drone-spawn: fore destroyed."}, {"t": "float", "unit": "x018", "text": "−19 hull"},
		{"t": "log", "text": "fires Sear battery: 19 hull."}, {"t": "activation", "unit": "x07", "side": "enemy"}]
	_check(_hits(ignite, 0) == 2, "an ignite callout before the first hit keeps both hits in the volley, no Miss (got %d)" % _hits(ignite, 0))
	var fire_b := {"t": "fire", "unit": "x012", "target": "x025", "kind": "battery", "shots": [true, true, true, false], "quad": 1}
	var rider := [fire_b, _hit("x012", "x025"), {"t": "float", "unit": "x012", "text": "+10% flank", "color": "#e8c66a", "dy": -52},
		_hit("x012", "x025", 11.0), _hit("x012", "x025"), {"t": "float", "unit": "x025", "text": "−29 hull"},
		{"t": "log", "text": "Black Anvil fires Sear battery at Hullbreaker gutship: 29 hull."}, {"t": "move", "unit": "x03", "path": []}]
	_check(_hits(rider, 0) == 3, "the shooter's rider callout between hits keeps all 3 hits in the volley (got %d)" % _hits(rider, 0))
	var fire_c := {"t": "fire", "unit": "x09", "target": "x05", "kind": "battery", "shots": [true, true], "quad": 2}
	var system := [fire_c, _hit("x09", "x05", 8.0), {"t": "section_down", "section": "eng", "unit": "x05"},
		{"t": "float", "unit": "x05", "text": "Engines destroyed"}, {"t": "log", "text": "Unpaid Debt: engines destroyed."},
		{"t": "system", "text": "Engines hit", "unit": "x05"}, _hit("x09", "x05", 5.0), {"t": "float", "unit": "x05", "text": "−13 hull"},
		{"t": "fire", "unit": "x09", "target": "x08", "kind": "battery", "shots": [true], "quad": 2}]
	_check(_hits(system, 0) == 2, "a system hit after a section loss keeps the second hit in the volley (got %d)" % _hits(system, 0))
	var fire_t := {"t": "fire", "unit": "x08", "target": "x012", "kind": "torp", "shots": [false], "quad": 3, "burst": true}
	var burst := [fire_t, {"t": "float", "unit": "x012", "text": "Near miss"}, {"t": "log", "text": "all shots miss."},
		{"t": "log", "text": "Cinder torpedo burst against Cordon destroyer, catching 2 ships."}, _hit("x08", "x012", 3.0),
		{"t": "float", "unit": "x012", "text": "Spread Pattern: −3"}]
	_check(_hits(burst, 0) == 0 and BATTLE.volley_end(burst, 0) == 1, "a torpedo burst after a miss is not taken into the missed volley (end %d)" % BATTLE.volley_end(burst, 0))
	var plain := [fire_c, _hit("x09", "x05"), _hit("x09", "x05"), {"t": "float", "unit": "x05", "text": "−18 hull"}, _hit("x02", "x05")]
	_check(BATTLE.volley_end(plain, 0) == 3, "a volley never takes more hits than its shots that landed (end %d)" % BATTLE.volley_end(plain, 0))

	# Live rules: a broadside that ignites on its first hit (the s10 stream above, made certain).
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		_done()
		return
	var R = api.R
	api.new_battle_scenario("s1", 3111)
	R.B["terrain"].clear()
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 2, "r": 6, "facing": 0, "dead": false, "braced": false}, true)
	foe.merge({"q": 5, "r": 6, "facing": 3}, true)
	foe["hp"] = 99999; foe["maxHp"] = 99999; foe["ev"] = 0; foe["armor"] = 0; foe["shp"] = 0; R.syncShields(foe); foe["st"].erase("fire")
	var w = R.mkWeapon("battery", "F", {}); w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0; w["shots"] = 3
	me["weapons"].append(w); me["aim"] = 300; me["fx"]["igniteCh"] = 1.0
	R.events_on = true; R.events.clear()
	R.fireWeapon(me, me["weapons"].size() - 1, foe)
	var evs: Array = R.events.duplicate()
	var fi := _first_fire(evs)
	var types := evs.map(func(x): return x["t"])
	var ign := fi >= 0 and str(evs[fi + 1].get("text", "")).contains("ignited")
	_check(fi >= 0 and ign and _hits(evs, fi) == 3, "a live broadside that ignites on hit 1 plays all 3 hits in its volley (ignite first %s, hits %d, events %s)" % [str(ign), _hits(evs, fi) if fi >= 0 else -1, str(evs) if not ign else str(types)])
	me["fx"].erase("igniteCh")

	# Live rules: a torpedo that misses and bursts reads "Near miss" in the rules and the battle scene alike.
	foe["st"].erase("fire")
	var tw = R.mkWeapon("torp", "F", {}); tw["fired"] = false; tw["cdLeft"] = 0; tw["off"] = 0; tw["shots"] = 1
	me["weapons"].append(tw); me["aim"] = -500; me["fx"]["spread"] = 0.5
	R.events.clear()
	R.fireWeapon(me, me["weapons"].size() - 1, foe)
	evs = R.events.duplicate()
	fi = _first_fire(evs)
	var near := evs.filter(func(x): return x["t"] == "float" and x.get("text") == "Near miss").size()
	var plain_miss := evs.filter(func(x): return x["t"] == "float" and x.get("text") == "Miss").size()
	var burst_hit := evs.filter(func(x): return x["t"] == "hit" and str(x.get("target")) == str(foe["id"])).size()
	_check(fi >= 0 and evs[fi].get("burst", false) and near == 1 and plain_miss == 0 and burst_hit == 1,
		"a missed torpedo that bursts on its target says Near miss, not Miss (burst %s, near %d, miss %d, burst hits %d)" % [str(evs[fi].get("burst") if fi >= 0 else null), near, plain_miss, burst_hit])
	me["fx"].erase("spread")
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	_check(src.contains('"Near miss" if e.get("burst", false) else "Miss"'), "the battle scene's own volley label reads the burst flag")

	# 3. The hover breakdown adds up to the hit chance, for every ready gun at every enemy on 12 boards.
	var pairs := 0
	var bad := []
	var texts_bad := []
	for sc in ["s1", "s2", "s3", "s5", "s8", "s10", "s12", "s17", "s23", "s29", "s33", "s40"]:
		api.new_battle_scenario(sc, 3111)
		R = api.R
		for u in R.alive("player"):
			for x in R.alive("enemy"):
				for wpn in u["weapons"]:
					if wpn["k"] == "flak":
						continue
					var hc: float = R.hitChance(u, wpn, x)
					var sum := 0.0
					for p in R.hitWhy(u, wpn, x):
						sum += float(p["v"])
					pairs += 1
					if absf(sum - hc) > 0.5 and bad.size() < 5:
						bad.append("%s %s>%s %s: parts %.1f, hit %.1f" % [sc, u["name"], x["name"], wpn["id"], sum, hc])
					var tsum := _text_sum(R.hitWhyText(u, wpn, x))
					if tsum != int(hc) and texts_bad.size() < 5:
						texts_bad.append("%s %s: %s" % [sc, wpn["id"], R.hitWhyText(u, wpn, x)])
	_check(pairs > 200 and bad.is_empty(), "the hover breakdown adds up to the hit chance for %d gun and target pairs %s" % [pairs, str(bad)])
	_check(texts_bad.is_empty(), "the hover text's whole numbers add up to the chance it shows, for every pair %s" % str(texts_bad))

	# A worked example in the words the hover uses: a torpedo at a still frigate in a nebula.
	api.new_battle_scenario("s1", 3111)
	R = api.R
	R.B["terrain"].clear()
	var sh: Dictionary = R.alive("player")[0]
	var tg: Dictionary = R.alive("enemy")[0]
	sh.merge({"q": 2, "r": 6, "facing": 0, "aim": 0, "hexMoved": 0}, true)
	tg.merge({"q": 6, "r": 6, "facing": 3, "ev": 20, "evBuff": 0, "hexMoved": 0, "cls": "Frigate", "isSq": false}, true)
	R.B["terrain"][R.hkey(6, 6)] = "neb"
	var tq = R.mkWeapon("torp", "F", {})
	var txt: String = R.hitWhyText(sh, tq, tg)
	print("      example: ", txt)
	# Artoo on PR 3132 (d50d507a): fractional parts. Aim 1.4 and evasion 0.3 over 20 (torpedo: 0.6) show as whole numbers that add up.
	sh["aim"] = 1.4; tg["evBuff"] = 0.3
	var frac: String = R.hitWhyText(sh, tq, tg)
	print("      fractional: ", frac)
	_check(_text_sum(frac) == int(R.hitChance(sh, tq, tg)), "fractional parts still add up on screen (%s)" % frac)
	# Artoo on PR 3132 (33cb6861): the sure-hit lance against a fleet on Surge names no 95 and shows the Surge cut.
	sh["aim"] = 0; tg["evBuff"] = 0
	var lw = R.mkWeapon("lance", "F", {})
	sh["fx"]["lanceSure"] = 1
	R.B["cmdE"] = {"id": "surge", "round": R.B["round"]}
	var stxt: String = R.hitWhyText(sh, lw, tg)
	print("      sure lance on surge: ", stxt)
	_check(R.hitChance(sh, lw, tg) == 75.0 and not stxt.contains("95") and stxt.contains("Surge -20") and stxt.ends_with("= 75%") and _text_sum(stxt) == 75,
		"the sure-hit lance against a Surge fleet reads 75%% with the Surge cut named (%s)" % stxt)
	R.B.erase("cmdE"); sh["fx"].erase("lanceSure")
	_check(txt.contains("Target evasion (frigate, x1.5 against this weapon) -30") and txt.contains("Distance 4 hexes -6") and txt.contains("Target in nebula -15") and txt.contains("Target has not moved +10"),
		"the example names distance, evasion (x1.5 for torpedoes, R560), nebula and a still target in plain words")
	# run 2 (Ryan's station shot + Artoo blockers on PR 3161): station area nodes, alpha transparency, and shared planned pose
	_check_station_and_planned_pose()
	_done()


# Artoo Blocker 2 on PR 3161; Ryan Dec 11 polish: inspect the actual blocker_highlights mesh and material nodes rendered
# by board.show_blockers (softened burnt-orange alpha/width hierarchy, zero depth writes, priority order).
func _inspect_highlights(root_node: Node3D) -> Dictionary:
	var stats := {
		"total": 0, "on_line": 0, "faint_area": 0, "other": 0, "bad_segments": 0,
		"line_alpha": -1.0, "area_alpha": -1.0, "line_width": -1.0, "area_width": -1.0,
		"line_priority": -999, "area_priority": 999, "hue_ok": true,
	}
	if not is_instance_valid(root_node):
		return stats
	var base_rgb := Vector3(-1.0, -1.0, -1.0)
	for child in root_node.get_children():
		stats["total"] += 1
		var segs := child.get_children()
		if segs.size() != 6:
			stats["other"] += 1
			stats["bad_segments"] += absi(6 - segs.size())
			continue
		var line_ok := true
		var faint_ok := true
		var seg_alpha := -1.0
		var seg_width := -1.0
		var seg_prio := 0
		for seg in segs:
			if not (seg is MeshInstance3D):
				line_ok = false; faint_ok = false; stats["bad_segments"] += 1; continue
			var mi := seg as MeshInstance3D
			var box := mi.mesh as BoxMesh
			var mat := mi.material_override as StandardMaterial3D
			if box == null or mat == null or not mat.emission_enabled or mat.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED or mat.no_depth_test:
				line_ok = false; faint_ok = false; stats["bad_segments"] += 1; continue
			var c: Color = mat.albedo_color
			var rgb := Vector3(c.r, c.g, c.b)
			if base_rgb.x < 0.0:
				base_rgb = rgb
			elif not base_rgb.is_equal_approx(rgb):
				stats["hue_ok"] = false
			if not (c.r <= 0.85 and c.r >= 0.55 and c.r > c.g and c.g > c.b and c.b >= 0.0):
				stats["hue_ok"] = false
			var alpha_clean := mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and mat.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
			var is_line := alpha_clean and c.a >= 0.65 and c.a <= 0.85 and absf(box.size.x - 0.56) < 0.02 and mat.render_priority >= 1
			var is_faint := alpha_clean and c.a >= 0.18 and c.a <= 0.35 and absf(box.size.x - 0.34) < 0.02 and mat.render_priority == 0
			if not is_line: line_ok = false
			if not is_faint: faint_ok = false
			seg_alpha = c.a
			seg_width = box.size.x
			seg_prio = mat.render_priority
		if line_ok:
			stats["on_line"] += 1
			stats["line_alpha"] = seg_alpha
			stats["line_width"] = seg_width
			stats["line_priority"] = seg_prio if stats["line_priority"] == -999 else mini(stats["line_priority"], seg_prio)
		elif faint_ok:
			stats["faint_area"] += 1
			stats["area_alpha"] = seg_alpha
			stats["area_width"] = seg_width
			stats["area_priority"] = seg_prio if stats["area_priority"] == 999 else maxi(stats["area_priority"], seg_prio)
		else:
			stats["other"] += 1
	return stats


func _make_test_battle(sapi: API, sid: String) -> TestBattle:
	var tb := TestBattle.new()
	tb.api = sapi
	tb.TBL = tb._api_tables()
	tb.V = sapi.view()
	tb._index_view()
	tb.sel = sid
	tb.danger_on = false
	tb.hud = HUD.new()
	tb.sfx = SFX.new()
	tb.board = TestBoard.new()
	tb.cam = BATTLE.CamRig.new()
	tb.arrow = MeshInstance3D.new()
	tb.path_line = MeshInstance3D.new()
	tb.path_dots = MultiMeshInstance3D.new()
	tb.path_dots.multimesh = MultiMesh.new()
	for node in [tb.hud, tb.board, tb.cam, tb.arrow, tb.path_line, tb.path_dots]:
		tb.add_child(node)
	var view := BATTLE.ShipView.new()
	tb.views[sid] = view
	tb.add_child(view)
	root.add_child(tb)
	return tb


func _check_station_and_planned_pose() -> void:
	var sapi := API.new()
	sapi.load_rules()
	sapi.new_battle_scenario("s983_station_plain", 98322)
	var SR = sapi.R
	var c: Dictionary = SR.TERRAIN_META["station"]
	var cq := int(c.q); var cr := int(c.r)
	var players: Array = SR.alive("player").filter(func(x): return not SR.jt(x.get("isSq")))
	var foes: Array = SR.alive("enemy").filter(func(x): return not SR.jt(x.get("isSq")))
	var shooter: Dictionary = players[0]
	var foe: Dictionary = foes[0]
	# Move other units out of the way so reach and line-of-sight checks stay deterministic.
	for j in range(1, players.size()):
		players[j].merge({"q": cq - 7, "r": cr + 4 + j, "facing": 0, "hexMoved": 0}, true)
	for j in range(1, foes.size()):
		foes[j].merge({"q": cq + 6, "r": cr + 3 + j, "facing": 3, "hexMoved": 0}, true)
	shooter.merge({"q": cq - 4, "r": cr + 3, "facing": 0, "hexMoved": 0, "activated": false, "braced": false}, true)
	foe.merge({"q": cq + 2, "r": cr - 1, "facing": 3, "hexMoved": 0}, true)
	var sid := str(shooter["id"])
	var tid := str(foe["id"])
	var lb: Array = sapi.line_blockers(shooter, foe)
	var area: Array = sapi.blocker_area(lb)
	_check(lb.size() == 4 and lb.all(func(h): return str(h.kind) == "station") and area.size() == 19,
		"a shot past the station names the station and outlines its whole 19-hex body (%d on the line, %d outlined)" % [lb.size(), area.size()])

	var tb := _make_test_battle(sapi, sid)
	tb.hover = Vector2i(int(foe["q"]), int(foe["r"]))
	tb._overlay()
	var hl := _inspect_highlights(tb.board.blocker_highlights)
	_check(hl["total"] == 19 and hl["on_line"] == 4 and hl["faint_area"] == 15 and hl["other"] == 0 and hl["bad_segments"] == 0 and hl["line_alpha"] > hl["area_alpha"] and hl["line_width"] > hl["area_width"] and hl["line_priority"] > hl["area_priority"] and hl["hue_ok"],
		"blocker_highlights renders 4 softened burnt-orange line rims and 15 subtle area rims (total=%d on_line=%d faint=%d other=%d bad_segs=%d line_a=%.2f area_a=%.2f line_w=%.2f area_w=%.2f prio=%d>%d hue_ok=%s)" % [
			hl["total"], hl["on_line"], hl["faint_area"], hl["other"], hl["bad_segments"],
			hl["line_alpha"], hl["area_alpha"], hl["line_width"], hl["area_width"],
			hl["line_priority"], hl["area_priority"], str(hl["hue_ok"])])
	var blocked_tip := tb._attack_tip(tid)
	_check(blocked_tip.contains("Blocked by the marked station.") and blocked_tip.contains("whole outlined area"),
		"unplanned blocked hover names the station and its whole outlined area")

	# Artoo Blocker 1a: blocked -> clear planned move WITHOUT moving the ship.
	# Ensure the shooter can reach a hex that clears the station, then plan it without calling api.move.
	shooter["mp"] = 8
	tb.V = sapi.view(); tb._v_rev += 1; tb._index_view()
	var clear_st = null
	var clear_bearing_st = null
	for st in sapi.reach(sid):
		var sv = SR.stateView(shooter, st)
		if SR.los(sv, foe):
			if clear_st == null: clear_st = st
			for wpn in shooter["weapons"]:
				if wpn["k"] != "flak" and SR.canFire(sv, wpn, foe):
					clear_bearing_st = st
					break
			if clear_bearing_st != null:
				break
	if clear_bearing_st != null:
		clear_st = clear_bearing_st
	var orig_q := int(shooter["q"]); var orig_r := int(shooter["r"])
	_check(clear_st != null, "found a reachable clear hex for blocked -> clear planned move")
	if clear_st != null:
		tb.plan = clear_st
		tb._overlay()
		var hl_clear := _inspect_highlights(tb.board.blocker_highlights)
		var tip_clear := tb._attack_tip(tid)
		var info_clear := tb._target_info()
		_check(int(shooter["q"]) == orig_q and int(shooter["r"]) == orig_r, "blocked -> clear test did not move the ship")
		_check(tb._shot_blockers(tb.VU[tid]).is_empty() and hl_clear["total"] == 0,
			"blocked -> clear planned move clears board blocker highlights (nodes=%d)" % hl_clear["total"])
		_check(not tip_clear.contains("Blocked by"), "blocked -> clear planned move removes blocker text from tooltip")
		if clear_bearing_st != null:
			_check(int(info_clear.get("bearing", 0)) > 0 and tb.plate_odds.has(tid) and int(tb.plate_odds[tid]) == int(info_clear.get("hit", -1)),
				"blocked -> clear planned move agrees across target info and marker odds (%s vs %s)" % [str(tb.plate_odds.get(tid, -1)), str(info_clear.get("hit", -1))])
		tb._clear_overlay()
		_check(tb.plate_odds.is_empty(), "_clear_overlay clears stale marker hit odds when planning ends")

	# Artoo Blocker 1b: clear -> blocked planned move WITHOUT moving the ship.
	# Stand at the clear hex first, confirm clear, then plan a move back into the station's shadow.
	tb.plan = null
	if clear_st != null:
		shooter.merge({"q": int(clear_st["q"]), "r": int(clear_st["r"]), "facing": int(clear_st["f"]), "hexMoved": 0}, true)
		tb.V = sapi.view(); tb._v_rev += 1; tb._index_view()
		tb.hover = Vector2i(int(foe["q"]), int(foe["r"]))
		tb._overlay()
		var hl_start := _inspect_highlights(tb.board.blocker_highlights)
		var tip_start := tb._attack_tip(tid)
		_check(tb._shot_blockers(tb.VU[tid]).is_empty() and hl_start["total"] == 0 and not tip_start.contains("Blocked by"),
			"clear -> blocked starts clear with no outlines or blocker text")
		var shadow_st = null
		for st in sapi.reach(sid):
			var sv = SR.stateView(shooter, st)
			var bl: Array = sapi.line_blockers(sv, foe)
			if not bl.is_empty() and bl.all(func(h): return str(h.kind) == "station"):
				shadow_st = st
				break
		var start_q := int(shooter["q"]); var start_r := int(shooter["r"])
		_check(shadow_st != null, "found a reachable station-shadow hex for clear -> blocked planned move")
		if shadow_st != null:
			tb.plan = shadow_st
			tb._overlay()
			var lb_shadow: Array = tb._shot_blockers(tb.VU[tid])
			var hl_shadow := _inspect_highlights(tb.board.blocker_highlights)
			var tip_shadow := tb._attack_tip(tid)
			var info_shadow := tb._target_info()
			_check(int(shooter["q"]) == start_q and int(shooter["r"]) == start_r, "clear -> blocked test did not move the ship")
			_check(not lb_shadow.is_empty() and hl_shadow["total"] == 19 and hl_shadow["on_line"] == lb_shadow.size() and hl_shadow["faint_area"] == 19 - lb_shadow.size() and hl_shadow["other"] == 0 and hl_shadow["bad_segments"] == 0 and hl_shadow["line_alpha"] > hl_shadow["area_alpha"] and hl_shadow["line_width"] > hl_shadow["area_width"] and hl_shadow["line_priority"] > hl_shadow["area_priority"] and hl_shadow["hue_ok"],
				"clear -> blocked planned move outlines the station body subtly and on-line hexes more strongly (line=%d total=%d on_line=%d faint=%d)" % [
					lb_shadow.size(), hl_shadow["total"], hl_shadow["on_line"], hl_shadow["faint_area"]])
			_check(tip_shadow.contains("Blocked by the marked station.") and tip_shadow.contains("whole outlined area"),
				"clear -> blocked planned move never skips blocker text in the tooltip")
			_check(str(info_shadow.get("line", "")).contains("Blocked by the marked station."),
				"clear -> blocked planned move reports the station blocker in target info")

	# Artoo Blocker 1c: two-hex ship planned facing + both occupied hexes.
	# Find a stern hex (q, r) where one facing puts both stern and bow in the station's shadow while another facing
	# puts the bow hex clear of the station, verifying outlines and tooltip follow the planned facing and 2-hex footprint.
	tb.plan = null
	shooter["cls"] = "Dreadnought"
	shooter.merge({"q": cq - 4, "r": cr + 3, "facing": 0, "hexMoved": 0}, true)
	tb.V = sapi.view(); tb._v_rev += 1; tb._index_view()
	var split_q := 0; var split_r := 0; var f_blocked := -1; var f_clear := -1
	for dq in range(-5, 6):
		for dr in range(-5, 6):
			var pq := cq + dq; var pr := cr + dr
			if not SR.onBoard(pq, pr) or SR.sightBlocked(pq, pr) or (pq == int(foe["q"]) and pr == int(foe["r"])):
				continue
			var fb := -1; var fc := -1
			for fc_try in 6:
				var foot: Array = SR.footAt(pq, pr, fc_try)
				var bow: Dictionary = foot[1]
				if not SR.onBoard(int(bow["q"]), int(bow["r"])) or SR.sightBlocked(int(bow["q"]), int(bow["r"])):
					continue
				if int(bow["q"]) == int(foe["q"]) and int(bow["r"]) == int(foe["r"]):
					continue
				var pose: Dictionary = SR.stateView(shooter, {"q": pq, "r": pr, "f": fc_try})
				var bl2: Array = sapi.line_blockers(pose, foe)
				if bl2.is_empty():
					if fc < 0: fc = fc_try
				elif bl2.all(func(h): return str(h.kind) == "station"):
					if fb < 0: fb = fc_try
			if fb >= 0 and fc >= 0:
				split_q = pq; split_r = pr; f_blocked = fb; f_clear = fc
				break
		if f_blocked >= 0:
			break
	_check(SR.hx2(shooter) and f_blocked >= 0 and f_clear >= 0,
		"found a 2-hex station-edge pose where planned facing flips LOS (hex=%d,%d blocked_f=%d clear_f=%d)" % [split_q, split_r, f_blocked, f_clear])
	if f_blocked >= 0 and f_clear >= 0:
		var q0 := int(shooter["q"]); var r0 := int(shooter["r"]); var f0 := int(shooter["facing"])
		tb.plan = {"q": split_q, "r": split_r, "f": f_blocked, "path": []}
		tb._overlay()
		var lb_fb: Array = tb._shot_blockers(tb.VU[tid])
		var hl_fb := _inspect_highlights(tb.board.blocker_highlights)
		var tip_fb := tb._attack_tip(tid)
		tb.plan = {"q": split_q, "r": split_r, "f": f_clear, "path": []}
		tb._overlay()
		var lb_fc: Array = tb._shot_blockers(tb.VU[tid])
		var hl_fc := _inspect_highlights(tb.board.blocker_highlights)
		var tip_fc := tb._attack_tip(tid)
		_check(int(shooter["q"]) == q0 and int(shooter["r"]) == r0 and int(shooter["facing"]) == f0,
			"2-hex planned facing test did not move or turn the ship")
		_check(not lb_fb.is_empty() and hl_fb["total"] == 19 and hl_fb["on_line"] == lb_fb.size() and hl_fb["faint_area"] == 19 - lb_fb.size() and hl_fb["other"] == 0 and hl_fb["bad_segments"] == 0 and hl_fb["line_alpha"] > hl_fb["area_alpha"] and hl_fb["line_width"] > hl_fb["area_width"] and hl_fb["line_priority"] > hl_fb["area_priority"] and hl_fb["hue_ok"] and tip_fb.contains("Blocked by the marked station."),
			"2-hex ship planned facing in station shadow outlines station and names blocker in tooltip")
		_check(lb_fc.is_empty() and hl_fc["total"] == 0 and not tip_fc.contains("Blocked by"),
			"2-hex ship planned facing with bow hex clear clears outlines and tooltip blocker text")

	# Ledger odds_text / odds_tip sanity for multi-gun firing summary consistency.
	var multi := {"hit": 65, "hit_lo": 46, "bearing": 2, "gun": "Sear turret", "per_gun": [["Cinder torpedo", 46], ["Sear turret", 65]]}
	_check(LEDGER.odds_text(multi) == "46-65%" and LEDGER.odds_tip(multi).contains("Cinder torpedo 46%") and LEDGER.odds_tip(multi).contains("Sear turret 65%"),
		"Ledger firing summary formats multi-gun odds range and per-gun tip")

	tb.sfx.free()
	tb.free()


# the whole numbers in a breakdown line before " = N%", added up
func _text_sum(txt: String) -> int:
	var body := txt.substr(0, txt.rfind(" = "))
	var sum := 0
	for bit in body.split(", "):
		var words := bit.split(" ")
		sum += int(words[words.size() - 1])
	return sum


func _first_fire(evs: Array) -> int:
	for i in evs.size():
		if evs[i]["t"] == "fire":
			return i
	return -1


func _done() -> void:
	print("miss_on_hit_3111_check: %s" % ("PASS" if failures == 0 else "%d FAIL" % failures))
	quit(1 if failures > 0 else 0)
