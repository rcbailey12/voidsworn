extends SceneTree
# Issue 3120: before/after pictures of the P1 galaxy in the battle sky (Ryan Dec 6: "the galaxy just looks like a
# superimposed rectangle"). Boots a battle in one board (deep, frontier or a dead-star map), hides the ships, and for
# each camera puts the galaxy in view with the player's own sky settings, then saves the full frame, a full-size crop
# around the galaxy and the same crop stretched x8. With --ships (PC, built hulls) it also saves a frame with the ships
# shown and the galaxy placed right behind the ship nearest the --at point. Run the same script on main for "before".
# godot --path godot --resolution 2560x1440 --script res://world/galaxy_edge_shots.gd -- --out DIR --region deep
#   --tag after [--cams 170,26] [--at 0.66,0.15] [--ships] [--any-hull: cloud framing test, placeholder hulls count]
# Exits 1 when any picture or its provenance receipt fails to save.
const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const SKY := preload("res://world/world_sky.gd")
const PROV := preload("res://tools/picture_provenance.gd")

var out := "user://galaxy_edge"
var region := "deep"
var tag := "after"
var res := Vector2i(2560, 1440)
# Where on screen the galaxy goes (share of width and height). The dead-star disc and its lensing shell fill the
# middle and upper right, so a dead-star board defaults to the upper left (Neon r1 review, issue 3120).
var at := Vector2(-1.0, -1.0)
var cams: Array[float] = [170.0, 26.0]
var ships := false
var any_hull := false
var started := 0
var failed := 0
# Each board's biome is picked so world_sky.region_for lands on that region (same picks as bench/look_bench.gd SKIES).
const BOARDS := {
	"deep": {"rock": "carbon", "planet": 6},
	"deadstar": {"rock": "carbon", "planet": 6},
	"frontier": {"rock": "stone", "planet": 4},
	"nebula": {"rock": "crystal", "planet": 2},
}


func _init() -> void:
	started = Time.get_ticks_msec()
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started > 1700000:
		printerr("galaxy shots: timeout")
		quit(1)
	return false


func _save(img: Image, name: String) -> void:
	var err: Error = preload("res://tools/picture_provenance.gd").save_png(img, out.path_join(name), PROV.capture_stage())
	if err != OK:
		failed += 1
		printerr("galaxy shots: FAILED to save %s (error %d)" % [name, err])
		return
	print("galaxy shots: ", name)


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		if argv[i] == "--out": out = argv[i + 1]
		if argv[i] == "--region": region = argv[i + 1]
		if argv[i] == "--tag": tag = argv[i + 1]
		if argv[i] == "--at":
			var p := argv[i + 1].split(",")
			if p.size() == 2: at = Vector2(float(p[0]), float(p[1]))
		if argv[i] == "--cams":
			cams.clear()
			for c in argv[i + 1].split(","): cams.append(float(c))
	if argv.has("--ships"): ships = true
	if argv.has("--any-hull"): any_hull = true
	if not BOARDS.has(region):
		printerr("galaxy shots: unknown --region %s (use %s)" % [region, ", ".join(BOARDS.keys())])
		quit(1)
		return
	if at.x < 0.0:
		at = Vector2(0.25, 0.14) if region == "deadstar" else Vector2(0.66, 0.15)
	# Boot at 720p (the battle's warm-up renders many frames, very slow at 1440p on a software renderer), then
	# switch to the capture size for the shots.
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1280, 720)
	DirAccess.make_dir_recursive_absolute(out)
	BL.set_look("cine", false)
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = "high"
	root.add_child(b)
	b.tips_off = true
	var api = API.new()
	if api.load_rules() != "":
		quit(1)
		return
	var deadstar := region == "deadstar"
	var sc := {"seed": 3120, "sector": 2, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"],
		"enemies": ["h_picket", "h_dominion"], "fac": "hegemony", "obj": "rout",
		"shape": "deadstar" if deadstar else "open", "map": "open", "dep": "line", "kind": "battle"}
	api.new_battle_scenario(sc, 3120)
	var biome: Dictionary = BOARDS[region].duplicate()
	api.R.B["biome"] = biome
	b.battle_cfg = sc
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	var said := 0
	var cut_since := 0
	var last_phase := ""
	while b.warming or b.busy:
		# The cloud copy has no built hulls, so hull steps (prep, held cuts, effect warm-up) can stall there. The
		# sky is built before them and does not need them: once the sky is up and one step has stalled for 90 s,
		# take the pictures under the hidden cover.
		var phase := str(b.load_phase)
		if phase != last_phase:
			last_phase = phase
			cut_since = Time.get_ticks_msec()
		elif phase in ["prepare_hulls", "fx_warmup", "cut_finish", "hull_debris"]:
			# Only a sky-only run may skip: a ships-on run needs the real hulls built (Artoo on PR 3126).
			if (not ships or any_hull) and Time.get_ticks_msec() - cut_since > 90000:
				print("galaxy shots: skipping stalled ship step '%s' (placeholder hulls)" % phase)
				break
		if Time.get_ticks_msec() - said > 30000:
			said = Time.get_ticks_msec()
			print("galaxy shots: waiting, warming %s busy %s phase '%s'" % [b.warming, b.busy, b.load_phase])
		if Time.get_ticks_msec() - t0 > 1200000:
			printerr("galaxy shots: battle warm-up timed out")
			quit(1)
			return
		await process_frame
	print("galaxy shots: battle ready after %d s" % ((Time.get_ticks_msec() - t0) / 1000))
	b.hud.visible = false
	root.size = res
	root.content_scale_size = res
	b.cam.input_enabled = false
	b.cam.screen_shift = 0.0
	for r in cams:
		await _shot(b, r, false)
		if ships:
			await _shot(b, r, true)
	if failed > 0:
		printerr("galaxy shots: %d picture(s) failed to save" % failed)
		quit(1)
		return
	quit(0)


