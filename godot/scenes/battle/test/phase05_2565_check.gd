extends SceneTree
## Phase 0.5 regressions through the live battle scene, not a playback or HUD subclass.
@warning_ignore_start("inference_on_variant", "unsafe_call_argument", "unsafe_method_access", "unsafe_property_access", "untyped_declaration")
const SCENE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Host := preload("res://main/campaign_host.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const FOCUS := preload("res://ui/theme/modal_focus.gd")
const ShipView := preload("res://render/ship_view.gd")
var failures := 0
var battle
var api := API.new()
var rules
var ship: Dictionary
var enemy: Dictionary
var ally: Dictionary
var _edge_builds: Array[Dictionary] = []


func _init() -> void:
	GUARD.arm(self, "phase05_2565_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1


func _publish() -> void:
	api.version += 1
	battle.V = api.view()
	battle._index_view()
	battle.sel = str(ship["id"])


func _run() -> void:
	var error := api.load_rules()
	if error != "":
		printerr(error)
		quit(2)
		return
	api.new_battle_scenario({"seed": 2565, "fac": "meridian", "fac_player": "sunward", "admiral": "vex",
		"enemies": ["h_picket"], "fleet": ["ascendant", "harrow"], "kind": "skirmish", "obj": "rout",
		"shape": "open", "map": "open", "dep": "line", "sector": 1})
	rules = api.R
	ship = rules.caps("player")[0]
	ally = rules.caps("player")[1]
	enemy = rules.caps("enemy")[0]
	ship.merge({"q": 12, "r": 8, "facing": 0, "mp": 2, "turnsLeft": 2, "braced": false}, true)
	ally.merge({"q": 12, "r": 9}, true)
	enemy.merge({"q": 16, "r": 8}, true)
	rules.B["terrain"].clear()
	battle = SCENE.instantiate()
	battle.external = true
	battle.showcase = true
	battle.tips_off = true
	root.add_child(battle)
	await battle._begin(api)
	battle.cine = "off"
	battle._threat_busy = false
	_publish()
	_check(not api.rotate(str(ship["id"]), 1), "the real rules refuse the blocked bow swing")
	var events := api.take_events()
	_check(events.any(func(e): return e.get("t") == "float" and e.get("text") == "No room to turn"), "the refused turn produces its message")
	await battle._play_batch({"events": events, "view": api.view()})
	_check(not battle.get_meta("unknown_events", {}).has("turn_blocked"), "the scene consumes turn_blocked without a warning")
	_mark_geometry()
	_pivot_actions()
	_nova_danger()
	_ram_forecast()
	await _modal_focus()
	await _turn_end()
	await _wreck()
	battle.free()
	print("phase05_2565 failures: ", failures)
	quit(int(failures != 0))


func _turn_end() -> void:
	rules.B["activeUnit"] = ship
	api.human_handoff = true
	ship.merge({"ab": "surge", "abCd": 0, "mp": 0, "turnsLeft": 0, "postFire": true, "postMp": 0,
		"shp": ship["shMax"], "treeFreeTurn": 0}, true)
	ship["st"]["shieldOff"] = 0
	for w in ship["weapons"]: w["fired"] = true
	_publish()
	_check(battle._nothing_left(str(ship["id"])), "a full-shield ship with no move or gun is spent")
	var panel: Dictionary = battle._panel_info()
	var surge: Array = panel.get("orders", []).filter(func(order): return order.get("ability") == "surge")
	_check(surge.size() == 1 and not surge[0]["on"], "the real unit panel disables useless Shield surge")
	var card: Dictionary = battle._card_info()
	_check(not card.is_empty() and not card.get("buttons", []).any(func(btn): return btn.get("act") == "ability" and btn.get("on")), "the turn card does not offer a useless ability")
	battle._open_menu()
	battle._auto_end(str(ship["id"]))
	_check(not battle._can_act(), "the scene rejects orders during the handoff toast")
	await create_timer(0.9).timeout
	_check(battle.ending and not battle._threat_inputs.is_empty(), "the real toast waits for the open menu")
	battle.hud.hide_menu()
	for i in 120:
		if not battle.ending: break
		await process_frame
	_check(not battle.ending and api.R.B.get("activeUnit") != ship, "the pending handoff finishes after the menu closes")
	var until := Time.get_ticks_msec() + 5000
	while (battle.busy or battle.thinking) and Time.get_ticks_msec() < until:
		await process_frame


func _mark_geometry() -> void:
	var large: ShipView = battle.views[ship["id"]]
	var next: ShipView = battle.views[ally["id"]]
	var span := large.ring.mesh.get_aabb().size
	_check(span.x > span.z * 1.7 and large.marker.position.x == large.ring.position.x, "the selection band follows the bow and stern and shares the footprint centre")
	battle.showcase = false
	large.set_marker(true)
	next.set_marker(true)
	large.set_selected(true)
	battle.cam._cr = 100.0
	battle._board_marks(true)
	_check(next.marker.visible, "a ship beside the selected two-hex hull keeps its marker")
	var screen := Vector2(root.size)
	var center := large.visual_position()
	var ship_end: Vector2 = battle.cam.unproject_position(center + large.global_basis.x * large.L * 0.48)
	_check(battle._ship_target_box(large, screen).has_point(ship_end), "the target box includes the projected bow")
	var old_pos := next.position
	next.guard_carrier = large
	next.position = large.to_global(Vector3(large.L, 0.0, 0.0))
	_check(next.guarding_carrier(), "a wing beside the carrier's bow is within guard reach")
	next.position = large.to_global(Vector3(0.0, 0.0, 17.32))
	next._guard_mix = 1.0
	next._guard_phase = -float(next.fx_clock.now) * TAU / next.GUARD_ORBIT_PERIOD
	next._step_guard_orbit(0.0)
	var orbit := next.global_position + next._guard_world_offset
	var footprint_center := large.to_global(large.foot_shift)
	var orbit_radius := large.L * 0.55 + next.GUARD_ORBIT_CLEARANCE
	_check(is_equal_approx(Vector2(orbit.x - footprint_center.x, orbit.z - footprint_center.z).length(), orbit_radius),
		"the guard orbit is centred on the full hull, clearing its bow")
	next.guard_carrier = null
	next._step_guard_orbit(1.0)
	next.position = old_pos
	_check(large.engines.size() > 0 and is_equal_approx(large.engines[0].position.x + large.L * 0.52, large.foot_shift.x), "the fallback drive sits behind the drawn stern, not behind the pivot")
	for kind in ["aft", "retro", "couple", "side", "lift"]:
		var aim: Vector3 = large.jet_aims(kind, 1.0, large.L, large.half_w, large.half_h)[0][0]
		var placed: Vector3 = large.call("_jet_aim_in_view", aim) if large.has_method("_jet_aim_in_view") else aim + Vector3.UP * large.hull_lift
		_check(is_equal_approx(placed.x - aim.x, large.foot_shift.x), "%s jet aims relative to the footprint centre" % kind)
	var st := {"q": ship["q"], "r": ship["r"], "f": 1, "rot": 1, "path": []}
	var ghost_pose: Dictionary = battle._path_dots(battle.VU[ship["id"]], st)
	_check(ghost_pose.has("rest_scale") and ghost_pose.has("end_band") and not battle.path_line.visible,
		"a pivot-only ghost solves its resting pose but does not draw a travel line")
	_check(battle._opening_points().has(battle.board.hex_world(13, 8)), "the opening camera frames the bow as well as the stern")
	large.set_band(0.0)
	var old_band := next.band_y
	next.set_band(20.0)
	_check(battle._pass_height(next, -1.0, 13, 8) < 0.0, "a ship passing under the bow clears the two-hex hull")
	next.set_band(old_band)
	var reach: float = 2.0 * Vector2(large.flight_half.x, large.flight_half.z).length() + 2.0 * battle.REST_POSE.SLIDE_MAX + battle.HEX_REACH
	next.position = large.position + large.basis.x * (reach + 2.0)
	_check(battle._rest_crowd(large).has(ally["id"]), "the rest solver includes a neighbour near the bow by footprint centre")
	next.position = old_pos
	battle.showcase = true


func _pivot_actions() -> void:
	rules.B["activeUnit"] = ship
	api.human_handoff = true
	ship.merge({"ab": "nova", "abCd": 0, "fac": "chorus", "mp": 0, "turnsLeft": 1, "treeFreeTurn": 1,
		"pivotUsed": false, "postFire": false, "facing": 0}, true)
	for w in ship["weapons"]: w["fired"] = true
	ally.merge({"q": 8, "r": 8}, true)
	enemy.merge({"q": 8, "r": 12}, true)
	_publish()
	var id := str(ship["id"])
	_check(not rules.abilityUseful(ship), "fixture: Nova cannot hit from the starting heading")
	_check(not battle._nothing_left(id), "a turn that brings Nova into range keeps the real battle activation open")
	_check(battle._turns_ok(2), "the scene can plan two free turns despite having no movement or gun")
	_check(api.rotate(id, 1) and api.rotate(id, 1) and int(ship["facing"]) == 2 and rules.abilityUseful(ship), "both turns and the resulting Nova are legal in the real rules")
	api.take_events()
	ship.merge({"ab": "ionpulse", "facing": 0, "treeFreeTurn": 1, "turnsLeft": 0, "pivotUsed": true}, true)
	enemy.merge({"q": 12, "r": 13}, true)
	_publish()
	_check(not rules.abilityUseful(ship) and not battle._nothing_left(id), "an Ion pulse unlocked by the bow swing keeps the activation open")
	ship["ab"] = "reclaim"
	ally.merge({"q": 12, "r": 12, "hp": ally["maxHp"] - 1}, true)
	_publish()
	_check(not rules.abilityUseful(ship) and not battle._nothing_left(id), "a Reclaim unlocked by the bow swing keeps the activation open")
	ship.merge({"ab": null, "m3NoBrace": rules.B["round"]}, true)
	for w in ship["weapons"]: w["fired"] = false; w["off"] = 99
	ship.merge({"mp": 1, "speed": 1, "turnsLeft": 0, "treeFreeTurn": 1}, true)
	enemy.merge({"q": 12, "r": 11}, true)
	for h in rules.boardHexes():
		var k: String = rules.hkey(h.q, h.r)
		if k not in ["12,8", "13,8", "12,9", "12,10", "12,11"]: rules.B["terrain"][k] = "rock"
	_publish()
	_check(rules.ramInfo(ship) == null and not battle._nothing_left(id), "an open move and ram lane after a free turn keep the real activation open")
	_check(api.rotate(id, 1) and rules.ramInfo(ship) != null, "the real free turn opens the ram lane")
	api.take_events()
	rules.B["terrain"].clear()
	ship["facing"] = 0
	ship.erase("m3NoBrace")
	for w in ship["weapons"]: w["off"] = 0


func _nova_danger() -> void:
	# The cruiser aims west. The large ally's stern is two hexes from the shell, but its bow is one.
	var big := ship
	big.merge({"q": 12, "r": 8, "facing": 0}, true)
	ship = ally
	ship.merge({"q": 18, "r": 8, "facing": 3, "ab": "nova", "abCd": 0}, true)
	rules.B["activeUnit"] = ship
	_publish()
	battle.mode = "nova"
	var ids: Array = battle._nova_blast(14, 8).friends.map(func(u): return u["id"])
	_check(ids.has(big["id"]) and api.nova_preview(str(ship["id"]), 14, 8).any(func(hit): return hit.id == big["id"]), "a Nova that touches only the friendly bow flags friendly fire on the board")
	battle.showcase = false
	battle.danger_on = true
	battle.batches.clear()
	# A stationary enemy turret can reach the bow at 13,8 but not the stern at 12,8.
	var enemy_before := enemy.duplicate()
	var turret: Dictionary = enemy["weapons"][0].duplicate()
	turret.merge({"arc": "T", "r": 1, "off": 0, "cdLeft": 0}, true)
	enemy.merge({"q": 14, "r": 8, "mp": 0, "turnsLeft": 0, "weapons": [turret]}, true)
	_publish()
	var threat := api.threat_both()
	battle._threat_version = api.version
	battle._danger = threat["n"]
	battle._danger_attackers = threat["attackers"]
	_check(battle._danger.get("12,8", 0) == 0 and battle._danger.get("13,8", 0) == 1, "fixture: the enemy threatens only the bow")
	_check(battle._danger_at(battle.VU[big["id"]]) == 1, "a threatened bow counts even when the stern is safe")
	enemy.merge(enemy_before, true)
	battle.showcase = true
	battle.danger_on = false
	battle.mode = ""
	ship = big


func _ram_forecast() -> void:
	# A west-facing target lies across the ram line. At the starting pivot the ramming ship is on its forward
	# shield, but at contact it is on a side shield. Compare the real event to the forecast shown to the player.
	ship.merge({"q": 9, "r": 8, "facing": 0, "mp": 4, "speed": 4, "braced": false, "postFire": false}, true)
	enemy.merge({"q": 14, "r": 9, "facing": 4, "cls": "Dreadnought"}, true)
	ally.merge({"q": 18, "r": 8}, true)
	rules.B["activeUnit"] = ship
	_publish()
	var id := str(ship["id"])
	var forecast = battle._ui(id).get("ram")
	_check(forecast is Dictionary, "fixture: a ram is available against the two-hex target's bow")
	if not (forecast is Dictionary): return
	var ri = rules.ramInfo(ship)
	var start: Dictionary = rules.ramEstimate(ship, enemy, ri.path.size())
	rules.events.clear()
	rules.ramUnit(ship)
	var actual: Array = rules.events.filter(func(e): return e.get("t") == "ram")
	_check(actual.size() == 1 and start.sec != actual[0].section, "fixture: contact crosses a shield quadrant")
	_check(actual.size() == 1 and forecast.section == actual[0].section and forecast.dmg == actual[0].dmg and forecast.soak == actual[0].soak, "the scene's ram forecast matches the real collision")
	api.take_events()


func _modal_focus() -> void:
	var top := CanvasLayer.new()
	top.layer = 60
	battle.add_child(top)
	var tip := Button.new()
	top.add_child(tip)
	tip.grab_focus()
	var below := Button.new()
	battle.add_child(below)
	FOCUS.attach(below, below)
	await process_frame
	_check(root.gui_get_focus_owner() == tip, "opening a lower modal cannot steal focus from a higher untrapped card")
	below.free()
	top.free()
	await process_frame


func _record_edge_build(child: Node) -> void:
	# Each rebuild replaces the previous mesh. Record the footprint as the new mesh enters.
	if child.name == &"TerrainEdges":
		_edge_builds.append(battle.board.wrecks.duplicate())


func _wreck() -> void:
	var campaign := Campaign.new()
	if not _campaign_fixture(campaign):
		return
	# Die where the view was built so this also exercises the board's wreck event and effects anchor.
	ship.merge({"q": 12, "r": 8, "facing": 0, "hp": 0}, true)
	rules.B["terrain"].clear()
	api.take_events()
	battle.board.child_entered_tree.connect(_record_edge_build)
	rules.killUnit(ship, null)
	await battle._play_batch({"events": api.take_events(), "view": api.view()})
	_check(battle.board.VW["terrain"].get("12,8") == "hulk" and battle.board.VW["terrain"].get("13,8") == "hulk", "both cells of the dead two-hex hull become board wreck terrain")
	var id := str(ship["id"])
	var cells := {id: "12,8", id + ":bow": "13,8"}
	_check(battle.board.wrecks == cells, "stern and bow receive visible markers under the same kill wreck id")
	_check(_edge_builds.size() == 1 and _edge_builds[0] == cells, "the kill rebuilds terrain edges once with both wreck cells in place")
	_edge_builds.clear()
	# Exercise the normal burnt-hulk fallback with no main death pieces, as on an install with no cut for this hull.
	battle.gfx.clear_wreck(id)
	battle.gfx.remove_ship(id)
	await battle._lay_wreck(id)
	battle.board.child_entered_tree.disconnect(_record_edge_build)
	_check(_edge_builds.is_empty(), "the burnt-hulk fallback adds no terrain edge rebuild")
	var look := _wreck_look()
	var hulks := {id: true, id + ":bow": true}
	_check(look.size() >= 6 and battle.board.wreck_hulls == hulks, "fixture: the kill leaves burnt hulks and torn plates on both cells")

	api.round_saves = true
	api._next_round()
	var round_saved := api.round_snap_round
	var host := Host.new()
	host.C = campaign
	host.api_now = api
	var saved := host._save_round()
	host.free()
	_check(saved and round_saved > 1, "the host saves a battle round with the wreck still present")
	if not saved:
		return
	campaign.leave_battle_saved()
	var resumed := Campaign.new()
	var error := resumed.load_tables()
	_check(error.is_empty(), "fresh campaign loads its tables")
	if not error.is_empty():
		return
	resumed.persist_on = false
	host = Host.new()
	resumed.battle_mode = "external"
	resumed.battle_restore = host._restore_battle
	resumed.load_save_text(campaign.save_text())
	resumed.titleScreen()
	resumed.act("continueRun")
	var restored: API = host.api_now
	host.free()
	_check(resumed.pending_battle != null and restored != null and restored.round_snap_round == round_saved,
		"Continue restores the saved round into a fresh rules API")
	if restored == null:
		return
	var view := restored.view()
	_check(view["terrain"].get("12,8") == "hulk" and view["terrain"].get("13,8") == "hulk"
		and restored.entry_reason(str(ally["id"]), 12, 8).contains("wreck")
		and restored.entry_reason(str(ally["id"]), 13, 8).contains("wreck"), "Continue keeps both wreck cells blocking movement")
	battle.free()
	battle = SCENE.instantiate()
	battle.external = true
	battle.showcase = true
	battle.tips_off = true
	root.add_child(battle)
	await battle._begin(restored)
	_check(battle.board.wrecks == cells and battle.wrecked.get(id) == Vector2i(12, 8) and battle.wreck_bows.get(id) == Vector2i(13, 8),
		"Continue restores the kill wreck id and both scene markers")
	_check(battle.board.wreck_hulls == hulks and _wreck_look() == look,
		"Continue rebuilds the same burnt hulks and plates, not two unrelated map hulks")
	_check_wreck_updates()


func _check_wreck_updates() -> void:
	# Use spare cells only after checking the saved and restored wreck.
	var board = battle.board
	var stern := Vector2i(10, 8)
	var bow := Vector2i(11, 8)
	_edge_builds.clear()
	board.child_entered_tree.connect(_record_edge_build)
	board.add_wreck("probe", stern.x, stern.y, false, "sunward")
	_check(_edge_builds.size() == 1 and board.wrecks.get("probe") == "10,8"
		and board.VW["terrain"].get("10,8") == "hulk", "a fresh single wreck rebuilds terrain edges once")
	_edge_builds.clear()
	board.add_wreck("probe", stern.x, stern.y, false, "sunward")
	_check(_edge_builds.is_empty(), "repeating a single wreck leaves terrain edges alone")
	_edge_builds.clear()
	board.add_wreck_pair("probe", stern, bow, "sunward")
	_check(_edge_builds.size() == 1 and board.wrecks.get("probe:bow") == "11,8"
		and board.VW["terrain"].get("11,8") == "hulk", "adding only the missing bow rebuilds terrain edges once")
	_edge_builds.clear()
	board.add_wreck_pair("probe", stern, bow, "sunward")
	_check(_edge_builds.is_empty(), "repeating a complete wreck pair leaves terrain edges alone")
	board.add_wreck("reverse:bow", 15, 8, false, "sunward")
	_edge_builds.clear()
	board.add_wreck_pair("reverse", Vector2i(14, 8), Vector2i(15, 8), "sunward")
	_check(_edge_builds.size() == 1 and board.wrecks.get("reverse") == "14,8"
		and board.VW["terrain"].get("14,8") == "hulk", "adding only the missing stern rebuilds terrain edges once")
	board.child_entered_tree.disconnect(_record_edge_build)


func _campaign_fixture(campaign: Campaign) -> bool:
	var error := campaign.load_tables()
	_check(error.is_empty(), "wreck save campaign loads its tables")
	if not error.is_empty():
		return false
	campaign.persist_on = false
	campaign.fixed_clock = true
	campaign.seed_rng(2565)
	campaign.newRun("vex", "sunward")
	var node_id: String = campaign.availableNodes()[0]
	# Keep the scene test's ships and board, with a valid pre-fight campaign checkpoint for Continue.
	rules.RUN.merge(campaign.RUN)
	rules.RUN["pos"] = node_id
	rules.RUN["curNode"] = node_id
	campaign.RUN = rules.RUN
	campaign.saveRun()
	campaign.B = rules.B
	return true


func _wreck_look() -> Array:
	var look := []
	for prop: Node3D in battle.board.props.get_children():
		if prop.has_meta("wreck_bit") or prop.has_meta("solid_derelict") or prop.has_meta("hulk_faction"):
			look.append([prop.transform, prop.get_meta("hulk_faction", "")])
			var meshes := [prop] if prop is MeshInstance3D else prop.find_children("*", "MeshInstance3D", true, false)
			for mesh: MeshInstance3D in meshes:
				look.append([mesh.transform, mesh.get_aabb()])
	return look
