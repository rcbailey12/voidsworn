extends SceneTree
# Refs #1791. Cache the painted outpost GLB as gen/ships/station_outpost.scn (the board's small-station scene), then read
# back what the 1-hex hole and the 3-hex teaching cluster use. T2's own cache is never touched. Args: <glb path>.
const PROPS = preload("res://assets/ships/a4_props.gd")
const T2 = preload("install.gd")

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("OUTPOST INSTALL FAILED: pass the outpost GLB"); quit(1); return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if doc.append_from_file(args[0], state) != OK:
		printerr("OUTPOST INSTALL FAILED: cannot read ", args[0]); quit(1); return
	T2.compress_textures(state)
	T2.add_lods(state)
	var node := doc.generate_scene(state)
	if node == null: quit(1); return
	node.set_meta("outpost_export_sha256", FileAccess.get_sha256(args[0]))
	var levels: int = T2.lod_levels(node)
	var path: String = PROPS.OUTPOST_PATH
	var problem: String = T2.save_cache(node, path, path + ".before_" + str(Time.get_unix_time_from_system()))
	if problem != "": printerr("OUTPOST INSTALL FAILED: ", problem); quit(1); return
	node.free()
	# read back both small spots: the one-hex hole and a three-hex teaching cluster
	# cells are hex centres round the cluster centre, as the board passes them (pointy-top hexes, corner radius 10)
	var hw := 10.0 * sqrt(3.0)
	var tri: Array = [Vector2(-hw / 2.0, -0.5 * 10.0), Vector2(hw / 2.0, -0.5 * 10.0), Vector2(0, 10.0)]
	var spots := {"one hex": [Vector2.ZERO], "three hexes": tri}
	for spot in spots:
		var readback := PROPS.station(34.0, 20.0, "", true, spots[spot], 10.0, 0.0)
		if readback == null or not readback.get_meta("station_outpost", false):
			printerr("OUTPOST INSTALL FAILED: the ", spot, " spot still uses the giant station"); quit(1); return
		var triangles := 0
		for child in readback.find_children("*", "MeshInstance3D", true, false):
			for i in child.mesh.get_surface_count():
				triangles += child.mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX].size() / 3
				var material := child.get_active_material(i) as BaseMaterial3D
				if material == null or (material.albedo_texture == null and not material.emission_enabled):
					printerr("OUTPOST INSTALL FAILED: unpainted surface"); quit(1); return
		print("OUTPOST ", spot, ": scale ", snappedf(float(readback.get_meta("station_scale")), 0.001), "; ", triangles, " triangles; ", levels, " LOD levels")
		readback.free()
	if not ResourceLoader.exists(PROPS.T2_PATH):
		print("OUTPOST note: no station_T2 cache here, so the big-spot readback is skipped")
		print("OUTPOST INSTALL READBACK PASS")
		quit(0); return
	var big: Node3D = PROPS.station(PROPS.LARGE_STATION_SIZE)
	if big == null or big.get_meta("station_outpost", false):
		printerr("OUTPOST INSTALL FAILED: the big station lost T2"); quit(1); return
	big.free()
	print("OUTPOST INSTALL READBACK PASS")
	quit(0)
