extends SceneTree
## Issue 4143. Run through tools/pc/jobs/perf_24ship_5a.bat on the solo GPU queue.
## The live battle owns its HUD. Dispatch before processing, sample after draw and write only after teardown.
const BATTLE := preload("res://scenes/battle/battle.tscn")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const BANK := preload("res://render/shader_keep.gd")
const PLACEHOLDERS := preload("res://render/placeholder_guard.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const WORK := preload("res://bench/perf_24ship_workload.gd")
const RECEIPT := preload("res://bench/perf_24ship_receipt.gd")
const BREACH_TIMEOUT_USEC := 25_000_000
const PROCESS_LAST := 2147483647   # after every other node, as the effects director's end mark
const PIPE_INFO := {
	"canvas": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
	"mesh": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
	"surface": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
	"draw": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
	"specialization": RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION,
}

var b
var vp: RID
var plan := {}
var rows := []
var previous_pipes := {}
var marks_usec := -1
var spans := {}   # issue 4308: this frame's main-thread spans, name -> microseconds (a span inside another counts in both)
# Issue 4958: this frame's moments (RECEIPT.MOMENTS), each at the first time it came, in microseconds
var stamps := {}
var hooks := []  # [signal, handler] pairs the measured frames listen to, let go in _teardown
var left := {}   # drawn nodes out of the tree, not yet known to be freed: instance id -> visual_label
var report := {"errors": [], "units": 0, "rebuilt": [], "breach_settled": false, "waves": {},
	"deaths": [], "capital_deaths": 0, "splits": [], "late": {"count": 0, "names": []}}


func _init() -> void:
	GUARD.arm(self, "perf_24ship_5a", 1200)
	report.options = RECEIPT.parse(OS.get_cmdline_user_args())
	if report.options.is_empty() or DisplayServer.get_name() == "headless":
		printerr("Expected a rendered run with --out DIR --commit SHA --mode historical|stress --resolution WIDTHxHEIGHT [--gate-5f] [--probe-sync] [--probe-setup 0] [--pointer parked|ship]")
		quit(2)
		return
	process_frame.connect(_run, CONNECT_ONE_SHOT)


static func late(gfx) -> Dictionary:
	return {"count": gfx.late_shader_count(), "names": gfx.late_shader_names()}


static func pipelines() -> Dictionary:
	var totals := {}
	for key in PIPE_INFO:
		totals[key] = RenderingServer.get_rendering_info(PIPE_INFO[key])
	return totals


func _run() -> void:
	vp = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	report.engine = Engine.get_version_info()
	report.commit = report.options.commit
	report.build = "editor" if OS.has_feature("editor") else "export"
	report.adapter = RenderingServer.get_video_adapter_name()
	report.renderer = RenderingServer.get_current_rendering_method()
	print("[perf24] load scenario")
	report.scenario = WORK.scenario()
	print("[perf24] load instantiate battle")
	b = BATTLE.instantiate()
	b.args["quiet"] = true
	b.args["quality"] = "max"
	b.bot = false
	b.tips_off = true
	b.external = true
	print("[perf24] load enter tree")
	root.add_child(b)
	print("[perf24] load start_scenario")
	var start := Time.get_ticks_msec()
	b.start_scenario(report.scenario.duplicate(true))
	var phase := ""
	print("[perf24] load waiting for battle")
	while b.warming or b.busy or b.api == null or b.views.is_empty():
		if phase != b.load_phase:
			phase = b.load_phase
			print("[perf24] load %s at %d ms" % [phase if phase else "finishing", Time.get_ticks_msec() - start])
		if Time.get_ticks_msec() - start > 300_000:
			report.errors.append("battle did not become ready (phase %s, views %d)" % [phase, b.views.size()])
			break
		await process_frame
	report.load_ms = Time.get_ticks_msec() - start
	if report.errors.is_empty():
		print("[perf24] load ready in %d ms, settling viewport" % report.load_ms)
		await _measure()
	if b.gfx != null:
		report.late = late(b.gfx)
	report.bank_hits = BANK.bank_hits
	report.bank_misses = BANK.bank_misses
	await _teardown()
	report.phases = RECEIPT.summarize(rows)
	var folder: String = report.options.out
	if DirAccess.make_dir_recursive_absolute(folder) != OK or not RECEIPT.write_trace(folder, rows):
		report.errors.append("frame trace write failed or no samples")
	var code := RECEIPT.verdict(report)
	if not RECEIPT.write_json(folder.path_join("summary.json"), report):
		printerr("summary write failed")
		code = 1
	print("[perf24] %s frames=%d errors=%s" % ["PASS" if code == 0 else "FAIL", rows.size(), report.errors])
	quit(code)


static func window_mode(want: Vector2i, screen: Vector2i, errors: Array) -> int:
	if want.x > screen.x or want.y > screen.y:
		errors.append("requested %dx%d exceeds screen %dx%d" % [want.x, want.y, screen.x, screen.y])
		return -1
	return Window.MODE_EXCLUSIVE_FULLSCREEN if want == screen else Window.MODE_WINDOWED


static func collect_errors(result: Dictionary, battle) -> void:
	result.errors.append_array(battle.errors)


func _measure() -> void:
	if b.cam == null or b.gfx == null or b.hud == null or not b.hud.visible:
		report.errors.append("missing camera, HUD or FX")
		return
	var dims: PackedStringArray = report.options.resolution.split("x")
	var want := Vector2i(int(dims[0]), int(dims[1]))
	var mode := window_mode(want, DisplayServer.screen_get_size(root.current_screen), report.errors)
	if mode < 0:
		return
	root.mode = mode as Window.Mode
	if mode == Window.MODE_WINDOWED:
		root.size = want
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	b.gfx.kill_slowmo = false
	report.kill_slowmo = b.gfx.kill_slowmo
	b.opening = false
	b.cam.r = 170.0
	b.cam.b = 0.98
	b.cam.snap()
	await settle(self)
	report.viewport = "%dx%d" % [root.size.x, root.size.y]
	report.window = str(DisplayServer.window_get_size())
	report.scale_3d = root.scaling_3d_scale
	report.vsync = DisplayServer.window_get_vsync_mode()
	report.units = b.views.size()
	if PLACEHOLDERS.count > 0:
		report.errors.append("placeholder hulls %s" % [PLACEHOLDERS.codes])
		return
	if not FX.HULL.late_watch:
		report.errors.append("late shader watch inactive after warmup")
		return
	if report.viewport != report.options.resolution or not is_equal_approx(report.scale_3d, 1.0) \
			or report.vsync != DisplayServer.VSYNC_DISABLED or report.renderer != "forward_plus":
		report.errors.append("unexpected render settings")
		return
	if b.VU.size() != 24 or report.units != 24:
		report.errors.append("incomplete fleet")
		return
	for id in b.VU:
		if not b.views.has(id) or b.gfx.ship(id) == null:
			report.errors.append("missing hull " + str(id))
			return
	plan = WORK.select(b.VU, b.gfx, report.options.mode)
	if plan.is_empty():
		report.errors.append("incomplete firing pairs or victims")
		return
	report.plan = plan
	report.late_before = late(b.gfx)
	report.pipelines_before = pipelines()
	previous_pipes = report.pipelines_before
	b.live_cpu_trace = _live_cpu
	for view in b.views.values():
		view.live_cpu_trace = _live_cpu
	# The probe waits for the render thread at the start of every effects step, so its own runs are slower: off by default.
	b.gfx.probe_sync = bool(report.options.get("probe-sync", false))
	b.gfx.time_impacts = true
	mark_order(b.hud, "hud.process", _live_cpu)
	if b.world != null and b.world._living != null:   # a board with no living terrain has nothing to time
		mark_order(b.world._living, "world.living", _live_cpu)
	if report.options.has("pointer"):
		await _rest_pointer(report.options.pointer)
		if not report.errors.is_empty():
			return
	# Issue 4958: on by default. Off, true_setup_ms holds only what the renderer times itself.
	b.gfx.probe_setup = bool(report.options.get("probe-setup", true))
	report.probe_setup = b.gfx.probe_setup
	mark_last(b, func(_at: int) -> void: _stamp("last_script"))
	hooks = [[physics_frame, _stamp.bind("physics")], [process_frame, _stamp.bind("process_frame")],
		[RenderingServer.frame_pre_draw, _stamp.bind("pre_draw")], [node_removed, _on_left]]
	for hook: Array in hooks:
		hook[0].connect(hook[1])
	b.gfx.prof_take()
	b.gfx.light_moves_take()
	for phase in RECEIPT.FRAMES:
		await _phase(phase)
		if not report.errors.is_empty():
			return
	report.pipelines_after = previous_pipes
	for id in plan.survivors[0] + plan.survivors[1]:
		if not WORK.live(b.VU[id], b.gfx.ship(id)):
			report.errors.append("lost survivor " + str(id))


# Issue 4944: nodes of one process priority run in tree order, so a plain node on each side of another times its _process
# and every _process under it. The timed node's script, priority and order stay as they are.
class OrderMark extends Node:
	var at := 0
	var done := Callable()   # set on the mark behind the node

	func _process(_delta: float) -> void:
		at = Time.get_ticks_usec()
		if done.is_valid():
			done.call(at)


static func mark_order(node: Node, span: String, trace: Callable) -> void:
	var first := OrderMark.new()
	var last := OrderMark.new()
	last.done = func(end: int) -> void: trace.call(span, first.at, end)
	node.add_sibling(last)
	node.add_sibling(first)
	node.get_parent().move_child(first, node.get_index())


static func mark_last(home: Node, done: Callable) -> void:
	var mark := OrderMark.new()
	mark.process_priority = PROCESS_LAST
	mark.done = done
	home.add_child(mark)


func _stamp(moment: String) -> void:
	if not stamps.has(moment):
		stamps[moment] = Time.get_ticks_usec()


# Issue 4958: freeing a drawn node makes the renderer do all its waiting setup, outside its own frame_setup_ms. Just before
# each one goes, do that work here and time it: the first pays for all, the rest find nothing waiting.
func _on_left(node: Node) -> void:
	if b.gfx.probe_setup and stamps.has("last_script") and node is Node3D and node.is_queued_for_deletion():
		b.gfx.flush_setup("setup_freed")
	note_left(left, node)


static func note_left(gone: Dictionary, node: Node) -> void:
	if node is VisualInstance3D:
		gone[node.get_instance_id()] = visual_label(node)


# "MeshInstance3D trail in Wreck": the class, the name if it was given one, and the parent, without their numbers.
static func visual_label(node: Node) -> String:
	var own := plain_name(node)
	var kind := node.get_class()
	return "%s in %s" % [kind if own == kind else kind + " " + own, plain_name(node.get_parent())]


static func plain_name(node: Node) -> String:
	var text := String(node.name)
	text = text.get_slice("@", 1) if text.begins_with("@") else text.rstrip("0123456789_")
	return text if text else node.get_class()


# Counts and forgets the nodes that are gone. One back in the tree was only moved. One kept outside it stays on the list.
static func freed_visuals(gone: Dictionary) -> Dictionary:
	var freed := {}
	for id: int in gone.keys():
		if not is_instance_id_valid(id):
			freed[gone[id]] = int(freed.get(gone[id], 0)) + 1
			gone.erase(id)
		elif (instance_from_id(id) as Node).is_inside_tree():
			gone.erase(id)
	return freed


# The ship under the pointer, the pinned ship and the ship whose card is up: a card on show is laid out again every frame.
static func pointer_state(battle) -> Dictionary:
	var card: Dictionary = battle.hud.target_card.hover_data
	return {"hover": battle._hover_uid, "pin": battle.hud.pinned_target_id(), "card": "" if card.is_empty() else str(card.get("id", "?"))}


# A point on a hull of `ids`. Parked, one clear of every hull and panel, and off the board too where there is room.
static func pointer_spot(battle, want: String, ids: Array, view: Vector2) -> Vector2:
	for id in (ids if want == "ship" else []):
		var at: Vector2 = battle.cam.unproject_position(battle.views[id].visual_position())
		var hex := Vector2i(int(battle.VU[id].q), int(battle.VU[id].r))
		if Rect2(Vector2.ZERO, view).has_point(at) and not battle.hud.over_ui(at) and battle._drawn_hull_hex(at) == hex:
			return at
	for pick: Callable in ([] if want == "ship" else [battle._ray_hex, battle._drawn_hull_hex]):
		for i in 400:
			var at := view * Vector2(i % 20 + 0.5, floorf(i / 20.0) + 0.5) / 20.0
			if not battle.hud.over_ui(at) and pick.call(at).x == 99999:
				return at
	return Vector2.INF


# Thirty frames, then the end of a draw. A row runs from draw to draw, so measuring from anywhere else puts two in the first.
static func settle(tree: SceneTree) -> void:
	for i in 30:
		await tree.process_frame
	await RenderingServer.frame_post_draw


func _rest_pointer(want: String) -> void:
	var at := pointer_spot(b, want, plan.survivors[1] + plan.survivors[0], root.get_visible_rect().size)
	if at.is_finite():
		root.warp_mouse(at)   # the plates read where the pointer is, the hover comes with the event
		var motion := InputEventMouseMotion.new()
		motion.position = at
		root.push_input(motion, true)
	await settle(self)
	if not at.is_finite() or (pointer_state(b).hover != "") != (want == "ship"):
		report.errors.append("the pointer found no rest: " + want)


func _live_cpu(action: String, start: int, end: int) -> void:
	spans[action] = int(spans.get(action, 0)) + end - start
	if action == "battle.marks_and_plates":
		marks_usec = end - start


# Use the same pending snapshot as the trace. Keep partial results even on a failed run.
static func breach_done(result: Dictionary, gfx, revisions: Dictionary, pending: Array, frames: int, elapsed_usec: int) -> bool:
	result.rebuilt.clear()
	for id in revisions:
		if id in pending:
			continue
		var ship = gfx.ship(id)
		if ship != null and ship.damage_revision > revisions[id]:
			result.rebuilt.append(id)
	if frames < RECEIPT.FRAMES.breach:
		return false
	if result.rebuilt.size() == 6:
		result.breach_settled = true
		return true
	if elapsed_usec >= BREACH_TIMEOUT_USEC:
		result.errors.append("damage jobs rebuilt %d/6 heroes in %.2f s" % [result.rebuilt.size(), elapsed_usec / 1e6])
		return true
	return false


# Issue 4209: verify real wreck pieces via gfx.wreck_pieces(id) and fail unexpected "none" fallback routes.
static func split_verified(result: Dictionary, gfx, id: String) -> bool:
	var victim = gfx.ship(id)
	if victim == null or not victim.dead or not victim.has_meta("death_hidden"):
		return false
	var route := str(victim.get_meta("death_split_route")) if victim.has_meta("death_split_route") else ""
	if route == "none":
		var msg := "victim %s fell back to split route none" % id
		if msg not in result.errors:
			result.errors.append(msg)
		return false
	if gfx.wreck_pieces(id) <= 0:
		return false
	if id not in result.splits:
		result.splits.append(id)
	return true


func _phase(phase: String) -> void:
	var breach := phase == "breach"
	var limit: int = RECEIPT.FRAMES[phase]
	var breach_start := 0
	# A fast GPU can finish the historical 240 draws before the capital hulls part.
	# Trace that tail separately so the historical percentiles still cover exactly 240.
	if phase == "combat":
		limit += 12_000
	var tail_deadline := 0
	var revisions := {}
	var last := Time.get_ticks_usec()
	var ticks := Engine.get_physics_frames()
	var frames := 0
	while breach or frames < limit:
		var i := frames
		frames += 1
		marks_usec = -1
		spans = {}
		stamps = {}
		_stamp("sampled")
		await process_frame
		var events := {}
		if breach and i == 0:
			breach_start = Time.get_ticks_usec()
			for id in plan.heroes:
				revisions[id] = b.gfx.ship(id).damage_revision
				b.gfx.sync_ship(id, WORK.wound(b.VU[id]))
			report.launch_ms = (Time.get_ticks_usec() - breach_start) / 1000.0
			events = {"sync": plan.heroes, "launch_ms": report.launch_ms,
				"pending_at_launch": WORK.pending(b.gfx, plan.heroes)}
		elif phase == "combat" and (i == WORK.DEATH_FRAME or i in WORK.WAVES):
			events = WORK.combat(b, plan, i)
			if i in WORK.WAVES:
				report.waves[str(i)] = events.volleys.size()
			for death in events.deaths:
				report.deaths.append(death)
				report.capital_deaths += int(death.capital)
		await RenderingServer.frame_post_draw
		var stamp := Time.get_ticks_usec()
		var pending := WORK.pending(b.gfx, plan.heroes)
		var tail: bool = phase == "combat" and i >= RECEIPT.FRAMES.combat
		if phase == "combat" and i >= WORK.DEATH_FRAME:
			for id in plan.victims:
				if id not in report.splits and split_verified(report, b.gfx, id):
					events.get_or_add("splits", []).append(id)
		var row := sample(vp, b.gfx, previous_pipes, "tail" if tail else phase, i,
			(stamp - last) / 1000.0, pending, events, marks_usec, spans)
		row.merge({"timeline_usec": RECEIPT.timeline(last, stamps, stamp), "physics_ticks": Engine.get_physics_frames() - ticks,
			"freed_visuals": freed_visuals(left), "pointer": pointer_state(b)})
		ticks = Engine.get_physics_frames()
		rows.append(row)
		previous_pipes = row.pipelines
		last = stamp
		var settled := breach and breach_done(report, b.gfx, revisions, pending, frames, stamp - breach_start)
		if marks_usec < 0 or not b.hud.visible or not FX.HULL.late_watch:
			report.errors.append("lost HUD processing or late shader watch during " + phase)
			return
		if settled:
			return
		if phase == "combat" and i + 1 >= RECEIPT.FRAMES.combat:
			if report.splits.size() == 4:
				return
			if not tail:
				tail_deadline = stamp + 6_000_000
			elif stamp >= tail_deadline:
				return


static func sample(view: RID, gfx, before: Dictionary, phase: String, i: int, wall: float,
		pending: Array, events: Dictionary, marks: int, cpu := {}) -> Dictionary:
	var pipes := pipelines()
	var changes := {}
	for key in pipes:
		changes[key] = pipes[key] - before[key]
	var fx: Dictionary = gfx.prof_take()
	var setup := RenderingServer.get_frame_setup_time_cpu()   # this frame's; render_cpu_ms comes two frames late
	var flushed: int = fx.get("setup_other", 0) + fx.get("setup_lights", 0) + fx.get("setup_freed", 0)
	return {"phase": phase, "frame": i, "engine_frame": Engine.get_process_frames(), "wall_ms": wall,
		"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"render_cpu_ms": RenderingServer.viewport_get_measured_render_time_cpu(view),
		"frame_setup_ms": setup, "true_setup_ms": setup + flushed / 1000.0,
		"gpu_ms": RenderingServer.viewport_get_measured_render_time_gpu(view),
		"draws": RenderingServer.viewport_get_render_info(view, 0, 2),
		"shadow_draws": RenderingServer.viewport_get_render_info(view, 1, 2),
		"primitives": RenderingServer.viewport_get_render_info(view, 0, 1),
		"shadow_primitives": RenderingServer.viewport_get_render_info(view, 1, 1),
		"vram_bytes": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"active_lights": gfx.active_lights(), "shadow_lights": gfx.shadowed_lights(), "light_moves": gfx.light_moves_take(),
		"marks_and_plates_usec": marks, "fx_usec": fx, "cpu_usec": cpu, "pipelines": pipes, "pipeline_delta": changes,
		"late_count": gfx.late_shader_count(), "damage_pending": pending,
		"retired_fx": FX.retired_count(), "events": events}


static func teardown_static_caches() -> void:
	FX.drain_retired()
	SV.drain_build()
	STATIC_CACHES.clear_all()


func _teardown() -> void:
	# Sample immediately after tree exit, before the next process_frame reaper can erase the evidence.
	var workers := {"before_fx": FX.retired_count(), "before_build": SV.retired_build_count()}
	if b.gfx != null:
		workers.pending_damage = WORK.pending(b.gfx, b.gfx.ships.keys())
		workers.cut_jobs = b.gfx._death_cut_tasks.size()
		workers.shield_jobs = b.gfx._shield_jobs.size()
		workers.scrap_jobs = b.gfx._scrap_tasks.size()
	var start := Time.get_ticks_msec()
	for hook: Array in hooks:
		hook[0].disconnect(hook[1])
	root.remove_child(b)
	workers.after_exit_fx = FX.retired_count()
	workers.after_exit_build = SV.retired_build_count()
	collect_errors(report, b)
	b.free()
	await process_frame
	await process_frame
	workers.delayed_fx = FX.retired_count()
	workers.delayed_build = SV.retired_build_count()
	teardown_static_caches()
	await process_frame
	workers.final_fx = FX.retired_count()
	workers.final_build = SV.retired_build_count()
	workers.remaining = workers.final_fx + workers.final_build
	workers.elapsed_ms = Time.get_ticks_msec() - start
	report.workers = workers
	print("[perf24] teardown ", workers)
