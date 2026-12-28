extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 521 (R193 "Hold and slow"; R73): the slow-motion beat plays at the core flash of a cruiser, capital or flagship
# kill once the battle turns it on (fx.kill_slowmo), never for a small hull, never while it is off (reduce motion), and a
# key or a click (skip_death_slowmo) ends it and stops a queued one. Headless.
#   godot --headless --path godot --script res://fx/test/kill_slowmo_check.gd
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
var failures := 0

class BattleFixture extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)

class TestHud extends CanvasLayer:
	func letterbox(_on: bool) -> void:
		pass

	func remove_plate(_id: String) -> void:
		pass

class TestDeathAudio extends Node:
	var fx
	var deaths: Array = []
	func watch(_id: String, _pos: Vector3) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "kill_slowmo_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _ship(world: Node3D, fx, id: String, cls: String, size: float, r: Node3D = null, flagship := false) -> void:
	if r == null:
		r = Node3D.new()
		world.add_child(r)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(12, 3, 4)
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": "sunward", "cls": cls, "size": size, "meshes": [mi], "flagship": flagship})


# Plays a death with the beat on or off; returns [planned core, first slow frame, last slow frame].
func _play(cls: String, size: float, on: bool, skip_at := -1.0, flagship := false) -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	fx.kill_slowmo = on
	fx.reduce_motion = not on
	fx.reduce_flashing = not on
	_ship(world, fx, "T", cls, size, null, flagship)
	var s = fx.ship("T")
	DEATH.precompute(fx, s)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var t0: float = fx.now
	fx.death("T", "blast")
	var core: float = fx.death_core_at("T")
	var first := -1.0
	var last := -1.0
	var real_t := 0.0
	var capital: bool = s.death_tier == "capital"
	var checked_jolt := false
	var checked_tell := false
	var checked_core := false
	while real_t < 5.0:
		fx.step(1.0 / 60.0)
		await process_frame
		real_t += 1.0 / 60.0
		if capital and not checked_jolt and real_t >= 0.9:
			checked_jolt = true
			_check_jolt(fx, s, not on)
		if capital and not checked_tell and real_t >= 1.9:
			checked_tell = true
			var motion: Transform3D = s.get_meta("death_motion", Transform3D.IDENTITY)
			var angles := motion.basis.get_euler()
			var goal: Vector3 = s.get_meta("death_lean", Vector3.ZERO)
			var leaning := goal.length() > deg_to_rad(2.0) and angles.dot(goal) > 0.90 * goal.length_squared() \
				and absf(angles.x) <= deg_to_rad(10.0) and absf(angles.z) <= deg_to_rad(5.0)
			_check(leaning if on else motion.is_equal_approx(Transform3D.IDENTITY),
				"capital at 1.9 s approaches its seeded lean within the existing limits, or stays still under Reduce Motion")
			_check(DEATH._death_pose(s, motion).is_equal_approx(s.xf()), "the split frame uses the drawn hull pose, without applying the list twice")
		if (capital or flagship) and not checked_core:
			var mat := _core_material(fx)
			if mat != null:
				checked_core = true
				var core_mod = load("res://fx/layers/core.gd")
				var cap_px: float = float(core_mod.death_pixels("capital")) * 0.82
				var cr_px: float = float(core_mod.death_pixels("cruiser")) * 0.82
				if capital:
					_check(bool(mat.get_shader_parameter("baked_palette"))
						and is_equal_approx(float(mat.get_shader_parameter("min_pixels")), cap_px),
						"capital plays Stage 2 death_sunward_core at capital tier scale")
					_check((float(mat.get_shader_parameter("intensity")) > 1.0 and float(mat.get_shader_parameter("soft_flash")) == 0.0) if on
						else (float(mat.get_shader_parameter("intensity")) <= 1.0 and float(mat.get_shader_parameter("soft_flash")) == 1.0),
						"capital Stage 2 core uses bright path normally and dampened soft path under Reduce Flashing")
				else:
					_check(bool(mat.get_shader_parameter("baked_palette"))
						and is_equal_approx(float(mat.get_shader_parameter("min_pixels")), cr_px)
						and float(mat.get_shader_parameter("intensity")) > 1.0,
						"a cruiser-class flagship still uses its cruiser tier Stage 2 core scale, not capital")
		if skip_at >= 0.0 and absf(real_t - skip_at) < 0.5 / 60.0:
			fx.skip_death_slowmo()
		if fx._death_slow_left > 0.0:
			if first < 0.0:
				first = fx.now - t0
				_check(is_equal_approx(_core_picture(fx), fx.now), "on-time slow beat starts on the core picture's birth frame")
			last = fx.now - t0
	_check(not capital or (checked_jolt and checked_tell and checked_core), "capital plays both the tell and its reactor card")
	_check(not flagship or checked_core, "flagship plays its core card")
	fx.release()
	world.queue_free()
	await process_frame
	return [core - t0 if core >= 0.0 else -1.0, first, last]


