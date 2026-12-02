extends SceneTree
# Issue 2466: hull materials start fog-disabled before warm-up, setup_look paces unseen
# shader signatures one per frame, StageIn triangle proxies preserve shadow_mesh formats,
# room partitioning builds interior_rooms from interior surfaces only, and sliced debris
# gathering matches the direct gather.
const GUARD := preload("res://tools/ci/check_guard.gd")
const LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const HULL := preload("res://fx/fx_hull.gd")
const HD := preload("res://world/hull_debris.gd")

var fails: Array[String] = []


func _init() -> void:
	GUARD.arm(self, "ship_warm_2466_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		fails.append(msg)
		print("FAIL: " + msg)


func _box_mesh(surfaces: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arr := BoxMesh.new().get_mesh_arrays()
	for entry in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var si := mesh.get_surface_count() - 1
		mesh.surface_set_material(si, entry["mat"])
		mesh.surface_set_name(si, entry["name"])
	return mesh


func _run() -> void:
	# 1. LOOK.hull sets disable_fog = true up front so NebulaHulls never mutates warmed materials.
	var src_pearl := StandardMaterial3D.new()
	src_pearl.resource_name = "I15_11_hull"
	var look_pearl := LOOK.hull(src_pearl, "ithar", true) as BaseMaterial3D
	_check(look_pearl != null and look_pearl.disable_fog, "LOOK.hull sets disable_fog = true for ithar")
	var src_eclipse := StandardMaterial3D.new()
	var look_eclipse := LOOK.hull(src_eclipse, "deathless", true) as BaseMaterial3D
	_check(look_eclipse != null and look_eclipse.disable_fog, "LOOK.hull sets disable_fog = true for deathless")
	var fitted := LOOK.fitted(look_pearl, 2.0) as BaseMaterial3D
	_check(fitted != null and fitted.disable_fog, "LOOK.fitted preserves disable_fog = true")

	# 2. StageIn._triangle preserves shadow_mesh vertex format and CW front-face winding.
	var fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var shadow_fmt := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var proxy := STAGE_IN._triangle(fmt, shadow_fmt)
	_check(proxy != null and proxy.get_surface_count() == 1, "StageIn._triangle builds 1 surface")
	_check(proxy != null and proxy.shadow_mesh != null and proxy.shadow_mesh.get_surface_count() == 1, "StageIn._triangle attaches shadow_mesh when shadow_fmt is given")
	if proxy != null and proxy.shadow_mesh != null:
		var got_shadow := proxy.shadow_mesh.surface_get_format(0)
		_check((got_shadow & Mesh.ARRAY_FORMAT_VERTEX) != 0 and (got_shadow & Mesh.ARRAY_FORMAT_NORMAL) == 0,
			"shadow_mesh proxy keeps vertex-only format")
	_check(STAGE_IN._warm_material_key(null) == "-" and STAGE_IN._warm_shader_name(null) == "default",
		"StageIn material helpers handle null")
	var g0 := StandardMaterial3D.new()
	var g1 := StandardMaterial3D.new()
	g1.grow = true
	_check(STAGE_IN.shader_sig(g0) != STAGE_IN.shader_sig(g1), "shader_sig distinguishes grow")

	# 3. ShipView.setup_look paces unseen shader signatures to one per call.
	var m_a1 := StandardMaterial3D.new()
	var m_a2 := StandardMaterial3D.new()
	var m_b := StandardMaterial3D.new()
	m_b.emission_enabled = true
	var m_c := StandardMaterial3D.new()
	m_c.ao_enabled = true
	var sv := SHIP_VIEW.new()
	sv.fac = "ithar"
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh([
		{"name": "s0", "mat": m_a1},
		{"name": "s1", "mat": m_a2},
		{"name": "s2", "mat": m_b},
		{"name": "s3", "mat": m_c},
	])
	sv.add_child(mi)
	sv.meshes = [mi]
	sv._end_pending = true
	var seen_sigs := {}
	var calls := 0
	while calls < 10:
		calls += 1
		if sv.setup_look(250000, seen_sigs):
			break
	# Surfaces 0 (new A) -> yield before 1; surface 1 (same sig A) + surface 2 (new B) -> yield before 3; surface 3 (new C) -> done.
	_check(calls == 3 and seen_sigs.size() == 3, "setup_look paced 3 unique shader sigs across 3 calls (got %d calls, %d sigs)" % [calls, seen_sigs.size()])
	for si in 4:
		var om := mi.get_surface_override_material(si) as BaseMaterial3D
		_check(om != null and om.disable_fog, "surface %d override has disable_fog = true" % si)
	sv.free()

	# 4. separate_imported_rooms builds interior_rooms from interior surfaces only and preserves paired shadow_mesh.
	var hull_root := Node3D.new()
	hull_root.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	var ext_mat := StandardMaterial3D.new()
	ext_mat.resource_name = "hull_ext"
	var in0 := StandardMaterial3D.new()
	in0.resource_name = "room_mat_0"
	var in1 := StandardMaterial3D.new()
	in1.resource_name = "room_mat_1"
	var mixed_mi := MeshInstance3D.new()
	var mixed := _box_mesh([
		{"name": "ext0", "mat": ext_mat},
		{"name": "in0", "mat": in0},
		{"name": "in1", "mat": in1},
	])
	var shadow := _box_mesh([
		{"name": "ext0", "mat": ext_mat},
		{"name": "in0", "mat": in0},
		{"name": "in1", "mat": in1},
	])
	mixed.shadow_mesh = shadow
	mixed_mi.mesh = mixed
	hull_root.add_child(mixed_mi)
	HULL.separate_imported_rooms(hull_root)
	var rooms_node := mixed_mi.get_node_or_null("interior_rooms") as MeshInstance3D
	_check(rooms_node != null and rooms_node.mesh != null and rooms_node.mesh.get_surface_count() == 2,
		"interior_rooms gets 2 interior surfaces")
	_check(rooms_node != null and rooms_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"interior_rooms disables shadow casting")
	_check(mixed_mi.mesh.get_surface_count() == 1 and mixed_mi.mesh.shadow_mesh != null and mixed_mi.mesh.shadow_mesh.get_surface_count() == 1,
		"exterior skin keeps 1 surface and paired 1-surface shadow_mesh")
	hull_root.free()

	# 5. HullDebris.gather_sliced matches HullDebris.gather and yields at checkpoint.
	var ship_a := SHIP_VIEW.new()
	ship_a.process_mode = Node.PROCESS_MODE_DISABLED
	ship_a.fac = "ithar"
	var mesh_a := MeshInstance3D.new()
	mesh_a.mesh = _box_mesh([{"name": "a0", "mat": ext_mat}, {"name": "a1", "mat": ext_mat}])
	ship_a.add_child(mesh_a)
	ship_a.meshes = [mesh_a]
	root.add_child(ship_a)
	ship_a.set_process(false)
	var direct := HD.gather([ship_a])
	var yields := [0]
	var sliced: Array = await HD.gather_sliced([ship_a], func() -> bool:
		yields[0] += 1
		await process_frame
		return true, 0)
	_check(sliced.size() == direct.size() and sliced[0]["surfs"].size() == direct[0]["surfs"].size() and yields[0] >= 1,
		"gather_sliced matches gather (%d surfs, %d yields)" % [sliced[0]["surfs"].size() if not sliced.is_empty() else 0, yields[0]])
	ship_a.free()
	SHIP_VIEW.clear_look_cache()

	if fails.is_empty():
		print("PASS ship_warm_2466_check: fog-disabled look, shader pacing, shadow proxy, room partition, sliced debris")
	quit(0 if fails.is_empty() else 1)
