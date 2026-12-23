extends Node
# Issue 351: the look bench. One standing capture set at the three real cameras (170 the battle camera, 60 the middle,
# 26 the closest the game allows; render/camera_rig.gd r and min_r), on a fixed seed and a fixed effect clock, so two
# runs of the same commit give the same pictures and a change shows only where it lands.
#
#   godot --path godot --fixed-fps 60 --disable-vsync --resolution 1920x1080 res://bench/look_bench.tscn -- --out DIR
#         [--part all|moments|fleet] [--only id1,id2] [--commit SHA] [--allow-blocks] [--no-warm] [--fleet-cams 170,110]
#         [--battle-grade] (use the live battle's regional colour grade in the comparison)
# --allow-blocks is for a cloud smoke run of the script only (no hulls there): it draws the blocks instead of stopping.
# --sound (issue 1238): the game's own death sounds play (audio/sfx.gd and audio/death_audio.gd, as the battle wires them)
# and the bench picture is shown in the window, so Godot's --write-movie FILE.avi records a clip with picture and sound.
#
# Parts:
#   moments  every row of bench/look_moments.json (weapons on a hull and on a shield, shield states, death classes, one
#            weapon on every weight, the eight PR 327 looks), each at the three cameras, as 30 frames a second strips:
#            DIR/moments/<id>__c<cam>.png (384x216 cells side by side with a provenance footer below them;
#            camera 170 is a 1 to 1 pixel crop).
#   props    (issue 1767, only when asked: --part props) the live board's stations and hulks at cameras 170 and 26 through
#            render/board.gd itself: DIR/props/<item>__c<cam>.png, 1280x720 at 1 to 1 (VS_1767_OLD=1 draws the old path).
#            A missing still, station or faction writes PROPS_FAILED.txt and exits 4 with no LOOK_BENCH_DONE line
#            (--props-smoke, for a cloud parse run with no pictures, lets it finish).
#   anchors  (issue 2861, only when asked: --part anchors) the installed pilot hulls at 26, 60 and 170 with attach
#            points and the live physics wireframe. One stamped sheet per row in --anchor-out (default DIR/anchors).
#   fleet    all 36 hulls of render/hull_table.gd AI_HULLS at the battle camera (170) at true pixel size over every
#            region's sky and a storm map (the sheet maker names the darkest and brightest by measurement):
#            DIR/fleet/<sky>/<nn>_<code>.png (400x240, 1 to 1).
#            --fleet-codes CODE[,CODE] --build-ships DIR checks and draws the named exports, including variants.
#            Fleet and build stills also carry the exact camera and hull pose in Blender's frame ("cycles", issue 4169), and
#            DIR/cycles_cameras.json lists them all, so a Cycles render of the same glb lines up pixel for pixel. The
#            Layer 1 comparison: --part fleet --fleet-skies world --fleet-cams 26,60,170 --fleet-codes H9_23,H10_23,H7_23,H4_11
#   build    the shared ship job's front/rear hero frames, using the same world and lights as moments.
#            --build-codes CODE[,CODE] --build-ships DIR checks gen against DIR/CODE/CODE.glb before drawing.
#            DIR from --out holds hero/<code>_hero_<front|rear>.jpg and their provenance sidecars.
# DIR/bench.json lists every still with its effect time, the run's settings and warnings. The last line is
# LOOK_BENCH_DONE. Stops with "LOOK_BENCH placeholder hull" (exit 3) if any ship would be drawn as a block (no built
# hull: a checkout without godot/gen), so a bench never quietly draws blocks (issue 281 run 6).
#
# Repeatability (the pattern of bench/scene_gate.gd --still and fx/test/vent_look_probe.gd):
#   - the effect clock is manual (fx.manual, one 1/60 s step per drawn frame), seeded (fx.rng 11 and the global RNG
#     2070 before every moment), and every worker job (hull damage rebuilds, death cuts) is waited for before each step;
#   - run with --fixed-fps 60: then the engine's own clock (shader TIME, physics, timers, world_living's clock) also
#     moves exactly 1/60 s per drawn frame, so wreck physics (R118, real time in the game) is frame-locked here;
#   - every part's world is built twice: the first build bakes; the second, on a fixed frame grid, reuses the bakes in
#     one frame, then a fixed 120 frames pass, so bake time on the PC shifts neither the shader clock nor the storm's;
#   - render/ship_view.gd draws its idle bob and station-keeping jets on the wall clock (Time.get_ticks_msec): the
#     bench turns ShipView processing off, so ships hold still (nothing else in a ShipView runs while parked).
#   - before the moments, a warm pass plays every row once at camera 170 and keeps nothing, so no pipeline is still
#     compiling (and drawn with Godot's general shader) while a kept still is taken;
#   - shake is off (as the audit probe); hit pause and death slow motion stay on (they are part of the look).
# The bench draws no hex grid and no HUD (world, ships and effects only); the battle scene with both is
# bench/scene_gate.tscn --still.

