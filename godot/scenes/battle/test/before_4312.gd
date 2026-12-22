extends "res://scenes/battle/battle.gd"
# The marks, plates, edge guides and ship build of 38da911b5, comments left out, as battle_perf_4312_check.gd's reference.
# Frozen: it only says what the battle drew and cost before issue 4312. Nothing in the game loads it.

var _board_cells_xz := PackedVector2Array()


func _board_far(p: Vector3) -> float:
	if _board_cells_xz.size() != board.cells.size():
		_board_cells_xz.clear()
		for c in board.cells:
			var w: Vector3 = board.hex_world(float(c["q"]), float(c["r"]))
			_board_cells_xz.append(Vector2(w.x, w.z))
	var far := 0.0
	var p2 := Vector2(p.x, p.z)
	for c in _board_cells_xz:
		far = maxf(far, p2.distance_squared_to(c))
	return sqrt(far)


func _drawn_hull_hex(p: Vector2, plate_hover := false) -> Vector2i:
	var best := Vector2i(99999, 99999)
	var best_on_hull := false
	var best_px := 2147483647
	var best_depth := INF
	for id in views:
		var sv: ShipView = views[id]
		if not is_instance_valid(sv) or sv.dead or not sv.is_visible_in_tree() or not VU.has(id):
			continue
		var u: Dictionary = VU[id]
		var c := sv.visual_position()
		var pc: PlateProjection = _plate_proj_cache.get(id) if plate_hover else null
		var wing := bool(u.get("squadron", false))
		if pc != null and pc.miss == p and pc.wing == wing:
			var pivot := sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
			if pc.matches(sv, c, sv.global_basis, pivot, _plate_cam_gen):
				pc.checked_pass = _plate_pass
				continue
		if cam.is_position_behind(c):
			continue
		var sc: Vector2 = cam.unproject_position(c)
		var nearest := sc
		if not wing:
			var axis := _hull_half_axis(sv) * 0.72
			if not cam.is_position_behind(c + axis) and not cam.is_position_behind(c - axis):
				var bow: Vector2 = cam.unproject_position(c + axis)
				var stern: Vector2 = cam.unproject_position(c - axis)
				if not bow.is_equal_approx(stern):
					nearest = Geometry2D.get_closest_point_to_segment(p, bow, stern)
		var pixels_per_unit := sc.distance_to(cam.unproject_position(c + cam.global_basis.x))
		var body := (sv.L * 0.5 if wing else minf(sv.half_w, sv.L * 0.15)) * sv._rest_k
		var reach := 5.0 if wing else clampf(sv.half_w, sv.L * 0.10, sv.L * 0.20) * sv._rest_k
		var d := p.distance_to(nearest)
		var margin := d - maxf(4.0, reach * pixels_per_unit)
		if margin > 0.0:
			if pc != null and margin > 2.0 + pixels_per_unit * (0.08 + sv.L * sv._rest_k * 0.02):
				pc.miss = p
				pc.wing = wing
			continue
		var on_hull := d <= body * pixels_per_unit
		var px := roundi(d)
		var depth: float = -cam.to_local(c).z
		if on_hull:
			if best_on_hull and depth >= best_depth:
				continue
		elif best_on_hull or px > best_px or (px == best_px and depth >= best_depth):
			continue
		best_on_hull = on_hull
		best_px = px
		best_depth = depth
		best = Vector2i(int(u["q"]), int(u["r"]))
	return best