func _shot(b, r: float, with_ships: bool) -> void:
	for v in b.views.values(): v.visible = with_ships
	b.cam.r = r
	b.cam.t = b.world._center
	b.cam.snap()
	for i in 4: await process_frame
	var point: Vector2 = Vector2(res) * at
	var hull := ""
	if with_ships:
		# The fleets deploy at the board's left and right edges, outside the centred frame (LOOK3120R2 failed every
		# ships row on that), so aim the camera at one ship and put the galaxy just above it on screen: the hull sits
		# over the lower part of the spiral. Only a built hull counts (hull_res is "" for the placeholder block);
		# with none the row fails instead of saving a sky-only frame labelled ships (Artoo on PR 3126).
		# --any-hull (cloud framing test only) accepts the placeholder block and labels it.
		var pick = null
		var list: Array = b.views.values()
		list.sort_custom(func(x, y): return str(x.name) < str(y.name))
		for v in list:
			if str(v.get("hull_res")) != "" and v.get("hull_res") != null:
				pick = v
				hull = str(v.hull_res)
				break
			if pick == null and any_hull:
				pick = v
				hull = "placeholder (--any-hull)"
		if pick == null:
			failed += 1
			printerr("galaxy shots: FAILED %s cam %d ships row: no built hull in the battle" % [region, int(r)])
			return
		b.cam.t = pick.global_position
		b.cam.snap()
		for i in 4: await process_frame
		var ship_sp: Vector2 = b.cam.unproject_position(pick.global_position)
		if b.cam.is_position_behind(pick.global_position) or not Rect2(Vector2.ZERO, Vector2(res)).has_point(ship_sp):
			failed += 1
			printerr("galaxy shots: FAILED %s cam %d ships row: %s not on screen after aiming (%s)" % [region, int(r), pick.name, ship_sp])
			return
		# Close in, the hull fills the lower middle of the frame, so the galaxy goes higher to clear most of it.
		point = ship_sp - Vector2(0.0, (0.08 if r >= 100.0 else 0.30) * res.y)
		print("galaxy shots: %s cam %d ships row aims at %s (%s) on screen at %s" % [region, int(r), pick.name, hull, ship_sp])
	var gal_dir: Vector3 = b.cam.project_ray_normal(point).normalized()
	var info: Dictionary = b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048,
		"star_style": "STB", "quality": "high", "gas_detail": true, "force_on_deadstar": true,
		"gal_dir_world": gal_dir, "gal_roll_deg": -18.0, "viewport_height": float(res.y)})
	for i in 40: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var stem := "%s_%s_c%d%s" % [region, tag, int(r), "_ships" if with_ships else ""]
	_save(img, stem + ".png")
	# Full-size crop around the galaxy's place on screen, and the same crop stretched x8 to show any edge.
	var sp: Vector2 = b.cam.unproject_position(b.cam.global_position + gal_dir * 100.0)
	var half := Vector2i(400, 240)
	var c := Vector2i(clampi(int(sp.x), half.x, res.x - half.x), clampi(int(sp.y), half.y, res.y - half.y))
	var crop := img.get_region(Rect2i(c - half, half * 2))
	_save(crop, stem + "_crop.png")
	var x8 := crop.duplicate() as Image
	for y in x8.get_height():
		for x in x8.get_width():
			var p := x8.get_pixel(x, y)
			x8.set_pixel(x, y, Color(minf(p.r * 8.0, 1.0), minf(p.g * 8.0, 1.0), minf(p.b * 8.0, 1.0)))
	_save(x8, stem + "_crop_x8.png")
	var f := FileAccess.open(out.path_join(stem + ".json"), FileAccess.WRITE)
	if f == null:
		failed += 1
		printerr("galaxy shots: FAILED to write %s.json" % stem)
		return
	f.store_string(JSON.stringify({"region": region, "tag": tag, "cam": r, "ships": with_ships, "hull_res": hull, "at": [at.x, at.y],
		"gal_half_w_deg": rad_to_deg(float(info.get("gal_half_w", 0.0))),
		"gal_dir": [gal_dir.x, gal_dir.y, gal_dir.z], "screen": [sp.x, sp.y]}, "  "))
	f.close()
