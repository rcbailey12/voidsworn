extends SceneTree
## Refs #3080 (Artoo on PR 3093; Board Dec 9 addendum). What the player feels when two different dense hulls are wounded
## in the same battle and then cut on death: both installed hulls side by side on one fx, in a game window (Forward+,
## vsync off), both hit on the same frame.
## Phases: cold (the session's first wound on each hull: stand-ins and grids built), then warm twice (another section
## each time), then a fresh death cut per hull. Per phase: each ship's time from the hit to its rebuilt wound on screen
## (the apply has run and no rebuild is pending); then, separately, the worst wall frame, worst main-thread work frame
## (per-frame _process bracketed by priority -100000/+100000 plus the hit frame's sync/death call, with no 1-second
## monitor lag), the hit frame itself (its clock starts before the sync/death calls), frames over 12.5 ms (RULEBOOK
## section 0 frame gate), frames over 33.3 ms and the mean frame, from the trigger until finished plus 0.5 s. Prints
## per-hull totals at the end.
## Runs on a commit without the stand-in too (the PC job copies it onto the control side).
## Cloud smoke with two dense synthetic hulls: ... -- <out.json> synthetic 1024 640
##   godot --path godot --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync \
##     --script res://bench/destruct_proxy_frames.gd -- <out.json> <godot/gen> I15_11 V16_37
## VS_DESTRUCT_PROXY=0 turns the stand-in off on a commit that has it.

const GUARD := preload("res://tools/ci/check_guard.gd")
# loaded from beside this script, so the PC job can run it from its out folder on a commit without it
var CANON: GDScript
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")

const WAIT_MAX := 180.0   # seconds a phase may wait before it is recorded as not shown
const FRAME_GATE_MS := 12.5   # RULEBOOK section 0 / 3.9 frame gate
const PHASES := [["cold", "mid"], ["warm", "prow"], ["warm2", "eng"]]

var fx
var ships: Array = []   # [id, code, ship]
var frames_out := {}
var _proc_t0 := 0
var _last_proc_ms := 0.0


class _ProcHook extends Node:
	var cb: Callable

	func _process(_delta: float) -> void:
		if cb.is_valid():
			cb.call()


func _init() -> void:
	CANON = load((get_script() as Script).resource_path.replace("\\", "/").get_base_dir().path_join("destruct_canon.gd"))
	GUARD.arm(self, "destruct_proxy_frames", 1400.0)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("FRAMES usage: -- <out.json> <godot/gen> <code> <code>")
		quit(2)
		return
	var out_path := str(args[0])
	var gen := str(args[1]).replace("\\", "/")
	var codes: Array = args.slice(2) if args.size() > 2 else ["I15_11", "V16_37"]
	if not _setup(gen, codes):
		quit(1)
		return
	# settle: shaders, first draws, the initial sync's work
	for i in 240:
		await process_frame
	var base := await _window(90)
	var phases: Array = []
	var ok := true
	for ph in PHASES:
		var r := await _phase(str(ph[0]), str(ph[1]))
		phases.append(r)
		if not bool(r["shown"]):
			ok = false
	var death_cuts: Array = []
	for e in ships:
		var dr := await _death_phase(e)
		death_cuts.append(dr)
		if not bool(dr["done"]):
			ok = false
	var per_hull := _summarize_hulls(phases, death_cuts)
	for code in per_hull:
		var h: Dictionary = per_hull[code]
		print("FRAMES HULL %s total_rebuild_ms=%.0f cold_rebuild_ms=%.0f worst_main_rebuild_ms=%.1f worst_main_cut_ms=%.1f worst_main_ms=%.1f worst_frame_ms=%.1f frames_over_12_5ms=%d main_frames_over_12_5ms=%d cut_ms=%.0f" % [
			code, float(h["total_rebuild_ms"]), float(h["cold_rebuild_ms"]), float(h["worst_main_rebuild_ms"]),
			float(h["worst_main_cut_ms"]), float(h["worst_main_ms"]), float(h["worst_frame_ms"]),
			int(h["frames_over_12_5ms"]), int(h["main_frames_over_12_5ms"]), float(h["cut_ms"])])
	var env := OS.get_environment("VS_DESTRUCT_PROXY")
	var out := {"stand_in_env": env if env != "" else "default", "codes": codes, "renderer": RenderingServer.get_current_rendering_method(),
		"display": DisplayServer.get_name(), "cores": OS.get_processor_count(), "frame_gate_ms": FRAME_GATE_MS,
		"baseline": base, "phases": phases, "death_cuts": death_cuts, "per_hull": per_hull}
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out, " ", true))
		f.close()
	print("FRAMES baseline worst=%.1f ms main_worst=%.1f ms mean=%.1f ms over12.5=%d" % [
		float(base["worst_ms"]), float(base["worst_main_ms"]), float(base["mean_ms"]), int(base["frames_over_12_5ms"])])
	print("FRAMES PASS" if ok and f != null else "FRAMES INCOMPLETE")
	quit(0 if ok and f != null else 1)