func _ship_plates(vs: Vector2, mouse: Vector2, show_up: bool) -> void:
	_plate_pass += 1
	var cam_xf := cam.get_camera_transform()
	var cam_proj := cam.get_camera_projection()
	if cam_xf != _plate_cam_xf or cam_proj != _plate_cam_proj or vs != _plate_cam_vs:
		_plate_cam_xf = cam_xf
		_plate_cam_proj = cam_proj
		_plate_cam_vs = vs
		_plate_cam_gen += 1
	var cutting := not cine_saved.is_empty()
	var kill_cut := cutting and not _cut_plate_target.is_empty()
	var screen := Rect2(Vector2.ZERO, vs)
	var screen_pad := screen.grow(50.0)
	var hover_id := ""
	if not cutting and screen.has_point(mouse) and not hud.over_ui(mouse):
		var h := _ray_hex(mouse, true)
		hover_id = str(_unit_at(h.x, h.y).get("id", ""))
		if hover_id.is_empty():
			hover_id = hud.plates_root.hovered_ship(mouse)
	var target_box := Rect2()
	var bracket_id := ""
	var bracket_firing := false
	if not kill_cut:
		if not _fire_aim.is_empty():
			bracket_id = str(_fire_aim.get("t", ""))
			bracket_firing = true
		elif not aim.is_empty():
			bracket_id = str(aim.get("t", ""))
			bracket_firing = true
		elif target != "":
			bracket_id = target
		elif _pinned_uid != "" and VU.has(_pinned_uid) and str(VU[_pinned_uid].get("side", "")) == "enemy":
			bracket_id = _pinned_uid
	var aim_tid := str(aim.get("t", ""))
	var pinned_target_id := "" if cutting else _hud_pinned_target_id()
	var card_hover_id := ""
	if not cutting and is_instance_valid(hud) and hud.get("target_card") != null \
			and hud.target_card.hover_pill != null and hud.target_card.hover_pill.visible:
		card_hover_id = str(hud.target_card.hover_data.get("id", ""))
	var deck_id := ""
	if not cutting and hud.ledger != null and not hud.ledger.playing and hud.ledger.is_visible_in_tree():
		deck_id = str(hud.ledger.ship.get("id", ""))
	for id in views:
		var sv: ShipView = views[id]
		var sid := str(id)
		var u: Dictionary = VU[id] if VU.has(id) else _EMPTY_PLATE_DICT
		var cut_target: bool = kill_cut and id == _cut_plate_target
		var in_cut: bool = cut_target or (kill_cut and id == _cut_plate_attacker)
		var cut_hidden := (kill_cut and not in_cut) or (cutting and not kill_cut and _cut_overlay_alpha <= 0.0)
		if u.is_empty() or (not cut_target and (sv.dead or not sv.visible)) or cut_hidden:
			_plate_proj_cache.erase(id)
			hud.plates_root.set_ship_live(sid, Vector2.ZERO, _EMPTY_PLATE_DICT, false, false, false, false,
				0.0, 0.0, -1, false, cam.r, hud.k, 0)
			continue
		var aimed: bool = _aimed(id) or sid == aim_tid
		var pinned_here: bool = not cutting and pinned_target_id == sid
		var hovered_by_card: bool = not cutting and card_hover_id == sid
		var shown_in_deck := deck_id == sid
		var full: bool = in_cut or (not pinned_here and not hovered_by_card and not (shown_in_deck and id == sel) \
			and (id == sel or id == hover_id or id == target or aimed))
		var flags := int(id == sel) | (int(id == hover_id) << 1) | (int(aimed) << 2) | (int(full) << 3) \
			| (int(sv.dead) << 4) | (int(in_cut) << 5) | (int(hovered_by_card) << 6) | (int(pinned_here) << 7)
		var pc: PlateProjection = _plate_proj_cache.get(id)
		if pc == null:
			pc = PlateProjection.new()
			_plate_proj_cache[id] = pc
		var refresh := pc.state != flags
		if not refresh and pc.checked_pass != _plate_pass:
			var pivot := sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
			refresh = not pc.matches(sv, sv.visual_position(), sv.global_basis, pivot, _plate_cam_gen)
		if refresh:
			var position_3d := sv.visual_position()
			_plate_projections += 1
			pc.generation = _plate_cam_gen
			pc.miss = Vector2.INF
			pc.center = position_3d
			pc.facing = sv.global_basis
			pc.pivot = sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
			pc.yaw = sv._rest_y
			pc.scale = sv._rest_k
			pc.size = Vector3(sv.L, sv.half_w, sv.half_h)
			pc.state = flags
			pc.behind = cam.is_position_behind(position_3d)
			pc.anchor = Vector2.INF
			pc.box = Rect2()
			pc.box_ready = false
			if not pc.behind:
				pc.anchor = cam.unproject_position(position_3d)
				if screen_pad.has_point(pc.anchor):
					pc.lifted = cam.unproject_position(position_3d + Vector3(0, 3.0 + sv.L * 0.18, 0))
					pc.box = _ship_hull_box(sv, vs)
					pc.box_ready = true
		var behind := pc.behind
		var ship_sp := pc.anchor
		var hull_box := pc.box
		var sp: Vector2
		if behind or not screen_pad.has_point(ship_sp):
			if not in_cut:
				hud.plates_root.set_ship_live(sid, Vector2.ZERO, _EMPTY_PLATE_DICT, false, false, false, false,
					0.0, 0.0, -1, false, cam.r, hud.k, 0)
				continue
			var edge_sp := ship_sp
			if behind:
				edge_sp = Vector2(0.0 if cam.to_local(pc.center).x < 0.0 else vs.x, vs.y * 0.5)
			elif not pc.box_ready:
				hull_box = _ship_hull_box(sv, vs)
				pc.box = hull_box
				pc.box_ready = true
			sp = edge_sp.clamp(Vector2.ZERO, vs)
		else:
			sp = ship_sp + (pc.lifted - ship_sp).limit_length((36.0 if full else 15.0) * hud.k)
		var base_state: Dictionary = _plate_state[id]
		var friend: bool = bool(base_state["friend"])
		var d: Dictionary = disp[id] if disp.has(id) else _EMPTY_PLATE_DICT
		var up: bool = not cutting and show_up and sid == sel and friend
		var disabled: bool = bool(d.get("regenLock", false)) or bool(u.get("shieldOff", false))
		var crippled: bool = bool(u.get("engHit", false))
		if not crippled:
			var parts: Array[Dictionary] = base_state["sections"]
			for part: Dictionary in parts:
				if bool(part["lost"]):
					crippled = true
					break
		var spent: bool = bool(u.get("activated", false))
		var shield: float = float(d.get("shp", 0.0))
		var hull_fraction: float = clampf(float(d["hp"] if d.has("hp") else u["hp"]) / maxf(1.0, float(u["maxHp"])), 0.0, 1.0)
		var odds: int = int(plate_odds.get(sid, -1)) if not friend else -1
		var priority: int = 4 if cut_target else (3 if in_cut or sid == sel else (2 if full else 0))
		hud.plates_root.set_ship_live(sid, sp, base_state, up, disabled, crippled, spent, shield, hull_fraction, odds,
			full, cam.r, hud.k, priority, hull_box if not behind else Rect2())
		if sid == bracket_id and not kill_cut and not friend:
			target_box = _ship_target_box(sv, vs)
	if not cutting and is_instance_valid(hud) and hud.get("target_card") != null and is_instance_valid(hud.target_card):
		var pin_id := _hud_pinned_target_id()
		var pin_sp := _ship_screen_pos(pin_id) if _hud_is_target_pinned() else Vector2.INF
		var hov_sp := _ship_screen_pos(_hover_uid) if _hover_uid != "" else Vector2.INF
		var pin_box := _ship_keepout_box(pin_id) if _hud_is_target_pinned() else Rect2()
		var hov_box := _ship_keepout_box(_hover_uid) if _hover_uid != "" else Rect2()
		hud.update_target_card_anchors(pin_sp, hov_sp, pin_box, hov_box)
	var blockers: Array = hud.label_blockers()
	var keep: Rect2 = hud.wave_ghost_box()
	if keep.has_area():
		blockers = blockers.duplicate()
		blockers.append(keep)
	hud.plates_root.place(blockers, vs, hud.k, target_box, bracket_firing, -1 if keep.has_area() else hud.label_blockers_rev())


