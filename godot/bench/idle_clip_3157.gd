extends SceneTree
# Issue 3157 (R474 redo): the clips for ship idle motion, off against on, one capital per faction (OPUS3157_IDLE.bat).
# Each clip is one ship parked on the battle board (render/board.gd's own hex grid) under the battle's world (world/world.gd:
# the Hollow Sun sky, planet and lights, the battle grade), with the effects system on (fx.gd: engines at idle, jets, the
# running lights). The flag VS_IDLE_MOTION is set before the ship is made (ShipView and fx_ship read it once per ship), so
# "off" is the game today and "on" is this issue's motion. Stepped at 60 Hz on a fixed clock, drawn at 30 fps, 1920x1080,
# with a stamped label (tag, faction, hull, off or on, camera, time). The same idle seed and RNG seed for off and on.
# A settle of PRE_S runs first and is not recorded, so the motion has faded in (ShipView fades it in over 3 s at rest).
# Every clip prints one IDLE3157 line: how far the drawn hull moved and turned from its start (max), each axis apart (roll,
# pitch, yaw in degrees, heave in world units; Neon r3; roll is the beam's world tilt, run 6), how many jets fired, how many
# station-keeping trims were asked and found an authored nozzle, the hull's hp_rcs count, how many lamp fixtures it has (a
# drawn "on" clip with no lamps or a dropped trim prints FAIL, run 6), and a digest of the hull's motion, so the summary can prove on
# differs from off. --control adds the Eclipse cruiser D21_23 flying a turn and a sidestep with idle motion off (cam 170
# and 26): the shared RCS ring jet fixed in this issue, seen in an ordinary move (Artoo 7475435832).
# --numbers skips the drawing and the world (a headless proof of the same motion; jets are counted, not drawn).
#   godot --path godot --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080
#     --script res://bench/idle_clip_3157.gd -- --out <dir> --tag "HEAD 1234abcd" [--facs a,b] [--cams 170,26]
#     [--seconds 10] [--modes off,on] [--control] [--numbers]
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const LOOK := preload("res://render/look.gd")
const FX := preload("res://fx/fx.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const IDLE_MOTION := preload("res://fx/fx_idle.gd")
# R590 (PR 4080 round 2): --facs takes game ids or the old ids (the default and OPUS3157_IDLE.bat pass the old ones). SHIPS and
# the game use game ids; the clip folders and the IDLE3157 fac= field keep the stem idle_3157_report.js reads.
const FactionIds := preload("res://rules/faction_ids.gd")
# one capital per faction, the rules' own templates and sizes (rules/data/tables.json HULLS), the installed hulls
const SHIPS := {
	"meridian": {"cls": "Battleship", "tpl": "h_dominion", "size": 0.98, "code": "H10_23", "show": "Meridian Directorate"},
	"sunward": {"cls": "Battleship", "tpl": "cathedral", "size": 0.95, "code": "V17_37", "show": "Sunward Crusade"},
	"hullbreakers": {"cls": "Carrier", "tpl": "c_hulk", "size": 0.86, "code": "C16s_23", "show": "Ashfall Hullbreakers"},
	"glasswrights": {"cls": "Carrier", "tpl": "i_carrier", "size": 0.84, "code": "I16_11", "show": "Glasswrights"},
	"eclipse": {"cls": "Tomb-ark", "tpl": "d_boss", "size": 1.3, "code": "D22_23", "show": "Eclipse"},
	"chorus": {"cls": "Carrier", "tpl": "b_brood", "size": 0.9, "code": "B22_11", "show": "Chorus"},
}
const DEFAULT_FACS := "hegemony,voidsworn,corsair,ithar,deathless,chorus"
const CONTROL := {"cls": "Cruiser", "tpl": "d_harvester", "size": 0.82, "code": "D21_23", "show": "Eclipse"}
const DIRS := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
const W := 1920
const H := 1080
const STEP := 1.0 / 60.0
const PRE_S := 4.0
const BOB_SEED := 3.0
const RINGS := 4

class Rules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

var args := {}
var battle
var board
var vp: SubViewport
var world: Node3D
var env: Environment
var key: DirectionalLight3D
var cam
var fx
var wld = null
var label: Label
var drawn := true


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i].trim_prefix("--")
		if i + 1 < a.size() and not a[i + 1].begins_with("--"):
			args[k] = a[i + 1]
			i += 2
		else:
			args[k] = true
			i += 1
	drawn = not args.has("numbers") and DisplayServer.get_name() != "headless"
	_run.call_deferred()