func _check_jolt(fx, s, calm: bool) -> void:
	var saved: float = s.get_meta("death_jolt", -10.0)
	s.set_meta("death_jolt", -10.0)
	DEATH._update_dying(fx, s)
	var steady: Transform3D = s.get_meta("death_motion")
	var tl: DEATH.DeathTimeline = s.get_meta("death_timeline")
	var age: float = fx.now - float(s.get_meta("death_start"))
	var strain := smoothstep(0.05, 1.0, age / tl.cut)
	for elapsed in [0.04, 0.21, 3.0]:
		s.set_meta("death_jolt", fx.now - elapsed)
		DEATH._update_dying(fx, s)
		var motion: Transform3D = s.get_meta("death_motion")
		var amp: float = 0.0 if calm else float(s.hull.L) * 0.006 * strain * exp(-elapsed / 0.18)
		var want := Vector3(sin(elapsed * 19.0), sin(elapsed * 24.0) * 0.5, sin(elapsed * 21.0)) * amp
		_check(motion.basis.is_equal_approx(steady.basis) and (motion.origin - steady.origin).distance_to(want) < 0.0001,
			"capital jolt follows 19 to 24 rad/s and damps out (%.2f s, reduced motion %s)" % [elapsed, calm])
	s.set_meta("death_jolt", saved)
	DEATH._update_dying(fx, s)


func _core_material(fx) -> ShaderMaterial:
	for node in fx.find_children("*", "MeshInstance3D", true, false):
		if str(node.get_meta("death_vfx_asset", "")) == "death_sunward_core" \
				and is_equal_approx(float(node.get_meta("death_core_beat", 0.0)), 1.0):
			return (node as MeshInstance3D).material_override as ShaderMaterial
		if node.get_meta("fx_picture_kind", "") == "flash" and str(node.get_meta("pic_key", "")).begins_with("fbs|"):
			return (node as MeshInstance3D).material_override as ShaderMaterial
	return null


func _core_picture(fx) -> float:
	var mat := _core_material(fx)
	return float(mat.get_shader_parameter("born")) if mat != null else -1.0