func _board_marks(show_up: bool) -> void:
	var shown: Array[BoardMark] = []
	var dirty := false
	var death_sig: Array = []
	var death_count := 0
	var count := 0
	var pulse: BoardMark
	var old_radius := 0.0
	var hud_vis := hud != null and hud.visible
	var zoom_alpha := smoothstep(55.0, 75.0, cam._cr)
	var player_firing := not _fire_aim.is_empty()
	var fire_tid := str(_fire_aim.get("t", ""))
	var aim_tid := str(aim.get("t", ""))
	if _fan_edge_mat != null:
		_fan_edge_mat.albedo_color.a = zoom_alpha
	if is_instance_valid(fan_root):
		fan_root.visible = zoom_alpha > 0.001
	if is_instance_valid(efan_root):
		efan_root.visible = zoom_alpha > 0.001
	for id in views:
		var sv: ShipView = views[id]
		var sid := str(id)
		sv.step_board_mark_alpha(game_t, zoom_alpha)
		if sv.dead:
			_retire_dead_plate(sid, sv)
			if zoom_alpha > 0.0 and sv.visible and gfx != null:
				var dying = gfx.ship(sid)
				if dying != null and dying.has_meta("death_start") and (not dying.death_fx_done or dying.death_core_pending):
					var center: Vector3 = dying.to_world(dying.hull.c)
					var half_span := 0.5 * Vector3(dying.hull.L, dying.hull.H, dying.hull.W).length()
					if death_count == _mark_death_excl.size():
						_mark_death_excl.append(BoardMark.new())
					var exclusion := _mark_death_excl[death_count]
					death_count += 1
					var dcells := sv.mark_cells() if sv.foot_shift.x > 0.0 else PackedVector2Array([Vector2(center.x, center.z)])
					exclusion.cells = dcells
					exclusion.radius = half_span
					shown.append(exclusion)
					death_sig.append(sid)
					death_sig.append(dcells)
					death_sig.append(half_span)
			continue
		_breathe_ring(sv, show_up and id == sel and not player_firing)
		if showcase or warming or not sv.visible or sv.marker == null or sv.ring == null:
			continue
		var selected := sv.has_highlight()
		var rank: int = 3 if aim_tid == sid else (2 if sid == sel else int(selected))
		var highlight := not player_firing and selected
		var pinned_enemy := sid == _pinned_uid and VU.has(sid) and str(VU[sid].get("side", "")) == "enemy"
		var hide_target_foot := (sid == target or sid == fire_tid or pinned_enemy) and hud_vis
		var footprint := not player_firing and not highlight and not hide_target_foot
		var radius := sv.mark_radius(highlight)
		if count == _mark_inputs.size():
			_mark_inputs.append(BoardMark.new())
		var mark := _mark_inputs[count]
		count += 1
		var cells := mark.cells
		var stern := sv.global_position
		if sv.foot_shift.x > 0.0:
			var bow := sv.to_global(sv.foot_shift * 2.0)
			if cells.size() != 2 or cells[0] != Vector2(stern.x, stern.z) or cells[1] != Vector2(bow.x, bow.z):
				cells = sv.mark_cells()
		elif cells.size() != 1 or cells[0] != Vector2(stern.x, stern.z):
			cells = sv.mark_cells()
		if mark.view != sv or mark.id != sid or mark.rank != rank or mark.highlight != highlight \
				or mark.footprint != footprint or mark.cells != cells:
			dirty = true
			mark.view = sv
			mark.id = sid
			mark.rank = rank
			mark.highlight = highlight
			mark.footprint = footprint
			mark.cells = cells
		if mark.radius != radius:
			if pulse != null:
				dirty = true
			pulse = mark
			old_radius = mark.radius
			mark.radius = radius
	if death_sig != _mark_death_sig:
		_mark_death_sig = death_sig
		dirty = true
	_marks_had_death = death_count > 0
	if count != _mark_inputs.size():
		_mark_inputs.resize(count)
		dirty = true
	if not dirty and pulse != null:
		for other in _mark_inputs:
			if other != pulse and _marks_overlap(pulse.cells, old_radius, other) != _marks_overlap(pulse.cells, pulse.radius, other):
				dirty = true
				break
	if dirty:
		_mark_layouts += 1
		var ordered := _mark_inputs.duplicate()
		ordered.sort_custom(_marks_sort_cb)
		for mark: BoardMark in ordered:
			mark.blocked = false
			if not mark.footprint and not mark.highlight:
				continue
			for other in shown:
				if _marks_overlap(mark.cells, mark.radius, other):
					mark.blocked = true
					break
			if not mark.blocked:
				shown.append(mark)
	for mark in _mark_inputs:
		mark.view.set_mark_visibility(mark.footprint and not mark.blocked, mark.highlight and not mark.blocked)


