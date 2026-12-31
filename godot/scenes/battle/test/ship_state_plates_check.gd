extends SceneTree
## Issue 2079. Restore the recorded seed-10 Battle 2 round-3 formation into the real
## battle scene. Check actual plate bounds and visible meshes. No GPU or captures.

const BattleScene = preload("res://scenes/battle/battle.tscn")
const API = preload("res://rules/battle_api.gd")
const ShipView = preload("res://render/ship_view.gd")
const Sections = preload("res://ui/battle/ship_section_state.gd")
const PlateLayer = preload("res://ui/battle/ship_plate_layer.gd")
const Plate = preload("res://ui/battle/ship_plate.gd")
const HullTable = preload("res://render/hull_table.gd")

var fails := 0
const TRACE := "docs/shots/player_path_1119/seed-10.jsonl"


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		fails += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	create_timer(45.0, true, false, true).timeout.connect(func() -> void:
		printerr("FAIL ship plates did not finish")
		quit(1))
	var replay := _recorded_formation()
	if replay.is_empty():
		printerr("FAIL missing seed-10 Battle 2 round-3 relay trace")
		quit(1)
		return
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		printerr("FAIL ", error)
		quit(1)
		return
	api.new_battle_scenario({"seed": replay["seed"], "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "warden"], "fac": "hullbreakers", "enemies": ["c_reaver", "c_raider"],
		"col": 1, "kind": "battle", "obj": "hold", "shape": "open", "map": "open", "dep": "line"})
	# Only the formation is restored. The recording does not serialize fields like weapon
	# damage or section HP, so the ship templates and later loss checks use the live rules.
	var units: Array = api.R.B["units"]
	var recorded: Array = replay["units"]
	_check(units.size() == recorded.size(), "all four recorded ships are in the relay fixture")
	for i in mini(units.size(), recorded.size()):
		var row: Array = recorded[i]
		var u: Dictionary = units[i]
		_check(u["side"] == row[1] and (u["side"] == "player" or u["t"]["n"] == row[0]), "matched recorded ship " + str(row[0]))
		u.merge({"name": row[0], "q": int(row[2]), "r": int(row[3]), "hp": float(row[4])}, true)
	api.R.B["round"] = 3
	var b = BattleScene.instantiate()
	b.external = true
	b.tips_off = true
	b.threat_on = false
	b.danger_on = false
	root.add_child(b)
	await b.begin_with(api)
	while b.warming or b.opening or b.busy:
		await process_frame
	b.select(str(units[0]["id"]))
	await _round_three(b)


func _recorded_formation() -> Dictionary:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var file := repo.path_join(TRACE)
	var trace := FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else ""
	if trace.is_empty():
		# The PC code lanes omit docs/shots from their working trees.
		var lines := []
		if OS.execute("git", ["-C", repo, "show", "HEAD:" + TRACE], lines, true) != 0 or lines.is_empty():
			return {}
		trace = str(lines[0])
	var seed := -1
	for line in trace.split("\n", false):
		var row = JSON.parse_string(line)
		if not row is Dictionary or int(row.get("battle", 0)) != 2:
			continue
		if row["kind"] == "battle_start" and row["objective"] == "hold" and int(row["teaching_battle"]) == 2:
			seed = int(row["seed"])
		elif row["kind"] == "round" and int(row["round"]) == 3 and seed >= 0:
			return {"seed": seed, "units": row["units"]}
	return {}


func _pick_close_pair(b) -> Array[String]:
	var ids: Array[String] = []
	for id in b.views:
		var sv: ShipView = b.views[id]
		if sv.dead or not sv.visible or sv.marker == null or b.VU[id]["squadron"]:
			continue
		for other in ids:
			var ov: ShipView = b.views[other]
			if _crosses(sv, false, ov, false) or _adjacent(sv, ov):
				return [id, other]
		ids.append(id)
	return []


func _adjacent(a: ShipView, b: ShipView) -> bool:
	var d := a.global_position - b.global_position
	return Vector2(d.x, d.z).length() < 17.33


func _crosses(a: ShipView, highlight_a: bool, b: ShipView, highlight_b: bool) -> bool:
	var ap := (a.ring if highlight_a else a.marker).global_position
	var bp := (b.ring if highlight_b else b.marker).global_position
	return Vector2(ap.x - bp.x, ap.z - bp.z).length() < a.mark_radius(highlight_a) + b.mark_radius(highlight_b) - 0.001


func _visible_crossings(b) -> int:
	var drawn: Array[ShipView] = []
	var crossings := 0
	for sv: ShipView in b.views.values():
		if sv.marker == null or not sv.is_visible_in_tree() or not (sv.marker.visible or sv.ring.visible):
			continue
		for ov in drawn:
			crossings += int(_crosses(sv, sv.ring.visible, ov, ov.ring.visible))
		drawn.append(sv)
	return crossings


