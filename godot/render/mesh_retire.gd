extends RefCounted
# Godot #85817: a shared mesh survives its instance, but a surface override may
# not. Unbind the dying instance while it still owns its override materials.
# Otherwise a renderer update during free can see a stale override RID, when
# a masked or just-restored override has not registered its dependency yet.


static func detach(node: Node) -> void:
	var mi := node as MeshInstance3D
	if mi == null or mi.mesh == null:
		return
	for i in mi.get_surface_override_material_count():
		if mi.get_surface_override_material(i) != null:
			# Do not write individual slots after the mesh has left the scenario.
			# The renderer may already have dropped its surface array.
			mi.mesh = null
			return


static func detach_tree(node: Node) -> void:
	for mesh in node.find_children("*", "MeshInstance3D", true, false):
		detach(mesh)
