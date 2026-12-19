extends SceneTree
## B1/B2 strict check. Use the real battle, HUD and viewport input, with no saved run or GPU.

const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const GUARD := preload("res://tools/ci/check_guard.gd")
const PICTURES := preload("res://tools/picture_provenance.gd")
const PLACEHOLDERS := preload("res://render/placeholder_guard.gd")
const ShipView := preload("res://render/ship_view.gd")
const SEED := 2760
const PLAYER := [Vector2i(6, 8), Vector2i(6, 9), Vector2i(5, 8),
	Vector2i(4, 8), Vector2i(6, 10), Vector2i(7, 7)]
const ENEMY := [Vector2i(8, 8), Vector2i(9, 8), Vector2i(8, 9),
	Vector2i(7, 10), Vector2i(8, 7), Vector2i(10, 7)]
const WINGS := [Vector2i(7, 9), Vector2i(5, 10), Vector2i(5, 9)]
const PLAYER_MOVE := {"q": 4, "r": 9, "f": 1}
const ENEMY_MOVE := {"q": 9, "r": 7, "f": 3}

var misses: Array[String] = []


func _init() -> void:
	GUARD.arm(self, "crowded_fight_2760_check")
	_run.call_deferred()


func _broken(why: String) -> void:
	printerr("FAIL fixture: ", why)
	quit(1)


func _arrange(api: API) -> Variant:
	api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "ashgrove",
		"fleet": ["ascendant", "reliquary", "penitent", "harrow", "warden", "warden"],
		"fac": "hullbreakers", "enemies": ["c_reaver", "c_marauder", "c_raider", "c_raider", "c_raider", "c_raider"],
		"kind": "battle", "obj": "rout", "shape": "open", "map": "open", "dep": "line"})
	if api.phase != "player":
		return "scenario started in phase %s" % api.phase
	var friends: Array[Dictionary] = []
	var foes: Array[Dictionary] = []
	var wings: Array[Dictionary] = []
	for u: Dictionary in api.R.B["units"]:
		if u.get("isSq", false):
			wings.append(u)
		elif u.side == "player":
			friends.append(u)
		else:
			foes.append(u)
	if friends.size() != PLAYER.size() or foes.size() != ENEMY.size() or wings.size() != WINGS.size():
		return "expected six ships per side and %d wings, got %d/%d/%d" % [WINGS.size(), friends.size(), foes.size(), wings.size()]
	var heavy := friends[0]
	var carrier := friends[1]
	if not api.R.hx2(heavy) or carrier.get("ab") != "launch":
		return "expected a two-hex hull and a carrier, got %s/%s" % [heavy.cls, carrier.cls]
	# Pin a crowded mid-fight formation, not the opening deployment. Keep the real wing units.
	for i in PLAYER.size():
		_put(friends[i], PLAYER[i], 1 if i == 3 else 0)
		_put(foes[i], ENEMY[i], 3)
	for i in wings.size():
		if wings[i].get("parent") != carrier.id or api.R._hd(carrier.q, carrier.r, WINGS[i].x, WINGS[i].y) != 1:
			return "wing %s is not clustered at its carrier" % wings[i].id
		_put(wings[i], WINGS[i], 0)
	var occupied := {}
	for u: Dictionary in api.R.B["units"]:
		for h: Dictionary in api.R.footOf(u):
			if not _open(api, h.q, h.r, occupied):
				return "%s cannot occupy %s" % [u.tpl, str(h)]
			occupied[Vector2i(int(h.q), int(h.r))] = true
	for step in [PLAYER_MOVE, ENEMY_MOVE]:
		if not _open(api, step.q, step.r, occupied):
			return "a moving ship has a blocked destination at (%d, %d)" % [step.q, step.r]
	var damaged := friends[2]
	api.R.damageSection(damaged, "eng", damaged.sec.eng.hp, null)
	# The rules have no named stun. Use the temporary shield-system disable.
	api.R.systemDamage(damaged, "shields")
	api.R.syncShields(damaged)
	damaged.activated = true
	if not damaged.sec.eng.broken or float(damaged.st.shieldOff) <= 0:
		return "the damaged ship needs a broken engine and a disabled shield system"
	api.R.B["round"] = 3
	api.take_events()
	return {"heavy": heavy.id, "carrier": carrier.id, "damaged": damaged.id,
		"moves": {friends[3].id: PLAYER_MOVE, foes[5].id: ENEMY_MOVE},
		"move_probe": friends[4].id, "wings": wings.size()}


