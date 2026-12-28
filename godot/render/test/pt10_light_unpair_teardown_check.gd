extends SceneTree
# Issue 4921 (PT10 Engine-1): Godot 4.7.2 (#121989) logs
# "ERROR: BUG, indexing did not unpair geometries from light." when an in-tree
# VisualInstance3D mutates its layer/cull mask while paired with a positional light,
# or when attachments free without cleanly stepping out of their scenario.
# Verifies:
# 1. Forward+ real-renderer positive control (proves raw .layers mutation logs unpair
#    errors while StageIn.set_layers_safe logs 0; emits CI_CHECK_REPORT in headless).
# 2. Both teardown orders (free light while geometry sits on non-matching mask, AND
#    free mutated geometry while live light stays in scenario then free that light)
#    across StageIn, LookRim, RestPool, and FxShip hide/teardown.
# 3. Tier 2 seeded differential property sweep (fixed seed 4921, 140 generated cases)
#    against explicit reference state models for StageIn, LookRim, RestPool, and FxShip.

const GUARD := preload("res://tools/ci/check_guard.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const MESH_WATCH := preload("res://render/mesh_watch.gd")
const FX := preload("res://fx/fx.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")

const SWEEP_SEED := 4921
const SHIP_HULL_SIZE := Vector3(12.0, 3.0, 4.0)
const NON_STAGE_MASK := (1 << 19) - 1
const FULL_20BIT_MASK := (1 << 20) - 1


class _ErrWatch extends Logger:
	var _lock := Mutex.new()
	var _bucket := "fixed"
	var _buckets: Dictionary = {
		"fixed": [],
		"raw_control": [],
		"fixed_control": [],
	}
	var script_errors: Array[String] = []

	func set_bucket(name: String) -> void:
		_lock.lock()
		_bucket = name
		if not _buckets.has(name):
			_buckets[name] = []
		_lock.unlock()

	func count(name: String) -> int:
		_lock.lock()
		var n := (_buckets.get(name, []) as Array).size()
		_lock.unlock()
		return n

	func sample(name: String, limit := 3) -> Array[String]:
		_lock.lock()
		var src: Array = _buckets.get(name, [])
		var out: Array[String] = []
		for i in mini(src.size(), limit):
			out.append(str(src[i]))
		_lock.unlock()
		return out

	func script_error_sample(limit := 3) -> Array[String]:
		_lock.lock()
		var out: Array[String] = []
		for i in mini(script_errors.size(), limit):
			out.append(script_errors[i])
		_lock.unlock()
		return out

	func script_error_count() -> int:
		_lock.lock()
		var n := script_errors.size()
		_lock.unlock()
		return n

	func _log_error(fn: String, file: String, line: int, code: String, why: String, _notify: bool, kind: int,
			_traces: Array[ScriptBacktrace]) -> void:
		var text := "%s %s (%s:%d %s)" % [code, why, file, line, fn]
		_lock.lock()
		if code.contains("indexing did not unpair") or why.contains("indexing did not unpair"):
			(_buckets[_bucket] as Array).append(text)
		elif kind == ERROR_TYPE_SCRIPT:
			script_errors.append(text)
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


class _ProbeMesh extends MeshInstance3D:
	var enters := 0
	var exits := 0
	var readies := 0

	func _enter_tree() -> void:
		enters += 1

	func _exit_tree() -> void:
		exits += 1

	func _ready() -> void:
		readies += 1


var _failures := 0
var _checks := 0
var _watch := _ErrWatch.new()
var _start_ms := 0


func _init() -> void:
	GUARD.arm(self, "pt10_light_unpair_teardown_check", 180.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + msg)


func _make_cam(pos := Vector3(0, 8, 28), target := Vector3.ZERO) -> Camera3D:
	var cam := Camera3D.new()
	cam.cull_mask = FULL_20BIT_MASK & ~STAGE_IN.BIT
	cam.near = 0.5
	cam.far = 300.0
	var dir := (target - pos).normalized()
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD
	cam.transform = Transform3D(Basis.looking_at(dir, up), pos)
	return cam


func _make_omni(pos := Vector3.ZERO, rng := 80.0, cull_mask := FULL_20BIT_MASK) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.omni_range = rng
	l.light_energy = 2.0
	l.light_cull_mask = cull_mask
	l.shadow_enabled = false
	return l


func _make_probe(mat: Material = null, layers := 1, size := Vector3(2.0, 2.0, 2.0)) -> _ProbeMesh:
	var mi := _ProbeMesh.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat if mat != null else StandardMaterial3D.new()
	mi.layers = layers
	return mi


func _sync_frames(count := 2) -> void:
	for _i in count:
		await process_frame


func _check_forward_positive_control() -> void:
	var method := RenderingServer.get_current_rendering_method()
	var real_renderer := DisplayServer.get_name() != "headless" and method != "dummy"
	if not real_renderer:
		print("CI_CHECK_REPORT: light_unpair_positive_control=skipped_headless renderer=%s (Dummy light storage skips light pairing; run windowed forward_plus to assert raw>0 and fixed==0)" % method)
		return

	# Positive control A: raw direct .layers mutation must trigger Godot 4.7.2 unpair bug on Forward+.
	await _sync_frames(2)
	RenderingServer.force_sync()
	_watch.set_bucket("raw_control")

	var raw_host := Node3D.new()
	raw_host.name = "RawControlHost"
	root.add_child(raw_host)
	var raw_cam := _make_cam(Vector3(0, 6, 18), Vector3.ZERO)
	raw_host.add_child(raw_cam)
	raw_cam.make_current()
	var raw_omni_a := _make_omni(Vector3(0, 2, 0), 60.0, 1)
	var raw_omni_b := _make_omni(Vector3(2, 2, 0), 60.0, 1)
	raw_host.add_child(raw_omni_a)
	raw_host.add_child(raw_omni_b)
	var raw_mi := _make_probe(null, 1)
	raw_host.add_child(raw_mi)
	await _sync_frames(2)

	# Raw direct write while paired with both lights (pre-fix bug).
	raw_mi.layers = 0
	await _sync_frames(2)
	# Order A: free omni_a while raw_mi sits on non-matching mask 0.
	raw_omni_a.queue_free()
	await _sync_frames(2)
	# Order B: free raw_mi while omni_b remains live in scenario, then free omni_b.
	raw_mi.queue_free()
	await _sync_frames(2)
	raw_omni_b.queue_free()
	await _sync_frames(2)
	raw_host.queue_free()
	await _sync_frames(2)
	RenderingServer.force_sync()

	# Matched fixed control B: StageIn.set_layers_safe across identical pairing and both teardown orders.
	_watch.set_bucket("fixed_control")
	var safe_host := Node3D.new()
	safe_host.name = "SafeControlHost"
	root.add_child(safe_host)
	var safe_cam := _make_cam(Vector3(0, 6, 18), Vector3.ZERO)
	safe_host.add_child(safe_cam)
	safe_cam.make_current()
	var safe_omni_a := _make_omni(Vector3(0, 2, 0), 60.0, 1)
	var safe_omni_b := _make_omni(Vector3(2, 2, 0), 60.0, 1)
	safe_host.add_child(safe_omni_a)
	safe_host.add_child(safe_omni_b)
	var safe_mi := _make_probe(null, 1)
	safe_host.add_child(safe_mi)
	await _sync_frames(2)

	STAGE_IN.set_layers_safe(safe_mi, 0)
	await _sync_frames(2)
	safe_omni_a.queue_free()
	await _sync_frames(2)
	safe_mi.queue_free()
	await _sync_frames(2)
	safe_omni_b.queue_free()
	await _sync_frames(2)
	safe_host.queue_free()
	await _sync_frames(2)
	RenderingServer.force_sync()
	_watch.set_bucket("fixed")

	var raw_hits := _watch.count("raw_control")
	var fixed_hits := _watch.count("fixed_control")
	_check(raw_hits > 0, "Forward+ positive control reproduces raw .layers unpair bug (got %d)" % raw_hits)
	_check(fixed_hits == 0, "Forward+ matched StageIn.set_layers_safe control logs zero unpair errors (got %d)" % fixed_hits)
	print("CI_CHECK_REPORT: light_unpair_positive_control=verified_forward_plus renderer=%s raw_unpair_errors=%d fixed_unpair_errors=%d" % [
		method, raw_hits, fixed_hits])


func _check_stage_in() -> void:
	var host := Node3D.new()
	host.name = "StageInHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 4, 16), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()
	var pre_light := _make_omni(Vector3(0, 2, 0), 80.0, 1)
	var stay_light := _make_omni(Vector3(2, 2, 0), 80.0, 1)
	host.add_child(pre_light)
	host.add_child(stay_light)

	# Paired probe mutated to 0 later to test both Order A and Order B teardowns.
	var mi_off := _make_probe(null, 1)
	mi_off.position = Vector3(-2, 0, 0)
	host.add_child(mi_off)
	await _sync_frames(2)

	# 1. StageIn API contract and off-tree set_layers_safe.
	var off := _make_probe(null, 1)
	STAGE_IN.set_layers_safe(off, 1 | LOOK.RIM_LAYER)
	_check(off.layers == (1 | LOOK.RIM_LAYER) and off.enters == 0 and off.exits == 0,
		"StageIn.set_layers_safe updates an off-tree mesh directly")
	STAGE_IN.set_layers_safe(off, 1 | LOOK.RIM_LAYER)
	_check(off.layers == (1 | LOOK.RIM_LAYER), "StageIn.set_layers_safe is idempotent on equal masks")
	off.free()

	# 2. Live StageIn staging, light culling, meta updates, and release without node_added/tree churn.
	var added_events := [0]
	var on_added := func(n: Node) -> void:
		if n.is_ancestor_of(host) or host.is_ancestor_of(n):
			added_events[0] += 1
	node_added.connect(on_added)

	var stage := STAGE_IN.new()
	stage.cam = cam
	stage.start(host)

	var dyn_light := _make_omni(Vector3(1, 2, 0), 80.0, FULL_20BIT_MASK)
	host.add_child(dyn_light)
	dyn_light.owner = host
	_check((dyn_light.light_cull_mask & STAGE_IN.BIT) == 0 and (dyn_light.shadow_caster_mask & STAGE_IN.BIT) == 0,
		"StageIn._added clears BIT from dynamic Light3D cull and shadow masks")
	_check(dyn_light.get_parent() == host and dyn_light.owner == host,
		"StageIn.hide_layer_from preserves Light3D parent and owner")

	var sibling_a := Node3D.new()
	var sibling_b := Node3D.new()
	host.add_child(sibling_a)
	var mi := _make_probe(null, 1)
	mi.name = "StagedHull"
	host.add_child(mi)
	mi.owner = host
	var want_idx := mi.get_index()
	host.add_child(sibling_b)
	var added_after_insert: int = added_events[0]

	_check(mi.layers == STAGE_IN.BIT and mi.has_meta(STAGE_IN.META) and int(mi.get_meta(STAGE_IN.META, 0)) == 1,
		"StageIn._added stages new GeometryInstance3D on BIT and records original layers")
	_check(mi.enters == 1 and mi.exits == 0 and mi.readies == 1 and mi.owner == host and mi.get_index() == want_idx,
		"StageIn._added preserves _enter_tree/_exit_tree/_ready, owner, and sibling index")

	STAGE_IN.add_visible_layer(mi, LOOK.RIM_LAYER)
	_check(mi.layers == STAGE_IN.BIT and STAGE_IN.visible_layers(mi) == (1 | LOOK.RIM_LAYER),
		"StageIn.add_visible_layer updates staged meta without exposing mesh early")
	await _sync_frames(2)

	stage._on_post()
	_check(mi.layers == (1 | LOOK.RIM_LAYER) and not mi.has_meta(STAGE_IN.META),
		"StageIn._give restores saved+added layers and removes staging meta")
	_check(added_events[0] == added_after_insert and mi.enters == 1 and mi.exits == 0 and mi.readies == 1
		and mi.get_parent() == host and mi.owner == host and mi.get_index() == want_idx,
		"StageIn._give fires zero node_added/_exit_tree/_enter_tree/_ready churn and keeps parent/owner/index")

	# 3. Post-release in-tree mutations plus non-matching teardown orders A and B.
	STAGE_IN.add_visible_layer(mi, LOOK.FRONT_LAYER)
	_check(mi.layers == (1 | LOOK.RIM_LAYER | LOOK.FRONT_LAYER), "post-release add_visible_layer sets bit")
	await process_frame
	STAGE_IN.clear_visible_layer(mi, LOOK.RIM_LAYER)
	_check(mi.layers == (1 | LOOK.FRONT_LAYER), "post-release clear_visible_layer clears bit")
	await process_frame
	STAGE_IN.set_visible_layers(mi, 1)
	_check(mi.layers == 1, "post-release set_visible_layers writes exact mask")
	await _sync_frames(2)

	# Leave mi_off at non-matching mask 0 (do NOT restore before freeing lights or geometry).
	STAGE_IN.set_layers_safe(mi_off, 0)
	_check(mi_off.layers == 0 and added_events[0] == added_after_insert and mi.enters == 1 and mi.exits == 0
		and mi.owner == host and mi.get_index() == want_idx,
		"set_layers_safe mutates paired mesh to 0 with zero tree churn")
	await _sync_frames(2)

	# Order A: free pre_light while mi_off sits on non-matching mask 0.
	pre_light.queue_free()
	await _sync_frames(2)
	# Order B: free mi_off while stay_light stays live in scenario.
	mi_off.queue_free()
	await _sync_frames(2)

	# Also mutate stay_light off mi's mask, then free mi before freeing stay_light.
	STAGE_IN.set_light_masks_safe(stay_light, LOOK.RIM_LAYER)
	_check(stay_light.light_cull_mask == LOOK.RIM_LAYER and stay_light.get_parent() == host,
		"set_light_masks_safe updates in-tree Light3D cull mask cleanly")
	await _sync_frames(2)
	mi.queue_free()
	await _sync_frames(2)

	node_added.disconnect(on_added)
	stage.stop()
	stay_light.queue_free()
	dyn_light.queue_free()
	await _sync_frames(2)
	host.queue_free()
	await _sync_frames(2)


func _check_look_rim() -> void:
	var host := Node3D.new()
	host.name = "LookRimHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 5, 18), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()
	var rim_omni_a := _make_omni(Vector3(0, 2, 0), 90.0, LOOK.RIM_LAYER)
	var rim_omni_b := _make_omni(Vector3(2, 2, 0), 90.0, LOOK.RIM_LAYER)
	host.add_child(rim_omni_a)
	host.add_child(rim_omni_b)

	var live_mat := LOOK.hull(StandardMaterial3D.new(), "sunward")
	var wreck_mat := DEAD.cold(live_mat, "sunward")

	var live_hull := _make_probe(live_mat, 1)
	live_hull.position = Vector3(-4, 0, 0)
	host.add_child(live_hull)
	live_hull.owner = host
	var live_idx := live_hull.get_index()

	# Start wreck and wreck_b live on RIM_LAYER so Forward+ genuinely pairs them with rim_omni_a/b first.
	var wreck := _make_probe(live_mat, 1 | LOOK.RIM_LAYER)
	wreck.position = Vector3(0, 0, 0)
	host.add_child(wreck)
	wreck.owner = host
	var wreck_idx := wreck.get_index()

	var wreck_b := _make_probe(live_mat, 1 | LOOK.RIM_LAYER)
	wreck_b.position = Vector3(4, 0, 0)
	host.add_child(wreck_b)
	await _sync_frames(2)

	var rim: DirectionalLight3D = RIM.new()
	rim.name = "LookRim"
	host.add_child(rim)
	var front: DirectionalLight3D = RIM.new()
	front.name = "LookFront"
	front.front = true
	host.add_child(front)

	var staged_wreck := _make_probe(wreck_mat, STAGE_IN.BIT)
	staged_wreck.set_meta(STAGE_IN.META, 1 | LOOK.RIM_LAYER)
	host.add_child(staged_wreck)

	var loose_holder := Node3D.new()
	loose_holder.set_meta("wreck_piece", true)
	DEAD.tag(loose_holder)
	host.add_child(loose_holder)
	var loose_piece := _make_probe(wreck_mat, 1 | LOOK.RIM_LAYER)
	loose_holder.add_child(loose_piece)
	await _sync_frames(2)

	# Transition paired live hulls to cold wrecks so _mark_dead moves them off RIM_LAYER while paired.
	wreck.material_override = wreck_mat
	wreck_b.material_override = wreck_mat
	rim._mark(live_hull)
	front._mark(wreck)
	front._mark(wreck_b)
	front._mark(staged_wreck)
	front._mark(loose_piece)
	await _sync_frames(2)

	_check((live_hull.layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) != 0
		and live_hull.enters == 1 and live_hull.exits == 0 and live_hull.readies == 1
		and live_hull.owner == host and live_hull.get_index() == live_idx,
		"LookRim marks live hull with zero tree churn and preserves parent/owner/index")
	_check(wreck.layers == (1 | LOOK.FRONT_LAYER) and wreck_b.layers == (1 | LOOK.FRONT_LAYER)
		and wreck.enters == 1 and wreck.exits == 0 and wreck.readies == 1
		and wreck.owner == host and wreck.get_index() == wreck_idx,
		"LookRim._mark_dead moves paired wrecks off RIM_LAYER onto FRONT_LAYER with zero tree churn")
	_check(staged_wreck.layers == STAGE_IN.BIT and int(staged_wreck.get_meta(STAGE_IN.META, 0)) == (1 | LOOK.FRONT_LAYER),
		"LookRim._mark_dead preserves StageIn staging bit and updates saved meta")
	_check(loose_piece.layers == (1 | RIM.WRECK_FRONT_LAYER),
		"LookRim._mark_dead routes wreck_piece onto WRECK_FRONT_LAYER")
	_check(rim.light_cull_mask == LOOK.RIM_LAYER
		and front.light_cull_mask == (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER),
		"LookRim and LookFront keep exact directional light_cull_mask")

	# Order A: free rim_omni_a while wreck and wreck_b sit off RIM_LAYER.
	rim_omni_a.queue_free()
	await _sync_frames(2)
	# Order B: free mutated wreck_b while rim_omni_b stays live, then free rim_omni_b.
	wreck_b.queue_free()
	await _sync_frames(2)
	rim_omni_b.queue_free()
	await _sync_frames(2)
	host.queue_free()
	await _sync_frames(2)


func _check_rest_pool() -> void:
	var host := Node3D.new()
	host.name = "RestPoolHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 6, 20), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()
	var omni_a := _make_omni(Vector3(0, 2, 0), 120.0, 1)
	var omni_b := _make_omni(Vector3(3, 2, 0), 120.0, 1)
	host.add_child(omni_a)
	host.add_child(omni_b)

	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	var shd_pool: FX.RestPool = fx.pools["shd"]
	var mi: MeshInstance3D = shd_pool.mi
	var start_layers := mi.layers
	var start_idx := mi.get_index()

	var leaving := [0]
	var on_leave := func(n: Node) -> void:
		if n == mi:
			leaving[0] += 1
	fx.child_exiting_tree.connect(on_leave)

	# Pair awake pool mesh with omni_a and omni_b first.
	await _sync_frames(2)
	shd_pool.rest(fx.now + 10.0)
	_check(shd_pool.resting and mi.layers == 0 and mi.get_parent() == fx and mi.get_index() == start_idx,
		"RestPool.rest zeroes opaque pool layers without tree churn")
	await _sync_frames(2)
	shd_pool.wake()
	_check(not shd_pool.resting and mi.layers == start_layers and mi.get_parent() == fx and mi.get_index() == start_idx,
		"RestPool.wake restores opaque pool layers without tree churn")
	await _sync_frames(2)

	# Finish resting (mi.layers == 0) BEFORE teardown so both orders run with non-matching mask!
	shd_pool.rest(fx.now + 20.0)
	_check(shd_pool.resting and mi.layers == 0, "RestPool enters resting state before teardown")
	_check(leaving[0] == 0, "RestPool rest/wake transitions never trigger fx.child_exiting_tree")
	await _sync_frames(2)

	fx.child_exiting_tree.disconnect(on_leave)
	# Order A: free omni_a while shd_pool.mi stays resting (layers == 0).
	omni_a.queue_free()
	await _sync_frames(2)
	# Order B: release and free fx (freeing mi while layers == 0) while omni_b stays live in scenario.
	fx.release(false)
	fx.queue_free()
	await _sync_frames(2)
	omni_b.queue_free()
	await _sync_frames(2)
	host.queue_free()
	await _sync_frames(2)


func _check_fx_ship_hide_and_teardown() -> void:
	var host := Node3D.new()
	host.name = "FxShipHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(6, 8, 22), Vector3(6, 0, -4))
	host.add_child(cam)
	cam.make_current()
	var omni_a := _make_omni(Vector3(6, 3, -4), 100.0, FULL_20BIT_MASK)
	var omni_b := _make_omni(Vector3(9, 3, -2), 100.0, FULL_20BIT_MASK)
	host.add_child(omni_a)
	host.add_child(omni_b)

	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	var ship_root := Node3D.new()
	ship_root.name = "ShipFixture"
	ship_root.position = Vector3(6, 0, -4)
	ship_root.rotation.y = 0.45
	host.add_child(ship_root)
	var pivot := Node3D.new()
	pivot.name = "hull_pivot"
	ship_root.add_child(pivot)
	# Ship-proportioned hull (12x3x4) keeps fitted shield voxel bake fast on hosted CI.
	var hull_mi := _make_probe(LOOK.hull(StandardMaterial3D.new(), "sunward"), 1, SHIP_HULL_SIZE)
	hull_mi.name = "plating"
	hull_mi.position = Vector3(1.5, 0.25, 0.0)
	pivot.add_child(hull_mi)
	hull_mi.owner = ship_root
	var hull_idx := hull_mi.get_index()

	fx.add_ship("ship_u", ship_root, {"faction": "sunward", "cls": "Cruiser", "meshes": [hull_mi]})
	var ship: FX_SHIP = fx.ship("ship_u")
	_check(ship != null and is_instance_valid(ship._shield_mi) and is_instance_valid(ship._dmg_root),
		"FxShip fixture registered with shield and damage root")
	var shield := ship._shield_mi
	var dmg := ship._dmg_root
	var eng := ship._eng_node
	var trail_nodes: Array[Node] = []
	for t in ship._trails:
		if is_instance_valid(t["mi"]):
			trail_nodes.append(t["mi"] as Node)

	# Keep shield and recoil jet visible across 2 frames so Forward+ pairs them with live lights.
	shield.visible = true
	var pic := fx.pictures().take(fx, "pt10_test_pic", func() -> Material: return StandardMaterial3D.new(), "pt10_pic")
	fx.attach_picture(pic, dmg)
	var jet := _make_probe(null, 1, Vector3(1.0, 1.0, 2.0))
	dmg.add_child(jet)
	ship._recoil_jets.append({"n": jet})
	await _sync_frames(2)

	var shield_xf_before := shield.global_transform
	ship.hide_live_hull()
	_check(shield.get_parent() == pivot and shield.global_transform.is_equal_approx(shield_xf_before),
		"hide_live_hull moves _shield_mi to hull_pivot preserving global_transform")
	_check(not hull_mi.visible and hull_mi.get_parent() == pivot and hull_mi.owner == ship_root
		and hull_mi.get_index() == hull_idx and hull_mi.enters == 1 and hull_mi.exits == 0,
		"hide_live_hull hides hull meshes without reparenting/detaching _dmg_root parent")
	_check(jet.get_parent() == null and jet.is_queued_for_deletion(),
		"hide_live_hull detaches recoil jets before queue_free")
	await _sync_frames(2)
	_check(not is_instance_valid(jet), "detached recoil jet frees on next frame while lights stay live")

	# Teardown while omni_a and omni_b stay live in scenario (Order B).
	ship.teardown(fx)
	_check(dmg.get_parent() == null and dmg.is_queued_for_deletion(),
		"teardown detaches _dmg_root before queue_free")
	_check(not is_instance_valid(eng) or (eng.get_parent() == null and eng.is_queued_for_deletion()),
		"teardown detaches _eng_node before queue_free")
	_check(shield.get_parent() == null and shield.is_queued_for_deletion(),
		"teardown detaches _shield_mi before queue_free")
	var trails_detached := true
	for tn in trail_nodes:
		if is_instance_valid(tn) and (tn.get_parent() != null or not tn.is_queued_for_deletion()):
			trails_detached = false
	_check(trails_detached, "teardown detaches all trail meshes before queue_free")
	_check(is_instance_valid(pic) and pic.get_parent() == fx,
		"teardown releases attached pictures back to fx before detaching _dmg_root")
	await _sync_frames(2)
	_check(not is_instance_valid(dmg) and not is_instance_valid(shield)
		and (eng == null or not is_instance_valid(eng)),
		"all detached FxShip attachments free cleanly while lights remain live")

	omni_a.queue_free()
	await _sync_frames(2)
	omni_b.queue_free()
	await _sync_frames(2)
	fx.release(false)
	host.queue_free()
	await _sync_frames(2)


func _rand_xf(rng: RandomNumberGenerator) -> Transform3D:
	var axis := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
	if axis.length() < 0.05:
		axis = Vector3.UP
	var b := Basis(axis.normalized(), rng.randf_range(-PI, PI))
	var sc := rng.randf_range(0.7, 1.5)
	b = b.scaled(Vector3(sc, sc, sc))
	var pos := Vector3(rng.randf_range(-8.0, 8.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-8.0, 8.0))
	return Transform3D(b, pos)


func _check_diff_stage_and_rim(rng: RandomNumberGenerator) -> void:
	var host := Node3D.new()
	host.name = "DiffStageRimHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 8, 24), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()

	var rim: DirectionalLight3D = RIM.new()
	rim.name = "LookRim"
	host.add_child(rim)
	var front: DirectionalLight3D = RIM.new()
	front.name = "LookFront"
	front.front = true
	host.add_child(front)

	var lights: Array[OmniLight3D] = [
		_make_omni(Vector3(-3, 2, 0), 90.0, 1),
		_make_omni(Vector3(3, 2, 0), 90.0, 1 | LOOK.RIM_LAYER),
	]
	var light_ref: Array[Dictionary] = []
	for l in lights:
		host.add_child(l)
		l.owner = host
		light_ref.append({"cull": l.light_cull_mask, "shadow": l.shadow_caster_mask})

	var live_mat := LOOK.hull(StandardMaterial3D.new(), "sunward")
	var wreck_mat := DEAD.cold(live_mat, "sunward")
	var plain_mat := StandardMaterial3D.new()

	var probes: Array[_ProbeMesh] = []
	var probe_ref: Array[Dictionary] = []
	for i in 4:
		var holder := Node3D.new()
		holder.name = "Holder_%d" % i
		host.add_child(holder)
		var mi := _make_probe(plain_mat, 1)
		mi.name = "Probe_%d" % i
		mi.position = Vector3((i - 1.5) * 3.5, 0.0, 0.0)
		holder.add_child(mi)
		mi.owner = host
		probes.append(mi)
		probe_ref.append({
			"holder": holder,
			"staged": false,
			"vis": 1,
			"index": mi.get_index(),
			"enters": mi.enters,
			"exits": mi.exits,
			"readies": mi.readies,
			"kind": 0,   # 0 plain, 1 live_hull, 2 dead_hull
			"wreck_piece": false,
		})
	# Wait for MeshWatch initial flush before recording baseline counts.
	await _sync_frames(2)

	var mw = MESH_WATCH.of(self)
	var flushes_before: int = mw.flushes
	var added_events := [0]
	var on_added := func(n: Node) -> void:
		if host.is_ancestor_of(n) and not (n is DirectionalLight3D and n.name == "WreckFront"):
			added_events[0] += 1
	node_added.connect(on_added)

	var stage := STAGE_IN.new()
	stage.root = host
	stage.cam = cam
	stage.draining = true

	var step_ok := true
	var first_err := ""
	var bit_choices: Array[int] = [1, 1 << 1, 1 << 2, LOOK.RIM_LAYER, LOOK.RIM_SOFT_LAYER, LOOK.FRONT_LAYER, RIM.WRECK_FRONT_LAYER]

	for step in 64:
		var pi := rng.randi_range(0, probes.size() - 1)
		var g: _ProbeMesh = probes[pi]
		var r: Dictionary = probe_ref[pi]
		var op := rng.randi_range(0, 7)
		match op:
			0:
				var m := rng.randi_range(0, NON_STAGE_MASK)
				STAGE_IN.set_visible_layers(g, m)
				r["vis"] = m
			1:
				var b: int = bit_choices[rng.randi_range(0, bit_choices.size() - 1)]
				STAGE_IN.add_visible_layer(g, b)
				r["vis"] = int(r["vis"]) | b
			2:
				var b: int = bit_choices[rng.randi_range(0, bit_choices.size() - 1)]
				STAGE_IN.clear_visible_layer(g, b)
				r["vis"] = int(r["vis"]) & ~b
			3:
				if not bool(r["staged"]):
					var m := rng.randi_range(0, NON_STAGE_MASK)
					STAGE_IN.set_layers_safe(g, m)
					r["vis"] = m
			4:
				if not bool(r["staged"]):
					stage._added(g)
					r["staged"] = true
				else:
					stage._give(g)
					stage._queue.erase(g.get_instance_id())
					r["staged"] = false
			5:
				var li := rng.randi_range(0, lights.size() - 1)
				var l := lights[li]
				var lr: Dictionary = light_ref[li]
				var cm := rng.randi_range(0, FULL_20BIT_MASK)
				if rng.randi_range(0, 1) == 0:
					var sm := rng.randi_range(0, FULL_20BIT_MASK)
					STAGE_IN.set_light_masks_safe(l, cm, sm)
					lr["cull"] = cm
					lr["shadow"] = sm
				else:
					STAGE_IN.set_light_masks_safe(l, cm)
					lr["cull"] = cm
				if rng.randi_range(0, 3) == 0:
					STAGE_IN.hide_layer_from(null, [l])
					lr["cull"] = int(lr["cull"]) & ~STAGE_IN.BIT
					lr["shadow"] = int(lr["shadow"]) & ~STAGE_IN.BIT
			6:
				# Transition probe kind and invoke LookRim._mark / LookFront._mark.
				var next_kind := rng.randi_range(0, 2)
				var wp := rng.randi_range(0, 1) == 1
				var holder: Node3D = r["holder"]
				if wp:
					holder.set_meta("wreck_piece", true)
				elif holder.has_meta("wreck_piece"):
					holder.remove_meta("wreck_piece")
				r["kind"] = next_kind
				r["wreck_piece"] = wp
				g.material_override = plain_mat if next_kind == 0 else (live_mat if next_kind == 1 else wreck_mat)
				var use_front := rng.randi_range(0, 1) == 1
				(front if use_front else rim)._mark(g)
				var cur_vis := int(r["vis"])
				if next_kind == 2:
					var dead_layer := RIM.WRECK_FRONT_LAYER if wp else LOOK.FRONT_LAYER
					r["vis"] = (cur_vis & ~(LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER | RIM.WRECK_FRONT_LAYER)) | dead_layer
				elif (cur_vis & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) == 0:
					if next_kind == 1:
						r["vis"] = cur_vis | LOOK.RIM_LAYER
					elif use_front and wp:
						r["vis"] = cur_vis | RIM.WRECK_FRONT_LAYER
			7:
				# Release all queued probes through StageIn._on_post() deterministically.
				stage.step = 8
				stage._on_post()
				for k in probes.size():
					probe_ref[k]["staged"] = false

		var want_staged := bool(r["staged"])
		var want_vis := int(r["vis"])
		var want_live_layers := STAGE_IN.BIT if want_staged else want_vis
		var got_meta_ok := (g.has_meta(STAGE_IN.META) and int(g.get_meta(STAGE_IN.META, -1)) == want_vis) if want_staged else (not g.has_meta(STAGE_IN.META))
		if g.layers != want_live_layers or STAGE_IN.visible_layers(g) != want_vis or not got_meta_ok \
				or g.get_parent() != r["holder"] or g.owner != host or g.get_index() != int(r["index"]) \
				or g.enters != int(r["enters"]) or g.exits != int(r["exits"]) or g.readies != int(r["readies"]):
			step_ok = false
			if first_err == "":
				first_err = "step=%d op=%d probe=%d layers=%d want=%d vis=%d want_vis=%d staged=%s meta_ok=%s" % [
					step, op, pi, g.layers, want_live_layers, STAGE_IN.visible_layers(g), want_vis, str(want_staged), str(got_meta_ok)]
		for li in lights.size():
			var l := lights[li]
			var lr: Dictionary = light_ref[li]
			if l.light_cull_mask != int(lr["cull"]) or l.shadow_caster_mask != int(lr["shadow"]) \
					or l.get_parent() != host or l.owner != host:
				step_ok = false
				if first_err == "":
					first_err = "step=%d light=%d cull=%d want=%d shadow=%d want=%d" % [
						step, li, l.light_cull_mask, int(lr["cull"]), l.shadow_caster_mask, int(lr["shadow"])]
		if (step + 1) % 8 == 0:
			await process_frame

	_check(step_ok, "Tier 2 StageIn+LookRim 64-step differential sweep matches reference model (%s)" % first_err)
	_check(added_events[0] == 0 and mw.flushes == flushes_before,
		"Tier 2 StageIn+LookRim sweep triggers zero node_added or MeshWatch churn (added=%d flushes=%d/%d)" % [
			added_events[0], mw.flushes, flushes_before])

	# Teardown with non-matching masks in BOTH orders:
	# leave probes 0..1 on layer 0 and probes 2..3 staged on BIT; lights on mask 1.
	STAGE_IN.set_light_masks_safe(lights[0], 1)
	STAGE_IN.set_light_masks_safe(lights[1], 1)
	await _sync_frames(2)
	for i in probes.size():
		if bool(probe_ref[i]["staged"]):
			stage._give(probes[i])
			stage._queue.erase(probes[i].get_instance_id())
		STAGE_IN.set_layers_safe(probes[i], 1)
	await _sync_frames(2)
	STAGE_IN.set_layers_safe(probes[0], 0)
	STAGE_IN.set_layers_safe(probes[1], 0)
	stage._added(probes[2])
	stage._added(probes[3])
	await _sync_frames(2)
	# Order A: free lights[0] while probes sit on 0 / BIT.
	lights[0].queue_free()
	await _sync_frames(2)
	# Order B: free probes while lights[1] stays live, then free lights[1].
	for g in probes:
		g.queue_free()
	await _sync_frames(2)
	lights[1].queue_free()
	await _sync_frames(2)

	node_added.disconnect(on_added)
	stage.stop()
	host.queue_free()
	await _sync_frames(2)


func _check_diff_rest_pool(rng: RandomNumberGenerator) -> void:
	var host := Node3D.new()
	host.name = "DiffRestPoolHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 6, 20), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()
	var omni_a := _make_omni(Vector3(-2, 2, 0), 120.0, FULL_20BIT_MASK)
	var omni_b := _make_omni(Vector3(2, 2, 0), 120.0, FULL_20BIT_MASK)
	host.add_child(omni_a)
	host.add_child(omni_b)

	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	var shd_pool: FX.RestPool = fx.pools["shd"]
	var mi: MeshInstance3D = shd_pool.mi
	var start_idx := mi.get_index()
	var leaving := [0]
	var on_leave := func(n: Node) -> void:
		if n == mi:
			leaving[0] += 1
	fx.child_exiting_tree.connect(on_leave)
	await _sync_frames(2)

	var ref_resting := false
	var ref_saved := mi.layers
	var ref_live := mi.layers
	var ref_ends := shd_pool.ends
	var sim_now := 0.0
	var step_ok := true
	var first_err := ""

	for step in 48:
		var op := rng.randi_range(0, 5)
		match op:
			0:
				# Emit a non-looping shard packet.
				var t0 := sim_now
				var life := rng.randf_range(0.15, 1.5)
				var pkt := POOLS.pack(Vector4(0, 0, 0, t0), Vector4(0, 1, 0, life),
					Vector4(0, 1, 0, 1), Vector4(1, 0, 0, 0), Vector4(0, 0, 0, 0))
				shd_pool.emit(pkt)
				ref_ends = maxf(ref_ends, t0 + life)
				if ref_resting:
					ref_resting = false
					ref_live = ref_saved
			1, 2:
				# Attempt rest at current sim_now (tests both early no-op and eligible rest + repeat rest).
				sim_now += rng.randf_range(0.02, 2.0)
				shd_pool.rest(sim_now)
				if not ref_resting and sim_now > ref_ends + FX.RestPool.SLACK:
					ref_resting = true
					ref_saved = ref_live
					ref_live = 0
			3:
				# Wake (including repeated wake no-op).
				shd_pool.wake()
				if ref_resting:
					ref_resting = false
					ref_live = ref_saved
			4:
				# Mutate awake layer mask via set_layers_safe; verify next rest/wake preserves it.
				if not ref_resting:
					var next_mask := rng.randi_range(1, 7)
					STAGE_IN.set_layers_safe(mi, next_mask)
					ref_live = next_mask
			5:
				# Advance past ends + SLACK and rest.
				sim_now = maxf(sim_now, ref_ends) + FX.RestPool.SLACK + rng.randf_range(0.05, 0.5)
				shd_pool.rest(sim_now)
				if not ref_resting and sim_now > ref_ends + FX.RestPool.SLACK:
					ref_resting = true
					ref_saved = ref_live
					ref_live = 0

		var ends_ok := shd_pool.ends == ref_ends or is_equal_approx(shd_pool.ends, ref_ends)
		if shd_pool.resting != ref_resting or mi.layers != ref_live or not ends_ok \
				or mi.get_parent() != fx or mi.get_index() != start_idx:
			step_ok = false
			if first_err == "":
				first_err = "step=%d op=%d resting=%s/%s layers=%d/%d ends=%.3f/%.3f" % [
					step, op, str(shd_pool.resting), str(ref_resting), mi.layers, ref_live, shd_pool.ends, ref_ends]
		if (step + 1) % 8 == 0:
			await process_frame

	_check(step_ok, "Tier 2 RestPool 48-step differential state sweep matches reference model (%s)" % first_err)
	_check(leaving[0] == 0, "Tier 2 RestPool sweep never triggers fx.child_exiting_tree (%d)" % leaving[0])

	# End resting and run BOTH Order A and Order B teardowns while mi.layers == 0.
	sim_now = maxf(sim_now, ref_ends) + 1.0
	shd_pool.rest(sim_now)
	_check(shd_pool.resting and mi.layers == 0, "Tier 2 RestPool finishes resting before light teardown")
	await _sync_frames(2)

	fx.child_exiting_tree.disconnect(on_leave)
	omni_a.queue_free()
	await _sync_frames(2)
	fx.release(false)
	fx.queue_free()
	await _sync_frames(2)
	omni_b.queue_free()
	await _sync_frames(2)
	host.queue_free()
	await _sync_frames(2)


func _check_diff_fx_ship(rng: RandomNumberGenerator) -> void:
	var host := Node3D.new()
	host.name = "DiffFxShipHost"
	root.add_child(host)
	var cam := _make_cam(Vector3(0, 10, 26), Vector3.ZERO)
	host.add_child(cam)
	cam.make_current()
	var omni_a := _make_omni(Vector3(-4, 3, 0), 100.0, FULL_20BIT_MASK)
	var omni_b := _make_omni(Vector3(4, 3, 0), 100.0, FULL_20BIT_MASK)
	host.add_child(omni_a)
	host.add_child(omni_b)

	# 1. 24 seeded differential permutations of _move_node_clean and _detach_and_free.
	var branch_a := Node3D.new()
	branch_a.name = "BranchA"
	host.add_child(branch_a)
	var sub_a := Node3D.new()
	sub_a.name = "SubA"
	branch_a.add_child(sub_a)
	var branch_b := Node3D.new()
	branch_b.name = "BranchB"
	host.add_child(branch_b)
	var off_parent := Node3D.new()
	off_parent.name = "OffParent"
	var parents: Array[Node3D] = [host, branch_a, sub_a, branch_b, off_parent]

	var move_ok := true
	var first_err := ""
	for case_idx in 24:
		branch_a.transform = _rand_xf(rng)
		sub_a.transform = _rand_xf(rng)
		branch_b.transform = _rand_xf(rng)
		off_parent.transform = _rand_xf(rng)

		var src_i := rng.randi_range(0, parents.size() - 1)
		var dst_i := rng.randi_range(0, parents.size() - 1)
		var src := parents[src_i]
		var dst := parents[dst_i]

		var node := _make_probe(null, 1)
		node.transform = _rand_xf(rng)
		src.add_child(node)

		# Choose valid owner regime on src: null, src itself, or an ancestor of src.
		var owner_mode := rng.randi_range(0, 2)
		if owner_mode == 1:
			node.owner = src
		elif owner_mode == 2:
			node.owner = host if src != off_parent else off_parent
		var keep_owner := node.owner
		var same_parent := src == dst
		var had_global := node.is_inside_tree() and dst.is_inside_tree()
		var want_xf := node.global_transform if had_global else node.transform
		var want_owner: Node = keep_owner if same_parent else (
			keep_owner if (keep_owner != null and (keep_owner == dst or keep_owner.is_ancestor_of(dst))) else null)

		FX_SHIP._move_node_clean(node, dst)
		var got_xf := node.global_transform if had_global else node.transform
		if node.get_parent() != dst or node.owner != want_owner or not got_xf.is_equal_approx(want_xf):
			move_ok = false
			if first_err == "":
				first_err = "case=%d src=%s dst=%s parent_ok=%s owner_ok=%s xf_ok=%s" % [
					case_idx, src.name, dst.name, str(node.get_parent() == dst),
					str(node.owner == want_owner), str(got_xf.is_equal_approx(want_xf))]

		# Detach and free (plus idempotent second call) while omni_a/b stay live.
		FX_SHIP._detach_and_free(node)
		FX_SHIP._detach_and_free(node)
		if node.get_parent() != null or node.visible or not node.is_queued_for_deletion():
			move_ok = false
			if first_err == "":
				first_err = "case=%d detach failed parent=%s vis=%s queued=%s" % [
					case_idx, str(node.get_parent()), str(node.visible), str(node.is_queued_for_deletion())]
		if (case_idx + 1) % 8 == 0:
			await process_frame

	off_parent.free()
	_check(move_ok, "Tier 2 FxShip 24-case _move_node_clean/_detach_and_free differential sweep (%s)" % first_err)

	# 2. 4 randomized full FxShip hide/teardown scenarios next to live OmniLight3Ds.
	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	var ships_ok := true
	var ship_err := ""
	for sc in 4:
		var use_shield := (sc % 2) == 0
		var use_pivot := rng.randi_range(0, 1) == 1
		var do_hide := rng.randi_range(0, 1) == 1
		var jet_count := rng.randi_range(0, 3)
		var pic_count := rng.randi_range(0, 2)
		var fac_id := "sunward" if use_shield else "eclipse"

		var sroot := Node3D.new()
		sroot.name = "DiffShip_%d" % sc
		sroot.transform = _rand_xf(rng)
		host.add_child(sroot)
		var attach_parent: Node3D = sroot
		if use_pivot:
			var pv := Node3D.new()
			pv.name = "hull_pivot"
			pv.position = Vector3(0.5, 0.2, -0.3)
			sroot.add_child(pv)
			attach_parent = pv
		var hull_mi := _make_probe(LOOK.hull(StandardMaterial3D.new(), fac_id), 1, SHIP_HULL_SIZE)
		hull_mi.name = "plating"
		attach_parent.add_child(hull_mi)

		var sid := "diff_ship_%d" % sc
		fx.add_ship(sid, sroot, {"faction": fac_id, "cls": "Cruiser", "meshes": [hull_mi]})
		var ship: FX_SHIP = fx.ship(sid)
		var shield := ship._shield_mi
		var dmg := ship._dmg_root
		if is_instance_valid(shield):
			shield.visible = true

		var jets: Array[Node3D] = []
		for _j in jet_count:
			var jn := _make_probe(null, 1, Vector3(0.8, 0.8, 1.6))
			dmg.add_child(jn)
			ship._recoil_jets.append({"n": jn})
			jets.append(jn)
		var pics: Array[Node] = []
		for p_i in pic_count:
			var pn := fx.pictures().take(fx, "pt10_diff_pic_%d_%d" % [sc, p_i],
				func() -> Material: return StandardMaterial3D.new(), "pt10_dp")
			fx.attach_picture(pn, dmg)
			pics.append(pn)
		await _sync_frames(2)

		if do_hide:
			var xf_before := shield.global_transform if is_instance_valid(shield) else Transform3D.IDENTITY
			ship.hide_live_hull()
			if is_instance_valid(shield):
				var want_p: Node = ship.hull_pivot if is_instance_valid(ship.hull_pivot) else sroot
				if shield.get_parent() != want_p or not shield.global_transform.is_equal_approx(xf_before):
					ships_ok = false
					ship_err = "sc=%d shield reparent mismatch" % sc
			if hull_mi.visible:
				ships_ok = false
				ship_err = "sc=%d hull still visible after hide" % sc
			for jn in jets:
				if jn.get_parent() != null or not jn.is_queued_for_deletion():
					ships_ok = false
					ship_err = "sc=%d jet not detached on hide" % sc
			await process_frame

		ship.teardown(fx)
		if dmg.get_parent() != null or not dmg.is_queued_for_deletion():
			ships_ok = false
			ship_err = "sc=%d dmg not detached on teardown" % sc
		if is_instance_valid(shield) and (shield.get_parent() != null or not shield.is_queued_for_deletion()):
			ships_ok = false
			ship_err = "sc=%d shield not detached on teardown" % sc
		for pn in pics:
			if not is_instance_valid(pn) or pn.get_parent() != fx:
				ships_ok = false
				ship_err = "sc=%d pic not returned to fx" % sc
		await _sync_frames(2)
		sroot.queue_free()
		await process_frame

	_check(ships_ok, "Tier 2 FxShip 4-scenario lifecycle sweep matches reference invariants (%s)" % ship_err)

	omni_a.queue_free()
	await _sync_frames(2)
	omni_b.queue_free()
	await _sync_frames(2)
	fx.release(false)
	host.queue_free()
	await _sync_frames(2)


func _check_differential_sweep() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SWEEP_SEED
	await _check_diff_stage_and_rim(rng)
	await _check_diff_rest_pool(rng)
	await _check_diff_fx_ship(rng)


func _run() -> void:
	_start_ms = Time.get_ticks_msec()
	OS.add_logger(_watch)
	await _check_forward_positive_control()
	await _check_stage_in()
	await _check_look_rim()
	await _check_rest_pool()
	await _check_fx_ship_hide_and_teardown()
	await _check_differential_sweep()
	await _sync_frames(2)
	RenderingServer.force_sync()
	OS.remove_logger(_watch)

	var unpair_n := _watch.count("fixed")
	var script_n := _watch.script_error_count()
	_check(unpair_n == 0,
		"zero Godot light-unpair errors logged (%d: %s)" % [unpair_n, "; ".join(_watch.sample("fixed"))])
	_check(script_n == 0,
		"zero script errors logged (%d: %s)" % [script_n, "; ".join(_watch.script_error_sample())])
	FX.clear_static()
	var elapsed_ms := Time.get_ticks_msec() - _start_ms
	print("PT10_LIGHT_UNPAIR_TEARDOWN %s: %d checks, %d failures, %d ms (renderer=%s, seed=%d)" % [
		"PASS" if _failures == 0 else "FAIL", _checks, _failures, elapsed_ms,
		RenderingServer.get_current_rendering_method(), SWEEP_SEED])
	quit(0 if _failures == 0 else 1)
