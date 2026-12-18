extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3065 run 4 (Neon look r3 on PR 3092): does a pilot ship's trim relief survive its breakup? Loads one pilot export the
# way trim_death_shot.gd does (look.gd, the game's own big death, strain story) and measures the trim's normal relief on the
# intact hull, then on the wreck chunks at +2.0 s (Neon's frame 3), at the cam 26 framing.
# Relief, at one moment: only the trim surfaces are drawn (every other mesh, particle and effect light is hidden for the
# shot), once as the game draws them and once with every trim tilt slot set to 0 (tm_d1, tm_d2, tm_scuff, tm_rivet, tm_chip
# normal strength). Relief = sum |on - off| / sum on, over the drawn trim pixels (luma), so a darker or sooted chunk is not
# counted as flatter. The noise floor is the same on frame drawn twice. Also logged per surface: the tilt scale the shader
# applies (trim_mask_material.tilt_scale), intact against wreck.
# Only confirmed wreck trim surfaces (wreck_part_space) count at the wreck moment. The verdict is INCONCLUSIVE when either
# moment's tilt signal is at the noise floor (on/on difference) or under MIN_SIGNAL, never a PASS.
# Writes <out>/<code>_relief.json (verdict PASS, FAIL or INCONCLUSIVE; "ok" only on PASS) and the stamped on/off frames.
# Needs a window and a GPU (the PC, or lavapipe in a cloud thread). With no --pilot it says SKIP and exits 0.
#   godot --path godot --script res://render/test/trim_relief_probe.gd -- --pilot <folder> --code V16_37 --out <folder>
#       [--faction voidsworn] [--size 1280x720] [--dist 26] [--at 2.0]
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const HULL = preload("res://fx/fx_hull.gd")
const LOOK = preload("res://render/look.gd")
const TM = preload("res://render/trim_mask_material.gd")
const BA = preload("res://render/build_assets.gd")

const SLOTS := ["tm_d1", "tm_d2", "tm_scuff", "tm_rivet", "tm_chip"]
const MIN_SHARE := 0.5   # Neon r3 / the run 4 brief: wreck chunks under half the intact hull's relief fail
const MIN_SIGNAL := 0.25 # mean |on - off| luma (0..255) below this is under what an 8-bit frame can show: inconclusive

var args := {}
var key: DirectionalLight3D
var fill: DirectionalLight3D
var hide_mat: ShaderMaterial


func _init() -> void:
	GUARD.arm(self, "trim_relief_probe", 2400.0)
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			args[a[i].substr(2)] = a[i + 1]
			i += 1
		i += 1
	if not args.has("pilot"):
		print("trim_relief_probe: SKIP (give --pilot <export folder>)")
		quit(0)
		return
	_run.call_deferred()


func _load(folder: String, code: String, faction: String) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if BA.append_ship_glb(doc, folder.path_join(code + ".glb"), st) != OK:
		push_error("trim_relief_probe: glb not read in " + folder)
		return null
	var ship := doc.generate_scene(st) as Node3D
	print("trim_relief_probe: %d pilot surfaces in %s" % [TM.prepare(ship, folder), folder])
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for si in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(si)
			if src != null:
				m.set_surface_override_material(si, LOOK.hull(src, faction, true))
	return ship


# Every worker job (the ship's death cut, hull damage rebuilds) finished before the effect clock moves, as the look bench's
# _settle does. Without it a fast PC reached the death before the precomputed cut was ready, so no wreck piece carried
# the trim at +2.0 s (TRIM3065R4 on e939a111: I15_11 surfaces_wreck 0); a slow cloud renderer hid that by its long frames.
# Returns {"waited_ms": int, "timed_out": bool, "hull": String, "task": int} so a stuck worker stops the probe at once
# instead of timing out again on every frame step (Artoo on PR 3092, b8aad59b).
func _settle(fx) -> Dictionary:
	var waited := 0
	for id in fx.ships:
		var sh = fx.ships[id]
		var tasks := []
		if int(sh._dmg_task) >= 0:
			tasks.append(int(sh._dmg_task))
		if sh.has_meta("cut_task"):
			tasks.append(int(sh.get_meta("cut_task")))
		for task in tasks:
			var t0 := Time.get_ticks_msec()
			while not WorkerThreadPool.is_task_completed(task):
				OS.delay_usec(300)
				if Time.get_ticks_msec() - t0 > 120000:
					waited += Time.get_ticks_msec() - t0
					push_error("trim_relief_probe: %s worker job %d still running after 120 s" % [str(id), int(task)])
					return {"waited_ms": waited, "timed_out": true, "hull": str(id), "task": int(task)}
			waited += Time.get_ticks_msec() - t0
	return {"waited_ms": waited, "timed_out": false, "hull": "", "task": -1}


