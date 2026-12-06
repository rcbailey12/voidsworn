extends SceneTree
## Refs #3080 (Artoo on PR 3093). What the player feels when two different dense hulls are wounded in the same battle:
## both installed hulls side by side on one fx, in a game window (Forward+, vsync off), both hit on the same frame.
## Phases: cold (the session's first wound on each hull: stand-ins and grids built), then warm twice (another section
## each time). Per phase: each ship's time from the hit to its rebuilt wound on screen (the apply has run and no rebuild
## is pending); then, separately, the worst frame, the hit frame itself (its clock starts before the sync calls), frames over
## 33 ms and the mean frame, from the hit until both are on screen plus 0.5 s.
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

const WAIT_MAX := 180.0   # seconds a phase may wait for both wounds before it is recorded as not shown
const PHASES := [["cold", "mid"], ["warm", "prow"], ["warm2", "eng"]]

var fx
var ships: Array = []   # [id, code, ship]
var frames_out := {}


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
	var env := OS.get_environment("VS_DESTRUCT_PROXY")
	var out := {"stand_in_env": env if env != "" else "default", "codes": codes, "renderer": RenderingServer.get_current_rendering_method(),
		"display": DisplayServer.get_name(), "cores": OS.get_processor_count(), "baseline": base, "phases": phases}
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out, " ", true))
		f.close()
	print("FRAMES baseline worst=%.1f ms mean=%.1f ms" % [base["worst_ms"], base["mean_ms"]])
	print("FRAMES PASS" if ok and f != null else "FRAMES INCOMPLETE")
	quit(0 if ok and f != null else 1)


func _setup(gen: String, codes: Array) -> bool:
	var world := Node3D.new()
	root.add_child(world)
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
	for e in ships:
		before[e[0]] = (e[2].mark_ms as Array).size()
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
	var hit_frame_ms := -1.0
	var over := 0
	var n := 0
	var sum := 0.0
	var done_at := -1
	while true:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		worst = maxf(worst, dt)
		if hit_frame_ms < 0.0:
			hit_frame_ms = dt
		over += 1 if dt > 33.3 else 0
		sum += dt
		n += 1
		for e in ships:
			var s = e[2]
			if not shown.has(e[0]) and (s.mark_ms as Array).size() > int(before[e[0]]) and not s.damage_pending() and not s._dmg_dirty:
				shown[e[0]] = (now - t0) / 1000.0
		if done_at < 0 and shown.size() == ships.size():
			done_at = now
		if done_at >= 0 and now - done_at > 500000:
			break
		if (now - t0) / 1e6 > WAIT_MAX:
			break
	var vis := {}
	for e in ships:
		vis[e[1]] = shown.get(e[0], -1.0)
		var mm: Array = e[2].mark_ms
		print("FRAMES %s %s visible=%.0f ms rebuilds=%s" % [name, e[1], float(vis[e[1]]), str(mm.slice(int(before[e[0]])))])
	var r := {"phase": name, "section": section, "visible_ms": vis, "worst_ms": worst, "hit_frame_ms": hit_frame_ms,
		"hit_call_ms": hit_call_ms, "frames_over_33ms": over, "frames": n, "mean_ms": sum / maxf(n, 1), "shown": shown.size() == ships.size()}
	print("FRAMES %s worst=%.1f ms hit_frame=%.1f ms (sync calls %.1f ms) over33=%d frames=%d mean=%.1f ms" % [name, worst,
		hit_frame_ms, hit_call_ms, over, n, r["mean_ms"]])
	return r


func _window(count: int) -> Dictionary:
	var worst := 0.0
	var sum := 0.0
	var last := Time.get_ticks_usec()
	for i in count:
		await process_frame
		var now := Time.get_ticks_usec()
		var dt := (now - last) / 1000.0
		last = now
		worst = maxf(worst, dt)
		sum += dt
	return {"worst_ms": worst, "mean_ms": sum / count}
