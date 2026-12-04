# CPU direction check only. Read installed packed hulls and write private GLBs, never repaint or install.
extends SceneTree

const PILOTS := ["V16_37", "H10_23", "D21_23", "C14s_23", "I15_11", "B20_11"]


func _initialize() -> void:
	_export.call_deferred()


func _export() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_absolute_path() or not args[1].is_absolute_path():
		printerr("Usage: -- INSTALLED_GEN_SHIPS_DIR NEW_PRIVATE_OUTPUT_DIR")
		quit(2)
		return
	if DirAccess.dir_exists_absolute(args[1]) or DirAccess.make_dir_recursive_absolute(args[1]) != OK:
		printerr("The GLB output must be a new private directory")
		quit(2)
		return
	for code in PILOTS:
		var scene := ResourceLoader.load(args[0].path_join(code + ".scn"), "PackedScene",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
		if scene == null:
			printerr("No installed hull scene for " + code)
			quit(1)
			return
		var node := scene.instantiate()
		root.add_child(node)
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var err := doc.append_from_scene(node, state)
		if err == OK:
			err = doc.write_to_filesystem(state, args[1].path_join(code + ".glb"))
		node.free()
		if err != OK:
			printerr("GLB export failed for " + code + ": " + error_string(err))
			quit(1)
			return
		print("R545 installed hull exported: " + code)
	quit()