func _write_report(out: String, code: String, rep: Dictionary) -> bool:
	var path := out.path_join(code + "_relief.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("trim_relief_probe: could not write " + path)
		return false
	f.store_string(JSON.stringify(rep, " "))
	f.close()
	return true


static func _is_trim(mat: Material) -> bool:
	return mat is ShaderMaterial and (mat as ShaderMaterial).shader != null and (mat as ShaderMaterial).shader.code.contains("vec3 tm_dye(")


func _luma(c: Color) -> float:
	return 0.2126 * c.r8 + 0.7152 * c.g8 + 0.0722 * c.b8


func _shot() -> Image:
	for k in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _tilt(mats: Array, on: bool) -> void:
	for e in mats:
		var m: ShaderMaterial = e[0]
		var saved: Dictionary = e[1]
		for s in SLOTS:
			var v: Vector4 = saved[s]
			m.set_shader_parameter(s, v if on else Vector4(v.x, v.y, 0.0, v.w))


# One moment: draw only the trim surfaces, with and without their tilt, and compare.
# only: "hull" draws the intact hull's trim surfaces, "wreck" only trim surfaces confirmed as wreck pieces (wreck_part_space);
# every other trim surface is hidden for the shot like any other mesh (Artoo on PR 3092, 27d80173: no pooling)
func _measure(world: Node, label: String, out: String, code: String, only: String) -> Dictionary:
	var hidden := []
	var overrides := []
	var mats := []
	var seen := {}
	var scales := {"hull": [], "wreck": []}
	var skipped_trim := 0   # trim surfaces of the other kind left out of this moment (a hull still drawn at the wreck moment)
	for n in world.find_children("*", "", true, false):
		if n is Light3D and n != key and n != fill and (n as Light3D).visible:
			(n as Light3D).visible = false
			hidden.append(n)
		elif n is GeometryInstance3D and not (n is MeshInstance3D) and (n as GeometryInstance3D).visible:
			(n as GeometryInstance3D).visible = false
			hidden.append(n)
	for mi in world.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if not m.is_visible_in_tree():
			continue
		var any := false
		for si in (m.mesh.get_surface_count() if m.mesh != null else 0):
			var mat := m.get_active_material(si)
			var keep := _is_trim(mat)
			if keep:
				var is_wreck: bool = (mat as ShaderMaterial).get_shader_parameter("wreck_part_space") == true
				keep = is_wreck == (only == "wreck")
			if _is_trim(mat) and not keep:
				skipped_trim += 1
			if keep:
				any = true
				var sm := mat as ShaderMaterial
				if not seen.has(sm):
					seen[sm] = true
					var saved := {}
					for s in SLOTS:
						var v = sm.get_shader_parameter(s)
						if v == null:
							v = RenderingServer.shader_get_parameter_default(sm.shader.get_rid(), s)
						saved[s] = v if v is Vector4 else Vector4(-1.0, 1.0, 0.0, 0.0)
					mats.append([sm, saved])
				var wreck: bool = sm.get_shader_parameter("wreck_part_space") == true
				scales["wreck" if wreck else "hull"].append(TM.tilt_scale(m, sm))
			else:
				overrides.append([m, si, m.get_surface_override_material(si)])
				m.set_surface_override_material(si, hide_mat)
		if not any:
			m.visible = false
			hidden.append(m)
	# freeze the scene for the three shots: wreck pieces drift and spin on the frame clock, and the comparison is per pixel
	var mode := world.process_mode
	world.process_mode = Node.PROCESS_MODE_DISABLED
	_tilt(mats, true)
	var on: Image = await _shot()
	var on2: Image = await _shot()
	_tilt(mats, false)
	var off: Image = await _shot()
	_tilt(mats, true)
	world.process_mode = mode
	for h in hidden:
		h.visible = true
	for o in overrides:
		(o[0] as MeshInstance3D).set_surface_override_material(o[1], o[2])
	var bgl := _luma(on.get_pixel(0, 0))   # the background as drawn (tonemapped), not the environment's linear colour
	var sum_d := 0.0
	var sum_n := 0.0
	var sum_on := 0.0
	var px := 0
	for y in on.get_height():
		for x in on.get_width():
			var c := on.get_pixel(x, y)
			var l := _luma(c)
			if absf(l - bgl) < 3.0 and absf(_luma(off.get_pixel(x, y)) - bgl) < 3.0:
				continue
			px += 1
			sum_on += l
			sum_d += absf(l - _luma(off.get_pixel(x, y)))
			sum_n += absf(l - _luma(on2.get_pixel(x, y)))
	var mean := func(a: Array) -> float:
		var t := 0.0
		for v in a:
			t += float(v)
		return t / maxf(a.size(), 1)
	var r := {"pixels": px, "trim_materials": mats.size(), "relief": sum_d / maxf(sum_on, 1.0), "noise": sum_n / maxf(sum_on, 1.0),
		"mean_abs_luma": sum_d / maxf(px, 1), "tilt_scale_hull": mean.call(scales["hull"]), "tilt_scale_wreck": mean.call(scales["wreck"]),
		"surfaces_hull": scales["hull"].size(), "surfaces_wreck": scales["wreck"].size(), "trim_left_out": skipped_trim}
	# a tilt signal at the noise floor proves nothing either way: the moment is inconclusive (Artoo, PR 3092)
	r["signal_ok"] = float(r["relief"]) > 3.0 * float(r["noise"]) and float(r["mean_abs_luma"]) >= MIN_SIGNAL and px > 0
	var stage: String = load("res://tools/picture_provenance.gd").capture_stage()
	var err_on: Error = load("res://tools/picture_provenance.gd").save_png(on, out.path_join("%s_relief_%s_on.png" % [code, label]), stage)
	var err_off: Error = load("res://tools/picture_provenance.gd").save_png(off, out.path_join("%s_relief_%s_off.png" % [code, label]), stage)
	r["saves_ok"] = err_on == OK and err_off == OK
	if not bool(r["saves_ok"]):
		push_error("trim_relief_probe: %s %s frame save failed (on=%d off=%d)" % [code, label, int(err_on), int(err_off)])
	print("trim_relief_probe: %s %s %s" % [code, label, JSON.stringify(r)])
	return r


func _run() -> void:
	var size := str(args.get("size", "1280x720")).split("x")
	root.size = Vector2i(int(size[0]), int(size[1]))
	var code := str(args.get("code", "V16_37"))
	var faction := str(args.get("faction", "ithar" if code.begins_with("I") else "voidsworn"))
	var out := str(args.get("out", "user://trim_relief_probe"))
	var dist := float(args.get("dist", "26"))
	var at := float(args.get("at", "2.0"))
	DirAccess.make_dir_recursive_absolute(out)
	hide_mat = ShaderMaterial.new()
	hide_mat.shader = Shader.new()
	hide_mat.shader.code = "shader_type spatial;\nvoid fragment() { discard; }\n"
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.background_mode = Environment.BG_COLOR
	we.environment.background_color = Color(0.01, 0.012, 0.02)
	key = DirectionalLight3D.new()
	fill = DirectionalLight3D.new()
	world.add_child(we)
	world.add_child(key)
	world.add_child(fill)
	LOOK.apply(we.environment, key, fill, {"quality": "high"})
	# no glow or fog: the shot compares one surface with and without its tilt, so nothing may bleed between pixels
	we.environment.glow_enabled = false
	we.environment.fog_enabled = false
	we.environment.volumetric_fog_enabled = false
	we.environment.ssao_enabled = false
	we.environment.ssil_enabled = false
	we.environment.ssr_enabled = false
	var ship := _load(str(args["pilot"]), code, faction)
	if ship == null:
		quit(1)
		return
	HULL.separate_imported_rooms(ship)
	var holder := ROOT.hold(world, ship, -1.0, -1.0)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	fx.add_ship("p", holder, {"faction": faction, "cls": "Cruiser", "size": 0.8})
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	var centre: Vector3 = holder.global_position
	var b := 0.98
	var yaw := -PI / 2.0 + 0.35
	cam.look_at_from_position(centre + Vector3(cos(yaw) * sin(b), cos(b), -sin(yaw) * sin(b)) * dist, centre, Vector3.UP)
	for k in 6:
		await process_frame
	# let the arrival cut start (fx.add_ship schedules it 0.1 s on the effect clock) and finish before the ship dies, the way
	# a battle or the look bench has it ready
	var settle_ms := 0
	var timed_out := {}
	for k in 30:
		var st := _settle(fx)
		settle_ms += int(st["waited_ms"])
		if bool(st["timed_out"]):
			timed_out = st
			break
		fx.step(1.0 / 60.0)
		if k % 10 == 9:
			await process_frame
	if timed_out.is_empty():
		var st := _settle(fx)
		settle_ms += int(st["waited_ms"])
		if bool(st["timed_out"]):
			timed_out = st
	if not timed_out.is_empty():
		var rep_to := {"code": code, "issue": 3065, "renderer": RenderingServer.get_video_adapter_name(), "at": at, "dist": dist,
			"verdict": "INCONCLUSIVE", "ok": false, "settle_ms": settle_ms, "timeout": timed_out,
			"note": "worker job timed out before intact shot; probe stopped to retain prior rows"}
		_write_report(out, code, rep_to)
		print("trim_relief_probe: %s INCONCLUSIVE (timeout on hull %s task %d)" % [code, str(timed_out["hull"]), int(timed_out["task"])])
		quit(1)
		return
	fx.step(1.0 / 60.0)
	await process_frame
	var intact: Dictionary = await _measure(world, "intact", out, code, "hull")
	fx.death("p", "big")
	var t := 0.0
	while t < at - 1e-4:
		var st := _settle(fx)
		settle_ms += int(st["waited_ms"])
		if bool(st["timed_out"]):
			timed_out = st
			break
		fx.step(1.0 / 60.0)
		t += 1.0 / 60.0
		if int(round(t * 60.0)) % 10 == 0:
			await process_frame
	if not timed_out.is_empty():
		var rep_to := {"code": code, "issue": 3065, "renderer": RenderingServer.get_video_adapter_name(), "at": at, "dist": dist,
			"intact": intact, "verdict": "INCONCLUSIVE", "ok": false, "settle_ms": settle_ms, "timeout": timed_out,
			"note": "worker job timed out during death step; probe stopped to retain prior rows"}
		_write_report(out, code, rep_to)
		print("trim_relief_probe: %s INCONCLUSIVE (timeout on hull %s task %d)" % [code, str(timed_out["hull"]), int(timed_out["task"])])
		quit(1)
		return
	var wreck: Dictionary = await _measure(world, "wreck_%.1fs" % at, out, code, "wreck")
	var share := float(wreck["relief"]) / maxf(float(intact["relief"]), 1e-6)
	var saves_ok := bool(intact.get("saves_ok", true)) and bool(wreck.get("saves_ok", true))
	var verdict := "INCONCLUSIVE"
	if not saves_ok:
		verdict = "INCONCLUSIVE"   # missing stamped evidence frames must not pass (Artoo on PR 3092, e939a111)
	elif int(wreck["surfaces_wreck"]) == 0:
		verdict = "FAIL"   # no wreck piece carries the trim at all
	elif int(wreck["pixels"]) == 0:
		verdict = "INCONCLUSIVE"   # tagged wreck pieces exist but none visible from this camera (Artoo on PR 3092, e939a111)
	elif bool(intact["signal_ok"]) and (bool(wreck["signal_ok"]) or share < MIN_SHARE):
		verdict = "PASS" if share >= MIN_SHARE else "FAIL"
	var ok := verdict == "PASS"
	var rep := {"code": code, "issue": 3065, "renderer": RenderingServer.get_video_adapter_name(), "at": at, "dist": dist,
		"intact": intact, "wreck": wreck, "wreck_share": share, "min_share": MIN_SHARE, "saves_ok": saves_ok, "verdict": verdict, "ok": ok, "settle_ms": settle_ms,
		"note": "pooled over the wreck trim surfaces in view (not per chunk); the native crops stay the deciding look"}
	if not _write_report(out, code, rep):
		quit(1)
		return
	print("trim_relief_probe: %s wreck relief %.4f vs intact %.4f (%.0f%%) %s" % [code, wreck["relief"], intact["relief"], share * 100.0, verdict])
	quit(0 if ok else 1)