func _put(u: Dictionary, at: Vector2i, facing: int) -> void:
	u.merge({"q": at.x, "r": at.y, "facing": facing}, true)


func _open(api: API, q: float, r: float, occupied: Dictionary) -> bool:
	return api.R.onBoard(q, r) and not api.R.blocks(api.R.terr(q, r)) and not occupied.has(Vector2i(int(q), int(r)))


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var api := API.new()
	var error := api.load_rules()
	if not error.is_empty():
		_broken(error)
		return
	var setup: Variant = _arrange(api)
	if setup is String:
		_broken("seed %d: %s" % [SEED, setup])
		return
	var fixture: Dictionary = setup
	var b = BATTLE.instantiate()
	b.external = true
	b.tips_off = true
	b.threat_on = false
	b.danger_on = false
	root.add_child(b)
	await b.begin_with(api)
	while b.warming or b.opening or b.busy:
		await process_frame
	if not b._can_act():
		_broken("battle is not accepting player input")
		return
	var units: Array = b.V["units"]
	if units.size() != PLAYER.size() + ENEMY.size() + fixture.wings:
		_broken("battle view lost a ship or wing")
		return
	for u: Dictionary in units:
		var sv: ShipView = b.views.get(u.id)
		if not is_instance_valid(sv) or sv.dead or not sv.is_visible_in_tree():
			_broken("no live ShipView for " + str(u.id))
			return
	# Pose the two glides with the live motion code. Freeze them between frames so every
	# click sees the same moment. This probes picking, not the playback input lock.
	for id: String in fixture.moves:
		if not _mid_glide(b, id, fixture.moves[id]):
			_broken("%s did not reach a moving pose" % id)
			return
	b.cam.t = b.board.hex_world(7, 8)
	b.cam.a = -PI / 2.0
	b.cam.b = 0.98
	b.cam.r = 170.0
	b.cam.snap()
	print("Packed fight seed=%d ships=12 wings=%d two_hex=%s carrier=%s disabled_crippled_spent=%s moving=%s"
		% [SEED, fixture.wings, fixture.heavy, fixture.carrier, fixture.damaged, str(fixture.moves.keys())])
	var args := OS.get_cmdline_user_args()
	var capture := args.find("--capture-to")
	if capture >= 0:
		if capture + 1 >= args.size() or DisplayServer.get_name() == "headless":
			_broken("--capture-to needs a directory and a rendered checkout")
			return
		await _capture_close(b, fixture, args[capture + 1])
		return
	for u: Dictionary in units:
		var sv: ShipView = b.views[u.id]
		_probe(b, u, sv.visual_position(), "centre")
	# A two-hex hull should also be pickable along both ends of its drawn axis.
	var heavy: ShipView = b.views[fixture.heavy]
	var centre := heavy.visual_position()
	var axis := (heavy.global_basis * heavy.hull_pivot.basis * Basis(Vector3.UP, heavy._rest_y)).x
	var end := axis * heavy.L * heavy._rest_k * 0.35
	_probe(b, b.VU[fixture.heavy], centre + end, "bow")
	_probe(b, b.VU[fixture.heavy], centre - end, "stern")
	_check_readouts(b, fixture)
	_probe_move(b, fixture.move_probe)
	_check_close(b, fixture)
	_probe_foreground_hull(b, fixture)
	b.queue_free()
	await process_frame
	_finish()


func _mid_glide(b, id: String, to: Dictionary) -> bool:
	var sv: ShipView = b.views[id]
	var start := sv.position
	var data: Dictionary = b._glide_plan_data(sv, b.VU[id], [to], false)
	sv.set_process(false)
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var finish: Vector3 = b.board.hex_world(to.q, to.r)
	for i in 180:
		sv._step_motion(1.0 / 60.0)
		if sv.position.distance_to(start) >= start.distance_to(finish) * 0.6:
			return sv.burning()
	return false