const FX := preload("res://fx/fx.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const HULL := preload("res://fx/fx_hull.gd")
const LSPLIT := preload("res://fx/fx_layers.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SV := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const CAPTURE_HULLS := preload("res://bench/capture_hulls.gd")
const LOOK := preload("res://render/look.gd")
const MM_TRIAL := preload("res://render/mm_trial.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const BL := preload("res://world/board_look.gd")
const LIVING := preload("res://world/world_living.gd")
const BLOCKERS := preload("res://world/blocker_visuals.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const WORLD_PATH := "res://world/world.gd"
const MOMENTS := "res://bench/look_moments.json"
const HEX_S := 10.0
const HEX_W := 17.320508
# issue 1877: --size WxH draws smaller (a cloud stand-in run on the software renderer); the PC keeps 1920x1080
var W := 1920
var H := 1080
const STEP := 1.0 / 60.0
var GRID := 900            # every part starts on a multiple of this many drawn frames (issue 2419: --grid N for a cloud run)
const FLEET_CELL := Vector2i(400, 240)
const HERO_SIZE := Vector2i(1920, 1080)
const HERO_RADIUS := 26.0
const HERO_VIEWS := {"front": -PI / 3.0, "rear": -2.0 * PI / 3.0}
const PICTURE := preload("res://tools/picture_provenance.gd")
# the skies of the fleet sheet: every region of world/world_sky.gd (each biome is picked so region_for lands on it), then a
# storm map. Which is darkest and brightest on screen is measured by the sheet maker (the region's own numbers do not say:
# PC run 1 showed the "deep" region, faintest by its numbers, brighter behind the ships than the "nebula" region).
const SKIES := [
	["frontier", {"rock": "stone", "planet": 4}, false],
	["nebula", {"rock": "crystal", "planet": 2}, false],
	["world", {"rock": "stone", "planet": 3}, false],
	["boneyard", {"rock": "iron", "planet": 5}, false],
	["deep", {"rock": "carbon", "planet": 6}, false],
	["storm", {"rock": "ice", "planet": 7}, true],        # the gate scene's storm region, ion storm hexes on the ship
]
const STORM_HEXES := ["0,0", "1,0", "-1,0", "0,1", "0,-1", "1,-1", "-1,1", "2,-1", "-2,1"]
# hulls with no faction and class of their own in the battle: drawn from their file at a stated length
# issue 2471: object lengths come from the one size law (render/hull_table.gd object_length), never a copy here

var args := {}
var out := ""
var vp: SubViewport
var world: Node3D
var env: Environment
var moment_key: DirectionalLight3D
var moment_key_bias: Vector2
var cam
var fx
var wld = null
var A = null
var T = null
var report := {"stills": [], "warnings": [], "parts": {}}
var _wound := {}   # issue 1741 (Artoo on 6fbf60fe): a wound-aimed row's open cutouts and pose, for its still's report entry
var cfg := {}
var steps := 0
var headless := false
var moment_deadstar := false
var failed := ""   # issue 1877 (Artoo on PR 1904): a failed clip or strict row fails the run (no LOOK_BENCH_DONE, exit 4)
var sfx: Node = null          # --sound only
var death_audio: Node = null
var _build_d_stub: Node = null   # only used when comparing Nova on a pre-2045 checkout
var key_light: DirectionalLight3D = null
# Issue 3904: a row may swing the camera round the ship ("cam_az": degrees from the broadside view toward the stern,
# "cam_pitch": degrees from straight down, default 56), so a thruster row can look into the bells like Ryan's shot9.
var _cam_az := 0.0
var _cam_pitch := 0.98
var _ssr_close := false
var _ssil_weight := 0.0
var _bench_units: Array = []
# Issue 3020 r2: the battle (battle.gd _process) sets the key's shadow reach each frame from the camera's distance and the
# farthest board hex; the bench kept a fixed 600, so its cascades were up to twice as coarse as the game's (a likely part of
# the sawtooth Neon saw on O1_37's grazing ridge in pc-out-3020r1). The bench has no board, so it takes the standard 30 x 22
# board's half diagonal (rules tables BW, BH, HEX_W, HEX_S), the board_far of a camera over the board's middle.
const BENCH_BOARD_FAR := 307.8


func _process(_dt: float) -> void:
	if key_light != null and cam != null and LOOK.ship_look_v2_enabled():
		key_light.directional_shadow_max_distance = LOOK.shadow_reach(float(cam.r), BENCH_BOARD_FAR)


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i]
		if k.begins_with("--"):
			k = k.substr(2)
			if i + 1 < a.size() and not a[i + 1].begins_with("--"):
				args[k] = a[i + 1]
				i += 1
			else:
				args[k] = true
		i += 1
	if args.has("preview-attacker"):
		OS.set_environment("PICTURE_PREVIEW_ASSET", "1")
	out = str(args.get("out", "user://look_bench"))
	if args.has("grid"):
		GRID = maxi(1, int(args["grid"]))
	if args.has("size"):
		var wh := str(args["size"]).split("x")
		W = int(wh[0])
		H = int(wh[1])
	DirAccess.make_dir_recursive_absolute(out)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	AudioServer.set_bus_mute(0, not args.has("sound"))
	if args.has("pilot-arm"):
		LOOK.pilot_arm_override = str(args["pilot-arm"])
	BL.set_look("cine", false)   # Ryan's board look (Nov 1), whatever user://board_look.cfg says; not saved
	_run.call_deferred()


func _bench_cinema() -> bool:
	return str(args.get("env-quality", "max")) == "max" \
		and (args.has("cinema") or OS.get_environment("VS_BATTLE_CINEMA") == "1")


func _log(s: String) -> void:
	print("[look_bench] " + s)


func _warn(s: String) -> void:
	report["warnings"].append(s)
	_log("WARNING " + s)


func _run() -> void:
	# issue 370: --moments FILE reads another rows file (a job's own rows, e.g. bench/look_moments_attach.json)
	var moments_path := str(args.get("moments", MOMENTS))
	var f := FileAccess.get_file_as_string(moments_path)
	var parsed = JSON.parse_string(f)
	if not (parsed is Dictionary):
		_log("ERROR cannot read " + moments_path)
		get_tree().quit(2)
		return
	cfg = parsed
	_canon_rows(cfg.get("rows", []))
	var only := str(args.get("only", "")).split(",", false)
	if not only.is_empty():
		var known := {}
		for row in cfg.get("rows", []):
			known[str(row["id"])] = true
		var unknown := PackedStringArray()
		for id in only:
			if not known.has(id) and not unknown.has(id):
				unknown.append(id)
		if not unknown.is_empty():
			_log("LOOK_BENCH_FAILED unknown --only row IDs in %s: %s" % [moments_path, ", ".join(unknown)])
			get_tree().quit(4)
			return
	# Issue 3018 run 8: a rows file that judges the layered effects (the Chorus rupture death, issue 3019) says so with
	# "layer_split": "all" (or a comma list). A run without those layers on draws the retired legacy effects instead and
	# would be judged as if it were the real look (FINAL3018R7 did), so it stops here before anything is drawn.
	var need_ls := str(cfg.get("layer_split", "")).strip_edges().to_lower()
	if not need_ls.is_empty():
		var want: Array = LSPLIT.LAYERS.duplicate() if need_ls == "all" else Array(need_ls.split(",", false)).map(func(x): return str(x).strip_edges())
		var missing: Array = want.filter(func(l): return not LSPLIT.on(l))
		if not missing.is_empty():
			print("LOOK_BENCH_FAILED the rows file needs layer split %s, but these layers are off: %s (set VS_LAYER_SPLIT=%s)" % [need_ls, ", ".join(missing), need_ls])
			get_tree().quit(4)
			return
	# Issue 426: a capital flash is 423 px, taller than the usual 216 px crop. Keep full source pixels at camera 170.
	# Single hits and longer windows make the flash/body clocks measurable without the next shell hiding them.
	if args.has("rebake"):
		cfg["cell"] = [640, 480]
		cfg["crop"] = {"170": [640, 480], "60": [1280, 960], "26": [1920, 1080]}
		for row in cfg["rows"]:
			if row.get("do", "") == "volley":
				row["shots"] = 1
				row["windows"] = [["impact", -0.07, 34]]
			elif row.get("do", "") == "death":
				row["windows"] = [["split", -0.03, 25]]
	var fm := FileAccess.open(out.path_join("moments.json"), FileAccess.WRITE)   # the rows this run used, for the sheet maker
	if fm != null:
		fm.store_string(JSON.stringify(cfg, " ") if args.has("rebake") else f)
		fm.close()
	report["commit"] = str(args.get("commit", ""))
	report["godot"] = Engine.get_version_info().get("string", "")
	report["adapter"] = RenderingServer.get_video_adapter_name()
	report["fixed_fps"] = Engine.get_physics_ticks_per_second()
	report["fleet_lighting"] = LOOK.fleet_lighting_enabled()   # issue 1679: which lighting this run drew (VS_FLEET_LIGHTING)
	report["battle_grade"] = args.has("battle-grade")
	report["pilot_arm"] = LOOK.pilot_arm()
	report["cinema"] = _bench_cinema()
	# issue 2398: which ship look and wound look this run drew, so the pilot sheet (tools/recipe/pilot_sheet.py) can refuse a
	# capture set taken with the V2 look off. The shared bench also runs on revisions without these switches: null there.
	var look: Variant = LOOK
	report["ship_look_v2"] = bool(look.ship_look_v2_enabled()) if look.has_method("ship_look_v2_enabled") else null
	var wflag: Variant = load("res://fx/fx_wounds_flag.gd") if ResourceLoader.exists("res://fx/fx_wounds_flag.gd") else null
	report["wounds_v2"] = bool(wflag.v2()) if wflag != null and wflag.has_method("v2") else null
	report["moments_sha256"] = FileAccess.get_sha256(moments_path)
	report["bench_sha256"] = FileAccess.get_sha256("res://bench/look_bench.gd")
	headless = DisplayServer.get_name() == "headless"
	if headless:
		_warn("headless display: no pictures are drawn (parse and load check only)")
	# every hull the bench will draw must be a real built hull, checked before anything is drawn
	var bad: Array = []
	var part := str(args.get("part", "all"))
	var build_inputs: Array[Dictionary] = []
	var fleet_inputs: Array[Dictionary] = []
	if part == "fleet" and args.has("build-ships"):
		fleet_inputs = _build_inputs("fleet-codes")
		if fleet_inputs.is_empty():
			_log("LOOK_BENCH_FAILED " + failed)
			get_tree().quit(4)
			return
	if part == "build":
		build_inputs = _build_inputs()
		if build_inputs.is_empty() or headless or PICTURE.capture_is_direction_check():
			_log("LOOK_BENCH_FAILED " + (failed if not failed.is_empty() else "build heroes need a real Forward+ render"))
			get_tree().quit(4)
			return
		W = HERO_SIZE.x
		H = HERO_SIZE.y
	var needed: Array = [] if part in ["build", "sky_hdr"] else CAPTURE_HULLS.needed(HT.AI_HULLS, cfg, part, only)
	if not fleet_inputs.is_empty():
		needed = fleet_inputs.map(func(item: Dictionary): return item["code"])
	if part == "anchors":
		needed = cfg.get("rows", []).map(func(row: Dictionary): return str(row.get("code", "")))
	for code in needed:
		if CAPTURE_HULLS.built_section(SV.manifest(), code).is_empty():
			bad.append(code)
	if not bad.is_empty() and args.has("allow-blocks"):
		_warn("--allow-blocks (a cloud smoke run only): no built hull for " + ", ".join(bad))
	elif not bad.is_empty():
		_placeholder("no built hull file for " + ", ".join(bad))
		return
	_setup_view()
	if args.has("sound"):
		_sound_setup()
	HULL.reset_late()   # issue 376: count only the shaders first built after a warm-up in this run
	if part == "all" or part == "fleet":
		await _fleet_part(fleet_inputs)
	if not MM_TRIAL.has_missing and (part == "all" or part == "moments"):
		await _moments_part(only)
	if part == "props":   # issue 1767 only (not in "all", so the standing sets do not change)
		await _props_part()
	if part == "build":
		await _build_part(build_inputs)
	if part == "anchors":
		# Keep the diagnostic out of standing capture and off the game's export path.
		var overlay = load("res://bench/anchor_overlay.gd").new()
		failed = await overlay.capture(self)
	if part == "sky_hdr":
		await _sky_hdr_part()
	report["pipelines_compiled"] = _pipelines()
	report["late_shaders_after_warmup"] = HULL.late_shader_count()
	report["late_shader_names"] = HULL.late_shader_names()
	_log("late shaders after warm-up (issue 376): %d; pipelines compiled in this run: %d" % [HULL.late_shader_count(), _pipelines()])
	for line in HULL.late_shader_names():
		_log("  late shader " + str(line))
	if failed != "":
		# the report stays for diagnosis; no DONE line, so look_bench.bat reports the run as failed
		report["failed"] = failed
		_save_report()
		print("LOOK_BENCH_FAILED " + failed)
		await _shutdown(4)
		return
	_save_report()
	_log("stills: %d, warnings: %d" % [report["stills"].size(), report["warnings"].size()])
	if not prop_failures.is_empty() and not args.has("props-smoke"):   # --props-smoke: a cloud parse run, no pictures
		# issue 1767 (Artoo on PR 1772): a props set with a missing still, station or faction never reads as done
		var ff := FileAccess.open(out.path_join("PROPS_FAILED.txt"), FileAccess.WRITE)
		if ff != null:
			ff.store_string("\n".join(PackedStringArray(prop_failures)) + "\n")
			ff.close()
		print("LOOK_BENCH_PROPS_FAILED %d" % prop_failures.size())
		get_tree().quit(4)
		return
	if MM_TRIAL.has_missing:
		await _shutdown(1)
		return
	print("LOOK_BENCH_DONE")
	await _shutdown(0)


func _shutdown(code: int) -> void:
	# a clean exit: drop the static caches and the effects' GPU resources while the rendering server is alive (the
	# first PC run ended with an access violation after its last line)
	_clear()
	if fx != null and is_instance_valid(fx):
		world.remove_child(fx)
		fx.queue_free()
	FX.clear_static()
	SV.clear_static()
	await get_tree().process_frame
	get_tree().quit(code)


func _pipelines() -> int:
	var n := 0
	for key in [Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION, Performance.PIPELINE_COMPILATIONS_CANVAS]:
		n += int(Performance.get_monitor(key))
	return n


func _save_report() -> void:
	_save_cycles_cameras()
	# issue 2419 step 1: which effect layers this run drew with (VS_LAYER_SPLIT), so an off and an on run can be told apart
	report["layer_split"] = LSPLIT.LAYERS.filter(func(l): return LSPLIT.on(l))
	var fo := FileAccess.open(out.path_join("bench.json"), FileAccess.WRITE)
	if fo != null:
		fo.store_string(JSON.stringify(report, " ") + "\n")
		fo.close()


func _placeholder(why: String) -> void:
	_log("LOOK_BENCH placeholder hull: " + why)
	print("LOOK_BENCH placeholder hull")
	var fo := FileAccess.open(out.path_join("PLACEHOLDER.txt"), FileAccess.WRITE)
	if fo != null:
		fo.store_string("placeholder hull: " + why + "\nCopy godot\\gen and godot\\assets\\ships from a checkout that has the built hulls.\n")
		fo.close()
	report["placeholder"] = why
	_save_report()
	get_tree().quit(3)


# After setup: a ShipView that fell back to its block has one tiny box surface (24 corners).
func _is_block(sv) -> bool:
	var n := 0
	for mi in sv.meshes:
		var m := mi as MeshInstance3D
		if m == null or m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			n += m.mesh.surface_get_array_len(s)
	return n <= 36


# ---------------------------------------------------------------- the view (the audit probe's pattern)

func _setup_view() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(W, H)
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	world = Node3D.new()
	vp.add_child(world)
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.02)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	# issue 2419: --env-quality high for a cloud run on lavapipe (its JIT crashes on the max-only screen-space passes);
	# effects keep quality max. The PC never passes it.
	var env_q := str(args.get("env-quality", "max"))
	var cinema_on := _bench_cinema()
	LOOK.apply(env, key, fill, {"quality": env_q, "cinema": cinema_on})
	LOOK.apply_roughness_limiter(env_q == "max")
	key.directional_shadow_max_distance = 600.0
	moment_key = key
	moment_key_bias = Vector2(key.shadow_bias, key.shadow_normal_bias)
	key_light = key
	cam = CAMRIG.new()
	cam.front_fill_distance = true
	cam.cinema_zoom_dof = cinema_on and LOOK.post_fx_enabled("DOF")
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	LIVING.apply_fog(world, env, cam.r, "max")
	_ssil_weight = 1.0 if cinema_on else 0.0
	_make_fx()
	_sync_cinema_post_fx(0.0)


func _set_bench_unit(id: String, fac: String, squadron: bool) -> void:
	for i in _bench_units.size():
		if str((_bench_units[i] as Dictionary).get("id", "")) == id:
			_bench_units[i] = {"id": id, "fac": fac, "squadron": squadron}
			return
	_bench_units.append({"id": id, "fac": fac, "squadron": squadron})


func _sync_cinema_post_fx(dt := STEP, display_name: Callable = DisplayServer.get_name,
		rendering_method: Callable = RenderingServer.get_current_rendering_method) -> void:
	if env == null:
		return
	var env_q := str(args.get("env-quality", "max"))
	var cinema_on := _bench_cinema()
	if cam != null:
		cam.cinema_zoom_dof = cinema_on and LOOK.post_fx_enabled("DOF", display_name, rendering_method)
		_ssr_close = cinema_on and LOOK.cinema_ssr_close(cam.eased_radius(), _ssr_close)
	else:
		_ssr_close = false
	LOOK.battle_ssr(env, env_q, _bench_units, cinema_on, _ssr_close, display_name, rendering_method)
	if env_q == "max":
		var hot_fracture: bool = fx != null and fx.has_method("has_hot_fracture") and bool(fx.has_hot_fracture())
		if cinema_on or hot_fracture or _ssil_weight > 0.0 or LOOK.perf_old("ssil"):
			var calm_ssil: bool = fx != null and bool(fx.reduce_flashing)
			_ssil_weight = LOOK.step_battle_ssil(env, "max", cinema_on, hot_fracture, _ssil_weight, dt, calm_ssil, rendering_method)


# --sound: the battle's sound player and death observer, and the bench picture on screen for --write-movie.
func _sound_setup() -> void:
	# The death cues are positional (AudioStreamPlayer3D). They are heard only through a listener in their own world:
	# the bench camera lives in the SubViewport, whose 3D listener is off by default, and a player in the root window's
	# world has no camera at all. PC run 1 (issue 1238) recorded digital silence that way. So the sound player lives in
	# the SubViewport's world and that viewport listens.
	vp.audio_listener_enable_3d = true
	sfx = preload("res://audio/sfx.gd").new()
	world.add_child(sfx)
	sfx.cam = cam
	death_audio = preload("res://audio/death_audio.gd").new()
	death_audio.sfx = sfx
	death_audio.fx = fx
	add_child(death_audio)
	var tr := TextureRect.new()
	tr.texture = vp.get_texture()
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	add_child(tr)
	_log("sound on: death cues play and the picture shows in the window (for --write-movie)")


# A fresh effects system: every moment starts from the same empty state (no smoke, wrecks or debris left over from the
# moment before, the effect clock at 0).
func _make_fx() -> void:
	_build_d_stub = null
	if fx != null and is_instance_valid(fx):
		world.remove_child(fx)   # _exit_tree releases its GPU resources and waits for its worker jobs
		fx.queue_free()
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	# Issue 376: a fresh effects system builds the warm-up's own pool and death materials again. That is this bench
	# warming a new moment, not a shader first built mid-battle, so the late log stays off until the moment's warm-up.
	HULL.pause_late_watch()
	fx.setup({"camera": cam, "quality": "max", "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 20261026})
	if death_audio != null:
		death_audio.fx = fx
		death_audio.deaths.clear()
		sfx.stop_all()


func _hex(q: int, r: int) -> Vector3:
	return Vector3(HEX_W * (q + r / 2.0), 0, 1.5 * HEX_S * r)


# Issue 3062: the bench's key light (the first plain DirectionalLight3D _setup_view adds; the fill is the second, the rim
# lights carry a script), handed to the world so LOOK.landmark_rig lights the bench as the battle is lit.
func _bench_key() -> DirectionalLight3D:
	for c in world.get_children():
		if c is DirectionalLight3D and c.get_script() == null and not String(c.name).begins_with("Look"):
			return c as DirectionalLight3D
	return null


# Build the world twice: the first build bakes the sky and planet (seconds on the PC, cached after); then wait for the
# frame grid; then the second build reuses the bakes inside one frame, and a fixed 120 frames pass. So the shader clock
# (TIME) and the world's own clocks (world_living's storm and gas) stand at the same values on every run.
func _world(biome: Dictionary, terrain: Dictionary, units: Array, map := {}) -> void:
	for pass_i in 2:
		if wld != null and is_instance_valid(wld):
			world.remove_child(wld)
			wld.queue_free()
			wld = null
			await get_tree().process_frame
		if not ResourceLoader.exists(WORLD_PATH):
			_warn("no world script")
			return
		if pass_i == 1:
			await _grid()
		wld = load(WORLD_PATH).new()
		world.add_child(wld)
		wld.build({"map": map, "terrain": terrain, "units": units, "round": 1},
			{"biome": biome, "fac": "sunward", "hex_world": _hex, "camera": cam, "environment": env,
			"quality": str(args.get("env-quality", "max")), "cinema": _bench_cinema(), "seed": 7,
			"key_light": _bench_key()})   # issue 3062: the board's landmark aims the key, fill and rim, as in the battle
		if args.has("battle-grade"):
			LOOK.battle_grade(env, "deadstar" if bool(wld.setting["deadstar"]) else str(wld.setting["region"]))
		if pass_i == 0:
			var t0 := Time.get_ticks_msec()
			await get_tree().process_frame
			while int(wld.pending_bakes) > 0 and Time.get_ticks_msec() - t0 < 120000:
				await get_tree().process_frame
			if int(wld.pending_bakes) > 0:
				_warn("world bake still pending after 120 s")
			# the planet and moons bake through the same queue; give it a moment to drain
			for k in 30:
				await get_tree().process_frame
	_log("world: %s" % str(wld.setting.get("region", "?")))
	if int(wld.pending_bakes) > 0:
		_warn("world rebuild did not reuse the bake (pending %d): this part's stills may not repeat" % int(wld.pending_bakes))
	for k in 120:
		await get_tree().process_frame
	if map.has("deadstar"):
		var blockers := BLOCKERS.new()
		wld.add_child(blockers)
		blockers.build({"map": map, "terrain": terrain}, _hex)


func _grid() -> void:
	var f := Engine.get_process_frames()
	var target := (f / GRID + 1) * GRID
	while Engine.get_process_frames() < target:
		await get_tree().process_frame
	report["parts"][str(report["parts"].size())] = {"start_frame": Engine.get_process_frames()}


func _step() -> void:
	_settle()
	fx.step(STEP)
	if is_instance_valid(_build_d_stub):
		_build_d_stub._process(STEP)
	if wld != null and is_instance_valid(wld) and wld.has_method("step"):
		wld.step(STEP)
	_sync_cinema_post_fx(STEP)
	steps += 1
	if headless:
		await get_tree().process_frame   # no draw signal without a renderer (the cloud smoke run)
	else:
		await RenderingServer.frame_post_draw


# every worker job (hull damage rebuilds, death cuts) finished before the clock moves (scene_gate.gd _settle)
func _settle() -> void:
	for id in fx.ships:
		var sh = fx.ships[id]
		if int(sh._dmg_task) >= 0:
			_wait_task(int(sh._dmg_task), "hull damage rebuild", id)
		if sh.has_meta("cut_task"):
			_wait_task(int(sh.get_meta("cut_task")), "death cut", id)


# issue 1236 (WRECK1 sat 25 minutes with no log): a worker job that keeps the clock waiting names its ship and kind, at
# 5, 10, 20 s and so on; nothing is printed while jobs finish in time (Artoo on PR 1785: the damage wait logs too)
func _wait_task(task: int, kind: String, id) -> void:
	var t0 := Time.get_ticks_msec()
	var told := 5000
	while not WorkerThreadPool.is_task_completed(task):
		OS.delay_usec(300)
		if Time.get_ticks_msec() - t0 > told:
			_log("settle: %s's %s still running after %d s" % [str(id), kind, told / 1000])
			told *= 2


func _clear() -> void:
	for id in fx.ships.keys():
		fx.remove_ship(str(id))
		if fx.has_method("clear_wreck"):
			fx.clear_wreck(str(id))
	for n in world.get_children():
		if n is Node3D and (String(n.name).begins_with("ship_") or String(n.name) == "prop_board"):
			world.remove_child(n)
			n.queue_free()
	A = null
	T = null
	_bench_units.clear()
	_ssr_close = false
	_sync_cinema_post_fx(0.0)


# One ship as the battle draws it (G2's ShipView, added to G4's effects as the battle does), or null when it is a block.
func _ship(id: String, fac: String, cls: String, pos: Vector3, facing: int, code := "", cut_on_arrival := false,
		squad_tpl := "", flagship := false, preview := "", length := 0.0):
	var sv = SV.new()
	sv.name = "ship_" + id
	sv.calm = fx.reduce_motion
	world.add_child(sv)
	var u := {"id": id, "fac": fac, "cls": cls, "facing": facing, "hp": 100, "maxHp": 100, "size": 1.0, "flagship": flagship}
	if cls == "Squadron":
		u["tpl"] = squad_tpl if squad_tpl != "" else ("spore" if fac == "chorus" else "fighter")
	if code != "":
		u["code"] = code
		var obj_len := HT.object_length(code)
		u["L"] = obj_len if obj_len > 0.0 else HT.drawn_length(code, cls)
	if length > 0.0:
		u["L"] = length
	if not preview.is_empty():
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(preview, state) != OK:
			push_error("Could not load preview attacker: " + preview)
			return null
		sv.pre_inst = doc.generate_scene(state)
	sv.setup(u, pos, true)
	if MM_TRIAL.has_missing:
		return null
	sv.set_process(false)   # its bob and idle jets run on the wall clock (see the header)
	if not sv.squad_kind.is_empty() and sv.hull != null:
		sv.hull.set_process(false)
	if sv.squad_kind.is_empty() and _is_block(sv) and not args.has("allow-blocks"):
		_placeholder("%s %s drew a block (code %s)" % [fac, cls, str(sv.code)])
		return null
	_attach_bench_fx(id, sv, fac, cls, flagship, cut_on_arrival)
	_set_bench_unit(id, fac, cls == "Squadron")
	_sync_cinema_post_fx(0.0)
	return sv


func _attach_bench_fx(id: String, sv, fac: String, cls: String, flagship: bool, cut_on_arrival: bool) -> void:
	var info := {"faction": fac, "cls": cls, "size": 1.0, "squadron": cls == "Squadron", "flagship": flagship, "code": sv.code,
		"cut_on_arrival": cut_on_arrival}
	if not sv.a4:
		info["meshes"] = sv.meshes
	sv.fx_engines = true
	sv.set_fallback_drive(0.0)
	fx.add_ship(id, sv, info)
	fx.set_engine(id, 0.3)
	fx.sync_ship(id, _unit(1.0, 5))


func _unit(hp: float, sh: int) -> Dictionary:
	return {"hp": 100.0 * hp, "maxHp": 100.0, "burning": false, "sh": [sh, sh, sh, sh],
		"sec": {"prow": {"hp": 30.0 * hp, "max": 30.0}, "mid": {"hp": 40.0 * hp, "max": 40.0}, "eng": {"hp": 30.0 * hp, "max": 30.0, "broken": false}}}


# `keep_y` aims at the focus's own height (issue 3986: a station prop's cam 26); every other caller aims on the board plane
func _cam(focus: Vector3, r: float, keep_y := false) -> void:
	cam.a = -PI / 2.0 - _cam_az
	cam.b = _cam_pitch
	cam.r = r
	cam.t = Vector3(focus.x, focus.y if keep_y else 0.0, focus.z)
	cam.snap()
	_sync_cinema_post_fx(0.0)


# Godot is y up, Blender z up: (x, y, z) there is (x, -z, y) here, as Blender's own glTF importer turns a ship.
const TO_BLENDER := Basis(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0))


static func _blender_rows(xf: Transform3D) -> Array:
	var b := xf.basis
	var o := xf.origin
	return [[b.x.x, b.y.x, b.z.x, o.x], [b.x.y, b.y.y, b.z.y, o.y], [b.x.z, b.y.z, b.z.z, o.z], [0.0, 0.0, 0.0, 1.0]]


# Issue 4169: one still's camera and hull pose for a matched Cycles render (godot/render/look.gd holds the light numbers).
# frame is the picture the fov belongs to and crop the middle of it that was saved. In Blender, with the ship's glb imported:
#   camera.matrix_world = Matrix(camera_matrix); camera.data.sensor_fit = "VERTICAL"; camera.data.angle_y = angle_y
#   ship_root.matrix_world = Matrix(hull_matrix); render resolution = resolution
static func cycles_camera(camera: Transform3D, fov_deg: float, clip: Vector2, frame: Vector2i, crop: Vector2i, hull: Transform3D, sun := Transform3D.IDENTITY) -> Dictionary:
	var turn := Transform3D(TO_BLENDER, Vector3.ZERO)
	return {
		"frame": "blender z up, metres are game units, matrices are rows",
		"camera_matrix": _blender_rows(turn * camera.orthonormalized()),   # both cameras look down their own -Z with +Y up
		"hull_matrix": _blender_rows(turn * hull * turn.affine_inverse()),
		"sun_matrix": _blender_rows(turn * sun.orthonormalized()),   # the key light; a Blender sun also shines down its own -Z
		"sensor_fit": "VERTICAL",
		"angle_y": 2.0 * atan(tan(deg_to_rad(fov_deg) * 0.5) * float(crop.y) / float(frame.y)),
		"fov_deg": fov_deg,
		"resolution": [crop.x, crop.y],
		"clip": [clip.x, clip.y],
	}


func _cycles_still(still: Dictionary, sv: Node3D, crop: Vector2i, faction: String) -> void:
	# The hull node holds the imported glb at its fitted scale, so its pose is the glb root's. get_camera_transform, not the
	# node's own transform: the rig pushes the view with h_offset and v_offset (screen shift, shake).
	var hull: Node3D = sv.hull if is_instance_valid(sv.hull) else sv
	var sun := key_light.global_transform if is_instance_valid(key_light) else Transform3D.IDENTITY
	var shot := cycles_camera(cam.get_camera_transform(), cam.fov, Vector2(cam.near, cam.far), Vector2i(W, H), crop, hull.global_transform, sun)
	if is_instance_valid(key_light):
		shot["sun_energy"] = key_light.light_energy
		shot["sun_color"] = [key_light.light_color.r, key_light.light_color.g, key_light.light_color.b]
	shot["look_config"] = LOOK.look_config_hash(faction)
	still["cycles"] = shot


# Every still that carries a matched camera, on its own: what a Blender script needs, without the bench report around it.
func _save_cycles_cameras() -> void:
	var shots := {}
	for still in report.get("stills", []):
		if still is Dictionary and still.has("cycles"):
			var row: Dictionary = (still["cycles"] as Dictionary).duplicate()
			row["code"] = still.get("code", "")
			row["cam"] = still.get("cam", still.get("camera_radius", 0))
			shots[str(still.get("file", ""))] = row
	if shots.is_empty():
		return
	var fo := FileAccess.open(out.path_join("cycles_cameras.json"), FileAccess.WRITE)
	if fo == null:
		_warn("could not write cycles_cameras.json")
		return
	fo.store_string(JSON.stringify(shots, " ") + "\n")
	fo.close()


func _grab() -> Image:
	if headless:
		return null
	var img := vp.get_texture().get_image()
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGB8)
	return img


# Issue 3019 run 8: where each heavy Chorus wound sits in a saved review crop (pixels, oldest first), next to the PNG as
# <png>.wounds.json, so the job's crop sheet can cut a close crop round every wound (tools/pc/jobs/look_3019r8_crops.py).
func _wound_spots(png: String, crop: Vector2i) -> void:
	var spots := []
	var corner := Vector2((W - crop.x) / 2, (H - crop.y) / 2)
	for child in fx.find_children("*", "MeshInstance3D", true, false):
		var node := child as MeshInstance3D
		if node.get_meta("rupture_part", "") != "heavy_wound" or node.is_queued_for_deletion() or cam.is_position_behind(node.global_position):
			continue
		var p: Vector3 = node.global_position
		var reach := float(node.get_meta("wound_side", 1.0)) * 0.28 * node.global_basis.x.length()
		var at: Vector2 = cam.unproject_position(p) - corner
		var edge: Vector2 = cam.unproject_position(p + cam.global_basis.x * reach) - corner
		spots.append({"x": roundi(at.x), "y": roundi(at.y), "r": roundi(at.distance_to(edge))})
	var f := FileAccess.open(png + ".wounds.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"wounds": spots}))


func _crop(img: Image, size: Vector2i, cell: Vector2i) -> Image:
	var c := img.get_region(Rect2i((W - size.x) / 2, (H - size.y) / 2, size.x, size.y))
	if size != cell:
		c.resize(cell.x, cell.y, Image.INTERPOLATE_LANCZOS)
	return c


# Refs #2827. Compare the review cell to the same frozen pose with only the rupture draws hidden.
# Count changes of at least 12/255. The restored pose rejects pixels that were moving on their own.
func _rupture_pixels(visible: Image, crop: Vector2i, cell: Vector2i) -> Dictionary:
	var draws: Array[Node3D] = []
	for child in fx.find_children("*", "MeshInstance3D", true, false):
		if child.has_meta("rupture_part") and child.is_visible_in_tree():
			draws.append(child)
			child.hide()
	if draws.is_empty():
		return {"pixel_area": 0, "mean_rgb": null}
	await RenderingServer.frame_post_draw
	var clean := _grab()
	for child in draws:
		child.show()
	await RenderingServer.frame_post_draw
	var restored := _grab()
	if clean == null or restored == null:
		return {}
	var a := visible.get_data()
	var b := _crop(clean, crop, cell).get_data()
	var c := _crop(restored, crop, cell).get_data()
	var area := 0
	var rgb := Vector3.ZERO
	for i in range(0, a.size(), 3):
		var change := maxi(absi(a[i] - b[i]), maxi(absi(a[i + 1] - b[i + 1]), absi(a[i + 2] - b[i + 2])))
		var drift := maxi(absi(a[i] - c[i]), maxi(absi(a[i + 1] - c[i + 1]), absi(a[i + 2] - c[i + 2])))
		if change >= 12 and drift <= 4:
			area += 1
			rgb += Vector3(a[i], a[i + 1], a[i + 2])
	if area == 0:
		return {"pixel_area": 0, "mean_rgb": null}
	rgb /= float(area)
	return {"pixel_area": area, "mean_rgb": [snappedf(rgb.x, 0.1), snappedf(rgb.y, 0.1), snappedf(rgb.z, 0.1)]}


# ---------------------------------------------------------------- fleet: all 36 hulls at the battle camera

# R590: the bench recipes (bench/look_moments*.json) and the ship manifest keep the old faction stems as frozen data; the
# bench maps them to game ids as it reads them, so AI_HULLS keys and ShipView units see the ids the game uses.
static func _canon_rows(rows: Array) -> void:
	for row in rows:
		if not (row is Dictionary):
			continue
		for k in ["att", "tgt", "near"]:
			var pair = row.get(k)
			if pair is Array and not (pair as Array).is_empty():
				pair[0] = FactionIds.canon(pair[0])
		if row.has("station_faction"):
			row["station_faction"] = FactionIds.canon(row["station_faction"])


func _build_inputs(code_arg := "build-codes") -> Array[Dictionary]:
	var codes := str(args.get(code_arg, "")).split(",", false)
	var source := str(args.get("build-ships", ""))
	if codes.is_empty() or source.is_empty():
		failed = "checked exports need --%s CODE[,CODE] and --build-ships DIR" % code_arg
		return []
	var manifest := SV.manifest()
	var asset_rows: Dictionary = CAPTURE_HULLS.read_manifest("res://assets/ships/manifest.json").get("ships", {})
	var inputs: Array[Dictionary] = []
	var seen := {}
	for code in codes:
		var sha := CAPTURE_HULLS.build_export_sha(manifest, code, source)
		var row: Dictionary = asset_rows.get(code, {})
		if sha.is_empty() or str(row.get("cls", "")).is_empty() or str(row.get("faction", "")).is_empty() or seen.has(code):
			failed = "build needs a unique ship code with a matching export, gen cache and local asset manifest row: " + code
			return []
		seen[code] = true
		inputs.append({"code": code, "faction": FactionIds.canon(row["faction"]), "cls": row["cls"], "glb_sha256": sha,
			"resource": manifest["ships"][code]["res"]})
	return inputs


func _build_part(inputs: Array[Dictionary]) -> void:
	await _moment_world(false)
	if not is_instance_valid(wld) or int(wld.pending_bakes) > 0:
		failed = "build hero world did not finish baking"
		return
	var manifest_sha := FileAccess.get_sha256(CAPTURE_HULLS.MANIFEST)
	var d := out.path_join("hero")
	for item in inputs:
		_clear()
		var code: String = item["code"]
		var cls: String = item["cls"]
		var sv := SV.new()
		sv.name = "ship_" + code
		world.add_child(sv)
		# A strike craft is shown alone, not as the rules unit's whole squadron of interchangeable models.
		var length := HT.craft_length() if cls == "Squadron" else HT.drawn_length(code, cls)
		sv.setup({"id": code, "code": code, "fac": item["faction"], "cls": "Frigate" if cls == "Squadron" else cls,
			"facing": 0, "L": length}, Vector3.ZERO, true)
		sv.set_process(false)
		if sv.hull_res != item["resource"] or not sv.a4:
			failed = "build did not draw the checked export for " + code
			return
		# Use the same parked drive as the fleet views. A bare ShipView shows
		# guessed glow sprites behind the stern instead of the authored bells.
		if cls != "Squadron":
			_attach_bench_fx(code, sv, str(item["faction"]), cls, cls == "Flagship", false)
		else:
			sv.fx_engines = true
			sv.set_fallback_drive(0.0)
		_set_bench_unit(code, str(item["faction"]), cls == "Squadron")
		for view in HERO_VIEWS:
			cam.a = HERO_VIEWS[view]
			cam.b = 0.98
			cam.r = HERO_RADIUS
			cam.t = Vector3.ZERO
			cam.snap()
			_sync_cinema_post_fx(0.0)
			for k in 12:
				await _step()
			var img := _grab()
			var name := "%s_hero_%s.jpg" % [code, view]
			var proof := {"code": code, "view": view, "camera_radius": HERO_RADIUS, "glb_sha256": item["glb_sha256"],
				"resource": item["resource"], "gen_manifest_sha256": manifest_sha, "region": str(wld.setting.get("region", ""))}
			if img == null or img.get_size() != HERO_SIZE or PICTURE.save_build_jpg(img, d.path_join(name), proof) != OK:
				failed = "could not save 1920x1080 build hero " + name
				return
			var still := proof.duplicate()
			still.merge({"part": "build", "file": "hero/" + name})
			_cycles_still(still, sv, HERO_SIZE, str(item["faction"]))
			report["stills"].append(still)
	_clear()


func _fleet_part(inputs: Array[Dictionary]) -> void:
	var fleet_cams: Array = [170]
	if args.has("fleet-cams"):
		fleet_cams = []
		for c in str(args["fleet-cams"]).split(",", false):
			if c.is_valid_int() and int(c) >= 26:
				fleet_cams.append(int(c))
		if fleet_cams.is_empty():
			fleet_cams = [170]
	var codes: Array = []
	var checked := {}
	if inputs.is_empty():
		for key in HT.AI_HULLS:
			codes.append([str(key), str(HT.AI_HULLS[key])])
	else:
		for item in inputs:
			codes.append(["%s|%s" % [item["faction"], item["cls"]], item["code"]])
			checked[item["code"]] = item
	# Issue 3062: --fleet-skies world and --fleet-codes C14s_23,O1_37 draw only those skies and hulls. The file numbers
	# stay those of the whole sheet, so a frame box measured on a full run (12_C14s_23__c26.png) names the same frame.
	var only_skies: Array = Array(str(args.get("fleet-skies", "")).split(",", false))
	var only_codes: Array = Array(str(args.get("fleet-codes", "")).split(",", false))
	for sky in SKIES:
		if not only_skies.is_empty() and not only_skies.has(str(sky[0])):
			continue
		var terrain := {}
		if bool(sky[2]):
			for k in STORM_HEXES:
				terrain[k] = "storm"
		await _world(sky[1], terrain, [{"q": 0, "r": 0}])
		report["parts"]["fleet_" + str(sky[0])] = {"region": str(wld.setting.get("region", "")), "start_frame": Engine.get_process_frames()}
		var d := out.path_join("fleet").path_join(str(sky[0]))
		DirAccess.make_dir_recursive_absolute(d)
		var n := 0
		for fc in codes:
			if not only_codes.is_empty() and not only_codes.has(str(fc[1])):
				n += 1
				continue
			_clear()
			seed(2070)
			fx.rng.seed = 11
			var parts := String(fc[0]).split("|")
			var sv
			if checked.has(fc[1]):
				var item: Dictionary = checked[fc[1]]
				var craft := parts[1] == "Squadron"
				sv = _ship("A", parts[0], "Frigate" if craft else parts[1], Vector3.ZERO, 0, fc[1],
					false, "", false, "", HT.craft_length() if craft else 0.0)
				if sv == null or not sv.a4 or sv.hull_res != item["resource"]:
					_placeholder("fleet did not draw the checked export for " + str(fc[1]))
					return
			elif parts[0] in ["craft", "obj"]:
				sv = _ship("A", "meridian", "Frigate", Vector3.ZERO, 0, String(fc[1]))
			else:
				sv = _ship("A", parts[0], parts[1], Vector3.ZERO, 0)
			if sv == null:
				return
			# issue 1679: --fleet-cams 170,110,60 adds stills at more camera radii. Camera 170 keeps its file names and part
			# "fleet" (the sheet maker's 1 to 1 sheets); any other radius is part "fleet_cam", named __c<radius>, cropped to
			# the same framing at true pixels (the cell grows as 170 / radius), so the stock sheets never see it.
			for cr in fleet_cams:
				_cam(Vector3.ZERO, float(cr))
				for k in 8:
					await _step()
				var img := _grab()
				if img == null:
					_warn("empty frame for fleet %s %s c%d" % [sky[0], fc[1], cr])
					continue
				var name := "%02d_%s.png" % [n, fc[1]] if cr == 170 else "%02d_%s__c%d.png" % [n, fc[1], cr]
				var cs := FLEET_CELL if cr == 170 else Vector2i(mini(W, roundi(FLEET_CELL.x * 170.0 / cr)), mini(H, roundi(FLEET_CELL.y * 170.0 / cr)))
				preload("res://tools/picture_provenance.gd").save_png(_crop(img, cs, cs), d.path_join(name), preload("res://tools/picture_provenance.gd").capture_stage())
				var still := {"part": "fleet" if cr == 170 else "fleet_cam", "cam": cr, "sky": sky[0], "file": "fleet/%s/%s" % [sky[0], name],
					"code": fc[1], "what": fc[0], "length": float(sv.L), "step": steps}
				if checked.has(fc[1]):
					still["glb_sha256"] = checked[fc[1]]["glb_sha256"]
				_cycles_still(still, sv, cs, "meridian" if parts[0] in ["craft", "obj"] else parts[0])
				report["stills"].append(still)
			n += 1
		_log("fleet %s: %d hulls" % [sky[0], n])
	_clear()


# ---------------------------------------------------------------- moments: every row at the three cameras

func _moments_part(only: PackedStringArray) -> void:
	await _moment_world(false)
	report["parts"]["moments"] = {"region": str(wld.setting.get("region", "")), "start_frame": Engine.get_process_frames()}
	# warm the effect shaders once (fx.warmup), off the measured moments
	_clear()
	A = _ship("A", "sunward", "Frigate", Vector3(-34, 0, 0), 0)
	if A == null:
		return
	_cam(Vector3.ZERO, 170.0)
	if not headless:
		await fx.warmup(cam)
	await _grid()
	var d := out.path_join("moments")
	DirAccess.make_dir_recursive_absolute(d)
	var cams: Array = cfg.get("cameras", [170, 60, 26])
	var cell := Vector2i(int(cfg["cell"][0]), int(cfg["cell"][1]))
	# Warm pass: every row once at the battle camera, nothing saved. PC run 3: the first run after an import differed
	# from the next one by up to 1.6 levels on the first moments to use a new effect (the macro, torpedo and plasma rows):
	# Godot draws a pipeline it is still compiling with its general shader for a few frames. After this pass every
	# pipeline the moments need is compiled, whatever the disk cache held.
	if not args.has("no-warm"):
		var wd := out.path_join("warm")
		for row in cfg.get("rows", []):
			if not only.is_empty() and not only.has(str(row["id"])):
				continue
			var okw: bool = await _moment(row, 170.0, cell, cell, wd, false)
			if not okw:
				return
		_log("warm pass done")
		await _grid()
	for row in cfg.get("rows", []):
		if not only.is_empty() and not only.has(str(row["id"])):
			continue
		var row_cams: Array = row.get("cameras", cams)
		for c in row_cams:
			var key := str(int(c))
			var crop_a: Array = row.get("crop", {}).get(key, cfg["crop"].get(key, cfg["cell"]))
			var ok: bool = await _moment(row, float(c), Vector2i(int(crop_a[0]), int(crop_a[1])), cell, d)
			if not ok:
				return
		_save_report()
	_clear()
	_reset_moment_probe()


func _moment_volley(row: Dictionary, faction: String) -> Dictionary:
	var kind := str(row.get("kind", "battery"))
	var wid := str(row.get("weapon", kind))
	var n := int(row.get("shots", 0))
	if n <= 0:
		n = WEAP.default_shots(WEAP.look_of(kind, wid, faction))
	var shots := []
	var pd := int(row.get("pd", 0))
	for i in n:
		shots.append(i >= pd and not bool(row.get("miss", false)))   # issue 3123: a "miss" row fires every shot wide
	var old_casing := WEAP._old_casing
	if row.has("fallback_casing"):
		WEAP._old_casing = bool(row["fallback_casing"])
	var hits := [] if bool(row.get("miss", false)) else _hits(n - pd, str(row.get("on", "hull")) == "shield", bool(row.get("crit", false)),
		bool(row.get("crit_all", false)), row.get("sections", []))
	var fx_a = fx.ship("A")
	var fx_t = fx.ship("T")
	if bool(row.get("broadside", false)) and fx_a != null and fx_t != null:
		# Issue 3019 run 8 (Neon look r7): B21_11's shots landed twice on its aft ventral pod. A broadside row aims every
		# shot at the flank facing the attacker, so each section's hit lands on its own broadside plate. The frame and the
		# starboard sign live on the effects ship (xf, hull.stb_z), not on the ShipView.
		var seen_from: Vector3 = fx_t.xf().affine_inverse() * fx_a.xf().origin
		var side := 1 if seen_from.z * float(fx_t.hull.stb_z) >= 0.0 else 3
		for hit in hits:
			hit["quad"] = side
	if row.has("armor_fraction"):
		for hit in hits:
			hit["armorFraction"] = float(row["armor_fraction"])
			hit["hull"] = float(row.get("hull_damage", hit["hull"]))
	var res: Dictionary = fx.volley("A", kind, "T", {"weapon_id": wid, "shots": shots, "slot": int(row.get("slot", -1)),
		"hits": hits, "pd": pd})
	WEAP._old_casing = old_casing
	return res


# Build B frames the released shot, not the battle cut-in or the eventual impact.
func _frame_moment_volley(row: Dictionary, res: Dictionary, anchors: Dictionary, r: float) -> bool:
	var id := str(row["id"])
	var impacts: Array = res.get("impacts", [])
	if impacts.is_empty():
		return _fail_moment(id, r, "no impact time to frame the shot")
	var fire: float = res["fires"][0]
	var muzzle: Vector3 = res["muzzles"][0]["p"]
	var t_ev: float = anchors["fire"]
	anchors["release"] = t_ev + fire
	anchors["flight"] = t_ev + lerpf(fire, float(impacts[0]), 0.5)
	var focus := muzzle
	var shot_focus := str(row["shot_focus"])
	if shot_focus == "aperture_front":
		var points: Array[Node] = A.find_children("hp_w%d_*" % int(row["slot"]), "Node3D", true, false)
		if points.size() != 1 or int(res["muzzles"][0].get("tur", -1)) != -1:
			return _fail_moment(id, r, "front aperture framing needs one fixed socket in this slot")
		var forward := -(points[0] as Node3D).global_basis.z.normalized()
		var side := forward.cross(Vector3.UP).normalized()
		var eye := (forward + side * 0.42 + Vector3.UP * 0.30).normalized()
		cam.a = atan2(-eye.z, eye.x)
		cam.b = acos(eye.y)
		cam.r = r
		cam.t = muzzle
		cam.snap()
		_sync_cinema_post_fx(0.0)
		return true
	if shot_focus == "ordnance" or shot_focus == "intercept":
		var rounds: Array = fx.dstate.get("proj", [])
		if rounds.is_empty():
			return _fail_moment(id, r, "no ordnance to frame")
		var round_: Dictionary = rounds[0]
		if shot_focus == "intercept":
			if not is_finite(float(round_["dead_at"])):
				return _fail_moment(id, r, "no scheduled intercept")
			anchors["intercept"] = float(round_["dead_at"])
			focus = WEAP._down_point(round_)
		else:
			focus = WEAP._bez(round_["a"], round_["b"], round_["c"], WEAP._ease(0.5))
			anchors["flight"] = lerpf(float(round_["t0"]), float(round_["t1"]), 0.5)
	elif shot_focus != "muzzle":
		focus = muzzle.lerp(res["points"][0], float(row.get("flight_focus", 0.5)))
	_cam(focus, r)
	return true


func _reset_moment_probe() -> void:
	moment_key.shadow_bias = moment_key_bias.x
	moment_key.shadow_normal_bias = moment_key_bias.y
	vp.debug_draw = Viewport.DEBUG_DRAW_DISABLED


# Scope the diagnostic to this bench row. Keep the original color pass in the
# front-faces case, and draw a separate caster with the same rig and transform.
func _moment_shadow_probe(mode: String) -> Array[Array]:
	var casters: Array[Array] = []
	if mode == "high_bias":
		moment_key.shadow_bias = maxf(moment_key_bias.x * 2.5, 0.15)
		moment_key.shadow_normal_bias = maxf(moment_key_bias.y * 2.0, 2.0)
	elif mode == "normals":
		vp.debug_draw = Viewport.DEBUG_DRAW_NORMAL_BUFFER
	elif mode == "no_ship_shadows" or mode == "front_face_shadows":
		for candidate in A.meshes:
			var source := candidate as MeshInstance3D
			if source == null or source.mesh == null or not source.is_visible_in_tree():
				continue
			if source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				continue
			if mode == "no_ship_shadows":
				source.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				continue
			var materials: Array[BaseMaterial3D] = []
			for i in source.mesh.get_surface_count():
				var original := source.get_active_material(i) as BaseMaterial3D
				if original == null:
					break
				var single := original.duplicate() as BaseMaterial3D
				single.cull_mode = BaseMaterial3D.CULL_BACK
				materials.append(single)
			if materials.size() != source.mesh.get_surface_count():
				continue
			var caster := MeshInstance3D.new()
			caster.mesh = source.mesh
			caster.skin = source.skin
			caster.layers = source.layers
			caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			source.add_child(caster)
			var rig := source.get_node_or_null(source.skeleton) as Skeleton3D
			if rig != null:
				caster.skeleton = caster.get_path_to(rig)
			for i in materials.size():
				caster.set_surface_override_material(i, materials[i])
			source.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			casters.append([source, caster])
	return casters


# Issue 3019 run 7: "crit_all" makes every shot of a crit row a heavy hit (run 6's rows left shots 2 and 3 as plain
# impacts), and "sections" spreads them over the hull so each lands in its own place.
func _hits(n: int, shield: bool, crit: bool, crit_all := false, sections: Array = []) -> Array:
	var h := []
	var secs: Array = sections if not sections.is_empty() else ["mid", "prow", "mid", "eng"]
	for i in n:
		h.append({"shield": 8 if shield else 0, "hull": 0 if shield else 9, "section": secs[i % secs.size()],
			"crit": crit and (i == 0 or crit_all)})
	return h


# The shared capture script runs on both revisions. New captures use the same camera poses as battle.
# On the pinned earlier revision, reproduce its wide shot and its existing three-quarter kill hold.
func _moment_cut(kind: String) -> void:
	var pa: Vector3 = A.visual_position()
	var pt: Vector3 = T.visual_position()
	var is_kill := kind == "kill"
	var capital: bool = float(T.L) >= 20.0
	if cam.has_method("enter_cut"):
		var pose: Dictionary
		if is_kill:
			pose = cam.impact_cut(pt, T.L, capital, [[pa, A.L]], false, T.cur_yaw)
		elif cam.has_method("shot_cut_uses_impact"):
			pose = cam.shot_cut(kind, pa, pt, A.L, T.L, false, [[pa, A.L]])
		else:
			pose = cam.shot_cut(kind, pa, pt, A.L, T.L, false)
		cam.enter_cut(pose, is_kill)
		return
	var cur: float = cam.a
	if is_kill:
		var best := INF
		for q in [PI / 4.0, 3.0 * PI / 4.0, -PI / 4.0, -3.0 * PI / 4.0]:
			var d := angle_difference(cur, float(T.cur_yaw) + float(q))
			if absf(d) < best:
				best = absf(d)
				cam.a = cur + d
		cam.b = 1.12
		cam.r = clampf(maxf(float(T.L), 6.0) / ((1.0 if capital else 0.85) * 2.0 * tan(deg_to_rad(cam.fov) * 0.5)), cam.min_r, 200.0)
		cam.t = pt
		cam.slow_until = cam._clock + 1.2
		return
	var base := atan2(-(pt.z - pa.z), pt.x - pa.x)
	var left := angle_difference(cur, base + PI / 2.0)
	var right := angle_difference(cur, base - PI / 2.0)
	cam.a = cur + (left if absf(left) < absf(right) else right)
	cam.b = 1.02
	cam.r = clampf(Vector2(pt.x - pa.x, pt.z - pa.z).length() * 1.25 + 34.0, 60.0, 200.0)
	cam.t = (pa + pt) * 0.5


# The effect-only replay of the battle events. The bench runs on both revisions, so the before frames use
# the actual old FX methods or the old battle cue, not a look-alike built on the new kit.
func _build_d(row: Dictionary, event: String) -> void:
	var t: float = fx.now
	var p: Vector3 = T.visual_position() + Vector3.UP * 2.0
	var from: Vector3 = A.visual_position() + Vector3.UP * 2.0
	var dest: Vector3 = T.position + Vector3(-24.0, 0.0, -7.0)
	var shared: bool = fx.has_method("rift_in")
	report["build_d"] = "shared" if shared else "legacy"
	match event:
		"nova":
			var impact: Vector3 = T.position + Vector3.UP * 2.0
			if shared:
				fx.nova("A", impact)
			else:
				fx.ability("A", "nova")
				_build_d_stub = load("res://scenes/battle/fx_stub.gd").new()
				fx.add_child(_build_d_stub)
				_build_d_stub.set_process(false)
				fx.later(t + 0.50, func legacy_shell() -> void:
					_build_d_stub.bolt(from, impact, Color(1.0, 0.8, 0.5), 0.35, 0.0, 3.0))
				fx.later(t + 0.85, _build_d_pop.bind(impact, Color(1.0, 0.7, 0.4), 60.0, 0.8))
		"arrival":
			if shared:
				fx.rift_in("T")
			else:
				_build_d_pop(p, Color(1.0, 0.5, 0.4), 24.0, 0.6)
		"risen":
			if shared:
				fx.rift_in("T", 1.0, 0.0, true)
			else:
				_build_d_pop(p, FX.FLOOK.engine("eclipse"), 16.0, 0.8)
		"blink":
			if shared:
				fx.fold("T", 1.0, func bench_blink() -> void: T.position = dest)
			else:
				var c := FX.FLOOK.engine("glasswrights")
				# The explicit-hex ability moved the view before the separate blink event on the old branch.
				fx.ability("T", "blink")
				T.position = dest
				_build_d_pop(T.visual_position() + Vector3.UP * 2.0, c, 18.0, 0.5)
				fx.later(t + 0.30, func legacy_blink() -> void:
					_build_d_pop(T.visual_position() + Vector3.UP * 2.0, c, 18.0, 0.5))
				fx.later(t + 0.55, func legacy_blink_end() -> void:
					_build_d_pop(T.visual_position() + Vector3.UP * 2.0, c, 18.0, 0.5))
		"phase":
			if shared:
				fx.fold("T")
			else:
				fx.ability("T", "phase")
				_build_d_pop(p, Color("#ddc4ff"), 22.0, 0.9)
		"jump":
			fx.jump_out("T")
		"ability":
			fx.ability("T", str(row.get("ability", "")))
		"command":
			fx.command("T")
		"bay":
			fx.launch("A", "T")


func _build_d_pop(p: Vector3, c: Color, size: float, life: float) -> void:
	fx.pop(p, fx.now, c, size * 0.5, 3.0, Vector3.UP, clampf(life * 0.5, 0.1, 0.4))
	fx.light(p, fx.now, life, 2.0, c)


func _moment_world(deadstar: bool) -> void:
	moment_deadstar = deadstar
	var terrain := {"0,-4": "rock", "-5,3": "rock", "4,3": "debris", "-1,5": "rock"} if not deadstar else {}
	terrain.merge(cfg.get("terrain", {}), true)
	var map := {}
	if deadstar:
		var cells := [[0, 0], [1, 0], [0, 1], [-1, 1], [-1, 0], [0, -1], [1, -1]]
		map = {"deadstar": {"q": 0, "r": 0}, "holes": [{"kind": "deadstar", "cells": cells}]}
	await _world({"rock": "stone", "planet": 4}, terrain, [{"q": -3, "r": -2}, {"q": 3, "r": 2}], map)


# Refs #2958. Read the imported bone pose, not the turret's requested angle.
func _flank_sample(sacs: Array[Dictionary], elapsed: float) -> void:
	for sac in sacs:
		var mount: Dictionary = sac["mount"]
		var rig: Skeleton3D = mount["rig"]
		var bind: Quaternion = mount["bind"]
		var q := bind.inverse() * rig.get_bone_pose_rotation(int(mount["bone"]))
		var axis: Vector3 = mount["axis"]
		var yaw := wrapf(rad_to_deg(2.0 * atan2(Vector3(q.x, q.y, q.z).dot(axis), q.w)), -180.0, 180.0)
		sac["end"] = yaw
		if yaw < float(sac["min"]):
			sac["min"] = yaw
			sac["min_s"] = elapsed
		if yaw > float(sac["max"]):
			sac["max"] = yaw
			sac["max_s"] = elapsed


func _flank_still(img: Image, marks: Array[Vector3], file: String, cell: Vector2i) -> bool:
	# A tighter crop at the same camera radius. Draw the marks on this copy only.
	var size := Vector2i(W / 2, H / 2)
	var centre := Vector2i(cam.unproject_position(A.global_position))
	var top_left := (centre - size / 2).clamp(Vector2i.ZERO, Vector2i(W, H) - size)
	var detail := img.get_region(Rect2i(top_left, size))
	for world_p in marks:
		var p := Vector2i(cam.unproject_position(world_p)) - top_left
		var radius := roundi(cam.unproject_position(world_p + cam.global_basis.x).distance_to(cam.unproject_position(world_p)))
		for y in range(maxi(0, p.y - radius - 3), mini(size.y, p.y + radius + 4)):
			for x in range(maxi(0, p.x - radius - 3), mini(size.x, p.x + radius + 4)):
				var edge := absf(Vector2(x - p.x, y - p.y).length() - float(radius))
				if edge < 2.5:
					detail.set_pixel(x, y, Color(1.0, 0.83, 0.45) if edge < 1.1 else Color(0.05, 0.03, 0.02))
	detail.resize(cell.x, cell.y, Image.INTERPOLATE_LANCZOS)
	return preload("res://tools/picture_provenance.gd").save_png(detail, file, PICTURE.capture_stage()) == OK


# Read the actual Acid Thorn flight records, not just the attach result.
func _flank_queue_shots(res: Dictionary, first: int, expected: int, pending: Array[Dictionary]) -> bool:
	var rounds: Array = fx.dstate.get("thorn_proj", [])
	var muzzles: Array = res.get("muzzles", [])
	if muzzles.size() != expected or rounds.size() != first + expected:
		return false
	for i in expected:
		var shot: Dictionary = rounds[first + i]
		pending.append({"seat": muzzles[i].get("seat", 0), "tur": muzzles[i]["tur"],
			"spawn": shot["a"], "forward": (shot.get("mouth_lead", Vector3.ZERO) as Vector3).normalized(), "fire": shot["t0"]})
	return true


func _flank_check_shot(sacs: Array[Dictionary], shot: Dictionary) -> bool:
	var i := int(shot["tur"])
	if i < 0 or i >= sacs.size() or not bool(sacs[i]["near"]):
		return false
	var mount: Dictionary = sacs[i]["mount"]
	if int(shot["seat"]) != int(mount["seat"]) or (mount["mouth_nodes"] as Array).size() != 1:
		return false
	var socket: Node3D = mount["mouth_nodes"][0][0]
	var extras: Dictionary = socket.get_meta("extras", {})
	var radius: float = float(extras.get("radius", 0.0)) * socket.global_basis.get_scale().x
	shot["mouth"] = socket.global_position
	shot["error"] = socket.global_position.distance_to(shot["spawn"])
	return radius > 0.0 and float(shot["error"]) <= radius and (-socket.global_basis.z).normalized().dot(shot["forward"]) >= 0.99


func _flank_frame_fits(ship_view, offset: Vector3, crop: Vector2i) -> bool:
	var frame := Rect2((Vector2(W, H) - Vector2(crop)) / 2.0, Vector2(crop)).grow(-8.0)
	for mi: MeshInstance3D in ship_view.meshes:
		var box := mi.get_aabb()
		for i in 8:
			var p := mi.global_transform * box.get_endpoint(i) + offset
			if cam.is_position_behind(p) or not frame.has_point(cam.unproject_position(p)):
				_log("%s at %s falls outside the crop at %s" % [ship_view.code, ship_view.global_position + offset, cam.unproject_position(p)])
				return false
	return true


func _start_bench_turn(row: Dictionary) -> void:
	if not is_instance_valid(A):
		return
	# Issue 3140: drive a real ShipView.play_glide yaw spin so the hull rotates through the turn while
	# _glide_thrusters / _emit_glide_jets fire twin-bore RCS puffs anchored to the rotating hp_rcs_* blocks.
	var turn_deg := float(row.get("turn_deg", 60.0))
	var turn_dur := float(row.get("turn_dur", 0.90))
	var turn_yaw: float = A.cur_yaw - deg_to_rad(turn_deg)
	var mass_k := float(row.get("turn_mass", 0.72 if float(A.L) < 18.0 else 0.95))
	A.play_glide([{"kind": "turn", "yaw": turn_yaw, "w": 1.0}], 0.65,
		{"mass": mass_k, "thrusters": true, "duration": turn_dur})


# Stand in for the battle's wreck event so late stills show the hulk resting inside its hex.
func _moment_death(row: Dictionary, cause: String) -> void:
	var target = fx.ship("T")
	var rises := bool(row.get("rises", false))
	if target != null and target.death_big and not rises and not bool(row.get("clear", false)):
		fx.anchor_wreck("T", T.global_position, HEX_S * 0.8)
	fx.death("T", cause, {"rises": rises})


func _moment(row: Dictionary, r: float, crop: Vector2i, cell: Vector2i, d: String, keep := true) -> bool:
	var id := str(row["id"])
	var strict := bool(row.get("strict", false)) or args.has("strict-moments")
	_cam_az = deg_to_rad(float(row.get("cam_az", 0.0)))
	_cam_pitch = deg_to_rad(float(row.get("cam_pitch", rad_to_deg(0.98))))
	_clear()
	_reset_moment_probe()
	var deadstar := bool(row.get("deadstar", false))
	if deadstar != moment_deadstar:
		await _moment_world(deadstar)
	_make_fx()
	# Issue 462: a row may set effect switches (for example reduce flashing). Set by
	# name so a commit without the switch simply ignores it.
	var opts = row.get("fx", {})
	if opts is Dictionary:
		for k in opts:
			fx.set(str(k), opts[k])
	fx.reduce_flashing = bool(row.get("reduce_flashing", fx.reduce_flashing))
	fx.reduce_motion = bool(row.get("reduce_motion", fx.reduce_motion))
	cam.fov = float(row.get("fov_by_camera", {}).get(str(int(r)), 45.0))
	_cam(Vector3.ZERO, r)
	if not headless:
		await fx.warmup(cam)
	await _step()
	seed(2070)
	fx.rng.seed = 11
	var att: Array = row.get("att", ["sunward", "Cruiser"])
	var tgt: Array = row.get("tgt", ["eclipse", "Cruiser"])
	var aat: Array = row.get("att_at", [-34, 0])
	var att_code := str(row.get("att_code", ""))
	var preview := str(args.get("preview-attacker", "")) if bool(row.get("flank_sac_track", false)) else ""
	A = _ship("A", str(att[0]), str(att[1]), Vector3(float(aat[0]), 0, float(aat[1])), 0, att_code,
		false, "", false, preview)
	if A == null:
		return false
	# issue 370: a row may place the target ("tgt_at": [x, z]), for a broadside or a shot from behind
	var tat: Array = row.get("tgt_at", [34, 0])
	# Only the target of a death row can die. Hull and shader warm-up still runs for every ship.
	var fatal := str(row.get("fatal", ""))
	T = _ship("T", str(tgt[0]), str(tgt[1]), Vector3(float(tat[0]), 0, float(tat[1])), int(row.get("tgt_facing", 2)), "",
		row.get("do") == "death" or fatal != "", str(row.get("tgt_tpl", "")), bool(row.get("tgt_flagship", false)))
	if T == null:
		return false
	var settings := {"tgt_flagship": fx.ship("T").flagship, "reduce_flashing": fx.reduce_flashing, "reduce_motion": fx.reduce_motion}
	var track_sacs := bool(row.get("flank_sac_track", false))
	var sacs: Array[Dictionary] = []
	var sac_limits_at: Array = row.get("flank_sac_limits_at", [])
	var sac_stills: Array[Dictionary] = []
	var flank_shots: Array[Dictionary] = []
	var flank_verified := 0
	var first_shot_still := ""
	if track_sacs and fx.ship("A").hull.flank_sacs.size() != 6:
		return _fail_moment(id, r, "expected six skinned flank sacs on the preview attacker")
	if not preview.is_empty():
		settings["preview_attacker_sha256"] = FileAccess.get_sha256(preview)
	if row.has("shield_left"):
		var sh := int(row["shield_left"])
		var unit := _unit(1.0, sh)
		if row.has("shield_max"):
			unit["shp"] = sh
			unit["shMax"] = int(row["shield_max"])
		fx.sync_ship("T", unit)
	# Issue 461: a row may park a third ship beside the target ("near": [faction, class, dx, dz] in world units from
	# the target), for example to show a torpedo hit lighting the hull next to it; and may run the engines at a level
	# ("engine": 0 to 1) instead of the parked glow, for the engine flicker rows at the close cameras.
	var near: Array = row.get("near", [])
	if near.size() >= 4:
		if _ship("N", str(near[0]), str(near[1]), T.global_position + Vector3(float(near[2]), 0.0, float(near[3])), 2) == null:
			return false
	if row.has("engine"):
		for sid in fx.ships.keys():
			fx.set_engine(str(sid), float(row["engine"]))
	# Issue 3061: a row may mark the target selected ("tgt_selected": true), for the shield cage's hover or selection edge
	# (VS_SHIELD_REST=edge). The bench keeps ShipView's processing off, so the eased hover value is set at once.
	if bool(row.get("tgt_selected", false)):
		T.set_selected(true)
		T.drop_hot = 1.0
	var focus: Vector3 = (A if str(row.get("focus", "target")) == "attacker" else T).global_position
	if row.get("focus") == "midpoint":
		focus = A.global_position.lerp(T.global_position, 0.55)
	if row.get("focus") == "pair":
		focus = (A.global_position + T.global_position) * 0.5
	# Issue 461: "attacker_engines" centres on the mean of the attacker's engine nozzles (the engine flicker rows)
	if str(row.get("focus", "")) == "attacker_engines" and fx.ship("A") != null:
		var sa = fx.ship("A")
		var sum := Vector3.ZERO
		for nz in sa.hull.nozzles:
			sum += sa.to_world(nz["p"])
		if sa.hull.nozzles.size() > 0:
			focus = sum / float(sa.hull.nozzles.size())
	# issue 560: a row may move the camera's focus off the ship's centre ("focus_off": [x, z] in world units), for a part
	# such as the aft deck turrets
	var fo: Array = row.get("focus_off", [0, 0])
	focus += Vector3(float(fo[0]), 0.0, float(fo[1]))
	_cam(focus, r)
	var slide: Array = row.get("target_slide", [0.0, 0.0, 1.0])
	var slide_by := Vector3(float(slide[0]), 0.0, float(slide[1]))
	var slide_at := float(row.get("target_slide_at", 0.0))
	if track_sacs:
		var h = fx.ship("A").hull
		for k in h.flank_sacs:
			var mount: Dictionary = h.turrets[k]
			var pivot: Node3D = mount["node"]
			var near_camera := (-pivot.global_basis.z).dot(cam.global_position - pivot.global_position) > 0.0
			sacs.append({"mount": mount, "id": mount["id"], "near": near_camera,
				"min": INF, "max": -INF, "min_s": 0.0, "max_s": 0.0})
		if keep and (not _flank_frame_fits(A, Vector3.ZERO, crop) or not _flank_frame_fits(T, Vector3.ZERO, crop)
				or not _flank_frame_fits(T, slide_by, crop)):
			return _fail_moment(id, r, "the attacker or moving target leaves the clip crop")
	for k in 72:   # 1.2 s: engines up, and any scheduled cut jobs done
		await _step()
	# Issue 1235 run 2: a row may land hits on the target first ("pre": [[kind, weapon, section], ...], one shot each,
	# 0.75 s apart, each on its named hull section: eng, mid or prow; Artoo on PR 1570: without it every hit took "mid")
	# and then set its hull state ("sync_t": a unit view, as the game's sync sends), for worn-ship rows; "do": "hold"
	# then shows the ship as it stands. A commit without these keys ignores them.
	for pv in row.get("pre", []):
		var ph: Array = _hits(1, (pv as Array).size() > 3 and str(pv[3]) == "shield", false)
		if (pv as Array).size() > 2:
			ph[0]["section"] = str(pv[2])
		fx.volley("A", str(pv[0]), "T", {"weapon_id": str(pv[1]), "shots": [true], "hits": ph})
		for k in 45:
			await _step()
	if row.get("sync_t") is Dictionary:
		fx.sync_ship("T", row["sync_t"])
		for k in 30:
			await _step()
		# Issue 1741: a shot still in flight can defer the hull stages. Finish the rebuild before aiming at a wound.
		var ts = fx.ship("T")
		if ts != null:
			for k in 480:
				if fx.now > float(ts.busy_until) + 0.1:
					break
				await _step()
			if fx.now <= float(ts.busy_until) + 0.1:
				_warn("%s at %d: the target was still waiting on a pre shot after 8 s" % [id, int(r)])
			for k in 3:
				ts.flush_damage(fx)
				await _step()
	# Close wound details face the largest open cutout. Camera 170 keeps the board angle. Log the actual pose so these
	# rows are details, not before/after pairs. The shared bench also loads on revisions without the Wounds V2 API.
	_wound = {}
	var breach: Variant = BREACH
	if str(row.get("focus", "")) == "wound" and r < 100.0 and fx.ship("T") != null and breach.has_method("open_mouths"):
		var st = fx.ship("T")
		var best: Dictionary = {}
		var mouths: Array = breach.open_mouths(st)
		for mo in mouths:
			if best.is_empty() or float(mo["R"]) > float(best["R"]):
				best = mo
		# No open cutout means the detail is incomplete, even though its still is kept. V2 off expects none.
		var v2: bool = breach.v2_on()
		_wound = {"mouths": mouths.size(), "v2": v2, "complete": not best.is_empty()}
		if best.is_empty() and v2:
			_warn("LOOK_BENCH WOUND MISSING %s at %d: no open cutout, default camera kept" % [id, int(r)])
		if not best.is_empty():
			var wc: Vector3 = st.to_world(best["c"])
			var wn: Vector3 = (st.to_world(best["c"] + best["n"]) - wc).normalized()
			cam.a = atan2(-wn.z, wn.x)
			cam.b = clampf(acos(clampf(wn.y, -1.0, 1.0)), 0.35, 1.25)
			cam.r = r
			cam.t = wc
			cam.snap()
			_sync_cinema_post_fx(0.0)
			_wound["pose"] = [cam.a, cam.b, cam.r, wc.x, wc.y, wc.z]
			_log("%s wound pose at %d: a %.4f b %.4f r %.1f t (%.2f, %.2f, %.2f)" % [id, int(r), cam.a, cam.b, cam.r, wc.x, wc.y, wc.z])
			for k in 6:
				await _step()
	var cut := str(row.get("cutin", ""))
	if cut != "":
		_moment_cut(cut)
		if cut != "kill":
			for k in 19:   # same 320 ms lead as battle's shot cut
				await _step()
		crop = Vector2i(W, H)   # a cut-in cell shows the whole composition
	fx.rng.seed = 11
	seed(2070)
	var t_ev: float = fx.now
	var impacts: Array = []
	var res := {}
	var death_breakup := ""
	var death_hit: Array = []
	var what := str(row.get("do", "volley"))
	if what == "volley":
		if track_sacs:
			_flank_sample(sacs, 0.0)
			for sac in sacs:
				sac["start"] = sac["end"]
		var first_round: int = (fx.dstate.get("thorn_proj", []) as Array).size() if track_sacs else 0
		res = _moment_volley(row, str(att[0]))
		impacts = res.get("impacts", [])
		if track_sacs:
			settings["flank_volley_fires"] = res.get("fires", [])
			if not _flank_queue_shots(res, first_round, int(row.get("shots", 1)), flank_shots):
				return _fail_moment(id, r, "first flank volley did not spawn every thorn")
		if impacts.is_empty():
			if strict:
				return _fail_moment(id, r, "the volley reported no impact time")
			_warn("%s: the volley reported no impact time; impact anchor set to fire + 0.6 s" % id)
		elif row.get("focus") == "impact":
			var point: Vector3 = res["points"][0]
			focus = focus.lerp(point, 0.65)
			_cam(focus, r)
			settings["impact_point"] = [point.x, point.y, point.z]
	elif what == "break":
		# a hit first, so the bubble is up, then the collapse half a second later
		fx.volley("A", "gauss", "T", {"weapon_id": "gauss", "shots": [true], "hits": _hits(1, true, false)})
		for k in 30:
			await _step()
		t_ev = fx.now
		fx.shield_break("T", 3)
	elif what == "death":
		# issue 1586: a row may pick the small-hull archetype ("arch": 0 torch, 1 snap, 2 roll, 3 pop); a commit without
		# the archetypes ignores it
		if row.has("arch") and fx.ship("T") != null:
			fx.ship("T").set_meta("death_arch_force", int(row["arch"]))
		# and may put the Hollow Sun's well near the target ("well": [dx, dy, dz] from the target) for a tidal kill;
		# a strike craft target is a "Squadron" class (fx treats that class as a wing)
		if row.has("well"):
			var wv: Array = row["well"]
			fx.well = T.global_position + Vector3(float(wv[0]), float(wv[1]), float(wv[2]))
		# Issue 1875: pin the existing death override for matched clips, without touching the game's seeded pick.
		var target = fx.ship("T")
		if row.has("breakup_force"):
			var last: Array = target.get_meta("last_hit", [])
			if last.is_empty():
				return _fail_moment(id, r, "forced death has no hit")
			var hit: Vector3 = last[0]
			death_hit = [hit.x, hit.y, hit.z]
			target.set_meta("breakup_force", str(row["breakup_force"]))
		_log("%s: death call at %.2f (step %d)" % [id, fx.now, steps])   # issue 1236: one line a death row
		_moment_death(row, str(row.get("cause", "blast")))
		if row.has("breakup_force"):
			death_breakup = str(target.get_meta("death_breakup", ""))
			if death_breakup != str(row["breakup_force"]):
				return _fail_moment(id, r, "death picked '%s', expected '%s'" % [death_breakup, row["breakup_force"]])
		if row.has("well"):
			fx.later(fx.now + 8.0, func l_well_off() -> void: fx.well = Vector3.INF)
		if death_audio != null:
			death_audio.watch("T", T.global_position)
	# issue 370 (attach points): where a launch, the movement jets and the wounds start on the attacker's hull
	elif what == "tick":
		if row.has("well"):
			var wv: Array = row["well"]
			fx.well = T.global_position + Vector3(float(wv[0]), float(wv[1]), float(wv[2]))
		fx.tick("T", str(row["kind"]))
	elif what == "launch":
		fx.launch("A", "T")
	elif what == "jets":
		# every movement jet ShipView fires, at once; the bench keeps ShipView's processing off, so each puff stays where
		# it started unless step_jets is set (issue 2042: steps puffs and fires repeat bursts so motion strings show)
		var first_puff: int = A.puffs.size()
		A._retro_puffs(1.0)
		A._aft_puffs(1.0)
		A._side_puffs(1.0, 1.0)
		A._couple_puffs(1.0, 1.0)
		# The directional jets read their instance uniforms, not the old sprite tint.
		if row.get("jet_tint", "") == "damage_glow" and not headless:
			if A.puffs.size() <= first_puff:
				return _fail_moment(id, r, "no movement jets to tint")
			var glow: Color = fx.faction_info(str(att[0])).damage_glow
			for i in range(first_puff, A.puffs.size()):
				var puff: Dictionary = A.puffs[i]
				var jet := puff.n as MeshInstance3D
				if jet == null or not bool(puff.get("rcs", false)):
					return _fail_moment(id, r, "movement jet has no directional shader")
				jet.set_instance_shader_parameter("core_col", Vector3(glow.r, glow.g, glow.b))
	elif what == "move":
		# issue 2042: drive A forward along +X so moving nozzle trails build and taper cleanly behind the stern
		fx.set_engine("A", float(row.get("engine", 1.6)))
	elif what == "turn":
		# issue 3140: real ShipView.play_glide yaw turn driving _glide_thrusters and live nozzle-locked RCS puffs.
		fx.set_engine("A", float(row.get("engine", 0.3)))
		_start_bench_turn(row)
	elif what == "thruster_states":
		# issue 3140: three-state thruster capture row (parked -> cruise -> real play_glide turn) in one timeline.
		fx.set_engine("A", float(row.get("parked_engine", 0.3)))
	elif what == "wing":
		# issue 2042: step a live patrol SquadronWing so its craft weave and draw trails on the shared kit
		if A.hull != null and A.hull.has_method("step"):
			A.hull.patrol_limit = HT.wing_reach()   # issue 2499: the battle wing's own patrol reach
			A.hull.patrol_target = 1.0
			A.hull.max_span = HT.wing_span()   # issue 2499: and its span cap (the Chorus swarm draws its spores smaller)
			A.hull.fit_formation()
			A.hull.fit_span()
			A.L = A.hull.length
			A.hull.step(0.0)
			for wk in 24:
				A.hull.step(STEP)
				if fx.has_method("step"):
					await _step()
			t_ev = fx.now
	elif what == "sync":
		# issue 1587: the event is a hull state change ("sync_ev", a unit view as the game's sync sends), for a section
		# crossing into stage 3 or 4 (the one-shot blowout); a commit without this key shows the ship unchanged
		if row.get("sync_ev") is Dictionary:
			fx.sync_ship("T", row["sync_ev"])
	elif what == "wounds":
		fx.sync_ship("A", {"hp": 25.0, "maxHp": 100.0, "burning": false, "sh": [5, 5, 5, 5],
			"sec": {"eng": {"hp": 10, "max": 100}, "mid": {"hp": 10, "max": 100}, "prow": {"hp": 10, "max": 100}}})
	elif what == "build_d":
		_build_d(row, str(row["event"]))
	elif what == "station_fall":
		# Issue 3303: fall a real 19-hex board station so look_bench captures station-loss cores at cams 170 and 26.
		var st_kind := str(row.get("station_kind", "ring"))
		var board: Node3D = _prop_board({}, [{"kind": "station", "cells": _bench_disk(2)}], {}, [], st_kind)
		var st_node: Node3D = null
		for n in board.find_children("*", "Node3D", true, false):
			if n.has_meta("station_T2"):
				st_node = n
				break
		if st_node == null:
			for n in board.find_children("*", "Node3D", true, false):
				if n.has_meta("station_kind") or n.name.begins_with("StationDock"):
					st_node = n
					break
		if st_node == null:
			return _fail_moment(id, r, "station_fall found no board station")
		if is_instance_valid(A): A.visible = false
		if is_instance_valid(T): T.visible = false
		focus = st_node.global_position
		_cam(focus, r)
		for k in 4:
			await _step()
		t_ev = fx.now
		fx.station_fall(st_node, str(row.get("station_faction", tgt[0])))
	elif what == "wisp":
		# Isolate the real turret/mount/nozzle picture without a nearby full wound or a spark hiding it.
		var target = fx.ship("T")
		var e := {"id": "bench_wisp"}
		if not target.hull.turrets.is_empty():
			e["tur"] = 0
		elif not target.hull.nozzles.is_empty():
			e["mp"] = target.hull.nozzles[0]["p"]
		else:
			var anchor: Dictionary = target._anchor(1, "a")
			if anchor.is_empty():
				_warn(id + ": no wisp source")
				return false
			e["mp"] = anchor.p
		target._build_wisp(fx, e)
		_cam(target.to_world(e.source), r)
	# Issue 2044: frame the same existing source in both revisions, rather than picking a screen offset per hull.
	match str(row.get("focus_site", "")):
		"mid_wound":
			var target = fx.ship("T")
			var anchor: Dictionary = target._anchor(1, "a")
			if not anchor.is_empty():
				focus = target.to_world(anchor.p)
			_cam(focus, r)
		"wing_lead":
			if not T.hull.craft.is_empty():
				_cam(T.hull.craft[0].global_position, r)
	var anchors := {"fire": t_ev, "event": t_ev, "impact": t_ev + (float(impacts[0]) if impacts.size() > 0 else 0.6)}
	var fatal_at := float(anchors["impact"]) + float(row.get("fatal_after_impact", 0.90)) if fatal != "" else INF
	var sync_after: Variant = row.get("sync_after_impact")
	var wound_at := float(anchors["impact"]) + float(row.get("wound_after_impact", 0.50)) if sync_after is Dictionary else INF
	anchors["wound"] = wound_at
	# Issue 504: a row may fire a second volley from A at T during the event ("also": [seconds after the event, kind,
	# weapon]), for example a torpedo landing on a dying capital; the "also" anchor is that volley's first impact.
	var also: Array = row.get("also", [])
	if what == "volley" and row.has("shot_focus") and not _frame_moment_volley(row, res, anchors, r):
		return false
	var shadow_probe := str(row.get("shadow_probe", ""))
	if shadow_probe not in ["", "no_ship_shadows", "high_bias", "front_face_shadows", "normals"]:
		return _fail_moment(id, r, "unknown shadow probe " + shadow_probe)
	var casters := _moment_shadow_probe(shadow_probe)
	if shadow_probe == "front_face_shadows" and casters.is_empty():
		return _fail_moment(id, r, "no standard ship casters for the shadow face comparison")
	var iris: MeshInstance3D
	var iris_state := str(row.get("aperture_state", ""))
	if not iris_state.is_empty():
		for point in fx.ship("A").hull.points["gun"]:
			if point["slot"] == int(row["slot"]) and point.has("iris"):
				iris = point["iris"]
				break
		if iris == null or iris_state not in ["closed", "open"]:
			return _fail_moment(id, r, "aperture state check needs a fixed Iris and an open or closed row")
	var wins: Array = []
	var total := 0
	for wv in row.get("windows", [["impact", -0.07, 12]]):
		wins.append({"anchor": str(wv[0]), "at": float(wv[1]), "n": int(wv[2]), "got": 0, "next": -1})
		total += int(wv[2])
	# issue 1877: a "clip" row saves every cell as its own frame (DIR/moments/<id>__c<cam>/f000.png ...) for a video,
	# since a long strip passes Godot's 16384-pixel image limit; the strip is then not made
	var clip := bool(row.get("clip", false))
	var clip_dir := d.path_join("%s__c%d" % [id, int(r)])
	var clip_bad: Array = []   # frames that failed to save (a clip row with any missing frame fails, Artoo on PR 1904)
	# a "strict" still row fails the same way on a blank cell, a window that never opened or a strip that did not save
	# (Artoo on PR 1904: the acid colour proof rows must not pass with a blank cell)
	if clip and keep:
		var mk := DirAccess.make_dir_recursive_absolute(clip_dir)
		if mk != OK or not DirAccess.dir_exists_absolute(clip_dir):
			return _fail_moment(id, r, "clip folder %s could not be made (error %d)" % [clip_dir, mk])
	var strip := Image.create_empty(1 if clip else cell.x * total, cell.y, false, Image.FORMAT_RGB8)
	var ci := 0
	var cells: Array = []
	var review_times: Array = row.get("review_times", [])
	# Opt-in native pixels for the named frames, alongside the usual strip or clip.
	var save_review := bool(row.get("save_review_crops", false)) and keep and not headless
	var review_saved := {}
	var focus_by_window: Array = row.get("focus_by_window", [])
	var event_target: Vector3 = Vector3(float(tat[0]), 0, float(tat[1]))
	var guard := 0
	var wi := 0
	var step_jets := what == "jets" and bool(row.get("step_jets", false))
	var jet_burst_t := 0.0
	var ts_stage := 0
	var ts_cruise_at := float(row.get("cruise_at", 0.35))
	var ts_turn_at := float(row.get("turn_at", 1.15))
	var move_speed := float(row.get("move_speed", 22.0))
	var move_dur := float(row.get("move_dur", 0.75))
	var brake_at := float(row.get("brake_at", 0.55))
	var focus_mode := str(row.get("focus", "target"))
	var track_hulk := bool(row.get("seek_hulk", false))
	var start_pos: Vector3 = T.global_position
	var travel: Vector3 = T.global_basis.x.normalized() * 12.0 if what == "drive" else Vector3.ZERO
	var hit_probe = null
	if headless and keep and row.get("check_hit_origins", false):
		hit_probe = load("res://fx/test/pilot_layer_checks.gd").new()
	var hit_ship = fx.ship("T") if hit_probe != null else null
	if hit_probe != null:
		var contacts: Array = res.get("points", [])
		if hit_ship == null or contacts.size() != 1:
			return _fail_moment(id, r, "the hit origin check needs one resolved hull contact")
		hit_probe.hit_contact = hit_ship.xf().affine_inverse() * (contacts[0] as Vector3)
	while wi < wins.size() and guard < 900:
		var w: Dictionary = wins[wi]
		if track_sacs:
			var elapsed: float = fx.now - t_ev
			var u := smoothstep(slide_at, slide_at + float(slide[2]), elapsed)
			T.global_position = start_pos + u * slide_by
			_flank_sample(sacs, elapsed)
			while flank_verified < flank_shots.size() and fx.now + 1e-4 >= float(flank_shots[flank_verified]["fire"]):
				var shot := flank_shots[flank_verified]
				var at_mouth := _flank_check_shot(sacs, shot)
				_log("%s c%d shot %d seat %d spawn %s at %.3fs" % [id, int(r), flank_verified + 1,
					shot["seat"], str(shot["spawn"]), float(shot["fire"]) - t_ev])
				if not at_mouth:
					return _fail_moment(id, r, "thorn did not leave within the radius and along the facing of a near-side mouth")
				flank_verified += 1
		if step_jets and is_instance_valid(A):
			A._puffs_step(STEP)
			jet_burst_t += STEP
			if jet_burst_t >= 0.075:
				jet_burst_t = 0.0
				A._retro_puffs(1.0)
				A._couple_puffs(1.0, 1.0)
		elif what == "move" and is_instance_valid(A):
			var elapsed: float = float(fx.now) - t_ev
			if elapsed <= move_dur:
				A.position.x += move_speed * STEP
			if elapsed >= brake_at:
				fx.set_engine("A", 0.0)
			var track_p: Vector3 = A.global_position
			if focus_mode == "attacker_engines" and fx.ship("A") != null:
				var sa2 = fx.ship("A")
				if sa2.hull.nozzles.size() > 0:
					var sum2 := Vector3.ZERO
					for nz in sa2.hull.nozzles:
						sum2 += sa2.to_world(nz["p"])
					track_p = sum2 / float(sa2.hull.nozzles.size())
			_cam(track_p + Vector3(float(fo[0]), 0.0, float(fo[1])), r)
		elif what == "turn" and is_instance_valid(A):
			A._step_motion(STEP)
			_cam(A.global_position + Vector3(float(fo[0]), 0.0, float(fo[1])), r)
		elif what == "thruster_states" and is_instance_valid(A):
			var elapsed_ts: float = float(fx.now) - t_ev
			if elapsed_ts >= ts_turn_at:
				if ts_stage < 2:
					ts_stage = 2
					fx.set_engine("A", float(row.get("parked_engine", 0.3)))
					_start_bench_turn(row)
				A._step_motion(STEP)
				_cam(A.global_position + Vector3(float(fo[0]), 0.0, float(fo[1])), r)
			elif elapsed_ts >= ts_cruise_at:
				if ts_stage < 1:
					ts_stage = 1
					fx.set_engine("A", float(row.get("cruise_engine", 1.6)))
				A.position.x += move_speed * STEP
				var track_ts: Vector3 = A.global_position
				if fx.ship("A") != null and fx.ship("A").hull.nozzles.size() > 0:
					var sum_ts := Vector3.ZERO
					for nz in fx.ship("A").hull.nozzles:
						sum_ts += fx.ship("A").to_world(nz["p"])
					track_ts = sum_ts / float(fx.ship("A").hull.nozzles.size())
				_cam(track_ts + Vector3(float(fo[0]), 0.0, float(fo[1])), r)
		elif what == "wing" and is_instance_valid(A) and A.hull != null and A.hull.has_method("step"):
			A.hull.step(STEP)
		if fx.now + 1e-4 >= wound_at:
			wound_at = INF
			fx.sync_ship("T", sync_after)
		if fx.now + 1e-4 >= fatal_at:
			fatal_at = INF
			if cut != "":
				_moment_cut("kill")
			_moment_death(row, fatal)
			if death_audio != null:
				death_audio.watch("T", T.global_position)
		if w["anchor"] == "core":
			var core: float = fx.death_core_at("T")
			anchors["core"] = core if core >= 0.0 else INF
		if w["anchor"] == "split":
			var sh = fx.ships.get("T")
			var split_t: float = float(sh.get_meta("death_split", t_ev + 1.0)) if sh != null else t_ev + 1.0
			anchors["split"] = split_t
		if also.size() >= 3 and not anchors.has("also_fired") and fx.now + 1e-4 >= t_ev + float(also[0]):
			anchors["also_fired"] = fx.now
			# Release at the new target position. A thorn's travel path is fixed when the volley is ordered.
			var first_round: int = (fx.dstate.get("thorn_proj", []) as Array).size() if track_sacs else 0
			var ares: Dictionary = fx.volley("A", str(also[1]), "T", {"weapon_id": str(also[2]), "shots": [true], "hits": _hits(1, false, false)})
			var aimp: Array = ares.get("impacts", [])
			if track_sacs:
				if aimp.is_empty() or not _flank_queue_shots(ares, first_round, 1, flank_shots):
					return _fail_moment(id, r, "the second flank volley did not fire")
				for fire in ares["fires"]:
					settings["flank_volley_fires"].append(fx.now - t_ev + float(fire))
			anchors["also"] = fx.now + (float(aimp[0]) if aimp.size() > 0 else 0.6)
			_log("%s: also volley %s at %.3f, impact at %.3f" % [id, str(also[1]), fx.now - t_ev, float(anchors["also"]) - t_ev])
		var start: float = float(anchors.get(w["anchor"], t_ev)) + float(w["at"])
		if w["anchor"] == "also" and not anchors.has("also"):
			start = INF
		# Long hulk rows step to the next sample after the death beat, then follow the same drifting wreck in both runs.
		if track_hulk and ci > 0 and int(w["got"]) == 0 and start - fx.now > 4.0:
			fx.step(start - fx.now - STEP)
		var take := false
		if int(w["got"]) == 0:
			take = fx.now + 1e-4 >= start
		else:
			take = steps >= int(w["next"])
		if take:
			if not headless and int(w["got"]) == 0 and wi < focus_by_window.size():
				var shot_focus: Vector3 = focus
				match str(focus_by_window[wi]):
					"flight": shot_focus = A.position.lerp(event_target, 0.52)
					"target": shot_focus = event_target
					"blink_end": shot_focus = event_target + Vector3(-24.0, 0.0, -7.0)
				_cam(shot_focus, r)
				await RenderingServer.frame_post_draw
			if track_hulk:
				var hulk: Node3D
				for wreck in fx.dstate.get("wrecks", []):
					if wreck.id == "T" and wreck.get("hulk", false) and not wreck.nodes.is_empty():
						hulk = wreck.nodes[0]
						break
				if not is_instance_valid(hulk):
					return _fail_moment(id, r, "no target hulk at %.2f s" % (fx.now - t_ev))
				_cam(hulk.global_position, r)
				await _step()
			var fx_rows := OS.get_environment("VS_LB_FX_TRACE")
			if fx_rows != "" and int(w["got"]) == 0 and (fx_rows == "1" or id in fx_rows.split(",")):
				if headless:
					_cam(event_target if str(focus_by_window[wi] if wi < focus_by_window.size() else "") == "target" else focus, r)
				preload("res://bench/wreck_pixel_dump.gd").fx_trace(self, vp, "%s__c%d_w%d t %.4f" % [id, int(r), wi, fx.now - t_ev])
			if OS.get_environment("VS_LB_DUMP") != "" and int(w["got"]) == 0:
				if headless:
					_cam(event_target if str(focus_by_window[wi] if wi < focus_by_window.size() else "") == "target" else focus, r)
				preload("res://bench/wreck_pixel_dump.gd").dump(self, vp, "%s/%s__c%d_w%d" % [OS.get_environment("VS_LB_DUMP"), id, int(r), wi])
			var img := _grab() if keep and not headless else null
			var sample := {"t": snappedf(fx.now - t_ev, 0.0001), "step": steps}
			if iris != null:
				var weight := iris.get_blend_shape_value(iris.find_blend_shape_by_name(&"IrisOpen"))
				if not iris.is_visible_in_tree() or (weight < 0.99 if iris_state == "open" else weight > 0.01):
					return _fail_moment(id, r, "Iris %s is not visibly %s (blend %.3f)" % [iris.name, iris_state, weight])
				sample["aperture"] = {"node": str(iris.name), "open_weight": weight}
			if track_sacs and flank_verified > 0 and first_shot_still.is_empty() and bool(row.get("flank_first_shot_still", false)) \
					and int(r) == int(row.get("flank_sac_still_camera", -1)) and keep and not headless:
				var name := "%s__c%d__first_shot.png" % [id, int(r)]
				var mouth: Array[Vector3] = [flank_shots[0]["mouth"]]
				if img == null or not _flank_still(img, mouth, d.path_join(name), cell):
					return _fail_moment(id, r, "could not save ringed firing mouth " + name)
				first_shot_still = "moments/" + name
			if track_sacs and sac_stills.size() < sac_limits_at.size() and float(sample["t"]) >= float(sac_limits_at[sac_stills.size()]):
				var pose := {"t": sample["t"], "yaw": sacs.map(func(sac: Dictionary): return sac["end"])}
				if int(r) == int(row.get("flank_sac_still_camera", -1)) and keep and not headless:
					var side := "first_limit" if sac_stills.is_empty() else "second_limit"
					var name := "%s__c%d__%s.png" % [id, int(r), side]
					var sac_roots: Array[Vector3] = []
					for sac in sacs:
						if bool(sac["near"]):
							sac_roots.append(sac["mount"]["node"].global_position)
					if img == null or not _flank_still(img, sac_roots, d.path_join(name), cell):
						return _fail_moment(id, r, "could not save ringed sac roots " + name)
					pose["file"] = "moments/" + name
				sac_stills.append(pose)
			if int(w["got"]) == 0:
				for review in review_times:
					if w["anchor"] == review[1] and is_equal_approx(float(w["at"]), float(review[2])):
						sample["review"] = str(review[0])
						break
			if save_review and sample.has("review"):
				var stage: String = sample["review"]
				var code := str(T.code) if is_instance_valid(T) else id
				var file := "%s__%s__c%d__%s.png" % [code, id, int(r), stage]
				var dest := d.path_join(file)
				if img == null or preload("res://tools/picture_provenance.gd").save_png(_crop(img, crop, crop), dest,
						preload("res://tools/picture_provenance.gd").capture_stage(), true) != OK:
					return _fail_moment(id, r, "could not save review crop " + file)
				sample["review_file"] = "moments/" + file
				review_saved[stage] = true
				if row.get("measure_rupture", false):
					_wound_spots(dest, crop)
			if clip:
				if keep:
					var fp := clip_dir.path_join("f%03d.png" % ci)
					if img == null and not headless:
						clip_bad.append("f%03d.png (no frame grabbed)" % ci)
					elif img != null:
						var se: Error = preload("res://tools/picture_provenance.gd").save_png(_crop(img, crop, cell), fp,
							preload("res://tools/picture_provenance.gd").capture_stage(), true)
						if se != OK:
							clip_bad.append("f%03d.png (save error %d)" % [ci, se])
			elif img != null:
				var still := _crop(img, crop, cell)
				strip.blit_rect(still, Rect2i(Vector2i.ZERO, cell), Vector2i(ci * cell.x, 0))
				if row.get("measure_rupture", false) and sample.get("review") == "peak":
					var pixels := await _rupture_pixels(still, crop, cell)
					if pixels.is_empty():
						return _fail_moment(id, r, "could not read the frozen comparison cell")
					sample["rupture_pixels"] = pixels
					_log("%s cam %d peak: %d px, mean RGB %s" % [id, int(r), pixels.pixel_area, str(pixels.mean_rgb)])
			elif strict and keep and not headless:
				clip_bad.append("cell %d (no frame grabbed)" % ci)
			cells.append(sample)
			ci += 1
			w["got"] = int(w["got"]) + 1
			w["next"] = steps + 2   # 30 frames a second: every second 1/60 s frame
			if int(w["got"]) >= int(w["n"]):
				wi += 1
				continue
		if travel != Vector3.ZERO:
			var offset: Vector3 = travel * (fx.now + STEP - t_ev)
			T.global_position = start_pos + offset
			_cam(focus + offset, r)
		await _step()
		for pair in casters:
			var source: MeshInstance3D = pair[0]
			var caster: MeshInstance3D = pair[1]
			for i in source.get_blend_shape_count():
				caster.set_blend_shape_value(i, source.get_blend_shape_value(i))
		if hit_probe != null: hit_probe.sample_hit_origins(cam, fx, hit_ship)
		guard += 1
	if hit_probe != null and not hit_probe.finish_hit_origins(cam, hit_ship):
		return _fail_moment(id, r, "flash, fireball or ejecta failed the hull contact check")
	if wi < wins.size():
		_warn("%s at %d: only %d of %d cells (a window never opened)" % [id, int(r), ci, total])
		if strict and not keep:
			return _fail_moment(id, r, "warm pass took %d of %d cells" % [ci, total])
	if not keep:
		return true
	if save_review:
		for review in review_times:
			if not review_saved.has(str(review[0])):
				return _fail_moment(id, r, "missing review crop " + str(review[0]))
	# issue 1777 (Artoo on PR 1786): record the hull the target resolved to; a row naming "expect_code" says loudly when
	# the faction and class drew a different hull (a later remap), so a capture bat can fail on it
	var tcode := str(T.code) if is_instance_valid(T) else ""
	var acode := str(A.code) if is_instance_valid(A) else ""
	if row.has("expect_code") and tcode != str(row["expect_code"]):
		_warn("%s: target drew %s, the row expects %s" % [id, tcode, str(row["expect_code"])])
		_log("LOOK_BENCH CODE MISMATCH %s: drew %s, expected %s" % [id, tcode, str(row["expect_code"])])
		if strict:
			return _fail_moment(id, r, "target drew %s, expected %s" % [tcode, str(row["expect_code"])])
	if row.has("expect_att_code") and str(A.code) != str(row["expect_att_code"]):
		_warn("%s: attacker drew %s, the row expects %s" % [id, str(A.code), str(row["expect_att_code"])])
		_log("LOOK_BENCH CODE MISMATCH %s: drew %s, expected %s" % [id, str(A.code), str(row["expect_att_code"])])
		if strict:
			return _fail_moment(id, r, "attacker drew %s, expected %s" % [acode, str(row["expect_att_code"])])
	if row.has("expect_craft") and not args.has("allow-blocks"):
		var craft_code := ""
		if is_instance_valid(T) and is_instance_valid(T.hull):
			var craft = T.hull.get("craft")
			if craft is Array and not craft.is_empty() and is_instance_valid(craft[0]):
				craft_code = str(craft[0].get_meta("model_code", ""))
		if craft_code != str(row.expect_craft):
			_warn("%s: wing drew %s, the row expects %s" % [id, craft_code, row.expect_craft])
			if strict:
				return _fail_moment(id, r, "wing drew %s, expected %s" % [craft_code, str(row.expect_craft)])
	if track_sacs:
		var guns: Dictionary = fx.ship("A").hull.attach_counts.get("gun", {})
		var hp := int(guns.get("hp", 0))
		var ray := int(guns.get("ray", 0))
		_log("%s c%d gun hp %d ray %d" % [id, int(r), hp, ray])
		if flank_verified != flank_shots.size() or hp != flank_shots.size() or ray != 0 or int(guns.get("skip", 0)) != 0:
			return _fail_moment(id, r, "expected every thorn to use a verified authored mouth, with zero rays or skips")
		settings["flank_shots"] = flank_shots
		if not first_shot_still.is_empty():
			settings["flank_first_shot_still"] = first_shot_still
		var summary: Array[Dictionary] = []
		var limits := 0
		var bad_sacs: PackedStringArray = []
		for i in sacs.size():
			var sac := sacs[i]
			summary.append({"id": sac["id"], "near": sac["near"], "start": sac["start"], "min": sac["min"],
				"min_s": sac["min_s"], "max": sac["max"], "max_s": sac["max_s"], "end": sac["end"]})
			_log("%s c%d %s (%s): start %+.1f, min %+.1f at %.2fs, max %+.1f at %.2fs, end %+.1f deg" %
				[id, int(r), sac["id"], "near" if sac["near"] else "far", sac["start"], sac["min"], sac["min_s"],
				sac["max"], sac["max_s"], sac["end"]])
			if bool(sac["near"]):
				if float(sac["max"]) - float(sac["min"]) < 20.0 or absf(float(sac["end"])) > 0.5:
					bad_sacs.append(str(sac["id"]))
				if sac_stills.size() == 2:
					var at_first := float(sac_stills[0]["yaw"][i])
					var at_last := float(sac_stills[1]["yaw"][i])
					var limit := float(sac["mount"]["skin_yaw"])
					if absf(absf(at_first) - limit) < 0.5 and absf(at_first + at_last) < 0.5:
						limits += 1
			elif maxf(absf(float(sac["min"])), absf(float(sac["max"]))) > 0.5:
				bad_sacs.append(str(sac["id"]))
		settings["flank_yaw"] = summary
		settings["flank_limit_poses"] = sac_stills
		if not bad_sacs.is_empty():
			return _fail_moment(id, r, "near-side sacs must swing 20 degrees and return, and far-side sacs must stay at rest: " + ", ".join(bad_sacs))
		if limits < 2:
			return _fail_moment(id, r, "fewer than two near-side sacs reached both limits at the still times")
	if clip:
		# Every numbered frame must be on disk, and a stale frame cannot cover a failed read or save this run.
		if not headless:
			for fi in total:
				var fn := "f%03d.png" % fi
				if not FileAccess.file_exists(clip_dir.path_join(fn)) and not clip_bad.any(func(b): return str(b).begins_with(fn)):
					clip_bad.append(fn + " (missing)")
		if ci != total or not clip_bad.is_empty():
			return _fail_moment(id, r, "clip row failed: %d of %d frames taken; bad: %s" % [ci, total, ", ".join(clip_bad)])
		# Artoo on PR 2230: a headless row wrote no frames, so it is simulation-only and links no file.
		report["stills"].append({"part": "moments", "id": id, "cam": int(r), "file": "" if headless else "moments/%s__c%d/" % [id, int(r)],
			"cells": cells, "impacts": impacts, "clip": true, "sim_only": headless, "settings": settings})
		if row.has("breakup_force"):
			report["stills"][-1]["death_breakup"] = death_breakup
			report["stills"][-1]["death_hit"] = death_hit
		_log("%s at %d: %d clip frames" % [id, int(r), ci])
		return true
	var name := "%s__c%d.png" % [id, int(r)]
	if strict and (ci != total or not clip_bad.is_empty()):
		return _fail_moment(id, r, "strict row failed: %d of %d cells taken; bad: %s" % [ci, total, ", ".join(clip_bad)])
	if not headless:
		var picture := preload("res://tools/picture_provenance.gd")
		var saved := preload("res://tools/picture_provenance.gd").save_png(strip, d.path_join(name), picture.capture_stage(), true)
		if strict and (saved != OK or not FileAccess.file_exists(d.path_join(name))):
			return _fail_moment(id, r, "strict row failed: %s (save error %d)" % [name, saved])
	report["stills"].append({"part": "moments", "id": id, "cam": int(r), "file": "" if headless else "moments/" + name, "cells": cells,
		"impacts": impacts, "code": tcode, "attacker_code": acode, "sim_only": headless, "settings": settings})
	if not _wound.is_empty():
		report["stills"][-1]["wound"] = _wound.duplicate()
	_log("%s at %d: %d cells" % [id, int(r), ci])
	return true


func _fail_moment(id: String, r: float, why: String) -> bool:
	failed = "%s at %d: %s" % [id, int(r), why]
	_warn("LOOK_BENCH " + failed)
	return false


# ---------------------------------------------------------------- props (issue 1767): stations and hulks on the live board

class PropRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w


const PROP_CELL := Vector2i(1280, 720)


# the real render/board.gd built over `terrain` (and station holes), in the bench world, for one board of the part
func _prop_board(terrain: Dictionary, holes: Array, map: Dictionary, units: Array, kind: String, props_world := false) -> Node3D:
	var hexes := []
	for q in range(-8, 9):
		for r in range(-8, 9):
			if absi(q + r) <= 8:
				hexes.append({"q": q, "r": r})
	var m := map.duplicate()
	m["holes"] = holes
	var rules := PropRules.new()
	rules.v = {"hexes": hexes, "terrain": terrain, "units": units, "map": m}
	rules.w = {"seed": 7, "biome": {"rock": "stone", "planet": 4, "station": kind}}
	var board: Node3D = load("res://render/board.gd").new()
	board.name = "prop_board"
	board.props_world = props_world   # true: the world draws rocks and debris, as in a battle (battle.gd)
	world.add_child(board)
	board.build(rules)
	return board


func _prop_still(item: String, focus: Vector3, cams: Array, keep_y := false) -> void:
	var d := out.path_join("props")
	DirAccess.make_dir_recursive_absolute(d)
	for r in cams:
		_cam(focus, float(r), keep_y)
		for k in 8:
			await _step()
		var img := _grab()
		if img == null:
			_prop_fail("empty frame for %s c%d" % [item, int(r)])
			continue
		var name := "%s__c%d.png" % [item, int(r)]
		var path := d.path_join(name)
		# Artoo on PR 1772: a still counts only when the writer says OK and both the picture and its sidecar are on disk
		var err := preload("res://tools/picture_provenance.gd").save_png(_crop(img, PROP_CELL, PROP_CELL), path, preload("res://tools/picture_provenance.gd").capture_stage())
		if err != OK or not FileAccess.file_exists(path) or not FileAccess.file_exists(path + ".provenance.json"):
			_prop_fail("%s not saved (writer %d)" % [name, int(err)])
			continue
		report["stills"].append({"part": "props", "id": item, "cam": int(r), "file": "props/" + name, "step": steps,
			"old_path": OS.get_environment("VS_1767_OLD") == "1"})


var prop_failures: Array = []


func _prop_fail(why: String) -> void:
	prop_failures.append(why)
	_warn("props FAIL " + why)


# Issue 3986 (Neon R547 on fixed_1214_station, blocker 3): where a station item's cam 26 aims. Cam 170 keeps the midpoint
# of the station and the parked cruiser (the fleet scale comparison); the close look aims at the drawn station's own world
# box (A4P.visual_centre: the outpost's lift and a fitted station's scale included, its drifting debris left out), so cam
# 26 shows the outpost's drums, arms and tower and T2's core instead of the hex plane under them. T2 first, else the old
# path's O1_37 root; `fallback` when the board drew no station.
static func prop_focus26(board: Node, fallback: Vector3) -> Vector3:
	for want in ["station_T2", "station_kind"]:
		for n in board.find_children("*", "Node3D", true, false):
			if n.has_meta(want):
				return A4P.visual_centre(n as Node3D)
	return fallback


func _bench_disk(rings: int) -> Array:
	var out: Array = []
	for q in range(-rings, rings + 1):
		for r in range(-rings, rings + 1):
			if absi(q + r) <= rings:
				out.append([q, r])
	return out


func _props_part() -> void:
	var tag := "old" if OS.get_environment("VS_1767_OLD") == "1" else "new"
	prop_failures.clear()
	var want := 0
	await _world({"rock": "stone", "planet": 4}, {}, [{"q": 0, "r": 0}])
	report["parts"]["props"] = {"region": str(wld.setting.get("region", "")), "path": tag}
	var stations := [
		# item, terrain cells, holes, map, ship hex (the next hex out, for lamp spill), biome kind
		["ST1_teaching_3hex", ["0,0", "1,0", "0,1"], [], {"station": {"q": 0, "r": 0}, "stationR": 1}, Vector2i(1, 1), "rig"],
		["ST2_big_19hex", [], [], {"station": {"q": 0, "r": 0}, "stationR": 2}, Vector2i(3, 0), "ring"],
		["ST3_hole_1hex", [], [{"kind": "station", "cells": [[0, 0]]}], {}, Vector2i(1, 0), "spire"],
		# issue 2459: a 19 and a 37 hex station hole each draw one station sized to the hole (Ryan's Nov 30 playtest)
		["ST4_hole_19hex", [], [{"kind": "station", "cells": _bench_disk(2)}], {}, Vector2i(3, 0), "rig"],
		["ST5_hole_37hex", [], [{"kind": "station", "cells": _bench_disk(3)}], {}, Vector2i(4, 0), "rig"],
	]
	for st in stations:
		var cells: Array = st[1]
		if str(st[0]).begins_with("ST2"):
			for q in range(-2, 3):
				for r in range(-2, 3):
					if absi(q + r) <= 2:
						cells.append("%d,%d" % [q, r])
		var terrain := {}
		for k in cells:
			terrain[k] = "station"
		_clear()
		seed(2070)
		fx.rng.seed = 11
		var board := _prop_board(terrain, st[2], st[3], [], str(st[5]))
		var sh: Vector2i = st[4]
		var sp := _hex(sh.x, sh.y)
		var sv = _ship("A", "meridian", "Cruiser", sp, 3)
		if sv == null:
			return
		# the station the item is about must be the path's own: T2 after; before, O1_37 off the big cluster
		var t2n := 0
		var o1n := 0
		for n in board.find_children("*", "Node3D", true, false):
			if n.has_meta("station_T2"):
				t2n += 1
				report["parts"]["props"]["%s_scale" % st[0]] = snappedf(float(n.get_meta("station_scale", n.scale.x)), 0.001)
			elif n.name.begins_with("StationDock"):
				# Fable on PR 1772 (item 7): a station hex no mesh covers gets a grey dock drum; count them per item
				report["parts"]["props"]["%s_docks" % st[0]] = int(report["parts"]["props"].get("%s_docks" % st[0], 0)) + 1
			elif n.has_meta("station_kind"):
				o1n += 1
		var big := str(st[0]).begins_with("ST2")
		if (tag == "new" or big) and t2n != 1:
			_prop_fail("%s: %d station_T2 drawn, want 1" % [st[0], t2n])
		if tag == "old" and not big and o1n != 1:
			_prop_fail("%s: %d old O1_37 drawn, want 1" % [st[0], o1n])
		want += 2
		var centre := Vector3.ZERO
		for k in cells:
			var qr: PackedStringArray = str(k).split(",")
			centre += _hex(int(qr[0]), int(qr[1]))
		centre = centre / float(cells.size()) if not cells.is_empty() else _hex(0, 0)
		# issue 3986: cam 170 beside the cruiser as before; cam 26 on the station itself (prop_focus26), same file names
		await _prop_still("%s_%s" % [st[0], tag], (centre + sp) * 0.5, [170])
		var close := prop_focus26(board, (centre + sp) * 0.5)
		report["parts"]["props"]["%s_c26_focus" % st[0]] = [snappedf(close.x, 0.01), snappedf(close.y, 0.01), snappedf(close.z, 0.01)]
		await _prop_still("%s_%s" % [st[0], tag], close, [26], true)
		world.remove_child(board)
		board.queue_free()
	# a graveyard: 31 hulk hexes, no fleet (every faction may be drawn); one overview, then each faction's first hulk
	var field := {}
	for q in range(-6, 7):
		for r in range(-6, 7):
			if absi(q + r) <= 6 and (q * 7 + r * 3) % 4 == 0:
				field["%d,%d" % [q, r]] = "hulk"
	_clear()
	var gy := _prop_board(field, [], {}, [], "")
	await _prop_still("HK0_graveyard_%s" % tag, Vector3.ZERO, [170])
	want += 1
	var seen := {}
	for n in gy.find_children("*", "Node3D", true, false):
		var fac := str(n.get_meta("hulk_faction", "")) if n.has_meta("hulk_faction") else ""
		if fac != "" and not seen.has(fac):
			seen[fac] = true
			await _prop_still("HK_%s_%s" % [fac, tag], (n as Node3D).global_position, [170, 26])
			want += 2
	report["parts"]["props"]["hulk_factions"] = seen.keys()
	# issue 2459: a 19 hex hulk hole draws one derelict sized to the hole, wreck pieces on its edge hexes
	_clear()   # also removes and queues gy (prop_board)
	var hh := _prop_board({}, [{"kind": "hulk", "cells": _bench_disk(2)}], {}, [], "")
	await _prop_still("HH1_hole_19hex_%s" % tag, Vector3.ZERO, [170, 26])
	want += 2
	world.remove_child(hh)
	hh.queue_free()
	# issue 2459 (RC6, Ryan's b2-8 "a few asteroids surrounding one hulk"): a graveyard wreck field as rules.gd lays it
	# (a hulk with debris on most of its six neighbours), drawn by the world's living terrain and the board together
	var wf := {"0,0": "hulk", "1,0": "debris", "0,1": "debris", "-1,1": "debris", "-1,0": "debris", "1,-1": "debris",
		"4,-2": "hulk", "5,-2": "debris", "4,-1": "debris", "3,-1": "debris", "4,-3": "debris"}
	await _world({"rock": "stone", "planet": 4}, wf, [{"q": -5, "r": 0}])
	_clear()
	var wfb := _prop_board(wf, [], {}, [], "", true)
	await _prop_still("WF1_wreck_field_%s" % tag, (_hex(0, 0) + _hex(1, 0)) * 0.5, [170, 26])
	want += 2
	world.remove_child(wfb)
	wfb.queue_free()
	var facs_want := 4 if tag == "old" else 6
	if seen.size() != facs_want:
		_prop_fail("graveyard drew %d factions' hulks %s, want %d" % [seen.size(), str(seen.keys()), facs_want])
	var got: int = report["stills"].filter(func(x): return x.get("part") == "props").size()
	if got != want:
		_prop_fail("%d props stills saved, want %d" % [got, want])
	report["parts"]["props"]["failures"] = prop_failures.duplicate()
	_log("props %s: hulk factions %s" % [tag, str(seen.keys())])
	_clear()


# Issue 3539 / 1502 run 2: opt-in SKY-C HDR probe isolated in sky_hdr_probe.gd so picture look_bench stays shared.
func _sky_hdr_part() -> void:
	await load("res://bench/sky_hdr_probe.gd").run(self)