func _round_three(b) -> void:
	var pair: Array[String] = _pick_close_pair(b)
	# Before the size law (RULEBOOK 7.10a, R491) these neighbours' footprints crossed; now the pair only has to be packed
	# on neighbouring hexes, and the crossing check below still proves no visible marks cross.
	_check(not pair.is_empty() and int(b.V["round"]) == 3, "the seed-10 relay has a real round-3 packed pair on neighbouring hexes")
	if pair.is_empty():
		quit(1)
		return
	# Freeze only the camera and inspect the same 3D views. Neither ships nor rules are repositioned.
	var lo := Vector3.INF
	var hi := -Vector3.INF
	var ids: Array[String] = []
	for id: String in b.views:
		var sv: ShipView = b.views[id]
		if not sv.dead and sv.visible:
			lo = lo.min(sv.global_position)
			hi = hi.max(sv.global_position)
			ids.append(id)
	var center := (lo + hi) * 0.5
	b.cam.t = center
	b.cam.r = 170.0
	b.cam.snap()
	var vs := root.get_visible_rect().size
	b._ship_plates(vs, Vector2(-10, -10), true)
	b._board_marks(true)
	var layer: PlateLayer = b.hud.plates_root
	# Issue 4128 (#003): b.sel is already shown in the bottom-left ship card, so it uses the compact plate.
	_check_readouts(b, ids, [], "camera 170, selected uses compact plate")
	var other: Array[String] = ids.filter(func(id: String) -> bool: return id != b.sel)
	var hovering: ShipView = b.views[other[0]]
	var pointer: Vector2 = b.cam.unproject_position(hovering.visual_position())
	b._ship_plates(vs, pointer, true)
	_check_readouts(b, ids, [other[0]], "hover promotes only the hovered ship while selected stays compact")
	b.target = other[1]
	b._ship_plates(vs, pointer, true)
	_check_readouts(b, ids, [other[0], other[1]], "the active target gets a full plate")
	b.aims = [{"tid": other[2], "guns": [0]}]
	b._ship_plates(vs, pointer, true)
	_check_readouts(b, ids, other, "the planned aim promotes the remaining non-selected marker")
	b.aims.clear()
	b.target = ""
	b._ship_plates(vs, Vector2(-10, -10), true)
	_check_readouts(b, ids, [], "clearing aim, target and hover restores all compact pips")
	_check(_visible_crossings(b) == 0, "adjacent ships %s no longer have crossing visible marks" % str(pair))
	var selected: Plate = layer.plates.get(b.sel)
	if selected != null and selected.visible:
		_check(not selected.full, "the selected ship uses the compact plate while shown in the bottom-left card")
		_check((b.views[b.sel] as ShipView).ring.visible, "the selected ship keeps its highlight")
		b.target = other[0]
		b._ship_plates(vs, Vector2(-10, -10), true)
		var full_plate: Plate = layer.plates.get(other[0])
		var normal_width := full_plate.size.x if full_plate != null else 0.0
		b.cam.t = (b.views[other[0]] as ShipView).visual_position()
		b.cam.r = 26.0
		b.cam.snap()
		b._ship_plates(vs, Vector2(-10, -10), true)
		_check(full_plate != null and full_plate.visible and full_plate.full and full_plate.size.x <= normal_width * 0.73,
			"camera 26 scales a full plate toward 70 percent")
		b.target = ""
		b.cam.t = center
		b.cam.r = 235.0
		b.cam.snap()
		b._ship_plates(vs, Vector2(-10, -10), true)
		_check_readouts(b, ids, [], "camera 235 keeps the selected ship and the rest as compact pips")
	else:
		_check(false, "round 3 has a visible selected plate")
	for id in b.views:
		var u: Dictionary = b.VU[id]
		if u["side"] == "enemy" and u["tpl"] == "c_reaver":
			b.target = id
			b.cam.r = 170
			b.cam.snap()
			b._ship_plates(vs, Vector2(-10, -10), true)
			b._board_marks(true)
			_check(layer._target.has_area() and not (b.views[id] as ShipView).marker.visible, "the targeted destroyer has brackets in place of its footprint")
			b.target = ""
			break
	_check_forced_crossing(b, pair)
	await _check_critical_hull_split(b, vs)
	_check_losses(b)
	await _check_playback(b, vs)
	quit(1 if fails else 0)


func _check_readouts(b, ids: Array[String], full: Array, label: String) -> void:
	var layer: PlateLayer = b.hud.plates_root
	var shown_full: Array[String] = []
	var shown_pips: Array[String] = []
	for id: String in layer.plates:
		var p: Plate = layer.plates[id]
		if p.visible:
			(shown_full if p.full else shown_pips).append(id)
	var expected_full := full.duplicate()
	var expected_pips := ids.filter(func(id: String) -> bool: return id not in full)
	for list in [shown_full, shown_pips, expected_full, expected_pips]:
		list.sort()
	_check(shown_full == expected_full and shown_pips == expected_pips,
		"%s, exact full/pip sets %s / %s" % [label, str(shown_full), str(shown_pips)])
	_check(layer.overlap_count() == 0 and b.hud.plate_names_under_panels() == 0,
		"%s, no readout or HUD intersections" % label)


