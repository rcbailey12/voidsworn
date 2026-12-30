extends SceneTree
## Ready-to-drop headless Godot 4.7.2 check: Hunter ambush chains, MapIntel.path_stats once-per-route
## ambush consumption (#5157), Map3D confirmed vs possible/met/dead/cleared/boss-join proxy gating (#5154),
## and Sector 3 Hunter rematch / defeat transitions.
## Drop-in target: res://ui/campaign/test/hunter_ambush_chains_ready_check.gd
## Run (once dropped into godot/ui/campaign/test/):
##   godot --headless --path godot --script res://ui/campaign/test/hunter_ambush_chains_ready_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const View := preload("res://campaign/campaign_view.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SCRATCH_PREFS := "user://hunter_ambush_chains_ready_prefs.json"

var fails: int = 0
var passed: int = 0


func _init() -> void:
	UI.prefs_path = SCRATCH_PREFS
	GUARD.arm(self, "hunter_ambush_chains_ready_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		passed += 1
		print("PASS: " + msg)
	else:
		fails += 1
		print("FAIL: " + msg)


func _frames(count: int = 3) -> void:
	for _i: int in range(count):
		await process_frame


func _new_campaign(seed_val: int) -> Variant:
	var c: Variant = Campaign.new()
	var err: String = str(c.load_tables())
	_check(err == "", "campaign load_tables() succeeds (%s)" % err)
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.arcs_on = false
	c.rng.rnd_seed(seed_val)
	return c


func _snap(c: Variant) -> String:
	return str(c.save_text()) + "|" + JSON.stringify(c._enc(c.RUN)) + "|" + str(c.rng.rng_s) + "|" + str(c.UID)


func _set_hunter(c: Variant, clock: float, strike: bool, met: float = 0.0, dead: bool = false, revived: bool = false) -> Dictionary:
	var h: Dictionary = c.ensureHunter() as Dictionary
	h["met"] = met
	h["dead"] = dead
	h["revived"] = revived
	c.RUN["hunterClock"] = clock
	c.RUN["hunterStrike"] = strike
	return h


func _set_synthetic_map(c: Variant, col_types: Array, edges: Array, ambush_val: Variant, pos_id: String = "1-0") -> void:
	var cols: Array = []
	for ci: int in range(col_types.size()):
		var col: Array = []
		var types_in_col: Array = col_types[ci] as Array
		var row_count: int = types_in_col.size()
		for ri: int in range(row_count):
			col.append({
				"id": "%d-%d" % [ci, ri],
				"col": ci,
				"row": ri,
				"n": row_count,
				"y": (float(ri) + 0.5) / float(row_count),
				"type": str(types_in_col[ri]),
				"done": false,
			})
		cols.append(col)
	var cur_map: Dictionary = c.RUN["map"] as Dictionary
	c.RUN["map"] = {
		"fac": str(cur_map.get("fac", "meridian")),
		"cols": cols,
		"edges": edges.duplicate(true),
	}
	c.RUN["pos"] = pos_id
	if ambush_val == null:
		c.RUN.erase("ambush")
	else:
		c.RUN["ambush"] = ambush_val


func _inc_danger(st: Dictionary, idx: int) -> float:
	var running: Array = st.get("running", []) as Array
	var cur_row: Dictionary = running[idx] as Dictionary
	var prev: float = 0.0
	if idx > 0:
		var prev_row: Dictionary = running[idx - 1] as Dictionary
		prev = float(prev_row.get("danger", 0.0))
	return float(cur_row.get("danger", 0.0)) - prev


func _stops_of(c: Variant) -> Array:
	var out: Array = []
	var cols: Array = (c.RUN["map"] as Dictionary)["cols"] as Array
	for col_v: Variant in cols:
		var col: Array = col_v as Array
		out.append_array(col)
	return out


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	_check_ambush_path_stats_chains()
	_check_live_ambush_retreat_rearm()
	await _check_map3d_proxy_gating()
	_check_sector3_rematch_and_defeat()
	var global_scratch: String = ProjectSettings.globalize_path(SCRATCH_PREFS)
	if FileAccess.file_exists(SCRATCH_PREFS):
		var _rm_err: Error = DirAccess.remove_absolute(global_scratch)
	StaticCaches.clear_all()
	print("hunter_ambush_chains_ready_check: %s (%d passed, %d failed)" % [
		"PASS" if fails == 0 else "FAIL", passed, fails
	])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 1. MapIntel.path_stats ambush consumption (#5157)
func _check_ambush_path_stats_chains() -> void:
	var c: Variant = _new_campaign(5157)
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 2
	c.RUN["heat"] = []
	c.RUN["eventQueue"] = []
	c.RUN.erase("teachingGate")
	var intel: Variant = MapIntel.new(c)
	intel.ai_level = "standard"

	var lin_edges: Array = [["0-0", "1-0"], ["1-0", "2-0"], ["2-0", "3-0"], ["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"]]
	var fork_edges: Array = [
		["0-0", "1-0"], ["1-0", "2-0"], ["1-0", "2-1"], ["1-0", "2-2"],
		["2-0", "3-0"], ["2-1", "3-0"], ["2-2", "3-0"],
		["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"],
	]
	var base_cols: Array = [["shipyard"], ["battle"], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	var elite_first_cols: Array = [["shipyard"], ["battle"], ["elite"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	var fork_cols: Array = [["shipyard"], ["battle"], ["battle", "event", "drydock"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]

	# 1a. Baseline ratios with Hunter already met in Sector 2 and ambush clear.
	var _h_met: Dictionary = _set_hunter(c, 0.0, false, 2.0)
	_set_synthetic_map(c, base_cols, lin_edges, false, "1-0")
	var b2: float = float((intel.danger(c.findNode("2-0") as Dictionary) as Dictionary).get("ratio", 0.0))
	var b3: float = float((intel.danger(c.findNode("3-0") as Dictionary) as Dictionary).get("ratio", 0.0))
	_check(b2 > 0.0 and b3 > 0.0, "5157 baseline Sector 2 patrols produce positive danger ratios")

	# Clear ambush (false and absent) never promotes.
	for clear_v: Variant in [false, null]:
		_set_synthetic_map(c, base_cols, lin_edges, clear_v, "1-0")
		var s0: String = _snap(c)
		var st_c: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
		_check(
			_snap(c) == s0
			and int(st_c.get("fights", -1)) == 2
			and int(st_c.get("elites", -1)) == 0
			and int(st_c.get("relics", -1)) == 0
			and int(st_c.get("value", -1)) == 0
			and is_equal_approx(_inc_danger(st_c, 0), b2)
			and is_equal_approx(_inc_danger(st_c, 1), b3),
			"5157 clear ambush (%s): prices B2 then B3 with 0 elites and zero mutation" % str(clear_v)
		)

	# 1b. Armed ambush promotes ONLY the first unfinished ordinary battle (1.3125 * B2), leaving B3 ordinary.
	_set_synthetic_map(c, base_cols, lin_edges, true, "1-0")
	var s1: String = _snap(c)
	var st_arm1: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
	var st_arm2: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
	_check(
		_snap(c) == s1 and st_arm1 == st_arm2 and bool(c.RUN.get("ambush", false))
		and int(st_arm1.get("fights", -1)) == 2
		and int(st_arm1.get("elites", -1)) == 1
		and int(st_arm1.get("relics", -1)) == 1
		and int(st_arm1.get("value", -1)) == 4
		and is_equal_approx(_inc_danger(st_arm1, 0), 1.3125 * b2)
		and is_equal_approx(_inc_danger(st_arm1, 1), b3),
		"5157 armed ambush: promotes 2-0 once (1.3125*B2), leaves 3-0 at B3, keeps live ambush armed"
	)

	# 1c. Done battle at 2-0 does NOT consume pending ambush; ambush shifts to 3-0.
	var n20: Dictionary = c.findNode("2-0") as Dictionary
	n20["done"] = true
	var st_done_prefix: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
	_check(
		int(st_done_prefix.get("fights", -1)) == 2
		and int(st_done_prefix.get("elites", -1)) == 1
		and is_equal_approx(_inc_danger(st_done_prefix, 0), b2)
		and is_equal_approx(_inc_danger(st_done_prefix, 1), 1.3125 * b3),
		"5157 done patrol prefix: skips done 2-0 and consumes pending ambush on unfinished 3-0"
	)
	n20["done"] = false

	# 1d. Forked siblings sharing 3-0 (ordinary vs event vs drydock) are order-independent.
	_set_synthetic_map(c, fork_cols, fork_edges, true, "1-0")
	var p_ord: Array = ["2-0", "3-0", "4-0", "5-0", "6-0"]
	var p_ev: Array = ["2-1", "3-0", "4-0", "5-0", "6-0"]
	var p_dock: Array = ["2-2", "3-0", "4-0", "5-0", "6-0"]
	var s_fork: String = _snap(c)
	var r_ord_a: Dictionary = intel.path_stats(p_ord) as Dictionary
	var r_ev_a: Dictionary = intel.path_stats(p_ev) as Dictionary
	var r_dock_a: Dictionary = intel.path_stats(p_dock) as Dictionary
	var r_dock_b: Dictionary = intel.path_stats(p_dock) as Dictionary
	var r_ev_b: Dictionary = intel.path_stats(p_ev) as Dictionary
	var r_ord_b: Dictionary = intel.path_stats(p_ord) as Dictionary
	_check(
		_snap(c) == s_fork and r_ord_a == r_ord_b and r_ev_a == r_ev_b and r_dock_a == r_dock_b
		and is_equal_approx(_inc_danger(r_ord_a, 0), 1.3125 * b2) and is_equal_approx(_inc_danger(r_ord_a, 1), b3)
		and is_zero_approx(_inc_danger(r_ev_a, 0)) and is_equal_approx(_inc_danger(r_ev_a, 1), 1.3125 * b3)
		and is_zero_approx(_inc_danger(r_dock_a, 0)) and is_equal_approx(_inc_danger(r_dock_a, 1), 1.3125 * b3),
		"5157 forked siblings: order-independent, ordinary spends at 2-0 while event/drydock spend at shared 3-0"
	)

	# 1e. Native Elite preserves pending ambush for the subsequent ordinary patrol.
	_set_synthetic_map(c, elite_first_cols, lin_edges, true, "1-0")
	var st_el: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
	_check(
		int(st_el.get("fights", -1)) == 2 and int(st_el.get("elites", -1)) == 2 and int(st_el.get("relics", -1)) == 2
		and is_equal_approx(_inc_danger(st_el, 0), 1.3125 * b2)
		and is_equal_approx(_inc_danger(st_el, 1), 1.3125 * b3),
		"5157 native Elite -> ordinary: preserves ambush so both 2-0 and 3-0 are Elite"
	)

	# 1f. Early Hunter strike owns 2-0 and preserves ambush for 3-0 (no Hunter bleed onto 3-0).
	_set_synthetic_map(c, base_cols, lin_edges, true, "1-0")
	var _h_strk: Dictionary = _set_hunter(c, 1.0, true, 1.0)
	var h2: float = float((intel._danger(c.findNode("2-0") as Dictionary, true) as Dictionary).get("ratio", 0.0))
	var h3: float = float((intel._danger(c.findNode("3-0") as Dictionary, true) as Dictionary).get("ratio", 0.0))
	var st_hs: Dictionary = intel.path_stats(["2-0", "3-0"]) as Dictionary
	_check(
		int(st_hs.get("fights", -1)) == 2 and int(st_hs.get("elites", -1)) == 2 and int(st_hs.get("relics", -1)) == 2
		and h2 > 1.3125 * b2
		and is_equal_approx(_inc_danger(st_hs, 0), h2)
		and is_equal_approx(_inc_danger(st_hs, 1), 1.3125 * b3)
		and _inc_danger(st_hs, 1) < h3,
		"5157 early Hunter strike -> ordinary: Hunter owns 2-0, ambush owns 3-0 without Hunter modifiers"
	)

	# 1g. Multi-step chain: ambush on 1-0 arms Hunter clock -> Hunter strike on 2-0 -> plain patrol on 3-0.
	var chain_cols: Array = [["shipyard"], ["battle"], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	_set_synthetic_map(c, chain_cols, lin_edges, true, "0-0")
	var mult: float = float(c.or_(c.hunterBeh(c.hunterRead()).get("clock"), 1))
	var _h_arm: Dictionary = _set_hunter(c, float(c.HUNTER_CLOCK) - mult, false, 1.0)
	var b1: float = float((intel._danger(c.findNode("1-0") as Dictionary, false, "battle") as Dictionary).get("ratio", 0.0))
	var walk_chain: Dictionary = intel.hunter_walk(["1-0", "2-0", "3-0", "4-0", "5-0", "6-0"]) as Dictionary
	var st_chain: Dictionary = intel.path_stats(["1-0", "2-0", "3-0"]) as Dictionary
	_check(
		str(walk_chain.get("armed_id", "")) == "1-0"
		and str(walk_chain.get("hunter_node_id", "")) == "2-0"
		and int(st_chain.get("fights", -1)) == 3
		and int(st_chain.get("elites", -1)) == 2
		and is_equal_approx(_inc_danger(st_chain, 0), 1.3125 * b1)
		and is_equal_approx(_inc_danger(st_chain, 1), h2)
		and is_equal_approx(_inc_danger(st_chain, 2), b3),
		"5157 ambush->clock-arm->Hunter->plain chain: 1-0 ambush, 2-0 Hunter strike, 3-0 ordinary patrol"
	)

	# 1h. Unmet Hunter at column-4 drydock + boss gate: keeps repair/shop, boss adds zero fights, ambush stays armed.
	_set_synthetic_map(c, base_cols, lin_edges, true, "3-0")
	var _h_c4: Dictionary = _set_hunter(c, 0.0, false, 1.0)
	var h4: float = float((intel._danger(c.findNode("4-0") as Dictionary, true) as Dictionary).get("ratio", 0.0))
	var st_c4: Dictionary = intel.path_stats(["4-0", "5-0", "6-0"]) as Dictionary
	_check(
		int(st_c4.get("fights", -1)) == 1 and int(st_c4.get("elites", -1)) == 1
		and int(st_c4.get("repairs", -1)) == 2 and int(st_c4.get("shops", -1)) == 1
		and bool(st_c4.get("repair_before_boss", false))
		and is_equal_approx(_inc_danger(st_c4, 0), h4)
		and is_zero_approx(_inc_danger(st_c4, 1))
		and is_zero_approx(_inc_danger(st_c4, 2))
		and bool(c.RUN.get("ambush", false)),
		"5157 col-4 Hunter drydock -> yard -> boss: Hunter priced once, repairs/shop intact, ambush untouched"
	)


# ---------------------------------------------------------------- 2. Live campaign ambush spend + retreat re-arm
func _check_live_ambush_retreat_rearm() -> void:
	var c: Variant = _new_campaign(5158)
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 2
	c.RUN["eatCoreSeen"] = true
	var lin_edges: Array = [["0-0", "1-0"], ["1-0", "2-0"], ["2-0", "3-0"], ["3-0", "4-0"], ["4-0", "5-0"], ["5-0", "6-0"]]
	var cols: Array = [["shipyard"], ["battle"], ["battle"], ["battle"], ["drydock"], ["shipyard"], ["boss"]]
	_set_synthetic_map(c, cols, lin_edges, true, "0-0")
	var n0: Dictionary = c.findNode("0-0") as Dictionary
	n0["done"] = true
	var _h_met: Dictionary = _set_hunter(c, 0.0, false, 2.0)

	# Enter ordinary battle stop 1-0 while ambush is armed -> promotes to elite & consumes RUN.ambush.
	c.ACT_enterNode("1-0")
	var b1_cfg: Dictionary = (c.B.get("cfg", {}) as Dictionary) if c.B is Dictionary else {}
	_check(
		str(b1_cfg.get("kind", "")) == "elite" and not bool(c.RUN.get("ambush", true)),
		"live ambush entry: promotes ordinary battle 1-0 to elite and clears RUN.ambush"
	)

	# Retreating restores RUN.ambush (RULEBOOK 11.8) and returns fleet to 0-0 with 1-0 unbeaten.
	c.finishBattle("retreat")
	var n1_after_ret: Dictionary = c.findNode("1-0") as Dictionary
	_check(
		str(c.RUN.get("pos", "")) == "0-0"
		and not c.jt(n1_after_ret.get("done"))
		and bool(c.RUN.get("ambush", false)),
		"live ambush retreat: restores RUN.ambush=true and returns fleet to predecessor 0-0"
	)

	# Re-enter 1-0 and win -> ambush consumed permanently, 2-0 stays ordinary battle.
	c.ACT_enterNode("1-0")
	var b2_cfg: Dictionary = (c.B.get("cfg", {}) as Dictionary) if c.B is Dictionary else {}
	_check(str(b2_cfg.get("kind", "")) == "elite" and not bool(c.RUN.get("ambush", true)), "live ambush re-entry: promotes 1-0 again")
	c.ACT_battle("win")
	var n2: Dictionary = c.findNode("2-0") as Dictionary
	_check(
		not bool(c.RUN.get("ambush", true)) and str(c.battle_node_kind(n2, false)) == "battle",
		"live ambush victory: ambush stays consumed so next patrol 2-0 remains ordinary battle"
	)


# ---------------------------------------------------------------- 3. Map3D Hunter proxy gating (#5154)
func _find_seeded_map_with_rival(c: Variant) -> Dictionary:
	for seed_val: int in range(1, 400):
		c.rng.rnd_seed(seed_val)
		c.newRun("vex", "sunward", {}, false)
		var avail0: Array = c.availableNodes() as Array
		if avail0.is_empty():
			continue
		c.ACT_enterNode(str(avail0[0]))
		var avail1: Array = c.availableNodes() as Array
		if avail1.size() < 2:
			continue
		var map_fac: String = str((c.RUN["map"] as Dictionary).get("fac", ""))
		for n_v: Variant in _stops_of(c):
			var n: Dictionary = n_v as Dictionary
			if str(n.get("type", "")) == "battle" and int(n.get("col", 0)) >= 1 and str(c.nodeFaction(n)) != map_fac:
				return n
	return {}


func _refresh_chart(c: Variant, ui: Variant, chart: Variant) -> void:
	var page_data: Dictionary = c.page.get("data", {}) as Dictionary
	page_data["avail"] = c.availableNodes()
	chart._refresh()
	ui.render()
	await _frames(4)


func _check_map3d_proxy_gating() -> void:
	var c: Variant = _new_campaign(5154)
	var rival_stop: Dictionary = _find_seeded_map_with_rival(c)
	_check(not rival_stop.is_empty(), "5154 seeded map found with >=2 branches and a genuine rival raider stop")
	if rival_stop.is_empty():
		return

	c.mapScreen()
	var ui: Variant = UI.new()
	root.add_child(ui)
	ui.bind(c)
	var chart: Variant = ui.map3d
	await _frames(4)
	var deadline: int = Time.get_ticks_msec() + 60000
	while bool(chart.loading) and Time.get_ticks_msec() < deadline:
		await process_frame
	if chart._arrival_tween != null:
		chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO
	chart._cam_zoom = 1.0
	chart._live_frame(0.5)
	await _frames(4)
	_check(not bool(chart.loading), "5154 Map3D loaded cleanly headless")

	var map_fac: String = str((c.RUN["map"] as Dictionary).get("fac", "meridian"))
	var rival_id: String = str(rival_stop.get("id", ""))
	var rival_fac: String = str(c.nodeFaction(rival_stop))
	var hunter_fac: String = "eclipse" if (map_fac != "eclipse" and rival_fac != "eclipse") else (
		"hullbreakers" if (map_fac != "hullbreakers" and rival_fac != "hullbreakers") else "glasswrights"
	)

	var h_obj: Dictionary = c.newHunter(hunter_fac) as Dictionary
	h_obj["dead"] = false
	h_obj["revived"] = false
	c.RUN["hunterAssign"] = [hunter_fac, hunter_fac, hunter_fac]
	c.RUN["hunters"] = {hunter_fac: h_obj}
	c.RUN["hunter"] = h_obj

	# Find parent of rival stop so rival_stop can be made immediately adjacent.
	var rival_parent: String = ""
	var edges: Array = (c.RUN["map"] as Dictionary)["edges"] as Array
	for e_v: Variant in edges:
		var e: Array = e_v as Array
		if str(e[1]) == rival_id:
			rival_parent = str(e[0])
			break
	var cols: Array = (c.RUN["map"] as Dictionary)["cols"] as Array
	var c4_col: Array = cols[cols.size() - 3] as Array
	var c4_stop: Dictionary = c4_col[0] as Dictionary
	var c4_id: String = str(c4_stop.get("id", ""))
	var c4_parent: String = ""
	for e_v: Variant in edges:
		var e: Array = e_v as Array
		if str(e[1]) == c4_id:
			c4_parent = str(e[0])
			break

	# 3a. Confirmed early strike on rival stop -> swaps chart fleet to Hunter faction, hides linked patrol, keeps nodeFaction.
	c.RUN["pos"] = rival_parent
	var _h_strk: Dictionary = _set_hunter(c, 1.0, true, 0.0, false, false)
	await _refresh_chart(c, ui, chart)
	var d_conf: Dictionary = chart._stop_desc(rival_stop) as Dictionary
	var r_obj: Node3D = (chart._nodes[rival_id] as Dictionary)["obj"] as Node3D
	var r_fleet: Node = r_obj.get_node_or_null("EnemyFleet")
	var r_lead_fac: String = ""
	if r_fleet != null and r_fleet.get_child_count() > 0 and r_fleet.get_child(0).get_child_count() > 0:
		var sv: Variant = r_fleet.get_child(0).get_child(0)
		r_lead_fac = str((sv.u as Dictionary).get("fac", ""))
	var linked_patrols: Array = (chart._patrols as Array).filter(func(pt: Array) -> bool:
		return pt.size() > 5 and str(pt[5]) == rival_id
	)
	var ambient_patrols: Array = (chart._patrols as Array).filter(func(pt: Array) -> bool:
		return pt.size() <= 5 or str(pt[5]) == ""
	)
	var linked_hidden: bool = linked_patrols.all(func(pt: Array) -> bool:
		return not (pt[0] as Node3D).visible
	)
	var ambient_shown: bool = ambient_patrols.all(func(pt: Array) -> bool:
		return (pt[0] as Node3D).visible
	)
	_check(
		str(d_conf.get("role", "")) == "hunter_fight"
		and str(d_conf.get("certainty", "")) == "certain"
		and str(d_conf.get("fac", "")) == hunter_fac
		and r_lead_fac == hunter_fac
		and str(c.nodeFaction(rival_stop)) == rival_fac
		and not linked_patrols.is_empty() and linked_hidden and ambient_shown,
		"5154 confirmed Hunter fight: role=hunter_fight, 3D fleet=%s, nodeFaction preserved=%s, linked patrol hidden" % [
			r_lead_fac, rival_fac
		]
	)

	# 3b. Met Hunter restores rival faction fleet and rival patrol visibility.
	var _h_met2: Dictionary = _set_hunter(c, 0.0, false, float(c.RUN["sector"]), false, false)
	await _refresh_chart(c, ui, chart)
	var d_met: Dictionary = chart._stop_desc(rival_stop) as Dictionary
	var linked_back: bool = linked_patrols.all(func(pt: Array) -> bool:
		return (pt[0] as Node3D).visible
	)
	_check(
		str(d_met.get("role", "")) == "fight"
		and str(d_met.get("certainty", "")) == ""
		and str(d_met.get("fac", "")) == rival_fac
		and linked_back,
		"5154 met Hunter: reverts stop role to fight (%s) and restores linked rival patrol" % rival_fac
	)

	# 3c. Possible vs Confirmed vs Cleared vs Dead gating on col-4 service stop (shipyard).
	var saved_c4_type: String = str(c4_stop.get("type", ""))
	var saved_c4_rw: Variant = c4_stop.get("rw", null)
	c4_stop["type"] = "shipyard"
	c4_stop.erase("rw")
	# Stand far back at start so col-4 has multiple branches -> certainty == "possible".
	var start_col: Array = cols[0] as Array
	c.RUN["pos"] = str((start_col[0] as Dictionary).get("id", ""))
	var _h_pos: Dictionary = _set_hunter(c, 0.0, false, 0.0, false, false)
	await _refresh_chart(c, ui, chart)
	var d_poss: Dictionary = chart._stop_desc(c4_stop) as Dictionary
	var c4_obj_p: Node3D = (chart._nodes[c4_id] as Dictionary)["obj"] as Node3D
	_check(
		str(d_poss.get("certainty", "")) == "possible"
		and str(d_poss.get("role", "")) == "service"
		and c4_obj_p.get_node_or_null("HunterGuard") == null
		and c4_obj_p.get_node_or_null("EnemyFleet") == null
		and (chart._card_ships(c4_stop) as Array).is_empty(),
		"5154 possible col-4 service: no HunterGuard proxy, no EnemyFleet, empty card silhouettes"
	)

	# Move adjacent to c4_stop -> certainty == "certain" -> attaches HunterGuard (length=GUARD_LEN, zero Light3D).
	c.RUN["pos"] = c4_parent
	await _refresh_chart(c, ui, chart)
	var d_guard: Dictionary = chart._stop_desc(c4_stop) as Dictionary
	var c4_obj_g: Node3D = (chart._nodes[c4_id] as Dictionary)["obj"] as Node3D
	var guard_node: Node = c4_obj_g.get_node_or_null("HunterGuard")
	var guard_lights: Array = guard_node.find_children("*", "Light3D", true, false) if guard_node != null else []
	var card_g: Array = chart._card_ships(c4_stop) as Array
	var card_g_ok: bool = card_g.size() == 1 and is_equal_approx(float((card_g[0] as Dictionary).get("length", 0.0)), Map3D.GUARD_LEN)
	_check(
		str(d_guard.get("certainty", "")) == "certain"
		and str(d_guard.get("role", "")) == "hunter_guard"
		and guard_node != null
		and c4_obj_g.get_node_or_null("EnemyFleet") == null
		and guard_lights.is_empty()
		and card_g_ok,
		"5154 confirmed col-4 service: attaches HunterGuard (zero Light3D) and 3.5-unit card silhouette"
	)

	# Battle suspend + restore keeps confirmed HunterGuard intact.
	chart.release_for_battle()
	chart.restore_after_battle()
	chart.sync()
	var dead2: int = Time.get_ticks_msec() + 30000
	while bool(chart.loading) and Time.get_ticks_msec() < dead2:
		await process_frame
	if chart._arrival_tween != null:
		chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO
	chart._cam_zoom = 1.0
	chart._live_frame(0.2)
	await _frames(4)
	var c4_after_susp: Node3D = (chart._nodes[c4_id] as Dictionary)["obj"] as Node3D
	_check(
		c4_after_susp.get_node_or_null("HunterGuard") != null,
		"5154 battle suspend/restore: preserves confirmed HunterGuard on col-4 service"
	)

	# Cleared service (`hunterCleared = true`) removes HunterGuard while keeping service intact.
	c4_stop["hunterCleared"] = true
	await _refresh_chart(c, ui, chart)
	var d_clr: Dictionary = chart._stop_desc(c4_stop) as Dictionary
	var c4_obj_clr: Node3D = (chart._nodes[c4_id] as Dictionary)["obj"] as Node3D
	_check(
		str(d_clr.get("role", "")) == "service"
		and c4_obj_clr.get_node_or_null("HunterGuard") == null
		and (chart._card_ships(c4_stop) as Array).is_empty(),
		"5154 cleared service: drops HunterGuard and card silhouettes while service stays intact"
	)
	c4_stop.erase("hunterCleared")

	# Dead Hunter removes HunterGuard cleanly.
	var _h_dead: Dictionary = _set_hunter(c, 0.0, false, 0.0, true, false)
	await _refresh_chart(c, ui, chart)
	var d_dead: Dictionary = chart._stop_desc(c4_stop) as Dictionary
	var c4_obj_dead: Node3D = (chart._nodes[c4_id] as Dictionary)["obj"] as Node3D
	_check(
		str(d_dead.get("certainty", "")) == ""
		and str(d_dead.get("role", "")) == "service"
		and c4_obj_dead.get_node_or_null("HunterGuard") == null,
		"5154 dead Hunter: certainty empty and HunterGuard removed"
	)

	# Restore c4_stop type before boss-join test.
	c4_stop["type"] = saved_c4_type
	if saved_c4_rw != null:
		c4_stop["rw"] = saved_c4_rw

	# 3d. Boss-join proxy gating: revived Eclipse Hunter in Sector 3 joins the boss, NEVER replaces boss capital.
	var boss_fac: String = "meridian" if map_fac == "eclipse" else map_fac
	(c.RUN["map"] as Dictionary)["fac"] = boss_fac
	c.RUN["sector"] = 3
	c.RUN["pos"] = str((start_col[0] as Dictionary).get("id", ""))
	var rev_e: Dictionary = c.newHunter("eclipse") as Dictionary
	rev_e["revived"] = true
	rev_e["dead"] = false
	rev_e["met"] = 0.0
	c.RUN["hunterAssign"] = ["eclipse", "eclipse", "eclipse"]
	c.RUN["hunters"] = {"eclipse": rev_e}
	c.RUN["hunter"] = rev_e
	c.RUN["hunterClock"] = 0.0
	c.RUN["hunterStrike"] = false
	await _refresh_chart(c, ui, chart)
	var last_col: Array = cols[cols.size() - 1] as Array
	var boss_stop: Dictionary = last_col[0] as Dictionary
	var boss_id: String = str(boss_stop.get("id", ""))
	var d_boss: Dictionary = chart._stop_desc(boss_stop) as Dictionary
	var boss_cards: Array = chart._card_ships(boss_stop) as Array
	var want_cap_code: String = str(chart._code_for(boss_fac, chart._member_class(boss_fac, {"cls": "capital"})))
	var ecl_cap_code: String = str(chart._code_for("eclipse", chart._member_class("eclipse", {"cls": "capital"})))
	var got_boss_code: String = str((boss_cards[0] as Dictionary).get("code", "")) if not boss_cards.is_empty() else ""
	_check(
		c.hunterBossOnly(rev_e)
		and str(d_boss.get("certainty", "")) == "certain"
		and str(d_boss.get("role", "")) == "fight"
		and str(d_boss.get("fac", "")) == boss_fac
		and got_boss_code == want_cap_code
		and got_boss_code != ecl_cap_code
		and bool((chart._nodes[boss_id] as Dictionary).get("hunter_certain", false)),
		"5154 boss-join gating: revived Eclipse Hunter marks boss certain but keeps %s capital (%s)" % [
			boss_fac, got_boss_code
		]
	)

	ui.queue_free()
	await _frames(2)


# ---------------------------------------------------------------- 4. Sector 3 rematch and defeat transitions
func _check_sector3_rematch_and_defeat() -> void:
	var c: Variant = _new_campaign(5159)
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 3
	c.RUN["map"] = c.genSector(3)
	var cols: Array = (c.RUN["map"] as Dictionary)["cols"] as Array
	var boss_stop: Dictionary = (cols[cols.size() - 1] as Array)[0] as Dictionary
	var c4_stop: Dictionary = (cols[cols.size() - 3] as Array)[0] as Dictionary
	var ecl: Dictionary = c.newHunter("eclipse") as Dictionary
	ecl["revived"] = false
	ecl["dead"] = false
	ecl["met"] = 0.0
	c.RUN["hunterAssign"] = ["eclipse", "eclipse", "eclipse"]
	c.RUN["hunters"] = {"eclipse": ecl}
	c.RUN["hunter"] = ecl
	c.RUN["hunterClock"] = 2.0
	c.RUN["hunterStrike"] = true

	# 4a. Retreat from Hunter leaves meeting waiting and sets gloat='retreat'.
	var ret_lines: Array = c.hunterAfterBattle("retreat", false, {}) as Array
	_check(
		not ret_lines.is_empty()
		and str(ecl.get("gloat", "")) == "retreat"
		and float(c.z0(ecl.get("met"))) < 3.0
		and c.hunterNodeIs(c4_stop, ecl),
		"S3 Hunter retreat: sets gloat='retreat', keeps met < 3 and meeting waiting"
	)

	# 4b. First S3 win killing Eclipse Hunter flagship triggers revival and Sector 3 boss rematch!
	var win1_lines: Array = c.hunterAfterBattle("win", true, {"cause": "big"}) as Array
	var win1_text: String = " ".join(PackedStringArray(win1_lines))
	_check(
		bool(ecl.get("revived", false))
		and not bool(ecl.get("dead", true))
		and is_equal_approx(float(c.z0(ecl.get("met"))), 2.0)
		and is_equal_approx(float(c.z0(ecl.get("scars"))), 1.0)
		and not bool(c.RUN.get("hunterStrike", true))
		and is_zero_approx(float(c.z0(c.RUN.get("hunterClock"))))
		and c.hunterBossOnly(ecl)
		and c.hunterNodeIs(boss_stop, ecl)
		and not c.hunterNodeIs(c4_stop, ecl)
		and View.hunter_node_certainty(c, boss_stop, ecl) == "certain"
		and win1_text.contains("reassembling"),
		"S3 Eclipse first kill: sets revived=true, met=2, hunterBossOnly=true, and pins rematch to S3 boss"
	)

	# 4c. Second S3 win (boss rematch) killing revived Eclipse Hunter ends feud permanently.
	var win2_lines: Array = c.hunterAfterBattle("win", true, {"cause": "big"}) as Array
	var win2_text: String = " ".join(PackedStringArray(win2_lines))
	_check(
		bool(ecl.get("dead", false))
		and is_equal_approx(float(c.z0(ecl.get("met"))), 3.0)
		and not c.hunterNodeIs(boss_stop, ecl)
		and View.hunter_node_certainty(c, boss_stop, ecl) == ""
		and win2_text.contains("feud is over"),
		"S3 Eclipse rematch kill: permanently marks dead=true, met=3, clears boss Hunter certainty"
	)

	# 4d. Hunter defeat transition: records telemetry weakness/lesson, gloat, clock=1, and full endRun(false).
	var c_loss: Variant = _new_campaign(5160)
	c_loss.newRun("vex", "sunward", {}, false)
	c_loss.RUN["sector"] = 3
	c_loss.RUN["map"] = c_loss.genSector(3)
	var h_loss: Dictionary = c_loss.ensureHunter() as Dictionary
	h_loss["met"] = 0.0
	h_loss["dead"] = false
	h_loss["revived"] = false
	h_loss["revealed"] = []
	var weak_arr: Array = h_loss.get("weak", []) as Array
	var weak0: String = str(weak_arr[0]) if not weak_arr.is_empty() else ""
	var loss_lines: Array = c_loss.hunterAfterBattle("loss", false, {"myFlagDead": true, "found": [weak0]}) as Array
	var lessons: Array = h_loss.get("lessons", []) as Array
	_check(
		not loss_lines.is_empty()
		and is_equal_approx(float(c_loss.z0(c_loss.RUN.get("hunterClock"))), 1.0)
		and not bool(c_loss.RUN.get("hunterStrike", true))
		and str(h_loss.get("gloat", "")) == "flagship"
		and is_equal_approx(float(c_loss.z0(h_loss.get("met"))), 3.0)
		and (weak0 == "" or (h_loss.get("revealed", []) as Array).has(weak0))
		and not lessons.is_empty(),
		"S3 Hunter defeat telemetry: sets clock=1, gloat='flagship', met=3, reveals weakness and records lesson"
	)

	# Full campaign finishBattle('loss') on a Sector 3 Hunter fight transitions cleanly into defeat endRun(false).
	var losses_before: float = float(c_loss.z0((c_loss.META.get("stats", {}) as Dictionary).get("losses")))
	var l_cols: Array = (c_loss.RUN["map"] as Dictionary)["cols"] as Array
	var l_n0: Dictionary = (l_cols[0] as Array)[0] as Dictionary
	h_loss["met"] = 0.0
	c_loss.RUN["hunterStrike"] = true
	c_loss.battleScreen({"kind": "elite", "fac": str(h_loss.get("fac", "meridian")), "col": l_n0["col"], "node": l_n0["id"], "hunter": c_loss.hunterBattleCfg()})
	(c_loss.B as Dictionary)["combat_events"] = []
	c_loss.finishBattle("loss")
	var losses_after: float = float(c_loss.z0((c_loss.META.get("stats", {}) as Dictionary).get("losses")))
	var defeat_modal: String = str(c_loss.modal_d.get("kind", "")) if c_loss.modal_d is Dictionary else ""
	_check(
		c_loss.RUN == null and c_loss.SAVED_RUN == null and c_loss.ended
		and str(c_loss.page.get("kind", "")) == "end"
		and not bool((c_loss.page.get("data", {}) as Dictionary).get("victory", true))
		and losses_after == losses_before + 1.0
		and defeat_modal == "defeat_report",
		"S3 Hunter campaign defeat: finishBattle('loss') ends run, increments losses, clears SAVED_RUN, opens defeat_report"
	)
