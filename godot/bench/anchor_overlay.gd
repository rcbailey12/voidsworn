extends RefCounted
# Issue 2861. Diagnostic only. Mark centres are drawn without depth so the far-side anchors stay visible.
const PROBE := preload("res://tools/ci/placement_probe.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const SV := preload("res://render/ship_view.gd")
const CELL := Vector2i(640, 480)
const CAMS := [26, 60, 170]
const COLORS := {
	"contact": Color(1.0, 0.38, 0.21), "mount": Color(0.35, 1.0, 0.63),
	"engine": Color(0.34, 0.77, 1.0), "rcs": Color(0.99, 0.46, 0.92),
	"light": Color(1.0, 0.86, 0.3), "collider": Color(0.78, 0.82, 1.0, 0.45),
}


func capture(bench) -> String:
	if bench.headless:
		return "anchor overlays need a renderer"
	var out: String = str(bench.args.get("anchor-out", bench.out.path_join("anchors")))
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		return "cannot create anchor sheet directory " + out
	var rows: Array = bench.cfg.get("rows", [])
	var codes: Array = rows.map(func(row): return str(row.get("code", "")))
	if codes.size() != PROBE.PILOTS.size() or not PROBE.PILOTS.keys().all(func(code): return codes.count(code) == 1):
		return "anchor rows must name each installed pilot exactly once"
	# JSON numbers load as floats, so compare as ints.
	if (bench.cfg.get("cameras", []) as Array).map(func(c): return int(c)) != CAMS:
		return "anchor rows need cameras 26, 60 and 170"
	var canvas := CanvasLayer.new()
	bench.vp.add_child(canvas)
	var label := Label.new()
	label.add_theme_color_override("font_shadow_color", Color.BLACK)
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	canvas.add_child(label)
	for code: String in codes:
		bench._clear()
		var spec: Array = PROBE.PILOTS[code]
		var view: SV = bench._ship("P", spec[0], spec[1], Vector3.ZERO, 0, code)
		var ship = bench.fx.ship("P")
		if view == null or ship == null or not PROBE.game_sized(ship, code):
			canvas.queue_free()
			return "no game-sized installed pilot " + code
		view.set_fallback_drive(0.0)  # The held bench view does not run its usual hide-fallback update.
		var overlay := Node3D.new()
		view.add_child(overlay)
		var markers := _markers(ship, view, overlay)
		if not _collider(ship, overlay):
			canvas.queue_free()
			return "no physics outline on " + code
		var sheet := Image.create_empty(CELL.x * CAMS.size(), CELL.y, false, Image.FORMAT_RGB8)
		for i in CAMS.size():
			var radius: float = CAMS[i]
			var crop := CELL * (2 if radius == 26.0 else 1)
			bench._cam(view.global_position, radius)
			for dot: MeshInstance3D in markers.dots:
				dot.scale = Vector3.ONE * radius * 0.0038
			label.position = (Vector2(bench.vp.size - crop) * 0.5) + Vector2(18, 14)
			label.add_theme_font_size_override("font_size", 18 * (2 if radius == 26.0 else 1))
			label.text = "%s   CAMERA %d\nOrange: hits / breaches   Green: guns / bays\nBlue: engines   Pink: thrusters   Gold: light parts (%d)\nPale lines: live debris collider" % [code, int(radius), markers.lights]
			for j in 8:
				await bench._step()
			var frame: Image = bench._grab()
			if frame == null:
				canvas.queue_free()
				return "no anchor frame for %s at %d" % [code, int(radius)]
			sheet.blit_rect(bench._crop(frame, crop, CELL), Rect2i(Vector2i.ZERO, CELL), Vector2i(CELL.x * i, 0))
		var name := code + "_anchors.png"
		var saved := PICTURE.save_png(sheet, out.path_join(name), PICTURE.capture_stage(), true)
		if saved != OK:
			canvas.queue_free()
			return "could not save " + name
		bench.report.stills.append({"part": "anchors", "code": code, "file": name, "cameras": CAMS,
			"marks": markers.dots.size(), "light_marks": markers.lights})
	canvas.queue_free()
	return ""


func _material(col: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = col
	return mat


func _markers(ship, view: SV, overlay: Node3D) -> Dictionary:
	var dots: Array[MeshInstance3D] = []
	var mats := {}
	for key: String in COLORS:
		mats[key] = _material(COLORS[key])
	var sphere := SphereMesh.new()
	sphere.radial_segments = 8
	sphere.rings = 4
	for kind: String in ["gun", "bay", "breach", "rcs"]:
		for p: Dictionary in ship.hull.points.get(kind, []):
			dots.append(_dot(overlay, sphere, mats[{"gun": "mount", "bay": "mount", "breach": "contact", "rcs": "rcs"}[kind]],
				ship.to_world(p.p)))
	for nozzle: Dictionary in ship.hull.nozzles:
		dots.append(_dot(overlay, sphere, mats.engine, ship.to_world(nozzle.p)))
	for turret: Dictionary in ship.hull.turrets:
		var pivot: Node3D = turret.node
		if is_instance_valid(pivot):
			dots.append(_dot(overlay, sphere, mats.mount, pivot.global_position))
	var jets := {}
	for kind in ["retro", "aft", "side", "couple", "lift"]:
		for side in [-1.0, 1.0]:
			for aim: Array in SV.jet_aims(kind, side, view.L, view.half_w, view.half_h):
				var p: Vector3 = view.jet_point(view._jet_aim_in_view(aim[0]), aim[2])
				if p.is_finite():
					jets[p] = true
	for p: Vector3 in jets:
		dots.append(_dot(overlay, sphere, mats.rcs, view.to_global(p)))
	for section in 3:
		for dir: Vector3 in [Vector3.UP, Vector3.FORWARD, Vector3.BACK]:
			var p: Dictionary = ship.hull.hit_point(ship.hull.c + dir * ship.hull.L * 2.0, section)
			dots.append(_dot(overlay, sphere, mats.contact, ship.to_world(p.p)))
	var lights := 0
	for node: Node3D in view.find_children("*", "Node3D", true, false):
		if overlay.is_ancestor_of(node):
			continue
		var ex: Dictionary = node.get_meta("extras", {}) if node.get_meta("extras", {}) is Dictionary else {}
		var name := str(node.name).to_lower()
		if node is Light3D or ex.get("part_kind") == "lamp" or name.contains("_body_light") or name.begins_with("lamp_"):
			var pos := node.global_position
			if node is MeshInstance3D and node.mesh != null:
				pos = node.to_global(node.mesh.get_aabb().get_center())
			dots.append(_dot(overlay, sphere, mats.light, pos))
			lights += 1
	# Texture-only emission has no per-light runtime position. A count of zero does not mean an unlit ship.
	return {"dots": dots, "lights": lights}


func _dot(parent: Node3D, mesh: Mesh, mat: Material, p: Vector3) -> MeshInstance3D:
	var dot := MeshInstance3D.new()
	dot.mesh = mesh
	dot.material_override = mat
	dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(dot)
	dot.global_position = p
	return dot


func _collider(ship, parent: Node3D) -> bool:
	var body: Node3D = ship.get_meta("collider", null)
	if not is_instance_valid(body):
		return false
	var count := 0
	for shape: CollisionShape3D in body.find_children("*", "CollisionShape3D", true, false):
		if shape.shape == null:
			continue
		var lines := MeshInstance3D.new()
		lines.mesh = shape.shape.get_debug_mesh()
		lines.material_override = _material(COLORS.collider)
		lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(lines)
		lines.global_transform = shape.global_transform
		count += 1
	return count > 0