func _setup(gen: String, codes: Array) -> bool:
	var world := Node3D.new()
	root.add_child(world)
	var hook_start := _ProcHook.new()
	hook_start.process_priority = -100000
	hook_start.cb = func() -> void: _proc_t0 = Time.get_ticks_usec()
	root.add_child(hook_start)
	var hook_end := _ProcHook.new()
	hook_end.process_priority = 100000
	hook_end.cb = func() -> void: _last_proc_ms = (Time.get_ticks_usec() - _proc_t0) / 1000.0 if _proc_t0 > 0 else 0.0
	root.add_child(hook_end)
	var cam := Camera3D.new()
	world.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	world.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.01, 0.01, 0.02)
	env.environment.ambient_light_color = Color(0.2, 0.2, 0.25)
	world.add_child(env)
	var man := {}
	if gen != "synthetic":
		SV.manifest_path = gen.path_join("manifest.json")
		man = SV.manifest().get("ships", {})
	fx = FX.new()
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "max", "seed": 20261206, "shake": 0.0})
	var span := 0.0
	for k in codes.size():
		var code := str(codes[k])
		if gen == "synthetic":
			# cloud smoke: two dense synthetic hulls of different sizes (codes are their segment counts)
			var made: Array = CANON.synthetic_ship(world, int(code), true, true, "ithar", fx, "S%d" % k, Vector3((k - (codes.size() - 1) * 0.5) * 30.0, 0, 0))
			ships.append(["S%d" % k, "synthetic_" + code, made[1]])
			span = maxf(span, absf((k - (codes.size() - 1) * 0.5) * 30.0) + made[1].hull.L * 0.6)
			fx.sync_ship("S%d" % k, _state(100, 100, 100))
			continue
		if not CANON.REAL.has(code):
			printerr("FRAMES unknown hull ", code)
			return false
		var path := gen.path_join("ships/%s.scn" % code)
		if not man.has(code) or not ResourceLoader.exists(path, "PackedScene"):
			printerr("FRAMES missing A4 scene: ", path)
			return false
		man[code]["res"] = path
		var row: Array = CANON.REAL[code]
		var id := "S%d" % k
		var sv := SV.new()
		world.add_child(sv)
		seed(2070 + k)
		var pos := Vector3((k - (codes.size() - 1) * 0.5) * 14.0, 0, 0)
		sv.setup({"id": id, "code": code, "fac": row[0], "cls": row[1], "facing": 0, "hp": 100, "maxHp": 100, "size": 1.0}, pos, true)
		if not sv.a4:
			printerr("FRAMES did not load the A4 hull: ", code)
			return false
		fx.add_ship(id, sv, {"faction": row[0], "cls": row[1], "code": code, "size": 1.0, "shielded": false})
		var s = fx.ship(id)
		span = maxf(span, absf(pos.x) + s.hull.L * 0.6)
		ships.append([id, code, s])
		fx.sync_ship(id, _state(100, 100, 100))
	cam.position = Vector3(0, span * 0.9, span * 1.6)
	cam.look_at(Vector3.ZERO)
	return true


static func _state(eng: int, mid: int, prow: int) -> Dictionary:
	var hp := (eng + mid + prow) / 3.0
	return {"hp": hp, "maxHp": 100.0, "burning": false, "sh": [0, 0, 0, 0],
		"sec": {"eng": {"hp": eng, "max": 100}, "mid": {"hp": mid, "max": 100}, "prow": {"hp": prow, "max": 100}}}


var _hp := {"eng": 100, "mid": 100, "prow": 100}