func _step_battle_framing() -> void:
	var guides: Array[Dictionary] = []
	if bot or warming or ended or quitting or retiring or _battle_modal_open() or not cine_saved.is_empty() or not torp_ft.is_empty():
		hud.set_edge_guides(guides)
		return
	var visible: Dictionary = hud.battle_frame(false, false)
	if visible != _visible_frame or hud.k != _frame_scale:
		_visible_frame = visible
		_frame_scale = hud.k
		_visible_regions = CamRig.clear_regions(visible.area, visible.covers)
		var frame: Dictionary = hud.battle_frame()
		_frame_area = frame.area
		_frame_regions = CamRig.clear_regions(frame.area, frame.covers)
	if not showcase:
		board.place_relay_label(cam, visible.covers)
	var regions := _frame_regions
	if not opening and _follow_ship != "" and cam_director.can_follow(game_t) and not (cam is CamRig and cam.manual_camera_active()) and is_instance_valid(views.get(_follow_ship)) and not views[_follow_ship].dead:
		var victim := str(aim.get("t", "")) if aim.get("a", "") == _follow_ship else ""
		var victim_hidden: bool = is_instance_valid(views.get(victim)) and not views[victim].dead and not cam.sees_clear(_pos(victim), regions)
		if victim_hidden or not cam.sees_clear(_pos(_follow_ship), regions):
			_frame_pair(_follow_ship, victim, regions)
	var visible_regions := _visible_regions
	var objective_id := _moving_objective_id()
	var goal := _fixed_objective
	if is_instance_valid(views.get(objective_id)) and not views[objective_id].dead:
		goal = _pos(objective_id)
	if goal != Vector3.INF and not cam.sees_clear(goal, visible_regions):
		var guide: Dictionary = cam.edge_guide(goal, _frame_area, regions)
		if not guide.is_empty():
			guide["objective"] = true
			guide["count"] = 0
			guides.append(guide)
	for u in V.get("units", []):
		var id := str(u["id"])
		if u["side"] != "enemy" or u["dead"] or u["squadron"] or id == objective_id:
			continue
		if not is_instance_valid(views.get(id)) or views[id].dead or not views[id].visible:
			continue
		var p := _pos(id)
		if cam.sees_clear(p, visible_regions):
			continue
		var guide: Dictionary = cam.edge_guide(p, _frame_area, regions)
		if guide.is_empty():
			continue
		var grouped := false
		for g in guides:
			if g.get("objective", false):
				continue
			if (g.at as Vector2).distance_to(guide.at) < hud.s(49):
				g["count"] += 1
				grouped = true
				break
		if not grouped:
			guide["count"] = 1
			guides.append(guide)
	hud.set_edge_guides(guides)


