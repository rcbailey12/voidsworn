extends SceneTree
# Issue 3061 (Artoo on PR 3091): dump a real hull's faces and its baked cage, for the outside-corner hunt.
# godot --headless --path godot --script <absolute path to this file> -- <glb> <out prefix>
# Writes <prefix>_hull.f32 (xyz per corner), <prefix>_cage_v.f32 and <prefix>_cage_i.i32.
const SHIP := preload("res://fx/fx_ship.gd")


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var faces := _faces(a[0])
	var box := AABB(faces[0], Vector3.ZERO)
	for p in faces:
		box = box.expand(p)
	var arrays := SHIP.finish_shield_geometry(SHIP.bake_shield_geometry(box, faces, null, true))
	_write(a[1] + "_hull.f32", faces.to_byte_array())
	_write(a[1] + "_cage_v.f32", (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).to_byte_array())
	_write(a[1] + "_cage_i.i32", (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).to_byte_array())
	# every hull corner, ray parity along three skewed directions; any direction reading even is a candidate
	var cf := PackedVector3Array()
	var cv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ci: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for k in ci:
		cf.append(cv[k])
	var tm := TriangleMesh.new()
	tm.create_from_faces(cf)
	var cand := PackedVector3Array()
	var seen := {}
	for p in faces:
		if seen.has(p):
			continue
		seen[p] = true
		for dir in [Vector3(1, 0.013, 0.007), Vector3(0.011, 1, 0.017), Vector3(0.019, 0.023, 1)]:
			var start := p
			var crossings := 0
			for n in 64:
				var h := tm.intersect_ray(start, dir)
				if h.is_empty():
					break
				crossings += 1
				start = (h["position"] as Vector3) + dir * 1e-4
			if crossings % 2 == 0:
				cand.append(p)
				break
	_write(a[1] + "_cand.f32", cand.to_byte_array())
	print("unique corners %d, parity candidates %d" % [seen.size(), cand.size()])
	print("dumped %d hull corners, %d cage verts" % [faces.size(), (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()])
	quit(0)


func _write(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)


func _faces(path: String) -> PackedVector3Array:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var faces := PackedVector3Array()
	if doc.append_from_file(path, state) != OK:
		return faces
	var scene := doc.generate_scene(state)
	var stack: Array[Node] = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var name := String(mi.name).to_lower()
		if name.begins_with("hp_") or name.contains("_inside") or name.contains("collider") or name.contains("lod"):
			continue
		var xf := Transform3D.IDENTITY
		var part: Node = mi
		while part != null and part != scene:
			if part is Node3D:
				xf = (part as Node3D).transform * xf
			part = part.get_parent()
		for p in mi.mesh.get_faces():
			faces.append(xf * p)
	return faces
