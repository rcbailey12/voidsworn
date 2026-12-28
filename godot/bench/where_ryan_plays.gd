extends "res://world/stop_sky_shots.gd"
# Issue 4387: the capture driver behind tools/pc/jobs/where_ryan_plays.bat. It draws ONE group of
# bench/where_ryan_plays.json per process, so a group that fails or hangs never costs the others their pictures.
#   godot --path godot --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080
#     --script res://bench/where_ryan_plays.gd -- --group ID --out DIR --commit SHA
# The "ships" group is look_bench.tscn --part fleet and is refused here. The Hollow Sun groups borrow the ordinary battle
# launch and the player-legal framing of world/stop_sky_shots.gd, which is why this extends it.
#
# DIR/<group>/ gets the stills (PNG with the provenance footer below untouched pixels), clip frames (JPG, 30 a second)
# and receipt.json, which lists them for where_ryan_plays_sheets.py. The last line is WHERE_RYAN_PLAYS_DONE <group>. DIR/<group>
# must be new or empty and no link, and no file in it is ever written over.
# Exit 0 done, 2 refused (bad arguments, or not a throwaway profile), 3 placeholder hull, 4 a picture is missing, blank
# or wrong. Times are for looking only: nothing here measures a frame.
#
# --rehearse (headless only) runs the same staging, rules and timing with no pictures and with placeholder hulls allowed.
# It ends in WHERE_RYAN_PLAYS_REHEARSED, which the job never accepts as done. --selftest tries the blank check, the core cue and
# the group folder.
const PLAN := "res://bench/where_ryan_plays.json"
const PROFILE := preload("res://tools/throwaway_profile.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const PG := preload("res://render/placeholder_guard.gd")
const PODIUM := preload("res://ui/campaign/flagship_podium.gd")
const KIT := preload("res://ui/theme/orders_kit.gd")
const BATTLE_GD := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const STEP := 1.0 / 60.0
const SETTLE_LIMIT_S := 45.0   # a kill clip still playing after this long has hung
const FLIGHT_LIMIT_S := 20.0
const IDLE_LIMIT_MS := 400000   # building the battle, or its threat map, on a busy PC
const BOARD_RINGS := 7
const BLANK_LEVELS := 3.0 / 255.0   # a drawn frame spans more than this between its darkest and brightest sample

class StageRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

var group := {}
var commit := ""
var rehearse := false
var clip_fps := 30
var receipt := {}
var problems: Array[String] = []
var _clip := {}
var _folder: DirAccess   # this group's own folder
# the flying stage (craft trails, stopped wake)
var _vp: SubViewport
var _space: Node3D
var _cam
var _board
var _world
var _pilot   # a battle node that is never added to the tree: it owns the flight adapter only


func _run() -> void:
	started = Time.get_ticks_msec()
	var refusal := PROFILE.refusal("where_ryan_plays.gd")
	if refusal != "":
		_refuse(refusal)
		return
	var plan = JSON.parse_string(FileAccess.get_file_as_string(PLAN))
	if not plan is Dictionary or not plan.get("groups") is Array:
		_refuse("cannot read " + PLAN)
		return
	var argv := OS.get_cmdline_user_args()
	var id := ""
	out = ""
	for i in argv.size():
		var value := argv[i + 1] if i + 1 < argv.size() else ""
		match argv[i]:
			"--group": id = value
			"--out": out = value
			"--commit": commit = value
			"--rehearse": rehearse = true
			"--selftest":
				_selftest()
				return
	for row in plan["groups"]:
		if str(row["id"]) == id:
			group = row
	var headless := DisplayServer.get_name() == "headless"
	if group.is_empty():
		_refuse("no group named '%s' in %s" % [id, PLAN])
	elif str(group["driver"]) != "where_ryan_plays":
		_refuse("group %s is drawn by %s, not by this script" % [id, group["driver"]])
	elif RegEx.create_from_string("\\A[0-9a-f]{40}\\z").search(commit) == null:
		_refuse("--commit must be the full 40-character commit")
	elif not out.is_absolute_path() or _is_desk(out):
		_refuse("--out must be the job's own folder as a full path, never the Desk (got '%s')" % out)
	elif rehearse != headless:
		_refuse("--rehearse and --headless go together: a rehearsal draws nothing and a capture needs a window")
	else:
		var why := _take_folder(id)
		if why != "":
			_refuse(why)
			return
		await _draw_group(id, plan)


func _refuse(why: String) -> void:
	printerr("WHERE_RYAN_PLAYS_REFUSED " + why)
	quit(2)


static func _is_desk(path: String) -> bool:
	return ("/" + path.replace("\\", "/").simplify_path().to_lower() + "/").contains("/voidsworn_test/desk/")


# Where a path really leads, once every link on the way is followed.
static func _real(path: String) -> String:
	var dir := DirAccess.open("res://")
	var at := ""
	for part in path.replace("\\", "/").simplify_path().split("/"):
		at = part if at == "" and not path.begins_with("/") else at + "/" + part
		for i in 16:   # a link can lead to another link
			if not dir.is_link(at):
				break
			var to := dir.read_link(at).replace("\\", "/").trim_prefix("//?/")
			at = to if to.is_absolute_path() else at.get_base_dir().path_join(to).simplify_path()
	return at


# Makes out/<group>, the one folder this process writes in, and turns out into it. "" when it is new and really there, else why
# not. A link would send every picture somewhere else, the shared Desk for one.
func _take_folder(id: String) -> String:
	var home := out.replace("\\", "/").simplify_path()
	var mine := home.path_join(id)
	var dir := DirAccess.open("res://")
	for folder in [home, mine]:
		if dir.is_link(folder):
			return "%s is a link: pictures go only to a real folder of the job" % folder
	if _is_desk(_real(home)):
		return "%s leads to the shared Desk" % home
	# This call only ever makes a folder, so one that is there, even an empty one, is refused in the same step.
	var made := DirAccess.make_dir_recursive_absolute(home)
	if made == OK:
		made = DirAccess.make_dir_absolute(mine)
	if made == ERR_ALREADY_EXISTS:
		return "%s is already there: every run gets its own folder" % mine
	_folder = DirAccess.open(mine)
	if made != OK or _folder == null:
		return "%s cannot be made" % mine
	out = mine
	return ""


# True when nothing is at this place yet, or at its stamp record's. Godot opens a file that exists and writes through it, so a
# hard link or symlink put there after the folder was taken would change a file somewhere else.
func _new(file: String) -> bool:
	var path := out.path_join(file)
	for at in [path, path + ".provenance.json"]:
		if FileAccess.file_exists(at) or DirAccess.dir_exists_absolute(at) or _folder.is_link(at):
			return false
	return not _folder.is_link(out) and not _folder.is_link(path.get_base_dir())


func _draw_group(id: String, plan: Dictionary) -> void:
	clip_fps = int(plan["clip_fps"])
	res = Vector2i(int(plan["resolution"][0]), int(plan["resolution"][1]))
	receipt = {"schema": 1, "group": id, "commit": commit, "rehearsal": rehearse, "stills": [], "clips": [], "facts": {}}
	root.mode = Window.MODE_WINDOWED
	root.size = res
	root.content_scale_size = res
	BL.set_look("cine", false)
	match id:
		"sun_stills": await _sun_stills()
		"sun_clip": await _sun_clip()
		"flagships": await _flagships()
		"craft_trails": await _craft_trails()
		"stopped_wake": await _stopped_wake()
		"one_shot_kill", "battle_end_kill": await _kill()
		_: _problem("the plan names a group this script cannot draw: " + id)
	var blocks := PG.count > 0 and not rehearse
	if blocks:
		_problem("placeholder hull: " + ", ".join(PG.codes))
	receipt["problems"] = problems
	receipt["ok"] = problems.is_empty()
	if _new("receipt.json"):
		_write_json("receipt.json", receipt)
	else:
		_problem("receipt.json was already there, so none was written")
	WORLD.clear_static()
	BAKER.clear_static()
	if problems.is_empty():
		print("WHERE_RYAN_PLAYS_%s %s" % ["REHEARSED" if rehearse else "DONE", id])
		quit(0)
		return
	print("WHERE_RYAN_PLAYS_FAILED %s: %d problem(s), see receipt.json" % [id, problems.size()])
	quit(3 if blocks else 4)


# A group keeps going past a bad picture so the good ones survive. Its exit code still fails the step.
func _problem(text: String) -> void:
	problems.append(text)
	printerr("WHERE_RYAN_PLAYS problem: " + text)


# ---------------------------------------------------------------- pictures

func _shot(viewport: Viewport) -> Image:
	await _drawn()
	return null if rehearse else viewport.get_texture().get_image()


# One drawn frame, not read back from the GPU: a clip keeps every second one.
func _drawn() -> void:
	if rehearse:
		await process_frame
	else:
		await RenderingServer.frame_post_draw


# "" when the image holds a picture, else what is wrong with it. Each colour channel is compared with itself across the
# picture: one flat tint has far apart channels and still shows nothing.
static func image_fault(img: Image) -> String:
	if img == null or img.is_empty():
		return "is missing"
	var small := img.duplicate() as Image
	small.convert(Image.FORMAT_RGB8)
	small.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	var low := Color(1.0, 1.0, 1.0)
	var high := Color(0.0, 0.0, 0.0)
	for y in 36:
		for x in 64:
			var c := small.get_pixel(x, y)
			low = Color(minf(low.r, c.r), minf(low.g, c.g), minf(low.b, c.b))
			high = Color(maxf(high.r, c.r), maxf(high.g, c.g), maxf(high.b, c.b))
	return "is blank" if maxf(high.r - low.r, maxf(high.g - low.g, high.b - low.b)) <= BLANK_LEVELS else ""


# sheet: the contact sheet this still belongs on. crop: the part shown at full size, or the whole still when empty.
func _still(img: Image, file: String, sheet: String, code: String, label: String, crop := Rect2()) -> void:
	if not rehearse:
		var fault := image_fault(img)
		if fault != "":
			_problem("still %s %s" % [file, fault])
			return
		if PG.count > 0:
			return   # a block stands in for a hull: never keep its picture
		if not _new(file):
			_problem("still %s was already there" % file)
			return
		if PICTURE.save_png(img, out.path_join(file), PICTURE.capture_stage(), true) != OK:
			_problem("still %s was not saved" % file)
			return
	var row := {"file": file, "sheet": sheet, "code": code, "label": label,
		"size": [img.get_width(), img.get_height()] if img != null else [0, 0]}
	if crop.has_area() and img != null:
		var kept := Rect2i(crop).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		row["crop"] = [kept.position.x, kept.position.y, kept.size.x, kept.size.y]
	receipt["stills"].append(row)


func _clip_open(id: String, code: String, label: String) -> void:
	_clip = {"id": id, "code": code, "label": label, "fps": clip_fps, "frames": 0, "bad": 0, "cues": []}
	DirAccess.make_dir_recursive_absolute(out.path_join(id))


func _clip_frame(img: Image) -> void:
	var n := int(_clip["frames"])
	_clip["frames"] = n + 1
	if rehearse:
		return
	var file := "%s/f_%04d.jpg" % [_clip["id"], n]
	var fault := image_fault(img)
	if fault == "" and PG.count == 0 and not _new(file):
		fault = "was already there"
	if fault == "" and PG.count == 0 and PICTURE.save_jpg(img, out.path_join(file), 0.95, PICTURE.capture_stage()) != OK:
		fault = "was not saved"
	if fault != "":
		_clip["bad"] = int(_clip["bad"]) + 1
		if int(_clip["bad"]) == 1:
			_problem("clip frame %s %s" % [file, fault])


func _clip_close() -> void:
	receipt["clips"].append(_clip)
	_clip = {}


# ---------------------------------------------------------------- Hollow Sun

# The battle Ryan gets from the menu: player sky, HUD on, camera at a pose the player can reach. {} when it did not start.
func _sun_battle() -> Dictionary:
	var scenario := _preview_scenario(2662, "eclipse", ["d_harvester", "d_jackal", "d_scythe"], "storm")
	scenario["sector"] = 1
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	root.add_child(b)
	b.start_scenario(scenario)
	if not await _wait_battle(b) or b.world == null or not b.world.has_player_sky():
		_problem("the ordinary battle did not start with the player's Hollow Sun")
		return {}
	await _frames(90)
	b.cam.input_enabled = false
	var marks: Dictionary = b.world._sky_landmarks
	var disc := _require_preview_hero(b, float(group["cam"]), b.cam.home, marks["hs_world"], marks["hs_extent"])
	if not disc.has_area():
		_problem("no camera the player can reach shows the Hollow Sun clear of the HUD, board and planet")
		return {}
	var mat: ShaderMaterial = b.env.sky.sky_material
	var speed := float(mat.get_shader_parameter("hs_spin_speed"))
	if speed <= 0.0:
		_problem("the Hollow Sun disc is not turning (hs_spin_speed %.5f)" % speed)
		return {}
	receipt["facts"]["hs_spin_speed"] = speed
	receipt["facts"]["pose"] = _pose_receipt(b.cam.applied_pose())
	await _frames(24)
	return {"b": b, "mat": mat, "speed": speed, "disc": disc.grow(disc.size.length() * 0.2)}


# The disc clock is hs_spin_offset + scene_t * hs_spin_speed, so an offset of seconds * speed IS that many seconds of
# play. The effect clock is held at zero, so the four stills differ by the disc alone.
func _sun_stills() -> void:
	var sun := await _sun_battle()
	if sun.is_empty():
		return
	var mat: ShaderMaterial = sun["mat"]
	_set_fx_clock_frozen(sun["b"], true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var last := PackedByteArray()
	for seconds in group["clocks_s"]:
		mat.set_shader_parameter("hs_spin_offset", float(seconds) * float(sun["speed"]))
		await _frames(4)
		var img := await _shot(root)
		_still(img, "sun_%05ds.png" % int(seconds), "sun_stills", str(group["code"]), "%d s of play" % int(seconds), sun["disc"])
		if img == null or img.is_empty():
			continue
		var disc := img.get_region(Rect2i(sun["disc"]).intersection(Rect2i(Vector2i.ZERO, img.get_size()))).get_data()
		if disc == last:
			_problem("the disc did not change by %d s: the clock did not reach the sky shader" % int(seconds))
		last = disc


func _sun_clip() -> void:
	var sun := await _sun_battle()
	if sun.is_empty():
		return
	var b = sun["b"]
	var pose: Dictionary = b.cam.applied_pose()
	var from := float(b.gfx.now)
	_clip_open("sun_20s", str(group["code"]), "%d s of play, live disc" % int(group["seconds"]))
	for n in int(group["frames"]):
		await _drawn()
		_clip_frame(await _shot(root))
	_clip_close()
	var ran := float(b.gfx.now) - from
	receipt["facts"]["effect_seconds"] = ran
	if absf(ran - float(group["seconds"])) > 0.5:
		_problem("the clip covers %.2f s of the effect clock, not %d s" % [ran, int(group["seconds"])])
	if b.cam.applied_pose() != pose:
		_problem("the camera moved during the Hollow Sun clip")


# ---------------------------------------------------------------- Refit flagships

func _flagships() -> void:
	var api := API.new()
	var err: String = api.load_rules()
	if err != "":
		_problem("the rules did not load: " + err)
		return
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var size := Vector2(group["size"][0], group["size"][1])
	for row in group["ships"]:
		var code := str(row["code"])
		var podium := PODIUM.new()
		layer.add_child(podium)
		podium.position = Vector2(340, 20)
		podium.size = size
		podium.setup(api.R, {"tpl": row["tpl"], "uid": "where_ryan_plays"}, KIT.faction_accent(str(api.R.factionOfTpl(row["tpl"]))), true)
		var waited := Time.get_ticks_msec()
		while podium.sky_pending() and Time.get_ticks_msec() - waited < 120000:
			await process_frame
		await _frames(90)
		if podium.code != code:
			_problem("the Refit podium drew %s for %s, not %s" % [podium.code, row["tpl"], code])
		elif not podium.installed and not rehearse:
			_problem("%s has no built hull for the Refit podium" % code)
		else:
			var img := await _shot(root)
			if img != null and not img.is_empty():
				img = img.get_region(Rect2i(podium.position, size))
			_still(img, "refit_%s.png" % code, "flagships", code, "Refit")
		podium.queue_free()
		await _frames(3)


# ---------------------------------------------------------------- the flying stage: craft trails and the stopped wake

# The battle board and world without a battle: the camera rig, sky, lights and grade the player sees, on a fixed clock.
func _build_stage() -> bool:
	_vp = SubViewport.new()
	_vp.size = res
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	_space = Node3D.new()
	_vp.add_child(_space)
	var env := Environment.new()
	var holder := WorldEnvironment.new()
	holder.environment = env
	_space.add_child(holder)
	var key := DirectionalLight3D.new()
	_space.add_child(key)
	var fill := DirectionalLight3D.new()
	_space.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "max"})
	key.directional_shadow_max_distance = 600.0
	_cam = CAMERA_RIG.new()
	_space.add_child(_cam)
	_cam.input_enabled = false
	_cam.keyboard_enabled = false
	_cam.current = true
	var hexes := []
	for q in range(-BOARD_RINGS, BOARD_RINGS + 1):
		for r in range(-BOARD_RINGS, BOARD_RINGS + 1):
			if absi(q + r) <= BOARD_RINGS:
				hexes.append({"q": q, "r": r})
	var biome := {"rock": "stone", "planet": 4}
	var rules := StageRules.new()
	rules.v = {"hexes": hexes, "terrain": {}, "units": [], "map": {}}
	rules.w = {"seed": 7, "biome": biome}
	_board = BOARD.new()
	_board.props_world = true
	_board.grid_button_enabled = false
	_space.add_child(_board)
	_board.build(rules)
	_world = WORLD.new()
	_space.add_child(_world)
	_world.build({"map": {}, "terrain": {}, "units": [{"q": -3, "r": -2}, {"q": 3, "r": 2}], "round": 1},
		{"biome": biome, "fac": "hullbreakers", "hex_world": _board.hex_world, "camera": _cam, "environment": env,
		"quality": "max", "seed": 7, "key_light": key, "sky_stage": 1})
	var waited := Time.get_ticks_msec()
	while int(_world.pending_bakes) > 0 and Time.get_ticks_msec() - waited < 120000:
		await process_frame
	if int(_world.pending_bakes) > 0:
		_problem("the sky was still baking after two minutes")
		return false
	LOOK.battle_grade(env, "deadstar" if bool(_world.setting["deadstar"]) else str(_world.setting["region"]))
	_pilot = BATTLE_GD.new()
	_pilot.board = _board
	await _frames(60)
	return true


