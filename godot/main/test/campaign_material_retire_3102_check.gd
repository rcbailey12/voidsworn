extends SceneTree
# Issue 3102 (Neon on pc-out-3055r1): a direct quit from a campaign battle logged 200 "Parameter material is null"
# lines (50 meshes x 4 renderer calls). The campaign's hidden map keeps its enemy fleets' hulls with their own rim
# override copies (map3d.gd _map_ship_rim), and the host was freed without unbinding them first (Godot #85817, the
# case render/mesh_retire.gd describes; the battle already unbinds its own tree, issue 2466). The dummy renderer
# reproduces the instance-parameter error, so this frees a campaign host holding such a mesh and counts it.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HOST := preload("res://main/campaign_host.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")

class MaterialErrors extends Logger:
	var count := 0

	func _log_error(method: String, _file: String, _line: int, _code: String, _rationale: String,
			_editor_notify: bool, _error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if method.begins_with("material_") or method == "instance_set_surface_override_material":
			count += 1


func _init() -> void:
	GUARD.arm(self, "campaign_material_retire_3102_check")
	_run.call_deferred()


func _ship(parent: Node, mesh: Mesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var rim := StandardMaterial3D.new()
	rim.rim_enabled = true
	mi.set_surface_override_material(0, rim)
	parent.add_child(mi)
	return mi


func _run() -> void:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var errors := MaterialErrors.new()
	OS.add_logger(errors)
	# the quit path: main.quit_clean frees the host (queue_free) with a hidden map fleet under it
	var host: Node = HOST.new()
	root.add_child(host)
	var hidden := Node3D.new()
	hidden.visible = false   # the map is hidden while a battle plays
	host.add_child(hidden)
	var ships: Array = []
	for i in 6:
		ships.append(_ship(hidden, mesh))
	await process_frame
	host.queue_free()
	await process_frame
	await process_frame
	var survivor := _ship(root, mesh)   # a mesh outside the campaign keeps its paint and its shared mesh
	await process_frame
	OS.remove_logger(errors)
	var ok := errors.count == 0 and survivor.mesh == mesh and survivor.get_surface_override_material(0) != null
	ok = ok and mesh.surface_get_material(0) != null
	print("errors %d" % errors.count)
	MESH_RETIRE.detach(survivor)
	survivor.free()
	print("PASS: a freed campaign unbinds its map hulls before their paint goes" if ok else "FAIL: freeing the campaign left stale surface overrides (%d material errors)" % errors.count)
	quit(0 if ok else 1)
