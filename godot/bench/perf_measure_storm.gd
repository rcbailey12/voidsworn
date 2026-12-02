extends "res://bench/perf_measure_common.gd"

const GATE := preload("res://bench/scene_gate.gd")
const SEED := 4207
const WARM := 60
const SAMPLES := 180
const ARMS := ["baseline", "cards_masked", "volumes_masked", "baseline_repeat"]


class Fixture extends GATE:
	func _ready() -> void:
		pass


func _initialize() -> void:
	_run.call_deferred()


func _targets(living: Node3D, patches: Array) -> Array:
	var card_mats := {}
	var fog_mats := {}
	for patch: Dictionary in patches:
		if patch["storm"]:
			card_mats[patch["mat"]] = true
			if patch["fog_mat"] != null:
				fog_mats[patch["fog_mat"]] = true
	var cards: Array[Node3D] = []
	var volumes: Array[Node3D] = []
	for child in living.get_children():
		if child is MultiMeshInstance3D and card_mats.has(child.material_override):
			cards.append(child)
		elif child is FogVolume and fog_mats.has(child.material):
			volumes.append(child)
	return [cards, volumes]


func _visibility(cards: Array, volumes: Array, arm: String) -> void:
	for card: Node3D in cards:
		card.visible = arm != "cards_masked"
	for volume: Node3D in volumes:
		volume.visible = arm != "volumes_masked"


func _dry() -> void:
	var living := Node3D.new()
	var card := MultiMeshInstance3D.new()
	card.material_override = ShaderMaterial.new()
	living.add_child(card)
	var volume := FogVolume.new()
	volume.material = ShaderMaterial.new()
	living.add_child(volume)
	var unrelated := MultiMeshInstance3D.new()
	living.add_child(unrelated)
	var targets := _targets(living, [{"storm": true, "mat": card.material_override, "fog_mat": volume.material}])
	_visibility(targets[0], targets[1], "cards_masked")
	var card_ok := not card.visible and volume.visible and unrelated.visible
	_visibility(targets[0], targets[1], "volumes_masked")
	var volume_ok := card.visible and not volume.visible and unrelated.visible
	_visibility(targets[0], targets[1], "baseline_repeat")
	var ok := card_ok and volume_ok and card.visible and volume.visible and median([4.0, 2.0, 1.0, 3.0]) == 2.5
	living.free()
	if not ok:
		fail("Storm mask isolation or median self-check failed.")
		return
	finish("storm", {"mask_isolation": true, "median": true})


func _run() -> void:
	if is_dry():
		_dry()
		return
	if not ready_for_gpu():
		return
	if argument("--quality") not in ["high", "max"]:
		fail("Pass --quality high or max.")
		return
	var quality := argument("--quality")
	var view := viewport_4k()
	GATE.BL.set_look("cine", false)
	var fixture := Fixture.new()
	fixture.args["env-quality"] = quality
	fixture.args["map"] = "storm"
	fixture.rng.seed = 2070
	fixture.build_wait_usec = 180_000_000
	view.add_child(fixture)
	seed(SEED)
	if not await fixture._build("base", SEED) or GATE.PG.stop_if_any():
		return
	var battle = fixture.b
	var deadline := Time.get_ticks_msec() + 180_000
	while battle.world.pending_bakes > 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	if battle.world.pending_bakes > 0 or view.size != SIZE_4K or not is_equal_approx(view.scaling_3d_scale, 1.0):
		fail("The storm did not settle at native 4K.")
		return
	var living: Node3D = battle.world._living
	if living == null:
		fail("Storm weather was not built.")
		return
	var targets := _targets(living, living.get("_gas_patches"))
	var cards: Array = targets[0]
	var volumes: Array = targets[1]
	var fog: bool = battle.env.volumetric_fog_enabled
	if cards.is_empty() or (quality == "max") != (fog and not volumes.is_empty()) \
			or (quality == "high" and (fog or not volumes.is_empty())):
		fail("Expected storm cards at both presets, and storm volumes at Max only.")
		return
	for target: Node3D in cards + volumes:
		if not target.is_visible_in_tree():
			fail("A storm target is already hidden at baseline.")
			return
	# The same loaded scene, pose, and weather clock serve all arms. Hide just the
	# relevant instances. In particular, leave the rest of the fog pass and lights alone.
	battle.process_mode = Node.PROCESS_MODE_DISABLED
	living.set_process(false)
	var cam: Camera3D = view.get_camera_3d()
	if cam == null:
		fail("The 4K storm has no active camera.")
		return
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var pose := cam.global_transform
	var rows := {}
	for arm: String in ARMS:
		if arm == "volumes_masked" and volumes.is_empty():
			rows[arm] = {"status": "not_applicable", "reason": "High does not create storm volumes"}
			continue
		_visibility(cards, volumes, arm)
		await drawn_frames(WARM)
		var samples := []
		for i in SAMPLES:
			await process_frame
			await RenderingServer.frame_post_draw
			var ms := RenderingServer.viewport_get_measured_render_time_gpu(rid)
			if is_finite(ms) and ms > 0.0:
				samples.append(ms)
		if samples.size() != SAMPLES or not cam.global_transform.is_equal_approx(pose):
			fail("Missing GPU samples or camera moved during " + arm)
			return
		rows[arm] = {"status": "measured", "gpu_median_ms": median(samples), "gpu_samples_ms": samples,
			"cards_visible": 0 if arm == "cards_masked" else cards.size(),
			"volumes_visible": 0 if arm == "volumes_masked" else volumes.size()}
		print("PERF2691 storm ", quality, " ", arm, " median GPU ms ", rows[arm]["gpu_median_ms"])
	for arm in ["cards_masked", "volumes_masked", "baseline_repeat"]:
		if rows[arm]["status"] == "measured":
			rows[arm]["gpu_ms_saved_vs_baseline"] = rows["baseline"]["gpu_median_ms"] - rows[arm]["gpu_median_ms"]
	var data := {"seed": SEED, "quality": quality, "resolution": [view.size.x, view.size.y],
		"camera_transform": str(pose), "camera_fov": cam.fov, "weather_clock": living.get("clock"),
		"fog_enabled": fog, "msaa": view.msaa_3d, "arms": rows}
	view.queue_free()
	await process_frame
	STATIC_CACHES.clear_all()
	finish("storm", data)