func _check_forced_crossing(b, pair: Array[String]) -> void:
	# The size law (R491, R496) cleared this formation's crossings, so draw the packed pair at dreadnought length for one
	# pass, with nothing selected or aimed so only two ordinary footprints meet: they must cross, the battle's own
	# arbitration must hide exactly one, and both must come back once the pair is drawn at its real length again.
	var a: ShipView = b.views[pair[0]]
	var c: ShipView = b.views[pair[1]]
	var keep_sel: String = b.sel
	var keep_target: String = b.target
	b.select("")
	b.target = ""
	for v: ShipView in b.views.values():
		v.set_selected(false)
	b._board_marks(true)
	_check(not a.has_highlight() and not c.has_highlight() and a.marker.visible and c.marker.visible,
		"unselected, both footprints show before the forced crossing")
	var keep := [a.L, c.L]
	var big := HullTable.drawn_length("", "Dreadnought")
	a.L = big
	c.L = big
	_check(_crosses(a, false, c, false), "a dreadnought-length pair on neighbouring hexes has crossing footprints")
	b._board_marks(true)
	_check(int(a.marker.visible) + int(c.marker.visible) == 1 and _visible_crossings(b) == 0,
		"footprint arbitration hides exactly one of two crossing ordinary footprints")
	a.L = keep[0]
	c.L = keep[1]
	b._board_marks(true)
	_check(a.marker.visible and c.marker.visible and _visible_crossings(b) == 0, "both footprints come back at their real length")
	b.select(keep_sel)
	b.target = keep_target
	b._board_marks(true)


func _critical_mark_shown(sv: ShipView) -> bool:
	return sv != null and sv.critical_mark != null and sv.critical_mark.visible


