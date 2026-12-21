extends SceneTree
# Issue 4217 (Order 39 Gate Fixes, Refs #3978):
#   1. Capital death-split fallbacks:
#      - uploading_at_cap / paint_expired never discards a finished cut to split_route = "none";
#      - breached capitals keep a built prior cut (cut_stale_fallback) as last-resort fallback if a
#        fresh post-damage recut hits the wall timeout, while ships with no prior cut still time out cleanly;
#      - dying ships hold living ships' speculative cuts so capitals are not starved.
#   2. Mid-combat Vulkan pipeline warmup:
#      - LOOK.warm_ssil_begin / warm_ssil_end warm SSIL ON under Max load cover and restore cleanly;
#      - _warm_piece_surface warms transparent dissolve and depth-prime proxies with 0 new shaders
#        (exact 202 shader bank manifest parity).
#   3. Main-thread CPU hotspots:
#      - free_picture coalesces _prune_attached_pics() inside _run_later() while direct calls still prune;
#      - Pictures self-reset covers impact| and split_gas;
#      - _pick_combat_lights upper-bound early-out matches brute-force Godot omni falloff exactly;
#      - _picture_stock scales to 32 for 24-ship fleets and _prewarm_picture_pools prewarms impact| and
#        split_gas without moving fx.rng;
#      - fx_ship sync_ship assigns wear and emitters cleanly without duplicate passes.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "order39_gate_fixes_check", 60)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("ok: " if ok else "FAIL: ") + msg)
	if not ok:
		failures += 1


func _make_ship(world: Node3D, fx: FX, id: String, faction: String, cls := "Dreadnought") -> void:
	var holder := Node3D.new()
	holder.name = "ship_" + id
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(14.0, 3.2, 4.4)
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	bm.size = Vector3(10.0, 2.2, 3.2)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	holder.add_child(mi)
	var core := Marker3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	fx.add_ship(id, holder, {
		"faction": faction,
		"cls": cls,
		"size": 1.22,
		"meshes": [mi],
		"shielded": false,
		"cut_on_arrival": false,
	})


