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
const ALT_BAND := preload("res://render/altitude_band.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const LOAD_BENCH := preload("res://bench/load_1434.gd")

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
	var ch0 := StandardMaterial3D.new()
	var ch1 := StandardMaterial3D.new()
	ch1.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	var ch2 := StandardMaterial3D.new()
	ch2.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var ch3 := StandardMaterial3D.new()
	ch3.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
	_check(STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch1)
		and STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch2)
		and STAGE_IN.shader_sig(ch0) != STAGE_IN.shader_sig(ch3),
		"shader_sig distinguishes metallic/roughness/ao texture channels")

	# 2b. _warm_viewport keeps the proxy triangle inside [near, far] even when battle_cam.near is 15.0.
	var vp_host := Node3D.new()
	root.add_child(vp_host)
	var fake_cam := Camera3D.new()
	fake_cam.near = 15.0
	fake_cam.far = 2500.0
	fake_cam.fov = 45.0
	var fake_env := Environment.new()
	fake_cam.environment = fake_env
	vp_host.add_child(fake_cam)
	var warm_vp := STAGE_IN._warm_viewport(vp_host, null, fake_cam)
	var warm_cam: Camera3D = null
	for child in warm_vp.get_children():
		if child is Camera3D:
			warm_cam = child as Camera3D
			break
	_check(warm_cam != null and warm_cam.near <= 1.0 and warm_cam.near < warm_cam.position.z and warm_cam.far > warm_cam.position.z,
		"_warm_viewport keeps proxy at z=0 inside camera [near, far] even when battle_cam.near=15")
	_check(warm_vp.world_3d != null and warm_vp.world_3d.environment == fake_env,
		"_warm_viewport copies battle environment to world_3d")
	vp_host.free()

	# 2c. Capital with preferred height 0 warms real drop-line/dot shaders before attach,
	# drops temporary nodes so an unlifted capital stays drop == null, and creates zero new
	# shaders when clearance lifts the capital after attach.
	var cap_u := {"id": "cap_2466", "cls": "Battleship", "fac": "ithar"}
	_check(is_zero_approx(ALT_BAND.height(cap_u)), "capital preferred altitude is 0 (below DROP_MIN)")
	var drop_sv := SHIP_VIEW.new()
	drop_sv.process_mode = Node.PROCESS_MODE_DISABLED
	drop_sv.prepare_drop()
	_check(drop_sv.drop != null and drop_sv.drop_dot != null and not drop_sv.drop.visible and not drop_sv.drop_dot.visible,
		"prepare_drop creates hidden fx_drop and fx_drop_dot when band_y is 0")
	var warmed_drop_key := ""
	var warmed_dot_key := ""
	if drop_sv.drop != null and drop_sv.drop_dot != null:
		warmed_drop_key = STAGE_IN._warm_material_key(drop_sv.drop.material_override)
		warmed_dot_key = STAGE_IN._warm_material_key(drop_sv.drop_dot.material_override)
		for pm_mi: MeshInstance3D in [drop_sv.drop, drop_sv.drop_dot]:
			var raw := RenderingServer.mesh_get_surface(pm_mi.mesh.get_rid(), 0)
			var p_fmt := int(raw.get("format", 0))
			var p_tri := STAGE_IN._triangle(p_fmt, 0)
			_check(int(raw.get("primitive", -1)) == Mesh.PRIMITIVE_TRIANGLES and p_tri != null and p_tri.get_surface_count() == 1,
				"StageIn._triangle supports PrimitiveMesh %s" % pm_mi.name)
	drop_sv.release_drop()
	_check(drop_sv.drop == null and drop_sv.drop_dot == null, "release_drop keeps unlifted capital drop == null")
	var watch_was := SKEEP.watch
	SKEEP.watch = true
	SKEEP.made.clear()
	drop_sv.set_band(ALT_BAND.CAPITAL_STEP)   # simulates clearance lift in battle._set_rest_band
	var lift_shaders := SKEEP.made.duplicate()
	SKEEP.made.clear()
	SKEEP.watch = watch_was
	_check(drop_sv.drop != null and drop_sv.drop.visible and drop_sv.drop_dot != null and drop_sv.drop_dot.visible,
		"lifted capital creates visible drop-line and dot after attach")
	_check(lift_shaders.is_empty(), "lifted capital creates zero new shaders after warm-up (got %s)" % str(lift_shaders))
	if drop_sv.drop != null and drop_sv.drop_dot != null:
		_check(STAGE_IN._warm_material_key(drop_sv.drop.material_override) == warmed_drop_key
			and STAGE_IN._warm_material_key(drop_sv.drop_dot.material_override) == warmed_dot_key,
			"lifted capital drop-line and dot reuse the exact warmed shader keys")
	drop_sv.free()

	# 2d. load_1434 live-layer attribution waits past attach+2 when StageIn keeps meshes hidden.
	var staged_ship := SHIP_VIEW.new()
	staged_ship.process_mode = Node.PROCESS_MODE_DISABLED
	staged_ship.code = "CAP_DELAYED"
	var sm0 := MeshInstance3D.new()
	sm0.mesh = BoxMesh.new()
	var sm1 := MeshInstance3D.new()
	sm1.mesh = BoxMesh.new()
	staged_ship.add_child(sm0)
	staged_ship.add_child(sm1)
	staged_ship.meshes = [sm0, sm1]
	# Hide both on StageIn.BIT just like StageIn._added() does on attach.
	for gm: GeometryInstance3D in [sm0, sm1]:
		gm.set_meta(STAGE_IN.META, gm.layers)
		gm.layers = STAGE_IN.BIT
	root.add_child(staged_ship)
	staged_ship.set_process(false)
	var live_watch := {}
	var early_reveals := 0
	for frame_i in range(1, 5):
		early_reveals += LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], frame_i).size()
	_check(early_reveals == 0, "staged ship logs zero live reveals while StageIn holds meshes past attach+2")
	# Reveal first mesh on frame 5 (attach+4), second mesh on frame 7 (attach+6).
	sm0.layers = int(sm0.get_meta(STAGE_IN.META))
	sm0.remove_meta(STAGE_IN.META)
	var rev5 := LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 5)
	_check(rev5.size() == 1 and bool(rev5[0]["first"]) and int(rev5[0]["delay"]) == 4
		and int(rev5[0]["live_count"]) == 1 and int(rev5[0]["visible_total"]) == 2,
		"first live-layer draw is attributed at attach+4 when StageIn releases mesh 0")
	if rev5.size() == 1:
		var e5: Dictionary = rev5[0]["entry"]
		for gid: int in rev5[0]["newly_live"]:
			(e5["live_seen"] as Dictionary)[gid] = true
		e5["first_logged"] = true
	_check(LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 6).is_empty(),
		"no duplicate live reveal on frame 6 while mesh 1 stays staged")
	sm1.layers = int(sm1.get_meta(STAGE_IN.META))
	sm1.remove_meta(STAGE_IN.META)
	var rev7 := LOAD_BENCH._collect_live_reveals(live_watch, [staged_ship], 7)
	_check(rev7.size() == 1 and not bool(rev7[0]["first"]) and int(rev7[0]["delay"]) == 6
		and int(rev7[0]["live_count"]) == 2 and int(rev7[0]["visible_total"]) == 2,
		"late live-layer draw is attributed at attach+6 when StageIn releases mesh 1")
	staged_ship.free()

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

	# 4. separate_imported_rooms builds interior_rooms from interior surfaces only, preserves LODs and paired shadow_mesh.
	var hull_root := Node3D.new()
	hull_root.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["room_mat_0", "room_mat_1"]})
	var ext_mat := StandardMaterial3D.new()
	ext_mat.resource_name = "hull_ext"
	var in0 := StandardMaterial3D.new()
	in0.resource_name = "room_mat_0"
	var in1 := StandardMaterial3D.new()
	in1.resource_name = "room_mat_1"
	var sphere := SphereMesh.new()
	sphere.radial_segments = 24
	sphere.rings = 12
	var sphere_arr := sphere.get_mesh_arrays()
	var imp := ImporterMesh.new()
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, ext_mat, "ext0")
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in0, "in0")
	imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, sphere_arr, [], {}, in1, "in1")
	imp.generate_lods(60.0, 25.0, [])
	var mixed := imp.get_mesh()
	var src_lod0: Array = RenderingServer.mesh_get_surface(mixed.get_rid(), 1).get("lods", [])
	var src_lod1: Array = RenderingServer.mesh_get_surface(mixed.get_rid(), 2).get("lods", [])
	var shadow := ArrayMesh.new()
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(0))
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(1))
	shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mixed.surface_get_arrays(2))
	mixed.shadow_mesh = shadow
	var mixed_mi := MeshInstance3D.new()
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
	var lod_summary := "0/0"
	if rooms_node != null and rooms_node.mesh != null:
		var got_lod0: Array = RenderingServer.mesh_get_surface(rooms_node.mesh.get_rid(), 0).get("lods", [])
		var got_lod1: Array = RenderingServer.mesh_get_surface(rooms_node.mesh.get_rid(), 1).get("lods", [])
		lod_summary = "%d/%d" % [got_lod0.size(), got_lod1.size()]
		_check(src_lod0.size() > 0 and src_lod1.size() > 0,
			"LOD fixture generated interior LODs (got %d, %d)" % [src_lod0.size(), src_lod1.size()])
		_check(got_lod0.size() == src_lod0.size() and got_lod1.size() == src_lod1.size(),
			"interior_rooms keeps source LOD counts (got %d/%d, want %d/%d)" % [got_lod0.size(), got_lod1.size(), src_lod0.size(), src_lod1.size()])
		if got_lod0.size() == src_lod0.size():
			for k in src_lod0.size():
				var a: Dictionary = src_lod0[k]
				var b: Dictionary = got_lod0[k]
				_check(is_equal_approx(float(a.get("edge_length", -1.0)), float(b.get("edge_length", -2.0)))
					and a.get("index_data", PackedByteArray()) == b.get("index_data", PackedByteArray()),
					"interior_rooms LOD %d matches source edge_length and index_data" % k)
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

	# 6. load_1434 player-visible live frames and live-reveal 50 ms gates (issue 2655 run 3).
	var base_gate := {
		"trace_written": true,
		"station": true,
		"outlier": true,
		"enemy_fac": "deathless",
		"warm_rows": 14,
		"outlier_rows": 9,
		"ship_warm_frames": 14,
		"build_us": 37077,
		"cover_ok": true,
		"live_reveal_count": 9,
		"live_reveal_worst_us": 2937,
		"pipe_base_set": true,
		"visible_frames": 60,
		"visible_worst_us": 12000,
		"visible_surface_mesh_pipes": 0,
	}
	var res_ok: Dictionary = LOAD_BENCH._eval_2466_gate(base_gate)
	_check(bool(res_ok["ok"]) and (res_ok["reasons"] as Array).is_empty(),
		"2466 gate passes clean post-cover and live-reveal metrics (got %s)" % str(res_ok["reasons"]))

	var res_edge: Dictionary = base_gate.duplicate()
	res_edge["build_us"] = 50000
	res_edge["live_reveal_worst_us"] = 50000
	res_edge["visible_worst_us"] = 50000
	var eval_edge: Dictionary = LOAD_BENCH._eval_2466_gate(res_edge)
	_check(bool(eval_edge["ok"]),
		"2466 gate accepts exact 50 ms boundary on build slice, live reveal, and live frame (got %s)" % str(eval_edge["reasons"]))

	var fail_cases := [
		["late visible compile", {"visible_surface_mesh_pipes": 1}],
		["slow live-layer reveal draw", {"live_reveal_worst_us": 50001}],
		["missing live-layer reveal draws", {"live_reveal_count": 0}],
		["slow visible live frame", {"visible_worst_us": 50001}],
		["fewer than 60 live frames", {"visible_frames": 59}],
		["pipe_base unset", {"pipe_base_set": false}],
		["slow CPU build slice", {"build_us": 50001}],
		["cover check failed", {"cover_ok": false}],
		["missing warm rows", {"warm_rows": 0}],
		["missing I15_11 warm rows", {"outlier_rows": 0}],
	]
	for fc in fail_cases:
		var label: String = fc[0]
		var patch: Dictionary = fc[1]
		var case_m := base_gate.duplicate()
		for k in patch:
			case_m[k] = patch[k]
		var r: Dictionary = LOAD_BENCH._eval_2466_gate(case_m)
		_check(not bool(r["ok"]) and not (r["reasons"] as Array).is_empty(),
			"2466 gate fails on %s (got ok=%s reasons=%s)" % [label, str(r["ok"]), str(r["reasons"])])

	if fails.is_empty():
		print("PASS ship_warm_2466_check: fog-disabled look, shader pacing, shadow proxy, room partition (lods %s), sliced debris, 2466 player-visible gate" % lod_summary)
	quit(0 if fails.is_empty() else 1)