func _run() -> void:
	var out := str(args.get("out", "user://idle_clip_3157"))
	DirAccess.make_dir_recursive_absolute(out)
	var facs := str(args.get("facs", DEFAULT_FACS)).replace("+", ",").split(",")   # + joins them on the PC (cmd splits at commas)
	var cams := str(args.get("cams", "170,26")).split(",")
	var modes := str(args.get("modes", "off,on")).split(",")
	var seconds := float(args.get("seconds", "10"))
	battle = BATTLE.new()
	if drawn:
		await _setup_view()
	else:
		board = BOARD.new()
	battle.board = board
	var code := 0
	for raw in facs:
		var fac := FactionIds.canon(str(raw).strip_edges())
		var tag := FactionIds.stem(fac)
		if not SHIPS.has(fac):
			printerr("IDLE3157 FAIL unknown faction " + str(raw))
			code = 1
			continue
		var digests := {}
		for mode in modes:
			for c in (cams if drawn else PackedStringArray(["0"])):
				var r: Dictionary = await _park(fac, mode == "on", float(c), seconds, out)
				print("IDLE3157 fac=%s code=%s mode=%s cam=%s L=%.2f move=%.3f move_share=%.4f turn_deg=%.2f roll_deg=%.2f pitch_deg=%.2f yaw_deg=%.2f heave=%.3f jets=%d trims=%d trims_asked=%d rcs_hp=%d lamps=%d digest=%s frames=%d errors=%d" % [
					tag, r.code, mode, c, r.L, r.move, r.move / maxf(r.L, 0.01), r.turn, r.roll, r.pitch, r.yaw, r.heave, r.jets, r.trims,
					r.trims_asked, r.rcs_hp, r.lamps, r.digest, r.frames, r.frame_errors])
				if int(r.frame_errors) > 0:
					code = 1
				# issue 3157 run 6 (Neon idle r5 items 1 and 2): every capital shows its own lamps (the Eclipse carry none, R233),
				# and every trim it asks for finds an authored nozzle
				if drawn and mode == "on" and int(r.lamps) <= 0 and not (fac in IDLE_MOTION.LAMPLESS):
					printerr("IDLE3157 FAIL %s %s c%s: no lamp fixtures found on the hull" % [fac, r.code, c])
					code = 1
				if drawn and mode == "on" and int(r.trims) < int(r.trims_asked):
					printerr("IDLE3157 FAIL %s %s c%s: %d of %d trim jets placed" % [fac, r.code, c, r.trims, r.trims_asked])
					code = 1
				digests[mode] = r.digest
		if digests.has("off") and digests.has("on") and digests["off"] == digests["on"]:
			printerr("IDLE3157 FAIL %s: on moved exactly like off (%s)" % [fac, digests["on"]])
			code = 1
	if args.has("control"):
		for c in (cams if drawn else PackedStringArray(["0"])):
			var r: Dictionary = await _control(float(c), out)
			print("IDLE3157 control code=%s cam=%s done=%s frames=%d errors=%d" % [CONTROL.code, c, str(r.done), r.frames, r.frame_errors])
			if int(r.frame_errors) > 0 or not bool(r.done):
				code = 1
	OS.set_environment("VS_IDLE_MOTION", "")
	print("IDLE3157_DONE")
	if not drawn:
		board.free()
	battle.free()
	quit(code)


func _setup_view() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(W, H)
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.02)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	key = DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": str(args.get("quality", "max"))})
	key.directional_shadow_max_distance = 600.0
	cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	var hexes := []
	for q in range(-RINGS, RINGS + 1):
		for r in range(-RINGS, RINGS + 1):
			if absi(q + r) <= RINGS:
				hexes.append({"q": q, "r": r})
	var rules := Rules.new()
	rules.v = {"hexes": hexes, "terrain": {}, "units": [], "map": {}}
	rules.w = {"seed": 7, "biome": {"rock": "stone", "planet": 4}}
	board = BOARD.new()
	board.name = "board"
	board.props_world = true
	board.grid_button_enabled = false
	world.add_child(board)
	board.build(rules)
	if ResourceLoader.exists("res://world/world.gd") and not args.has("no-world"):
		wld = load("res://world/world.gd").new()
		wld.name = "World"
		world.add_child(wld)
		wld.build({"map": {}, "terrain": {}, "units": [{"q": -3, "r": -2}, {"q": 3, "r": 2}], "round": 1},
			{"biome": {"rock": "stone", "planet": 4}, "fac": "hullbreakers", "hex_world": board.hex_world, "camera": cam,
			"environment": env, "quality": str(args.get("quality", "max")), "seed": 7, "key_light": key, "sky_stage": 1})
		var t0 := Time.get_ticks_msec()
		await process_frame
		while int(wld.pending_bakes) > 0 and Time.get_ticks_msec() - t0 < 120000:
			await process_frame
		if int(wld.pending_bakes) > 0:
			printerr("IDLE3157 warning: the world bake is still pending after 120 s")
		LOOK.battle_grade(env, "deadstar" if bool(wld.setting["deadstar"]) else str(wld.setting["region"]))
	for k in 30:
		await process_frame
	var layer := CanvasLayer.new()
	vp.add_child(layer)
	label = Label.new()
	label.position = Vector2(28, 20)
	label.add_theme_font_size_override("font_size", 34)
	label.add_theme_color_override("font_color", Color(1, 1, 1))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	label.add_theme_constant_override("outline_size", 8)
	layer.add_child(label)