# Hit every ship on the same frame (the named section to 10%), then time each one's wound to the screen.
func _phase(name: String, section: String) -> Dictionary:
	_hp[section] = 10
	var before := {}
	var h_worst := {}
	var h_worst_main := {}
	var h_over12 := {}
	var h_main_over12 := {}
	for e in ships:
		before[e[0]] = (e[2].mark_ms as Array).size()
		h_worst[e[1]] = 0.0
		h_worst_main[e[1]] = 0.0
		h_over12[e[1]] = 0
		h_main_over12[e[1]] = 0
	# the hit lands at the start of a frame, and that frame's clock starts before the sync calls, so the hit's own
	# main-thread cost is in the first frame sample (Artoo, PR 3093)
	await process_frame
	var t0 := Time.get_ticks_usec()
	var last := t0
	for e in ships:
		fx.sync_ship(e[0], _state(_hp["eng"], _hp["mid"], _hp["prow"]))
	var hit_call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var shown := {}
	var worst := 0.0
	var worst_main := 0.0
	var hit_frame_ms := -1.0
	var hit_main_ms := -1.0
	var over := 0
	var over_12 := 0
	var main_over_12 := 0
	var n := 0
	var sum := 0.0
	var done_at := -1
	while true:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		var proc_ms := _last_proc_ms
		var main_ms := proc_ms + hit_call_ms if hit_frame_ms < 0.0 else proc_ms
		worst = maxf(worst, dt)
		worst_main = maxf(worst_main, main_ms)
		if hit_frame_ms < 0.0:
			hit_frame_ms = dt
			hit_main_ms = main_ms
		over += 1 if dt > 33.3 else 0
		over_12 += 1 if dt > FRAME_GATE_MS else 0
		main_over_12 += 1 if main_ms > FRAME_GATE_MS else 0
		sum += dt
		n += 1
		for e in ships:
			var id: String = e[0]
			var code: String = e[1]
			var s = e[2]
			if not shown.has(id):
				h_worst[code] = maxf(float(h_worst[code]), dt)
				h_worst_main[code] = maxf(float(h_worst_main[code]), main_ms)
				if dt > FRAME_GATE_MS:
					h_over12[code] = int(h_over12[code]) + 1
				if main_ms > FRAME_GATE_MS:
					h_main_over12[code] = int(h_main_over12[code]) + 1
				if (s.mark_ms as Array).size() > int(before[id]) and not s.damage_pending() and not s._dmg_dirty:
					shown[id] = (now - t0) / 1000.0
		if done_at < 0 and shown.size() == ships.size():
			done_at = now
		if done_at >= 0 and now - done_at > 500000:
			break
		if (now - t0) / 1e6 > WAIT_MAX:
			break
	var vis := {}
	var rebuilds := {}
	for e in ships:
		var code: String = e[1]
		vis[code] = shown.get(e[0], -1.0)
		var mm: Array = e[2].mark_ms
		var slice: Array = mm.slice(int(before[e[0]]))
		var rsum := 0.0
		for v in slice:
			if v is Array and (v as Array).size() >= 2:
				var wm := float((v as Array)[1])
				if wm >= 0.0:
					rsum += wm
			elif v is int or v is float:
				rsum += float(v)
		rebuilds[code] = rsum
		print("FRAMES %s %s visible=%.0f ms rebuild_ms=%.0f worst_main=%.1f ms over12.5=%d main_over12.5=%d rebuilds=%s" % [
			name, code, float(vis[code]), rsum, float(h_worst_main[code]), int(h_over12[code]), int(h_main_over12[code]), str(slice)])
	var r := {"phase": name, "section": section, "visible_ms": vis, "rebuild_ms": rebuilds,
		"hull_worst_ms": h_worst, "hull_worst_main_ms": h_worst_main,
		"hull_over_12_5ms": h_over12, "hull_main_over_12_5ms": h_main_over12,
		"worst_ms": worst, "worst_main_ms": worst_main, "hit_frame_ms": hit_frame_ms, "hit_main_ms": hit_main_ms,
		"hit_call_ms": hit_call_ms, "frames_over_12_5ms": over_12, "main_frames_over_12_5ms": main_over_12,
		"frames_over_33ms": over, "frames": n, "mean_ms": sum / maxf(n, 1), "shown": shown.size() == ships.size()}
	print("FRAMES %s worst=%.1f ms worst_main=%.1f ms hit_frame=%.1f ms (sync calls %.1f ms) over12.5=%d main_over12.5=%d over33=%d frames=%d mean=%.1f ms" % [
		name, worst, worst_main, hit_frame_ms, hit_call_ms, over_12, main_over_12, over, n, r["mean_ms"]])
	return r