func _late_cut(stall_through_deadline: bool, release_past_deadline := false, flagship := false, capital := false, calm := false) -> void:
	var before := failures
	# The past-deadline case tests the effect clock. Give its fake worker ample wall time on a loaded PC.
	DEATH.cold_cut_wall = 1.0 if stall_through_deadline else (60.0 if release_past_deadline else 5.0)
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.kill_cam = true
	battle.reduce_motion = calm
	battle.cam = battle.CamRig.new()
	battle.add_child(battle.cam)
	battle.hud = TestHud.new()
	battle.add_child(battle.hud)
	battle.death_audio = TestDeathAudio.new()
	battle.add_child(battle.death_audio)
	var fx := FX.new()
	battle.gfx = fx
	battle.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	fx.reduce_motion = calm
	var sv := SV.new()
	battle.add_child(sv)
	sv.set_process(false)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	var size := 1.18 if capital else 0.76
	_ship(battle, fx, "late", "Dreadnought" if capital else "Cruiser", size, sv, flagship)
	battle.views["late"] = sv
	battle.VU["late"] = {"name": "Late", "side": "enemy", "size": size, "flagship": flagship}
	var s = fx.ship("late")
	DEATH.precompute(fx, s)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	# Keep a real fracture result behind a gate so the late path is independent of CPU speed.
	var gate := Semaphore.new()
	var work := func() -> void: gate.wait()
	var tid: int = fx.call("submit_death_cut", work) if fx.has_method("submit_death_cut") else WorkerThreadPool.add_task(work)
	s.set_meta("cut_task", tid)
	battle._play_death({"unit": "late"})
	var nominal := fx.death_core_at("late")
	var early := false
	while fx.now < nominal + 0.15:
		fx.step(1.0 / 60.0)
		early = early or fx._death_slow_left > 0.0
		await process_frame
	_check(not early and _core_picture(fx) < 0.0, "a blocked cut has neither the nominal core nor an early slow beat")
	# Let the old wall-clock hold expire while the actual split is still pending.
	await create_timer(nominal + 0.9).timeout
	_check(not battle.cine_saved.is_empty(), "camera still holds after its old nominal release time")
	if not stall_through_deadline and not release_past_deadline:
		gate.post()
		while not WorkerThreadPool.is_task_completed(tid):
			await process_frame
	var born := -1.0
	if release_past_deadline:
		# issue 1232: a cut that finishes after the deadline still gives the hull its pieces; the tell holds until then
		var dl: float = float(s.get_meta("death_start")) + float(s.get_meta("death_timeline").end)
		while fx.now < dl + 0.5:
			fx.step(1.0 / 60.0)
			await process_frame
		_check(not s.has_meta("death_hidden"), "the hull holds its tell past the deadline while its cut runs")
		gate.post()
		while fx.has_method("submit_death_cut") and fx._death_cut_tasks.has(tid) and not WorkerThreadPool.is_task_completed(tid):
			await process_frame
	while born < 0.0 and fx.now < 4.0:
		fx.step(1.0 / 60.0)
		born = _core_picture(fx)
		await process_frame
	if release_past_deadline:
		_check(born > 0.0 and not fx.dstate.wrecks.is_empty() and not fx.dstate.wrecks[0].nodes.is_empty(),
			"the late cut breaks the hull into its pieces")
	if stall_through_deadline:
		# issue 1232: a cut still running at the deadline is waited for (in real time, DEATH.cold_cut_wall, lowered for this
		# check); a stuck one still ends in the no-pieces pop. This death started over cold_cut_wall ago, so it pops on time.
		var deadline: float = s.get_meta("death_timeline").end
		_check(born >= deadline and born <= deadline + 1.0 / 60.0 and not fx.dstate.wrecks.is_empty() and fx.dstate.wrecks[0].nodes.is_empty(),
			"a stuck worker past the deadline and the real-time wait uses the no-pieces fallback")
		gate.post()
	var beat := 0.0 if calm else FX.DEATH_SLOW_S
	_check(born > nominal + 0.15 and fx._death_slow_left == beat, "the real core plays the slow beat only when motion is on")
	_check(not battle.cine_saved.is_empty(), "camera holds on the real core birth")
	if not flagship and not capital:
		# issue 4765: read a cruiser's 0.60 s tail as soon as it is set. With the beat it ends 0.08 s after the wait below, too
		# close for a busy runner to tell held from let go.
		await process_frame
		_check(is_equal_approx(battle.kill_hold_until - battle.game_t, 0.60 + beat), "camera holds for 0.60 s on a cruiser, plus the beat")
	await create_timer(1.0).timeout
	if flagship or capital:
		_check(not battle.cine_saved.is_empty() and is_equal_approx(battle.kill_hold_until - battle.game_t, (3.2 if flagship else 2.5) + beat),
			"camera holds for %.1f s on a %s, plus the beat only when motion is on" % [3.2 if flagship else 2.5, "flagship" if flagship else "capital"])
		battle.api = RefCounted.new()
		var key := InputEventKey.new()
		key.keycode = KEY_K
		key.pressed = true
		battle._unhandled_input(key)
		_check(battle.cine_saved.is_empty() and fx._death_slow_left == 0.0, "K still releases a flagship hold and its slow beat")
	else:
		await create_timer(0.25).timeout
		_check(battle.cine_saved.is_empty() and battle.kill_hold_until == -1.0, "camera returns after the actual core and its short tail")
	battle.free()
	DEATH.cold_cut_wall = 5.0
	print("%s %s" % ["PASS" if before == failures else "FAIL", "late cut past the deadline keeps its pieces" if release_past_deadline else ("deadline fallback cue" if stall_through_deadline else "late core flash, slow motion and camera hold")])


