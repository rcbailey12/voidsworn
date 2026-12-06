extends SceneTree
# Issue 3120: before/after pictures of the P1 galaxy in the battle sky (Ryan Dec 6: "the galaxy just looks like a
# superimposed rectangle"). Boots a battle in the deep region or on a dead-star map, hides the ships (the cloud copy
# has no built hulls), sets camera 170 and puts the galaxy above the board in view with the player's own sky
# settings, then saves the full frame, a full-size crop around the galaxy and the same crop stretched x8.
# Run the same script on main for "before".
# godot --path godot --resolution 2560x1440 --script res://world/galaxy_edge_shots.gd -- --out DIR --region deep --tag after
const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const SKY := preload("res://world/world_sky.gd")
const PROV := preload("res://tools/picture_provenance.gd")

var out := "user://galaxy_edge"
var region := "deep"
var tag := "after"
var res := Vector2i(2560, 1440)
var started := 0


func _init() -> void:
	started = Time.get_ticks_msec()
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started > 1500000:
		printerr("galaxy shots: timeout")
		quit(1)
	return false


func _save(img: Image, name: String) -> void:
	PROV.save_png(img, out.path_join(name), PROV.capture_stage())
	print("galaxy shots: ", name)


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		if argv[i] == "--out": out = argv[i + 1]
		if argv[i] == "--region": region = argv[i + 1]
		if argv[i] == "--tag": tag = argv[i + 1]
	root.mode = Window.MODE_WINDOWED
	root.size = res
	root.content_scale_size = res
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
		"shape": "open", "map": "open", "dep": "line", "kind": "battle"}
	api.new_battle_scenario(sc, 3120)
	var biome := {"rock": "carbon", "planet": 6}
	api.R.B["biome"] = biome
	b.args["sector_setting"] = SKY.setting(biome, "hegemony", "open", deadstar, 0)
	b.battle_cfg = sc
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while b.warming or b.busy:
		if Time.get_ticks_msec() - t0 > 900000:
			printerr("galaxy shots: battle warm-up timed out")
			quit(1)
			return
		await process_frame
	b.hud.visible = false
	for v in b.views.values(): v.visible = false
	b.cam.input_enabled = false
	b.cam.screen_shift = 0.0
	b.cam.r = 170.0
	b.cam.t = b.world._center
	b.cam.snap()
	for i in 4: await process_frame
	# The galaxy sits above the board, about where Ryan's playtest frame had it.
	var basis: Basis = b.cam.global_transform.basis
	var fwd := -basis.z
	var gal_dir := (fwd + basis.y * 0.62 + basis.x * 0.34).normalized()
	var info: Dictionary = b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048,
		"star_style": "STB", "quality": "high", "gas_detail": true, "force_on_deadstar": true,
		"gal_dir_world": gal_dir, "gal_roll_deg": -18.0, "viewport_height": float(res.y)})
	for i in 40: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var stem := "%s_%s_c170" % [region, tag]
	_save(img, stem + ".png")
	# Full-size crop around the galaxy's place on screen, and the same crop stretched x8 to show any edge.
	var sp: Vector2 = b.cam.unproject_position(b.cam.global_position + gal_dir * 100.0)
	var half := Vector2i(620, 400)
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
	f.store_string(JSON.stringify({"region": region, "tag": tag, "gal_half_w_deg": rad_to_deg(float(info.get("gal_half_w", 0.0))),
		"gal_dir": [gal_dir.x, gal_dir.y, gal_dir.z], "screen": [sp.x, sp.y]}, "  "))
	f.close()
	quit(0)
