extends SceneTree
## Issue 3136: stills of the SY-A shipyard bay (the whole shipyard screen and the bay alone) for the before/after look.
## On the PC (installed hulls) it shows the real flagship. In a cloud checkout with no hulls it fits a plain stand-in
## hull through the manifest, the same way shipyard_gantry_test.gd does, and labels the file "standin".
## godot --path godot --resolution 1920x1080 --script res://ui/campaign/shipyard_bay_shots.gd -- --out DIR --tag now

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const UiScale := preload("res://ui/ui_scale.gd")

var C := Campaign.new()
var ui: CampaignUI
var out := "user://shipyard_bay_shots"
var tag := "now"


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size(): out = args[i + 1]
		if args[i] == "--tag" and i + 1 < args.size(): tag = args[i + 1]
	DirAccess.make_dir_recursive_absolute(out)
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(3136)
	C.newRun("vex", "voidsworn")
	C.RUN["credits"] = 650
	C.RUN["cpCap"] = 40
	var flag: Dictionary = C.flagshipOf()
	var cls: String = C.HULLS[flag["tpl"]]["cls"]
	var code := HullTable.code_for(C.factionOfTpl(flag["tpl"]), cls)
	var manifest := ShipView.manifest()
	var real := false
	for kind in ["ships", "hi", "hulls"]:
		for key in [flag["tpl"], code]:
			if manifest.get(kind, {}).has(key) and ResourceLoader.exists(manifest[kind][key]["res"]): real = true
	if not real:
		var path := "user://bay_3136_standin.res"
		ResourceSaver.save(_standin(), path)
		manifest["hulls"] = {code: {"res": path}}
	var stop := {"id": "SY-A", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": [], "sold": []}}
	C.shipyardScreen(stop)
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	for i in 40: await process_frame
	var yard: Yard = null
	for child in ui.page_box.get_children():
		if child is Yard: yard = child
	if yard == null or yard._podium == null: printerr("no shipyard bay"); quit(1); return
	yard._podium.spin = false
	# the bay's sky nebula bakes after the page opens (issue 3136 r2); wait for it, as a player would see it a moment later
	# The "today" side of a capture runs this script against main's podium, which has no bay sky (LOOK3136R2): only
	# wait for and require the sky where the podium has one.
	if yard._podium.has_method("sky_pending"):
		var waited := 0
		while yard._podium.sky_pending() and waited < 3000:
			await process_frame
			waited += 1
		if yard._podium.sky_pending(): printerr("SY-A bay shots: FAIL the bay sky never finished baking"); quit(1); return
		if not yard._podium.sky_installed(): printerr("SY-A bay shots: FAIL the bay sky bake returned no nebula map"); quit(1); return
	for i in 30: await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var label := "%s_%s" % [tag, "real" if real else "standin"]
	if preload("res://tools/picture_provenance.gd").save_png(image, out.path_join("SY-A_screen_%s.png" % label), preload("res://tools/picture_provenance.gd").capture_stage()) != OK:
		printerr("SY-A bay shots: FAIL saving the screen picture or its provenance"); quit(1); return
	var bay: Rect2 = yard._stage.get_global_rect()
	var crop := image.get_region(Rect2i(bay.position, bay.size))
	if preload("res://tools/picture_provenance.gd").save_png(crop, out.path_join("SY-A_bay_%s.png" % label), preload("res://tools/picture_provenance.gd").capture_stage()) != OK:
		printerr("SY-A bay shots: FAIL saving the bay picture or its provenance"); quit(1); return
	print("SY-A bay shots: ", out, " ", label, " code ", yard._podium.code)
	quit(0)


func _standin() -> ArrayMesh:
	# A plain hull-like shape: a tapered hexagonal body along X with a deck block, about 10 by 2 by 3.
	var body := CylinderMesh.new()
	body.top_radius = 0.7
	body.bottom_radius = 1.4
	body.height = 10.0
	body.radial_segments = 6
	body.rings = 1
	var deck := BoxMesh.new()
	deck.size = Vector3(3.6, 0.8, 1.2)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(body, 0, Transform3D(Basis(Vector3(0, 0, 1), -PI * 0.5).scaled(Vector3(1.0, 0.75, 1.0)), Vector3.ZERO))
	st.append_from(deck, 0, Transform3D(Basis(), Vector3(-0.8, 1.1, 0)))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.3, 0.24)
	mat.metallic = 0.6
	mat.roughness = 0.5
	st.set_material(mat)
	return st.commit()