func _test_uploading_at_cap_and_paint_expired(world: Node3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	_make_ship(world, fx, "sun_cap", "sunward", "Dreadnought")
	var s = fx.ship("sun_cap")
	DEATH.precompute(fx, s, "blast", true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	# Upload only one surface so the cut is finished on the worker (out is Array) but built == false.
	fx._build_death_pieces(0)
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(not bool(job.get("built", false)) and job.get("out") is Array and not (job.get("out") as Array).is_empty(),
		"Sunward capital has finished cut geometry with partial upload before death")
	fx.death("sun_cap", "blast")
	# Simulate the exact Order 39 x012 failure: paint_cap expired while meshes were still uploading,
	# and cut_ready_at <= paint_cap (which previously tripped uploading_at_cap -> split_route = "none").
	var paint_cap: float = DEATH._wreck_paint_deadline(s)
	job["cut_ready_at"] = paint_cap - 0.1
	fx.now = paint_cap + 0.05
	fx.pace = 1
	DEATH._break_up_when_ready(fx, s, "blast", Color.WHITE, fx.now - 0.01)
	var guard := 0
	while not s.has_meta("death_hidden") and guard < 120:
		fx.step(1.0 / 60.0)
		await process_frame
		guard += 1
	var route := str(s.get_meta("death_split_route", "")) if s.has_meta("death_split_route") else ""
	_check(s.has_meta("death_hidden") and route != "none" and fx.wreck_pieces("sun_cap") > 0,
		"Sunward capital finishes partial upload past paint_cap instead of falling back to none (route=%s, pieces=%d)" % [
			route, fx.wreck_pieces("sun_cap")])
	fx.release()
	fx.queue_free()


func _test_breached_stale_cut_fallback_and_hold(world: Node3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	_make_ship(world, fx, "barge", "hullbreakers", "Battle-barge")
	var s = fx.ship("barge")
	# Build a complete pristine cut at damage_revision = 0.
	DEATH.precompute(fx, s, "blast", true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var pristine: Dictionary = s.get_meta("cut_job", {})
	fx.finish_death_pieces_now(s, pristine)
	_check(bool(pristine.get("built", false)) and (pristine.get("meshes", []) as Array).size() > 0,
		"breached capital starts with a built pristine cut at damage_revision 0")
	# Simulate a live breach advancing damage_revision without yet refreshing the cut.
	s.damage_revision += 1
	# Start death: _prepare_death_cut must preserve the built pristine cut as cut_stale_fallback.
	var prev_wall: float = DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 0.15
	fx.death("barge", "blast")
	_check(s.has_meta("cut_stale_fallback") and is_same(s.get_meta("cut_stale_fallback"), pristine),
		"_prepare_death_cut preserves built prior cut as cut_stale_fallback when damage_revision advances")
	# Replace the fresh recut worker with a genuinely stuck worker so the fresh recut hits the wall cap.
	var old_tid: int = int(s.get_meta("cut_task")) if s.has_meta("cut_task") else -1
	if old_tid >= 0:
		fx.collect_death_cut(old_tid)
	var gate := Semaphore.new()
	var stuck_tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	s.set_meta("cut_task", stuck_tid)
	s.remove_meta("cut_work")
	# While a dying ship has a pending cut task, paced speculative cuts must hold.
	fx.pace = 1
	_check(fx.hold_speculative_cut(), "hold_speculative_cut blocks living speculative cuts while a dying ship cuts")
	fx.pace = 0
	# Advance past the split deadline and cold_cut_wall + PUBLICATION_GRACE.
	var dl: float = float(s.get_meta("death_start", 0.0)) + float(s.get_meta("death_timeline").end)
	fx.now = dl + 0.05
	s.set_meta("death_wall_usec", Time.get_ticks_usec() - int((DEATH.cold_cut_wall + DEATH.PUBLICATION_GRACE + 0.5) * 1e6))
	fx.step(1.0 / 60.0)
	await process_frame
	gate.post()
	DEATH.cold_cut_wall = prev_wall
	var route := str(s.get_meta("death_split_route", "")) if s.has_meta("death_split_route") else ""
	_check(s.has_meta("death_hidden") and route != "none" and fx.wreck_pieces("barge") > 0,
		"breached capital falls back to built prior cut on fresh recut wall timeout instead of none (route=%s, pieces=%d)" % [
			route, fx.wreck_pieces("barge")])
	_check(not s.has_meta("cut_stale_fallback"), "cut_stale_fallback meta is cleaned up after breakup")
	fx.release()
	fx.queue_free()


func _test_ssil_and_transparent_warmup(world: Node3D) -> void:
	var env := Environment.new()
	LOOK.apply(env, null, null, {"quality": "max", "cinema": false})
	_check(not env.ssil_enabled, "standard Max starts with SSIL off")
	var saved := LOOK.warm_ssil_begin(env, "max", false)
	_check(not saved.is_empty() and env.ssil_enabled and is_equal_approx(env.ssil_intensity, LOOK.SSIL_INTENSITY)
		and is_equal_approx(env.ssao_intensity, LOOK.SSAO_WITH_SSIL),
		"warm_ssil_begin enables SSIL with Max parameters for load-cover warmup")
	LOOK.warm_ssil_end(env, saved)
	_check(not env.ssil_enabled and is_equal_approx(env.ssao_intensity, float((LOOK.v2_of("ssao") as Array)[0])),
		"warm_ssil_end restores SSIL off and base SSAO before dropping load cover")
	var noop_high := LOOK.warm_ssil_begin(env, "high", false)
	_check(noop_high.is_empty() and not env.ssil_enabled, "warm_ssil_begin is a no-op below Max quality")
	env.ssil_enabled = true
	var noop_cinema := LOOK.warm_ssil_begin(env, "max", false)
	_check(noop_cinema.is_empty() and env.ssil_enabled, "warm_ssil_begin is a no-op when SSIL is already enabled")

	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "camera": null, "shake": 0.0})
	var tmp := Node3D.new()
	world.add_child(tmp)
	var slag := DEATH._slag_material({})
	var cap_fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TANGENT
	fx._warm_piece_surface(tmp, cap_fmt, slag, false, 0.5, true)
	fx._warm_piece_surface(tmp, cap_fmt, slag, false, 0.999, false)
	var saw_fade := false
	var saw_prime := false
	for ch in tmp.get_children():
		if ch is MeshInstance3D:
			var mi := ch as MeshInstance3D
			if is_equal_approx(mi.transparency, 0.5):
				saw_fade = true
			if is_equal_approx(mi.transparency, 0.999) and mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				saw_prime = true
	_check(saw_fade and saw_prime, "_warm_piece_surface builds transparent dissolve (0.5) and depth-prime (0.999) warmup proxies")
	var labels := 0
	for line in FileAccess.get_file_as_string("res://render/test/shader_bank_manifest.txt").split("\n"):
		var t := line.strip_edges()
		if not t.is_empty() and not t.begins_with("#"):
			labels += 1
	_check(labels == 202, "shader_bank_manifest.txt keeps exact 202 shader count (%d)" % labels)
	tmp.queue_free()
	fx.release()
	fx.queue_free()


func _test_cpu_hotspots_and_light_parity(world: Node3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "camera": null, "shake": 0.0, "seed": 4217})
	# 1. Coalesced _prune_attached_pics + Pictures self-reset keys
	var pics: POOLS.Pictures = fx.pictures()
	_check(pics._is_self_reset("impact|weapons/macro/flash_") and pics._is_self_reset("split_gas"),
		"Pictures._is_self_reset covers impact| and split_gas banks")
	var anchor := Node3D.new()
	world.add_child(anchor)
	for i in 12:
		var mi := fx.picture("split_gas", func() -> ShaderMaterial: return ShaderMaterial.new(), "sg_%d" % i)
		fx.attach_picture(mi, anchor)
		fx.later(fx.now + 0.05, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen", 0))))
	_check((fx.dstate.get("core_attached_pics", []) as Array).size() == 12,
		"12 attached split_gas pictures tracked before batch expiry")
	fx.step(0.10)
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty(),
		"batch free_picture inside _run_later coalesces and prunes all 12 core_attached_pics cleanly")
	# Direct free_picture outside _run_later still prunes immediately.
	var direct := fx.picture("split_gas", func() -> ShaderMaterial: return ShaderMaterial.new(), "sg_direct")
	fx.attach_picture(direct, anchor)
	fx.free_picture(weakref(direct), int(direct.get_meta("pic_gen", 0)))
	_check(pics.live == 0 and (fx.dstate.get("core_attached_pics", []) as Array).is_empty(),
		"direct free_picture outside _run_later prunes core_attached_pics immediately")
	anchor.queue_free()

	# 2. _pick_combat_lights exact parity against brute-force Godot omni falloff
	var r := RandomNumberGenerator.new()
	r.seed = 421701
	var at := Vector3(5.0, 2.0, -3.0)
	for i in 24:
		var p := at + Vector3(r.randf_range(-40.0, 40.0), r.randf_range(-10.0, 10.0), r.randf_range(-40.0, 40.0))
		if i == 0:
			p = at + Vector3(0.3, 0.1, 0.2)   # inside 1.0 unit fast-path
		var reach := 0.0 if i % 2 == 0 else r.randf_range(12.0, 35.0)
		fx.light(p, fx.now, 1.0, r.randf_range(0.8, 7.5), Color(r.randf_range(0.3, 1.0), r.randf_range(0.3, 1.0), r.randf_range(0.3, 1.0)), 1, reach)
	fx.step(0.05)
	var picked := fx.top_combat_lights(at, 4)
	# Brute-force reference over _lpool + _tpool
	var cands: Array = []
	var order := 0
	for pool in [fx._lpool, fx._tpool]:
		for l: OmniLight3D in pool:
			if not l.visible or l.light_energy <= 0.0:
				continue
			var d := at.distance_to(l.position)
			if d >= l.omni_range:
				order += 1
				continue
			var peak := l.light_energy * maxf(l.light_color.r, maxf(l.light_color.g, l.light_color.b))
			var ratio := d / l.omni_range
			var edge := 1.0 - ratio * ratio * ratio * ratio
			var score := peak * edge * edge * pow(maxf(d, 1.0), -l.omni_attenuation)
			if score > 0.0:
				cands.append({"score": score, "order": order, "pos": l.position, "energy": l.light_energy})
			order += 1
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["score"] > b["score"] if not is_equal_approx(float(a["score"]), float(b["score"])) else int(a["order"]) < int(b["order"]))
	var want_n := mini(4, cands.size())
	var parity_ok := picked.size() == want_n
	for k in mini(picked.size(), want_n):
		if not (picked[k]["position"] as Vector3).is_equal_approx(cands[k]["pos"] as Vector3) \
				or not is_equal_approx(float(picked[k]["energy"]), float(cands[k]["energy"])):
			parity_ok = false
	_check(parity_ok and want_n == 4, "_pick_combat_lights upper-bound early-out matches brute-force top-4 lights exactly")

	# 3. _picture_stock scaling, _prewarm_picture_pools RNG invariance, and fx_weapons cached _mod
	var rng_before: int = fx.rng.state
	fx._prewarm_picture_pools()
	_check(fx.rng.state == rng_before, "_prewarm_picture_pools leaves fx.rng.state untouched")
	_check(pics.free_by_key.has("impact|weapons/macro/flash_") and pics.free_by_key.has("split_gas"),
		"_prewarm_picture_pools pre-populates impact| and split_gas banks")
	var flash_mod := WEAP._mod(fx, "res://fx/layers/flash.gd")
	var flash_mod2 := WEAP._mod(fx, "res://fx/layers/flash.gd")
	_check(flash_mod != null and is_same(flash_mod, flash_mod2), "WEAP._mod caches layer script per FX instance")

	# 4. fx_ship sync_ship wear + emitter single-pass correctness
	_make_ship(world, fx, "hero", "sunward", "Cruiser")
	var hero = fx.ship("hero")
	fx.sync_ship("hero", {
		"hp": 45.0,
		"maxHp": 100.0,
		"sec": {
			"eng": {"hp": 9.0, "max": 30.0, "broken": false},
			"mid": {"hp": 9.0, "max": 30.0, "broken": false},
			"prow": {"hp": 9.0, "max": 30.0, "broken": false},
		},
	})
	_check(hero._damage_surfaces_assigned and is_equal_approx(hero._wear_shown, hero.hull_wear) and hero.hull_wear > 0.0,
		"sync_ship assigns damage surfaces and wear in one pass without stale _wear_shown")
	_check(hero.eng_tier >= 1 and not hero._damage_emitters.is_empty(),
		"sync_ship updates engine tier before refreshing damage emitters cleanly")
	hero.flush_damage(fx)
	fx.release()
	fx.queue_free()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	await _test_uploading_at_cap_and_paint_expired(world)
	await _test_breached_stale_cut_fallback_and_hold(world)
	_test_ssil_and_transparent_warmup(world)
	_test_cpu_hotspots_and_light_parity(world)
	world.queue_free()
	await process_frame
	FX.drain_retired()
	STATIC_CACHES.clear_all()
	await process_frame
	print("ORDER39_GATE_FIXES failures=%d" % failures)
	quit(1 if failures > 0 else 0)
