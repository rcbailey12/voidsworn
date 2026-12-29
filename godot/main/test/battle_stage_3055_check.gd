extends SceneTree
# Issue 3055 (Neon's moonshot Bet B): one battle stage kept for the session. Plays the same quick battle (seed 1001) on
# one battle node four times, parking it, freeing its battle's nodes and resetting it in between as main.gd does, and
# checks that nothing of one battle reaches the next: no ship, world, view, wreck or HUD of the last battle, the effects
# keep their pools but no ship or job, the environment and lights back as the stage made them, the script state back to
# a fresh scene's, and the process's node count flat from the second reset on (no node grows battle over battle). Also
# Map3D's battle release (item 2): its hidden full-screen target drops to 2 x 2 with no MSAA and comes back as it was.
# Headless: no pipelines or warm-up; the PC load clock (OPUS3010_LOAD_CLOCK.bat) times the real thing.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const MAP3D := preload("res://ui/campaign/map3d.gd")
const StageIn := preload("res://render/stage_in.gd")
const ClockDrive := preload("res://main/load_clock_drive.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const Rocks := preload("res://world/world_rocks.gd")
const Death := preload("res://fx/fx_death.gd")
const CombatVfx := preload("res://fx/fx_combat_vfx.gd")
const DeathVfx := preload("res://fx/fx_death_vfx.gd")
const FxShip := preload("res://fx/fx_ship.gd")
const Hull := preload("res://fx/fx_hull.gd")
const WorldBake := preload("res://world/world_bake.gd")

class StageHost extends "res://main/main.gd":
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_DISABLED


class StockBoard extends "res://render/board.gd":
	func _wreck_hulk_codes() -> Array:
		return ["stage_3055_fixture"]


var failures := 0


func _init() -> void:
	GUARD.arm(self, "battle_stage_3055_check", 600)
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + why)


