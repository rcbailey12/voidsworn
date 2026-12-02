extends SceneTree
# Load the installed ship caches and the raw ship, station and wreck kits. Pass
# additional export folders or GLBs after -- to include not-yet-installed hulls.
const GUARD := preload("res://tools/ci/check_guard.gd")
const ASSETS := preload("res://render/build_assets.gd")
const KIT := preload("res://assets/ships/a4_props.gd")
const REAL_HULL := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

var failures := 0
var raw := 0
var cached := 0
var shipped := 0


func _init() -> void:
	GUARD.arm(self, "asset_materials_check")
	_run.call_deferred()


func _run() -> void:
	_scan("res://world/wreckage", ["glb"])
	shipped = raw
	var bytes := FileAccess.get_file_as_bytes(REAL_HULL).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if bytes.is_empty() or doc.append_from_buffer(bytes, REAL_HULL.get_base_dir(), state) != OK:
		_fail("could not import required real hull fixture " + REAL_HULL)
	else:
		_check_glb(doc, state, REAL_HULL)
		print("asset materials real hull fixture: " + REAL_HULL)
	for directory in ["res://assets/ships", "res://assets/hi"]:
		_scan(directory, ["glb"])
	for directory in ["ships", "hi", "hulls", "wreck", "damage"]:
		_scan("res://gen/" + directory, ["scn", "res"])
	if cached > 0:
		for kind in KIT.STATION_KINDS:
			for size in [KIT.LARGE_STATION_SIZE, KIT.LARGE_STATION_SIZE / 3.0]:
				var station := KIT.station(size, 0.0, kind)
				if station != null:
					_scene(station, "station %s size %.1f" % [kind, size])
	for path in OS.get_cmdline_user_args():
		if DirAccess.dir_exists_absolute(path):
			_scan(path, ["glb"])
		elif path.get_extension().to_lower() == "glb" and FileAccess.file_exists(path):
			_glb(path)
		else:
			_fail("no GLB or directory at " + path)
	if shipped == 0:
		_fail("no shipped wreck kit GLBs found")
	if cached == 0:
		print("NOTE: installed ship and station caches absent; the tracked real hull is an unbaked export")
	print("%s asset materials: %d GLBs, %d cached assets, %d failures" % ["PASS" if failures == 0 else "FAIL", raw, cached, failures])
	quit(0 if failures == 0 else 1)


func _scan(path: String, extensions: Array) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for file in DirAccess.get_files_at(path):
		var ext := file.get_extension().to_lower()
		if ext not in extensions:
			continue
		if ext == "glb":
			_glb(path.path_join(file))
		else:
			_cached_asset(path.path_join(file))
	for dir in DirAccess.get_directories_at(path):
		_scan(path.path_join(dir), extensions)


func _glb(path: String) -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if ASSETS.append_ship_glb(doc, path, state) != OK:
		_fail("could not import " + path)
		return
	_check_glb(doc, state, path)


func _check_glb(doc: GLTFDocument, state: GLTFState, path: String) -> void:
	raw += 1
	# glTF permits an omitted material. Godot may fill it with a default, so
	# catch missing authored slots before validating what the renderer receives.
	# The six world wreck shapes deliberately get their paint from WorldLiving.
	if path.get_base_dir() != "res://world/wreckage":
		for mesh in state.json.get("meshes", []):
			var surfaces: Array = mesh.get("primitives", [])
			for i in surfaces.size():
				var material := int(surfaces[i].get("material", -1))
				if material < 0 or material >= state.json.get("materials", []).size():
					_fail("%s mesh %s surface %d has no authored material" % [path, str(mesh.get("name", "")), i])
	_scene(doc.generate_scene(state), path)


func _cached_asset(path: String) -> void:
	cached += 1
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if asset is PackedScene:
		_scene(asset.instantiate(), path)
	elif asset is Mesh:
		_mesh(asset, null, path)
	else:
		_fail("could not load mesh or scene " + path)


func _scene(scene: Node, path: String) -> void:
	if scene == null:
		_fail("could not instantiate " + path)
		return
	var meshes := scene.find_children("*", "MeshInstance3D", true, false)
	if scene is MeshInstance3D:
		meshes.push_front(scene)
	if meshes.is_empty():
		_fail(path + " contains no meshes")
	for mi: MeshInstance3D in meshes:
		_mesh(mi.mesh, mi, path + "/" + str(scene.get_path_to(mi)))
	scene.free()


func _mesh(mesh: Mesh, instance: MeshInstance3D, label: String) -> void:
	if mesh == null or mesh.get_surface_count() == 0:
		_fail(label + " has no mesh surfaces")
		return
	for i in mesh.get_surface_count():
		var mat := instance.get_active_material(i) if instance != null else mesh.surface_get_material(i)
		if mat == null or (mat is ShaderMaterial and mat.shader == null):
			_fail("%s surface %d has no usable material" % [label, i])


func _fail(message: String) -> void:
	failures += 1
	printerr("FAIL " + message)
