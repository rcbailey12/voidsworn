extends SceneTree
# Refs #4103. Headless CI verification for Wave 5A Meridian ship death fixes:
# 1. Transverse-only Meridian destruct_v2 escorts with wreck_skin route through jagged open-bay _cut
#    (3-octave waves, forged open-bay lip, thick petals, zero joint_face), while zero-skin fixtures
#    and Meridian longitudinal span peels stay on _split_labels. Issue 4382: a Sunward open-bay v2 hull
#    (V17_37, V18_51) takes _cut too, span or no span.
# 2. Worker-safe Internal End-Cap Breach opens buried transverse hull and inside_skin caps in front
#    of real rooms while preserving genuine exterior step shoulders and non-convex U-canyon walls.
# 3. Meridian cavity_light shadow fill and bounce are active in SH.INTERIOR without re-enabling
#    suppressed directorate_wreck bulkhead emission.
# 4. Serial and worker-parallel Meridian open-bay _cut produce bit-for-bit deterministic geometry.
# 5. Non-flagship Meridian open-bay escorts (Frigate H7_23 and Destroyer H8_23) escape straight modular
#    collar seams with a jagged diagonal/kinked 3-octave tear, dorsal-flank blast bite throwing fragments
#    (even on ARCH_ROLL), floored wreck_skin >= 0.011L, visible thick petals, scorch/heat mats on all main
#    pieces, breached buried end-caps across skewed destroyer seams, intact exterior hull away from the cut,
#    torn lance kills (issue 4382), and bit-for-bit serial == parallel parity without affecting Cruiser/Battleship/
#    Flagship/Squadron hulls.
# 6. Issue 4122: the hull decides, not the faction. Every metal, glass and obsidian escort with a built skin and a
#    crosswise seam opens its bay the same way, and its lance kill tears in two with a bite and fragments (issue 4382).
const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CUT_CACHE := preload("res://fx/fx_death_cut_cache.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")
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


static func _raycast_hit(tgs: Array, orig: Vector3, dir: Vector3) -> Dictionary:
	var best_d := INF
	var best_k := "miss"
	var best_p := Vector3.ZERO
	for tg: Dictionary in tgs:
		var hit: Dictionary = (tg["tm"] as TriangleMesh).intersect_ray(orig, dir)
		if hit.is_empty():
			continue
		var d: float = ((hit["position"] as Vector3) - orig).dot(dir)
		if d >= 0.0 and d < best_d:
			best_d = d
			best_k = String(tg["kind"])
			best_p = hit["position"]
	return {"kind": best_k, "p": best_p}


static func _raycast_kind(tgs: Array, orig: Vector3, dir: Vector3) -> String:
	return String(_raycast_hit(tgs, orig, dir)["kind"])


static func _has_hull_at_x(tgs: Array, orig: Vector3, dir: Vector3, target_x: float, tol: float) -> bool:
	for tg: Dictionary in tgs:
		if String(tg["kind"]) != "hull":
			continue
		var hit: Dictionary = (tg["tm"] as TriangleMesh).intersect_ray(orig, dir)
		if hit.is_empty():
			continue
		var p: Vector3 = hit["position"]
		if (p - orig).dot(dir) >= 0.0 and absf(p.x - target_x) <= tol:
			return true
	return false


static func _wait_precompute(fx: FX, s: Variant, cause := "blast") -> Dictionary:
	DEATH.precompute(fx, s, cause)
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
	_check(not DEATH._uses_label_split(s_sun_span), "Sunward open-bay v2 hull (V17_37, V18_51) leaves _split_labels, even with a longitudinal span seam")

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
	# A lance cut keeps the tear near the seam. It has a bite too (issue 4382), so the shoulder rays below allow for that hole only.
	var step_n := _build_stepped_hull_scene("mer_step")
	var h_step := ROOT.hold(world, step_n, -1.0, 1.0)
	fx.add_ship("mer_step", h_step, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_step = fx.ship("mer_step")
	s_step.set_meta("lance_line", [Vector3.ZERO, Vector3.FORWARD])
	var job_step := _wait_precompute(fx, s_step, "cut")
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
		# Exterior step shoulders (|z| in [1.85..2.20], well outside narrow aft |z|<=1.4) must remain 100% hull. The plates in
		# the bite leave on its fragments, so each one must still exist on some piece, and only the bite may open the fore piece.
		var bite_step: Dictionary = (job_step["plan"] as Dictionary)["bite"]
		var all_step: Array = []
		for pc: Dictionary in pcs_step:
			all_step.append_array(_piece_tgs(pc))
		var ext_hull := 0; var ext_tot := 0; var ext_leak := 0; var ext_bit := 0; var ext_missing := 0
		for ry_e: float in [-0.75, 0.0, 0.75]:
			for rz_e: float in [-2.20, -1.90, 1.90, 2.20]:
				ext_tot += 1
				var k_e := _raycast_kind(fore_tgs, Vector3(-1.5, ry_e, rz_e), Vector3.RIGHT)
				if not _has_hull_at_x(all_step, Vector3(-1.5, ry_e, rz_e), Vector3.RIGHT, 0.36, 0.05):
					ext_missing += 1
				var in_bite := DEATH._open_bay_bite_eval(bite_step, Vector3(0.36, ry_e, rz_e))
				if k_e == "hull":
					ext_hull += 1
				elif in_bite.x < 1.0 and in_bite.y > -float(bite_step["drill"]):
					ext_bit += 1
				else:
					ext_leak += 1
		_check(ext_missing == 0 and ext_leak == 0 and ext_hull + ext_bit == ext_tot and ext_hull >= 8,
			"stepped fore exterior shoulders stay intact hull outside the bite (hull=%d/%d bitten=%d leak=%d missing=%d)" % [
				ext_hull, ext_tot, ext_bit, ext_leak, ext_missing])
		print("MERIDIAN_4103 stepped aft_room=%d/%d fore_room=%d/%d ext_shoulders=%d/%d bitten=%d leak=%d missing=%d" % [
			aft_room, core_tot, fore_room, core_tot, ext_hull, ext_tot, ext_bit, ext_leak, ext_missing])

	# B. Non-convex U-canyon hull (H9_23 model): aft closed tall block + fore U-shaped canyon, scale 1.0 (L=10.0)
	var can_n := _build_u_canyon_hull_scene("mer_canyon")
	var h_can := ROOT.hold(world, can_n, -1.0, 1.0)
	h_can.position = Vector3(0.0, 0.0, 30.0)
	fx.add_ship("mer_canyon", h_can, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_can = fx.ship("mer_canyon")
	s_can.set_meta("lance_line", [Vector3.ZERO, Vector3.FORWARD])
	var job_can := _wait_precompute(fx, s_can, "cut")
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


static func _build_frigate_slab_scene(tag: String, skin_ratio := 0.00631) -> Node3D:
	# Models Meridian Frigate H7_23: wide shallow slab (L=10.26, W=3.68, H=1.28) with straight 4-point
	# transverse collar seams (wobble 0.009L), thin wreck_skin_ratio (~0.0063), hollow interior rooms
	# spanning almost the entire hull, and a thin inner liner.
	var root_n := Node3D.new()
	root_n.name = tag
	_add_core_hp(root_n)
	var h_vs := PackedVector3Array(); var h_n := PackedVector3Array(); var h_uv := PackedVector2Array(); var h_ix := PackedInt32Array()
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -5.13, 5.13, -0.59, 0.69, -1.84, 1.84, 20, 6, 12, true, true, false)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.mesh = _make_array_mesh(h_vs, h_n, h_uv, h_ix, _mat(tag + "_hull", Color(0.28, 0.30, 0.35)))
	root_n.add_child(hull_mi)

	var l_vs := PackedVector3Array(); var l_n := PackedVector3Array(); var l_uv := PackedVector2Array(); var l_ix := PackedInt32Array()
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -4.95, 4.95, -0.49, 0.54, -1.74, 1.74, 16, 4, 10, true, true, true)
	var lin_mi := MeshInstance3D.new()
	lin_mi.name = "inside_skin"
	lin_mi.mesh = _make_array_mesh(l_vs, l_n, l_uv, l_ix, _mat(tag + "_inside_skin", Color(0.14, 0.16, 0.20)))
	root_n.add_child(lin_mi)

	var r_vs := PackedVector3Array(); var r_n := PackedVector3Array(); var r_uv := PackedVector2Array(); var r_ix := PackedInt32Array()
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -4.40, 4.40, -0.26, -0.16, -1.42, 1.42, 14, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -4.20, 4.20, 0.04, 0.14, -1.36, 1.36, 14, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -2.10, -1.84, -0.20, 0.10, -0.95, 0.95, 2, 2, 4)
	var rm_mi := MeshInstance3D.new()
	rm_mi.name = "rooms"
	rm_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat(tag + "_inside_1", Color(0.32, 0.38, 0.44), true))
	root_n.add_child(rm_mi)

	var contract := {
		"version": 1,
		"interior_kit": 3,
		"wreck_skin_ratio": skin_ratio,
		"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
		"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
		"seams": [
			{"p": [-2.78, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[-2.78, -1.77], [-2.82, -0.71], [-2.72, 0.71], [-2.78, 1.77]]},
			{"p": [2.48, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[2.48, -1.51], [2.44, -0.61], [2.53, 0.61], [2.48, 1.51]]},
		],
	}
	root_n.set_meta("voidsworn_destruct", contract)
	HULL.separate_imported_rooms(root_n)
	return root_n