func _load_to_cover(b: Node, k: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 300000:
		if b.get("_deployment_api") != null and b.hud.get("ask_panel") != null:
			b._on_action("ask", "skip_skill_target")
		if int(b.get("cover_drop_us")) > 0 and not b.warming:
			return true
		if not (b.errors as Array).is_empty():
			_check(false, "battle %d: %s" % [k, str(b.errors)])
			return false
		await process_frame
	_check(false, "battle %d never finished loading (phase %s)" % [k, b.load_phase])
	return false


func _args_for(k: int) -> Dictionary:
	return {"seed": "1001", "fac": "hullbreakers", "map": "storm", "no-tips": true, "sliced-load": true,
		"quality": "high", "nebula_wake": "true", "taa": false}


func _run() -> void:
	if OS.get_name() == "Windows":
		var mem := ClockDrive.process_ram_sample()
		_check(mem["ram_source"] == "windows_working_set" and float(mem.get("ram_mb", 0)) > 0,
			"the packaged soak's Windows working set reader returns a positive sample (%s)" % str(mem))
	# A timeout can destroy the pools after the rules worker has already finished.
	var main := StageHost.new()
	root.add_child(main)
	main.args["stage"] = true
	var failed = main._battle_node(_args_for(1))
	failed.external = true
	root.add_child(failed)
	failed._load_worker_timeout("stage regression")
	_check(failed.gfx.pools.is_empty() and not failed.recovery_worker_active(), "timeout released pools without a running worker")
	main._park_stage(failed, {})
	_check(main.stage_battle == null and failed.is_queued_for_deletion(), "recovery discards the released stage")
	await process_frame
	_check(not is_instance_valid(failed), "the released battle was freed before retry")
	var b = main._battle_node(_args_for(1))
	_check(b == main.stage_battle and b.stage_mode, "Quick Battle retry creates a fresh stage")
	main.free()
	b.external = true
	root.add_child(b)
	_check(b.gfx.pools.has("nlance"), "the retry has its lance pool before the first load")
	b.softlock_s = 1.0e9
	var kids: int = (b._stage_kids as Dictionary).size()
	var env_bg: int = b.env.background_mode
	var key_energy: float = b.key_light.light_energy
	var nodes_after_reset: Array = []
	var seen_after_reset: Array = []
	var fx_kids: int = b.gfx.get_child_count()
	var old_root = b.hud.root
	var old_ledger = b.hud.ledger
	for k in range(1, 5):
		b.ai_level = "standard"   # The same rules setup as the Load Clock's Quick battle.
		b.start_default()
		if not await _load_to_cover(b, k):
			break
		_check(int(b.stage_battles) == k, "battle %d is battle %d on the stage" % [k, int(b.stage_battles)])
		var ships: int = (b.gfx.ships as Dictionary).size()
		_check(ships >= 6, "battle %d has its ships in the effects (%d)" % [k, ships])
		_check(b.world != null and (b.views as Dictionary).size() == ships, "battle %d has its world and ship views" % k)
		_check_sway_reuse(b.gfx)
		print("battle %d: %d cut hits, %d shield installs, %d contour keys" % [k,
			b.gfx.installs.get("stage cut reused", 0), b.gfx.installs.get("shield skin", 0), b.gfx.shield_keys.size()])
		if k > 1:
			_check(b.gfx.installs.get("shield skin", 0) == 0, "repeat fleet needs no shield workers")
		b.gfx.shield_poses[["retired", "unused contour"]] = [TriangleMesh.new(), []]
		var old_hud = b.hud
		var old_api = b.api
		var old_world: WeakRef = weakref(b.world)
		var old_living: WeakRef = weakref(b.world._living) if b.world._living != null else null
		var old_views: Array[WeakRef] = []
		for view in b.views.values():
			old_views.append(weakref(view))
		b.plate_odds["old_ship"] = 77
		b._odds_last["old_ship"] = 77
		b._odds_key = "old_ship"
		old_ledger.target = {"id": "old_ship"}
		old_ledger.hits.append({"id": "old_ship"})
		old_ledger.items.append({"t": "77%"})
		b.sfx.play("evt_torp_intercept", {"pos": Vector3.ONE})
		b.death_audio.fx = b.gfx
		b.death_audio.watch(str(b.gfx.ships.keys()[0]), Vector3.ZERO)
		_check(not b.sfx.active.is_empty(), "battle %d: a live voice before parking" % k)
		_check(CombatVfx.shield_break(b.gfx, Vector3.ZERO, Vector3.UP, b.gfx.now, 1.0, Color.WHITE),
			"battle %d: live combat card" % k)
		b.gfx.step(0.01)
		var core := DeathVfx.emit_sunward_seam_blast(b.gfx, null, Vector3.ZERO, Vector3.UP,
			b.gfx.now, "capital", 1.0, false)
		_check(is_instance_valid(core) and b.gfx.pictures().live >= 2, "battle %d: both flipbooks in use" % k)
		old_hud.show_ask({"kind": "test", "id": "old_ship"})
		old_hud.ledger.fleet_page = 2
		old_hud.ledger._pressed = {"id": "old_ship"}
		old_hud.add_log("Stale battle line", "s")
		old_hud.toast("Stale toast")
		old_hud.make_float("Stale float", Color.WHITE)
		var old_plate := preload("res://ui/battle/ship_plate.gd").new()
		old_hud.plates_root.add_child(old_plate)
		old_hud.plates["old_ship"] = old_plate
		b.gfx.dstate["pd_puff_ends"] = [Vector3.ONE]
		b.gfx.shield_poses["test_stock"] = [BoxMesh.new()]
		var pilot_stock: Array = b.gfx._pilot_stock
		var abandoned_think := ["waiting"]
		if k == 2:
			var think := func() -> void:
				abandoned_think[0] = await b._think_batch(func() -> Dictionary:
					OS.delay_msec(1000)
					return {"events": [{"t": "stale"}], "view": old_api.view()}, true)
			think.call()
			_check(b.thinking and b._think_tid >= 0, "the abandoned battle starts an enemy worker before the park")
		# leave the battle as main.gd does: park, free the battle's nodes (main does it in slices), reset
		b.park_stage()
		_check(not b.gfx.shield_poses.has(["retired", "unused contour"]), "parking drops a previous fleet's collider")
		_check(b.sfx.active.is_empty() and b.sfx.by_cue.is_empty() and b.sfx._pend.is_empty()
			and b.sfx._amb == null and b.sfx._terrain_beds.is_empty() and b.death_audio.deaths.is_empty(),
			"battle %d: no active or queued voices while parked" % k)
		for player in b.sfx.get_children():
			if player is AudioStreamPlayer or player is AudioStreamPlayer3D:
				_check(not player.playing and player.is_queued_for_deletion(), "battle %d: stopped audio player" % k)
		if k == 2:
			_check(not b.thinking and b._think_tid < 0 and b.handed_off_running(), "park hands off the running enemy worker")
		_check(not b.visible and not b.can_process(), "battle %d: the parked stage is hidden and off" % k)
		_check(not b._world_environment.is_inside_tree() and not b.cam.current, "battle %d: the parked stage gives up the sky and the camera" % k)
		# Artoo on PR 3079: the kept first-draw stager must not keep keys of objects a battle freed. Plant one freed
		# material, one freed particle node and one live shader key, as a windowed load would
		var gone_mat := StandardMaterial3D.new()
		var gone_mat_id := gone_mat.get_instance_id()
		gone_mat = null
		var gone_node := Node3D.new()
		var gone_node_id := gone_node.get_instance_id()
		gone_node.free()
		var live_sh := Shader.new()   # held by this variable through the reset
		var k_mat := "MeshInstance3D|-|m%d:34359742487" % gone_mat_id
		var k_node := "GPUParticles3D|-|%d" % gone_node_id
		var k_live := "MeshInstance3D|-|s%d:34359742487" % live_sh.get_instance_id()
		b.stage._seen[k_mat] = true
		b.stage._seen[k_node] = true
		b.stage._seen[k_live] = true
		b.stage._warmed["m%d:-:5:0:1:0:false:true" % gone_mat_id] = true
		for n in b.stage_encounter_nodes():
			if is_instance_valid(n):
				(n as Node).free()
		_check(b.reset_encounter(), "battle %d: the stage resets" % k)
		_check(old_world.get_ref() == null and (old_living == null or old_living.get_ref() == null),
			"battle %d: released the old world with its storm, gas and debris nodes" % k)
		for ref in old_views:
			_check(ref.get_ref() == null, "battle %d: released the old ship and its idle motion" % k)
		_check(b.plate_odds.is_empty() and b._odds_last.is_empty() and b._odds_key.is_empty()
			and old_ledger.target.is_empty() and old_ledger.hits.is_empty() and old_ledger.items.is_empty(),
			"battle %d: no hit odds, drawn labels or click targets" % k)
		_check(b.gfx.pictures().live == 0 and b.gfx._later.is_empty(), "battle %d: returned all cards and timers" % k)
		for card in b.gfx.get_children():
			if card.has_meta("pic_key"):
				_check(not card.visible and not card.has_meta("death_vfx_asset") and not card.has_meta("combat_vfx_asset"),
					"battle %d: parked card has no live effect" % k)
		_check(not b.stage._seen.has(k_mat) and not b.stage._seen.has(k_node) and b.stage._seen.has(k_live) and b.stage._warmed.size() == 0,
			"battle %d: the stager dropped the freed material and particle keys and kept the live shader key" % k)
		b.stage._seen.erase(k_live)
		for key in b.stage._seen.keys():
			_check(StageIn._key_alive(String(key), true), "battle %d: stager key of a freed object kept: %s" % [k, key])
		seen_after_reset.append(b.stage.seen_count())
		_check((b.gfx.ships as Dictionary).is_empty() and (b.gfx.wrecks as Array).is_empty(), "battle %d: no ship or wreck left in the effects" % k)
		for key in b.gfx._dstate_base:
			_check(b.gfx.dstate.has(key) and typeof(b.gfx.dstate[key]) == typeof(b.gfx._dstate_base[key]) \
				and (not (b.gfx.dstate[key] is Array) or (b.gfx.dstate[key] as Array).is_empty()),
				"battle %d: the effects' %s table is back as setup made it" % [k, key])
		_check((b.gfx._dstate_base as Dictionary).has("wrecks"), "the effects' setup made a wrecks table (the next break-up appends to it)")
		_check(b.gfx.get_child_count() <= fx_kids + 64, "battle %d: the effects hold only their pools, lights and stock (%d children, %d at setup)" % [k, b.gfx.get_child_count(), fx_kids])
		_check(b.world == null and (b.views as Dictionary).is_empty() and b.api == null, "battle %d: no world, ship view or rules left" % k)
		# the WorldEnvironment is out of the tree while the stage is parked
		_check(b.get_children(true).size() == kids - 1, "battle %d: only the stage's own %d children left (%d)" % [k, kids - 1, b.get_children(true).size()])
		_check(b.board.get_child_count() == 0 and b.marker_root.get_child_count() == 0, "battle %d: the board and markers are empty" % k)
		_check(b.hud == old_hud and b.hud.root == old_root and b.hud.ledger == old_ledger, "battle %d: kept HUD shell" % k)
		_check(not b.hud.visible, "battle %d: the parked HUD is hidden, so the title and map take clicks" % k)
		_check(b.hud.ask_panel == null and old_ledger.ask.is_empty() and old_ledger.fleet_page == 0 and old_ledger._pressed.is_empty(),
			"battle %d: no old fleet page, click or prompt" % k)
		_check(b.hud.log_text.get_parsed_text().is_empty() and b.hud.toast_lbl.text.is_empty() and b.hud.plates.is_empty(),
			"battle %d: no old log, toast or plate" % k)
		_check(not b.gfx.dstate.has("pd_puff_ends") and b.gfx.shield_poses.has("test_stock") and is_same(pilot_stock, b.gfx._pilot_stock),
			"battle %d: live puff state gone, fitted shield and warm cards kept" % k)
		_check(old_api != null and b.result.is_empty() and not b.ended and not b.retiring and (b.batches as Array).is_empty(), "battle %d: the script state is a fresh scene's" % k)
		_check(b.env.background_mode == env_bg and is_equal_approx(b.key_light.light_energy, key_energy), "battle %d: environment and key light as the stage made them" % k)
		await process_frame
		await process_frame
		if k == 2:
			_check(abandoned_think[0] == null, "the parked battle's enemy step cannot publish a batch into the next battle")
		_check(b.hud.floats_root.get_child_count() == 0, "battle %d: no old floating callouts" % k)
		nodes_after_reset.append(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
		b.args = _args_for(k + 1)
		b.unpark_stage()
		_check(b.visible and b.can_process() and b._world_environment.is_inside_tree() and b.cam.current, "battle %d: the stage is back for the next battle" % k)
	print("battle_stage_3055_check: nodes after each reset %s, stager keys %s" % [str(nodes_after_reset), str(seen_after_reset)])
	_check(nodes_after_reset.size() == 4, "all four battles loaded and reset")
	await _model_reuse(b)
	_model_cache_limit(b)
	_rock_buffers()
	_clean_cut_stock(b.gfx)
	_hull_cache_pruning()
	await _world_bake_vram_bounds()
	_surface_stock_pruning()
	if seen_after_reset.size() >= 3:
		_check(int(seen_after_reset[-1]) <= int(seen_after_reset[1]), "the first-draw stager's keys do not grow battle over battle (%s)" % str(seen_after_reset))
	if nodes_after_reset.size() >= 3:
		_check(int(nodes_after_reset[-1]) <= int(nodes_after_reset[1]), "the node count does not grow battle over battle (%s)" % str(nodes_after_reset))
	# Neon on pc-out-3055r1: the quit frees a parked stage; its WorldEnvironment, held out of the tree, must go with it
	b.park_stage()
	var parked_env: Node = b._world_environment
	_check(is_instance_valid(parked_env) and parked_env.get_parent() == null, "the parked stage holds its WorldEnvironment out of the tree")
	var orphans_parked := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	# Outside check on PR 3079: a parked stage freed behind the next battle (a Battle AA change drops it, sliced) must
	# leave that battle's shared state alone: its FSR 2.2 scale, its look copies and its physics space's sleep.
	var vp: Viewport = root
	var scale_mode_was := vp.scaling_3d_mode
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	SV._look_cache["probe_3055"] = null
	var space: RID = root.get_world_3d().space
	var space_was := PhysicsServer3D.space_is_active(space)
	PhysicsServer3D.space_set_active(space, false)
	b.gfx._phys_awake = false   # as a stage whose space slept before the park would hold it
	b.queue_free()
	await process_frame
	await process_frame
	_check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2, "freeing a parked stage keeps the next battle's FSR 2.2 scale")
	_check(SV._look_cache.has("probe_3055"), "freeing a parked stage keeps the next battle's look copies")
	_check(not PhysicsServer3D.space_is_active(space), "freeing a parked stage leaves the next battle's physics space asleep")
	SV._look_cache.erase("probe_3055")
	PhysicsServer3D.space_set_active(space, space_was)
	vp.scaling_3d_mode = scale_mode_was
	_check(not is_instance_valid(parked_env), "freeing a parked stage frees its WorldEnvironment (no exit leak)")
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after < orphans_parked, "no orphan left by the freed stage (%d parked, %d after)" % [orphans_parked, orphans_after])
	var tw := Time.get_ticks_msec()
	while (FX.retired_count() > 0 or SV.retired_build_count() > 0) and Time.get_ticks_msec() - tw < 20000:
		await process_frame
	_map3d_release()
	await process_frame
	StaticCaches.clear_all()
	print("battle_stage_3055_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


func _check_sway_reuse(fx) -> void:
	for ship in fx.ships.values():
		if not ship.shielded or ship._shield_tm == null:
			continue
		_check(ship.hull.tm != null, "the playable battle keeps its hull collision mesh")
		var visual: Node3D = ship.root.hull
		var part: Node3D = ship._ref_mi
		var fitted: Transform3D = visual.transform
		var frame: Transform3D = ship.cover_frame(part, part.global_transform)
		var collider: TriangleMesh = ship._shield_tm
		var count: int = fx.shield_poses.size()
		visual.transform = Transform3D(Basis.from_euler(Vector3(0.03, 0.04, -0.02)).scaled(Vector3.ONE * 1.01),
			Vector3(0.1, -0.2, 0.3)) * fitted
		var skin: ArrayMesh = ship._shield_skin(fx)
		_check(skin != null and ship._shield_tm == collider and fx.shield_poses.size() == count and fx._shield_jobs.is_empty(),
			"random idle motion neither bakes another shield nor queues work under camera_back")
		_check(ship.cover_frame(part, part.global_transform) == frame and not ship.hull_motion().is_equal_approx(Transform3D.IDENTITY),
			"the cut uses the fitted frame while the live ship still sways")
		visual.transform = fitted
		return
	_check(false, "the repeat fixture needs a real registered shield")


func _wreck_reuse() -> void:
	var board := StockBoard.new()
	root.add_child(board)
	board.stage_hulk_stock = true
	board.props = Node3D.new()
	board.add_child(board.props)
	var cam := Camera3D.new()
	board.add_child(cam)
	var old_manifest = board.A4P._man
	board.A4P._man = SV.manifest()
	var code := "stage_3055_fixture"
	var key := SV.hull_asset_key(code)
	var start := Engine.get_process_frames()
	await board.warm_wreck_hulks(cam, func() -> bool: return true)
	var first: Node3D = board._warm_hulks[code]
	var paint := (first.get_child(0) as MeshInstance3D).get_active_material(0)
	_check(Engine.get_process_frames() >= start + 2 and board._hulk_stock[key]["drawn"], "cold wreck draws both covered frames")
	first.free()
	board.reset_encounter()
	start = Engine.get_process_frames()
	await board.warm_wreck_hulks(cam, func() -> bool: return true)
	var next: Node3D = board._warm_hulks[code]
	_check(Engine.get_process_frames() == start and not next.visible and paint != null
		and (next.get_child(0) as MeshInstance3D).get_active_material(0) == paint,
		"repeat wreck_hulk_warm parks a fresh hulk with the same burnt paint without a frame fence")
	board.A4P._man = old_manifest
	board.free()


func _model_reuse(b: Node) -> void:
	var key := "stage_3055_fixture"
	var path := "user://" + key + ".scn"
	var model := Node3D.new()
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var material := StandardMaterial3D.new()
	var image := Image.create(2048, 16, false, Image.FORMAT_RGBA8)
	image.fill(Color.CORAL)
	image.generate_mipmaps()
	material.albedo_texture = ImageTexture.create_from_image(image)
	mesh.surface_set_material(0, material)
	part.mesh = mesh
	model.add_child(part)
	part.owner = model
	var packed := PackedScene.new()
	var packed_ok := packed.pack(model) == OK
	model.free()
	if not packed_ok or ResourceSaver.save(packed, path) != OK:
		_check(false, "could not save the test ship's imported scene fixture")
		return
	var ships: Dictionary = SV.manifest().get_or_add("ships", {})
	ships[key] = {"res": path, "src": "fixture"}
	await _wreck_reuse()
	b._ls = {"frames": 0, "worst_stretch": 0}
	_check(await b._load_title_kit(path, b._build_gen), "a private title scene finishes preparing")
	var title_model: Node = b._preload[path].instantiate()
	var title_mat := (title_model.get_child(0) as MeshInstance3D).get_active_material(0) as BaseMaterial3D
	_check(title_mat.albedo_texture.get_width() == 1024 and title_mat.albedo_texture.get_height() == 8
		and title_mat.albedo_texture.get_image().get_data() == image.get_data().slice(image.get_mipmap_offset(1)),
		"the private title map keeps the exact lower mip chain")
	var retired := weakref(title_mat.albedo_texture)
	title_mat = null
	title_model.free()
	b._drop_preload()
	await process_frame
	_check(retired.get_ref() == null, "title textures leave with the showcase before the next fleet loads")
	await _title_hull_lifetime(path)
	var unit := {"id": "old", "code": key, "fac": "sunward", "cls": "Frigate", "facing": 0}
	b._preload[path] = ResourceLoader.load(path)
	var paint: Dictionary = b._stage_model_paint(path)
	var first := SV.new()
	first.stage_paint = paint
	first.setup(unit, Vector3.ZERO)
	var old_mesh: MeshInstance3D = first.meshes[0]
	var old_paint := old_mesh.get_active_material(0)
	var old_geometry := old_mesh.mesh
	_check(old_geometry.surface_get_material(0).albedo_texture.get_width() == 2048, "the battle still loads its full map")
	var old_id := old_mesh.get_instance_id()
	old_mesh.set_surface_override_material(0, StandardMaterial3D.new())   # live damage replaces a node binding
	first.free()
	await process_frame
	unit["id"] = "new"
	b._preload_hulls({"units": [unit]})
	_check(b._preload.get(path) == paint["source"], "repeat preload holds the same imported scene")
	var next := SV.new()
	next.stage_paint = b._stage_model_paint(path)
	next.setup(unit, Vector3.ONE)
	var new_mesh: MeshInstance3D = next.meshes[0]
	_check(old_paint != null and new_mesh.get_active_material(0) == old_paint and new_mesh.mesh == old_geometry,
		"a repeat uses the same clean paint and imported geometry")
	_check(new_mesh.get_instance_id() != old_id and next.position == Vector3.ONE, "a repeat builds fresh ship nodes and pose")
	next.free()
	b._drop_preload()
	ships.erase(key)


# Issue 3722: inspect the live title, before freeing it could hide retained collision data.
# Use a real imported mesh path even on CI, where the installed fleet is absent.
func _title_hull_lifetime(path: String) -> void:
	var manifest := SV.manifest()
	var original: Dictionary = manifest["ships"]
	manifest["ships"] = original.duplicate()
	for code in ["V16_37", "V15_37", "V14_23", "I14_23", "I11_37", "I15_11", "I16_11"]:
		manifest["ships"][code] = {"res": path, "src": "fixture"}
	var before := Hull.kept_hull_counts()
	var seen := {}
	for visit in [[1, "planet"], [6, "open"], [6, "planet"]]:   # seed 1 brings a carrier and its bombers, seed 6 a cruiser
		var sc = preload("res://scenes/battle/battle.tscn").instantiate()
		sc.showcase = true
		sc.title_backdrop = true
		sc.args = {"sliced-load": true, "quality": "high", "fac": "glasswrights", "seed": visit[0], "map": visit[1]}
		root.add_child(sc)
		var deadline := Time.get_ticks_msec() + 30000
		while not sc.showcase_ready and Time.get_ticks_msec() < deadline:
			await process_frame
		_check(sc.showcase_ready and sc.views.size() >= 5, "Glasswrights title loaded %s" % str(visit))
		for sv in sc.views.values():
			seen[sv.code] = true
			var h = sv.attach
			_check(h != null and h.tri_count > 0 and not h.nozzles.is_empty() and sv.fx_engines,
				"title keeps fitted engines on %s" % sv.code)
			_check(h != null and h.tm == null and h.bvh_ranges.is_empty(),
				"title released the collision mesh for %s" % sv.code)
		_check(Hull.kept_hull_counts().hull_geometry == before.hull_geometry,
			"the live title added no cached faces or collision meshes")
		sc.stop_build()
		sc.queue_free()
		await process_frame
	manifest["ships"] = original
	_check(seen.has("ithar|bomber") and seen.has("I15_11"), "covered bomber wings and cruisers")


func _model_cache_limit(b: Node) -> void:
	var source := PackedScene.new()
	for i in range(b.STAGE_MODEL_LIMIT + 1):
		var key := "test_model_%d" % i
		b._preload[key] = source
		var paint: Dictionary = b._stage_model_paint(key)
		paint["base"]["sample"] = StandardMaterial3D.new()
		_check(is_same(b._stage_model_paint(key), paint), "a repeat takes the same model paint cache")
	_check(b.stage_model_count() == b.STAGE_MODEL_LIMIT and not b._stage_models.has("test_model_0"),
		"the stage keeps at most its model limit and drops the oldest model")
	b._drop_preload()


func _rock_buffers() -> void:
	var stock := {}
	var mesh := BoxMesh.new()
	var group := {"xf": [Transform3D.IDENTITY], "cd": [Color.WHITE], "scorch": false}
	var before := Rocks.Batch._instances(group, mesh, stock)
	_check(Rocks.Batch._instances(group, mesh, stock) == before, "an exact layout reuses the immutable rock buffer")
	group["xf"] = [Transform3D(Basis.IDENTITY, Vector3.ONE)]
	_check(Rocks.Batch._instances(group, mesh, stock) != before, "a different layout gets a different rock buffer")
	group["xf"] = [Transform3D.IDENTITY]
	group["scorch"] = true
	var scorched := Rocks.Batch._instances(group, mesh, stock)
	_check(scorched != before and Rocks.Batch._instances(group, mesh, stock) != scorched,
		"the animated, scorched rock buffers stay private")


func _clean_cut_stock(fx) -> void:
	var ship := FxShip.new()
	var key := ["asset", "ship", "sunward"]
	var job := {"built": true, "stage_stock_key": key, "meshes": [ArrayMesh.new()]}
	ship.set_meta("cut_job", job)
	ship.damage_revision = 1
	Death.park_clean_cut(fx, ship)
	_check(not fx.stage_cut_stock.has(key), "damage invalidates an otherwise reusable finished cut")
	ship.damage_revision = 0
	ship.dead = true
	Death.park_clean_cut(fx, ship)
	_check(not fx.stage_cut_stock.has(key), "a death never returns a cut to stock")
	ship.dead = false
	Death.park_clean_cut(fx, ship)
	_check(fx.stage_cut_stock.has(key) and not ship.has_meta("cut_job"),
		"only clean cuts park, and the old ship no longer holds the cut")
	fx.stage_cut_stock.erase(key)


func _hull_cache_pruning() -> void:
	Hull.clear_static()
	var live_src := ArrayMesh.new()
	var live_skin := ArrayMesh.new()
	var live_rooms := ArrayMesh.new()
	Hull._store_room_partition(live_src, live_skin, live_rooms)
	var live_id := live_src.get_instance_id()
	var dead_id := 0
	if true:
		var dead_src := ArrayMesh.new()
		dead_id = dead_src.get_instance_id()
		Hull._store_room_partition(dead_src, ArrayMesh.new(), ArrayMesh.new())
		Hull._hull_geometry[["dead_geo"]] = {"resources": [weakref(dead_src)], "turrets": [], "faces": PackedVector3Array(), "sample_sets": {}}
		dead_src = null
	Hull._hull_geometry[["live_geo"]] = {"resources": [weakref(live_src)], "turrets": [], "faces": PackedVector3Array(), "sample_sets": {}}
	Hull._render_partitions[-1] = [null, live_skin, live_rooms]
	Hull._render_partitions[-2] = ["not_a_ref", live_skin, live_rooms]
	Hull._render_partitions[-3] = []
	var dropped := Hull.prune_dead()
	_check(dropped >= 5 and not Hull._render_partitions.has(dead_id)
		and not Hull._render_partitions.has(-1) and not Hull._render_partitions.has(-2)
		and not Hull._render_partitions.has(-3) and Hull._render_partitions.has(live_id),
		"prune_dead drops retired and malformed room partitions and keeps live stage meshes")
	_check(not Hull._hull_geometry.has(["dead_geo"]) and Hull._hull_geometry.has(["live_geo"]),
		"prune_dead drops retired hull geometry and keeps live stage geometry")
	Hull.clear_static()


func _shared_board_maps(svc, image: Image) -> void:
	const Planet := preload("res://world/world_planet.gd")
	var board := preload("res://render/board.gd").new()
	board.planet_node = MeshInstance3D.new()
	board.add_child(board.planet_node)
	root.add_child(board)
	# Stand in for the worker only. Both requests, result collection and title cleanup are real.
	var job := Planet.board_job(3, 3055)
	var key := WorldBake.board_key(job.key, job.code, job.params, job.size, svc._use_bc7(true, job.size))
	svc._jobs[key] = {"done": false, "maps": null}
	Planet.install_board(board.planet_node, null, 3, 3055, Vector3.UP, true)
	var shared: String = svc.request_board_maps(job.key, job.code, job.params, job.size, true)
	_check(shared == key and board.planet_node.get_meta("ephemeral_bake_key", "") == key, "title and battle share board maps")
	svc._mutex.lock()
	svc._finished.append({"work": {"key": key, "size": job.size, "started": 0, "worker_from": 0},
		"value": {"maps": [image, image, image], "source": "baked"}})
	svc._mutex.unlock()
	svc._process(0.0)
	var maps: Array = await svc.board_result(shared)
	await process_frame
	_check(maps.size() == 3 and not WorldBake._pins.has(key) and WorldBake.has_cached(key),
		"installing the title planet preserves the battle's completed maps")
	board.reset_encounter()
	_check(WorldBake.has_cached(key) and WorldBake._keep_after_bake.has(key), "board reset respects persistent ownership")
	board.free()
	WorldBake.evict_memory(key)


func _world_bake_vram_bounds() -> void:
	if not OS.has_environment("VS_WORLD_PREVIEW"):
		var world := preload("res://world/world.gd").new()
		_check(world._planet_size() == WorldBake.PLANET_SIZE and world._planet_size(true) == WorldBake.MOON_SIZE,
			"combat keeps full planet and moon bakes")
		world.title_backdrop = true
		_check(world._planet_size() * 2 == WorldBake.PLANET_SIZE and world._planet_size(true) * 2 == WorldBake.MOON_SIZE,
			"the title allocates a quarter of the surface pixels per distant body")
		world.free()
	WorldBake._textures.clear()
	WorldBake._cache.clear()
	var eph := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	var eph_tex := WorldBake.texture(eph, false)
	_check(eph_tex != null and WorldBake.cached_texture_count() == 0,
		"ephemeral title backdrop textures are not retained in world_bake._textures")
	# Issue 3055 run 5: ephemeral title backdrop bakes never queue deferred disk saves, and evict_memory drops
	# any pending unsaved entry so evicted 4K images do not pile up in CPU RAM.
	var no_save: Dictionary = WorldBake._mip_result(Image.create(4, 4, false, Image.FORMAT_RGBA8), "baked", {}, false, false, false)
	_check(not no_save.has("save"), "persist=false bakes do not queue a deferred disk save")
	var with_save: Dictionary = WorldBake._mip_result(Image.create(4, 4, false, Image.FORMAT_RGBA8), "baked", {}, false, false, true)
	_check(with_save.has("save"), "persist=true bakes still queue a deferred disk save")
	var svc := WorldBake.service(self)
	await _shared_board_maps(svc, eph)
	WorldBake.remember("eph_key_3055", eph)
	svc._mutex.lock()
	svc._unsaved.append({"key": "eph_key_3055", "maps": eph, "folder": ""})
	svc._mutex.unlock()
	_check(WorldBake.cached_image_count() >= 1 and WorldBake.unsaved_count(self) >= 1,
		"world_bake counters report cached and unsaved images")
	WorldBake.evict_memory("eph_key_3055")
	_check(not WorldBake.has_cached("eph_key_3055") and WorldBake.unsaved_count(self) == 0,
		"evict_memory drops both cached images and pending unsaved entries")
	# Codex catch: closing the title while an ephemeral bake is still pinned/in-flight must not leave
	# the completed image in _cache on hand-back or last unpin.
	var abort_key := "eph_inflight_abort_3055"
	WorldBake._pin(abort_key)
	svc._jobs[abort_key] = {"done": false, "maps": null}
	WorldBake.evict_memory(abort_key)
	svc._mutex.lock()
	svc._finished.append({"work": {"key": abort_key, "size": Vector2i(4, 4), "started": 0, "worker_from": 0}, "value": {"maps": eph, "source": "baked"}})
	svc._mutex.unlock()
	svc._process(0.0)
	WorldBake._unpin(abort_key)
	_check(not WorldBake.has_cached(abort_key) and not WorldBake._pins.has(abort_key) and not WorldBake._evict_on_unpin.has(abort_key),
		"closing title mid-bake does not retain ephemeral image in RAM after hand-back and unpin")
	# Conversely, if a persistent caller claims the same key before hand-back (or before title exit),
	# the completed image must stay cached.
	var claimed_key := "eph_then_persist_3055"
	WorldBake._pin(claimed_key)
	svc._jobs[claimed_key] = {"done": false, "maps": null}
	WorldBake.evict_memory(claimed_key)
	WorldBake._pin(claimed_key)
	WorldBake._keep_after_bake[claimed_key] = true
	WorldBake._evict_on_unpin.erase(claimed_key)
	svc._mutex.lock()
	svc._finished.append({"work": {"key": claimed_key, "size": Vector2i(4, 4), "started": 0, "worker_from": 0}, "value": {"maps": eph, "source": "baked"}})
	svc._mutex.unlock()
	svc._process(0.0)
	WorldBake._unpin(claimed_key)
	WorldBake._unpin(claimed_key)
	_check(WorldBake.has_cached(claimed_key) and not WorldBake._pins.has(claimed_key),
		"persistent caller claiming an ephemeral in-flight key retains the completed bake in cache")
	WorldBake.evict_ephemeral(claimed_key)
	_check(WorldBake.has_cached(claimed_key),
		"ephemeral title cleanup after unpin never evicts a bake claimed by a persistent caller")
	WorldBake.evict_memory(claimed_key)
	var persist_first_key := "persist_then_eph_3055"
	WorldBake._pin(persist_first_key)
	WorldBake._keep_after_bake[persist_first_key] = true
	WorldBake._pin(persist_first_key)
	svc._jobs[persist_first_key] = {"done": false, "maps": null}
	WorldBake.evict_ephemeral(persist_first_key)
	svc._mutex.lock()
	svc._finished.append({"work": {"key": persist_first_key, "size": Vector2i(4, 4), "started": 0, "worker_from": 0}, "value": {"maps": eph, "source": "baked"}})
	svc._mutex.unlock()
	svc._process(0.0)
	WorldBake._unpin(persist_first_key)
	WorldBake._unpin(persist_first_key)
	_check(WorldBake.has_cached(persist_first_key) and not WorldBake._pins.has(persist_first_key),
		"ephemeral title exit never evicts an in-flight bake already claimed by a persistent caller")
	WorldBake.evict_ephemeral(persist_first_key)
	_check(WorldBake.has_cached(persist_first_key),
		"later ephemeral cleanup after unpin still leaves a persistent bake cached")
	WorldBake.evict_memory(persist_first_key)
	# Codex r2 regression 1: real request_bake + result + late ephemeral evict_ephemeral flow (map A collected
	# by both title and a persistent caller before title cleanup runs).
	var cache_dir := ProjectSettings.globalize_path(WorldBake._folder())
	DirAccess.make_dir_recursive_absolute(cache_dir)
	var raw_a := "planet|title_shared_3055|a"
	var expected_a := WorldBake.cache_key(raw_a, "shader_3055_a", {}, Vector2i(4, 4))
	var png_a := cache_dir.path_join(expected_a + ".png")
	var png_buf := eph.save_png_to_buffer()
	var png_file := FileAccess.open(png_a, FileAccess.WRITE)
	if png_file != null:
		png_file.store_buffer(png_buf)
		png_file.close()
	_check(png_file != null and FileAccess.file_exists(png_a), "wrote temporary 4x4 fixture PNG for request_bake regression")
	var req_title: String = svc.request_bake(raw_a, "shader_3055_a", {}, Vector2i(4, 4), 1, false, false, false, false)
	var req_persist: String = svc.request_bake(raw_a, "shader_3055_a", {}, Vector2i(4, 4), 1, false, false, false, true)
	_check(req_title == req_persist, "title and persistent callers share the same bake key")
	var got_title: Image = await svc.result(req_title)
	var got_persist: Image = await svc.result(req_persist)
	_check(got_title != null and got_persist != null and not WorldBake._pins.has(req_title),
		"both title and persistent callers collected the baked map and released pins")
	WorldBake.evict_ephemeral(req_title)
	_check(WorldBake.has_cached(req_title),
		"title cleanup calling evict_ephemeral(map A) after unpin must not evict persistent map A")
	WorldBake.evict_memory(req_title)
	_check(not WorldBake.has_cached(req_title) and not WorldBake._keep_after_bake.has(req_title),
		"explicit evict_memory cleans up persistent regression key")
	DirAccess.remove_absolute(png_a)
	# Codex r2 regression 2: two ephemeral callers pin the same key; one aborts via evict_ephemeral() mid-bake;
	# hand-back erases _jobs[key], yet the second pinned caller calling result() AFTER hand-back still gets
	# a valid Image, and the map is evicted immediately once the last pin is released.
	var two_key := "eph_two_readers_after_handback_3055"
	svc._jobs[two_key] = {"done": false, "maps": null}
	svc._request(two_key, {"persist": false, "size": Vector2i(4, 4)}, false)
	svc._request(two_key, {"persist": false, "size": Vector2i(4, 4)}, false)
	var first_reader := [null]
	var await_first := func() -> void:
		first_reader[0] = await svc.result(two_key)
	await_first.call()
	WorldBake.evict_ephemeral(two_key)
	svc._mutex.lock()
	svc._finished.append({"work": {"key": two_key, "size": Vector2i(4, 4), "started": 0, "worker_from": 0}, "value": {"maps": eph, "source": "baked"}})
	svc._mutex.unlock()
	await process_frame
	await process_frame
	_check(first_reader[0] is Image and not svc._jobs.has(two_key) and WorldBake._pins.get(two_key, 0) == 1,
		"first pinned caller received image while second caller still holds pin after hand-back")
	var second_reader: Image = await svc.result(two_key)
	_check(second_reader != null and not WorldBake.has_cached(two_key)
		and not WorldBake._pins.has(two_key) and not WorldBake._evict_on_unpin.has(two_key),
		"second pinned caller calling result() after hand-back gets valid image and last unpin evicts it")
	var imgs: Array[Image] = []
	for i in WorldBake.TEXTURE_CACHE_MAX + 4:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		imgs.append(img)
		WorldBake.texture(img, true)
	_check(WorldBake.cached_texture_count() == WorldBake.TEXTURE_CACHE_MAX,
		"world_bake._textures stays bounded at TEXTURE_CACHE_MAX (%d)" % WorldBake.cached_texture_count())
	WorldBake._textures.clear()
	WorldBake._cache.clear()


func _surface_stock_pruning() -> void:
	var stock := {}
	var live := ArrayMesh.new()
	var dead_key: Array = []
	if true:
		var dead := ArrayMesh.new()
		dead_key = ["asset", dead.get_instance_id(), 0]
		stock[dead_key] = [weakref(dead), []]
		dead = null
	var live_key := ["asset", live.get_instance_id(), 0]
	stock[live_key] = [weakref(live), []]
	stock[["bad_null"]] = [null, []]
	stock[["bad_type"]] = ["not_a_ref", []]
	stock[["bad_short"]] = []
	var dropped := FxShip.prune_surface_stock(stock)
	_check(dropped == 4 and not stock.has(dead_key)
		and not stock.has(["bad_null"]) and not stock.has(["bad_type"]) and not stock.has(["bad_short"])
		and stock.has(live_key),
		"prune_surface_stock drops dead and malformed ArrayMesh entries and keeps live ones")


func _map3d_release() -> void:
	var m = MAP3D.new()
	root.add_child(m)
	m.quality = "high"
	m._apply_quality()
	m.release_for_battle()
	_check(m.vp.size == Vector2i(2, 2) and m.vp.msaa_3d == Viewport.MSAA_DISABLED and m.vp.positional_shadow_atlas_size == 0
		and m.vp.render_target_update_mode == SubViewport.UPDATE_DISABLED, "Map3D drops its full-screen target for a battle")
	m.restore_after_battle()
	_check(m.vpc.stretch and m.vp.msaa_3d == Viewport.MSAA_4X and m.vp.positional_shadow_atlas_size == 4096
		and not m.released_for_battle(), "Map3D's target comes back as it was")
	m.free()
	var host := StageHost.new()
	root.add_child(host)
	host._ahead_kept = {"res://a": Curve.new(), "res://b": Curve.new(), "res://c": Curve.new()}
	host._ahead_todo.assign(["res://d"])
	host._ahead_wanted = {"res://a": true}
	host._ahead_factions = ["sunward"]
	host._trim_ahead_for_battle(["res://b"])
	_check(host._ahead_kept.keys() == ["res://b"] and host._ahead_todo.is_empty()
		and host._ahead_wanted.is_empty() and host._ahead_factions.is_empty(),
		"_trim_ahead_for_battle keeps only requested paths and clears pending ahead queue")
	host._trim_ahead_for_battle()
	_check(host._ahead_kept.is_empty(), "_trim_ahead_for_battle with no keep list clears _ahead_kept")
	host.free()
