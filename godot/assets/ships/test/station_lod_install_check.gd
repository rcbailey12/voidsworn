extends SceneTree
# Issue 4964: the station installers give station_T2 (806k triangles) and the outpost (198k) distance LODs. GitHub has no
# built station, so a dense stand-in goes the installers' own way: GLB, add_lods, generate_scene, saved cache. The same
# GLB without add_lods is the control. It checks:
#   the saved cache has real levels: longer switch distances, always fewer triangles than full detail, the last under a quarter;
#   the control has none, so the levels come from add_lods;
#   full-detail faces, bounds, surfaces, materials and node transforms equal the control's;
#   a station with no levels is refused, and the cache already on disk keeps its exact bytes with no spare copy made;
#   both installers load, call add_lods before generate_scene turns the meshes into runtime meshes, and save through save_cache.

const GUARD := preload("res://tools/ci/check_guard.gd")
const INSTALLERS := ["../tools/blender/kits/hegemony_station/install.gd",
	"../tools/blender/kits/hegemony_station/outpost_install.gd"]

var source := "user://station_lod_%d.glb" % OS.get_process_id()
var cache := "user://station_lod_%d.scn" % OS.get_process_id()
var kept := "user://station_lod_%d_kept.scn" % OS.get_process_id()
var failures := 0


func _init() -> void:
	GUARD.arm(self, "station_lod_install_check", 120.0)
	_run.call_deferred()


func _report(ok: bool, description: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", description])
	if not ok:
		failures += 1


func _finish() -> void:
	if FileAccess.file_exists(source):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(source))
	if FileAccess.file_exists(cache):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cache))
	if FileAccess.file_exists(kept):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(kept))
	print("station_lod_install_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


func _mesh(parts: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for part: PrimitiveMesh in parts:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, part.get_mesh_arrays())
		var paint := StandardMaterial3D.new()
		paint.resource_name = "T2_paint_%d" % mesh.get_surface_count()
		mesh.surface_set_material(mesh.get_surface_count() - 1, paint)
	return mesh


# Like the export: a scaled root, a static hull with a dense and a plain surface, and a second mesh under a turned pivot.
func _write_fixture() -> bool:
	var ball := SphereMesh.new()
	ball.radius = 8.0
	ball.height = 16.0
	ball.radial_segments = 128
	ball.rings = 64
	var scene := Node3D.new()
	scene.name = "station_T2"
	scene.scale = Vector3.ONE * 1.34
	var pivot := Node3D.new()
	pivot.name = "T2_hanging_radiator"
	pivot.position = Vector3(3, -5, 11)
	pivot.rotation = Vector3(0.2, 0.7, -0.4)
	scene.add_child(pivot)
	var hull := MeshInstance3D.new()
	hull.name = "T2_structure"
	hull.mesh = _mesh([ball, BoxMesh.new()])
	scene.add_child(hull)
	var moving := MeshInstance3D.new()
	moving.name = "T2_moving_mesh"
	moving.mesh = _mesh([ball])
	moving.position = Vector3(0, 2, 0)
	pivot.add_child(moving)
	for node: Node in [pivot, hull, moving]:
		node.owner = scene
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var ok := doc.append_from_scene(scene, state) == OK and doc.write_to_filesystem(state, source) == OK
	scene.free()
	return ok


# kit null is the control.
func _scene(kit) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(source, state) != OK:
		return null
	if kit != null:
		kit.add_lods(state)
	return doc.generate_scene(state) as Node3D


func _levels_shrink(mesh: ArrayMesh, i: int) -> bool:
	var lods: Array = mesh.get("_surfaces")[i].get("lods", [])
	var full := mesh.surface_get_array_index_len(i) / 3
	var stride := 2 if mesh.surface_get_array_len(i) <= 65536 else 4
	var edge := 0.0
	var tris := full
	var counts := []
	for j in range(0, lods.size(), 2):
		var bytes: PackedByteArray = lods[j + 1]
		tris = bytes.size() / (3 * stride)
		counts.append(tris)
		if float(lods[j]) <= edge or tris <= 0 or tris >= full:
			return false
		edge = float(lods[j])
	print("levels of %d triangles: %s" % [full, str(counts)])
	return not counts.is_empty() and tris * 4 < full


func _run() -> void:
	var kits := []
	for relative: String in INSTALLERS:
		var file := ProjectSettings.globalize_path("res://").path_join(relative).simplify_path()
		var code := FileAccess.get_file_as_string(file)
		var call_at := code.find("add_lods(state)")
		var made_at := code.find("generate_scene(state)")
		_report(call_at >= 0 and call_at < made_at, "%s calls add_lods before generate_scene" % file.get_file())
		_report(made_at < code.find("save_cache(node, ") and not "ResourceSaver.save(" in code.substr(made_at), "%s saves only through save_cache" % file.get_file())
		var script = load(file) if FileAccess.file_exists(file) else null
		_report(script is GDScript and script.can_instantiate(), "%s loads" % file.get_file())
		kits.append(script)
	if failures > 0 or not _write_fixture():
		_report(false, "the installers and the stand-in GLB are needed for the rest")
		_finish()
		return
	var control := _scene(null)
	var made := _scene(kits[0])
	_report(kits[0].save_cache(control, cache) != "" and not FileAccess.file_exists(cache), "a station with no levels makes no cache")
	_report(kits[0].save_cache(made, cache, kept) == "" and FileAccess.file_exists(cache) and not FileAccess.file_exists(kept), "the first cache is saved, with nothing to keep")
	var saved := FileAccess.get_sha256(cache)
	_report(kits[0].save_cache(control, cache, kept) != "" and FileAccess.get_sha256(cache) == saved and not FileAccess.file_exists(kept), "a refused station leaves the cache on disk alone")
	_report(kits[0].save_cache(made, cache, kept) == "" and FileAccess.get_sha256(kept) == saved, "a good station replaces it and keeps the old one")
	made.free()
	var cached := (load(cache) as PackedScene).instantiate() as Node3D
	var before := control.find_children("*", "MeshInstance3D", true, false)
	var after := cached.find_children("*", "MeshInstance3D", true, false)
	_report(before.size() == 2 and after.size() == 2, "both meshes survive (%d and %d)" % [before.size(), after.size()])
	for i in mini(before.size(), after.size()):
		var a := before[i] as MeshInstance3D
		var b := after[i] as MeshInstance3D
		var parents_match := (a.get_parent() as Node3D).transform.is_equal_approx((b.get_parent() as Node3D).transform)
		_report(a.name == b.name and a.transform.is_equal_approx(b.transform) and parents_match, "%s keeps its place" % b.name)
		_report(a.mesh.get_faces() == b.mesh.get_faces() and a.get_aabb().is_equal_approx(b.get_aabb()), "%s keeps every full-detail face and its bounds" % b.name)
		var painted := a.mesh.get_surface_count() == b.mesh.get_surface_count()
		for s in b.mesh.get_surface_count():
			var paint := b.get_active_material(s)
			painted = painted and paint != null and paint.resource_name == a.get_active_material(s).resource_name
		_report(painted, "%s keeps its %d painted surfaces" % [b.name, b.mesh.get_surface_count()])
		_report(_levels_shrink(b.mesh as ArrayMesh, 0), "%s has lighter levels at longer switch distances" % b.name)
	_report(kits[0].lod_levels(control) == 0 and kits[0].lod_levels(cached) > 0, "the saved cache has levels only with add_lods")
	control.free()
	cached.free()
	_finish()
