extends SceneTree
# Issue 1685 (R411, R407): frame cost of the faction idle motions at 20 real hulls, flag off against flag on, and the
# labelled per-faction sheets for Ryan's Pick Sheet. Needs a window and the built ship files, so the Board queues it solo:
#   set PC_GPU_MODE=solo, IDLE_OUT=<scratch folder>, then tools\pc\tmo.bat 900 <godot.exe> --path godot --script res://fx/test/idle_motion_probe.gd
# IDLE_MODE=fleet (default): four rounds off, on, off, on (alternating so a warm-up or drift cannot favour one side); each
#   round 90 warm-up frames, then 240 timed frames. Writes fleet.json (avg_ms, p99_ms, fx_cpu_p99_ms per round, the
#   mean cost of on over off, the draw call and sprite counts) and a fleet still per mode.
# IDLE_MODE=sheets: one 2x2 sheet per faction (four frames a second apart, close on the hull, the motion's name and the
#   faction's display name on it), saved with a .provenance.json sidecar. Each frame is 640x360, so a sheet is 1280x720.
# The flag is read when a ship is added, so this script flips VS_IDLE_MOTION between rounds. Output stays outside the checkout.
const FX := preload("res://fx/fx.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SV := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const PG := preload("res://render/placeholder_guard.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const PP := preload("res://tools/picture_provenance.gd")
const FACS := ["meridian", "sunward", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const SHOW := {"meridian": "Meridian Directorate (Navy)", "sunward": "Sunward Crusade", "hullbreakers": "Ashfall Hullbreakers",
	"glasswrights": "Glasswrights", "eclipse": "Eclipse", "chorus": "Chorus"}
const STEP := 1.0 / 60.0
const WARMUP_FRAMES := 90
const TIMED_FRAMES := 240
const ROUND_SEED := 1685
var vp: SubViewport
var world: Node3D
var cam: Camera3D
var fx
var out := ""


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _next_frame() -> void:
	if DisplayServer.get_name() == "headless":
		await process_frame
	else:
		await RenderingServer.frame_post_draw


static func _has_a4_hull(fac: String, cls: String) -> bool:
	var code := HT.code_for(fac, cls)
	return not code.is_empty() and SV.manifest().get("ships", {}).has(code)


# Reset RNG, FX clock, and any emitted ring-pool slots identically before each round so off1/off2 and on1/on2
# simulate the exact same deterministic interval without dropping warm GPU shaders.
func _reset_round() -> void:
	seed(ROUND_SEED)
	fx.reset_encounter()
	fx.now = 0.0
	fx.dt = 0.0
	fx.step_count = 0
	fx.rng.seed = ROUND_SEED
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var dead_slot := POOLS.pack(Vector4(0.0, 0.0, 0.0, 1e9), Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO)
	for k in fx.pools:
		if k == "plate":
			continue
		var p = fx.pools[k]
		if p.emitted > 0 or p.n_pending > 0:
			var count: int = mini(p.emitted, p.cap)
			var clear_buf: PackedFloat32Array = POOLS.repeat_f(dead_slot, count * p.vpp)
			RenderingServer.mesh_surface_update_attribute_region(p.rid, 0, 0, clear_buf.to_byte_array())
			p.head = 0
			p.start = 0
			p.n_pending = 0
			p.pending = PackedFloat32Array()
			p.emitted = 0


# Advance FX and every ShipView on the exact same fixed manual clock step (zero wall-clock delta drift).
func _step_sim(ships: Array, dt: float) -> void:
	fx.step(dt)
	for s in ships:
		if is_instance_valid(s.root):
			s.root._process(dt)


func _run() -> void:
	out = OS.get_environment("IDLE_OUT")
	if out == "":
		push_error("Set IDLE_OUT to a scratch folder")
		quit(1)
		return
	var custom_manifest := OS.get_environment("IDLE_MANIFEST")
	if not custom_manifest.is_empty():
		SV.manifest_path = custom_manifest
		SV._manifest = null
	DirAccess.make_dir_recursive_absolute(out)
	seed(ROUND_SEED)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	vp = SubViewport.new()
	var sheets := OS.get_environment("IDLE_MODE") == "sheets"
	vp.size = Vector2i(640, 360) if sheets else Vector2i(3840, 2160)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.025, 0.03, 0.045)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.5
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var light := DirectionalLight3D.new()
	light.light_energy = 2.2
	light.rotation_degrees = Vector3(-55, -30, 0)
	world.add_child(light)
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.current = true
	world.add_child(cam)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": ROUND_SEED})
	var ok: bool = (await _sheets()) if sheets else (await _fleet())
	OS.set_environment("VS_IDLE_MOTION", "")
	fx.release()
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	if not ok:
		quit(1 if PG.count > 0 else 2)
		return
	PG.finish(0)


# strict: a missing real hull ends the probe at once (exit 2). Not strict: return null so the fleet can try another class.
func _ship(sid: String, fac: String, cls: String, size: float, pos: Vector3, strict := true):
	var sv := SV.new()
	world.add_child(sv)
	sv.set_process(false)
	sv.setup({"id": sid, "fac": fac, "cls": cls, "facing": 0}, pos)
	if not sv.a4:
		world.remove_child(sv)
		sv.free()
		if strict:
			push_error("Real A4 hull missing: " + sid)
		return null
	# Keep ShipView motion strictly on the manual fx clock so sway, trims and lamps advance in lockstep.
	sv.set_process(false)
	sv.fx_clock = fx
	sv.bob_seed = float(posmod(hash("bob|" + sid), 10000)) / 1000.0
	sv._bob_time = float(fx.now)
	sv._idle_time = 0.0
	sv._motion_fx_step = fx.step_count
	sv.fx_engines = true
	sv.set_fallback_drive(0.0)
	fx.add_ship(sid, sv, {"faction": fac, "cls": cls, "size": size, "meshes": sv.meshes, "shielded": false})
	fx._later.clear()
	return fx.ship(sid)


func _clear(ships: Array) -> void:
	for s in ships:
		fx.remove_ship(s.id)
		s.root.queue_free()


func _round(on: bool, tag: String) -> Dictionary:
	OS.set_environment("VS_IDLE_MOTION", "1" if on else "0")
	_reset_round()
	var ships: Array = []
	var stand_ins: Array = []   # FRAMES3157 Dec 8: some factions have no Carrier (e.g. hegemony/deathless); pick their next real class
	for i in 20:
		var fac: String = FACS[i % FACS.size()]
		var cls := "Frigate" if i < 10 else ("Cruiser" if i < 16 else "Carrier")
		# Round-independent deterministic ID so ID-seeded lamp phases, sway seeds and jet RNG repeat across rounds.
		var sid := "fleet_%d" % i
		var pos := Vector3((i % 5 - 2) * 29, 0, (i / 5 - 1.5) * 24)
		var cands := [cls, "Battleship", "Tomb-ark", "Cruiser", "Frigate"] if cls == "Carrier" else [cls, "Cruiser", "Frigate"]
		var s = null
		for c in cands:
			# Check manifest before calling ShipView.setup so absent classes (hegemony|Carrier, deathless|Carrier)
			# never log placeholder errors or poison PlaceholderGuard.
			if not _has_a4_hull(fac, c):
				continue
			s = _ship(sid, fac, c, 0.55 if i < 10 else (0.8 if i < 16 else 1.0), pos, false)
			if s != null:
				if c != cls:
					stand_ins.append("%s %s -> %s" % [fac, cls, c])
				break
		if s == null:
			push_error("Real A4 hull missing for %s %s and every stand-in class" % [fac, cls])
			_clear(ships)
			return {}
		ships.append(s)
	if not stand_ins.is_empty():
		print("IDLE_FLEET %s stand-ins: %s" % [tag, ", ".join(PackedStringArray(stand_ins))])
	cam.look_at_from_position(Vector3(0, 115, 125), Vector3.ZERO)
	for i in WARMUP_FRAMES:
		_step_sim(ships, STEP)
		await _next_frame()
	fx.prof_take()
	var rest_bases: Array[Basis] = []
	var trims_before := 0
	var ship_sway_dist: PackedFloat32Array = PackedFloat32Array()
	var ship_sway_rot: PackedFloat32Array = PackedFloat32Array()
	ship_sway_dist.resize(ships.size())
	ship_sway_rot.resize(ships.size())
	for idx in ships.size():
		var sv = ships[idx].root
		rest_bases.append((sv.hull_pivot.global_transform.basis * sv._rest_xf().basis * sv.hull_basis).orthonormalized())
		trims_before += int(sv.trim_jets)
	var times: Array = []
	var cpu: Array = []
	var prev := Time.get_ticks_usec()
	for i in TIMED_FRAMES:
		var t := Time.get_ticks_usec()
		_step_sim(ships, STEP)
		cpu.append((Time.get_ticks_usec() - t) / 1000.0)
		for idx in ships.size():
			var sv = ships[idx].root
			var tt: float = float(sv._bob_time)
			var base_bob := Vector3(sin(tt * 0.21 + sv.bob_seed * 1.7) * 0.14, sin(tt * 0.6 + sv.bob_seed) * 0.25,
				sin(tt * 0.17 + sv.bob_seed * 2.3) * 0.12)
			var base_origin: Vector3 = sv.hull_pivot.to_global(sv._rest_xf() * (sv.hull_base + base_bob + sv._guard_local_offset))
			var sd: float = sv.hull.global_transform.origin.distance_to(base_origin)
			var rel: Basis = rest_bases[idx].inverse() * sv.hull.global_transform.basis.orthonormalized()
			var rd: float = rad_to_deg(rel.get_rotation_quaternion().get_angle())
			if sd > ship_sway_dist[idx]:
				ship_sway_dist[idx] = sd
			if rd > ship_sway_rot[idx]:
				ship_sway_rot[idx] = rd
		await _next_frame()
		var stamp := Time.get_ticks_usec()
		times.append((stamp - prev) / 1000.0)
		prev = stamp
	var total := 0.0
	for t in times:
		total += t
	times.sort()
	cpu.sort()
	var built := 0
	var swaying := 0
	var sway_moved_ships := 0
	var max_sway_dist := 0.0
	var max_sway_rot_deg := 0.0
	var trim_jets_fired := 0
	var trim_jets_asked := 0
	var sprites := 0
	for idx in ships.size():
		var s = ships[idx]
		if is_instance_valid(s.root):
			if s.root.get("idle_sway") == true:
				swaying += 1
			trim_jets_fired += int(s.root.trim_jets)
			trim_jets_asked += int(s.root.trim_asked)
			var sd := ship_sway_dist[idx]
			var rd := ship_sway_rot[idx]
			if sd > 0.01 and rd > 0.01:
				sway_moved_ships += 1
			max_sway_dist = maxf(max_sway_dist, sd)
			max_sway_rot_deg = maxf(max_sway_rot_deg, rd)
		if not s._idle.is_empty():
			built += 1
			sprites += (s._idle["rows"] as Array).size()
	var row := {"idle": on, "avg_ms": total / times.size(), "p99_ms": times[237], "fx_cpu_p99_ms": cpu[237],
		"ships_with_motion": built, "ships_with_sway": swaying, "sway_moved_ships": sway_moved_ships,
		"max_sway_dist": snappedf(max_sway_dist, 0.0001), "max_sway_rot_deg": snappedf(max_sway_rot_deg, 0.0001),
		"trim_jets_fired": trim_jets_fired, "timed_trim_jets_fired": trim_jets_fired - trims_before,
		"trim_jets_asked": trim_jets_asked, "sprites": sprites, "stand_ins": stand_ins,
		"sim_dt": STEP, "warmup_frames": WARMUP_FRAMES, "timed_frames": TIMED_FRAMES, "prof": fx.prof_take()}
	print("IDLE_FLEET %s %s" % [tag, JSON.stringify(row)])
	if PG.stop_if_any():
		_clear(ships)
		return {}
	for i in 4:
		await _next_frame()
	if DisplayServer.get_name() != "headless":
		load("res://tools/picture_provenance.gd").save_png(vp.get_texture().get_image(), out.path_join("fleet_%s.png" % tag), PP.capture_stage())
	_clear(ships)
	await process_frame
	return row


func _fleet() -> bool:
	var rounds: Array = []
	for r in [[false, "off1"], [true, "on1"], [false, "off2"], [true, "on2"]]:
		var row: Dictionary = await _round(r[0], r[1])
		if row.is_empty():
			return false
		rounds.append(row)
	var off_avg := (float(rounds[0]["avg_ms"]) + float(rounds[2]["avg_ms"])) / 2.0
	var on_avg := (float(rounds[1]["avg_ms"]) + float(rounds[3]["avg_ms"])) / 2.0
	var res := {"rounds": rounds, "off_avg_ms": off_avg, "on_avg_ms": on_avg, "cost_ms": on_avg - off_avg,
		"renderer": RenderingServer.get_current_rendering_method(), "adapter": RenderingServer.get_video_adapter_name()}
	print("IDLE_COST on-off = %.4f ms per frame (off %.3f, on %.3f)" % [on_avg - off_avg, off_avg, on_avg])
	FileAccess.open(out.path_join("fleet.json"), FileAccess.WRITE).store_string(JSON.stringify(res, "\t"))
	return true


func _sheets() -> bool:
	OS.set_environment("VS_IDLE_MOTION", "1")
	var only := OS.get_environment("IDLE_FACTIONS")
	for fac in FACS:
		if only != "" and not fac in only.split(","):
			continue
		_reset_round()
		var s = _ship("sheet_" + fac, fac, "Cruiser", 0.8, Vector3.ZERO)
		if s == null:
			return false
		var m: Dictionary = IDLE.motion_of(fac)
		var label := Label.new()
		label.text = "%s: %s (%s)" % [SHOW[fac], m["label"], m["name"]]
		label.add_theme_font_size_override("font_size", 16)
		label.position = Vector2(10, 8)
		vp.add_child(label)
		var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
		var center: Vector3 = s.to_world(s.hull.c)
		var dist: float = s.hull.L * 1.3
		cam.look_at_from_position(center + Vector3(0.25, 0.8, 0.6).normalized() * dist, center)
		for _st in 30:
			_step_sim([s], STEP)
		for k in 4:
			# four frames a second apart: the first at the start of the motion, so the sheet shows it swelling and fading
			label.text = "%s: %s (%s)  t = %d s" % [SHOW[fac], m["label"], m["name"], k]
			for i in 4:
				await _next_frame()
			if DisplayServer.get_name() != "headless":
				var img: Image = vp.get_texture().get_image()
				img.convert(Image.FORMAT_RGBA8)
				sheet.blit_rect(img, Rect2i(0, 0, 640, 360), Vector2i((k % 2) * 640, (k / 2) * 360))
			for _st in 60:
				_step_sim([s], STEP)
		if PG.stop_if_any():
			label.queue_free()
			fx.remove_ship("sheet_" + fac)
			s.root.queue_free()
			return false
		if DisplayServer.get_name() != "headless":
			load("res://tools/picture_provenance.gd").save_png(sheet, out.path_join("idle_%s.png" % fac), PP.capture_stage())
		label.queue_free()
		fx.remove_ship("sheet_" + fac)
		s.root.queue_free()
		await process_frame
	print("IDLE_SHEETS_COMPLETE " + out)
	return true