func _probe(b, u: Dictionary, point: Vector3, label: String) -> void:
	# Start with no active selection, aim or wing order so the previous click cannot
	# re-confirm a plan. A spent ally or enemy is inspected, not made the active ship.
	b.select("")
	var at: Vector2 = b.cam.unproject_position(point)
	var viewport_size := root.get_visible_rect().size
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	b._ship_plates(viewport_size, at, true)
	root.push_input(motion, true)
	b._ship_plates(viewport_size, at, true)
	var blocked: bool = b.hud.over_ui(at)
	var layer = b.hud.plates_root
	var plate = layer.plates.get(u.id)
	var readout := "hidden"
	if plate != null and plate.visible:
		readout = "full" if plate.full else "pips"
	var overlap: int = layer.overlap_count()
	_click(at)
	var expected := "wing" if u.squadron else ("inspect" if u.side == "enemy" or u.activated else "select")
	var picked: Dictionary = {"select": b.sel, "inspect": b.inspect, "wing": b.wing_sel}
	var actual := "%s:%s" % [expected, picked[expected]] if picked[expected] != "" else "none"
	for action: String in picked:
		if picked[action] != "":
			actual = "%s:%s" % [action, picked[action]]
			break
	var on_screen: bool = not b.cam.is_position_behind(point) and Rect2(Vector2.ZERO, viewport_size).has_point(at)
	var ok: bool = on_screen and picked[expected] == u.id
	print("%s %s/%s %s at %s selected=%s expected=%s:%s got=%s plate=%s hud_blocked=%s plate_overlaps=%d"
		% ["PASS" if ok else "MISS", u.tpl, u.id, label, at, str(b.sel == u.id), expected, u.id,
			actual, readout, str(blocked), overlap])
	if not ok:
		misses.append("%s/%s %s got %s" % [u.tpl, u.id, label, actual])
	if overlap != 0:
		misses.append("%s %s had %d visible plate overlaps" % [u.id, label, overlap])
	if readout != "full":
		misses.append("%s %s did not get its hover plate" % [u.id, label])


func _click(at: Vector2) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		event.global_position = at
		root.push_input(event, true)


func _check_readouts(b, fixture: Dictionary) -> void:
	var vs := root.get_visible_rect().size
	b.select(fixture.heavy)
	b.target = b.V["units"][6]["id"]
	b.aims = [{"tid": b.V["units"][7]["id"], "guns": [0]}]
	var carrier: ShipView = b.views[fixture.carrier]
	b._ship_plates(vs, b.cam.unproject_position(carrier.visual_position()), true)
	var layer = b.hud.plates_root
	# Issue 4128 (#003): the selected ship (fixture.heavy) is shown in the bottom-left card and uses the compact plate.
	var want := [fixture.carrier, b.target, b.aims[0]["tid"]]
	var plates := []
	var markers := []
	for id in layer.plates:
		var p = layer.plates[id]
		if p.visible:
			(plates if p.full else markers).append(id)
	want.sort()
	plates.sort()
	var ok: bool = plates == want and fixture.heavy in markers and markers.size() == b.V["units"].size() - want.size() \
		and layer.overlap_count() == 0 and b.hud.plate_names_under_panels() == 0
	print("%s crowded readouts full=%s pips=%s" % ["PASS" if ok else "MISS", plates, markers])
	if not ok:
		misses.append("crowded full/pip sets or placement")
	var damaged = layer.plates.get(fixture.damaged)
	if damaged == null or not damaged.visible or damaged.full or not damaged.state["disabled"] \
			or not damaged.state["crippled"] or not damaged.state["spent"]:
		misses.append("the damaged marker did not keep its disabled, crippled and spent flags")
	b.select("")


func _probe_move(b, selected: String) -> void:
	b.select(selected)
	var screen := root.get_visible_rect()
	b._ship_plates(screen.size, Vector2(-10, -10), true)
	var layer = b.hud.plates_root
	var marker: Control
	for p in layer.plates.values():
		if p.visible and not p.full:
			marker = p
			break
	if marker == null:
		misses.append("no live marker for the click-through probe")
		return
	for k: String in b.reach_map:
		var st: Dictionary = b.reach_map[k]
		if not b._unit_at(st.q, st.r).is_empty():
			continue
		var at: Vector2 = b.cam.unproject_position(b.board.hex_world(st.q, st.r))
		if not screen.has_point(at) or b.hud.over_ui(at):
			continue
		# Force an overlap using the real Control to exercise GUI dispatch as well as board picking.
		var was := marker.position
		marker.position = at - marker.size * 0.5
		_click(at)
		marker.position = was
		var ok: bool = b.plan != null and b.plan_k == k
		print("%s click through a pip marker onto open move hex %s" % ["PASS" if ok else "MISS", k])
		if not ok:
			misses.append("open move hex " + k + " did not receive its click")
		return
	misses.append("no visible legal move hex in the fixture")