func _install_ship(gen: int, install: Dictionary, total: int) -> bool:
	var u: Dictionary = install.unit
	var sv: ShipView = install.view
	var pm_was: Node.ProcessMode = install.mode
	var analysis: Dictionary = install.get("analysis", {})
	load_ship_code = sv.code
	if not analysis.is_empty():
		var tid := int(analysis.geometry.tid)
		var wait_at := Time.get_ticks_usec()
		_ls_mark("hull worker poll", wait_at)
		while tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			if Time.get_ticks_msec() >= install.deadline:
				_load_worker_timeout("hull analysis " + sv.code)
				return false
			if not await _ls_yield(gen, true):
				return false
		_ls["wait"] += Time.get_ticks_usec() - wait_at
	if not await _ls_yield(gen):
		return false
	if not _hull_analyses.is_empty() and is_same(_hull_analyses[0], install):
		_hull_analyses.pop_front()
	var prof0: Dictionary = (gfx.prof as Dictionary).duplicate() if gfx != null and "prof" in gfx else {}
	var tr := Time.get_ticks_usec()
	_ls_mark("register effects", tr)
	_register_fx_ship(u, sv, analysis, bool(install.get("rest_ready", false)))
	sv.process_mode = pm_was
	var fx_us := Time.get_ticks_usec() - tr
	_ls["fx"] += fx_us
	if fx_us > _ls["worst_fx"]:
		_ls["worst_fx"] = fx_us
		_ls["worst_fx_code"] = sv.code
		var parts := {}
		if gfx != null and "prof" in gfx:
			for k in gfx.prof:
				if str(k).begins_with("add:"):
					var d := int(gfx.prof[k]) - int(prof0.get(k, 0))
					if d > 0:
						parts[k] = d
		_ls["worst_fx_parts"] = parts
	hud.loading_count(install.count, total)
	return await _ls_yield(gen, true)


func _drain_ready_hull_analyses(gen: int, total: int) -> bool:
	while not _hull_analyses.is_empty():
		var front: Dictionary = _hull_analyses[0]
		var analysis: Dictionary = front.get("analysis", {})
		var tid := int(analysis.get("geometry", {}).get("tid", -1))
		if tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			break
		if not await _install_ship(gen, front, total):
			return false
	return true


