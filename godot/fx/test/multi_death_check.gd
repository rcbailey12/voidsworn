extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1237 (Neon ship destruction audit, F7.1 to F7.3): three capitals killed on the same frame, then three more.
# Death pictures come from the reused pool (the second wave builds almost none), every debris plate is at rest by 8 s
# after its kill, every wreck section has left Jolt after its physics window, every power-down finishes, and the shared
# power-down budget holds for the frame. Headless, so it counts nodes and bodies; frame times are the PC capture's job.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
var failures := 0

func _init() -> void:
	GUARD.arm(self, "multi_death_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _hull(world: Node3D, fx, id: String, at: Vector3) -> void:
	var r := Node3D.new()
	world.add_child(r)
	r.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(40, 5, 8)
	box.subdivide_width = 23; box.subdivide_height = 3; box.subdivide_depth = 5
	mi.mesh = box
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": "sunward", "cls": "Battleship", "size": 1.0, "meshes": [mi]})

func _wave(world: Node3D, fx, tag: String) -> Dictionary:
	var ids: Array = []
	for k in 3:
		var id := "%s%d" % [tag, k]
		_hull(world, fx, id, Vector3(-60 + k * 60, 0, 0))
		ids.append(id)
	for i in 30:
		fx.step(1.0 / 60.0)
		await process_frame
	var t0: float = fx.now
	for id in ids: fx.death(id, "blast")
	var kill_frame_power: bool = int(fx.dstate.get("power_frame", -1)) == int(fx.step_count)
	var rest_at := -1.0
	var queues_done_at := -1.0
	var peak_awake := 0
	var power_frames: Array = []
	while fx.now - t0 < 12.0:
		fx.step(1.0 / 60.0)
		await process_frame
		if int(fx.dstate.get("power_frame", -1)) == fx.step_count:
			power_frames.append(int(fx.dstate.get("power_spent", 0)))
		var awake := DEATH.debris_awake(fx)
		peak_awake = maxi(peak_awake, awake)
		if awake == 0 and rest_at < 0.0 and fx.now - t0 > 3.0: rest_at = fx.now - t0
		if awake > 0: rest_at = -1.0
		var queued := false
		for id in ids:
			var s = fx.ship(id)
			if s != null and s.has_meta("death_power_queue"): queued = true
		if not queued and queues_done_at < 0.0: queues_done_at = fx.now - t0
	var in_jolt := 0
	var sections := 0
	for w in fx.dstate.get("wrecks", []):
		for nd in w["nodes"]:
			if nd is RigidBody3D:
				sections += 1
				if nd.process_mode != Node.PROCESS_MODE_DISABLED: in_jolt += 1
	return {"rest_at": rest_at, "peak_awake": peak_awake, "queues_done_at": queues_done_at, "in_jolt": in_jolt,
		"sections": sections, "power_max": power_frames.max() if not power_frames.is_empty() else 0,
		"kill_frame_power": kill_frame_power, "ids": ids}


func _check_shared_power_budget() -> void:
	var box := Node3D.new()
	root.add_child(box)
	var fx = FX.new()
	box.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"
	_hull(box, fx, "P0", Vector3(-60, 0, 0))
	_hull(box, fx, "P1", Vector3(60, 0, 0))
	for i in 5:
		fx.step(1.0 / 60.0)
		await process_frame
	check(DEATH._power_left(fx) == DEATH.POWER_BUDGET,
		"fresh step starts with full shared power-down budget (%d)" % DEATH._power_left(fx))
	var half: int = DEATH.POWER_BUDGET >> 1
	DEATH._power_spend(fx, half)
	check(DEATH._power_left(fx) == DEATH.POWER_BUDGET - half,
		"shared power-down ledger deducts partial spend (%d left)" % DEATH._power_left(fx))
	DEATH._power_spend(fx, DEATH.POWER_BUDGET - half)
	var spent_step: int = int(fx.step_count)
	check(DEATH._power_left(fx) == 0 and int(fx.dstate.get("power_spent", -1)) == DEATH.POWER_BUDGET,
		"shared power-down ledger reaches zero when frame budget is spent")
	# Both capitals killed on the spent frame defer instead of taking extra per-ship budgets.
	fx.death("P0", "blast")
	fx.death("P1", "blast")
	var s0 = fx.ship("P0")
	var s1 = fx.ship("P1")
	var q0: Array = s0.get_meta("death_power_queue", []) if s0 != null else []
	var q1: Array = s1.get_meta("death_power_queue", []) if s1 != null else []
	var m0: Array = s0.get_meta("death_power", []) if s0 != null else []
	var m1: Array = s1.get_meta("death_power", []) if s1 != null else []
	var ov0: Material = (s0.meshes[0] as MeshInstance3D).get_surface_override_material(0) if s0 != null and not s0.meshes.is_empty() else null
	var ov1: Material = (s1.meshes[0] as MeshInstance3D).get_surface_override_material(0) if s1 != null and not s1.meshes.is_empty() else null
	check(q0.size() == 1 and q1.size() == 1 and m0.is_empty() and m1.is_empty() and ov0 == null and ov1 == null,
		"deaths on a spent frame defer power-down instead of taking extra per-ship budgets (q=%d/%d mats=%d/%d)" % [
			q0.size(), q1.size(), m0.size(), m1.size()])
	check(int(fx.dstate.get("power_spent", -1)) == DEATH.POWER_BUDGET and int(fx.dstate.get("power_frame", -1)) == spent_step,
		"deferred deaths spend zero extra budget on the already-spent frame (%d us)" % int(fx.dstate.get("power_spent", -1)))
	fx.step(1.0 / 60.0)
	await process_frame
	var next_spent: int = int(fx.dstate.get("power_spent", -1))
	var next_frame: int = int(fx.dstate.get("power_frame", -1))
	var max0: int = int(s0.get_meta("death_power_max_usec", 0)) if s0 != null else 0
	var max1: int = int(s1.get_meta("death_power_max_usec", 0)) if s1 != null else 0
	var step1_max: int = maxi(max0, max1)
	var step1_progressed: bool = (s0 != null and not s0.has_meta("death_power_queue")) or (s1 != null and not s1.has_meta("death_power_queue"))
	check(next_frame == spent_step + 1 and step1_progressed and next_spent >= step1_max,
		"next step resets shared ledger, advances deferred queue and books spent work (frame=%d/%d spent=%d max=%d)" % [
			next_frame, spent_step + 1, next_spent, step1_max])
	var drained: bool = (s0 != null and not s0.has_meta("death_power_queue")) and (s1 != null and not s1.has_meta("death_power_queue"))
	for i in 59:
		if drained:
			break
		fx.step(1.0 / 60.0)
		await process_frame
		drained = (s0 != null and not s0.has_meta("death_power_queue")) and (s1 != null and not s1.has_meta("death_power_queue"))
	var done_m0: Array = s0.get_meta("death_power", []) if s0 != null else []
	var done_m1: Array = s1.get_meta("death_power", []) if s1 != null else []
	var done_ov0: Material = (s0.meshes[0] as MeshInstance3D).get_surface_override_material(0) if s0 != null and not s0.meshes.is_empty() and is_instance_valid(s0.meshes[0]) else null
	var done_ov1: Material = (s1.meshes[0] as MeshInstance3D).get_surface_override_material(0) if s1 != null and not s1.meshes.is_empty() and is_instance_valid(s1.meshes[0]) else null
	check(drained and not done_m0.is_empty() and not done_m1.is_empty() and done_ov0 != null and done_ov1 != null,
		"both deferred power-down queues finish on subsequent frames (drained=%s mats=%d/%d)" % [
			drained, done_m0.size(), done_m1.size()])
	box.queue_free()
	await process_frame
	FX.drain_retired()

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	var a: Dictionary = await _wave(world, fx, "A")
	var pics = fx.pictures()
	var made_a: int = pics.made
	check(made_a > 0, "the deaths drew pictures from the pool")
	check(a.peak_awake > 0, "the deaths threw debris plates (%d at the peak)" % a.peak_awake)
	check(a.rest_at >= 0.0 and a.rest_at <= 8.0, "every plate at rest within 8 s (%.2f s)" % a.rest_at)
	check(a.sections >= 6, "three capitals left their wreck sections (%d)" % a.sections)
	check(a.in_jolt == 0, "every wreck section has left Jolt after its window (%d still in)" % a.in_jolt)
	check(a.queues_done_at >= 0.0 and a.queues_done_at < 1.0, "every power-down finished inside 1 s (%.2f s)" % a.queues_done_at)
	check(bool(a.kill_frame_power), "simultaneous kills recorded into the shared frame power-down ledger")
	for id in a.ids: fx.clear_wreck(id)
	var b: Dictionary = await _wave(world, fx, "B")
	var made_b: int = pics.made - made_a
	check(pics.reused > 0, "the second wave reused pooled pictures (%d)" % pics.reused)
	check(made_b * 4 <= made_a, "the second wave built at most a quarter as many pictures (%d against %d)" % [made_b, made_a])
	check(b.rest_at >= 0.0 and b.rest_at <= 8.0, "second wave: every plate at rest within 8 s (%.2f s)" % b.rest_at)
	for i in 600: fx.step(1.0 / 60.0)
	var stray := 0
	for node in fx.get_children():
		if node is MeshInstance3D and node.has_meta("pic_key") and not bool(node.get_meta("pic_live", false)):
			if node.visible or node.has_meta("fx_picture_kind"): stray += 1
	check(stray == 0, "a returned picture is hidden and stripped (%d not)" % stray)
	check(pics.live == 0, "every picture went back to the pool (%d still out)" % pics.live)
	print("MULTI_DEATH made=%d then %d reused=%d free=%d rest=%.2f/%.2f s peak_plates=%d sections=%d power_max=%d us" % [
		made_a, made_b, pics.reused, pics.free_count(), a.rest_at, b.rest_at, a.peak_awake, a.sections, int(a.power_max)])
	world.queue_free()
	await process_frame
	FX.drain_retired()
	await _check_shared_power_budget()
	print("multi_death_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
