extends SceneTree
# Issue 3055 (Neon's moonshot Bet B): one battle stage kept for the session. Plays the same quick battle (seed 1001) on
# one battle node four times, parking it, freeing its battle's nodes and resetting it in between as main.gd does, and
# checks that nothing of one battle reaches the next: no ship, world, view, wreck or HUD of the last battle, the effects
# keep their pools but no ship or job, the environment and lights back as the stage made them, the script state back to
# a fresh scene's, and the process's node count flat from the second reset on (no node grows battle over battle). Also
# Map3D's battle release (item 2): its hidden full-screen target drops to 2 x 2 with no MSAA and comes back as it was.
# Headless: no pipelines or warm-up; the PC load clock (OPUS3010_LOAD_CLOCK.bat) times the real thing.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const MAP3D := preload("res://ui/campaign/map3d.gd")
const StageIn := preload("res://render/stage_in.gd")
const LoadClock := preload("res://main/load_clock.gd")
const ClockDrive := preload("res://main/load_clock_drive.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const WORLD := preload("res://world/world.gd")
const LIV := preload("res://world/world_living.gd")
const SCORCH := preload("res://fx/terrain_scorch.gd")
const DEATH := preload("res://fx/fx_death.gd")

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
	return {"seed": "1001", "no-tips": true, "sliced-load": true, "quality": "high", "nebula_wake": "true", "taa": false}


func _run() -> void:
	if OS.get_name() == "Windows":
		var mem := ClockDrive.process_ram_sample()
		_check(mem["ram_source"] == "windows_working_set" and float(mem.get("ram_mb", 0)) > 0,
			"the packaged soak's Windows working set reader returns a positive sample (%s)" % str(mem))
	var b = BATTLE.instantiate()
	b.stage_mode = true
	b.external = true
	b.args.merge(_args_for(1), true)
	root.add_child(b)
	b.softlock_s = 1.0e9
	var kids: int = (b._stage_kids as Dictionary).size()
	var env_bg: int = b.env.background_mode
	var key_energy: float = b.key_light.light_energy
	var nodes_after_reset: Array = []
	var seen_after_reset: Array = []
	var shield_poses_after: Array = []
	var mask_cache_after: Array = []
	var fx_kids: int = b.gfx.get_child_count()
	var old_root = b.hud.root
	var old_ledger = b.hud.ledger
	for mark_name in ["opening_runner", "opening_batch", "opening_banner", "opening_banner_done",
			"opening_phase", "opening_sync", "opening_handoff", "opening_ready_wait",
			"opening_threat", "opening_threat_done"]:
		_check(LoadClock.GROUPS.get(mark_name, "") == "opening", "LoadClock groups %s under opening" % mark_name)
	_check(LoadClock.GROUPS.get("cut_finish", "") == "effects", "LoadClock groups cut_finish under effects")
	var threat_checked := false
	for k in range(1, 5):
		b.start_default()
		if not await _load_to_cover(b, k):
			break
		_check(int(b.stage_battles) == k, "battle %d is battle %d on the stage" % [k, int(b.stage_battles)])
		var ships: int = (b.gfx.ships as Dictionary).size()
		_check(ships >= 6, "battle %d has its ships in the effects (%d)" % [k, ships])
		_check(b.world != null and (b.views as Dictionary).size() == ships, "battle %d has its world and ship views" % k)
		if not threat_checked:
			threat_checked = true
			_check_threat_parity(b.api)
		for ship in (b.gfx.ships as Dictionary).values():
			_check(int(ship.damage_revision) == 0 and ship.stage == [0, 0, 0] and not ship.dead,
				"battle %d: ship %s starts with fresh undamaged state" % [k, str(ship.id)])
		if k == 1:
			# Mutate a ship's damage state in battle 1; battle 2 must start clean despite per-hull caches.
			var first_ship = (b.gfx.ships as Dictionary).values()[0]
			first_ship.stage = [2, 1, 0]
			first_ship.damage_revision = 3
		shield_poses_after.append((b.gfx.shield_poses as Dictionary).size())
		mask_cache_after.append(LIV._mask_cache.size())
		var old_hud = b.hud
		var old_api = b.api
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
	if seen_after_reset.size() >= 3:
		_check(int(seen_after_reset[-1]) <= int(seen_after_reset[1]), "the first-draw stager's keys do not grow battle over battle (%s)" % str(seen_after_reset))
	if nodes_after_reset.size() >= 3:
		_check(int(nodes_after_reset[-1]) <= int(nodes_after_reset[1]), "the node count does not grow battle over battle (%s)" % str(nodes_after_reset))
	if shield_poses_after.size() >= 3:
		_check(int(shield_poses_after[-1]) <= int(shield_poses_after[1]), "shield_poses stay flat on repeat battles (%s)" % str(shield_poses_after))
	if mask_cache_after.size() >= 3:
		_check(int(mask_cache_after[0]) > 0 and int(mask_cache_after[-1]) <= int(mask_cache_after[1]),
			"world_living mask cache reuses entries across repeat battles (%s)" % str(mask_cache_after))
	_check(not WORLD._dust_cache.is_empty() and not WORLD._backdrop_radii.is_empty(),
		"world static caches populated for dust and backdrop rock radii")
	_check(DEATH.session_cut_hits > 0, "repeat battles reuse session death cuts (%d hits)" % DEATH.session_cut_hits)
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
	_check(LIV._mask_cache.is_empty() and LIV._shared_gas_lattice == null and LIV._shared_fog_noise == null and LIV._shared_bolt_mats.is_empty(),
		"StaticCaches.clear_all clears world_living static caches")
	_check(WORLD._dust_cache.is_empty() and WORLD._annulus_cache.is_empty() and WORLD._backdrop_radii.is_empty(),
		"StaticCaches.clear_all clears world static caches")
	_check(SCORCH._tri_cache.is_empty(), "StaticCaches.clear_all clears terrain_scorch triangle mesh cache")
	print("battle_stage_3055_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


func _check_threat_parity(api) -> void:
	var got: Dictionary = api.threat_both()
	var R = api.R
	var ref_dmg := {}
	var ref_n := {}
	var ref_att := {}
	var losC := {}
	var hexes: Array = R.boardHexes()
	R.eval_begin()
	for e in R.alive("enemy"):
		var ws: Array = []
		for w in e["weapons"]:
			if R.le(w.get("off"), 1) and R.le(w.get("cdLeft"), 1):
				ws.append(w)
		if ws.is_empty():
			continue
		var seen := {}
		var states: Array = []
		var all: Array = [{"q": e["q"], "r": e["r"], "f": e["facing"], "cost": 0, "path": []}]
		if not R.jt(e.get("isSq")):
			all += R.computeReach(e, true).states
		for st in all:
			var k := str(int(st.q)) + "," + str(int(st.r)) + "," + str(int(st.f))
			if seen.has(k):
				continue
			seen[k] = true
			states.append(st)
		var per := {}
		var maxR := 0.0
		var mul := float(e["dmg"]) if R.jt(e.get("dmg")) else 1.0
		for w in ws:
			maxR = maxf(maxR, float(w["r"]))
		for st in states:
			var v = R.stateView(e, st)
			var fk := str(int(st.q)) + "," + str(int(st.r)) + "|" + str(maxR) + ("|" + str(int(st.f)) if R.hx2(e) else "")
			var lc = losC.get(fk)
			if lc == null:
				lc = {"near": [], "los": {}}
				for h in hexes:
					var d: float = R.hdist(v, h)
					if d <= maxR:
						lc["near"].append({"h": h, "d": d, "k": R.hkey(h.q, h.r)})
				losC[fk] = lc
			for n in lc["near"]:
				var val := 0.0
				for w in ws:
					if float(n.d) > float(w["r"]) or not R.inArc(v, n.h, w["arc"]):
						continue
					val += float(w["shots"]) * float(w["dmg"]) * mul
				if val == 0.0:
					continue
				var l = lc["los"].get(n.k)
				if l == null:
					l = R.los(v, n.h)
					lc["los"][n.k] = l
				if l and val > float(per.get(n.k, 0.0)):
					per[n.k] = val
		for k in per.keys():
			ref_dmg[k] = float(ref_dmg.get(k, 0.0)) + float(per[k])
			ref_n[k] = int(ref_n.get(k, 0)) + 1
			var list: Array = ref_att.get(k, [])
			list.append(str(e["id"]))
			ref_att[k] = list
	R.eval_end()
	_check(got["dmg"].size() == ref_dmg.size() and got["n"].size() == ref_n.size(),
		"threat_both size matches reference (%d vs %d)" % [got["dmg"].size(), ref_dmg.size()])
	var diffs := 0
	for k in ref_dmg.keys():
		if not got["dmg"].has(k) or not is_equal_approx(float(got["dmg"][k]), float(ref_dmg[k])) \
				or int(got["n"].get(k, -1)) != int(ref_n[k]) \
				or got["attackers"].get(k, []) != ref_att[k]:
			diffs += 1
	_check(diffs == 0, "threat_both values match reference exactly (%d diffs)" % diffs)


func _model_reuse(b: Node) -> void:
	var key := "stage_3055_fixture"
	var path := "user://" + key + ".tscn"
	var model := Node3D.new()
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.material = StandardMaterial3D.new()
	part.mesh = box
	model.add_child(part)
	part.owner = model
	var packed := PackedScene.new()
	var packed_ok := packed.pack(model) == OK
	model.free()
	if not packed_ok or ResourceSaver.save(packed, path) != OK:
		_check(false, "could not save the test ship's imported scene fixture")
		return
	var ships: Dictionary = SV.manifest().get_or_add("ships", {})
	ships[key] = {"res": path}
	var unit := {"id": "old", "code": key, "fac": "voidsworn", "cls": "Frigate", "facing": 0}
	b._preload[path] = ResourceLoader.load(path)
	var paint: Dictionary = b._stage_model_paint(path)
	var first := SV.new()
	first.stage_paint = paint
	first.setup(unit, Vector3.ZERO)
	var old_mesh: MeshInstance3D = first.meshes[0]
	var old_paint := old_mesh.get_active_material(0)
	var old_geometry := old_mesh.mesh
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
