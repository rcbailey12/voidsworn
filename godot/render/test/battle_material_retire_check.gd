extends SceneTree
# Issue 2466. The dummy renderer reproduces the instance-parameter error.
# Also check that battle exit unbinds only the retiring instance.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")

class MaterialErrors extends Logger:
	var count := 0

	func _log_error(method: String, _file: String, _line: int, _code: String, _rationale: String,
			_editor_notify: bool, _error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if method in ["material_get_instance_shader_parameters", "instance_set_surface_override_material"]:
			count += 1


func _init() -> void:
	GUARD.arm(self, "battle_material_retire_check")
	_run.call_deferred()


func _run() -> void:
	var battle = BATTLE.instantiate()
	battle.external = true
	root.add_child(battle)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var survivor := MeshInstance3D.new()
	survivor.mesh = mesh
	survivor.set_surface_override_material(0, StandardMaterial3D.new())
	root.add_child(survivor)
	var retiring := MeshInstance3D.new()
	retiring.mesh = mesh
	retiring.material_override = StandardMaterial3D.new()
	battle.add_child(retiring, false, Node.INTERNAL_MODE_BACK)
	var unbound := MeshInstance3D.new()
	unbound.mesh = mesh
	unbound.set_surface_override_material(0, StandardMaterial3D.new())
	unbound.mesh = null
	battle.add_child(unbound)
	var errors := MaterialErrors.new()
	OS.add_logger(errors)
	await process_frame
	retiring.set_surface_override_material(0, StandardMaterial3D.new())
	var painted := retiring.get_surface_override_material(0) != null
	root.remove_child(battle)
	var ok := painted and retiring.mesh == null and survivor.mesh == mesh
	ok = ok and retiring.material_override != null and survivor.get_surface_override_material(0) != null
	ok = ok and mesh.surface_get_material(0) != null
	battle.free()
	survivor.free()
	OS.remove_logger(errors)
	ok = ok and errors.count == 0
	print("PASS: battle exit unbinds before freeing surface paint" if ok else "FAIL: battle exit left a stale surface override or changed shared paint")
	quit(0 if ok else 1)