# Kill one wounded ship (discarding any stale pre-wound cover cut first), starting the frame clock before fx.death(),
# and sample frames until the ship breaks into wreck pieces on screen plus 0.5 s.
func _death_phase(e: Array) -> Dictionary:
	var id: String = e[0]
	var code: String = e[1]
	var s = e[2]
	fx.discard_ship_cut(s)
	await process_frame
	var t0 := Time.get_ticks_usec()
	var last := t0
	fx.death(id, "blast")
	var cut_call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	var worst_main := 0.0
	var hit_frame_ms := -1.0
	var hit_main_ms := -1.0
	var over_12 := 0
	var main_over_12 := 0
	var over_33 := 0
	var n := 0
	var sum := 0.0
	var cut_ms := -1.0
	var done_at := -1
	while true:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		var proc_ms := _last_proc_ms
		var main_ms := proc_ms + cut_call_ms if hit_frame_ms < 0.0 else proc_ms
		worst = maxf(worst, dt)
		worst_main = maxf(worst_main, main_ms)
		if hit_frame_ms < 0.0:
			hit_frame_ms = dt
			hit_main_ms = main_ms
		over_12 += 1 if dt > FRAME_GATE_MS else 0
		main_over_12 += 1 if main_ms > FRAME_GATE_MS else 0
		over_33 += 1 if dt > 33.3 else 0
		sum += dt
		n += 1
		if done_at < 0 and s.has_meta("death_hidden"):
			done_at = now
			cut_ms = (now - t0) / 1000.0
		if done_at >= 0 and now - done_at > 500000:
			break
		if (now - t0) / 1e6 > WAIT_MAX:
			break
	var r := {"code": code, "cut_ms": cut_ms, "worst_ms": worst, "worst_main_ms": worst_main,
		"hit_frame_ms": hit_frame_ms, "hit_main_ms": hit_main_ms, "cut_call_ms": cut_call_ms,
		"frames_over_12_5ms": over_12, "main_frames_over_12_5ms": main_over_12, "frames_over_33ms": over_33,
		"frames": n, "mean_ms": sum / maxf(n, 1), "done": done_at >= 0}
	print("FRAMES death %s cut=%.0f ms worst=%.1f ms worst_main=%.1f ms hit_frame=%.1f ms (death call %.1f ms) over12.5=%d main_over12.5=%d over33=%d frames=%d mean=%.1f ms" % [
		code, cut_ms, worst, worst_main, hit_frame_ms, cut_call_ms, over_12, main_over_12, over_33, n, r["mean_ms"]])
	return r


func _summarize_hulls(phases: Array, death_cuts: Array) -> Dictionary:
	var out := {}
	for e in ships:
		var code: String = e[1]
		var total_rebuild := 0.0
		var cold_rebuild := -1.0
		var worst_frame_r := 0.0
		var worst_main_r := 0.0
		var over12_r := 0
		var main_over12_r := 0
		for p: Dictionary in phases:
			var vis_d: Dictionary = p.get("visible_ms", {})
			var v := float(vis_d.get(code, -1.0))
			if v >= 0.0:
				total_rebuild += v
				if str(p.get("phase", "")) == "cold":
					cold_rebuild = v
			worst_frame_r = maxf(worst_frame_r, float((p.get("hull_worst_ms", {}) as Dictionary).get(code, 0.0)))
			worst_main_r = maxf(worst_main_r, float((p.get("hull_worst_main_ms", {}) as Dictionary).get(code, 0.0)))
			over12_r += int((p.get("hull_over_12_5ms", {}) as Dictionary).get(code, 0))
			main_over12_r += int((p.get("hull_main_over_12_5ms", {}) as Dictionary).get(code, 0))
		var cut_ms := -1.0
		var worst_frame_c := 0.0
		var worst_main_c := 0.0
		var over12_c := 0
		var main_over12_c := 0
		for dc: Dictionary in death_cuts:
			if str(dc.get("code", "")) == code:
				cut_ms = float(dc.get("cut_ms", -1.0))
				worst_frame_c = float(dc.get("worst_ms", 0.0))
				worst_main_c = float(dc.get("worst_main_ms", 0.0))
				over12_c = int(dc.get("frames_over_12_5ms", 0))
				main_over12_c = int(dc.get("main_frames_over_12_5ms", 0))
		out[code] = {
			"total_rebuild_ms": total_rebuild,
			"cold_rebuild_ms": cold_rebuild,
			"cut_ms": cut_ms,
			"worst_frame_rebuild_ms": worst_frame_r,
			"worst_frame_cut_ms": worst_frame_c,
			"worst_frame_ms": maxf(worst_frame_r, worst_frame_c),
			"worst_main_rebuild_ms": worst_main_r,
			"worst_main_cut_ms": worst_main_c,
			"worst_main_ms": maxf(worst_main_r, worst_main_c),
			"frames_over_12_5ms_rebuild": over12_r,
			"frames_over_12_5ms_cut": over12_c,
			"frames_over_12_5ms": over12_r + over12_c,
			"main_frames_over_12_5ms_rebuild": main_over12_r,
			"main_frames_over_12_5ms_cut": main_over12_c,
			"main_frames_over_12_5ms": main_over12_r + main_over12_c,
		}
	return out


func _window(count: int) -> Dictionary:
	var worst := 0.0
	var worst_main := 0.0
	var over_12 := 0
	var main_over_12 := 0
	var sum := 0.0
	var last := Time.get_ticks_usec()
	for i in count:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		var proc_ms := _last_proc_ms
		worst = maxf(worst, dt)
		worst_main = maxf(worst_main, proc_ms)
		over_12 += 1 if dt > FRAME_GATE_MS else 0
		main_over_12 += 1 if proc_ms > FRAME_GATE_MS else 0
		sum += dt
	return {"worst_ms": worst, "worst_main_ms": worst_main, "frames_over_12_5ms": over_12,
		"main_frames_over_12_5ms": main_over_12, "mean_ms": sum / count}