func _check_open_bay_cache(job: Dictionary, pieces: Array) -> void:
	var work := DEATH.CutWork.new()
	work.inputs = job
	work.skip_lods()
	var payload := DEATH._disk_payload(work, pieces)
	_check(CUT_CACHE.valid_payload(payload), "the open-bay frigate cut passes disk validation")
	var key := CUT_CACHE.key_for({"escort": "meridian"})
	var packed := CUT_CACHE.pack(key, payload)
	var decoded_v: Variant = CUT_CACHE.unpack(packed) if not packed.is_empty() else []
	var decoded: Array = decoded_v if decoded_v is Array else []
	_check(decoded.size() == 3 and decoded[1] == key and CUT_CACHE.valid_payload(decoded[2])
		and decoded[2]["pieces"].size() == pieces.size() and decoded[2]["pieces"][0].get("small_open_bay") == true,
		"the packed frigate cut unpacks with its small_open_bay flag")


func _test_meridian_small_open_bay_frigate_tear() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true
	var prev_serial := DEATH.cut_serial

	# Predicate scope checks: Meridian Frigate ("small") and Destroyer ("destroyer") open-bay transverse-only
	# hulls activate, and so do other factions' (4135); Cruiser, Battleship, Flagship, Squadron, zero-skin and Meridian span-seam hulls do not.
	var h_frig := ROOT.hold(world, _build_frigate_slab_scene("mer_h7", 0.00631), -1.0, 1.0)
	var h_dd := ROOT.hold(world, _build_frigate_slab_scene("mer_dd", 0.01263), -1.0, 1.0)
	var h_ca := ROOT.hold(world, _build_frigate_slab_scene("mer_ca", 0.01263), -1.0, 1.0)
	var h_bb := ROOT.hold(world, _build_frigate_slab_scene("mer_bb", 0.01263), -1.0, 1.0)
	var h_flag_dd := ROOT.hold(world, _build_frigate_slab_scene("mer_flag_dd", 0.01263), -1.0, 1.0)
	var h_flag_ff := ROOT.hold(world, _build_frigate_slab_scene("mer_flag_ff", 0.00631), -1.0, 1.0)
	var h_wing := ROOT.hold(world, _build_frigate_slab_scene("mer_wing", 0.01263), -1.0, 1.0)
	var h_sun_dd := ROOT.hold(world, _build_frigate_slab_scene("sun_dd", 0.00842), -1.0, 1.0)
	var h_sun := ROOT.hold(world, _build_frigate_slab_scene("sun_frig", 0.00842), -1.0, 1.0)
	var h_zero := ROOT.hold(world, _build_frigate_slab_scene("mer_zero", 0.0), -1.0, 1.0)
	var span_dd_n := _build_frigate_slab_scene("mer_span_dd", 0.01263)
	var span_c: Dictionary = (span_dd_n.get_meta("voidsworn_destruct") as Dictionary).duplicate(true)
	var span_s0: Dictionary = (span_c["seams"][0] as Dictionary).duplicate(true)
	span_s0["span"] = [-1.5, 1.5]
	span_c["seams"][0] = span_s0
	span_dd_n.set_meta("voidsworn_destruct", span_c)
	var h_span_dd := ROOT.hold(world, span_dd_n, -1.0, 1.0)
	var pred_holders: Array = [h_dd, h_ca, h_bb, h_flag_dd, h_flag_ff, h_wing, h_sun_dd, h_sun, h_zero, h_span_dd]
	for pi_h: int in pred_holders.size():
		(pred_holders[pi_h] as Node3D).position = Vector3(0.0, 0.0, float(pi_h + 1) * 20.0)
	fx.add_ship("T", h_frig, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_dd", h_dd, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_ca", h_ca, {"faction": "meridian", "cls": "Cruiser", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_bb", h_bb, {"faction": "meridian", "cls": "Battleship", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_flag_dd", h_flag_dd, {"faction": "meridian", "cls": "Destroyer", "flagship": true, "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_flag_ff", h_flag_ff, {"faction": "meridian", "cls": "Frigate", "flagship": true, "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_wing", h_wing, {"faction": "meridian", "cls": "Squadron", "squadron": true, "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("sun_dd", h_sun_dd, {"faction": "sunward", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("sun_frig", h_sun, {"faction": "sunward", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_zero", h_zero, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	fx.add_ship("mer_span_dd", h_span_dd, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})

	var s_frig = fx.ship("T")
	_check(DEATH._small_open_bay(s_frig), "Meridian Frigate with wreck_skin activates small open-bay tear")
	_check(DEATH._small_open_bay(fx.ship("mer_dd")), "Meridian Destroyer with wreck_skin activates open-bay tear")
	_check(not DEATH._small_open_bay(fx.ship("mer_ca")), "Meridian Cruiser (death_big) does not activate small override")
	_check(not DEATH._small_open_bay(fx.ship("mer_bb")), "Meridian Battleship (death_big) does not activate small override")
	_check(not DEATH._small_open_bay(fx.ship("mer_flag_dd")), "Meridian Flagship Destroyer (death_big) does not activate small override")
	_check(not DEATH._small_open_bay(fx.ship("mer_flag_ff")), "Meridian Flagship Frigate (death_big) does not activate small override")
	_check(not DEATH._small_open_bay(fx.ship("mer_wing")), "Meridian Squadron (wing) does not activate small override")
	# Issue 4135 (4122): the geometry decides, not the faction, so a Crusade escort with the same skin and seams opens too.
	_check(DEATH._small_open_bay(fx.ship("sun_dd")), "Sunward Destroyer (V15_37) with wreck_skin activates open-bay tear")
	_check(DEATH._small_open_bay(fx.ship("sun_frig")), "Sunward Frigate with wreck_skin activates open-bay tear")
	_check(not DEATH._small_open_bay(fx.ship("mer_zero")), "Zero-skin Meridian Frigate does not activate small override")
	_check(not DEATH._small_open_bay(fx.ship("mer_span_dd")), "Longitudinal span-seam Meridian Destroyer does not activate small override")

	DEATH.cut_serial = true
	var job_ser := _wait_precompute(fx, s_frig)
	var plan_f: Dictionary = job_ser.get("plan", {})
	var brs_f: Array = plan_f.get("breaks", [])
	var pcs_f: Array = job_ser.get("out", []) if job_ser.get("out") is Array else []
	_check_open_bay_cache(job_ser, pcs_f)
	_check(brs_f.size() == 1 and not (brs_f[0] as Dictionary).has("path"),
		"Meridian Frigate breaks out of straight collar path into skewed jagged break")
	_check(float(job_ser.get("wreck_skin", 0.0)) >= float(s_frig.hull.L) * 0.0109,
		"Meridian Frigate floors wreck_skin to >= 0.011L (got %.4fL)" % (float(job_ser.get("wreck_skin", 0.0)) / float(s_frig.hull.L)))
	_check(not (plan_f.get("bite", {}) as Dictionary).is_empty() and int(plan_f.get("n_frag", 0)) >= 4 and pcs_f.size() >= 6,
		"Meridian Frigate builds dorsal-flank blast bite and thrown fragments (n_frag=%d pcs=%d)" % [int(plan_f.get("n_frag", 0)), pcs_f.size()])

	# Verify jagged rim spread, thick torn petals, dorsal interior exposure, and intact fore exterior walls.
	var rim_lo := INF; var rim_hi := -INF
	var petal_verts := 0
	var thick_petal_tris := 0
	for pi: int in mini(2, pcs_f.size()):
		var pc_i: Dictionary = pcs_f[pi]
		if pc_i.has("cap"):
			var cvs: PackedVector3Array = pc_i["cap"][Mesh.ARRAY_VERTEX]
			var ccs: PackedColorArray = pc_i["cap"][Mesh.ARRAY_COLOR]
			for ci: int in cvs.size():
				if ccs[ci].g > 0.9:
					rim_lo = minf(rim_lo, cvs[ci].x); rim_hi = maxf(rim_hi, cvs[ci].x)
				elif absf(ccs[ci].g - 0.30) < 0.05:
					petal_verts += 1
			for ti: int in range(0, cvs.size(), 3):
				if absf(ccs[ti].g - 0.30) < 0.02 and absf(ccs[ti + 1].g - 0.30) < 0.02 and absf(ccs[ti + 2].g - 0.30) < 0.02:
					thick_petal_tris += 1
	var rim_span_l: float = (rim_hi - rim_lo) / maxf(float(s_frig.hull.L), 0.1) if rim_lo < rim_hi else 0.0
	_check(rim_span_l >= 0.10, "Meridian Frigate forged lip spans wide jagged tear (rimX=%.4fL)" % rim_span_l)
	_check(petal_verts > 0 and thick_petal_tris >= 40,
		"Meridian Frigate generates visible thick torn petals (verts=%d petal_tris=%d)" % [petal_verts, thick_petal_tris])

	# Dorsal camera rays over the bite bay on the bigger piece hit real interior rooms, while intact fore hull stays sealed.
	var big_pc: Dictionary = pcs_f[1] if int((pcs_f[1] as Dictionary).get("n", 0)) >= int((pcs_f[0] as Dictionary).get("n", 0)) else pcs_f[0]
	var big_tgs := _piece_tgs(big_pc)
	var bc_f: Vector3 = plan_f["bite"]["c"]
	var dorsal_rooms := 0
	for ix: int in 5:
		var rx := lerpf(bc_f.x - 0.75, bc_f.x + 0.75, float(ix) / 4.0)
		for iz: int in 5:
			var rz := lerpf(bc_f.z * 0.15, bc_f.z * 0.85, float(iz) / 4.0)
			if _raycast_kind(big_tgs, Vector3(rx, 3.0, rz), Vector3.DOWN) == "room":
				dorsal_rooms += 1
	_check(dorsal_rooms >= 3, "Meridian Frigate dorsal bite exposes lit interior rooms from above (hits=%d/25)" % dorsal_rooms)

	var ext_ok := 0; var ext_tot := 0
	for rx_e: float in [0.8, 2.2, 3.6]:
		for rz_e: float in [-0.9, 0.0, 0.9]:
			ext_tot += 2
			if _raycast_kind(big_tgs, Vector3(rx_e, 3.0, rz_e), Vector3.DOWN) == "hull": ext_ok += 1
			if _raycast_kind(big_tgs, Vector3(rx_e, -3.0, rz_e), Vector3.UP) == "hull": ext_ok += 1
	_check(ext_ok == ext_tot, "Meridian Frigate intact fore exterior top/bottom stays 100%% sealed (%d/%d)" % [ext_ok, ext_tot])

	# Verify actual death throws bite/chip fragments even on ARCH_ROLL.
	s_frig.set_meta("death_arch_force", 2)
	fx.death("T", "blast")
	var frags_spawned := 0
	var frags_moved := 0
	var f0 := {}
	for step_i: int in 140:
		fx.step(1.0 / 60.0)
		var wrs: Array = fx.dstate.get("wrecks", [])
		if not wrs.is_empty():
			var frs: Array = wrs[0].get("frags", [])
			if frags_spawned == 0 and not frs.is_empty():
				frags_spawned = frs.size()
				for nd_f: Node3D in frs: f0[nd_f] = nd_f.global_position
			elif step_i == 139:
				for nd_f: Node3D in frs:
					if is_instance_valid(nd_f) and f0.has(nd_f) and nd_f.global_position.distance_to(f0[nd_f]) > 0.15:
						frags_moved += 1
	_check(frags_spawned >= 4 and frags_moved >= 4,
		"Meridian Frigate ARCH_ROLL death spawns and throws bite/chip fragments (spawned=%d moved=%d)" % [frags_spawned, frags_moved])
	var sig_ser := _pieces_signature(pcs_f)
	for sid: String in ["T", "mer_dd", "mer_ca", "mer_bb", "mer_flag_dd", "mer_flag_ff", "mer_wing", "sun_dd", "sun_frig", "mer_zero", "mer_span_dd"]:
		fx.remove_ship(sid)
	h_frig.free()
	for h_pr: Node3D in pred_holders:
		h_pr.free()

	# Worker-parallel determinism parity on the small Meridian Frigate.
	var h_par := ROOT.hold(world, _build_frigate_slab_scene("mer_h7", 0.00631), -1.0, 1.0)
	fx.add_ship("T", h_par, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	DEATH.cut_serial = false
	var job_par := _wait_precompute(fx, fx.ship("T"))
	var sig_par := _pieces_signature(job_par.get("out", []) if job_par.get("out") is Array else [])
	var sum_diff: float = ((sig_ser["sum"] as Vector3) - (sig_par["sum"] as Vector3)).length()
	_check(sig_ser["pieces"] == sig_par["pieces"] and sig_ser["surfs"] == sig_par["surfs"]
		and sig_ser["verts"] == sig_par["verts"] and sig_ser["tris"] == sig_par["tris"]
		and sig_ser["cap"] == sig_par["cap"] and sum_diff < 1e-4,
		"Meridian Frigate serial vs worker-parallel matches deterministically (diff=%.6f)" % sum_diff)
	fx.remove_ship("T")
	h_par.free()

	# Real lance kill (fx.death(..., "cut")) after finished arrival precompute recuts along the beam, torn, with a bite and
	# thrown fragments (issue 4382).
	var h_lc := ROOT.hold(world, _build_frigate_slab_scene("mer_h7_lc", 0.00631), -1.0, 1.0)
	h_lc.position = Vector3(0.0, 0.0, 20.0)
	fx.add_ship("T_lc", h_lc, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	var s_lc = fx.ship("T_lc")
	DEATH.cut_serial = false
	var pre_lc := _wait_precompute(fx, s_lc)
	fx.finish_death_pieces_now(s_lc, pre_lc)
	_check(not (pre_lc["plan"]["bite"] as Dictionary).is_empty() and int(pre_lc["plan"]["n_frag"]) >= 4,
		"Meridian Frigate arrival precompute carries dorsal bite before lance recut (n_frag=%d)" % int(pre_lc["plan"]["n_frag"]))
	fx.death("T_lc", "cut")
	_check(s_lc.has_meta("lance_line") and not s_lc.has_meta("cut_prev"),
		"Real fx.death(cut) on Meridian Frigate runs _lance_recut and clears blast cut_prev")
	var wr_lc: Dictionary = {}
	for _step_lc: int in 240:
		if s_lc.has_meta("cut_task"):
			OS.delay_msec(10)
		fx.step(1.0 / 60.0)
		for w_cand: Dictionary in fx.dstate.get("wrecks", []):
			if String(w_cand.get("id", "")) == "T_lc":
				wr_lc = w_cand
				break
		if not wr_lc.is_empty():
			break
	var job_lc: Dictionary = s_lc.get_meta("cut_job", {})
	var plan_lc: Dictionary = job_lc.get("plan", {})
	var pcs_lc: Array = job_lc.get("out", []) if job_lc.get("out") is Array else []
	var brs_lc: Array = plan_lc.get("breaks", [])
	_check(not wr_lc.is_empty() and (wr_lc.get("nodes", []) as Array).size() == 2 and (wr_lc.get("frags", []) as Array).size() >= 4,
		"Real fx.death(cut) after arrival precompute breaks into 2 torn halves and throws fragments (nodes=%d frags=%d)" % [
			(wr_lc.get("nodes", []) as Array).size(), (wr_lc.get("frags", []) as Array).size()])
	_check(not (plan_lc.get("bite", {}) as Dictionary).is_empty() and int(plan_lc.get("n_frag", -1)) >= 4 and pcs_lc.size() >= 6,
		"Real fx.death(cut) recut keeps the bite and its fragments (n_frag=%d pcs=%d)" % [int(plan_lc.get("n_frag", -1)), pcs_lc.size()])
	_check(brs_lc.size() == 1 and _torn_lance(brs_lc[0], float(s_lc.hull.L)),
		"Real fx.death(cut) tears out of the straight collar with real teeth and a small kink")
	fx.remove_ship("T_lc")
	h_lc.free()

	# Issue 4382: a foreseen lance kill that never comes gives the frigate its finished cut back, with no new worker. One that
	# does come still never breaks on that cut. A blast that comes instead does, as if no lance had been foreseen.
	for fate: String in ["lives", "lance", "blast"]:
		var h_exp := ROOT.hold(world, _build_frigate_slab_scene("mer_h7_exp", 0.00631), -1.0, 1.0)
		h_exp.position = Vector3(0.0, 0.0, 30.0)
		fx.add_ship("T_exp", h_exp, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
		var s_exp = fx.ship("T_exp")
		var own := _wait_precompute(fx, s_exp)
		fx.finish_death_pieces_now(s_exp, own)
		fx.prestart_lethal_cut("T_exp", "cut", s_exp.hull.c + Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, -1.0))
		var foreseen: Dictionary = s_exp.get_meta("cut_job", {})
		_check(own.get("built", false) and foreseen.get("lance_cut", false) and not is_same(foreseen, own), "setup: the shot starts the frigate's own lance cut")
		if fate == "blast":
			fx.death("T_exp", "blast")
			_check(is_same(s_exp.get_meta("cut_job", {}), own) and own.get("built", false) and not s_exp.has_meta("cut_task") and not s_exp.has_meta("lance_line"),
				"a Meridian Frigate a blast kills instead breaks on its own finished cut")
		elif fate == "lance":
			fx.death("T_exp", "cut")
			var kept: Array = s_exp.get_meta_list().filter(func(key: StringName) -> bool: return is_same(s_exp.get_meta(key, null), own))
			_check(is_same(s_exp.get_meta("cut_job", {}), foreseen) and kept.is_empty(), "a Meridian Frigate killed by that lance keeps no blast cut to break on (%s)" % str(kept))
		else:
			s_exp.set_meta("lethal_precut_at", fx.now - DEATH.LETHAL_PRECUT_S)
			DEATH._update_lethal(fx)
			_check(is_same(s_exp.get_meta("cut_job", {}), own) and own.get("built", false) and not s_exp.has_meta("cut_task") and not s_exp.has_meta("lance_line"),
				"a Meridian Frigate that lives has its finished cut back and starts no new one")
		fx.remove_ship("T_exp")
		h_exp.free()

	# Cold real lance kill (no prior precompute job) keeps the bite and throws fragments too.
	var h_cold := ROOT.hold(world, _build_frigate_slab_scene("mer_h7_cold", 0.00631), -1.0, 1.0)
	h_cold.position = Vector3(0.0, 0.0, 40.0)
	fx.add_ship("T_lc_cold", h_cold, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	var s_cold = fx.ship("T_lc_cold")
	DEATH.cut_serial = true
	fx.death("T_lc_cold", "cut")
	var wr_cold: Dictionary = {}
	for _step_cold: int in 140:
		if s_cold.has_meta("cut_task"):
			OS.delay_msec(10)
		fx.step(1.0 / 60.0)
		for w_cand: Dictionary in fx.dstate.get("wrecks", []):
			if String(w_cand.get("id", "")) == "T_lc_cold":
				wr_cold = w_cand
				break
		if not wr_cold.is_empty():
			break
	var job_cold: Dictionary = s_cold.get_meta("cut_job", {})
	var plan_cold: Dictionary = job_cold.get("plan", {})
	_check(s_cold.has_meta("lance_line") and not (plan_cold.get("bite", {}) as Dictionary).is_empty() and int(plan_cold.get("n_frag", -1)) >= 4,
		"Cold real fx.death(cut) on Meridian Frigate sets lance_line and keeps the bite and its fragments (n_frag=%d)" % int(plan_cold.get("n_frag", -1)))
	_check(not wr_cold.is_empty() and (wr_cold.get("nodes", []) as Array).size() == 2 and (wr_cold.get("frags", []) as Array).size() >= 4,
		"Cold real fx.death(cut) produces 2 torn halves and thrown frags (nodes=%d frags=%d)" % [
			(wr_cold.get("nodes", []) as Array).size(), (wr_cold.get("frags", []) as Array).size()])
	fx.remove_ship("T_lc_cold")
	h_cold.free()

	# Defensive guard 1: missing death_timeline metadata never logs a Godot get_meta ERROR and still throws frags cleanly.
	var h_notl := ROOT.hold(world, _build_frigate_slab_scene("mer_h7_notl", 0.00631), -1.0, 1.0)
	h_notl.position = Vector3(0.0, 0.0, 60.0)
	fx.add_ship("T_notl", h_notl, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	var s_notl = fx.ship("T_notl")
	var job_notl := _wait_precompute(fx, s_notl)
	fx.finish_death_pieces_now(s_notl, job_notl)
	if s_notl.has_meta("death_timeline"):
		s_notl.remove_meta("death_timeline")
	DEATH._break_up(fx, s_notl, "blast", Color.WHITE, job_notl)
	var wr_notl: Dictionary = {}
	for w_cand: Dictionary in fx.dstate.get("wrecks", []):
		if String(w_cand.get("id", "")) == "T_notl":
			wr_notl = w_cand
			break
	_check(not wr_notl.is_empty() and (wr_notl.get("nodes", []) as Array).size() == 2 and (wr_notl.get("frags", []) as Array).size() >= 4,
		"Breakup without death_timeline meta throws small-bay frags cleanly (nodes=%d frags=%d)" % [
			(wr_notl.get("nodes", []) as Array).size(), (wr_notl.get("frags", []) as Array).size()])
	fx.remove_ship("T_notl")
	h_notl.free()

	# Defensive guard 2: undersized meshes array never triggers out-of-bounds indexing in _break_up_inner.
	var h_short := ROOT.hold(world, _build_frigate_slab_scene("mer_h7_short", 0.00631), -1.0, 1.0)
	h_short.position = Vector3(0.0, 0.0, 80.0)
	fx.add_ship("T_short", h_short, {"faction": "meridian", "cls": "Frigate", "size": 1.0, "cut_on_arrival": false})
	var s_short = fx.ship("T_short")
	var job_short := _wait_precompute(fx, s_short)
	fx.finish_death_pieces_now(s_short, job_short)
	var truncated_job := job_short.duplicate()
	truncated_job["meshes"] = (job_short["meshes"] as Array).slice(0, 1)
	DEATH._break_up(fx, s_short, "blast", Color.WHITE, truncated_job)
	var wr_short: Dictionary = {}
	for w_cand: Dictionary in fx.dstate.get("wrecks", []):
		if String(w_cand.get("id", "")) == "T_short":
			wr_short = w_cand
			break
	_check(not wr_short.is_empty() and (wr_short.get("nodes", []) as Array).size() == 1 and (wr_short.get("frags", []) as Array).is_empty(),
		"Breakup with undersized meshes array skips missing entries safely (nodes=%d frags=%d)" % [
			(wr_short.get("nodes", []) as Array).size(), (wr_short.get("frags", []) as Array).size()])
	fx.remove_ship("T_short")
	h_short.free()

	DEATH.cut_serial = prev_serial
	print("MERIDIAN_4103 frigate rimX=%.4fL petals=%d thick_tris=%d dorsal_rooms=%d/25 ext=%d/%d frags=%d/%d lance_recut_frags=%d lance_cold_frags=%d par_diff=%.6f" % [
		rim_span_l, petal_verts, thick_petal_tris, dorsal_rooms, ext_ok, ext_tot, frags_moved, frags_spawned,
		(wr_lc.get("frags", []) as Array).size(), (wr_cold.get("frags", []) as Array).size(), sum_diff])
	fx.release()
	world.queue_free()


static func _build_destroyer_stepped_scene(tag: String, skin_ratio := 0.01263) -> Node3D:
	# Models Meridian Destroyer H8_23: stepped narrow aft/mid body (-7.5..+2.0, y in [-1.0..0.72], |z|<=1.54)
	# meeting wider forward block (+2.0..+7.5, y in [-1.22..1.28], |z|<=2.64), L=15.0, straight 7-point
	# transverse collar seams with minimal wobble (~0.015L), buried internal end-caps at the stepped waist,
	# and hollow interior rooms spanning both modules.
	var root_n := Node3D.new()
	root_n.name = tag
	_add_core_hp(root_n)
	var h_vs := PackedVector3Array()
	var h_n := PackedVector3Array()
	var h_uv := PackedVector2Array()
	var h_ix := PackedInt32Array()
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -7.5, 1.98, -1.0, 0.72, -1.54, 1.54, 16, 6, 8, true, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, 1.98, 2.38, -1.0, 0.72, -1.54, 1.54, 2, 6, 8, false, false, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, 2.38, 7.5, -1.22, 1.28, -2.64, 2.64, 10, 8, 12, true, true, false)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.mesh = _make_array_mesh(h_vs, h_n, h_uv, h_ix, _mat(tag + "_hull", Color(0.28, 0.30, 0.35)))
	root_n.add_child(hull_mi)

	var l_vs := PackedVector3Array()
	var l_n := PackedVector3Array()
	var l_uv := PackedVector2Array()
	var l_ix := PackedInt32Array()
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -7.25, 1.90, -0.84, 0.56, -1.38, 1.38, 12, 4, 6, true, true, true)
	_append_box_grid(l_vs, l_n, l_uv, l_ix, 2.48, 7.25, -1.06, 1.12, -2.48, 2.48, 8, 6, 10, true, true, true)
	var lin_mi := MeshInstance3D.new()
	lin_mi.name = "inside_skin"
	lin_mi.mesh = _make_array_mesh(l_vs, l_n, l_uv, l_ix, _mat(tag + "_inside_skin", Color(0.14, 0.16, 0.20)))
	root_n.add_child(lin_mi)

	var r_vs := PackedVector3Array()
	var r_n := PackedVector3Array()
	var r_uv := PackedVector2Array()
	var r_ix := PackedInt32Array()
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -6.5, 1.75, -0.58, -0.46, -1.22, 1.22, 14, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -6.5, 1.75, 0.10, 0.24, -1.22, 1.22, 14, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 1.25, 1.42, -0.68, 0.36, -1.16, 1.16, 1, 4, 4)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 2.60, 6.60, -0.68, -0.56, -2.20, 2.20, 8, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 2.60, 6.60, 0.28, 0.42, -2.20, 2.20, 8, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, 3.45, 3.60, -0.82, 0.82, -2.12, 2.12, 1, 4, 6)
	var rm_mi := MeshInstance3D.new()
	rm_mi.name = "rooms"
	rm_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat(tag + "_inside_1", Color(0.32, 0.38, 0.44), true))
	root_n.add_child(rm_mi)

	var contract := {
		"version": 1,
		"interior_kit": 3,
		"wreck_skin_ratio": skin_ratio,
		"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
		"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
		"seams": [
			{"p": [-2.89, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[-2.89, -1.52], [-2.95, -1.0], [-2.82, -0.4], [-2.89, 0.0], [-2.80, 0.4], [-2.96, 1.0], [-2.89, 1.52]]},
			{"p": [2.36, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[2.36, -2.60], [2.42, -1.6], [2.29, -0.6], [2.36, 0.0], [2.28, 0.6], [2.43, 1.6], [2.36, 2.60]]},
		],
	}
	root_n.set_meta("voidsworn_destruct", contract)
	HULL.separate_imported_rooms(root_n)
	return root_n


static func _build_destroyer_reversed_step_scene(tag: String, skin_ratio := 0.01263) -> Node3D:
	# Reversed stepped destroyer model: wide aft (-7.5..-2.38, y in [-1.22..1.28], |z|<=2.64) meeting
	# narrow fore (-1.98..+7.5, y in [-1.0..0.72], |z|<=1.54) across seam at x=-2.36 (L=15.0).
	# Exterior wide-aft step shoulders sit at x=-2.38, |z| in [1.54..2.64], facing +x.
	var root_n := Node3D.new()
	root_n.name = tag
	_add_core_hp(root_n)
	var h_vs := PackedVector3Array()
	var h_n := PackedVector3Array()
	var h_uv := PackedVector2Array()
	var h_ix := PackedInt32Array()
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -7.5, -2.38, -1.22, 1.28, -2.64, 2.64, 10, 8, 12, true, true, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -2.38, -1.98, -1.0, 0.72, -1.54, 1.54, 2, 6, 8, false, false, false)
	_append_box_grid(h_vs, h_n, h_uv, h_ix, -1.98, 7.5, -1.0, 0.72, -1.54, 1.54, 16, 6, 8, true, true, false)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.mesh = _make_array_mesh(h_vs, h_n, h_uv, h_ix, _mat(tag + "_hull", Color(0.28, 0.30, 0.35)))
	root_n.add_child(hull_mi)

	var l_vs := PackedVector3Array()
	var l_n := PackedVector3Array()
	var l_uv := PackedVector2Array()
	var l_ix := PackedInt32Array()
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -7.25, -2.48, -1.06, 1.12, -2.48, 2.48, 8, 6, 10, true, true, true)
	_append_box_grid(l_vs, l_n, l_uv, l_ix, -1.90, 7.25, -0.84, 0.56, -1.38, 1.38, 12, 4, 6, true, true, true)
	var lin_mi := MeshInstance3D.new()
	lin_mi.name = "inside_skin"
	lin_mi.mesh = _make_array_mesh(l_vs, l_n, l_uv, l_ix, _mat(tag + "_inside_skin", Color(0.14, 0.16, 0.20)))
	root_n.add_child(lin_mi)

	var r_vs := PackedVector3Array()
	var r_n := PackedVector3Array()
	var r_uv := PackedVector2Array()
	var r_ix := PackedInt32Array()
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -6.60, -2.60, -0.68, -0.56, -2.20, 2.20, 8, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -6.60, -2.60, 0.28, 0.42, -2.20, 2.20, 8, 1, 8)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -3.60, -3.45, -0.82, 0.82, -2.12, 2.12, 1, 4, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -1.75, 6.50, -0.58, -0.46, -1.22, 1.22, 14, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -1.75, 6.50, 0.10, 0.24, -1.22, 1.22, 14, 1, 6)
	_append_box_grid(r_vs, r_n, r_uv, r_ix, -1.42, -1.25, -0.68, 0.36, -1.16, 1.16, 1, 4, 4)
	var rm_mi := MeshInstance3D.new()
	rm_mi.name = "rooms"
	rm_mi.mesh = _make_array_mesh(r_vs, r_n, r_uv, r_ix, _mat(tag + "_inside_1", Color(0.32, 0.38, 0.44), true))
	root_n.add_child(rm_mi)

	var contract := {
		"version": 1,
		"interior_kit": 3,
		"wreck_skin_ratio": skin_ratio,
		"interior_materials": [tag + "_inside_skin", tag + "_inside_1"],
		"interior_roles": {tag + "_inside_skin": "wall", tag + "_inside_1": "deck"},
		"seams": [
			{"p": [-2.36, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[-2.36, -2.60], [-2.42, -1.6], [-2.29, -0.6], [-2.36, 0.0], [-2.28, 0.6], [-2.43, 1.6], [-2.36, 2.60]]},
			{"p": [2.89, 0.0, 0.0], "n": [1.0, 0.0, 0.0],
				"path": [[2.89, -1.52], [2.95, -1.0], [2.82, -0.4], [2.89, 0.0], [2.80, 0.4], [2.96, 1.0], [2.89, 1.52]]},
		],
	}
	root_n.set_meta("voidsworn_destruct", contract)
	HULL.separate_imported_rooms(root_n)
	return root_n


