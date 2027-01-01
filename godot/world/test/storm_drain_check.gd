extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const LOOK := preload("res://world/board_look.gd")
const STEP := 1.0 / 60.0
const SEED := 4103

class Playback extends "res://scenes/battle/battle.gd":
	var advance_frame: Callable

	func wait(ms: float, skippable_cut := false) -> void:
		if not advance_frame.is_valid():
			await super.wait(ms, skippable_cut)
			return
		for frame in ceili(ms * speed / (1000.0 * STEP)):
			advance_frame.call()

var failures := 0
var samples: Array = []
var expected_by_position := {}
var attached_arcs := {}


func _init() -> void:
	GUARD.arm(self, "storm_drain_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _sample(battle: Playback, patch: Dictionary) -> void:
	var living = battle.world._living
	battle.gfx.now = living.clock + STEP
	var pending: Array = patch.pending.duplicate()
	living._process(STEP)
	# Each queued drain appends three arcs in presentation order.
	var first: int = living._corona_arcs.size() - 3 * pending.size()
	for tick in pending:
		var id = expected_by_position.get(tick.pos)
		_check(id != null and tick.unit_id == id, "queued drain matches the event at its position")
		var expected_ship = battle.gfx.ships.get(id)
		for index in range(first, first + 3):
			if index >= 0 and expected_ship != null and living._corona_arcs[index].ship == expected_ship:
				attached_arcs[id] = int(attached_arcs.get(id, 0)) + 1
		first += 3
	var card := _uniform_flares(patch.mat)
	var fog := _uniform_flares(patch.fog_mat)
	_check(card == fog, "storm cards and fog receive the same positions and weights")
	samples.append(card)


func _uniform_flares(mat: ShaderMaterial) -> PackedVector4Array:
	var count = mat.get_shader_parameter("tick_flare_count")
	if count is int and count > 0:
		var values: PackedVector4Array = mat.get_shader_parameter("tick_flares")
		return values.slice(0, count)
	return PackedVector4Array()


func _check_cues(tag: String, positions: Array[Vector3], reduced: bool, together: bool) -> void:
	var first := [-1, -1]
	var last := [-1, -1]
	var peak := [0.0, 0.0]
	for frame in samples.size():
		var seen := [false, false]
		for flare: Vector4 in samples[frame]:
			var index := positions.find(Vector3(flare.x, flare.y, flare.z))
			_check(index >= 0, "%s: the shader cue is centred on a drained ship" % tag)
			if index < 0:
				continue
			_check(not seen[index], "%s: each drain gets one cue, including its HUD callout" % tag)
			seen[index] = true
			if first[index] < 0:
				first[index] = frame
			_check(last[index] < 0 or last[index] == frame - 1, "%s: a cue has no gaps or restarts" % tag)
			last[index] = frame
			peak[index] = maxf(peak[index], flare.w)
	for index in positions.size():
		_check(first[index] >= 0 and last[index] - first[index] >= 26 and last[index] - first[index] <= 27,
			"%s: ship %d gets its full 0.45 s cue (frames %d to %d)" % [tag, index, first[index], last[index]])
		_check(is_equal_approx(peak[index], 0.22) if reduced else peak[index] > 0.8,
			"%s: ship %d gets the expected brightness (%.3f)" % [tag, index, peak[index]])
		# A surviving slot must still carry visible light near the end of its tail.
		if first[index] >= 0 and first[index] + 24 < samples.size():
			var late: PackedVector4Array = samples[first[index] + 24]
			var position := positions[index]
			_check(_has_tail(late, position), "%s: ship %d keeps its late fade" % [tag, index])
	_check(first[0] == first[1] if together else first[0] < first[1] and first[1] < last[0],
		"%s: both cues overlap at the expected playback spacing" % tag)
	_check(samples.back().is_empty(), "%s: both shader cues expire" % tag)


func _has_tail(values: PackedVector4Array, pos: Vector3) -> bool:
	for value in values:
		if Vector3(value.x, value.y, value.z) == pos:
			return value.w > 0.0
	return false


func _check_retirement(living, patch: Dictionary, ship, pos: Vector3) -> void:
	var original_root = ship.root
	for reason in ["dead", "gone", "queued", "freed"]:
		living._corona_arcs.clear()
		living._spawn_storm_corona(pos, ship.id)
		var active: Array = living._corona_arcs.duplicate()
		_check(active.size() == 3 and active[0].ship == ship, "live corona before " + reason)
		living._queue_storm_tick(pos, ship.id, PackedVector3Array([patch.points[0]]))
		if reason in ["dead", "gone"]:
			ship.set(reason, true)
		else:
			ship.root = Node3D.new()
			if reason == "queued":
				ship.root.queue_free()
			else:
				ship.root.free()
		living._present_storm_ticks(false)
		_check(living._corona_arcs.size() == 6, "delayed corona presented after " + reason)
		for arc in living._corona_arcs.slice(3):
			_check(arc.ship == null and arc.w0.distance_to(pos) < 3.0, "world-space spawn after " + reason)
		living._update_storm_corona(false)
		for arc in active:
			_check(arc.ship == null, "active corona detaches after " + reason)
		ship.root = original_root
		ship.dead = false
		ship.gone = false
		patch.flares.clear()


func _play(reduced: bool, together: bool) -> void:
	var tag := "%s/%s" % ["Reduced Flashing" if reduced else "Standard", "same frame" if together else "staggered"]
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		return
	var scenarios: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	var scenario: Dictionary = scenarios["s1"].duplicate(true)
	scenario["enemies"] = ["h_boss", "h_interdictor"]
	api.new_battle_scenario(scenario, SEED)
	# Only the bow of the Super-dreadnought touches the first storm cell.
	# The Interdictor occupies the last cell of the same patch.
	var terrain: Dictionary = api.R.B["terrain"]
	terrain.clear()
	for q in range(-2, 3):
		terrain["%d,0" % q] = "storm"
	var enemies: Array = api.R.alive("enemy")
	var before := {}
	var large_id := ""
	for ship: Dictionary in enemies:
		var large: bool = api.R.hx2(ship)
		ship["q"] = -3 if large else 2
		ship["r"] = 0
		if large:
			ship["facing"] = 0
			large_id = ship["id"]
		before[ship["id"]] = [ship["shp"], ship["hp"]]

	var battle := Playback.new()
	battle.external = true
	battle.showcase = true
	battle.args["quality"] = "max"
	root.add_child(battle)
	await battle._begin(api)
	battle.reduce_flashing = reduced
	battle.gfx.reduce_flashing = reduced
	battle.gfx.flash_area_logging = true
	battle.cam.t = Vector3.ZERO
	battle.cam.r = 170.0
	battle.cam.snap()
	var living = battle.world._living
	_check(living != null and living._storm_patches.size() == 1, "%s: one connected storm patch" % tag)
	if living == null or living._storm_patches.size() != 1:
		battle.free()
		return
	var patch: Dictionary = living._storm_patches[0]
	_check(patch.has("fog_mat"), "%s: Max uses both shader paths" % tag)
	if not patch.has("fog_mat"):
		battle.free()
		return
	# Keep random lightning out of the deterministic drain playback.
	for burst in living._storm_bursts:
		burst.next = INF
	for patch_group in living._filament_patches:
		patch_group.next = INF
	battle.gfx.flash_area_log.clear()
	battle.gfx._flashes.clear()
	battle.gfx.flash_cands.clear()
	samples.clear()
	expected_by_position.clear()
	attached_arcs.clear()
	_check(not large_id.is_empty(), "%s: fixture includes a two-hex ship" % tag)
	if not large_id.is_empty():
		# Shift the drawn hull sideways so neither occupied cell is within the old radius.
		var large_view = battle.views[large_id]
		large_view._rest_s = Vector3(0.0, 0.0, 6.0)
		large_view._apply_rest_now()
		var centre := battle._pos(large_id)
		for cell in api.R.footOf(api.unit(large_id)):
			var delta: Vector3 = centre - battle.board.hex_world(cell.q, cell.r)
			_check(Vector2(delta.x, delta.z).length() > 10.0, "%s: centre outside old lookup radius" % tag)
	battle.advance_frame = _sample.bind(battle, patch)
	battle.user_speed = 0.0 if together else 1.0
	api._enter()
	api.R.startSideTurn("enemy")
	api.R.flush_deferred()
	api._leave(true)
	var events := api.take_events()
	var positions: Array[Vector3] = []
	for event in events:
		if event["t"] != "tick" or event.get("kind") != "storm":
			continue
		var id: String = event["unit"]
		var ship: Dictionary = api.unit(id)
		_check(before.has(id) and ship["shp"] == before[id][0] - 10 and ship["hp"] == before[id][1],
			"%s: the turn drains ten shields and no hull on %s" % [tag, id])
		positions.append(battle._pos(id))
		expected_by_position[positions.back()] = id
	_check(positions.size() == 2, "%s: the real turn emits two shield drains" % tag)
	if positions.size() == 2:
		await battle._play_batch({"events": events, "view": api.view()})
		for frame in 30:
			_sample(battle, patch)
		_check_cues(tag, positions, reduced, together)
		for id in before:
			_check(attached_arcs.get(id, 0) == 3, "%s: storm corona follows drained FX ship %s" % [tag, id])
		var bookings: Array = battle.gfx.flash_area_log
		_check(bookings.size() == (0 if reduced else 2), "%s: each cue follows the shared flash budget" % tag)
		if together and not reduced:
			_check_retirement(living, patch, battle.gfx.ships[large_id], battle._pos(large_id))
	battle.free()


func _run() -> void:
	OS.set_environment("VS_NEBULA_ROUTE", "fog")
	LOOK.set_look("cine", false)
	for reduced in [false, true]:
		for together in [false, true]:
			await _play(reduced, together)
	if failures == 0:
		print("storm drain: PASS (bow-only two-hex and single-hex attachment, same-frame and staggered, Standard and Reduced Flashing, cards and fog)")
	quit(0 if failures == 0 else 1)