func _run() -> void:
	var cr: Array = await _play("Cruiser", 0.76, true)
	# Ryan, Dec 4 2026 (issue 2533 run 28): the Sunward explodes as it breaks, so its core flash and beat sit on the
	# class split (cruiser 1.38 s, capital 2.00 s) instead of 0.28 s after it.
	_check(absf(float(cr[0]) - 1.38) < 0.02, "a cruiser's core flash is at its 1.38 s split (got %.2f)" % cr[0])
	_check(float(cr[1]) >= float(cr[0]) - 0.02 and float(cr[1]) <= float(cr[0]) + 0.05, "a cruiser kill's beat starts at the core flash (%.2f, flash %.2f)" % [cr[1], cr[0]])
	var cap: Array = await _play("Dreadnought", 1.18, true)
	await _play("Dreadnought", 1.18, false)
	await _play("Cruiser", 0.76, true, -1.0, true)
	_check(absf(float(cap[0]) - 2.00) < 0.02, "a capital's core flash is at its 2.00 s split (got %.2f)" % cap[0])
	_check(float(cap[1]) >= float(cap[0]) - 0.02 and float(cap[1]) <= float(cap[0]) + 0.05, "a capital kill's beat starts at the core flash (%.2f, flash %.2f)" % [cap[1], cap[0]])
	var small: Array = await _play("Frigate", 0.46, true)
	# Issue 4471: a small hull's planned break is what the kill camera waits for. It still never slows time (R73).
	_check(absf(float(small[0]) - 0.92) < 0.02 and float(small[1]) < 0.0, "a frigate kill waits on its 0.92 s break and has no beat (got %.2f)" % small[0])
	var off: Array = await _play("Cruiser", 0.76, false)
	_check(float(off[1]) < 0.0, "with the beat off (reduce motion) a cruiser kill plays at full speed")
	var skipped: Array = await _play("Cruiser", 0.76, true, 1.0)
	_check(float(skipped[1]) < 0.0, "a key or a click before the core flash stops the queued beat")
	var mid: Array = await _play("Cruiser", 0.76, true, 1.52)
	_check(float(mid[1]) >= 0.0 and float(mid[2]) < float(mid[1]) + 0.1, "a key or a click during the beat ends it (%.2f to %.2f)" % [mid[1], mid[2]])
	await _late_cut(false)
	await _late_cut(false, true)
	await _late_cut(true)
	await _late_cut(false, false, true)
	await _late_cut(false, false, false, true)
	await _late_cut(false, false, false, true, true)
	print("KILL_SLOWMO cruiser core %.2f beat %.2f-%.2f | capital core %.2f beat %.2f-%.2f | failures=%d" % [cr[0], cr[1], cr[2], cap[0], cap[1], cap[2], failures])
	quit(1 if failures > 0 else 0)