func _test_meridian_destroyer_open_bay_tear() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true
	var prev_serial := DEATH.cut_serial

	# A. Blast cut on stepped-waist Meridian Destroyer (H8_23 model, death_tier="destroyer").
	var h_dd := ROOT.hold(world, _build_destroyer_stepped_scene("mer_h8", 0.01263), -1.0, 1.0)
	fx.add_ship("H8_blast", h_dd, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_dd = fx.ship("H8_blast")
	_check(s_dd.death_tier == "destroyer" and not s_dd.death_big and DEATH._small_open_bay(s_dd),
		"Meridian Destroyer enters open-bay tear with death_tier=destroyer and death_big=false")

	DEATH.cut_serial = true
	var job_ser := _wait_precompute(fx, s_dd, "blast")
	var plan_d: Dictionary = job_ser.get("plan", {})
	var brs_d: Array = plan_d.get("breaks", [])
	var pcs_d: Array = job_ser.get("out", []) if job_ser.get("out") is Array else []
	_check(brs_d.size() == 1 and not (brs_d[0] as Dictionary).has("path") and bool((brs_d[0] as Dictionary).get("skew_end_cap", false)),
		"Meridian Destroyer breaks out of straight collar path into skewed jagged tear")
	_check(not (plan_d.get("bite", {}) as Dictionary).is_empty() and int(plan_d.get("n_frag", 0)) >= 4 and pcs_d.size() >= 6,
		"Meridian Destroyer builds dorsal-flank blast bite and thrown fragments (n_frag=%d pcs=%d)" % [int(plan_d.get("n_frag", 0)), pcs_d.size()])

	var rim_lo := INF
	var rim_hi := -INF
	var petal_verts := 0
	var thick_petal_tris := 0
	for pi: int in mini(2, pcs_d.size()):
		var pc_i: Dictionary = pcs_d[pi]
		if pc_i.has("cap"):
			var cvs: PackedVector3Array = pc_i["cap"][Mesh.ARRAY_VERTEX]
			var ccs: PackedColorArray = pc_i["cap"][Mesh.ARRAY_COLOR]
			for ci: int in cvs.size():
				if ccs[ci].g > 0.9:
					rim_lo = minf(rim_lo, cvs[ci].x)
					rim_hi = maxf(rim_hi, cvs[ci].x)
				elif absf(ccs[ci].g - 0.30) < 0.05:
					petal_verts += 1
			for ti: int in range(0, cvs.size() - 2, 3):
				if absf(ccs[ti].g - 0.30) < 0.02 and absf(ccs[ti + 1].g - 0.30) < 0.02 and absf(ccs[ti + 2].g - 0.30) < 0.02:
					thick_petal_tris += 1
	var rim_span_l: float = (rim_hi - rim_lo) / maxf(float(s_dd.hull.L), 0.1) if rim_lo < rim_hi else 0.0
	_check(rim_span_l >= 0.12, "Meridian Destroyer forged lip spans wide jagged tear (rimX=%.4fL)" % rim_span_l)
	_check(petal_verts > 0 and thick_petal_tris >= 40,
		"Meridian Destroyer generates visible thick torn petals (verts=%d petal_tris=%d)" % [petal_verts, thick_petal_tris])

	var big_pc: Dictionary = pcs_d[1] if int((pcs_d[1] as Dictionary).get("n", 0)) >= int((pcs_d[0] as Dictionary).get("n", 0)) else pcs_d[0]
	var big_tgs := _piece_tgs(big_pc)
	var bc_d: Vector3 = plan_d["bite"]["c"]
	var rx_d: float = float(plan_d["bite"]["rx"])
	var dorsal_rooms := 0
	for ix: int in 5:
		var rx_p := lerpf(bc_d.x - rx_d * 0.65, bc_d.x + rx_d * 0.65, float(ix) / 4.0)
		for iz: int in 5:
			var rz_p := lerpf(bc_d.z * 0.15, bc_d.z * 0.85, float(iz) / 4.0)
			if _raycast_kind(big_tgs, Vector3(rx_p, 4.0, rz_p), Vector3.DOWN) == "room":
				dorsal_rooms += 1
	_check(dorsal_rooms >= 3, "Meridian Destroyer dorsal bite exposes interior rooms from above (hits=%d/25)" % dorsal_rooms)

	# Verify actual death attaches scorch/heat mats to all main pieces and throws fragments even on ARCH_ROLL.
	s_dd.set_meta("death_arch_force", 2)
	fx.finish_death_pieces_now(s_dd, job_ser)
	fx.death("H8_blast", "blast")
	var wr_d: Dictionary = {}
	var frags_spawned := 0
	var frags_moved := 0
	var f0 := {}
	for step_i: int in 140:
		fx.step(1.0 / 60.0)
		if wr_d.is_empty():
			for w_cand: Dictionary in fx.dstate.get("wrecks", []):
				if String(w_cand.get("id", "")) == "H8_blast":
					wr_d = w_cand
					break
		if not wr_d.is_empty():
			var frs: Array = wr_d.get("frags", [])
			if frags_spawned == 0 and not frs.is_empty():
				frags_spawned = frs.size()
				for nd_f: Node3D in frs:
					f0[nd_f] = nd_f.global_position
			elif step_i == 139:
				for nd_f: Node3D in frs:
					if is_instance_valid(nd_f) and f0.has(nd_f) and nd_f.global_position.distance_to(f0[nd_f]) > 0.15:
						frags_moved += 1
	var dd_nodes: int = (wr_d.get("nodes", []) as Array).size()
	var dd_mats: int = (wr_d.get("mats", []) as Array).size()
	var dd_scorch: int = (wr_d.get("scorch_mats", []) as Array).size()
	_check(dd_nodes == 2 and frags_spawned >= 4 and frags_moved >= 4,
		"Meridian Destroyer ARCH_ROLL death spawns 2 main nodes and throws fragments (nodes=%d spawned=%d moved=%d)" % [dd_nodes, frags_spawned, frags_moved])
	_check(dd_mats >= 2 and dd_scorch >= 2,
		"Meridian Destroyer binds heat and scorch mats to all main pieces (mats=%d scorch=%d)" % [dd_mats, dd_scorch])
	var sig_ser := _pieces_signature(pcs_d)
	fx.remove_ship("H8_blast")
	h_dd.free()

	# B. Worker-parallel determinism parity on Meridian Destroyer.
	var h_par := ROOT.hold(world, _build_destroyer_stepped_scene("mer_h8", 0.01263), -1.0, 1.0)
	fx.add_ship("H8_blast", h_par, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	DEATH.cut_serial = false
	var job_par := _wait_precompute(fx, fx.ship("H8_blast"), "blast")
	var sig_par := _pieces_signature(job_par.get("out", []) if job_par.get("out") is Array else [])
	var sum_diff: float = ((sig_ser["sum"] as Vector3) - (sig_par["sum"] as Vector3)).length()
	_check(sig_ser["pieces"] == sig_par["pieces"] and sig_ser["surfs"] == sig_par["surfs"]
		and sig_ser["verts"] == sig_par["verts"] and sig_ser["tris"] == sig_par["tris"]
		and sig_ser["cap"] == sig_par["cap"] and sum_diff < 1e-4,
		"Meridian Destroyer serial vs worker-parallel matches deterministically (diff=%.6f)" % sum_diff)
	fx.remove_ship("H8_blast")
	h_par.free()

	# C. Stepped waist seam (x=+2.36) skewed blast cut still breaches buried end-caps cleanly on both pieces.
	var h_w := ROOT.hold(world, _build_destroyer_stepped_scene("mer_h8_waist", 0.01263), -1.0, 1.0)
	h_w.position = Vector3(0.0, 0.0, 20.0)
	fx.add_ship("H8_waist", h_w, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_w = fx.ship("H8_waist")
	s_w.set_meta("last_hit", [Vector3(2.36, 0.0, 1.5), Vector3.FORWARD, fx.now])
	var job_w := _wait_precompute(fx, s_w, "blast")
	var pcs_w: Array = job_w.get("out", []) if job_w.get("out") is Array else []
	var aft_w := _piece_tgs(pcs_w[0])
	var fore_w := _piece_tgs(pcs_w[1])
	var waist_aft_rm := 0
	var waist_fore_rm := 0
	for iy: int in 5:
		var ry_w := lerpf(-0.45, 0.25, float(iy) / 4.0)
		for iz: int in 5:
			var rz_w := lerpf(-0.90, 0.90, float(iz) / 4.0)
			if _raycast_kind(aft_w, Vector3(4.5, ry_w, rz_w), Vector3.LEFT) == "room":
				waist_aft_rm += 1
			if _raycast_kind(fore_w, Vector3(0.2, ry_w, rz_w), Vector3.RIGHT) == "room":
				waist_fore_rm += 1
	_check(waist_aft_rm >= 18 and waist_fore_rm >= 18,
		"Meridian Destroyer skewed stepped-waist cut breaches buried end-caps on both pieces (aft=%d/25 fore=%d/25)" % [waist_aft_rm, waist_fore_rm])
	fx.remove_ship("H8_waist")
	h_w.free()

	# C2. Multi-seed blast shoulder preservation across skewed stepped-waist kills (wide-fore/narrow-aft).
	# Verifies exterior step shoulders at x=2.38, |z| in [1.9, 2.4] stay 100% intact hull (never deleted by
	# _breach_internal_end_caps when the diagonal tear crosses past seam_x), while buried narrow waist caps open >= 20/25.
	var multi_waist_tested := 0
	var multi_sh_missing := 0
	var multi_nb_leaks := 0
	var multi_aft_min := 25
	var multi_fore_min := 25
	for sid_m: String in ["H8_0", "H8_6", "H8_7", "H8_13", "H8_14", "H8_16", "H8_22", "H8_24", "H8_31", "H8_39", "11", "20"]:
		var h_m := ROOT.hold(world, _build_destroyer_stepped_scene("mer_ms_" + sid_m, 0.01263), -1.0, 1.0)
		fx.add_ship(sid_m, h_m, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
		var job_m := _wait_precompute(fx, fx.ship(sid_m), "blast")
		var plan_m: Dictionary = job_m.get("plan", {})
		var brs_m: Array = plan_m.get("breaks", [])
		var br_m: Dictionary = brs_m[0] if not brs_m.is_empty() else {}
		if float(br_m.get("seam_x", 0.0)) > 0.0:
			multi_waist_tested += 1
			var pcs_m: Array = job_m.get("out", []) if job_m.get("out") is Array else []
			var all_m: Array = []
			for pc_m: Dictionary in pcs_m:
				all_m.append_array(_piece_tgs(pc_m))
			var bc_m: Vector3 = (plan_m.get("bite", {}) as Dictionary).get("c", Vector3.ZERO)
			for ry_m: float in [-0.75, 0.0, 0.75]:
				for rz_m: float in [-2.4, -1.9, 1.9, 2.4]:
					if not _has_hull_at_x(all_m, Vector3(0.2, ry_m, rz_m), Vector3.RIGHT, 2.38, 0.06):
						multi_sh_missing += 1
					if ry_m == 0.0 and rz_m * bc_m.z < 0.0:
						var nb_hit := _raycast_hit(all_m, Vector3(0.2, ry_m, rz_m), Vector3.RIGHT)
						if String(nb_hit["kind"]) != "hull" or absf((nb_hit["p"] as Vector3).x - 2.38) > 0.06:
							multi_nb_leaks += 1
			var aft_m := _piece_tgs(pcs_m[0])
			var fore_m := _piece_tgs(pcs_m[1])
			var am_open := 0
			var fm_open := 0
			for iy_m: int in 5:
				var rym := lerpf(-0.45, 0.25, float(iy_m) / 4.0)
				for iz_m: int in 5:
					var rzm := lerpf(-0.90, 0.90, float(iz_m) / 4.0)
					var ha := _raycast_hit(aft_m, Vector3(4.5, rym, rzm), Vector3.LEFT)
					var hf := _raycast_hit(fore_m, Vector3(0.2, rym, rzm), Vector3.RIGHT)
					if String(ha["kind"]) == "room" or (String(ha["kind"]) == "liner" and (ha["p"] as Vector3).x < 1.4):
						am_open += 1
					if String(hf["kind"]) == "room" or (String(hf["kind"]) == "liner" and (hf["p"] as Vector3).x > 3.0):
						fm_open += 1
			multi_aft_min = mini(multi_aft_min, am_open)
			multi_fore_min = mini(multi_fore_min, fm_open)
		fx.remove_ship(sid_m)
		h_m.free()
	_check(multi_waist_tested >= 10,
		"multi-seed stepped blast test exercised >= 10 waist-seam kills (got %d)" % multi_waist_tested)
	_check(multi_sh_missing == 0 and multi_nb_leaks == 0,
		"multi-seed blast exterior step shoulders stay 100%% intact hull (missing=%d non_bite_leaks=%d across %d waist kills)" % [
			multi_sh_missing, multi_nb_leaks, multi_waist_tested])
	_check(multi_aft_min >= 20 and multi_fore_min >= 20,
		"multi-seed blast narrow-waist buried end-caps open >= 20/25 (min aft=%d/25 fore=%d/25)" % [multi_aft_min, multi_fore_min])

	# C3. Reversed stepped geometry (wide-aft/narrow-fore) skewed blast kills keep exterior aft shoulders 100% intact
	# while opening buried narrow-waist internal end-caps >= 20/25.
	var rev_tested := 0
	var rev_sh_missing := 0
	var rev_aft_min := 25
	var rev_fore_min := 25
	for sid_r: String in ["REV_10", "REV_23", "REV_26", "REV_28", "REV_29", "REV_31"]:
		var h_r := ROOT.hold(world, _build_destroyer_reversed_step_scene("mer_rev_" + sid_r, 0.01263), -1.0, 1.0)
		fx.add_ship(sid_r, h_r, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
		var job_r := _wait_precompute(fx, fx.ship(sid_r), "blast")
		var plan_r: Dictionary = job_r.get("plan", {})
		var brs_r: Array = plan_r.get("breaks", [])
		var br_r: Dictionary = brs_r[0] if not brs_r.is_empty() else {}
		if float(br_r.get("seam_x", 0.0)) < 0.0:
			rev_tested += 1
			var pcs_r: Array = job_r.get("out", []) if job_r.get("out") is Array else []
			var all_r: Array = []
			for pc_r: Dictionary in pcs_r:
				all_r.append_array(_piece_tgs(pc_r))
			for ry_r: float in [-0.75, 0.0, 0.75]:
				for rz_r: float in [-2.4, -1.9, 1.9, 2.4]:
					if not _has_hull_at_x(all_r, Vector3(-0.2, ry_r, rz_r), Vector3.LEFT, -2.38, 0.06):
						rev_sh_missing += 1
			var aft_r := _piece_tgs(pcs_r[0])
			var fore_r := _piece_tgs(pcs_r[1])
			var ar_open := 0
			var fr_open := 0
			for iy_r: int in 5:
				var ryr := lerpf(-0.45, 0.25, float(iy_r) / 4.0)
				for iz_r: int in 5:
					var rzr := lerpf(-0.90, 0.90, float(iz_r) / 4.0)
					var har := _raycast_hit(aft_r, Vector3(-0.2, ryr, rzr), Vector3.LEFT)
					var hfr := _raycast_hit(fore_r, Vector3(-4.5, ryr, rzr), Vector3.RIGHT)
					if String(har["kind"]) == "room" or (String(har["kind"]) == "liner" and (har["p"] as Vector3).x < -3.0):
						ar_open += 1
					if String(hfr["kind"]) == "room" or (String(hfr["kind"]) == "liner" and (hfr["p"] as Vector3).x > -1.4):
						fr_open += 1
			rev_aft_min = mini(rev_aft_min, ar_open)
			rev_fore_min = mini(rev_fore_min, fr_open)
		fx.remove_ship(sid_r)
		h_r.free()
	_check(rev_tested >= 6,
		"reversed-step blast test exercised >= 6 step-seam kills (got %d)" % rev_tested)
	_check(rev_sh_missing == 0,
		"reversed-step wide-aft exterior shoulders stay 100%% intact hull (missing=%d across %d kills)" % [rev_sh_missing, rev_tested])
	_check(rev_aft_min >= 20 and rev_fore_min >= 20,
		"reversed-step narrow-waist buried end-caps open >= 20/25 (min aft=%d/25 fore=%d/25)" % [rev_aft_min, rev_fore_min])

	# C4. Exact V-kink crease Z coordinate (at.z + zk * side.z) hits d.dot(side) == zk on _end_cap_break_x at 15 deg yaw, zk=1.0.
	var ck_n := Vector3(cos(deg_to_rad(15.0)), 0.0, sin(deg_to_rad(15.0)))
	var ck_side := Vector3(-ck_n.z, 0.0, ck_n.x)
	var ck_z: float = 0.15 + 1.0 * ck_side.z
	var ck_d := Vector3(DEATH._end_cap_break_x({"skew_end_cap": true, "at": Vector3(2.36, 0.0, 0.15), "n": ck_n, "side": ck_side, "k": 0.35, "zk": 1.0}, ck_z, 2.36), 0.0, ck_z) - Vector3(2.36, 0.0, 0.15)
	_check(absf(ck_z - (Vector3(2.36, 0.0, 0.15) + 1.0 * ck_side).z) < 1e-6 and absf(ck_d.dot(ck_side) - 1.0) < 1e-5 and absf(ck_d.dot(ck_n)) < 1e-5,
		"V-kink crease Z hits d.dot(side)==zk within 1e-5 at 15 deg yaw (dot=%.6f)" % ck_d.dot(ck_side))

	# D. Real warm lance recut (fx.death("H8_cut_recut", "cut")) after finished bitten arrival precompute.
	var h_lc := ROOT.hold(world, _build_destroyer_stepped_scene("mer_h8_lc", 0.01263), -1.0, 1.0)
	h_lc.position = Vector3(0.0, 0.0, 40.0)
	fx.add_ship("H8_cut_recut", h_lc, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_lc = fx.ship("H8_cut_recut")
	DEATH.cut_serial = false
	var pre_lc := _wait_precompute(fx, s_lc, "blast")
	fx.finish_death_pieces_now(s_lc, pre_lc)
	_check(not (pre_lc["plan"]["bite"] as Dictionary).is_empty() and int(pre_lc["plan"]["n_frag"]) >= 4,
		"Meridian Destroyer arrival precompute carries dorsal bite before lance recut (n_frag=%d)" % int(pre_lc["plan"]["n_frag"]))
	fx.death("H8_cut_recut", "cut")
	_check(s_lc.has_meta("lance_line") and not s_lc.has_meta("cut_prev"),
		"Real fx.death(cut) on Meridian Destroyer runs _lance_recut and clears blast cut_prev")
	var wr_lc: Dictionary = {}
	for _step_lc: int in 240:
		if s_lc.has_meta("cut_task"):
			OS.delay_msec(10)
		fx.step(1.0 / 60.0)
		for w_cand: Dictionary in fx.dstate.get("wrecks", []):
			if String(w_cand.get("id", "")) == "H8_cut_recut":
				wr_lc = w_cand
				break
		if not wr_lc.is_empty():
			break
	var job_lc: Dictionary = s_lc.get_meta("cut_job", {})
	var plan_lc: Dictionary = job_lc.get("plan", {})
	var pcs_lc: Array = job_lc.get("out", []) if job_lc.get("out") is Array else []
	var brs_lc: Array = plan_lc.get("breaks", [])
	_check(not wr_lc.is_empty() and (wr_lc.get("nodes", []) as Array).size() == 2 and (wr_lc.get("frags", []) as Array).size() >= 4,
		"Meridian Destroyer warm lance recut breaks into 2 torn halves and throws fragments (nodes=%d frags=%d)" % [
			(wr_lc.get("nodes", []) as Array).size(), (wr_lc.get("frags", []) as Array).size()])
	_check(not (plan_lc.get("bite", {}) as Dictionary).is_empty() and int(plan_lc.get("n_frag", -1)) >= 4 and pcs_lc.size() >= 6,
		"Meridian Destroyer warm lance recut keeps the bite and its fragments (n_frag=%d pcs=%d)" % [int(plan_lc.get("n_frag", -1)), pcs_lc.size()])
	_check(brs_lc.size() == 1 and _torn_lance(brs_lc[0], float(s_lc.hull.L)),
		"Meridian Destroyer warm lance recut tears out of the straight collar with real teeth and a small kink")
	fx.remove_ship("H8_cut_recut")
	h_lc.free()

	# E. Cold real lance kill (no prior precompute job) keeps the bite and throws fragments too.
	var h_cold := ROOT.hold(world, _build_destroyer_stepped_scene("mer_h8_cold", 0.01263), -1.0, 1.0)
	h_cold.position = Vector3(0.0, 0.0, 60.0)
	fx.add_ship("H8_cut_cold", h_cold, {"faction": "meridian", "cls": "Destroyer", "size": 1.0, "cut_on_arrival": false})
	var s_cold = fx.ship("H8_cut_cold")
	DEATH.cut_serial = true
	fx.death("H8_cut_cold", "cut")
	var wr_cold: Dictionary = {}
	for _step_cold: int in 140:
		if s_cold.has_meta("cut_task"):
			OS.delay_msec(10)
		fx.step(1.0 / 60.0)
		for w_cand: Dictionary in fx.dstate.get("wrecks", []):
			if String(w_cand.get("id", "")) == "H8_cut_cold":
				wr_cold = w_cand
				break
		if not wr_cold.is_empty():
			break
	var job_cold: Dictionary = s_cold.get_meta("cut_job", {})
	var plan_cold: Dictionary = job_cold.get("plan", {})
	_check(s_cold.has_meta("lance_line") and not s_cold.has_meta("cut_prev")
		and not (plan_cold.get("bite", {}) as Dictionary).is_empty() and int(plan_cold.get("n_frag", -1)) >= 4,
		"Cold real fx.death(cut) on Meridian Destroyer sets lance_line and keeps the bite and its fragments (n_frag=%d)" % int(plan_cold.get("n_frag", -1)))
	_check(not wr_cold.is_empty() and (wr_cold.get("nodes", []) as Array).size() == 2 and (wr_cold.get("frags", []) as Array).size() >= 4,
		"Cold real fx.death(cut) on Meridian Destroyer produces 2 torn halves and thrown frags (nodes=%d frags=%d)" % [
			(wr_cold.get("nodes", []) as Array).size(), (wr_cold.get("frags", []) as Array).size()])
	fx.remove_ship("H8_cut_cold")
	h_cold.free()

	DEATH.cut_serial = prev_serial
	print("MERIDIAN_4103 destroyer rimX=%.4fL petals=%d thick_tris=%d dorsal_rooms=%d/25 waist_open=%d/%d multi_sh=%d/%d/%d multi_open=%d/%d rev_sh=%d/%d rev_open=%d/%d mats=%d scorch=%d frags=%d/%d lance_recut_frags=%d lance_cold_frags=%d par_diff=%.6f" % [
		rim_span_l, petal_verts, thick_petal_tris, dorsal_rooms, waist_aft_rm, waist_fore_rm,
		multi_sh_missing, multi_nb_leaks, multi_waist_tested, multi_aft_min, multi_fore_min,
		rev_sh_missing, rev_tested, rev_aft_min, rev_fore_min, dd_mats, dd_scorch,
		frags_moved, frags_spawned, (wr_lc.get("frags", []) as Array).size(), (wr_cold.get("frags", []) as Array).size(), sum_diff])
	fx.release()
	world.queue_free()


# Issue 4135 (4122): the same thin-skinned slab under every other faction's name. The hull's own geometry opens it, a worker
# cuts it exactly as the main thread does, and a lance tears it in two with a bite and thrown fragments (issue 4382).
func _test_open_bay_by_geometry() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	DEATH.session_cut_off = true
	var prev_serial := DEATH.cut_serial
	var row := 0
	for spec in [["sunward", "Frigate", true, true], ["hullbreakers", "Destroyer", true, false], ["glasswrights", "Destroyer", true, false],
			["eclipse", "Frigate", true, false], ["chorus", "Frigate", false, false]]:
		var tag := "%s %s" % [spec[0], spec[1]]
		var ids: Array[String] = ["plain", "deck", "par", "lance"]
		for id in ids:
			row += 1
			var scene := _build_frigate_slab_scene("bay_%s_%s" % [spec[0], id], 0.00842)
			if id == "deck":
				var c: Dictionary = (scene.get_meta("voidsworn_destruct") as Dictionary).duplicate(true)
				(c["seams"][0] as Dictionary)["span"] = [-1.5, 1.5]
				scene.set_meta("voidsworn_destruct", c)
			var holder := ROOT.hold(world, scene, -1.0, 1.0)
			# every copy is cut at the same spot, so the two cuts can be compared point for point
			holder.position = Vector3(0.0, 0.0, 0.0 if id in ["plain", "par"] else float(row) * 20.0)
			if id != "par":
				fx.add_ship("B" if id == "plain" else id, holder, {"faction": spec[0], "cls": spec[1], "size": 1.0, "cut_on_arrival": false})
			holder.name = "hold_" + id
		_check(DEATH._small_open_bay(fx.ship("B")) == spec[2] and DEATH._small_open_bay(fx.ship("deck")) == spec[3],
			"%s: opens its bay by geometry (crosswise seams %s, with a lengthwise deck seam %s)" % [tag, spec[2], spec[3]])
		if not spec[2]:
			_clear_bays(fx, world, ["B", "deck", "lance"])
			continue
		DEATH.cut_serial = true
		var ser := _wait_precompute(fx, fx.ship("B"))
		var plan: Dictionary = ser.get("plan", {})
		var pcs: Array = ser.get("out", []) if ser.get("out") is Array else []
		var brs: Array = plan.get("breaks", [])
		_check(brs.size() == 1 and not (brs[0] as Dictionary).has("path") and not (plan.get("bite", {}) as Dictionary).is_empty()
			and int(plan.get("n_frag", 0)) >= 4 and pcs.size() >= 6,
			"%s: tears out of its straight collar, with a blast bite and thrown fragments (n_frag=%d pcs=%d)" % [
				tag, int(plan.get("n_frag", 0)), pcs.size()])
		_check(float(ser.get("wreck_skin", 0.0)) >= float(fx.ship("B").hull.L) * (BREAKUP.SMALL_SKIN_FLOOR_L - 0.0001),
			"%s: its torn lip is at least %.3f of its length" % [tag, BREAKUP.SMALL_SKIN_FLOOR_L])
		var one := _pieces_signature(pcs)
		fx.remove_ship("B")
		(world.find_child("hold_plain", false, false) as Node).free()
		fx.add_ship("B", world.find_child("hold_par", false, false), {"faction": spec[0], "cls": spec[1], "size": 1.0, "cut_on_arrival": false})
		DEATH.cut_serial = false
		var par := _wait_precompute(fx, fx.ship("B"))
		var two := _pieces_signature(par.get("out", []) if par.get("out") is Array else [])
		var off: float = ((one["sum"] as Vector3) - (two["sum"] as Vector3)).length()
		_check(one["pieces"] == two["pieces"] and one["verts"] == two["verts"] and one["tris"] == two["tris"] and one["cap"] == two["cap"] and off < 1e-4,
			"%s: the worker's cut is the serial cut (diff=%.6f)" % [tag, off])
		var s_l = fx.ship("lance")
		DEATH.cut_serial = true
		fx.death("lance", "cut")
		var wr: Dictionary = {}
		for step: int in 200:
			if s_l.has_meta("cut_task"): OS.delay_msec(10)
			fx.step(1.0 / 60.0)
			for cand: Dictionary in fx.dstate.get("wrecks", []):
				if String(cand.get("id", "")) == "lance": wr = cand
			if not wr.is_empty(): break
		var plan_l: Dictionary = (s_l.get_meta("cut_job", {}) as Dictionary).get("plan", {})
		var brs_l: Array = plan_l.get("breaks", [])
		_check(s_l.has_meta("lance_line") and not (plan_l.get("bite", {}) as Dictionary).is_empty() and int(plan_l.get("n_frag", -1)) >= 4
			and brs_l.size() == 1 and _torn_lance(brs_l[0], float(s_l.hull.L))
			and not wr.is_empty() and (wr["nodes"] as Array).size() == 2 and (wr["frags"] as Array).size() >= 4,
			"%s: a lance kill tears it in two with a bite and thrown fragments (n_frag=%d nodes=%d frags=%d)" % [tag, int(plan_l.get("n_frag", -1)),
				(wr.get("nodes", []) as Array).size(), (wr.get("frags", []) as Array).size()])
		print("MERIDIAN_4103 open bay by geometry: %s n_frag=%d pcs=%d par_diff=%.6f lance_nodes=%d" % [tag, int(plan.get("n_frag", 0)), pcs.size(), off,
			(wr.get("nodes", []) as Array).size()])
		_clear_bays(fx, world, ["B", "deck", "lance"])
	DEATH.cut_serial = prev_serial
	fx.release()
	world.queue_free()


# Issue 4382: the beam's own break is torn out of the collar (no straight seam path), with teeth at least 0.015 of the length
# and a kink no bigger than a lance's.
func _torn_lance(b: Dictionary, length: float) -> bool:
	var waves: Array = b.get("waves", [])
	return not b.has("path") and not waves.is_empty() and float(waves[0][2]) >= length * 0.015 and absf(float(b.get("k", 1.0))) <= 0.22


# Issue 4382: the tear out of a straight collar misses a gun beside it (RULEBOOK 5.17), whatever the kill. It steps aside
# first, so it stays as torn as the room allows.
func _test_collar_gun() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	for hull: Array in [["T", "Frigate"], ["dd", "Destroyer"]]:
		var holder := ROOT.hold(world, _build_frigate_slab_scene("mer_gun", 0.00631), -1.0, 1.0)
		fx.add_ship(hull[0], holder, {"faction": "meridian", "cls": hull[1], "size": 1.0, "cut_on_arrival": false})
		var s = fx.ship(hull[0])
		var L: float = s.hull.L
		var turn := deg_to_rad(34.0)
		s.set_meta("lance_line", [Vector3(2.48, 0.0, 1.84), Vector3(-sin(turn), 0.0, -cos(turn)), true])
		var gun := AABB(Vector3(2.82, -0.4, 1.3), Vector3(0.6, 0.8, 0.5))
		s.hull.machines = [{"name": "gun", "kind": "gun", "box": gun}]
		var tear: Dictionary = DEATH._cut_layout(fx, s, "cut")["plan"]["breaks"][0]
		var ends: Array[float] = []
		for q: Vector3 in [Vector3(2.832, 0.384, 1.55), Vector3(3.408, 0.384, 1.79)]:
			ends.append(DEATH.PLAN._break_f(tear, q))
		_check(ends[0] * ends[1] > 0.0 and _box_gap(tear, gun) > 0.0,
			"%s: a gun beside the collar stays on one side of a lance's tear (%.5f and %.5f)" % [hull[1], ends[0], ends[1]])
		var yaw: float = rad_to_deg(atan2((tear["n"] as Vector3).z, (tear["n"] as Vector3).x))
		_check(_torn_lance(tear, L), "%s: and it is still torn (teeth %.4f of the length, turned %.1f degrees)" % [hull[1], float(tear["waves"][0][2]) / L, yaw])
		# Guns on either side of either collar, or both, at every distance, for lances and for blasts.
		var r := RandomNumberGenerator.new()
		r.seed = 4382
		var crossed := 0
		var torn := 0
		var tears := 0
		for i in 400:
			var x: float = [-2.78, 2.48][i % 2]
			s.hull.machines = []
			for side: float in [[-1.0], [1.0], [-1.0, 1.0]][i % 3]:
				var size := Vector3(r.randf_range(0.2, 0.9), 0.8, r.randf_range(0.2, 3.4))
				var gap := r.randf_range(0.012, 0.10) * L
				s.hull.machines.append({"name": "gun", "kind": "gun", "box": AABB(Vector3(x + gap if side > 0.0 else x - gap - size.x, -0.4,
					r.randf_range(-1.8, 1.8 - size.z)), size)})
			turn = r.randf_range(-0.6, 0.6)
			s.remove_meta("lance_line")
			s.set_meta("last_hit", [Vector3(x, 0.0, 1.84), Vector3(0.0, 0.0, -1.0), fx.now])
			if i % 4 < 2:
				s.set_meta("lance_line", [Vector3(x, 0.0, 1.84), Vector3(-sin(turn), 0.0, -cos(turn)), true])
			var dice := RandomNumberGenerator.new()
			dice.seed = i
			for b: Dictionary in DEATH.fracture_plan(fx, s, dice)["breaks"]:
				tears += 1
				torn += int(float(b["waves"][0][2]) >= L * 0.012)
				for m: Dictionary in s.hull.machines:
					crossed += int(_box_gap(b, m["box"]) <= 0.0)
		_check(tears == 400 and crossed == 0, "%s: %d of 400 collars with guns beside them tear through one" % [hull[1], crossed])
		_check(torn >= 300, "%s: and %d of them keep teeth as deep as a plain joint's" % [hull[1], torn])
		fx.remove_ship(hull[0])
		holder.free()
	world.free()


# How far a tear stays from a box, on the side the box's middle is on: 0 or less where it enters.
func _box_gap(b: Dictionary, box: AABB) -> float:
	var way := signf(DEATH.PLAN._break_f(b.merged({"waves": []}, true), box.get_center()))
	var least := INF
	for x: float in [box.position.x, box.end.x]:
		for y: float in [box.position.y, box.end.y]:
			for i in 17:
				least = minf(least, way * DEATH.PLAN._break_f(b, Vector3(x, y, lerpf(box.position.z, box.end.z, i / 16.0))))
	return least


func _clear_bays(fx: FX, world: Node3D, ids: Array) -> void:
	for id: String in ids:
		fx.clear_wreck(id)
		fx.remove_ship(id)
	for holder in world.find_children("hold_*", "", false, false): holder.free()


func _run() -> void:
	_test_v2_routing_and_jagged_escort()
	_test_open_bay_by_geometry()
	_test_internal_end_cap_breach_stepped_and_canyon()
	_test_meridian_cavity_light_shader()
	_test_determinism_serial_vs_parallel()
	_test_meridian_small_open_bay_frigate_tear()
	_test_collar_gun()
	_test_meridian_destroyer_open_bay_tear()
	if failures > 0:
		print("FAIL meridian_death_4103_check failures=%d" % failures)
		quit(1)
	else:
		print("PASS meridian_death_4103_check")
		quit(0)