func _check_critical_hull_split(b, vs: Vector2) -> void:
	# Issue 5273 (P1-03A): steady ivory split (#f0eade) strictly for critical surviving player warships at
	# 0 < 4 * displayed_hp <= maxHp, independent of selection/breathing, with native fades and suppressions.
	var players: Array[String] = []
	var enemy_id := ""
	for id: String in b.VU:
		var u: Dictionary = b.VU[id]
		if str(u.get("side", "")) == "player" and not bool(u.get("squadron", false)):
			players.append(id)
		elif enemy_id.is_empty() and str(u.get("side", "")) == "enemy":
			enemy_id = id
	players.sort()
	_check(players.size() >= 2 and not enemy_id.is_empty(), "critical split fixture has two player warships and an enemy")
	if players.size() < 2 or enemy_id.is_empty():
		return
	var pid := players[0]
	var other_pid := players[1]
	var sv: ShipView = b.views[pid]
	var other_sv: ShipView = b.views[other_pid]
	var enemy_sv: ShipView = b.views[enemy_id]
	var unit: Dictionary = b.api.unit(pid)
	var enemy_unit: Dictionary = b.api.unit(enemy_id)
	var keep_hp := float(unit["hp"])
	var keep_max := float(unit["maxHp"])
	var keep_fac := str(unit["fac"])
	var keep_enemy_hp := float(enemy_unit["hp"])
	var keep_sel := str(b.sel)
	var keep_r := float(b.cam.r)
	var keep_a := float(b.cam.a)
	var keep_b := float(b.cam.b)
	var keep_t: Vector3 = b.cam.t
	var keep_rings: bool = b._ov.ov_ship_rings

	# Threshold ladder 35 -> 30 -> 26 -> 25 -> 24 -> 26 -> 35 (plate red < 35%, ivory split <= 25%) + 135 maxHp boundary.
	unit["maxHp"] = 100.0
	b.cam.r = 170.0
	b.cam.snap()
	b.select(other_pid)
	var layer: PlateLayer = b.hud.plates_root
	for step in [[35.0, false, false], [30.0, true, false], [26.0, true, false], [25.0, true, true], [24.0, true, true]]:
		unit["hp"] = float(step[0])
		b._sync(b.api.view())
		b._ship_plates(vs, Vector2(-10, -10), true)
		b._board_marks(true)
		var plate: Plate = layer.plates.get(pid)
		var red_pips := plate != null and plate._hull_bar_color(float(plate.state["hull_fraction"])).is_equal_approx(Plate.GS.HULL_LOW)
		_check(red_pips == bool(step[1]) and _critical_mark_shown(sv) == bool(step[2]),
			"hull %.0f/100: red pips=%s, ivory split=%s" % [float(step[0]), str(step[1]), str(step[2])])
	_check(sv.critical_mark != null and sv.critical_mark.material_override is ShaderMaterial
		and sv.critical_mark_color().is_equal_approx(ShipView.CRITICAL_HULL_COL),
		"critical split uses solid ivory #f0eade on the existing mark shader")

	# Repair via real heal events: 24 -> 26 clears ivory split while red pips stay; 26 -> 35 clears red pips too.
	await b._play_event({"t": "heal", "unit": pid, "amount": 2.0, "hp": 26.0, "source": "damcon"})
	b._ship_plates(vs, Vector2(-10, -10), true)
	b._board_marks(true)
	var p_repaired: Plate = layer.plates.get(pid)
	_check(p_repaired != null and p_repaired._hull_bar_color(float(p_repaired.state["hull_fraction"])).is_equal_approx(Plate.GS.HULL_LOW)
		and not _critical_mark_shown(sv) and not sv.has_critical_hull(),
		"repair to 26/100 clears the ivory split while keeping red compact pips")
	await b._play_event({"t": "heal", "unit": pid, "amount": 9.0, "hp": 35.0, "source": "damcon"})
	b._ship_plates(vs, Vector2(-10, -10), true)
	b._board_marks(true)
	_check(p_repaired != null and p_repaired._hull_bar_color(float(p_repaired.state["hull_fraction"])).is_equal_approx(Plate.GS.TEXT)
		and not _critical_mark_shown(sv),
		"repair to 35/100 clears both red compact pips and the ivory split")

	# Exact integer-ratio boundary: for 135 maxHp, 34 stays clear (4 * 34 = 136 > 135) and 33 splits (4 * 33 = 132 <= 135).
	unit["maxHp"] = 135.0
	unit["hp"] = 34.0
	b._sync(b.api.view())
	b._board_marks(true)
	_check(not sv.has_critical_hull() and not _critical_mark_shown(sv), "135 maxHp: 34 HP stays clear")
	unit["hp"] = 33.0
	b._sync(b.api.view())
	b._board_marks(true)
	_check(sv.has_critical_hull() and _critical_mark_shown(sv), "135 maxHp: 33 HP shows the ivory split")

	# Cached layout reapply and staged hit timing (queued rules damage never leaks before displayed hit lands).
	unit["maxHp"] = 100.0
	unit["hp"] = 30.0
	b._sync(b.api.view())
	b._board_marks(true)
	b._board_marks(true)
	var layouts_before: int = b._mark_layouts
	unit["hp"] = 20.0
	b._board_marks(true)
	_check(not _critical_mark_shown(sv), "unlanded rules HP drop to 20 does not leak the ivory split early")
	b._apply_hit({"target": pid, "hull": 4.0, "shield": 0.0, "quad": 0})
	b._board_marks(true)
	_check(not _critical_mark_shown(sv), "staged hit to 26 displayed HP keeps the ivory split clear")
	b._apply_hit({"target": pid, "hull": 2.0, "shield": 0.0, "quad": 0})
	b._board_marks(true)
	_check(b._mark_layouts == layouts_before and _critical_mark_shown(sv),
		"staged hit to 24 displayed HP shows the ivory split even when board mark layout is cached")
	b.disp[pid]["hp"] = 26.0
	b._board_marks(true)
	_check(b._mark_layouts == layouts_before and not _critical_mark_shown(sv),
		"cached board mark layout reapplies displayed HP clear to 26 without rebuilding layout")
	# Real _sync bumps _disp_gen and replaces disp[id]; cached BoardMark rows must rebind without manual bumps.
	var old_disp: Dictionary = b.disp[pid]
	var gen_before: int = b._disp_gen
	var kept_marks = b._mark_inputs.duplicate()
	var pid_mark = null
	for m in kept_marks:
		if m.id == pid:
			pid_mark = m
			break
	unit["maxHp"] = 135.0
	unit["hp"] = 35.0
	b._sync(b.api.view())
	_check(b._disp_gen > gen_before and not is_same(b.disp[pid], old_disp),
		"real _sync bumps _disp_gen and replaces disp[id] with a fresh dictionary")
	b._mark_inputs = kept_marks
	var sync_layouts: int = b._mark_layouts
	b.disp[pid]["hp"] = 33.0
	b._board_marks(true)
	_check(b._mark_layouts == sync_layouts and pid_mark != null and is_same(pid_mark.crit_disp, b.disp[pid]) and _critical_mark_shown(sv),
		"cached BoardMark rebinds via _sync's _disp_gen bump and shows ivory split at 33/135")
	b.disp[pid]["hp"] = 34.0
	b._board_marks(true)
	_check(b._mark_layouts == sync_layouts and not _critical_mark_shown(sv),
		"cached BoardMark clears ivory split at 34/135 on the rebound disp dictionary")
	unit["maxHp"] = 100.0
	unit["hp"] = 24.0
	b._sync(b.api.view())
	b._board_marks(true)

	# Selected vs unselected persistence + ember ring breathing independence + all 6 factions including Chorus.
	b.select(other_pid)
	b._board_marks(true)
	_check(sv.marker.visible and not sv.ring.visible and _critical_mark_shown(sv),
		"unselected critical ally shows footprint and ivory split")
	b.select(pid)
	b._board_marks(true)
	_check(not sv.marker.visible and sv.ring.visible and _critical_mark_shown(sv),
		"selected critical ally hides mint circle while keeping ember ring and ivory split")
	var split_pos_before: Vector3 = sv.critical_mark.global_position
	var split_scale_before: Vector3 = sv.critical_mark.scale
	var keep_gt := float(b.game_t)
	b.game_t = 0.4
	b._breathe_ring(sv, true)
	_check(not is_equal_approx(sv.ring.scale.x, 1.0) and sv.critical_mark.scale.is_equal_approx(split_scale_before)
		and sv.critical_mark.global_position.is_equal_approx(split_pos_before),
		"ember ring breathing never scales or moves the ivory split")
	b.game_t = keep_gt
	b._breathe_ring(sv, false)
	for fac_id in ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]:
		_check(b.critical_hull_active({"side": "player", "fac": fac_id, "cls": "Cruiser", "squadron": false, "maxHp": 100.0}, 25.0),
			"critical split predicate holds identically for faction %s" % fac_id)
	unit["fac"] = "chorus"
	unit["hp"] = 25.0
	b._sync(b.api.view())
	b._board_marks(true)
	_check(_critical_mark_shown(sv), "Chorus player warship shows the same ivory split at 25/100")

	# Enemy, wing, wreck, dead, and ghost exclusions.
	enemy_unit["hp"] = 10.0
	b._sync(b.api.view())
	b._board_marks(true)
	_check(not enemy_sv.has_critical_hull() and not _critical_mark_shown(enemy_sv),
		"critical enemy warship never shows the ivory split")
	_check(not b.critical_hull_active({"side": "player", "fac": "sunward", "cls": "Squadron", "squadron": true, "maxHp": 10.0}, 1.0),
		"player strike wing is excluded from the critical split")
	var wing_sv := ShipView.new()
	wing_sv.set_process(false)
	wing_sv.squad_kind = "fighter"
	b.add_child(wing_sv)
	wing_sv._ring()
	wing_sv.set_marker(true)
	wing_sv.set_critical_hull(true)
	_check(not wing_sv.has_critical_hull() and not _critical_mark_shown(wing_sv),
		"ShipView rejects critical split on strike wings")
	wing_sv.queue_free()

	# Suppressions and restores: zoom fade (cam 26), cut overlay, rings off, cinema, player fire, and overlap.
	b.cam.r = 26.0
	b.cam.snap()
	b._board_marks(true)
	_check(not _critical_mark_shown(sv) and sv.critical_mark_color().a == 0.0,
		"ivory split fades out completely at camera 26")
	b.cam.r = 65.0
	b.cam.snap()
	b._board_marks(true)
	_check(_critical_mark_shown(sv) and sv.critical_mark_color().a > 0.05 and sv.critical_mark_color().a < 0.95,
		"ivory split follows the 75-to-55 zoom fade")
	b.cam.r = 170.0
	b.cam.snap()
	b._board_marks(true)
	_check(_critical_mark_shown(sv) and is_equal_approx(sv.critical_mark_color().a, 1.0),
		"ivory split restores cleanly at camera 170")
	sv.set_cut_overlay_alpha(0.0)
	_check(sv.critical_mark_color().a == 0.0, "ivory split follows cut overlay alpha fade")
	sv.set_cut_overlay_alpha(1.0)
	_check(is_equal_approx(sv.critical_mark_color().a, 1.0), "ivory split restores after cut overlay fade")
	b._ov.ov_ship_rings = false
	b._board_marks(true)
	_check(not _critical_mark_shown(sv), "rings-off hides the ivory split")
	b._ov.ov_ship_rings = true
	b._board_marks(true)
	_check(_critical_mark_shown(sv), "rings-on restores the ivory split")
	b._set_cinematic(true, false)
	b._board_marks(true)
	_check(not _critical_mark_shown(sv), "cinema mode hides the ivory split")
	b._set_cinematic(false, false)
	b._board_marks(true)
	_check(_critical_mark_shown(sv), "leaving cinema mode restores the ivory split")
	var fire_land := {"t_id": enemy_id}
	b._aim_on(pid, enemy_id, fire_land)
	_check(not _critical_mark_shown(sv), "player fire immediately hides the ivory split")
	b._board_marks(true)
	_check(not _critical_mark_shown(sv), "player fire keeps the ivory split hidden across board mark updates")
	b._aim_off(fire_land)
	b._board_marks(true)
	_check(_critical_mark_shown(sv), "ending player fire restores the ivory split")
	# Forced overlap: select the other player ship so the critical ally loses arbitration, then restore.
	b.select(other_pid)
	var keep_l0 := sv.L
	var keep_l1 := other_sv.L
	sv.L = 400.0
	other_sv.L = 400.0
	b._board_marks(true)
	_check(not sv.marker.visible and not _critical_mark_shown(sv), "overlap filtering hides the blocked critical split")
	sv.L = keep_l0
	other_sv.L = keep_l1
	b._board_marks(true)
	_check(sv.marker.visible and _critical_mark_shown(sv), "clearing overlap restores the ivory split")

	# Six-facing real-hull-bounds clearance (cruiser, battleship, two-hex dreadnought) + global capsule containment + orbit levelness + reuse reset.
	b.cam.t = Vector3.ZERO
	b.cam.a = -PI * 0.5
	b.cam.b = 0.98
	b.cam.r = 170.0
	b.cam.snap()
	var hull_specs := [
		["cruiser", Vector3(8.65, 1.6, 2.5), false],
		["battleship", Vector3(10.0, 2.0, 3.0), false],
		["two_hex_dreadnought", Vector3(17.32, 2.2, 3.2), true],
	]
	var two_hex_sv: ShipView = null
	for spec in hull_specs:
		var probe := ShipView.new()
		probe.set_process(false)
		probe.flight_half = spec[1]
		probe.foot_shift = Vector3(HullTable.HEX_ACROSS * 0.5, 0.0, 0.0) if bool(spec[2]) else Vector3.ZERO
		probe.hull = Node3D.new()
		probe.add_child(probe.hull)
		b.add_child(probe)
		probe._ring()
		probe.set_marker(true)
		probe.set_critical_hull(true)
		probe.set_mark_visibility(true, false)
		var geom_ok := probe.critical_mark != null and probe.critical_mark.visible
		for f in 6:
			var yaw := ShipView.yaw_of(f)
			probe.snap_to(Vector3.ZERO, yaw)
			var mxf: Transform3D = probe.critical_mark.global_transform
			var box_center: Vector3 = probe.to_global(probe.foot_shift) + Vector3.UP * probe.hull_lift
			var box_basis := Basis(Vector3.UP, yaw)
			var cells := probe.mark_cells()
			# Verify levelness at default camera and zero hull occlusion for every bar corner.
			geom_ok = geom_ok and absf(angle_difference(probe.critical_mark.global_rotation.y, 0.0)) < 0.001
			var cam_pos: Vector3 = b.cam.global_position
			for c in ShipView._CRIT_CORNERS:
				var wp := mxf * Vector3(c.x, 0.0, c.y)
				if ShipView._ray_hits_box(cam_pos, wp, box_center, box_basis, probe.flight_half):
					geom_ok = false
				# Project corner along camera ray onto board plane y = hull_lift - 0.25 and verify strict capsule containment (r <= 6.95).
				var dir: Vector3 = wp - cam_pos
				var pt: Vector3 = cam_pos + dir * (((probe.hull_lift - 0.25) - cam_pos.y) / dir.y)
				var p2 := Vector2(pt.x, pt.z)
				var spine_d := p2.distance_to(cells[0])
				if cells.size() > 1:
					var seg := cells[1] - cells[0]
					var proj := clampf((p2 - cells[0]).dot(seg) / seg.length_squared(), 0.0, 1.0)
					spine_d = p2.distance_to(cells[0] + seg * proj)
				if spine_d > 6.95:
					geom_ok = false
			if bool(spec[2]):
				# Assert global position stays anchored around the true two-cell footprint center (foot_shift).
				var foot_center := probe.to_global(probe.foot_shift)
				var d_foot := Vector2(mxf.origin.x - foot_center.x, mxf.origin.z - foot_center.z).length()
				geom_ok = geom_ok and d_foot <= 6.65
		_check(geom_ok, "%s keeps level, unoccluded, inside-capsule ivory split across all six facings" % str(spec[0]))
		if bool(spec[2]):
			two_hex_sv = probe
		else:
			probe.queue_free()
	# Verify camera orbit keeps the ivory split level to the orbited screen horizontal axis.
	b.cam.a = -PI * 0.5 + 0.65
	b.cam.snap()
	two_hex_sv.snap_to(Vector3.ZERO, ShipView.yaw_of(1))
	var orb_rx := Vector3(b.cam.global_basis.x.x, 0.0, b.cam.global_basis.x.z).normalized()
	_check(two_hex_sv.critical_mark.global_basis.x.normalized().is_equal_approx(orb_rx),
		"orbiting the camera keeps the ivory split level on screen")
	b.cam.a = -PI * 0.5
	b.cam.snap()
	two_hex_sv.die(true)
	_check(not two_hex_sv.has_critical_hull() and not _critical_mark_shown(two_hex_sv), "wreck clears and hides the ivory split")
	two_hex_sv.revive()
	_check(not two_hex_sv.has_critical_hull() and not _critical_mark_shown(two_hex_sv), "revive starts with critical split reset")
	two_hex_sv.set_critical_hull(true)
	two_hex_sv.set_marker(false)
	_check(not two_hex_sv.has_critical_hull() and not _critical_mark_shown(two_hex_sv), "switching side on reuse clears the ivory split")
	two_hex_sv.queue_free()

	# Restore the fixture state cleanly for the remaining loss and playback checks.
	unit["maxHp"] = keep_max
	unit["hp"] = keep_hp
	unit["fac"] = keep_fac
	enemy_unit["hp"] = keep_enemy_hp
	b._ov.ov_ship_rings = keep_rings
	b.cam.t = keep_t
	b.cam.a = keep_a
	b.cam.b = keep_b
	b.cam.r = keep_r
	b.cam.snap()
	b.select(keep_sel)
	b._sync(b.api.view())
	b._ship_plates(vs, Vector2(-10, -10), true)
	b._board_marks(true)