func _park(fac: String, on: bool, r_cam: float, seconds: float, out: String) -> Dictionary:
	# the flag is read when the ship is made (ShipView.idle_sway) and when fx adds it (fx_ship.idle_on)
	OS.set_environment("VS_IDLE_MOTION", "1" if on else "0")
	var ship: Dictionary = SHIPS[fac]
	var u := {"id": "i3157", "fac": fac, "cls": ship.cls, "tpl": ship.tpl, "code": ship.code, "facing": 0,
		"size": ship.size, "q": 0, "r": 0, "side": "player", "hp": 100, "maxHp": 100, "squadron": false}
	seed(3157)
	var sv = SV.new()
	var holder: Node3D = world if drawn else Node3D.new()
	if not drawn:
		root.add_child(holder)
	holder.add_child(sv)
	sv.setup(u, board.hex_world(0, 0), true)
	sv.set_process(false)
	sv.bob_seed = BOB_SEED
	sv.snap_to(board.hex_world(0, 0), SV.yaw_of(1))
	battle.views = {u.id: sv}
	battle.VU = {u.id: u}
	battle._set_rest_band(u, sv)
	if drawn:
		fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"camera": cam, "quality": str(args.get("quality", "max")), "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 20261206})
		sv.fx_engines = true
		sv.set_fallback_drive(0.0)
		var info := {"faction": u.fac, "cls": u.cls, "size": u.size, "squadron": false, "flagship": false, "code": sv.code}
		if not sv.a4:
			info["meshes"] = sv.meshes
		fx.add_ship(u.id, sv, info)
		fx.set_engine(u.id, BATTLE.ENGINE_IDLE)
	var dir := "%s/%s_%s_c%d" % [out, FactionIds.stem(fac), "on" if on else "off", int(r_cam)]   # the report reads stem folders
	if drawn:
		DirAccess.make_dir_recursive_absolute(dir)
		cam.a = -PI / 2.0
		cam.b = 0.98
		cam.fov = 45.0
		cam.r = r_cam
		cam.t = sv.position
		cam.t.y = 0.0
		cam.snap()
	var pre := int(round(PRE_S / STEP))
	var total := pre + int(round(seconds / STEP))
	var trace := PackedFloat32Array()
	var frames := 0
	var frame_errors := 0
	var t := 0.0
	var move := 0.0
	var turn := 0.0
	var roll := 0.0
	var pitch := 0.0
	var yaw := 0.0
	var heave := 0.0
	var jets0 := 0
	var trims0 := 0
	var asked0 := 0
	var start_xf := Transform3D.IDENTITY
	var tag := str(args.get("tag", "?"))
	for n in total:
		sv._process(STEP)
		t += STEP
		if drawn:
			fx.step(STEP)
			if wld != null and wld.has_method("step"):
				wld.step(STEP)
		var xf: Transform3D = sv.hull.global_transform if sv.hull is Node3D else sv.global_transform
		if n == pre:
			start_xf = xf
			jets0 = int(sv.jet_count)
			trims0 = int(sv.trim_jets)
			asked0 = int(sv.trim_asked)
		if n >= pre:
			move = maxf(move, xf.origin.distance_to(start_xf.origin))
			var rel: Basis = start_xf.basis.orthonormalized().inverse() * xf.basis.orthonormalized()
			turn = maxf(turn, rad_to_deg(rel.get_rotation_quaternion().get_angle()))
			# in the hull's own frame: x along the keel (roll), y up (yaw), z across the beam (pitch)
			var e := rel.get_euler(EULER_ORDER_YZX)
			# issue 3157 run 6 (Neon r5 item 5): roll is the beam's tilt out of level in the world. The relative Euler x
			# mixed the start pose's pitch with the yaw change and read 0.01 to 0.03 degrees on hulls held level.
			var beam: Vector3 = xf.basis.z.normalized()
			roll = maxf(roll, absf(rad_to_deg(asin(clampf(beam.y, -1.0, 1.0)))))
			yaw = maxf(yaw, absf(rad_to_deg(e.y)))
			pitch = maxf(pitch, absf(rad_to_deg(e.z)))
			heave = maxf(heave, absf(xf.origin.y - start_xf.origin.y))
			trace.append(snappedf(xf.origin.x, 0.001))
			trace.append(snappedf(xf.origin.y, 0.001))
			trace.append(snappedf(xf.origin.z, 0.001))
			trace.append(snappedf(xf.basis.x.y, 0.0001))
			trace.append(snappedf(xf.basis.z.y, 0.0001))
		if drawn and n >= pre:
			label.text = "%s   %s   %s   idle motion %s   cam %d   t = %.2f s" % [tag, ship.show, ship.code, "ON" if on else "OFF", int(r_cam), t - PRE_S]
			if not await _drawn():
				frame_errors += 1
				printerr("IDLE3157 FAIL %s %s c%d: no frame drawn for %d s at frame %d, clip stopped" % [fac, "on" if on else "off", int(r_cam), DRAW_WAIT_S, frames])
				break
			if (n - pre) % 2 == 1:
				var img := vp.get_texture().get_image()
				var err := ERR_CANT_ACQUIRE_RESOURCE
				if img != null and not img.is_empty():
					img.convert(Image.FORMAT_RGB8)
					err = preload("res://tools/picture_provenance.gd").save_png(img, "%s/f_%04d.png" % [dir, frames], PICTURE.capture_stage())
				if err != OK:
					frame_errors += 1
					printerr("IDLE3157 FAIL %s %s c%d: frame %d not saved (error %d)" % [fac, "on" if on else "off", int(r_cam), frames, err])
				frames += 1
		elif drawn:
			await process_frame
	var lamps := 0
	if drawn and fx.ship(u.id) != null:
		lamps = (fx.ship(u.id)._idle_lamps as Array).size()
	# issue 3157 run 6: the hull's authored hp_rcs nozzles, so the log shows trims placed against what the hull carries
	var rcs_hp := 0
	var att = sv._attach_hull()
	if att != null:
		rcs_hp = (att.points.get("rcs", []) as Array).size()
	var res := {"code": ship.code, "L": float(sv.L), "move": move, "turn": turn, "roll": roll, "pitch": pitch, "yaw": yaw,
		"heave": heave, "jets": int(sv.jet_count) - jets0, "trims": int(sv.trim_jets) - trims0,
		"trims_asked": int(sv.trim_asked) - asked0, "rcs_hp": rcs_hp, "lamps": lamps,
		"digest": trace.to_byte_array().hex_encode().md5_text().substr(0, 12), "frames": frames, "frame_errors": frame_errors}
	if drawn:
		fx.remove_ship(u.id)
		world.remove_child(fx)
		fx.queue_free()
		await _drawn()
	battle.views.clear()
	battle.VU.clear()
	sv.queue_free()
	if not drawn:
		holder.queue_free()
	return res