func _drop_stage() -> void:
	if _pilot != null:
		_pilot.free()
	if _vp != null:
		_vp.queue_free()


# Flies one unit straight ahead, through the battle's own flight adapter, then holds it. moments: [name, when, label], where
# when is "way" (over half way), "stop", or the seconds after the stop. clip: the clip id, or "" for stills only.
func _fly(unit: Dictionary, code: String, cam_r: float, hold_s: float, moments: Array, clip: String, sheet: String) -> void:
	var path: Array = []
	for i in int(group.get("hexes", 4)):
		path.append({"q": i + 1, "r": 0, "f": 0})
	seed(2070)
	var home: Vector3 = _board.hex_world(0, 0)
	var goal: Vector3 = _board.hex_world(path.size(), 0)
	var sv = SV.new()
	_space.add_child(sv)
	sv.setup(unit, home, true)
	sv.set_process(false)
	sv.bob_seed = 3.0
	sv.snap_to(home, SV.yaw_of(0))
	var wing := bool(unit["squadron"])
	if wing:
		sv.hull.set_process(false)
		for craft in sv.hull.craft:
			if str(craft.get_meta("model_code", "")) == "" and not rehearse:
				_problem("the %s %s flew as the code-built craft, not an installed model" % [unit["fac"], unit["tpl"]])
				break
	_pilot.views = {unit["id"]: sv}
	_pilot.VU = {unit["id"]: unit}
	_pilot._set_rest_band(unit, sv)
	var fx = FX.new()
	_space.add_child(fx)
	fx.manual = true
	fx.setup({"camera": _cam, "quality": "max", "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 4387})
	var info := {"faction": unit["fac"], "cls": unit["cls"], "size": unit["size"], "squadron": wing, "flagship": false, "code": sv.code}
	if wing or not sv.a4:
		info["meshes"] = sv.meshes
	if not wing:
		sv.fx_engines = true
		sv.set_fallback_drive(0.0)
	fx.add_ship(unit["id"], sv, info)
	_cam.a = -PI / 2.0
	_cam.b = 0.98
	_cam.fov = 45.0
	_cam.r = cam_r
	# Close in, look at the stern, where the trail starts. A wing flies WING above the board and the camera cannot rise to it,
	# so pan past it instead: that drops it from the frame's top edge to the upper middle.
	var look := Vector3(-5.0, 0.0, -BATTLE_GD.ALT_BAND.WING) if wing else Vector3(-0.5 * sv.L, 0.0, 0.0)
	var flight: Dictionary = _pilot._glide_plan_data(sv, unit, path, false)
	if clip != "":
		_clip_open(clip, code, "camera %d" % int(cam_r))
	var span := home.distance_to(goal)
	var due := moments.duplicate()
	var t := 0.0
	var stopped := -1.0
	var n := 0
	while stopped < 0.0 or t - stopped < hold_s or not due.is_empty():
		if n == 30:
			sv.play_glide(flight["steps"], flight["unit_s"], flight["opts"])
		sv._process(STEP)
		if wing:
			sv.hull.step(STEP)
		else:
			fx.set_engine(unit["id"], BATTLE_GD.ENGINE_COLD if bool(sv.drive_cold) else _pilot._drive_level(float(sv.thrust)) * float(sv.drive_swell()))
		fx.step(STEP)
		_world.step(STEP)
		_board.set_focus(sv.position)
		_cam.t = sv.visual_position() + look if cam_r <= 60.0 else (home + goal) * 0.5
		_cam.t.y = 0.0   # the player's camera never leaves the board plane
		_cam.snap()
		t += STEP
		n += 1
		if n > 30 and stopped < 0.0 and not sv.burning():
			stopped = t
		if stopped < 0.0 and t > FLIGHT_LIMIT_S:
			_problem("%s was still flying after %d s" % [code, int(FLIGHT_LIMIT_S)])
			break
		if t > FLIGHT_LIMIT_S + hold_s + 5.0:
			_problem("%s never reached %s" % [code, due[0][2] if not due.is_empty() else "the end of its hold"])
			break
		var keep := clip != "" and n % 2 == 0
		if not keep and due.is_empty():
			await _drawn()
			continue
		var img := await _shot(_vp)
		if keep:
			_clip_frame(img)
		if due.is_empty():
			continue
		var when = due[0][1]
		var ready := false
		if when is String:
			ready = stopped >= 0.0 if when == "stop" else home.distance_to(sv.position) > span * 0.55
		else:
			ready = stopped >= 0.0 and t - stopped >= float(when)
		if ready:
			var row: Array = due.pop_front()
			var at: Vector2 = _cam.unproject_position(sv.visual_position() + Vector3(-0.5 * sv.L, 0.0, 0.0))
			_still(img, "%s_%s_%s.png" % [sheet, code, row[0]], sheet, code, row[2], _crop_at(at, Vector2(1280, 720) if cam_r <= 60.0 else Vector2(640, 360)))
	if clip != "":
		_clip_close()
	receipt["facts"]["%s_c%d_flight_s" % [code, int(cam_r)]] = snappedf(stopped - 0.5, 0.01)
	fx.remove_ship(unit["id"])
	_space.remove_child(fx)
	fx.queue_free()
	_pilot.views.clear()
	_pilot.VU.clear()
	sv.queue_free()
	await _frames(2)


# A crop of this size round a point of the picture, slid back inside the frame when the point is near an edge.
func _crop_at(point: Vector2, size: Vector2) -> Rect2:
	return Rect2((point - size * 0.5).clamp(Vector2.ZERO, Vector2(res) - size).round(), size)


func _craft_trails() -> void:
	var api := API.new()
	if api.load_rules() != "":
		_problem("the rules did not load")
		return
	if not await _build_stage():
		return
	for row in group["rows"]:
		var fac := str(row["fac"])
		var kind := str(row["kind"])
		var has_wing: bool = api.R.jt(api.R.FACTIONS[fac].get("sq"))
		if has_wing != (kind != ""):
			_problem("%s %s strike craft in the rules now; its row in where_ryan_plays.json is out of date" % [fac, "has" if has_wing else "has no"])
			continue
		for cam_r in group["cams"]:
			var unit := {"id": "trail_" + fac, "fac": fac, "cls": "Squadron", "tpl": kind, "size": 0.2, "squadron": true}
			var code := "%s_%s" % [fac, kind]
			var label := "camera %d" % int(cam_r)
			if kind == "":
				unit = _warship(api, str(row["tpl"]), "trail_" + fac)
				code = str(row["code"])
				label += ", no strike craft in the rules, drive trail"
			unit.merge({"facing": 0, "q": 0, "r": 0, "side": "player", "hp": 100, "maxHp": 100})
			await _fly(unit, code, float(cam_r), 0.0, [["way", "way", label]], "", "craft_trails_c%d" % int(cam_r))
	_drop_stage()


func _stopped_wake() -> void:
	var api := API.new()
	if api.load_rules() != "":
		_problem("the rules did not load")
		return
	if not await _build_stage():
		return
	var hold := float(group["hold_s"])
	for cam_r in group["cams"]:
		var unit := _warship(api, str(group["tpl"]), "wake")
		unit.merge({"facing": 0, "q": 0, "r": 0, "side": "enemy", "hp": 100, "maxHp": 100})
		await _fly(unit, str(group["code"]), float(cam_r), hold,
			[["way", "way", "under way"], ["stop", "stop", "stopped"], ["half", hold * 0.5, "%d s after the stop" % int(hold * 0.5)],
			["held", hold, "%d s after the stop" % int(hold)]], "wake_c%d" % int(cam_r), "stopped_wake_c%d" % int(cam_r))
	_drop_stage()


func _warship(api, tpl: String, id: String) -> Dictionary:
	var hull: Dictionary = api.R.HULLS[tpl]
	return {"id": id, "fac": hull["fac"], "cls": hull["cls"], "tpl": tpl, "size": float(hull["size"]), "squadron": false}


# ---------------------------------------------------------------- the two kill clips

# A real battle, staged: open space, the target at arm's length with one hull point and its shields down, everyone else
# where the rules put them. The shot, its damage and its events are the rules' own.
func _staged_rules(at: Dictionary) -> Dictionary:
	var api := API.new()
	if api.load_rules() != "":
		return {}
	api.structured_events = true
	api.new_battle_scenario(group["scenario"])
	var R = api.R
	if api.phase != "player":
		return {}
	var shooter = null
	var target = null
	for u in R.caps("player"):
		if shooter == null and str(u["tpl"]) == str(group["shooter"]): shooter = u
	for u in R.caps("enemy"):
		if target == null and str(u["tpl"]) == str(group["target"]): target = u
	if shooter == null or target == null:
		return {}
	R.B["terrain"].clear()
	var hexes: Array = R.boardHexes()
	var middle: Dictionary = hexes[hexes.size() / 2]
	var dir: Array = R.DIRS[int(at["bearing"])]
	var q := float(middle["q"]) + float(at["range"]) * float(dir[0])
	var r := float(middle["r"]) + float(at["range"]) * float(dir[1])
	if not R.onBoard(q, r):
		return {}
	for u in R.B["units"]:
		if is_same(u, shooter) or is_same(u, target): continue
		if R.hdist(u, middle) < 2 or R.hdist(u, {"q": q, "r": r}) < 2: return {}
	shooter.merge({"q": middle["q"], "r": middle["r"], "facing": 0}, true)
	target.merge({"q": q, "r": r, "facing": 3, "hp": 1, "shp": 0}, true)
	R.syncShields(target)
	api._enter()
	api._leave(true)   # the board moved under the rules' caches
	return {"api": api, "shooter": shooter, "target": target}


# "" when these events are one volley by the shooter that kills the target and ends the battle only if it should.
func _volley_fault(events: Array, shooter: String, target: String) -> String:
	var fires := events.filter(func(e): return e.get("t") == "fire")
	var deaths := events.filter(func(e): return e.get("t") == "death")
	var ends := events.filter(func(e): return e.get("t") == "end")
	if fires.size() != 1 or str(fires[0]["unit"]) != shooter or str(fires[0]["target"]) != target:
		return "%d volleys were fired, not one" % fires.size()
	if deaths.size() != 1 or str(deaths[0]["unit"]) != target:
		return "%d ships died, not the target alone" % deaths.size()
	if ends.is_empty() == bool(group["ends_battle"]):
		return "the battle %s" % ("went on" if ends.is_empty() else "ended")
	if not ends.is_empty() and str(ends[0].get("result")) != "win":
		return "the battle was not won"
	return ""


# The bearing, weapon and seed whose single volley does it, tried on rules alone before any battle is drawn. A broadside
# comes first: a lance opens its own cut-in, which would stand in front of the kill camera's.
func _plan_kill() -> Dictionary:
	for broadside in [true, false]:
		for reach in [3, 2, 4]:
			for bearing in 6:
				var at := {"range": reach, "bearing": bearing}
				var look := _staged_rules(at)
				if look.is_empty(): continue
				for wi in (look["shooter"]["weapons"] as Array).size():
					var gun: Dictionary = look["shooter"]["weapons"][wi]
					if (str(gun["k"]) == "battery") != broadside or not look["api"].R.canFire(look["shooter"], gun, look["target"]): continue
					for dice in range(1, 5):
						var trial := _staged_rules(at)
						var by := str(trial["shooter"]["id"])
						var victim := str(trial["target"]["id"])
						trial["api"].take_events()
						trial["api"].R.rng.rnd_seed(dice)
						trial["api"].fire(by, wi, victim)
						if _volley_fault(trial["api"].take_events(), by, victim) == "":
							at.merge({"weapon": wi, "dice": dice, "gun": str(gun["id"])})
							return at
	return {}


func _battle_idle(b) -> bool:
	return not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" and not b._threat_busy \
		and (b.world == null or int(b.world.pending_bakes) == 0)


# Waits by the clock, not by frames: the threat map is worked out on another thread, and on a busy PC that takes far more
# frames than on a quiet one.
func _wait_idle(b) -> bool:
	var waited := Time.get_ticks_msec()
	while not _battle_idle(b):
		if Time.get_ticks_msec() - waited > IDLE_LIMIT_MS:
			_problem("the battle was not ready for the player's shot after %d s" % int(IDLE_LIMIT_MS / 1000.0))
			return false
		await process_frame
	return true


func _kill() -> void:
	var shot := _plan_kill()
	if shot.is_empty():
		_problem("no single volley from %s kills %s" % [group["shooter"], group["target"]])
		return
	receipt["facts"]["shot"] = shot
	var staged := _staged_rules(shot)
	var api = staged["api"]
	var by := str(staged["shooter"]["id"])
	var victim := str(staged["target"]["id"])
	var b = BATTLE.instantiate()
	b.external = true
	b.kill_cam = true
	b.args["no-tips"] = true
	root.add_child(b)
	b.battle_cfg = group["scenario"]
	b.begin_with(api)
	if not await _wait_idle(b):
		return
	var big: Dictionary = b.VU.get(victim, {})
	if float(big.get("size", 0.0)) < float(group["min_size"]) and not bool(big.get("flagship", false)):
		_problem("%s is too small for the kill camera" % group["target"])
		return
	if b.views[victim].code != str(group["code"]) and not rehearse:
		_problem("the target drew as %s, not %s" % [b.views[victim].code, group["code"]])
	b.select(by, "roster")
	for i in 90:
		await process_frame
	if not await _wait_idle(b):   # selecting starts the threat map again. Done here, the clip has no gap before the shot
		return
	b.recording_cue.connect(_on_cue)
	_clip_open(str(group["id"]), str(group["code"]), str(group["title"]))
	var sheet := str(group["id"])
	for n in clip_fps:
		await _drawn()
		var img := await _shot(root)
		_clip_frame(img)
		if n == 0:
			_still(img, sheet + "_1_before.png", sheet, str(group["code"]), "before the volley")
	# hold keeps the picture waiting while the rules' answer is checked: one volley, one death
	b.hold = true
	var fired := false
	var gun := int(shot["weapon"])
	if await _wait_idle(b):
		api.R.rng.rnd_seed(int(shot["dice"]))
		fired = b._cmd(func() -> bool: return api.fire(by, gun, victim))
	var fault := _volley_fault(b.batches[0]["events"], by, victim) if fired and not b.batches.is_empty() else "the volley was refused"
	b.hold = false
	if fault != "":
		_problem("the live battle did not play the planned kill: " + fault)
		_clip_close()
		return
	# [still, is it time, label]. Each is taken a few frames after its cue, when the picture shows it.
	var due := [["2_kill_camera", _cue_seen.bind("cut_start"), "the kill camera"],
		["3_core", func() -> bool: return core_gone(b.gfx, victim), "the core goes"],
		["4_camera_back", _cue_seen.bind("cut_end"), "the camera comes back"]]
	if bool(group["ends_battle"]):
		due.append(["5_end_screen", func() -> bool: return is_instance_valid(b.hud.endcard), "the end screen"])
	var tail := int(float(group["tail_s"]) * clip_fps)
	var after := -1   # clip frames since the end screen appeared, or since the battle settled
	var since := 0
	while after < tail and int(_clip["frames"]) < int(SETTLE_LIMIT_S * clip_fps):
		await _drawn()
		var img := await _shot(root)
		_clip_frame(img)
		var settled: bool = is_instance_valid(b.hud.endcard) if bool(group["ends_battle"]) else not b.busy and b.batches.is_empty()
		if after >= 0 or settled:
			after += 1
		if not due.is_empty() and due[0][1].call():
			if since == 0:
				receipt["facts"]["%s_frame" % due[0][0]] = int(_clip["frames"]) - 1
			since += 1
			if since > 5:
				var row: Array = due.pop_front()
				since = 0
				_still(img, "%s_%s.png" % [sheet, row[0]], sheet, str(group["code"]), row[2])
	if after < tail:
		_problem("the %s never came" % ("end screen" if bool(group["ends_battle"]) else "end of the kill"))
	if not _cue_seen("cut_start"):
		_problem("the kill camera never opened")
	for row in due:
		_problem("the clip ended before %s" % row[2])
	receipt["facts"]["clip_s"] = snappedf(float(_clip["frames"]) / clip_fps, 0.01)
	_clip_close()


# True once a ship's core has really gone off. fx.death() writes the planned time of the core as soon as the ship dies and
# keeps death_core_pending set until it fires (fx.gd resolve_death_core), so a core time by itself proves nothing.
static func core_gone(gfx, id: String) -> bool:
	var ship = gfx.ship(id)
	var core := float(gfx.death_core_at(id))
	return core >= 0.0 and float(gfx.now) >= core and (ship == null or not ship.death_core_pending)


func _on_cue(kind: String, text: String) -> void:
	if not _clip.is_empty():
		_clip["cues"].append({"frame": int(_clip["frames"]), "kind": kind, "text": text})


# cut_start counts only as the kill camera's own cue. cut_end counts only after it.
func _cue_seen(kind: String) -> bool:
	var open := false
	for cue in _clip.get("cues", []):
		if cue["kind"] == "cut_start":
			open = str(cue["text"]).begins_with("kill:")
		if open and cue["kind"] == kind:
			return true
	return false


# ---------------------------------------------------------------- selftest

class FakeShip extends RefCounted:
	var death_core_pending := false

class FakeEffects extends RefCounted:
	var now := 0.0
	var core := -1.0
	var dying: FakeShip = null
	func ship(_id: String) -> FakeShip:
		return dying
	func death_core_at(_id: String) -> float:
		return core


# --selftest: the two checks a good capture cannot prove about itself. No battle, no picture, no window.
func _selftest() -> void:
	var wrong: Array[String] = []
	for row in [["grey", Color8(40, 40, 40), 0, "is blank"], ["black", Color8(0, 0, 0), 0, "is blank"],
			["one blue tint", Color8(15, 26, 63), 0, "is blank"], ["one orange tint", Color8(240, 120, 10), 0, "is blank"],
			["a tint with 2 levels of noise", Color8(15, 26, 63), 2, "is blank"], ["a tint with a faint blue ramp", Color8(15, 26, 63), 20, ""]]:
		var img := Image.create(256, 144, false, Image.FORMAT_RGB8)
		img.fill(row[1])
		for x in 256:
			for y in 144:
				img.set_pixel(x, y, Color8(row[1].r8, row[1].g8, row[1].b8 + int(row[2]) * x / 255))
		if image_fault(img) != row[3]:
			wrong.append("a picture of %s: '%s'" % [row[0], image_fault(img)])
	if image_fault(null) != "is missing":
		wrong.append("no picture was not missed")
	# [what, effect clock, core time, still pending, ship still there, the core has gone]
	for row in [["planned, not fired", 5.0, 7.0, true, true, false], ["its time has come, not fired", 7.5, 7.0, true, true, false],
			["fired", 7.0, 7.0, false, true, true], ["fired, ship retired", 9.0, 7.0, false, false, true],
			["planned, ship retired", 5.0, 7.0, false, false, false], ["no core", 5.0, -1.0, false, true, false]]:
		var fx := FakeEffects.new()
		fx.now = row[1]
		fx.core = row[2]
		if row[4]:
			fx.dying = FakeShip.new()
			fx.dying.death_core_pending = row[3]
		if core_gone(fx, "x") != row[5]:
			wrong.append("core %s: %s" % [row[0], not row[5]])
	# The group folder, in the throwaway profile: new once, then never again. A file or stamp already there is never written over.
	var home := ProjectSettings.globalize_path("user://where_ryan_plays_selftest_%d" % int(Time.get_unix_time_from_system() * 1000.0))
	out = home
	if _take_folder("a") != "" or out != home.path_join("a"):
		wrong.append("a new folder was refused")
	for name in ["there.png", "stamp.png.provenance.json"]:
		FileAccess.open(out.path_join(name), FileAccess.WRITE).close()
	for row in [["there.png", false], ["stamp.png", false], ["free.png", true]]:
		if _new(row[0]) != row[1]:
			wrong.append("%s is %s" % [row[0], "not new" if row[1] else "new"])
	out = home
	if _take_folder("a") == "":
		wrong.append("a folder with files in it was taken again")
	out = home
	DirAccess.make_dir_absolute(home.path_join("empty"))
	if _take_folder("empty") == "":
		wrong.append("an empty folder that was already there was taken")
	if _real(home.path_join("a")) != home.path_join("a"):
		wrong.append("a plain folder leads to " + _real(home.path_join("a")))
	for text in wrong:
		printerr("WHERE_RYAN_PLAYS selftest: " + text)
	print("WHERE_RYAN_PLAYS_SELFTEST_%s" % ("OK" if wrong.is_empty() else "FAILED"))
	quit(0 if wrong.is_empty() else 4)
