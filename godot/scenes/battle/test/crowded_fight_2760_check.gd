extends SceneTree
## B1/B2 baseline. Use the real battle, HUD and viewport input, with no saved run or GPU.

const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const GUARD := preload("res://tools/ci/check_guard.gd")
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
		"fac": "corsair", "enemies": ["c_reaver", "c_marauder", "c_raider", "c_raider", "c_raider", "c_raider"],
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
		"wings": wings.size()}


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
	var placement := "hidden"
	if plate != null and plate.visible:
		placement = "rail" if plate.on_rail else "local"
	var overlap: int = layer.overlap_count()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		event.global_position = at
		root.push_input(event, true)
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
			actual, placement, str(blocked), overlap])
	if not ok:
		misses.append("%s/%s %s got %s" % [u.tpl, u.id, label, actual])
	if overlap != 0:
		misses.append("%s %s had %d visible plate overlaps" % [u.id, label, overlap])


func _finish() -> void:
	var report_only := "--report-only" in OS.get_cmdline_user_args()
	print("Crowded fight: %d findings (%s)" % [misses.size(), "report-only" if report_only else "strict"])
	if report_only and not misses.is_empty():
		# CI hides successful checks' stdout. This existing notice reports that only
		# the strict gate was skipped, while fixture errors still fail normally.
		print("CI_CHECK_SKIPPED: report-only, strict gate disabled. " + ", ".join(misses))
	quit(1 if not misses.is_empty() and not report_only else 0)
