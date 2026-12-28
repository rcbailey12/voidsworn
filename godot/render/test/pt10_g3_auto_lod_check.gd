extends SceneTree
# Issue 4926. Exercise the actual GLB -> saved ship scene path without a GPU.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BUILD := preload("res://render/build_assets.gd")
const HT := preload("res://render/hull_table.gd")
var source := "user://pt10_lod_%d.glb" % OS.get_process_id()
var baked_path := "user://pt10_lod_%d.scn" % OS.get_process_id()
var failed := false


func _init() -> void:
	GUARD.arm(self, "pt10_g3_auto_lod_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		printerr("FAIL: ", what)


# Painted hull with a chamfer around both rims and a split UV seam.
func _fixture() -> void:
	var disk := CylinderMesh.new()
	disk.height = 0.2
	disk.rings = 48
	disk.radial_segments = 128
	var arrays := disk.get_mesh_arrays()
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var paint := PackedColorArray()
	for i in pos.size():
		var v := pos[i]
		var bevel := 1.0 - 2.0 * maxf(absf(v.y) - 0.07, 0.0)
		pos[i] = Vector3(v.x * bevel, v.y, v.z * bevel * 0.35)
		paint.append(Color(0.5 + 0.3 * sin(70 * v.x) * cos(150 * v.y), 0.3, 0.1))
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_COLOR] = paint
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var scene := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	scene.add_child(mi)
	mi.owner = scene
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	_check(doc.append_from_scene(scene, st) == OK and doc.write_to_filesystem(st, source) == OK, "write GLB")
	scene.free()


# Forward+ uses distance to the transformed bounds and the projected edge in pixels.
func _tris(mi: MeshInstance3D, radius: float) -> int:
	var eye := Vector3(0, cos(0.98), sin(0.98)) * radius
	var scale := HT.drawn_length("test", "Battleship") / mi.get_aabb().size.x
	var box := Transform3D(Basis.from_scale(Vector3.ONE * scale), Vector3.ZERO) * mi.get_aabb()
	var dist := eye.distance_to(eye.clamp(box.position, box.end))
	var projection := Projection.create_perspective(45, 16.0 / 9, 0.05, 1000)
	var surface := RenderingServer.mesh_get_surface(mi.mesh.get_rid(), 0)
	var count := int(surface.index_count)
	for lod: Dictionary in surface.get("lods", []):
		var edge := float(lod.edge_length) * scale * mi.lod_bias
		if edge * 1920.0 > dist * projection.get_lod_multiplier():
			break
		count = lod.index_data.size() / (2 if int(surface.vertex_count) <= 65536 else 4)
	return count / 3


func _run() -> void:
	_fixture()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	_check(BUILD.append_ship_glb(doc, source, state) == OK, "read GLB")
	for item in state.get_meshes():
		item.get_mesh().generate_lods(60.0, 25.0, [])
	var raw := doc.generate_scene(state)
	BUILD.library_only = true
	var builder := BUILD.new()
	BUILD.library_only = false
	builder.manifest.ships = {"test": {"v": BUILD.GEN_VERSION, "tex_mip": BUILD.TEX_MIP_VER}}
	_check(not builder._row_current("test"), "refresh scenes that predate the LOD policy")
	_check(builder._glb_to_scene(source, baked_path, "test", null, {"cls": "Battleship"}), "bake ship")
	builder.free()
	var scene := (load(baked_path) as PackedScene).instantiate()
	var old := raw.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var mi := scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var full: int = old.mesh.surface_get_array_index_len(0) / 3
	_check(mi.mesh.surface_get_arrays(0) == old.mesh.surface_get_arrays(0), "all full-detail streams and indices")
	var native: Array = old.mesh.get("_surfaces")[0].lods
	var baked: Array = mi.mesh.get("_surfaces")[0].lods
	_check(native.size() == baked.size(), "same number of levels")
	for j in range(0, baked.size(), 2):
		_check(j == 0 or baked[j] > baked[j - 2], "strictly increasing switch distances")
		_check(baked[j + 1] == native[j + 1], "native simplifier indices")
	_check(_tris(mi, 26) == full, "cam26 keeps every triangle")
	var previous := full
	for radius in range(20, 221):
		var drawn := _tris(mi, radius)
		_check(drawn > 0 and drawn <= previous, "monotone zoom at %d" % radius)
		if radius >= 60:
			_check(drawn <= _tris(old, radius), "no distant regression at %d" % radius)
		previous = drawn
	for cam in [60, 170]:
		var before := _tris(old, cam)
		var after := _tris(mi, cam)
		print("cam%d: %d -> %d of %d" % [cam, before, after, full])
		_check(after > 0 and after < before, "cam%d reduces painted hull triangles" % cam)
	scene.free()
	raw.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(source))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(baked_path))
	quit(1 if failed else 0)
