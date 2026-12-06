extends RefCounted
# Issue 2966 r9: dump the camera and every drawn triangle (world space, with its mesh node, surface material and the
# wreck surface's role) at a look bench still, so a pixel of a PC frame can be traced to the exact triangles under it
# (contrib/opus/tools/issue2966/pixel_pick.py). Headless is fine: the cut and the wreck physics run the same steps.
# look_bench calls it when VS_LB_DUMP=<dir> is set (one still per window).


static func dump(bench: Node, vp: SubViewport, base: String) -> void:
	DirAccess.make_dir_recursive_absolute(base.get_base_dir())
	var cam := vp.get_camera_3d()
	var labels: Array = []
	var tris := PackedFloat32Array()
	var lab_ids := PackedInt32Array()
	var nrms := PackedFloat32Array()
	var locs := PackedFloat32Array()
	var cols := PackedFloat32Array()   # issue 2966 r11: vertex colour (a cut cap's role: lip, inset, petal, seal)
	for n in vp.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree(): continue
		var xf := mi.global_transform
		for si in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if v.is_empty(): continue
			var idx = arr[Mesh.ARRAY_INDEX]
			var mat := mi.get_active_material(si)
			var path := String(bench.get_path_to(mi))
			var lab := {"node": path, "si": si, "mat": mat.resource_name if mat != null else "",
				"mat_class": mat.get_class() if mat != null else "", "meta": {}}
			if mat != null:
				for k in mat.get_meta_list(): lab["meta"][k] = str(mat.get_meta(k)).left(60)
				if mat is ShaderMaterial and (mat as ShaderMaterial).shader != null:
					lab["shader"] = (mat as ShaderMaterial).shader.resource_path
					var cull := (mat as ShaderMaterial).shader.code.find("cull_disabled") >= 0
					lab["cull_disabled"] = cull
					lab["depth_line"] = (mat as ShaderMaterial).shader.code.find("DEPTH =") >= 0
			for k in mi.get_meta_list(): lab["meta"]["node:" + k] = str(mi.get_meta(k)).left(60)
			var li := labels.size()
			labels.append(lab)
			var ii: PackedInt32Array = idx if idx != null else PackedInt32Array(range(v.size()))
			var vn = arr[Mesh.ARRAY_NORMAL]
			var has_n: bool = vn != null and (vn as PackedVector3Array).size() == v.size()
			var vc = arr[Mesh.ARRAY_COLOR]
			var has_c: bool = vc != null and (vc as PackedColorArray).size() == v.size()
			var nb := xf.basis.inverse().transposed()
			for t in range(0, ii.size() - 2, 3):
				for k in 3:
					var p := xf * v[ii[t + k]]
					tris.append(p.x); tris.append(p.y); tris.append(p.z)
					locs.append(v[ii[t + k]].x); locs.append(v[ii[t + k]].y); locs.append(v[ii[t + k]].z)
					var q: Vector3 = (nb * (vn as PackedVector3Array)[ii[t + k]]).normalized() if has_n else Vector3.ZERO
					nrms.append(q.x); nrms.append(q.y); nrms.append(q.z)
					var cc: Color = (vc as PackedColorArray)[ii[t + k]] if has_c else Color(-1, -1, -1, -1)
					cols.append(cc.r); cols.append(cc.g); cols.append(cc.b)
				lab_ids.append(li)
	var f := FileAccess.open(base + "_tris.bin", FileAccess.WRITE)
	f.store_buffer(tris.to_byte_array())
	f = FileAccess.open(base + "_locs.bin", FileAccess.WRITE)
	f.store_buffer(locs.to_byte_array())
	f = FileAccess.open(base + "_nrms.bin", FileAccess.WRITE)
	f.store_buffer(nrms.to_byte_array())
	f = FileAccess.open(base + "_cols.bin", FileAccess.WRITE)
	f.store_buffer(cols.to_byte_array())
	f = FileAccess.open(base + "_labs.bin", FileAccess.WRITE)
	f.store_buffer(lab_ids.to_byte_array())
	var c := cam.global_transform
	var info := {"origin": [c.origin.x, c.origin.y, c.origin.z],
		"basis": [[c.basis.x.x, c.basis.x.y, c.basis.x.z], [c.basis.y.x, c.basis.y.y, c.basis.y.z], [c.basis.z.x, c.basis.z.y, c.basis.z.z]],
		"lights": _lights(vp), "fx_nodes": _fx_nodes(bench, vp), "fov": cam.fov, "keep_aspect": cam.keep_aspect, "near": cam.near, "size": [vp.size.x, vp.size.y], "labels": labels}
	f = FileAccess.open(base + "_cam.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(info))
	print("[pixel_dump] ", base, " tris ", lab_ids.size(), " surfaces ", labels.size())


static func _lights(vp: SubViewport) -> Array:
	var out: Array = []
	for n in vp.find_children("*", "DirectionalLight3D", true, false):
		var l := n as DirectionalLight3D
		var z := l.global_transform.basis.z
		out.append({"name": String(l.name), "energy": l.light_energy, "toward_light": [z.x, z.y, z.z]})
	return out


static func _fx_nodes(bench: Node, vp: SubViewport) -> Array:
	var out: Array = []
	for n in vp.find_children("*", "VisualInstance3D", true, false):
		var v := n as VisualInstance3D
		if not v.is_visible_in_tree(): continue
		if v is MeshInstance3D and (v as MeshInstance3D).mesh is ArrayMesh: continue
		var p := v.global_position
		var e := {"cls": v.get_class(), "path": String(bench.get_path_to(v)).right(90), "p": [p.x, p.y, p.z],
			"aabb": v.get_aabb().size.length() * v.global_transform.basis.get_scale().length() / sqrt(3.0)}
		var sc = v.get_script()
		if sc != null: e["script"] = (sc as Script).resource_path
		if v is Light3D: e["energy"] = (v as Light3D).light_energy
		if v is GeometryInstance3D:
			var m = (v as GeometryInstance3D).material_override
			if m == null and v is MeshInstance3D and (v as MeshInstance3D).mesh != null and (v as MeshInstance3D).mesh.get_surface_count() > 0:
				m = (v as MeshInstance3D).get_active_material(0)
			if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
				e["shader"] = (m as ShaderMaterial).shader.resource_path
				e["shader_head"] = (m as ShaderMaterial).shader.code.left(160)
		out.append(e)
	return out


# Issue 2966 r11 (Board: "trace the exact draw that makes those pixels, print it in the bench"): one line per drawn effect
# node and light at a still, with where it lands on the frame (centre and radius in pixels of the still), so a white
# region of the PC frame can be matched to the picture card or light that drew it. look_bench prints it when
# VS_LB_FX_TRACE is set (any value; a comma list of row ids limits it to those rows). Cheap: no triangle dump.
static func fx_trace(bench: Node, vp: SubViewport, tag: String) -> void:
	var cam := vp.get_camera_3d()
	if cam == null: return
	var n_out := 0
	for n in vp.find_children("*", "VisualInstance3D", true, false):
		var v := n as VisualInstance3D
		if not v.is_visible_in_tree(): continue
		if v is MeshInstance3D and (v as MeshInstance3D).mesh is ArrayMesh: continue
		var p := v.global_position
		if cam.is_position_behind(p): continue
		var px := cam.unproject_position(p)
		var rad_w := v.get_aabb().size.length() * 0.5 * v.global_transform.basis.get_scale().length() / sqrt(3.0)
		var edge := cam.unproject_position(p + cam.global_transform.basis.x * rad_w)
		if v is DirectionalLight3D or v is MultiMeshInstance3D: continue   # sun lights and pooled debris sit at the origin
		if not Rect2(Vector2(-200, -200), Vector2(vp.size) + Vector2(400, 400)).has_point(px): continue
		var line := "[fx_trace] %s %s %s px (%d, %d) r %d world (%.2f, %.2f, %.2f)" % [tag, v.get_class(),
			String(v.name).left(48), int(px.x), int(px.y), int(px.distance_to(edge)), p.x, p.y, p.z]
		if v is Light3D:
			line += " energy %.2f" % (v as Light3D).light_energy
		if v is GeometryInstance3D:
			var m = (v as GeometryInstance3D).material_override
			if m is ShaderMaterial:
				var sh := (m as ShaderMaterial).shader
				if sh != null: line += " shader %s" % (sh.resource_path.get_file() if sh.resource_path != "" else str(sh.get_meta("fx_name", "inline")))
				for k in ["intensity", "soft_flash", "born", "lifetime", "extent", "min_pixels"]:
					var val = (m as ShaderMaterial).get_shader_parameter(k)
					if val != null: line += " %s %s" % [k, str(val)]
		print(line)
		n_out += 1
	print("[fx_trace] %s nodes %d size %dx%d" % [tag, n_out, vp.size.x, vp.size.y])