func _close_pose(b, fixture: Dictionary, distance: float) -> void:
	var heavy: ShipView = b.views[fixture.heavy]
	var carrier: ShipView = b.views[fixture.carrier]
	b.cam.r = distance
	b.cam.t = heavy.visual_position().lerp(carrier.visual_position(), 0.75 if distance == 60.0 else 1.0)
	b.cam.snap()
	var pointer: Vector2 = b.cam.unproject_position(carrier.visual_position())
	b._board_marks(true)
	b._ship_plates(root.get_visible_rect().size, pointer, true)


func _check_close(b, fixture: Dictionary) -> void:
	b.select(fixture.heavy)
	var layer = b.hud.plates_root
	for distance: float in [60.0, 26.0]:
		_close_pose(b, fixture, distance)
		var carrier = layer.plates.get(fixture.carrier)
		var ok: bool = carrier != null and carrier.visible and carrier.full \
			and layer.overlap_count() == 0 and b.hud.plate_names_under_panels() == 0
		print("%s camera %d, carrier hover plate and clear readouts" % ["PASS" if ok else "MISS", int(distance)])
		if not ok:
			misses.append("camera %d close readouts" % int(distance))


func _probe_foreground_hull(b, fixture: Dictionary) -> void:
	_close_pose(b, fixture, 26.0)
	var front: ShipView = b.views[fixture.heavy]
	var rear: ShipView = b.views[fixture.carrier]
	for sv: ShipView in b.views.values():
		sv.visible = sv == front or sv == rear
	var cam: Camera3D = b.cam
	var rear_centre := rear.visual_position()
	var click := cam.unproject_position(rear_centre)
	var depth := -cam.to_local(rear_centre).z * 0.7
	var on_ray := cam.project_position(click, depth)
	var axis: Vector3 = b._hull_half_axis(front)
	var across := (cam.unproject_position(on_ray + axis) - click).normalized().orthogonal()
	var reach := minf(front.half_w, front.L * 0.10) * front._rest_k
	var radius := click.distance_to(cam.unproject_position(on_ray + cam.global_basis.x * reach))
	var offset := radius * 0.5
	if offset <= 1.0 or across.is_zero_approx():
		misses.append("camera 26 overlap fixture needs visibly offset centre lines")
		return
	# Click the rear centre, well inside the foreground hull but off its centre line.
	front.global_position += cam.project_position(click + across * offset, depth) - front.visual_position()
	_probe(b, b.VU[fixture.heavy], rear_centre, "camera 26 overlapping hulls")


# Run on the approved GPU lane with real hulls, using the same crowded formation as the strict check.
func _capture_close(b, fixture: Dictionary, path: String) -> void:
	if PLACEHOLDERS.stop_if_any():
		return
	var out := ProjectSettings.globalize_path(path)
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		_broken("cannot create picture directory " + out)
		return
	b.select(fixture.heavy)
	# The PC capture runs in a visible window: the live cursor must not reach the battle mid-capture.
	b.set_process_input(false)
	b.set_process_unhandled_input(false)
	b.set_process(false)
	b.cam.set_process(false)
	for sv: ShipView in b.views.values():
		sv.set_process(false)
	for distance: float in [60.0, 26.0]:
		_close_pose(b, fixture, distance)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.resize(roundi(720.0 * img.get_width() / img.get_height()), 720, Image.INTERPOLATE_LANCZOS)
		var file := out.path_join("2819_crowded_code_c%d.png" % int(distance))
		var stage := "cloud direction check" if PICTURES.capture_is_direction_check() else "pre-merge capture"
		if preload("res://tools/picture_provenance.gd").save_png(img, file, stage) != OK:
			_broken("could not stamp " + file)
			return
		print("Saved ", file)
	quit()


func _finish() -> void:
	var report_only := "--report-only" in OS.get_cmdline_user_args()
	print("Crowded fight: %d findings (%s)" % [misses.size(), "report-only" if report_only else "strict"])
	if report_only and not misses.is_empty():
		print("CI_CHECK_REPORT: report-only findings: " + ", ".join(misses))
	quit(1 if not misses.is_empty() and not report_only else 0)
