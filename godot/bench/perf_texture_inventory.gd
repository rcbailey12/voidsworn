extends RefCounted
# Take scalar snapshots without retaining texture resources or reading back pixels.


static func add_texture(rows: Dictionary, tex: Texture, source: String) -> String:
	var rid := tex.get_rid()
	if not rid.is_valid():
		return ""
	var id := str(rid.get_id())
	if not rows.has(id):
		rows[id] = {"rid": id, "_rid": rid, "resource_id": str(tex.get_instance_id()), "path": tex.resource_path,
			"sources": []}
	if source not in rows[id]["sources"]:
		rows[id]["sources"].append(source)
	return id


static func add_material(rows: Dictionary, mat: Material, source: String) -> void:
	var visited := {}
	while mat != null and not visited.has(mat):
		visited[mat] = true
		if mat is BaseMaterial3D:
			for slot in BaseMaterial3D.TEXTURE_MAX:
				var tex: Texture2D = mat.get_texture(slot)
				if tex != null:
					add_texture(rows, tex, "%s/slot:%d" % [source, slot])
		elif mat is ShaderMaterial and mat.shader != null:
			for param: Dictionary in mat.shader.get_shader_uniform_list():
				if param.get("type") != TYPE_OBJECT:
					continue
				var key: StringName = param["name"]
				var tex = mat.get_shader_parameter(key)
				if tex == null:
					tex = mat.shader.get_default_texture_parameter(key)
				if tex is Texture:
					add_texture(rows, tex, "%s/%s" % [source, key])
		mat = mat.next_pass


static func add_scene(rows: Dictionary, node: Node, group: String) -> void:
	var label := "%s:%s" % [group, node.get_path()]
	if (node is Sprite3D or node is Sprite2D or node is TextureRect) and node.get("texture") is Texture:
		add_texture(rows, node.get("texture"), label)
	if node is GeometryInstance3D:
		add_material(rows, node.material_overlay, label + "/overlay")
		if node is MeshInstance3D and node.mesh != null:
			for surface in node.mesh.get_surface_count():
				add_material(rows, node.get_active_material(surface), "%s/surface:%d" % [label, surface])
		else:
			add_material(rows, node.material_override, label)
			if node.material_override == null and node is MultiMeshInstance3D and node.multimesh != null and node.multimesh.mesh != null:
				var mesh: Mesh = node.multimesh.mesh
				for surface in mesh.get_surface_count():
					add_material(rows, mesh.surface_get_material(surface), "%s/surface:%d" % [label, surface])
	elif node is WorldEnvironment and node.environment != null and node.environment.sky != null:
		add_material(rows, node.environment.sky.sky_material, label + "/sky")
	elif node is FogVolume:
		add_material(rows, node.material, label)
	elif node is Decal:
		for tex: Texture2D in [node.texture_albedo, node.texture_normal, node.texture_orm, node.texture_emission]:
			if tex != null:
				add_texture(rows, tex, label)
	for child in node.get_children():
		add_scene(rows, child, group)


static func _payload(format_name: String, w: int, h: int, d: int, mips: int, layers: int) -> Variant:
	var block := 1
	var bytes_per_block := 0
	if format_name.begins_with("BC"):
		# Vulkan BC1 and BC4 use 8 bytes per 4x4 block. BC2/3/5/6H/7 use 16.
		block = 4
		bytes_per_block = 8 if format_name.begins_with("BC1") or format_name.begins_with("BC4") else 16
	else:
		# Plain channel formats, e.g. R8G8B8A8_SRGB or R32_SFLOAT.
		var channels := RegEx.create_from_string("^(?:[RGBA][0-9]+)+$")
		var digits := RegEx.create_from_string("[0-9]+")
		var prefix := format_name.get_slice("_", 0)
		if channels.search(prefix) != null:
			var bits := 0
			for token in digits.search_all(prefix):
				bits += int(token.get_string())
			if bits % 8 == 0:
				bytes_per_block = bits >> 3
	if bytes_per_block == 0:
		return null
	var total := 0
	for level in mips:
		total += ceili(w / float(block)) * ceili(h / float(block)) * d * bytes_per_block
		w = maxi(1, w >> 1)
		h = maxi(1, h >> 1)
		d = maxi(1, d >> 1)
	return total * layers


# Call on the render thread. Query the device allocation descriptor by RID.
static func describe(rows: Dictionary) -> Dictionary:
	var rd := RenderingServer.get_rendering_device()
	var names := {}
	for key in ClassDB.class_get_integer_constant_list("RenderingDevice", true):
		if key.begins_with("DATA_FORMAT_"):
			names[ClassDB.class_get_integer_constant("RenderingDevice", key)] = key.trim_prefix("DATA_FORMAT_")
	var known_bytes := 0
	var unknown := 0
	for id: String in rows:
		var row: Dictionary = rows[id]
		var rid: RID = row["_rid"]
		row.erase("_rid")
		row["image_format"] = int(RenderingServer.texture_get_format(rid))
		var rd_rid := RenderingServer.texture_get_rd_texture(rid)
		var format: RDTextureFormat = rd.texture_get_format(rd_rid) if rd_rid.is_valid() and rd.texture_is_valid(rd_rid) else null
		var bytes = null
		if format != null:
			var name: String = names.get(format.format, str(format.format))
			row.merge({"device_format": name, "width": format.width, "height": format.height, "depth": format.depth,
				"mip_levels": format.mipmaps, "layers": format.array_layers})
			if format.samples == RenderingDevice.TEXTURE_SAMPLES_1:
				bytes = _payload(name, format.width, format.height, format.depth, format.mipmaps, format.array_layers)
		row["estimated_payload_bytes"] = bytes
		if bytes == null:
			unknown += 1
		else:
			known_bytes += int(bytes)
	return {"by_rid": rows, "estimated_known_payload_bytes": known_bytes, "textures_with_unknown_bytes": unknown}
