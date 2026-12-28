extends SceneTree
# Issue 4921 (PT10 Engine-1): Godot 4.7.2 (#121989) logs
# "ERROR: BUG, indexing did not unpair geometries from light." when an in-tree
# VisualInstance3D mutates its layer/cull mask while paired with a positional light,
# or when attachments free without cleanly stepping out of their scenario.
# Verifies zero light-unpair errors and exact layer/meta/parent/owner/index/lifecycle
# invariants across StageIn, LookRim, RestPool, and FxShip hide/teardown.

const GUARD := preload("res://tools/ci/check_guard.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const LOOK := preload("res://render/look.gd")
const RIM := preload("res://render/look_rim.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const MESH_WATCH := preload("res://render/mesh_watch.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")


class _ErrWatch extends Logger:
	var unpair: Array[String] = []
	var script_errors: Array[String] = []

	func _log_error(fn: String, file: String, line: int, code: String, why: String, _notify: bool, kind: int,
			_traces: Array[ScriptBacktrace]) -> void:
		var text := "%s %s (%s:%d %s)" % [code, why, file, line, fn]
		if code.contains("indexing did not unpair") or why.contains("indexing did not unpair"):
			unpair.append(text)
		elif kind == ERROR_TYPE_SCRIPT:
			script_errors.append(text)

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


func _init() -> void:
	GUARD.arm(self, "pt10_light_unpair_teardown_check", 60.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + msg)


func _make_omni(pos := Vector3.ZERO, rng := 80.0) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.omni_range = rng
	l.light_energy = 2.0
	l.shadow_enabled = false
	return l


func _make_probe(mat: Material = null, layers := 1) -> _ProbeMesh:
	var mi := _ProbeMesh.new()
	mi.mesh = BoxMesh.new()
	mi.material_override = mat if mat != null else StandardMaterial3D.new()
	mi.layers = layers
	return mi


func _check_stage_in() -> void:
	var host := Node3D.new()
	host.name = "StageInHost"
	root.add_child(host)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 12)
	host.add_child(cam)
	var pre_light := _make_omni(Vector3(0, 2, 0))
	host.add_child(pre_light)
	await process_frame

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

	var dyn_light := _make_omni(Vector3(1, 2, 0))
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
	await process_frame
	await process_frame

	stage._on_post()
	_check(mi.layers == (1 | LOOK.RIM_LAYER) and not mi.has_meta(STAGE_IN.META),
		"StageIn._give restores saved+added layers and removes staging meta")
	_check(added_events[0] == added_after_insert and mi.enters == 1 and mi.exits == 0 and mi.readies == 1
		and mi.get_parent() == host and mi.owner == host and mi.get_index() == want_idx,
		"StageIn._give fires zero node_added/_exit_tree/_enter_tree/_ready churn and keeps parent/owner/index")

	# 3. Post-release in-tree mutations via set_visible_layers / add_visible_layer / clear_visible_layer / set_layers_safe.
	STAGE_IN.add_visible_layer(mi, LOOK.FRONT_LAYER)
	_check(mi.layers == (1 | LOOK.RIM_LAYER | LOOK.FRONT_LAYER), "post-release add_visible_layer sets bit")
	await process_frame
	STAGE_IN.clear_visible_layer(mi, LOOK.RIM_LAYER)
	_check(mi.layers == (1 | LOOK.FRONT_LAYER), "post-release clear_visible_layer clears bit")
	await process_frame
	STAGE_IN.set_visible_layers(mi, 1)
	_check(mi.layers == 1, "post-release set_visible_layers writes exact mask")
	await process_frame
	STAGE_IN.set_layers_safe(mi, 0)
	_check(mi.layers == 0, "set_layers_safe writes 0 cleanly in-tree")
	await process_frame
	STAGE_IN.set_layers_safe(mi, 1)
	_check(mi.layers == 1 and added_events[0] == added_after_insert and mi.enters == 1 and mi.exits == 0
		and mi.owner == host and mi.get_index() == want_idx,
		"repeated in-tree layer toggles keep zero tree churn and exact parent/owner/index")

	STAGE_IN.set_light_masks_safe(pre_light, 1)
	_check(pre_light.light_cull_mask == 1 and pre_light.get_parent() == host,
		"set_light_masks_safe updates in-tree Light3D cull mask cleanly")
	await process_frame

	node_added.disconnect(on_added)
	stage.stop()
	dyn_light.queue_free()
	pre_light.queue_free()
	await process_frame
	host.queue_free()
	await process_frame


func _check_look_rim() -> void:
	var host := Node3D.new()
	host.name = "LookRimHost"
	root.add_child(host)
	var omni := _make_omni(Vector3.ZERO, 90.0)
	host.add_child(omni)

	var rim: DirectionalLight3D = RIM.new()
	rim.name = "LookRim"
	host.add_child(rim)
	var front: DirectionalLight3D = RIM.new()
	front.name = "LookFront"
	front.front = true
	host.add_child(front)

	var live_mat := LOOK.hull(StandardMaterial3D.new(), "sunward")
	var live_hull := _make_probe(live_mat, 1)
	host.add_child(live_hull)
	live_hull.owner = host
	var live_idx := live_hull.get_index()

	var wreck_mat := DEAD.cold(live_mat, "sunward")
	var wreck := _make_probe(wreck_mat, 1 | LOOK.RIM_LAYER)
	host.add_child(wreck)
	wreck.owner = host
	var wreck_idx := wreck.get_index()

	var staged_wreck := _make_probe(wreck_mat, STAGE_IN.BIT)
	staged_wreck.set_meta(STAGE_IN.META, 1 | LOOK.RIM_LAYER)
	host.add_child(staged_wreck)

	var loose_holder := Node3D.new()
	loose_holder.set_meta("wreck_piece", true)
	DEAD.tag(loose_holder)
	host.add_child(loose_holder)
	var loose_piece := _make_probe(wreck_mat, 1 | LOOK.RIM_LAYER)
	loose_holder.add_child(loose_piece)

	# Allow MeshWatch deferred flush to run next to the active OmniLight3D.
	await process_frame
	await process_frame
	rim._mark(live_hull)
	front._mark(wreck)
	front._mark(staged_wreck)
	front._mark(loose_piece)
	await process_frame

	_check((live_hull.layers & (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER)) != 0
		and live_hull.enters == 1 and live_hull.exits == 0 and live_hull.readies == 1
		and live_hull.owner == host and live_hull.get_index() == live_idx,
		"LookRim marks live hull with zero tree churn and preserves parent/owner/index")
	_check(wreck.layers == (1 | LOOK.FRONT_LAYER)
		and wreck.enters == 1 and wreck.exits == 0 and wreck.readies == 1
		and wreck.owner == host and wreck.get_index() == wreck_idx,
		"LookRim._mark_dead moves wreck off rim layers onto FRONT_LAYER with zero tree churn")
	_check(staged_wreck.layers == STAGE_IN.BIT and int(staged_wreck.get_meta(STAGE_IN.META, 0)) == (1 | LOOK.FRONT_LAYER),
		"LookRim._mark_dead preserves StageIn staging bit and updates saved meta")
	_check(loose_piece.layers == (1 | RIM.WRECK_FRONT_LAYER),
		"LookRim._mark_dead routes wreck_piece onto WRECK_FRONT_LAYER")
	_check(rim.light_cull_mask == LOOK.RIM_LAYER
		and front.light_cull_mask == (LOOK.RIM_LAYER | LOOK.RIM_SOFT_LAYER | LOOK.FRONT_LAYER),
		"LookRim and LookFront keep exact directional light_cull_mask")

	omni.queue_free()
	await process_frame
	host.queue_free()
	await process_frame


func _check_rest_pool() -> void:
	var host := Node3D.new()
	host.name = "RestPoolHost"
	root.add_child(host)
	var omni := _make_omni(Vector3.ZERO, 120.0)
	host.add_child(omni)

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

	await process_frame
	for cycle in 3:
		shd_pool.rest(fx.now + 10.0)
		_check(shd_pool.resting and mi.layers == 0 and mi.get_parent() == fx and mi.get_index() == start_idx,
			"RestPool.rest cycle %d zeroes opaque pool layers without tree churn" % cycle)
		await process_frame
		shd_pool.wake()
		_check(not shd_pool.resting and mi.layers == start_layers and mi.get_parent() == fx and mi.get_index() == start_idx,
			"RestPool.wake cycle %d restores opaque pool layers without tree churn" % cycle)
		await process_frame
	_check(leaving[0] == 0, "RestPool rest/wake cycles never trigger fx.child_exiting_tree")

	fx.child_exiting_tree.disconnect(on_leave)
	omni.queue_free()
	await process_frame
	fx.release(false)
	host.queue_free()
	await process_frame


func _check_fx_ship_hide_and_teardown() -> void:
	var host := Node3D.new()
	host.name = "FxShipHost"
	root.add_child(host)
	var omni := _make_omni(Vector3(6, 2, -4), 100.0)
	host.add_child(omni)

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
	var hull_mi := _make_probe(LOOK.hull(StandardMaterial3D.new(), "sunward"), 1)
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

	# Attach a pooled picture to _dmg_root and a live recoil jet to verify clean release + detach.
	var pic := fx.pictures().take(fx, "pt10_test_pic", func() -> Material: return StandardMaterial3D.new(), "pt10_pic")
	fx.attach_picture(pic, dmg)
	var jet := MeshInstance3D.new()
	jet.mesh = BoxMesh.new()
	dmg.add_child(jet)
	ship._recoil_jets.append({"n": jet})
	await process_frame

	var shield_xf_before := shield.global_transform
	ship.hide_live_hull()
	_check(shield.get_parent() == pivot and shield.global_transform.is_equal_approx(shield_xf_before),
		"hide_live_hull moves _shield_mi to hull_pivot preserving global_transform")
	_check(not hull_mi.visible and hull_mi.get_parent() == pivot and hull_mi.owner == ship_root
		and hull_mi.get_index() == hull_idx and hull_mi.enters == 1 and hull_mi.exits == 0,
		"hide_live_hull hides hull meshes without reparenting/detaching _dmg_root parent")
	_check(jet.get_parent() == null and jet.is_queued_for_deletion(),
		"hide_live_hull detaches recoil jets before queue_free")
	await process_frame
	_check(not is_instance_valid(jet), "detached recoil jet frees on next frame")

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
	await process_frame
	_check(not is_instance_valid(dmg) and not is_instance_valid(shield)
		and (eng == null or not is_instance_valid(eng)),
		"all detached FxShip attachments free on next frame")

	omni.queue_free()
	await process_frame
	fx.release(false)
	host.queue_free()
	await process_frame


func _run() -> void:
	OS.add_logger(_watch)
	await _check_stage_in()
	await _check_look_rim()
	await _check_rest_pool()
	await _check_fx_ship_hide_and_teardown()
	await process_frame
	OS.remove_logger(_watch)
	_check(_watch.unpair.is_empty(),
		"zero Godot light-unpair errors logged (%d: %s)" % [_watch.unpair.size(), "; ".join(_watch.unpair.slice(0, 3))])
	_check(_watch.script_errors.is_empty(),
		"zero script errors logged (%d: %s)" % [_watch.script_errors.size(), "; ".join(_watch.script_errors.slice(0, 3))])
	FX.clear_static()
	print("PT10_LIGHT_UNPAIR_TEARDOWN %s: %d checks, %d failures (renderer=%s)" % [
		"PASS" if _failures == 0 else "FAIL", _checks, _failures, RenderingServer.get_current_rendering_method()])
	quit(0 if _failures == 0 else 1)
