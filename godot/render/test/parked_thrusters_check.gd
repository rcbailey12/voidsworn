extends SceneTree
## Issue 1203. Run with --headless --path godot --script res://render/test/parked_thrusters_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const SHIP := preload("res://render/ship_view.gd")
const MAP := preload("res://ui/campaign/map3d.gd")
const SYSTEM := preload("res://ui/campaign/map3d_system.gd")
const DT := 1.0 / 60.0
const PARKED_FRAMES := 30 * 60
const MAX_BATTLE_PUFFS := 6  # at most three pairs in 30 seconds
const HULL_FIXTURE := "res://render/test/fixtures/parked_thrusters_hull.tscn"

class CampaignProbe extends RefCounted:
	var RUN := {"fac": "hegemony", "fleet": [{"uid": "lead", "tpl": "lead"}, {"uid": "escort", "tpl": "escort"}]}
	var HULLS := {"lead": {"cls": "Cruiser", "cp": 4}, "escort": {"cls": "Frigate", "cp": 2}}
	func flagshipOf() -> Dictionary: return RUN["fleet"][0]
	func factionOfTpl(_tpl) -> String: return RUN["fac"]   # issue 3755: the map asks each hull for its own faction
	func ssort(items: Array, less: Callable) -> Array:
		items.sort_custom(less)
		return items
	func or_(value, fallback): return fallback if value == null else value
	func act(_action, _id) -> void: pass

class MapProbe extends MAP:
	var campaign := CampaignProbe.new()
	func _C(): return campaign
	func _ready() -> void: set_process(false)
	func _arrive(_new_sector: bool) -> void: pass
	func _refresh() -> void: pass

var failures := 0

func _init() -> void:
	# Issue 3157: idle motion defaults on now; its puff counts are for the parked thrusters alone, not the idle trim jets, so this check runs with it off
	# (idle_motion_check covers the motion and its jets).
	OS.set_environment("VS_IDLE_MOTION", "0")
	GUARD.arm(self, "parked_thrusters_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func _check(ok: bool, description: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", description)

