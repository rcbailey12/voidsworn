extends SceneTree
# Issue 3009 (P3): the first kill of a battle cost a 44 to 46 ms frame on the PC (scene_gate deaths, Dec 5 2026): the
# power-down about 18 ms on the kill frame, then the death vapour about 19 to 23 ms a quarter second later. A later kill
# of the same kind costs a few ms. This probe kills two frigates in a row (the C19_51 fixture hull as a Sunward frigate)
# after the battle's own load prep (fx.prepare_battle_hulls and fx.warmup, as battle.gd _warmup calls them), and prints
# per frame the effect system's sections, so the first kill can be held against the second. Times are this machine's
# CPU (on lavapipe in the cloud, far slower than the PC); the PC bench (tools/pc/jobs/bench3009_first_kill.bat) is the
# verdict.
#   godot --path godot --rendering-driver vulkan --script res://fx/test/first_kill_probe.gd [-- --cold]
#   (cloud: VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a ...; --headless runs too, without draw costs)
# Prints:
#   FIRST_KILL frame kill=<1|2> i=<frame> ms=<frame> fx=<sections over 0.5 ms>   (every frame over 8 ms after a kill)
#   FIRST_KILL kill=<n> max_ms=... death_ms=... power_down_ms=... vapour_ms=... (the worst frame and the named sections)
#   FIRST_KILL summary first_max=... second_max=... first_over_second=... warm=<true|false>
# Ryan's PC is the verdict for frame times: tools/pc/jobs/bench3009_first_kill.bat (scene_gate deaths, 3 sessions).
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const HT := preload("res://render/hull_table.gd")
const LOOK := preload("res://render/look.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

var fx
var cam: Camera3D
var headless := false


func _init() -> void:
	GUARD.arm(self, "first_kill_probe", 1800.0)   # lavapipe in the cloud is slow
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _ship(world: Node3D, id: String, at: Vector3) -> void:
	var bytes := FileAccess.get_file_as_bytes(FIXTURE).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_buffer(bytes, FIXTURE.get_base_dir(), state)
	var holder := ROOT.hold(world, doc.generate_scene(state), HT.drawn_length("", "Frigate"))
	holder.position = at
	fx.add_ship(id, holder, {"faction": "voidsworn", "cls": "Frigate", "size": 0.55})


func _frame() -> float:
	var t0 := Time.get_ticks_usec()
	fx.step(1.0 / 60.0)
	await process_frame
	if not headless: await RenderingServer.frame_post_draw
	return float(Time.get_ticks_usec() - t0) / 1000.0


func _kill(n: int, id: String) -> float:
	fx.prof_take()
	var t0 := Time.get_ticks_usec()
	fx.death(id, "blast")
	var worst := 0.0
	var named := {"death": 0.0, "power_down": 0.0, "L:l_death_vapour": 0.0}
	for i in 90:
		var ms := await _frame()
		var parts: Dictionary = fx.prof_take()
		var shown := {}
		for k in parts:
			var v := float(parts[k]) / 1000.0
			if named.has(k): named[k] = maxf(named[k], v)
			if v >= (0.05 if i == 0 else 0.5): shown[k] = snappedf(v, 0.01)
		if i == 0: ms = float(Time.get_ticks_usec() - t0) / 1000.0   # the kill call is part of the kill frame
		worst = maxf(worst, ms)
		if ms > 8.0: print("FIRST_KILL frame kill=%d i=%d ms=%.2f fx=%s" % [n, i, ms, JSON.stringify(shown)])
	print("FIRST_KILL kill=%d max_ms=%.2f death_ms=%.2f power_down_ms=%.2f vapour_ms=%.2f" % [n, worst, named["death"],
		named["power_down"], named["L:l_death_vapour"]])
	return worst


func _run() -> void:
	headless = DisplayServer.get_name() == "headless"
	var warm := not OS.get_cmdline_user_args().has("--cold")
	var vp := root
	var world := Node3D.new()
	vp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.015, 0.012, 0.025)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	world.add_child(key)
	world.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	cam = Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 60, 80)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": 3009})
	fx.defer_initial_cuts = true
	fx.warmup_batch = 2
	_ship(world, "A", Vector3(-12, 0, 0))
	_ship(world, "B", Vector3(12, 0, 0))
	var t0 := Time.get_ticks_usec()
	if warm:
		var ok: bool = await fx.prepare_battle_hulls()
		print("FIRST_KILL prepare_battle_hulls ok=%s ms=%.0f step=%s" % [ok, float(Time.get_ticks_usec() - t0) / 1000.0, fx.prep_step])
		# A slow cloud CPU can pass the load's 25 s worker limit (the game then reports a load timeout); finish the cuts
		# here so the kill is measured with its cut ready, as in a battle.
		for id in ["A", "B"]:
			while not DEATH.finish_precompute(fx, fx.ship(id)):
				await process_frame
		fx.defer_initial_cuts = false
		print("FIRST_KILL pilot_cards=%d (issue 3009: baked flash, core and vapour maps loaded under the load cover)" % (fx.dstate.get("pilot_cards", []) as Array).size())
		print("FIRST_KILL cuts ready ms=%.0f" % (float(Time.get_ticks_usec() - t0) / 1000.0))
		var w0 := Time.get_ticks_usec()
		if not headless: await fx.warmup(cam)
		print("FIRST_KILL warmup ms=%.0f%s" % [float(Time.get_ticks_usec() - w0) / 1000.0, " (skipped headless, as battle.gd does)" if headless else ""])
	else:
		fx.defer_initial_cuts = false
	for i in 30: await _frame()
	print("FIRST_KILL renderer=%s adapter=%s headless=%s" % [RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_name(), headless])
	var steady := 0.0
	for i in 60: steady = maxf(steady, await _frame())
	print("FIRST_KILL steady max_ms=%.2f (60 frames before the first kill)" % steady)
	var first := await _kill(1, "A")
	for i in 60: await _frame()
	var second := await _kill(2, "B")
	print("FIRST_KILL summary first_max=%.2f second_max=%.2f first_over_second=%.2f warm=%s" % [first, second, first - second, warm])
	fx.release()
	world.queue_free()
	for i in 3: await process_frame
	quit(0)