# The control row: the Eclipse cruiser turns to starboard, sidesteps and runs ahead with idle motion off, through the
# battle's own plan adapter, so its RCS ring jets (fx_shaders RCS_JET kind 3) show in an ordinary move.
func _control(r_cam: float, out: String) -> Dictionary:
	OS.set_environment("VS_IDLE_MOTION", "0")
	var u := {"id": "c3157", "fac": "eclipse", "cls": CONTROL.cls, "tpl": CONTROL.tpl, "code": CONTROL.code, "facing": 0,
		"size": CONTROL.size, "q": 0, "r": 0, "side": "player", "hp": 100, "maxHp": 100, "squadron": false}
	seed(3157)
	var sv = SV.new()
	var holder: Node3D = world if drawn else Node3D.new()
	if not drawn:
		root.add_child(holder)
	holder.add_child(sv)
	sv.setup(u, board.hex_world(0, 0), true)
	sv.set_process(false)
	sv.bob_seed = BOB_SEED
	sv.snap_to(board.hex_world(0, 0), SV.yaw_of(0))
	battle.views = {u.id: sv}
	battle.VU = {u.id: u}
	battle._set_rest_band(u, sv)
	# turn to starboard, sidestep, ahead
	var path: Array = [{"q": 0, "r": 0, "f": 1, "rot": true}]
	var q := int(DIRS[2][0])
	var r := int(DIRS[2][1])
	path.append({"q": q, "r": r, "f": 1, "slip": 1})
	q += int(DIRS[1][0])
	r += int(DIRS[1][1])
	path.append({"q": q, "r": r, "f": 1})
	if drawn:
		fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"camera": cam, "quality": str(args.get("quality", "max")), "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 20261206})
		sv.fx_engines = true
		sv.set_fallback_drive(0.0)
		var info := {"faction": u.fac, "cls": u.cls, "size": u.size, "squadron": false, "flagship": false, "code": sv.code}
		if not sv.a4:
			info["meshes"] = sv.meshes
		fx.add_ship(u.id, sv, info)
		fx.set_engine(u.id, BATTLE.ENGINE_IDLE)
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var dir := "%s/control_eclipse_turn_c%d" % [out, int(r_cam)]
	var mid: Vector3 = (board.hex_world(0, 0) + board.hex_world(q, r)) * 0.5
	if drawn:
		DirAccess.make_dir_recursive_absolute(dir)
		cam.a = -PI / 2.0
		cam.b = 0.98
		cam.fov = 45.0
		cam.r = r_cam
		cam.t = Vector3(mid.x, 0, mid.z)
		cam.snap()
	var frames := 0
	var frame_errors := 0
	var t := 0.0
	var started := false
	var finished_at := -1.0
	var total := int(round(12.0 / STEP))
	var tag := str(args.get("tag", "?"))
	for n in total:
		if not started and t >= 0.5:
			sv.play_glide(data.steps, data.unit_s, data.opts)
			started = true
		sv._process(STEP)
		t += STEP
		if started and finished_at < 0.0 and not sv.burning():
			finished_at = t
		if drawn:
			fx.set_engine(u.id, BATTLE.ENGINE_COLD if bool(sv.drive_cold) else lerpf(BATTLE.ENGINE_IDLE, 2.0, float(sv.thrust)))
			fx.step(STEP)
			if wld != null and wld.has_method("step"):
				wld.step(STEP)
			if r_cam <= 60.0:
				cam.t = sv.visual_position()
				cam.t.y = 0.0
				cam.snap()
			label.text = "%s   Eclipse   %s   control: turn and sidestep, idle motion OFF   cam %d   t = %.2f s" % [tag, CONTROL.code, int(r_cam), t]
			if not await _drawn():
				frame_errors += 1
				printerr("IDLE3157 FAIL control c%d: no frame drawn for %d s at frame %d, clip stopped" % [int(r_cam), DRAW_WAIT_S, frames])
				break
			if n % 2 == 1:
				var img := vp.get_texture().get_image()
				var err := ERR_CANT_ACQUIRE_RESOURCE
				if img != null and not img.is_empty():
					img.convert(Image.FORMAT_RGB8)
					err = preload("res://tools/picture_provenance.gd").save_png(img, "%s/f_%04d.png" % [dir, frames], PICTURE.capture_stage())
				if err != OK:
					frame_errors += 1
				frames += 1
	if drawn:
		fx.remove_ship(u.id)
		world.remove_child(fx)
		fx.queue_free()
		await _drawn()
	battle.views.clear()
	battle.VU.clear()
	sv.queue_free()
	if not drawn:
		holder.queue_free()
	return {"done": finished_at >= 0.0, "frames": frames, "frame_errors": frame_errors}


# One drawn frame, or false after DRAW_WAIT_S. Godot draws no frame at all while its window cannot draw (minimized, or the
# display asleep or locked), so a bare await on frame_post_draw waited for ever (IDLE3157R6, Dec 7 2026: the Sunward
# off c26 clip stopped at frame 97 with the GPU idle and no error until the step's 1800 s cap). Here the window is put back
# (windowed, in front) and noted once, and a frame that never comes fails the clip instead of hanging the step.
const DRAW_WAIT_S := 30
var _draw_noted := false


func _drawn() -> bool:
	var drew := [false]
	var mark := func() -> void: drew[0] = true
	RenderingServer.frame_post_draw.connect(mark, CONNECT_ONE_SHOT)
	var t0 := Time.get_ticks_msec()
	while not drew[0]:
		if not DisplayServer.window_can_draw():
			if not _draw_noted:
				_draw_noted = true
				printerr("IDLE3157 NOTE the window could not draw (minimized or display off); putting it back")
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_move_to_foreground()
		if Time.get_ticks_msec() - t0 > DRAW_WAIT_S * 1000:
			if RenderingServer.frame_post_draw.is_connected(mark):
				RenderingServer.frame_post_draw.disconnect(mark)
			return false
		await process_frame
	return true
