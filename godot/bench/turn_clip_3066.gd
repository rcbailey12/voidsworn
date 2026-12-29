extends SceneTree
# Issue 3066 (R554): the PC clip for gentle turns, control vs head (OPUS3066_TURNS.bat runs it on both commits).
# Each route flies on the battle board (render/board.gd's own hex grid over a 7-ring disk) under the battle's world
# (world/world.gd: the Hollow Sun sky, planet and lights, the battle grade), with the effects system on (fx.gd: drive
# plume, jets). The move goes through battle.gd's real plan adapter (_glide_plan_data: steps, pace, bank, clearance) and
# ShipView.play_glide, stepped at 60 Hz on a fixed clock, drawn at 30 fps, 1920x1080, with a stamped label (side, route,
# camera, time since the order). Every ship gets the same idle seed (bob_seed 3.0) and RNG seed on both sides.
# Routes (Neon's spec on run 1, Dec 6): the Sunward cruiser V16_37 at its rules size on the moves this PR changes
# (a 60 degree turn at the start, at the end, at both ends, a one-hex move that turns, a 90 degree bend), and the
# Sunward battleship V17_37 on a 60 degree mid-route bend (main banks it; R554 keeps capitals level); and, as filmed
# references that should match main, the cruiser's mid-route 60 degree bend, a 120 degree corner and a reversal.
# Every route prints one TURN3066 line with a digest of its motion (60 Hz positions, headings and bank) and the time
# it sat still at the start and the end, so the summary can tell a head that changes nothing from one that does.
# --numbers skips the drawing and the world (a headless proof of the same motion).
#   godot --path godot --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080
#     --script res://bench/turn_clip_3066.gd -- --out <dir> --tag "HEAD 1234abcd" [--routes a,b] [--cams 170,26]
#     [--seconds 9] [--numbers]
# Issue 4999: --routes drive --faction meridian (any fleet). One hex out of gas beside a rock and a parked hull.
# Issue 5042: --routes start60,one_hex60,reverse --faction chorus uses that fleet's cruiser and rules size.
# --routes ram_fc,ram_cc,ram_bf --faction sunward [--broadside] saves the four marked frames at 60 Hz.
const HT := preload("res://render/hull_table.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const LOOK := preload("res://render/look.gd")
const FX := preload("res://fx/fx.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const DIRS := [[1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
# "A" ahead, "S" slip to starboard, "T" turn to starboard, "U" turn to port
const ROUTES := {
	"ram_fc": {"steps": ["A", "A", "A"], "ship": "Frigate", "target": "Cruiser"},
	"ram_cc": {"steps": ["A", "A", "A"], "ship": "Cruiser", "target": "Cruiser"},
	"ram_bf": {"steps": ["A", "A", "A"], "ship": "Battleship", "target": "Frigate"},
	"drive": {"steps": ["A"], "ship": "cruiser"},
	"start60": {"steps": ["T", "A", "A", "A"], "ship": "cruiser"},
	"end60": {"steps": ["A", "A", "A", "T"], "ship": "cruiser"},
	"both60": {"steps": ["T", "A", "A", "T"], "ship": "cruiser"},
	"one_hex60": {"steps": ["T", "A"], "ship": "cruiser"},
	"bend90": {"steps": ["S", "A", "S", "A", "U", "A", "A"], "ship": "cruiser"},
	"bend60_mid_bb": {"steps": ["A", "T", "A", "A"], "ship": "battleship"},
	# references (Board, Dec 6 22:15: film every turn case): moves this PR does not change, so both sides should match:
	# the cruiser's mid-route 60 degree bend (main already curves it), a 120 degree corner and a reversal (both still
	# pivot at rest, R554)
	"bend60_mid": {"steps": ["A", "T", "A", "A"], "ship": "cruiser"},
	"bend120": {"steps": ["A", "A", "T", "T", "A", "A"], "ship": "cruiser"},
	"reverse": {"steps": ["A", "A", "T", "T", "T", "A"], "ship": "cruiser"},
}
const DEFAULT_ROUTES := "start60,end60,both60,one_hex60,bend90,bend60_mid_bb,bend60_mid,bend120,reverse"
# the rules' own templates and sizes (rules/data/tables.json): Vigil-class cruiser 0.76, Bastion-class battleship 0.95
const SHIPS := {
	"cruiser": {"cls": "Cruiser", "tpl": "penitent", "size": 0.76, "code": "V16_37"},
	"battleship": {"cls": "Battleship", "tpl": "cathedral", "size": 0.95, "code": "V17_37"},
}
const W := 1920
const H := 1080
const STEP := 1.0 / 60.0
const PARK_S := 0.5
const EXTRA_S := 5.0   # a glide still flying at --seconds gets up to this much more before the route fails
const BOB_SEED := 3.0
const RINGS := 7

class Rules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w

var args := {}
var _rules_cache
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
	var out := str(args.get("out", "user://turn_clip_3066"))
	DirAccess.make_dir_recursive_absolute(out)
	var routes := str(args.get("routes", DEFAULT_ROUTES)).split(",")
	args["drive_faction"] = SV.FactionIds.canon(str(args.get("faction", "sunward")).to_lower())
	if (routes.has("drive") or routes.has("start60") or routes.has("one_hex60") or routes.has("reverse")) \
			and SV.HT.code_for(args["drive_faction"], "Cruiser").is_empty():
		printerr("TURN3066 FAIL unknown cruiser faction")
		quit(1)
		return
	var cams := str(args.get("cams", "170,26")).split(",")
	var seconds := float(args.get("seconds", "9"))
	battle = BATTLE.new()
	if drawn:
		await _setup_view(routes.has("drive"))
	else:
		board = BOARD.new()
	battle.board = board
	var code := 0
	for route in routes:
		if not ROUTES.has(route):
			printerr("TURN3066 FAIL unknown route " + route)
			code = 1
			continue
		var numbers := {}
		for c in (cams if drawn else PackedStringArray(["0"])):
			var r: Dictionary = await _fly(route, float(c), seconds, out)
			if numbers.is_empty():
				numbers = r
				print("TURN3066 route=%s ship=%s digest=%s done=%s dur=%.2f still_start=%.2f still_end=%.2f end_err=%.4f yaw_err=%.5f bank=%.2f mass=%.2f unit_s=%.3f swing_back=%.2f slip=%.2f turn_after_stop=%.2f" % [
					route, r.code, r.digest, str(r.done), r.dur, r.still_start, r.still_end, r.end_err, r.yaw_err, r.bank, r.mass, r.unit_s, r.swing_back, r.slip, r.turn_after_stop])
			elif r.digest != numbers.digest:
				printerr("TURN3066 FAIL %s: camera %s flew a different motion (%s vs %s)" % [route, c, r.digest, numbers.digest])
				code = 1
			if not bool(r.done):
				printerr("TURN3066 FAIL %s: the glide is still flying at %.1f s" % [route, seconds + EXTRA_S])
				code = 1
			if drawn:
				print("TURN3066 frames route=%s cam=%s n=%d errors=%d" % [route, c, int(r.frames), int(r.frame_errors)])
				if int(r.frame_errors) > 0:
					code = 1
	print("TURN3066_DONE")
	if not drawn:
		board.free()
	battle.free()
	quit(code)


func _setup_view(drive: bool) -> void:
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
	LOOK.apply(env, key, fill, {"quality": "max"})
	key.directional_shadow_max_distance = 600.0
	cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	# the battle board: board.gd's own grid over a symmetric disk (centred on the origin, so hex_world matches the
	# numbers run's plain board)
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
	var terrain := {}
	if drive:
		terrain = {"0,-1": "rock", "0,0": "neb"}
		var neighbour := SV.new()
		world.add_child(neighbour)
		neighbour.setup({"id": "parked", "fac": "sunward", "cls": "Cruiser", "tpl": "penitent",
			"side": "player", "facing": 0, "q": 0, "r": 1}, board.hex_world(0, 1))
		neighbour.set_process(false)
	# the battle's world: sky with the Hollow Sun, planet, lights and grade, as battle.gd builds it
	if ResourceLoader.exists("res://world/world.gd"):
		wld = load("res://world/world.gd").new()
		wld.name = "World"
		world.add_child(wld)
		wld.build({"map": {}, "terrain": terrain, "units": [{"q": -3, "r": -2}, {"q": 3, "r": 2}], "round": 1},
			{"biome": {"rock": "stone", "planet": 4}, "fac": "hullbreakers", "hex_world": board.hex_world, "camera": cam,
			"environment": env, "quality": "max", "seed": 7, "key_light": key, "sky_stage": 1})
		var t0 := Time.get_ticks_msec()
		await process_frame
		while int(wld.pending_bakes) > 0 and Time.get_ticks_msec() - t0 < 120000:
			await process_frame
		if int(wld.pending_bakes) > 0:
			printerr("TURN3066 warning: the world bake is still pending after 120 s")
		LOOK.battle_grade(env, "deadstar" if bool(wld.setting["deadstar"]) else str(wld.setting["region"]))
		print("TURN3066 world region=%s" % str(wld.setting.get("region", "?")))
	else:
		printerr("TURN3066 warning: no world/world.gd, plain background")
	for k in 60:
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


static func route_path(name: String) -> Array:
	var q := 0
	var r := 0
	var f := 0
	var out: Array = []
	for s in ROUTES[name]["steps"]:
		if s == "T" or s == "U":
			f = (f + (1 if s == "T" else 5)) % 6
			out.append({"q": q, "r": r, "f": f, "rot": true})
			continue
		var df: int = {"A": f, "S": (f + 1) % 6}[s]
		q += int(DIRS[df][0])
		r += int(DIRS[df][1])
		var st := {"q": q, "r": r, "f": f}
		if s == "S":
			st["slip"] = 1
		out.append(st)
	return out

func _fleet_spec(cls: String) -> Dictionary:
	var fac: String = args["drive_faction"]
	if HT.code_for(fac, cls).is_empty():   # fleets without battleships receive a Sunward charge
		fac = "sunward"
	if _rules_cache == null:
		_rules_cache = HT.RULES.new()
		_rules_cache.load_tables(HT.RULES.TABLES_PATH)
	for tpl in _rules_cache.HULLS:
		var row: Dictionary = _rules_cache.HULLS[tpl]
		if row.get("fac") == fac and row.cls == cls:
			return {"fac": fac, "cls": cls, "size": row.size, "code": HT.code_for(fac, cls), "tpl": tpl}
	return {}

func _fly(route: String, r_cam: float, seconds: float, out: String) -> Dictionary:
	var path := route_path(route)
	var ram: bool = ROUTES[route].has("target")
	var ship: Dictionary = _fleet_spec(ROUTES[route].ship) if ram else SHIPS[ROUTES[route]["ship"]]
	if route in ["start60", "one_hex60", "reverse"] and args["drive_faction"] != "sunward":
		ship = _fleet_spec("Cruiser")
	var faction: String = args["drive_faction"] if route == "drive" else ship.get("fac", "sunward")
	if route == "drive":
		ship = ship.duplicate()
		ship.code = SV.HT.code_for(faction, "Cruiser")
		ship.tpl = ""
	var u := {"id": "v3066", "fac": faction, "cls": ship.cls, "tpl": ship.tpl, "code": ship.code, "facing": 0,
		"size": ship.size, "q": 0, "r": 0, "side": "player", "hp": 100, "maxHp": 100, "squadron": false}
	seed(2070)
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
	var cells: Array = [board.hex_world(0, 0)]
	var keys := {"0,0": true}
	for st in path:
		if not st.has("rot"):
			cells.append(board.hex_world(st["q"], st["r"]))
			keys["%d,%d" % [st["q"], st["r"]]] = true
	if drawn:
		board.set_reach(keys)
		fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"camera": cam, "quality": "max", "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 20261206})
		sv.fx_engines = true
		sv.set_fallback_drive(0.0)
		var info := {"faction": u.fac, "cls": u.cls, "size": u.size, "squadron": false, "flagship": false, "code": sv.code}
		if not sv.a4:
			info["meshes"] = sv.meshes
		fx.add_ship(u.id, sv, info)
		fx.set_engine(u.id, BATTLE.ENGINE_IDLE)
	var target: SV
	if ram:
		var victim := u.duplicate()
		victim.merge(_fleet_spec(ROUTES[route].target), true)
		victim.merge({"id": "plate", "q": path.size() + 1, "side": "enemy", "facing": 1 if args.has("broadside") else 0}, true)
		target = SV.new()
		holder.add_child(target)
		target.setup(victim, board.hex_world(victim.q, 0))
		target.set_process(false)
		target.bob_seed = BOB_SEED
		battle.views.plate = target
		battle.VU.plate = victim
		battle._set_rest_band(victim, target)
		if drawn:
			target.fx_engines = true
			target.set_fallback_drive(0.0)
			fx.add_ship("plate", target, {"faction": victim.fac, "cls": victim.cls, "size": victim.size, "code": target.code,
				"cut_on_arrival": false})
		else:
			sv._attach_hull()
			target._attach_hull()
	var data: Dictionary = battle._glide_plan_data(sv, u, path, ram, "plate" if ram else "")
	var centre := Vector3.ZERO
	for c: Vector3 in cells:
		centre += c
	centre /= float(cells.size())
	var dir := "%s/%s_c%d" % [out, route, int(r_cam)]
	if ram:
		dir += "_%s_%s%s" % [sv.code, target.code, "_side" if args.has("broadside") else ""]
	if drawn:
		DirAccess.make_dir_recursive_absolute(dir)
		cam.a = -PI / 2.0
		cam.b = 0.98
		cam.fov = 45.0
		cam.r = r_cam
		cam.t = Vector3(centre.x, 0, centre.z) if r_cam > 60.0 else sv.visual_position()
		cam.t.y = 0.0
		cam.snap()
	var total := int(round((PARK_S + seconds) / STEP))
	var limit := int(round((PARK_S + seconds + EXTRA_S) / STEP))
	var started := false
	var trace := PackedFloat32Array()
	var frames := 0
	var frame_errors := 0
	var t := 0.0
	var start_pos: Vector3 = sv.position
	var still_start := 0.0
	var moved := false
	var bank := 0.0
	var finished_at := -1.0
	var hw: float = board.HW
	var tag := str(args.get("tag", "?"))
	var n := 0
	var order_frame := -1
	var hit_frame := -1
	while n < total or (finished_at < 0.0 and n < limit):
		if not started and t >= PARK_S:
			sv.play_glide(data.steps, data.unit_s, data.opts)
			started = true
			order_frame = n
		if ram:
			target._process(STEP)
		sv._process(STEP)
		t += STEP
		if started:
			trace.append(snappedf(sv.position.x, 0.001))
			trace.append(snappedf(sv.position.z, 0.001))
			trace.append(snappedf(float(sv.cur_yaw), 0.0001))
			trace.append(snappedf(float(sv.bank), 0.0001))
			bank = maxf(bank, absf(rad_to_deg(float(sv.bank))))
			if not moved:
				if Vector2(sv.position.x - start_pos.x, sv.position.z - start_pos.z).length() > 0.05 * hw:
					moved = true
				else:
					still_start += STEP
			if finished_at < 0.0 and not sv.burning():
				finished_at = t - PARK_S
				if ram:
					hit_frame = n
					total = hit_frame + 19
					sv.ram_hit()
					if drawn:
						fx.volley(u.id, "torp", "plate", {"weapon_id": "ram", "shots": [true],
							"hits": [{"shield": 0, "hull": 9, "section": "mid", "crit": false}]})
		if drawn:
			fx.set_engine(u.id, BATTLE.ENGINE_COLD if bool(sv.drive_cold) else _drive_level(float(sv.thrust)) * float(sv.drive_swell()))
			fx.step(STEP)
			if wld != null and wld.has_method("step"):
				wld.step(STEP)
			board.set_focus(sv.position)
			if r_cam <= 60.0:
				cam.t = sv.visual_position()
				if ram:
					cam.t.x += hw * 0.5
				cam.t.y = 0.0
				cam.snap()
			label.text = "%s   %s   %s   cam %d   t = %.2f s" % [tag, route, ship.code, int(r_cam), maxf(t - PARK_S, 0.0)]
			var capture := n % 2 == 1
			if ram:
				var left: float = sv.path_dur * (1.0 - sv.gl_p)
				var before := hit_frame < 0 and left > STEP and left <= 2.0 * STEP
				var beat := "Execution" if before or n == hit_frame else ("Recovery" if hit_frame >= 0 else "Anticipation")
				label.text += "   vs %s   %s" % [target.code, beat]
				capture = (started and n == order_frame + 8) or before or n == hit_frame or (hit_frame >= 0 and n == hit_frame + 18)
				if capture:
					print("RAM3066 %s f_%04d %s step=%d" % [dir, frames, beat, n])
			await RenderingServer.frame_post_draw
			if capture:
				# Artoo on d374895d: a frame that cannot be grabbed or written fails the route (the report also checks the
				# numbered sequence against the frame count printed below)
				var img := vp.get_texture().get_image()
				var err := ERR_CANT_ACQUIRE_RESOURCE
				if img != null and not img.is_empty():
					img.convert(Image.FORMAT_RGB8)
					err = preload("res://tools/picture_provenance.gd").save_png(img, "%s/f_%04d.png" % [dir, frames], PICTURE.capture_stage())
				if err != OK:
					frame_errors += 1
					printerr("TURN3066 FAIL %s c%d: frame %d not saved (error %d)" % [route, int(r_cam), frames, err])
				frames += 1
		n += 1
	# how long the hull sat within 0.05 hex of its end hex before the move was over (a stop-and-pivot at the end)
	var still_end := 0.0
	var end: Vector3 = cells[-1]
	var k := trace.size() - 4
	var last_n := int(round(finished_at / STEP)) if finished_at >= 0.0 else trace.size() / 4
	k = mini(k, (last_n - 1) * 4)
	var sat := 0
	while k >= 0 and Vector2(trace[k] - end.x, trace[k + 1] - end.z).length() <= 0.05 * hw:
		k -= 4
		sat += 1
	still_end = sat * STEP if finished_at >= 0.0 else 0.0
	var keep := int(maxf(finished_at, 0.0) / STEP) * 16 + 16
	# Neon on 3066 r4: the heading's shape. swing_back is the biggest stretch the nose turns back against its own previous
	# swing (an overshoot swung back, or a wrong-way swing before the turn), in degrees; slip is how far the course runs
	# off the nose (either side) while the hull moves over a quarter of its top speed (issue 1581's skid); turn_after_stop
	# is how long the nose still turns once the hull has all but stopped at the end (the end creep)
	var heads := PackedFloat32Array()
	var speeds := PackedFloat32Array()
	var courses := PackedFloat32Array()
	var nf := trace.size() / 4
	var h_un := 0.0
	for i in nf:
		var y := float(trace[i * 4 + 2])
		h_un = y if i == 0 else h_un + angle_difference(float(trace[(i - 1) * 4 + 2]), y)
		heads.append(h_un)
		var dx := float(trace[i * 4]) - (float(trace[(i - 1) * 4]) if i > 0 else start_pos.x)
		var dz := float(trace[i * 4 + 1]) - (float(trace[(i - 1) * 4 + 1]) if i > 0 else start_pos.z)
		speeds.append(Vector2(dx, dz).length() / STEP)
		courses.append(atan2(-dz, dx))
	var vpk := 0.0
	for v in speeds:
		vpk = maxf(vpk, v)
	# (the heading split into monotone runs, a run ending once the nose has come back 0.3 degrees off its extreme; a
	# run against the move's net turn is a swing back: 0 for a clean turn. A straight move counts any run.)
	var swing_back := 0.0
	var net := heads[nf - 1] - heads[0] if nf > 0 else 0.0
	var runs: Array = []
	var anchor := heads[0] if nf > 0 else 0.0
	var ext := anchor
	var dir_r := 0.0
	for i in range(1, nf):
		var h := heads[i]
		if dir_r == 0.0:
			if absf(h - anchor) > deg_to_rad(0.3):
				dir_r = signf(h - anchor)
				ext = h
		elif (h - ext) * dir_r > 0.0:
			ext = h
		elif absf(h - ext) > deg_to_rad(0.3):
			runs.append(ext - anchor)
			anchor = ext
			ext = h
			dir_r = -dir_r
	if dir_r != 0.0:
		runs.append(ext - anchor)
	for rr: float in runs:
		if absf(net) < deg_to_rad(1.0) or signf(rr) != signf(net):
			swing_back = maxf(swing_back, rad_to_deg(absf(rr)))
	var slip := 0.0
	for i in nf:
		if speeds[i] > 0.25 * vpk:
			slip = maxf(slip, absf(rad_to_deg(angle_difference(heads[i], courses[i]))))
	var stop_i := nf - 1
	while stop_i > 0 and speeds[stop_i] < 0.02 * vpk:
		stop_i -= 1
	var turn_i := nf - 1
	while turn_i > 0 and absf(heads[turn_i] - heads[turn_i - 1]) < deg_to_rad(0.02):
		turn_i -= 1
	var turn_after_stop := maxf(turn_i - stop_i, 0) * STEP
	if args.has("trace"):
		var f := FileAccess.open("%s/%s_trace.csv" % [out, route], FileAccess.WRITE)
		if f != null:
			f.store_line("t,x,z,heading_deg,course_deg,speed_of_peak")
			for i in nf:
				f.store_line("%.4f,%.3f,%.3f,%.3f,%.3f,%.4f" % [(i + 1) * STEP, trace[i * 4], trace[i * 4 + 1], rad_to_deg(heads[i]),
					rad_to_deg(heads[i] + angle_difference(heads[i], courses[i])) if speeds[i] > 0.01 * vpk else rad_to_deg(heads[i]), speeds[i] / maxf(vpk, 1e-6)])
			f.close()
	var digest := trace.to_byte_array().slice(0, keep).hex_encode().md5_text().substr(0, 12)
	var res := {"digest": digest, "done": finished_at >= 0.0, "dur": finished_at, "still_start": still_start, "still_end": still_end,
		"end_err": Vector2(sv.position.x - end.x, sv.position.z - end.z).length(),
		"yaw_err": absf(angle_difference(float(sv.cur_yaw), SV.yaw_of(path[-1]["f"]))), "bank": bank,
		"mass": float(data.opts.mass), "unit_s": float(data.unit_s), "frames": frames, "frame_errors": frame_errors, "code": ship.code,
		"swing_back": swing_back, "slip": slip, "turn_after_stop": turn_after_stop}
	if drawn:
		if ram and frames != 4:
			res.frame_errors += 1
		if fx.has_method("remove_ship"):
			fx.remove_ship(u.id)
			if ram:
				fx.remove_ship("plate")
		world.remove_child(fx)
		fx.queue_free()
		board.set_reach({})
		await RenderingServer.frame_post_draw
	battle.views.clear()
	battle.VU.clear()
	if ram:
		target.queue_free()
	sv.queue_free()
	if not drawn:
		holder.queue_free()
	return res


# battle.gd's drive level (its engine feed), copied: the bench drives the plume the way the battle does
func _drive_level(thrust: float) -> float:
	var l := lerpf(BATTLE.ENGINE_IDLE, 2.0, thrust)
	if absf(l - 1.0) <= 0.05:
		l = 0.94 if l < 1.0 else 1.06
	return l