func _make_views_sliced(gen: int) -> bool:
	var units: Array = V["units"]
	var total := units.size()
	var t0 := Time.get_ticks_usec()
	_ls_t = t0
	_ls_step_at = t0
	_ls_step = "schedule hull"
	_ls_steps.clear()
	load_ship_install = 0
	_ls = {"worst_stretch": 0, "frames": 0, "wait": 0, "setup": 0, "fx": 0, "worst_setup": 0, "worst_fx": 0, "worst_code": "",
		"ship_warm_us": 0, "ship_warm_frames": 0, "room_worst_steps": {},
		"worst_stages": {}, "worst_fx_code": "", "worst_fx_parts": {}, "worker_insts": 0}
	var ok := true
	var fast := FX_HULL.cold_load4() and not title_backdrop
	var debris_reader := _debris_array_reader()
	var look_shader_sigs := {}
	hud.loading_count(0, total)
	for i in total:
		var u: Dictionary = units[i]
		if views.has(u["id"]):
			continue
		if fast and not await _drain_ready_hull_analyses(gen, total):
			return false
		_ls_mark("schedule hull", Time.get_ticks_usec())
		var p := ShipView.hull_path(u)
		if title_backdrop and not p.is_empty() and not _preload.has(p) and ShipView.is_kit_res(p) and ResourceLoader.exists(p):
			if not await _load_title_kit(p, gen):
				return false
		_start_inst(units, i)
		if p == "":
			p = ShipView.wing_res(u)
		load_ship_code = p.get_file().get_basename()
		var tw := Time.get_ticks_usec()
		_ls_mark("hull handoff", tw)
		var deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
		while (_preload.has(p) and _preload[p] == null and ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS) \
				or (_inst_tasks.has(i) and not WorkerThreadPool.is_task_completed(int(_inst_tasks[i]["tid"]))):
			if Time.get_ticks_msec() >= deadline:
				_load_worker_timeout("hull load " + p)
				return false
			ok = await _ls_yield(gen, true)
			if not ok:
				return false
			_start_inst(units, i)
		if _preload.has(p) and _preload[p] == null:
			_preload[p] = ShipView.collect_prefetched(p)
		var inst: Node3D = null
		if _inst_tasks.has(i):
			WorkerThreadPool.wait_for_task_completion(int(_inst_tasks[i]["tid"]))
			inst = _inst_tasks[i]["out"][0]
			_inst_tasks.erase(i)
			if inst != null:
				_ls["worker_insts"] += 1
		_ls["wait"] += Time.get_ticks_usec() - tw
		var ts := Time.get_ticks_usec()
		_ls_mark("setup begin", ts)
		var sv = ShipView.new()
		sv.name = "ship_" + str(u["id"])
		var staged := title_backdrop or ShipView.is_kit_res(p)
		var paint = _stage_model_paint(p) if staged and stage_mode else null
		var warm_model: bool = paint != null and bool(paint["warm"])
		if warm_model:
			_ls["warm_models"] = int(_ls.get("warm_models", 0)) + 1
		if staged:
			_staged_ship = sv
		else:
			add_child(sv)
		sv.pre_inst = inst
		sv.stage_paint = paint
		sv.setup_begin(u, board.hex_world(u["q"], u["r"]), true, true)
		load_ship_code = sv.code
		var used := Time.get_ticks_usec() - ts
		ok = await _ls_yield(gen)
		if not ok:
			return false
		var room_time := [Time.get_ticks_usec(), 0]
		var room_code: String = sv.code
		var room_worst_steps: Dictionary = _ls["room_worst_steps"]
		var record_room_step := func(step: String) -> void:
			var elapsed := Time.get_ticks_usec() - int(room_time[0])
			room_time[1] += elapsed
			if not room_worst_steps.has(room_code) or elapsed > int(room_worst_steps[room_code][1]):
				room_worst_steps[room_code] = [step, elapsed]
		_ls_mark("split rooms", room_time[0])
		var room_deadline := Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS
		var room_checkpoint := func(force_yield: bool, step: String) -> bool:
			if gen != _build_gen:
				return false
			record_room_step.call(step)
			var keep := true
			if force_yield:
				if Time.get_ticks_msec() >= room_deadline:
					_load_worker_timeout("room partition " + room_code)
					return false
				keep = await _ls_yield(gen, true)
			elif Time.get_ticks_usec() - _ls_t >= LOAD_ROOM_SLICE_US:
				keep = await _ls_yield(gen, true)
			room_time[0] = Time.get_ticks_usec()
			return keep
		var room_worker := func(tid: int) -> void:
			_room_tid = tid
		ok = await ShipView.setup_rooms(sv, room_checkpoint, room_worker)
		if not ok:
			_retire_room_task()
			return false
		_room_tid = -1
		record_room_step.call("apply room partition and collect hull meshes")
		var room_us := int(room_time[1])
		used += room_us
		if room_us > 0:
			sv.stage_us["rooms"] = room_us
		ok = await _ls_yield(gen)
		if not ok:
			return false
		var prime := staged and not title_backdrop and StageIn.ship_warm_enabled()
		if not await _setup_ship_paint(sv, gen, look_shader_sigs, prime):
			return false
		used += int(sv.stage_us.get("look", 0))
		if not fast or _max_hull_analyses() == 1:
			while not _hull_analyses.is_empty():
				if not await _install_ship(gen, _hull_analyses[0], total):
					return false
		elif not await _drain_ready_hull_analyses(gen, total):
			return false
		load_ship_code = sv.code
		var te := Time.get_ticks_usec()
		_ls_mark("fit and finish", te)
		sv.setup_end()
		sv.stage_paint = null
		sv.set_marker(u["side"] == "player")
		used += Time.get_ticks_usec() - te
		if staged:
			ok = await _ls_yield(gen)
			if not ok:
				return false
			var wants_drop: bool = not title_backdrop and gfx != null and "starboard_z" in gfx and gfx.has_method("add_ship")
			var keep_drop: bool = wants_drop and absf(ALT_BAND.height(u)) >= ShipView.DROP_MIN
			var temp_drop: bool = wants_drop and not warm_model and not keep_drop and not look_shader_sigs.has(&"fx_drop")
			if keep_drop or temp_drop:
				sv.prepare_drop()
				if sv.drop != null and not look_shader_sigs.has(&"fx_drop"):
					look_shader_sigs[&"fx_drop"] = true
					ok = await _ls_yield(gen, true)
					if not ok:
						return false
			var temp_rcs: MeshInstance3D = null
			if wants_drop and not warm_model and not look_shader_sigs.has(&"fx_rcs_jet"):
				temp_rcs = ShipView.build_rcs_jet("sunward", Vector3.RIGHT, 1.0, 0.2, 0.5, 0.01, 0.5)
				temp_rcs.name = "fx_rcs_warm"
				look_shader_sigs[&"fx_rcs_jet"] = true
				ok = await _ls_yield(gen, true)
				if not ok:
					temp_rcs.free()
					return false
			var label: String = ("title ship " if title_backdrop else "battle ship ") + sv.code
			load_phase = "ship_warm"
			var warm_at := Time.get_ticks_usec()
			_ls_mark("prepare warm draw", warm_at)
			var warm_frames := int(_ls["frames"])
			var warm_nodes: Array = sv.meshes.duplicate()
			if sv.ring != null:
				warm_nodes.append(sv.ring)
			if sv.marker != null:
				warm_nodes.append(sv.marker)
			if sv.drop != null:
				warm_nodes.append(sv.drop)
			if sv.drop_dot != null:
				warm_nodes.append(sv.drop_dot)
			if temp_rcs != null:
				warm_nodes.append(temp_rcs)
			ok = await stage.warm_meshes(self, warm_nodes, label, func() -> bool: return gen == _build_gen,
				not title_backdrop, _ls_yield.bind(gen, true), key_light, sv)
			if temp_rcs != null:
				temp_rcs.free()
				temp_rcs = null
			if not ok or gen != _build_gen or not is_inside_tree():
				return false
			if temp_drop:
				sv.release_drop()
			load_phase = "ships"
			_ls["ship_warm_frames"] += int(_ls["frames"]) - warm_frames
			_ls["ship_warm_us"] += Time.get_ticks_usec() - warm_at
			_ls_mark("attach live ship", Time.get_ticks_usec())
			load_ship_install += 1
			_staged_ship = null
			add_child(sv)
		views[u["id"]] = sv
		disp[u["id"]] = _display_snapshot(u)
		_ls["setup"] += used
		if used > _ls["worst_setup"]:
			_ls["worst_setup"] = used
			_ls["worst_code"] = sv.code
			_ls["worst_stages"] = sv.stage_us.duplicate()
		var pm_was: Node.ProcessMode = sv.process_mode
		sv.process_mode = Node.PROCESS_MODE_DISABLED
		ok = await _ls_yield(gen)
		if not ok:
			return false
		var analysis := {}
		var rest_ready := false
		var building_tag := ""
		if gfx != null and "starboard_z" in gfx and gfx.has_method("add_ship"):
			_ls_mark("altitude band", Time.get_ticks_usec())
			var had_drop: bool = sv.drop != null
			_set_rest_band(u, sv)
			if not had_drop and sv.drop != null:
				ok = await _ls_yield(gen, true)
				if not ok:
					return false
			if fast and world != null and world.has_method("queue_ship_debris_faction_sliced"):
				var early_debris_check := func() -> bool:
					return await _ls_yield(gen, true)
				await world.queue_ship_debris_faction_sliced(sv, early_debris_check, debris_reader)
				if gen != _build_gen or not is_inside_tree():
					return false
			var hull_tag := "%s|%s" % [sv.code, sv.hull_res] if not sv.hull_res.is_empty() else ""
			if not hull_tag.is_empty():
				var dup_idx := -1
				for qi in _hull_analyses.size():
					if str(_hull_analyses[qi].get("building_tag", "")) == hull_tag:
						dup_idx = qi
				if dup_idx >= 0:
					for _k in dup_idx + 1:
						if not await _install_ship(gen, _hull_analyses[0], total):
							return false
			while _hull_analyses.size() >= _max_hull_analyses():
				if not await _install_ship(gen, _hull_analyses[0], total):
					return false
			load_ship_code = sv.code
			var geo_time := [Time.get_ticks_usec(), 0]
			_ls_mark("hull geometry snapshot", geo_time[0])
			var ms_list: Array = sv.meshes if not sv.a4 else []
			var squad := bool(u["squadron"]) or str(u["cls"]) == "Squadron"
			var checkpoint := func() -> bool:
				geo_time[1] += Time.get_ticks_usec() - int(geo_time[0])
				var keep := true
				if Time.get_ticks_usec() - _ls_t >= LOAD_GEOMETRY_SLICE_US:
					keep = await _ls_yield(gen, true)
				geo_time[0] = Time.get_ticks_usec()
				return keep
			analysis = await load("res://fx/fx_ship.gd").begin_hull_analysis(gfx, sv, str(u["id"]), squad, ms_list, checkpoint)
			if analysis.is_empty():
				return false
			if title_backdrop:
				(analysis["geometry"] as Dictionary).erase("key")
			if not hull_tag.is_empty() and (analysis["geometry"] as Dictionary).has("key") and int(analysis["geometry"]["tid"]) >= 0:
				building_tag = hull_tag
			if fast:
				_set_rest_band(u, sv)
				rest_ready = true
			var g_us := int(geo_time[1]) + Time.get_ticks_usec() - int(geo_time[0])
			_ls["geo"] = int(_ls.get("geo", 0)) + g_us
			if g_us > int(_ls.get("worst_geo", 0)):
				_ls["worst_geo"] = g_us
				_ls["worst_geo_code"] = sv.code
		var install := {"unit": u, "view": sv, "mode": pm_was, "count": i + 1,
			"deadline": Time.get_ticks_msec() + HULL_WORKER_LIMIT_MS,
			"analysis": analysis, "rest_ready": rest_ready, "building_tag": building_tag}
		var has_async_tid := not analysis.is_empty() and int(analysis.geometry.tid) >= 0
		if has_async_tid or not _hull_analyses.is_empty():
			_hull_analyses.append(install)
			if fast and not await _drain_ready_hull_analyses(gen, total):
				return false
		elif not await _install_ship(gen, install, total):
			return false
	while not _hull_analyses.is_empty():
		if not await _install_ship(gen, _hull_analyses[0], total):
			return false
	_ls_record(Time.get_ticks_usec())
	_ls["ships"] = total
	_ls["ms"] = (Time.get_ticks_usec() - t0) / 1000
	load_ship_code = ""
	load_stats = _ls
	if stage_mode:
		for p in _preload:
			if _stage_models.has(p):
				_stage_models[p]["warm"] = true
	_drop_preload()
	hud.loading_count(0, 0)
	print("[load] %d ships built in %d ms over %d frames%s: longest stretch %d ms; ship setup %d ms (worst %d ms, %s: %s), effects registration %d ms (worst %d ms, %s: %s), hull geometry snapshot %d ms (worst %d ms, %s), waiting on hull files and workers %d ms; %d hulls instanced on workers" % [
		total, _ls["ms"], _ls["frames"], " (title backdrop)" if title_backdrop else "", _ls["worst_stretch"] / 1000,
		_ls["setup"] / 1000, _ls["worst_setup"] / 1000, _ls["worst_code"], _us_ms(_ls["worst_stages"]),
		_ls["fx"] / 1000, _ls["worst_fx"] / 1000, _ls["worst_fx_code"], _us_ms(_ls["worst_fx_parts"]),
		int(_ls.get("geo", 0)) / 1000, int(_ls.get("worst_geo", 0)) / 1000, str(_ls.get("worst_geo_code", "-")), _ls["wait"] / 1000, _ls["worker_insts"]])
	print("[load] ship frame waits (ms) ", _us_ms(_ls.get("frame_wait_us", {})))
	if int(_ls["ship_warm_frames"]) > 0:
		print("[load] ship pipeline warm-up: %.1f ms wall time over %d frames (CPU stretches counted above)" %
			[float(_ls["ship_warm_us"]) / 1000.0, _ls["ship_warm_frames"]])
	return true