func _check_losses(b) -> void:
	# Break a real ship's mid and engines through the rules. No invented HP or disabled weapon list.
	var id: String = b.sel
	var unit = b.api.unit(id)
	if unit == null or not unit.get("sec") is Dictionary:
		_check(false, "a selected ship exists for the loss check")
		return
	for key in ["mid", "eng"]:
		b.api.R.damageSection(unit, key, unit["sec"][key]["max"], null)
	b._sync(b.api.view())
	var parts: Array[Dictionary] = b._plate_state[id]["sections"]
	var losses := Sections.losses(parts)
	_check(parts[1]["lost"] and parts[2]["lost"] and losses.size() == 2, "two actual lost sections produce loss cells and sentences")
	_check(not losses.is_empty() and b._panel_info()["section_losses"] == losses, "KEEL uses the same full loss sentences as the plate")
	b._refresh_ui()
	b.hud.ledger.ensure_layout()
	var drawn: Array = b.hud.ledger.items
	_check(drawn.any(func(item): return str(item["t"]).begins_with("Mid lost")),
		"the KEEL loss is drawn standing, not only in a tip")


func _check_playback(b, vs: Vector2) -> void:
	var attacker: String = b.sel
	var target: String = ""
	for id in b.VU:
		if b.VU[id]["side"] == "enemy":
			target = id
			break
	var unit: Dictionary = b.api.unit(target)
	unit["fac"] = "eclipse"
	unit["hp"] = unit["maxHp"]
	unit["shMax"] = 100.0
	unit["shp"] = unit["shMax"]
	b.api.R.syncShields(unit)
	b._sync(b.api.view())
	b.api.take_events()
	var full_hull := float(unit["hp"])
	var max_hp := float(unit["maxHp"])
	var key := "prow"
	unit["_calledSec"] = key
	var full_section := float(unit["sec"][key]["hp"])
	var groups: Array = []
	var hits: Array[Dictionary] = []
	var expected: Array[Vector3] = []
	for damage in [16.0, 24.0]:
		b.api.R.applyHit(b.api.unit(attacker), {"k": "lance", "pierce": 0.6, "crit": -100}, unit, damage, 0)
		for event in b.api.take_events():
			if event["t"] in ["hit", "section_down", "shield_down"]:
				groups.append(event)
			if event["t"] == "hit":
				hits.append(event)
		expected.append(Vector3(float(unit["hp"]), float(unit["shp"]), float(unit["sec"][key]["hp"]) / float(unit["sec"][key]["max"])))
	unit.erase("_calledSec")
	_check(hits.size() == 2 and expected[0].x < full_hull and expected[0].x > expected[1].x
		and expected[0].y < 100.0 and expected[0].y > expected[1].y
		and float(unit["sec"][key]["max"]) * expected[0].z < full_section and expected[0].z > expected[1].z,
		"the fixture records two distinct real hull, shield and section impacts")
	if hits.size() != 2:
		return
	b.cine = "off"
	var fire := {"t": "fire", "unit": attacker, "target": target, "kind": "lance", "weapon_id": "lance",
		"name": "Playback probe", "shots": [true, true], "quad": 0}
	b._play_fire(fire, groups)
	var layer: PlateLayer = b.hud.plates_root
	var kept: Plate = layer.plates[target]
	for i in expected.size():
		var want := expected[i]
		var started := Time.get_ticks_msec()
		while float(b.disp[target]["hp"]) > want.x and Time.get_ticks_msec() - started < 3000:
			await process_frame
		b._ship_plates(vs, Vector2(-10, -10), false)
		var meter := Vector3(float(kept.state["hull_fraction"]) * max_hp,
			float(kept.state["shield"]), float(kept.state["sections"][0]["fraction"]))
		_check(kept.visible and not kept.full and meter.is_equal_approx(want) and float(b.VU[target]["hp"]) == full_hull,
			"impact %d updates the standing pips before the next impact or final sync (got %s, wanted %s)" % [i + 1, meter, want])

	b.api.R.damageSection(unit, "mid", unit["sec"]["mid"]["max"], null)
	for event in b.api.take_events():
		if event["t"] in ["section_down", "shield_down"]:
			await b._play_event(event)
	b._ship_plates(vs, Vector2(-10, -10), false)
	_check(kept.state["generator_lost"] and kept.state["sections"][1]["lost"] and kept.state["shield"] == 0.0,
		"the generator loss hatches and empties the displayed shared pool before sync")

	unit["dead"] = true
	unit["hp"] = 0
	unit["riseAt"] = int(b.V["round"]) + 1
	b.cine = "all"
	b.kill_cam = true
	b._play_death({"unit": target, "by": attacker, "cause": "blast"}, b.api.view())
	var sv: ShipView = b.views[target]
	sv.hide()   # The effect may hide the destroyed model before the hold releases.
	b._step_cut_overlays(1.0)
	b._ship_plates(vs, Vector2(-10, -10), false)
	var visible_ids := []
	var marker_count := 0
	for id in layer.plates:
		var p: Plate = layer.plates[id]
		if p.is_visible_in_tree() and p.modulate.a > 0.99 and layer.modulate.a > 0.99:
			if p.full:
				visible_ids.append(id)
			else:
				marker_count += 1
	_check(sv.dead and not b.cine_saved.is_empty() and b._cut_overlay_alpha == 0.0,
		"the real death handler runs with a fully faded board overlay")
	_check(marker_count == 0 and visible_ids.size() == 2 and attacker in visible_ids and target in visible_ids
		and layer.plates[target] == kept and kept.state["hull_fraction"] == 0.0
		and b.hud.plate_names_under_panels() == 0,
		"only the attacker and killed target plates remain readable through the cut-in")
	b.hud.show_tip("Cut-in board hover", vs * 0.5)
	b.hud._ledger_tip("Cut-in shelf hover", vs * 0.5)
	_check(not b.hud.tip.visible and not b.hud.dtip.visible, "main's cut-in tip guards still hold")

	var readable_throughout := true
	var hold_frames := 0
	while not b.cine_saved.is_empty():
		await process_frame
		if not b.cine_saved.is_empty():
			b._ship_plates(vs, Vector2(-10, -10), false)
			var source: Plate = layer.plates.get(attacker)
			readable_throughout = readable_throughout and layer.modulate.a == 1.0 \
				and kept.visible and kept.full and source != null and source.visible and source.full \
				and layer.overlap_count() == 0
			hold_frames += 1
	_check(hold_frames > 0 and readable_throughout, "both plates stay visible as the kill camera settles and holds")
	_check(not layer.plates.has(target) and sv.has_meta("plate_off"),
		"the target's plate is removed as the kill hold releases")

	b._sync(b.api.view())   # The view is dead until the next batch ends, even as the rise plays.
	b.api.take_events()
	if not b.api.R.legionRise(unit, true):
		_check(false, "the killed Eclipse ship finds a hex to reassemble")
		return
	var risen: Array = b.api.take_events().filter(func(e): return e["t"] == "risen")
	if risen.is_empty():
		_check(false, "the rules emit the Eclipse rise")
		return
	b._reassemble(risen[0], b.api.view())
	b.cam.t = sv.visual_position()
	b.cam.r = 170.0
	b.cam.snap()
	b._step_cut_overlays(1.0)
	b._ship_plates(vs, Vector2(-10, -10), false)
	var new_plate: Plate = layer.plates.get(target)
	_check(new_plate != null and new_plate.visible and not new_plate.full and not sv.has_meta("plate_off")
		and is_equal_approx(float(new_plate.state["hull_fraction"]), float(unit["hp"]) / max_hp)
		and is_equal_approx(float(new_plate.state["sections"][1]["fraction"]), float(unit["sec"]["mid"]["hp"]) / float(unit["sec"]["mid"]["max"]))
		and not new_plate.state["generator_lost"] and new_plate.state["shield"] == 0.0,
		"Eclipse reassembly recreates the marker with restored hull and sections before sync")
	if new_plate == null:
		return
	var old_display: Dictionary = b.disp[target]
	b._sync(b.api.view())
	b._land_hit(target, hits[0], 0, {"t_id": target, "display": old_display, "left": 1,
		"ended": false, "numbers": false, "break_k": -1})
	b._ship_plates(vs, Vector2(-10, -10), false)
	_check(is_equal_approx(float(new_plate.state["hull_fraction"]), float(unit["hp"]) / max_hp)
		and new_plate.state["shield"] == 0.0, "an old volley cannot apply its damage again after sync")