func _run() -> void:
	# A cached packed hull keeps setup and the map's real token construction in the test without installed assets.
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 0.25, 0.35)
	var model := MeshInstance3D.new()
	model.mesh = mesh
	var fixture := PackedScene.new()
	fixture.pack(model)
	model.free()
	fixture.take_over_path(HULL_FIXTURE)
	SHIP._manifest = {"ships": {"H9_23": {"res": HULL_FIXTURE}, "H7_23": {"res": HULL_FIXTURE}}}

	var lead = _battle_ship(1.0)
	var wing = _battle_ship(9.0)
	var battle_ships := [lead, wing]
	var first := [-1, -1]
	var battle_pilot := true
	for frame in PARKED_FRAMES:
		for i in battle_ships.size():
			var ship = battle_ships[i]
			ship._process(DT)
			battle_pilot = battle_pilot and is_equal_approx(ship.engines[0].modulate.a, 0.3)
			if first[i] < 0 and ship.jet_count > 0:
				first[i] = frame
	_check(battle_pilot, "battle fallback drive stays at pilot glow through 30 seconds of drift")
	_check(lead.jet_count <= MAX_BATTLE_PUFFS and wing.jet_count <= MAX_BATTLE_PUFFS, "each parked battle hull fires at most six puffs in 30 seconds")
	_check(first[0] >= 8 * 60 - 1 and first[1] > first[0], "the two seeded hulls wait and fire at different times")
	print("Battle parked for 30 s: puffs %d and %d, fallback glow %.2f" % [lead.jet_count, wing.jet_count, lead.engines[0].modulate.a])

	var prior_jets: int = lead.jet_count
	lead.play_glide([{"kind": "move", "p": Vector3(40.0, 0.0, 0.0), "w": 1.0}], 0.6, {"cap": 3.0})
	var peak := 0.0
	for frame in 4 * 60:
		lead._process(DT)
		peak = maxf(peak, lead.engines[0].modulate.a)
	_check(peak > 0.6 and lead.jet_count > prior_jets, "the battle ship still drives and fires movement jets along a path")
	_check(not lead.burning() and is_equal_approx(lead.engines[0].modulate.a, 0.3), "the battle drive returns to pilot after flight")

	var chart := MapProbe.new()
	root.add_child(chart)
	chart.root3 = Node3D.new()
	chart.add_child(chart.root3)
	chart.cam = Camera3D.new()
	chart.cam.position = Vector3(0.0, 60.0, 70.0)
	chart.root3.add_child(chart.cam)
	chart.sys = SYSTEM.new()
	chart.token = chart._make_token()
	chart.root3.add_child(chart.token)
	chart._make_wake()
	var map_ships := [chart.token.get_child(0).get_child(0), chart.token.get_child(1).get_child(0)]
	for frame in PARKED_FRAMES:
		chart._t += DT
		for ship in map_ships:
			if ship.is_processing():
				ship._process(DT)
		chart._update_wake()
	var parked_puffs: int = map_ships[0].jet_count + map_ships[1].jet_count
	_check(parked_puffs == 0 and chart._wake_mesh.get_surface_count() == 0, "parked map fleet emits no puffs or wake over 30 seconds")
	_check(not chart._token_glow.visible and is_zero_approx(chart._token_light.light_energy), "parked map fleet has no burn halo or cast light")
	for ship in map_ships:
		_check(is_equal_approx(ship.engines[0].modulate.a, 0.3), "every parked map engine starts at pilot glow")
	print("Map parked for 30 s: puffs %d, glow %.2f" % [parked_puffs, map_ships[0].engines[0].modulate.a])

	chart._flying = true
	chart._flight_curve = SYSTEM.route_curve(Vector3.ZERO, Vector3(40.0, 0.0, -20.0))
	for frame in 60:
		chart._t += DT
		chart._advance_flight(DT)
		chart._update_wake()
	_check(chart._token_glow.visible and chart._wake_mesh.get_surface_count() > 0, "a travelling map fleet still draws its drive and wake")
	for ship in map_ships:
		_check(is_equal_approx(ship.engines[0].modulate.a, 1.0), "every travelling map engine reaches full glow")
	for frame in 2 * 60:
		chart._t += DT
		if chart._flying:
			chart._advance_flight(DT)
		chart._update_wake()
		if not chart._flying:
			break
	chart._t += 0.21
	chart._update_wake()
	_check(not chart._flying and not chart._token_glow.visible and chart._wake_mesh.get_surface_count() == 0, "arrival cuts the drive and clears the wake within 0.21 seconds")
	for ship in map_ships:
		_check(is_equal_approx(ship.engines[0].modulate.a, 0.3), "every map engine returns to pilot glow")

	# Issue 3140: parked Sunward hulls suppress detached floating fallback stern dots and show authored recessed
	# furnace-throat glows seated inside the real hp_eng bells (including on the campaign map parked token path).
	const SUNWARD_FIXTURE := "res://render/test/fixtures/parked_thrusters_sunward_hull.tscn"
	var sun_root := Node3D.new()
	var sun_mi := MeshInstance3D.new()
	sun_mi.mesh = mesh
	sun_root.add_child(sun_mi)
	sun_mi.owner = sun_root
	for bi in 2:
		var hp := Node3D.new()
		hp.name = "hp_eng_%d" % bi
		hp.position = Vector3(-0.5, 0.0, -0.08 if bi == 0 else 0.08)
		hp.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		hp.set_meta("extras", {"kind": "engine", "radius": 0.055, "shape": "circle", "recess": 0.026, "inner_r": 0.0275})
		sun_root.add_child(hp)
		hp.owner = sun_root
	var sun_scene := PackedScene.new()
	sun_scene.pack(sun_root)
	sun_root.free()
	sun_scene.take_over_path(SUNWARD_FIXTURE)
	SHIP._manifest["ships"]["V16_37"] = {"res": SUNWARD_FIXTURE}
	SHIP._manifest["ships"]["V14_23"] = {"res": SUNWARD_FIXTURE}
	var sun_chart := MapProbe.new()
	sun_chart.campaign.RUN["fac"] = "voidsworn"
	root.add_child(sun_chart)
	sun_chart.root3 = Node3D.new()
	sun_chart.add_child(sun_chart.root3)
	sun_chart.cam = Camera3D.new()
	sun_chart.cam.position = Vector3(0.0, 60.0, 70.0)
	sun_chart.root3.add_child(sun_chart.cam)
	sun_chart.sys = SYSTEM.new()
	sun_chart.token = sun_chart._make_token()
	sun_chart.root3.add_child(sun_chart.token)
	var sunward = sun_chart._token_ships[0]
	_check(not sunward.engines.is_empty() and not sunward.engines[0].visible and is_zero_approx(sunward.engines[0].modulate.a),
		"parked Sunward campaign-map token hides detached floating fallback stern dots")
	_check(sunward.nozzle_glows.size() == 2 and sunward.nozzle_glows[0].visible
		and sunward.nozzle_glows[0].texture == SHIP.sunward_throat_texture()
		and sunward.nozzle_glows[0].modulate.r <= 1.0 and sunward.nozzle_glows[0].modulate.r > sunward.nozzle_glows[0].modulate.g,
		"parked Sunward campaign-map token displays authored recessed furnace-throat glows inside real hp_eng bells")
	var hp0 := sunward.hull.find_child("hp_eng_0", true, false) as Node3D
	var hp1 := sunward.hull.find_child("hp_eng_1", true, false) as Node3D
	var hp0_out_w := (-hp0.global_transform.basis.z).normalized()
	var init_off0: Vector3 = sunward.nozzle_glows[0].global_position - hp0.global_position
	var init_off1: Vector3 = sunward.nozzle_glows[1].global_position - hp1.global_position
	_check(hp0 != null and hp1 != null and init_off0.dot(hp0_out_w) < -0.01
		and sunward.nozzle_glows[0].get_parent() == hp0 and sunward.nozzle_glows[1].get_parent() == hp1,
		"parked Sunward campaign-map throat glow sits strictly recessed behind the hp_eng bell mouth and parents to hp_eng")
	# Codex Run 2 Blocker #2: step parked Sunward campaign-map token for 60+ frames so hull bobs and verify zero world drift.
	var hull_pos0: Vector3 = sunward.hull.position
	var max_bob_travel := 0.0
	var max_glow_drift := 0.0
	for _frame in 75:
		sunward._process(DT)
		max_bob_travel = maxf(max_bob_travel, sunward.hull.position.distance_to(hull_pos0))
		var cur_off0: Vector3 = sunward.nozzle_glows[0].global_position - hp0.global_position
		var cur_off1: Vector3 = sunward.nozzle_glows[1].global_position - hp1.global_position
		max_glow_drift = maxf(max_glow_drift, cur_off0.distance_to(init_off0))
		max_glow_drift = maxf(max_glow_drift, cur_off1.distance_to(init_off1))
	_check(max_bob_travel > 0.01 and max_glow_drift < 1e-4,
		"parked Sunward campaign-map nozzle glows track hull bob with zero drift (bob=%.4f, drift=%.6f)"
		% [max_bob_travel, max_glow_drift])
	sun_chart._set_token_drive(1.0)
	_check(sunward.nozzle_glows[0].visible and sunward.nozzle_glows[0].modulate.g > 0.70
		and not sunward.engines[0].visible,
		"burning Sunward campaign-map token brightens its authored nozzle glows while keeping detached dots hidden")
	sun_chart._set_token_drive(0.0)
	_check(sunward.nozzle_glows[0].visible and sunward.nozzle_glows[0].modulate.g < 0.45
		and not sunward.engines[0].visible,
		"Sunward campaign-map token returns to recessed banked coal-bed amber glow when parked again")
	sun_chart.free()

	chart.free()
	lead.free()
	wing.free()
	SHIP.clear_static()
	if failures == 0:
		print("PASS: parked map and battle thrusters, pilot glow, travel and arrival")
	quit(0 if failures == 0 else 1)

func _battle_ship(phase: float):
	var ship := SHIP.new()
	root.add_child(ship)
	ship.set_process(false)
	ship.setup({"fac": "hegemony", "cls": "Cruiser", "facing": 0}, Vector3.ZERO)
	ship.bob_seed = phase
	return ship
