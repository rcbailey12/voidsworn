extends SceneTree
# Refs #4103. Headless CI verification for Wave 5A Meridian ship death fixes:
# 1. Transverse-only Meridian destruct_v2 escorts with wreck_skin route through jagged open-bay _cut
#    (3-octave waves, forged open-bay lip, thick petals, zero joint_face), while zero-skin fixtures
#    and longitudinal span peels stay on _split_labels.
# 2. Worker-safe Internal End-Cap Breach opens buried transverse hull and inside_skin caps in front
#    of real rooms while preserving genuine exterior step shoulders and non-convex U-canyon walls.
# 3. Meridian cavity_light shadow fill and bounce are active in SH.INTERIOR without re-enabling
#    suppressed directorate_wreck bulkhead emission.
# 4. Serial and worker-parallel Meridian open-bay _cut produce bit-for-bit deterministic geometry.
const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const SH := preload("res://fx/fx_shaders.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const V2_FIXTURE := "res://fx/test/fixtures/destruct_v2_fixture.glb.gz"

var failures := 0


func _init() -> void:
	GUARD.arm(self, "meridian_death_4103_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		push_error("MERIDIAN_4103: " + what)


static func _append_quad(vs: PackedVector3Array, nrm: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array,
		p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3) -> void:
	var b := vs.size()
	vs.append(p0); vs.append(p1); vs.append(p2); vs.append(p3)
	nrm.append(n); nrm.append(n); nrm.append(n); nrm.append(n)
	uv.append(Vector2(0.0, 0.0)); uv.append(Vector2(1.0, 0.0)); uv.append(Vector2(1.0, 1.0)); uv.append(Vector2(0.0, 1.0))
	idx.append(b); idx.append(b + 1); idx.append(b + 2)
	idx.append(b); idx.append(b + 2); idx.append(b + 3)


static func _append_box_grid(vs: PackedVector3Array, nrm: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array,
		x0: float, x1: float, y0: float, y1: float, z0: float, z1: float,
		nx: int, ny: int, nz: int, include_x0 := true, include_x1 := true, inward := false) -> void:
	var flip := inward
	for face_y: int in 2:
		var yy: float = y1 if face_y == 1 else y0
		var ny_v := Vector3(0.0, 1.0 if face_y == 1 else -1.0, 0.0)
		if flip: ny_v = -ny_v
		for ix: int in nx:
			var xa := lerpf(x0, x1, float(ix) / float(nx))
			var xb := lerpf(x0, x1, float(ix + 1) / float(nx))
			for iz: int in nz:
				var za := lerpf(z0, z1, float(iz) / float(nz))
				var zb := lerpf(z0, z1, float(iz + 1) / float(nz))
				var pos_w := (face_y == 1) != flip
				if pos_w:
					_append_quad(vs, nrm, uv, idx, Vector3(xa, yy, za), Vector3(xb, yy, za), Vector3(xb, yy, zb), Vector3(xa, yy, zb), ny_v)
				else:
					_append_quad(vs, nrm, uv, idx, Vector3(xa, yy, za), Vector3(xa, yy, zb), Vector3(xb, yy, zb), Vector3(xb, yy, za), ny_v)
	for face_z: int in 2:
		var zz: float = z1 if face_z == 1 else z0
		var nz_v := Vector3(0.0, 0.0, 1.0 if face_z == 1 else -1.0)
		if flip: nz_v = -nz_v
		for ix: int in nx:
			var xa := lerpf(x0, x1, float(ix) / float(nx))
			var xb := lerpf(x0, x1, float(ix + 1) / float(nx))
			for iy: int in ny:
				var ya := lerpf(y0, y1, float(iy) / float(ny))
				var yb := lerpf(y0, y1, float(iy + 1) / float(ny))
				var pos_w := (face_z == 1) != flip
				if pos_w:
					_append_quad(vs, nrm, uv, idx, Vector3(xa, ya, zz), Vector3(xa, yb, zz), Vector3(xb, yb, zz), Vector3(xb, ya, zz), nz_v)
				else:
					_append_quad(vs, nrm, uv, idx, Vector3(xa, ya, zz), Vector3(xb, ya, zz), Vector3(xb, yb, zz), Vector3(xa, yb, zz), nz_v)
	for face_x: int in 2:
		if face_x == 0 and not include_x0: continue
		if face_x == 1 and not include_x1: continue
		var xx: float = x1 if face_x == 1 else x0
		var nx_v := Vector3(1.0 if face_x == 1 else -1.0, 0.0, 0.0)
		if flip: nx_v = -nx_v
		for iy: int in ny:
			var ya := lerpf(y0, y1, float(iy) / float(ny))
			var yb := lerpf(y0, y1, float(iy + 1) / float(ny))
			for iz: int in nz:
				var za := lerpf(z0, z1, float(iz) / float(nz))
				var zb := lerpf(z0, z1, float(iz + 1) / float(nz))
				var pos_w := (face_x == 1) != flip
				if pos_w:
					_append_quad(vs, nrm, uv, idx, Vector3(xx, ya, za), Vector3(xx, yb, za), Vector3(xx, yb, zb), Vector3(xx, ya, zb), nx_v)
				else:
					_append_quad(vs, nrm, uv, idx, Vector3(xx, ya, za), Vector3(xx, ya, zb), Vector3(xx, yb, zb), Vector3(xx, yb, za), nx_v)


static func _make_array_mesh(vs: PackedVector3Array, nrm: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array, mat: Material) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.surface_set_material(0, mat)
	return m


static func _mat(name_s: String, col: Color, textured := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name_s
	m.albedo_color = col
	if textured:
		var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
		img.fill(col)
		m.albedo_texture = ImageTexture.create_from_image(img)
	return m


static func _add_core_hp(root_n: Node3D) -> void:
	var core := Node3D.new()
	core.name = "hp_core"
	root_n.add_child(core)


static func _load_v2_fixture_scene(skin_ratio: float, mark_span: bool) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var raw := FileAccess.get_file_as_bytes(V2_FIXTURE)
	var bytes := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if doc.append_from_buffer(bytes, V2_FIXTURE.get_base_dir(), state) != OK:
		return null
	var scene := doc.generate_scene(state) as Node3D
	if scene == null:
		return null
	var nodes: Array = [scene]
	nodes.append_array(scene.find_children("*", "Node3D", true, false))
	for nd in nodes:
		var extras = nd.get_meta("extras", {})
		var contract = nd.get_meta("voidsworn_destruct", extras.get("voidsworn_destruct", {}))
		if not contract is Dictionary or int(contract.get("version", 0)) != 1:
			continue
		var c: Dictionary = (contract as Dictionary).duplicate(true)
		if skin_ratio > 0.0:
			c["interior_kit"] = 3
			c["wreck_skin_ratio"] = skin_ratio
			var imats: Array = c.get("interior_materials", [])
			if not imats.has("mer4103_room"):
				imats.append("mer4103_room")
			c["interior_materials"] = imats
			var iroles: Dictionary = c.get("interior_roles", {})
			iroles["mer4103_room"] = "deck"
			c["interior_roles"] = iroles
			# Add a small room deck inside the fixture's hull bounds so open-bay rooms exist
			var r_vs := PackedVector3Array(); var r_n := PackedVector3Array(); var r_uv := PackedVector2Array(); var r_ix := PackedInt32Array()
			_append_box_grid(r_vs, r_n, r_uv, r_ix, -0.40, 0.40, -0.04, 0.04, -0.10, 0.10, 6, 1, 4)
			var r_mi := MeshInstance3D.new()
			r_mi.name = "mer4103_rooms"
			r_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat("mer4103_room", Color(0.32, 0.36, 0.42), true))
			nd.add_child(r_mi)
		if mark_span and c.get("seams") is Array and not (c["seams"] as Array).is_empty():
			var s0: Dictionary = (c["seams"][0] as Dictionary).duplicate(true)
			s0["span"] = [-0.25, 0.25]
			c["seams"][0] = s0
		nd.set_meta("voidsworn_destruct", c)
		break
	HULL.separate_imported_rooms(scene)
	return scene


static func _build_stepped_hull_scene(tag: String) -> Node3D:
	# Models H8_23 STEP: narrow AFT (-5..+0.25, |y|<=0.9, |z|<=1.4) meeting wider BLOCK (+0.25..5, |y|<=1.2, |z|<=2.4)
	# across a seam at x=0.0, with solid baked transverse end-caps on BOTH pieces hiding interior rooms behind them.
	# Exterior BLOCK shoulders at x=+0.25, |z| in [1.85..2.25] sit outside the narrow aft neck and must stay intact hull.
	var root_n := Node3D.new()
	root_n.name = tag
	_add_core_hp(root_n)
	var h_vs := PackedVector3Array(); var h_n := PackedVector3Array(); var h_uv := PackedVector2Array(); var h_ix := PackedInt32Array()
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -5.0, -0.32, -0.9, 0.9, -1.4, 1.4, 8, 6, 8, true, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -0.32, 0.36, -0.9, 0.9, -1.4, 1.4, 3, 6, 8, false, false, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, 0.36, 5.0, -1.2, 1.2, -2.4, 2.4, 8, 8, 12, true, true, false)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.mesh = _make_array_mesh(h_vs, h_n, h_uv, h_ix, _mat(tag + "_hull", Color(0.28, 0.30, 0.35)))
	root_n.add_child(hull_mi)

	var l_vs := PackedVector3Array(); var l_n := PackedVector3Array(); var l_uv := PackedVector2Array(); var l_ix := PackedInt32Array()
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -4.85, -0.40, -0.78, 0.78, -1.28, 1.28, 6, 4, 6, true, true, true)
	_append_box_grid(l_vs, l_n, l_uv, l_ix, 0.44, 4.85, -1.08, 1.08, -2.28, 2.28, 6, 6, 10, true, true, true)
	var lin_mi := MeshInstance3D.new()
	lin_mi.name = "inside_skin"
	lin_mi.mesh = _make_array_mesh(l_vs, l_n, l_uv, l_ix, _mat(tag + "_inside_skin", Color(0.14, 0.16, 0.20)))
	root_n.add_child(lin_mi)

	var r_vs := PackedVector3Array(); var r_n := PackedVector3Array(); var r_uv := PackedVector2Array(); var r_ix := PackedInt32Array()
	# Aft rooms (textured open-bay decks + interior bulkhead inside 0.09L of seam)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -4.5, -0.50, -0.35, -0.25, -1.15, 1.15, 6, 1, 4)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -4.5, -0.50, 0.20, 0.30, -1.15, 1.15, 6, 1, 4)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -0.85, -0.72, -0.72, 0.72, -1.10, 1.10, 1, 4, 4)
	# Fore rooms (textured open-bay decks + interior bulkhead inside 0.09L of seam)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 0.55, 4.5, -0.45, -0.35, -1.95, 1.95, 6, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 0.55, 4.5, 0.25, 0.35, -1.95, 1.95, 6, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 0.72, 0.85, -0.95, 0.95, -1.95, 1.95, 1, 4, 6)
	var rm_mi := MeshInstance3D.new()
	rm_mi.name = "rooms"
	rm_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat(tag + "_inside_1", Color(0.32, 0.38, 0.44), true))
	root_n.add_child(rm_mi)

	var contract := {
		"version": 1,
		"interior_kit": 3,
		"wreck_skin_ratio": 0.012,
		"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
		"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
		"seams": [{"p": [0.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}],
	}
	root_n.set_meta("voidsworn_destruct", contract)
	HULL.separate_imported_rooms(root_n)
	return root_n


static func _build_u_canyon_hull_scene(tag: String) -> Node3D:
	# Models H9_23 CANYON_AFT: closed tall aft module (-5..-0.28, y=-1.0..1.3, z=-2.0..2.0) meeting a
	# U-shaped fore canyon (-0.28..5: lower floor y=-1.0..0.3 across z=-2..2 + side sponsons y=0.3..1.3 at |z| in [1.0..2.0]),
	# leaving open empty space at y in (0.3..1.3), z in (-1.0..1.0) across the seam at x=0.0.
	var root_n := Node3D.new()
	root_n.name = tag
	_add_core_hp(root_n)
	var h_vs := PackedVector3Array(); var h_n := PackedVector3Array(); var h_uv := PackedVector2Array(); var h_ix := PackedInt32Array()
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -5.0, -0.28, -1.0, 1.3, -2.0, 2.0, 8, 8, 10, true, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -0.28, 5.0, -1.0, 0.30, -2.0, 2.0, 10, 4, 10, false, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -0.28, 5.0, 0.30, 1.30, -2.0, -1.0, 10, 4, 4, false, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -0.28, 5.0, 0.30, 1.30, 1.0, 2.0, 10, 4, 4, false, true, false)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.mesh = _make_array_mesh(h_vs, h_n, h_uv, h_ix, _mat(tag + "_hull", Color(0.28, 0.30, 0.35)))
	root_n.add_child(hull_mi)

	var l_vs := PackedVector3Array(); var l_n := PackedVector3Array(); var l_uv := PackedVector2Array(); var l_ix := PackedInt32Array()
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -4.85, -0.38, -0.88, 1.18, -1.88, 1.88, 6, 6, 8, true, true, true)
	var lin_mi := MeshInstance3D.new()
	lin_mi.name = "inside_skin"
	lin_mi.mesh = _make_array_mesh(l_vs, l_n, l_uv, l_ix, _mat(tag + "_inside_skin", Color(0.14, 0.16, 0.20)))
	root_n.add_child(lin_mi)

	var r_vs := PackedVector3Array(); var r_n := PackedVector3Array(); var r_uv := PackedVector2Array(); var r_ix := PackedInt32Array()
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -4.4, -0.50, -0.45, -0.35, -1.70, 1.70, 6, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -0.85, -0.72, -0.82, 1.08, -1.70, 1.70, 1, 6, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 0.35, 4.4, -0.55, -0.45, -1.70, 1.70, 6, 1, 6)
	var rm_mi := MeshInstance3D.new()
	rm_mi.name = "rooms"
	rm_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat(tag + "_inside_1", Color(0.32, 0.38, 0.44), true))
	root_n.add_child(rm_mi)

	var contract := {
		"version": 1,
		"interior_kit": 3,
		"wreck_skin_ratio": 0.012,
		"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
		"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
		"seams": [{"p": [0.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}],
	}
	root_n.set_meta("voidsworn_destruct", contract)
	HULL.separate_imported_rooms(root_n)
	return root_n


static func _piece_tgs(pc: Dictionary) -> Array:
	var out: Array = []
	for sd: Dictionary in pc["surfs"]:
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
		var faces := PackedVector3Array()
		if not ix.is_empty():
			faces.resize(ix.size())
			for i: int in ix.size():
				faces[i] = vs[ix[i]]
		else:
			faces = vs
		if faces.size() < 3:
			continue
		var tm := TriangleMesh.new()
		tm.create_from_faces(faces)
		var kind := "part"
		if bool(sd.get("cap", false)) or sd.has("joint_face"):
			kind = "slag"
		elif bool(sd.get("skin", false)):
			kind = "hull"
		elif bool(sd.get("interior", false)):
			kind = "liner" if bool(sd.get("room_finish", false)) else "room"
		out.append({"tm": tm, "kind": kind})
	return out


static func _raycast_kind(tgs: Array, orig: Vector3, dir: Vector3) -> String:
	var best_d := INF
	var best_k := "miss"
	for tg: Dictionary in tgs:
		var hit: Dictionary = (tg["tm"] as TriangleMesh).intersect_ray(orig, dir)
		if hit.is_empty():
			continue
		var d: float = ((hit["position"] as Vector3) - orig).dot(dir)
		if d >= 0.0 and d < best_d:
			best_d = d
			best_k = String(tg["kind"])
	return best_k


static func _wait_precompute(fx: FX, s: Variant) -> Dictionary:
	DEATH.precompute(fx, s, "blast")
	if s.has_meta("cut_task"):
		var tid: int = int(s.get_meta("cut_task"))
		while not WorkerThreadPool.is_task_completed(tid):
			OS.delay_msec(2)
		DEATH.finish_precompute(fx, s)
	return s.get_meta("cut_job", {})


func _test_v2_routing_and_jagged_escort() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true

	var s_mer_n := _load_v2_fixture_scene(0.011, false)
	var s_noskin_n := _load_v2_fixture_scene(0.0, false)
	var s_span_n := _load_v2_fixture_scene(0.011, true)
	var s_sun_span_n := _load_v2_fixture_scene(0.011, true)
	_check(s_mer_n != null and s_noskin_n != null and s_span_n != null and s_sun_span_n != null,
		"destruct_v2_fixture.glb.gz loads cleanly for routing tests")
	if s_mer_n == null or s_noskin_n == null or s_span_n == null or s_sun_span_n == null:
		fx.release()
		world.queue_free()
		return

	var h_mer := ROOT.hold(world, s_mer_n, 10.26)
	var h_noskin := ROOT.hold(world, s_noskin_n, 10.26)
	var h_span := ROOT.hold(world, s_span_n, 15.0)
	var h_sun_span := ROOT.hold(world, s_sun_span_n, 15.0)
	h_noskin.position = Vector3(0.0, 0.0, 20.0)
	h_span.position = Vector3(0.0, 0.0, 40.0)
	h_sun_span.position = Vector3(0.0, 0.0, 60.0)

	fx.add_ship("mer_v2_esc", h_mer, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_v2_noskin", h_noskin, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_v2_span", h_span, {"faction": "meridian", "cls": "Battleship", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("sun_v2_span", h_sun_span, {"faction": "sunward", "cls": "Battleship", "size": 1.0, "cut_on_arrival": false})

	var s_mer = fx.ship("mer_v2_esc")
	var s_noskin = fx.ship("mer_v2_noskin")
	var s_span = fx.ship("mer_v2_span")
	var s_sun_span = fx.ship("sun_v2_span")

	_check(not s_mer.hull.destruct_v2.is_empty() and s_mer.hull.wreck_skin_ratio > 0.0,
		"mer_v2_esc has destruct_v2 contract and positive wreck_skin_ratio")
	_check(not DEATH._uses_label_split(s_mer), "transverse-only Meridian v2 escort with wreck_skin leaves _split_labels")
	_check(DEATH._uses_label_split(s_noskin), "Meridian v2 fixture without wreck_skin keeps _split_labels")
	_check(DEATH._uses_label_split(s_span), "Meridian v2 hull with longitudinal span seam keeps _split_labels")
	_check(DEATH._uses_label_split(s_sun_span), "Sunward v2 hull with longitudinal span seam keeps _split_labels")

	var job_mer := _wait_precompute(fx, s_mer)
	DEATH.precompute(fx, s_noskin, "blast")
	_check(String(job_mer.get("split_route", "")) == "cut",
		"Meridian v2 transverse escort routes through _cut (got %s)" % String(job_mer.get("split_route", "")))
	_check(not s_noskin.has_meta("cut_task"),
		"Meridian v2 zero-skin fixture stays on _split_labels and skips _cut precompute worker")
	fx.death("mer_v2_noskin", "blast")
	for _si: int in 4:
		fx.step(1.0 / 60.0)
	var job_noskin: Dictionary = s_noskin.get_meta("cut_job", {})
	_check(String(job_noskin.get("split_route", "")) == "labels",
		"Meridian v2 zero-skin fixture executes labels death route (got %s)" % String(job_noskin.get("split_route", "")))

	var plan_mer: Dictionary = job_mer.get("plan", {})
	var breaks_mer: Array = plan_mer.get("breaks", [])
	var max_waves := 0
	for br: Dictionary in breaks_mer:
		if br.has("waves") and br["waves"] is Array:
			max_waves = maxi(max_waves, (br["waves"] as Array).size())
	_check(max_waves >= 2, "Meridian v2 escort break carries multi-octave jagged waves (waves=%d)" % max_waves)

	var pcs_mer: Array = job_mer.get("out", []) if job_mer.get("out") is Array else []
	_check(pcs_mer.size() >= 2, "Meridian v2 escort produces at least 2 pieces (got %d)" % pcs_mer.size())
	var jf_count := 0
	var lip_verts := 0
	var solid_cap_verts := 0
	var rim_lo := INF
	var rim_hi := -INF
	for pc: Dictionary in pcs_mer:
		for sd: Dictionary in pc["surfs"]:
			if sd.has("joint_face"):
				jf_count += 1
		if pc.has("cap"):
			var c_arr: Array = pc["cap"]
			var c_vs: PackedVector3Array = c_arr[Mesh.ARRAY_VERTEX]
			var c_cols: PackedColorArray = c_arr[Mesh.ARRAY_COLOR]
			for ci: int in c_vs.size():
				if c_cols[ci].g > 0.9:
					lip_verts += 1
					rim_lo = minf(rim_lo, c_vs[ci].x)
					rim_hi = maxf(rim_hi, c_vs[ci].x)
				if c_cols[ci].r > 0.85:
					solid_cap_verts += 1
	var rim_span_l: float = (rim_hi - rim_lo) / maxf(s_mer.hull.L, 0.1) if lip_verts >= 4 else 0.0
	_check(jf_count == 0, "Meridian v2 escort on _cut drops flat joint_face slabs (found %d)" % jf_count)
	_check(lip_verts > 0 and solid_cap_verts == 0,
		"Meridian v2 escort builds open-bay lip with zero solid slab cap (lip=%d solid=%d)" % [lip_verts, solid_cap_verts])
	_check(rim_span_l > 0.015, "Meridian v2 escort lip carries real jagged X span (rimX=%.4fL)" % rim_span_l)

	print("MERIDIAN_4103 routing route=%s waves=%d jf=%d lip=%d solid=%d rimX=%.4fL" % [
		String(job_mer.get("split_route", "")), max_waves, jf_count, lip_verts, solid_cap_verts, rim_span_l])
	for sid: String in ["mer_v2_esc", "mer_v2_noskin", "mer_v2_span", "sun_v2_span"]:
		fx.remove_ship(sid)
	fx.release()
	world.queue_free()


func _test_internal_end_cap_breach_stepped_and_canyon() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true

	# A. Stepped hull (H8_23 model): narrow aft (-5..0, |z|<=1.4) + wide fore (0..5, |z|<=2.4), scale 1.0 (L=10.0)
	var step_n := _build_stepped_hull_scene("mer_step")
	var h_step := ROOT.hold(world, step_n, -1.0, 1.0)
	fx.add_ship("mer_step", h_step, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_step = fx.ship("mer_step")
	var job_step := _wait_precompute(fx, s_step)
	var pcs_step: Array = job_step.get("out", []) if job_step.get("out") is Array else []
	_check(pcs_step.size() >= 2, "stepped Meridian hull splits into >= 2 pieces (got %d)" % pcs_step.size())
	var aft_pc: Dictionary = {}
	var fore_pc: Dictionary = {}
	for pc: Dictionary in pcs_step:
		if bool(pc.get("frag", false)):
			continue
		var c_x := 0.0
		var cnt := 0
		for sd: Dictionary in pc["surfs"]:
			if bool(sd.get("skin", false)):
				for v: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]:
					c_x += v.x
					cnt += 1
		if cnt > 0:
			if c_x / float(cnt) < 0.0: aft_pc = pc
			else: fore_pc = pc
	_check(not aft_pc.is_empty() and not fore_pc.is_empty(), "stepped hull produced distinct aft and fore pieces")
	if not aft_pc.is_empty() and not fore_pc.is_empty():
		var aft_tgs := _piece_tgs(aft_pc)
		var fore_tgs := _piece_tgs(fore_pc)
		var aft_room := 0; var fore_room := 0; var core_tot := 0
		for iy: int in 5:
			var ry := lerpf(-0.42, 0.42, float(iy) / 4.0)
			for iz: int in 5:
				var rz := lerpf(-0.80, 0.80, float(iz) / 4.0)
				core_tot += 1
				if _raycast_kind(aft_tgs, Vector3(1.5, ry, rz), Vector3.LEFT) == "room":
					aft_room += 1
				if _raycast_kind(fore_tgs, Vector3(-1.5, ry, rz), Vector3.RIGHT) == "room":
					fore_room += 1
		_check(aft_room >= int(core_tot * 0.70),
			"stepped aft piece breaches buried end-cap to expose rooms (%d/%d)" % [aft_room, core_tot])
		_check(fore_room >= int(core_tot * 0.70),
			"stepped fore piece breaches buried end-cap to expose rooms (%d/%d)" % [fore_room, core_tot])
		# Exterior step shoulders (|z| in [1.85..2.20], well outside narrow aft |z|<=1.4) must remain 100% hull
		var ext_hull := 0; var ext_tot := 0; var ext_leak := 0
		for ry_e: float in [-0.75, 0.0, 0.75]:
			for rz_e: float in [-2.20, -1.90, 1.90, 2.20]:
				ext_tot += 1
				var k_e := _raycast_kind(fore_tgs, Vector3(-1.5, ry_e, rz_e), Vector3.RIGHT)
				if k_e == "hull":
					ext_hull += 1
				elif k_e == "room" or k_e == "liner" or k_e == "miss":
					ext_leak += 1
		_check(ext_leak == 0 and ext_hull == ext_tot,
			"stepped fore exterior shoulders stay 100%% intact hull (hull=%d/%d leak=%d)" % [ext_hull, ext_tot, ext_leak])
		print("MERIDIAN_4103 stepped aft_room=%d/%d fore_room=%d/%d ext_shoulders=%d/%d leak=%d" % [
			aft_room, core_tot, fore_room, core_tot, ext_hull, ext_tot, ext_leak])

	# B. Non-convex U-canyon hull (H9_23 model): aft closed tall block + fore U-shaped canyon, scale 1.0 (L=10.0)
	var can_n := _build_u_canyon_hull_scene("mer_canyon")
	var h_can := ROOT.hold(world, can_n, -1.0, 1.0)
	h_can.position = Vector3(0.0, 0.0, 30.0)
	fx.add_ship("mer_canyon", h_can, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_can = fx.ship("mer_canyon")
	var job_can := _wait_precompute(fx, s_can)
	var pcs_can: Array = job_can.get("out", []) if job_can.get("out") is Array else []
	var can_aft: Dictionary = {}
	for pc: Dictionary in pcs_can:
		if bool(pc.get("frag", false)):
			continue
		var c_x := 0.0; var cnt := 0
		for sd: Dictionary in pc["surfs"]:
			if bool(sd.get("skin", false)):
				for v: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]:
					c_x += v.x; cnt += 1
		if cnt > 0 and c_x / float(cnt) < 0.0:
			can_aft = pc
	_check(not can_aft.is_empty(), "U-canyon hull produced aft piece")
	if not can_aft.is_empty():
		var can_tgs := _piece_tgs(can_aft)
		var low_room := 0; var low_tot := 0
		for iy: int in 4:
			var ry := lerpf(-0.62, -0.08, float(iy) / 3.0)
			for iz: int in 5:
				var rz := lerpf(-1.20, 1.20, float(iz) / 4.0)
				low_tot += 1
				if _raycast_kind(can_tgs, Vector3(1.5, ry, rz), Vector3.LEFT) == "room":
					low_room += 1
		_check(low_room >= int(low_tot * 0.70),
			"U-canyon aft lower buried core breaches both hull and liner to rooms (%d/%d)" % [low_room, low_tot])
		# Exterior canyon aft wall above floor (y in [0.68..1.08], z in [-0.55..0.55]) must stay 100% hull
		var wall_hull := 0; var wall_tot := 0; var wall_leak := 0
		for ry_w: float in [0.68, 0.88, 1.08]:
			for rz_w: float in [-0.55, 0.0, 0.55]:
				wall_tot += 1
				var k_w := _raycast_kind(can_tgs, Vector3(1.5, ry_w, rz_w), Vector3.LEFT)
				if k_w == "hull":
					wall_hull += 1
				elif k_w == "room" or k_w == "liner" or k_w == "miss":
					wall_leak += 1
		_check(wall_leak == 0 and wall_hull == wall_tot,
			"U-canyon exterior aft wall above canyon floor stays 100%% intact hull (hull=%d/%d leak=%d)" % [wall_hull, wall_tot, wall_leak])
		print("MERIDIAN_4103 canyon low_room=%d/%d ext_wall=%d/%d leak=%d" % [
			low_room, low_tot, wall_hull, wall_tot, wall_leak])

	fx.remove_ship("mer_step")
	fx.remove_ship("mer_canyon")
	fx.release()
	world.queue_free()


func _test_meridian_cavity_light_shader() -> void:
	_check(SH.INTERIOR.contains("(wound_v2 == 1 || wound_v2 == 2 || wound_v2 == 4 || wound_v2 == 5)")
		and SH.INTERIOR.contains("if (wound_v2 == 1) {"),
		"SH.INTERIOR wires Meridian (wound_v2 == 1) into the cavity_light shadow fill branch")
	_check(SH.INTERIOR.contains("bool directorate_wreck = wound_v2 == 1")
		and SH.INTERIOR.contains("if (directorate_wreck) { em = vec3(0.0); }"),
		"SH.INTERIOR keeps directorate_wreck bulkhead emission suppression intact")
	_check(SH.INTERIOR.contains("soft += (fill + v2_interior_accent * bounce) * open_f;"),
		"SH.INTERIOR preserves shared soft shadow fill + interior bounce accumulation")
	var profile := BREACH.wound_of("meridian")
	var cut: Dictionary = profile.interior.cut
	var tex := ImageTexture.create_from_image(Image.create_empty(8, 8, true, Image.FORMAT_RGB8))
	for role_s: String in ["deck", "frame", "wall", "machinery"]:
		var src := ORMMaterial3D.new()
		src.resource_name = "mer_4103_" + role_s
		src.albedo_texture = tex
		src.normal_texture = tex
		src.normal_enabled = true
		src.orm_texture = tex
		var mesh := BoxMesh.new()
		mesh.material = src
		var inst := MeshInstance3D.new()
		inst.mesh = mesh
		HULL._mark_interior(inst, {"interior_kit": 3, "interior_materials": [src.resource_name],
			"interior_roles": {src.resource_name: role_s}})
		var mat := HULL.interior_material_v2(src, Transform3D.IDENTITY, {}, profile, 14.5, 1.0)
		_check(mat is ShaderMaterial and mat.shader != null and not mat.shader.code.is_empty(),
			"HULL.interior_material_v2 compiles for meridian role=%s" % role_s)
		if mat is ShaderMaterial:
			var sm := mat as ShaderMaterial
			var wv2 := int(sm.get_shader_parameter("wound_v2"))
			var cav: Variant = sm.get_shader_parameter("cavity_light")
			var st_trim: bool = bool(sm.get_shader_parameter("stock_trim"))
			_check(wv2 == 1 and st_trim, "meridian role=%s binds wound_v2 == 1 and stock_trim == true (wv2=%d trim=%s)" % [role_s, wv2, str(st_trim)])
			_check(cav is Vector2 and (cav as Vector2).is_equal_approx(Vector2(cut.shadow_fill, cut.bounce))
				and (cav as Vector2).x > 0.05 and (cav as Vector2).y > 0.005,
				"meridian role=%s binds positive cavity_light fill and bounce (got %s)" % [role_s, str(cav)])
		inst.free()
	print("MERIDIAN_4103 cavity_light shader ok")


static func _pieces_signature(pcs: Array) -> Dictionary:
	var n_surfs := 0
	var n_verts := 0
	var n_tris := 0
	var pos_sum := Vector3.ZERO
	var cap_verts := 0
	for pc: Dictionary in pcs:
		var surfs: Array = pc["surfs"]
		n_surfs += surfs.size()
		for sd: Dictionary in surfs:
			var vs: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var ix: Variant = sd["arrays"][Mesh.ARRAY_INDEX]
			n_verts += vs.size()
			n_tris += (ix as PackedInt32Array).size() / 3 if (ix is PackedInt32Array and not (ix as PackedInt32Array).is_empty()) else vs.size() / 3
			for i: int in vs.size():
				pos_sum += vs[i]
		if pc.has("cap"):
			var cvs: PackedVector3Array = pc["cap"][Mesh.ARRAY_VERTEX]
			cap_verts += cvs.size()
			for i: int in cvs.size():
				pos_sum += cvs[i]
	return {"pieces": pcs.size(), "surfs": n_surfs, "verts": n_verts, "tris": n_tris, "cap": cap_verts, "sum": pos_sum}


func _test_determinism_serial_vs_parallel() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true
	var prev_serial := DEATH.cut_serial

	# Run identical ship ID and transform serially, then in worker-parallel mode.
	var h_ser := ROOT.hold(world, _build_stepped_hull_scene("mer_det"), -1.0, 1.0)
	fx.add_ship("mer_det", h_ser, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	DEATH.cut_serial = true
	var job_ser := _wait_precompute(fx, fx.ship("mer_det"))
	var sig_ser := _pieces_signature(job_ser.get("out", []) if job_ser.get("out") is Array else [])
	fx.remove_ship("mer_det")
	h_ser.free()

	var h_par := ROOT.hold(world, _build_stepped_hull_scene("mer_det"), -1.0, 1.0)
	fx.add_ship("mer_det", h_par, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	DEATH.cut_serial = false
	var job_par := _wait_precompute(fx, fx.ship("mer_det"))
	var sig_par := _pieces_signature(job_par.get("out", []) if job_par.get("out") is Array else [])
	fx.remove_ship("mer_det")
	h_par.free()

	DEATH.cut_serial = prev_serial
	var sum_diff: float = ((sig_ser["sum"] as Vector3) - (sig_par["sum"] as Vector3)).length()
	_check(sig_ser["pieces"] == sig_par["pieces"]
		and sig_ser["surfs"] == sig_par["surfs"]
		and sig_ser["verts"] == sig_par["verts"]
		and sig_ser["tris"] == sig_par["tris"]
		and sig_ser["cap"] == sig_par["cap"]
		and sum_diff < 1e-4,
		"serial vs worker-parallel Meridian open-bay cut matches deterministically (ser=%s par=%s diff=%.6f)" % [str(sig_ser), str(sig_par), sum_diff])
	print("MERIDIAN_4103 determinism pieces=%d verts=%d tris=%d cap=%d diff=%.6f" % [
		sig_par["pieces"], sig_par["verts"], sig_par["tris"], sig_par["cap"], sum_diff])
	fx.release()
	world.queue_free()


func _run() -> void:
	_test_v2_routing_and_jagged_escort()
	_test_internal_end_cap_breach_stepped_and_canyon()
	_test_meridian_cavity_light_shader()
	_test_determinism_serial_vs_parallel()
	if failures > 0:
		print("FAIL meridian_death_4103_check failures=%d" % failures)
		quit(1)
	else:
		print("PASS meridian_death_4103_check")
		quit(0)
