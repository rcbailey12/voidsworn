extends RefCounted
# Issue 2861. Diagnostic only. Draw a faint x-ray marker below its bright, depth-tested pass.
const PROBE := preload("res://tools/ci/placement_probe.gd")
const WORLD_ROOT := preload("res://tools/ci/world_root.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const SV := preload("res://render/ship_view.gd")
const CELL := Vector2i(640, 300)
const CAMS := [26, 60, 170]
const PANELS := ["26 side", "26 three-quarter top", "60 side", "170 side"]
const SIZES := [26.0, 26.0, 60.0, 170.0]
const DOT_SCALE := 0.0038 * 3.0
const RED := Color(1.0, 0.25, 0.22)
const COLORS := {
	"contact": Color(1.0, 0.38, 0.21), "mount": Color(0.35, 1.0, 0.63),
	"engine": Color(0.34, 0.77, 1.0), "rcs": Color(0.99, 0.46, 0.92),
	"light": Color(1.0, 0.86, 0.3), "collider": Color(0.78, 0.82, 1.0, 0.18),
}
# Export stage 7 can join these dedicated window/lamp materials into a single mesh per ship.
# Atlas glow, weapon lenses and drive emission are not independent running-light fixtures.
const FIXTURE_MATERIALS := ["p3_window", "p3_frost", "p3_hwin", "p3_light", "chorus_light_bile"]
const MARKER_FRAGMENT := """
instance uniform vec4 ink : source_color = vec4(1.0);
instance uniform bool off_hull = false;
void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	float dot_alpha = 1.0 - smoothstep(off_hull ? 0.60 : 0.90, off_hull ? 0.68 : 1.0, r);
	float ring = off_hull ? smoothstep(0.74, 0.81, r) * (1.0 - smoothstep(0.94, 1.0, r)) : 0.0;
	ALBEDO = mix(ink.rgb, vec3(1.0, 0.035, 0.026), ring);
	ALPHA = max(dot_alpha, ring) * ink.a;
}
"""


# Private preview callers supply a roster after checking the cache against their GLB receipts.
# The public bench still requires all six installed pilots, exactly once.
func capture(bench, pilots: Dictionary = PROBE.PILOTS) -> String:
	if bench.headless:
		return "anchor overlays need a renderer"
	var out: String = str(bench.args.get("anchor-out", bench.out.path_join("anchors")))
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		return "cannot create anchor sheet directory " + out
	var rows: Array = bench.cfg.get("rows", [])
	var codes: Array = rows.map(func(row): return str(row.get("code", "")))
	if codes.size() != pilots.size() or not pilots.keys().all(func(code): return codes.count(code) == 1):
		return "anchor rows must name each requested pilot exactly once"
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
	var callouts := Callouts.new()
	canvas.add_child(callouts)
	var quad := QuadMesh.new()
	var faint := _marker_material(true)
	var bright := _marker_material(false)
	for code: String in codes:
		bench._clear()
		var spec: Array = pilots[code]
		var view: SV = bench._ship("P", spec[0], spec[1], Vector3.ZERO, 0, code)
		var ship = bench.fx.ship("P")
		if view == null or ship == null or not WORLD_ROOT.at_game_size(ship, WORLD_ROOT.game_length(code, spec[1])):
			canvas.queue_free()
			return "no game-sized pilot " + code
		view.set_fallback_drive(0.0)  # The held bench view does not run its usual hide-fallback update.
		var surface := PROBE.hull_surface(ship)
		if surface.faces.is_empty():
			canvas.queue_free()
			return "no rendered hull triangles on " + code
		var overlay := Node3D.new()
		view.add_child(overlay)
		var markers := _markers(ship, view)
		var off_hull := 0
		var lights := 0
		var outside: Array[Dictionary] = []
		var frame_xf: Transform3D = ship.xf()
		for mark: Dictionary in markers:
			var distance := PROBE.point_distance(surface, mark.p, frame_xf)
			if not is_finite(distance):
				canvas.queue_free()
				return "no finite %s distance on %s" % [mark.kind, code]
			var off := PROBE.off_hull(distance, ship.hull.L)
			off_hull += int(off)
			lights += int(mark.kind == "light")
			mark["callout"] = "%s %.3f u" % [mark.kind, distance] if off else ""
			if off:
				outside.append({"kind": mark.kind, "distance": distance, "world": [mark.p.x, mark.p.y, mark.p.z]})
			var dot := _dot(overlay, quad, faint, mark, off, 0.28)
			_dot(dot, quad, bright, mark, off, 1.0)
			mark["dot"] = dot
		if not _collider(ship, overlay):
			canvas.queue_free()
			return "no physics outline on " + code
		var summary := "%d of %d markers off the hull" % [off_hull, markers.size()]
		var sheet := Image.create_empty(CELL.x * 2, CELL.y * 2, false, Image.FORMAT_RGB8)
		var cam: Camera3D = bench.cam
		for i in PANELS.size():
			var radius: float = SIZES[i]
			bench._cam(view.global_position, radius)
			if i == 1:
				bench.cam.a += 0.42
				bench.cam.b = 0.52
				bench.cam.snap()
			var viewport_size: Vector2i = bench.vp.size
			var zoom := _crop_scale(cam, viewport_size, surface, frame_xf, markers, 2.0 if radius == 26.0 else 1.0)
			var crop := Vector2i(Vector2(CELL) * zoom)
			var origin := Vector2(Vector2i((viewport_size - crop) / 2))
			for mark: Dictionary in markers:
				var dot: MeshInstance3D = mark.dot
				var ring_room := 1.45 if mark.callout != "" else 1.0
				dot.global_basis = cam.global_basis.scaled(Vector3.ONE * radius * DOT_SCALE * ring_room)
			label.position = origin + Vector2(10, 6) * zoom
			label.add_theme_font_size_override("font_size", roundi(15.0 * zoom))
			label.text = "%s   |   CAM %s" % [code, PANELS[i]]
			if i == 0:
				label.text += "\n%s\nOrange: hits / breaches   Green: guns / bays   Blue: engines   Pink: RCS" % summary
			elif i == 1:
				var light_note := "Gold: %d exported light fixtures" % lights if lights > 0 else "Lights: no fixture positions in this export"
				label.text += "\n%s\nTexture-only glow has no fixture coordinates" % light_note
			elif i == 2:
				label.text += "\nFaint lines: live debris collider   Dim dots: behind the hull"
			else:
				label.text += "\nRed rings: outside the sweep tolerance. Distances in game units."
			callouts.position = origin
			callouts.scale = Vector2.ONE * zoom
			callouts.place(cam, markers, origin, zoom)
			for j in 8:
				await bench._step()
			var frame: Image = bench._grab()
			if frame == null:
				canvas.queue_free()
				return "no anchor frame for %s at %d" % [code, int(radius)]
			var panel_origin := Vector2i((i % 2) * CELL.x, (i / 2) * CELL.y)
			sheet.blit_rect(bench._crop(frame, crop, CELL), Rect2i(Vector2i.ZERO, CELL), panel_origin)
		var name := code + "_anchors.png"
		var stage := PICTURE.capture_stage() if pilots == PROBE.PILOTS else "pre-merge capture"
		var saved := preload("res://tools/picture_provenance.gd").save_png(sheet, out.path_join(name), stage, true)
		if saved != OK:
			canvas.queue_free()
			return "could not save " + name
		bench._log("%s: %s" % [code, summary])
		bench.report.stills.append({"part": "anchors", "id": code, "code": code, "file": name,
			"cameras": CAMS, "views": PANELS, "marks": markers.size(), "off_hull": off_hull,
			"outside": outside, "light_marks": lights})
	canvas.queue_free()
	return ""


func _marker_material(faint: bool) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = "shader_type spatial; render_mode unshaded, fog_disabled, depth_draw_never%s;\n%s" % [
		", depth_test_disabled" if faint else "", MARKER_FRAGMENT]
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = 3 if faint else 4
	return mat


func _markers(ship, view: SV) -> Array[Dictionary]:
	var marks: Array[Dictionary] = []
	var inks := {"gun": "mount", "bay": "mount", "breach": "contact", "rcs": "rcs"}
	for kind: String in ["gun", "bay", "breach", "rcs"]:
		for p: Dictionary in ship.hull.points.get(kind, []):
			marks.append({"kind": kind, "ink": inks[kind], "p": ship.to_world(p.p)})
	for nozzle: Dictionary in ship.hull.nozzles:
		marks.append({"kind": "engine", "ink": "engine", "p": ship.to_world(nozzle.p)})
	for turret: Dictionary in ship.hull.turrets:
		var pivot: Node3D = turret.node
		if is_instance_valid(pivot):
			# Issue 3018: a grown flank sac's pivot is its rotation centre inside the body by design. Measure it where
			# export7 seats its FX on the crown skin (skin_contact, in the pivot's own frame), not at the pivot.
			var at: Vector3 = pivot.to_global(turret["contact"]) if turret.has("contact") else pivot.global_position
			marks.append({"kind": "turret", "ink": "mount", "p": at})
	var jets := {}
	for kind in ["retro", "aft", "side", "couple", "lift"]:
		for side in [-1.0, 1.0]:
			for aim: Array in SV.jet_aims(kind, side, view.L, view.half_w, view.half_h):
				var p: Vector3 = view.jet_point(view._jet_aim_in_view(aim[0]), aim[2])
				if p.is_finite() and not jets.has(p):
					jets[p] = true
					marks.append({"kind": kind + " jet", "ink": "rcs", "p": view.to_global(p)})
	for section in 3:
		for dir: Vector3 in [Vector3.UP, Vector3.FORWARD, Vector3.BACK]:
			var p: Dictionary = ship.hull.hit_point(ship.hull.c + dir * ship.hull.L * 2.0, section)
			marks.append({"kind": "hit", "ink": "contact", "p": ship.to_world(p.p)})
	for node: Node3D in view.find_children("*", "Node3D", true, false):
		var ex: Dictionary = node.get_meta("extras", {}) if node.get_meta("extras", {}) is Dictionary else {}
		var name := str(node.name).to_lower()
		if node is Light3D or ex.get("part_kind") == "lamp" or name.contains("_body_light") or name.begins_with("lamp_"):
			var pos := node.global_position
			if node is MeshInstance3D and node.mesh != null:
				pos = node.to_global(node.mesh.get_aabb().get_center())
			marks.append({"kind": "light", "ink": "light", "p": pos})
	for mi: MeshInstance3D in ship.meshes:
		if not is_instance_valid(mi) or not mi.is_visible_in_tree() or not mi.mesh is ArrayMesh:
			continue
		for i in mi.mesh.get_surface_count():
			var material: Material = mi.mesh.surface_get_material(i)
			if material == null or material.resource_name not in FIXTURE_MATERIALS:
				continue
			for p: Vector3 in _fixture_positions(mi.mesh, i):
				marks.append({"kind": "light", "ink": "light", "p": mi.to_global(p)})
	return marks


# One point on each connected fixture, not a centroid between separate windows or inside a lamp.
# Weld by position because glTF splits vertices at hard normals and UV seams.
func _fixture_positions(mesh: ArrayMesh, surface: int) -> PackedVector3Array:
	var result := PackedVector3Array()
	if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
		return result
	var arrays := mesh.surface_get_arrays(surface)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var indexed := not indices.is_empty()
	var n := (indices.size() if indexed else vertices.size()) / 3
	var parents := PackedInt32Array()
	var centres := PackedVector3Array()
	parents.resize(n)
	centres.resize(n)
	var seen := {}
	for i in n:
		parents[i] = i
		for j in range(i * 3, i * 3 + 3):
			var p := vertices[indices[j] if indexed else j]
			centres[i] += p / 3.0
			var key := p.snapped(Vector3.ONE * 0.00001)
			if seen.has(key):
				var other := _root(parents, seen[key])
				var current := _root(parents, i)
				parents[maxi(other, current)] = mini(other, current)
			else:
				seen[key] = i
	var components := {}
	for i in n:
		var component := _root(parents, i)
		if not components.has(component):
			components[component] = PackedInt32Array()
		components[component].append(i)
	for part: PackedInt32Array in components.values():
		var centre := Vector3.ZERO
		for i in part:
			centre += centres[i]
		centre /= part.size()
		var nearest := part[0]
		for i in part:
			if centres[i].distance_squared_to(centre) < centres[nearest].distance_squared_to(centre):
				nearest = i
		result.append(centres[nearest])
	return result


func _root(parents: PackedInt32Array, i: int) -> int:
	while i != parents[i]:
		i = parents[i]
	return i


func _crop_scale(cam: Camera3D, viewport_size: Vector2i, hull: PROBE.Surface, frame: Transform3D,
		markers: Array[Dictionary], zoom: float) -> float:
	var span := Vector2.ZERO
	var mid := Vector2(viewport_size) * 0.5
	var bounds := AABB(hull.box_min[1], hull.box_max[1] - hull.box_min[1])
	for i in 8:
		var p := frame * bounds.get_endpoint(i)
		span = span.max((cam.unproject_position(p) - mid).abs())
	for mark: Dictionary in markers:
		span = span.max((cam.unproject_position(mark.p) - mid).abs())
	var fit := span / (Vector2(CELL) * 0.5 - Vector2(20, 34))
	var room := Vector2(viewport_size) / Vector2(CELL)
	return clampf(maxf(zoom, maxf(fit.x, fit.y)), 1.0, minf(room.x, room.y))


class Callouts extends Node2D:
	var labels: Array[Dictionary] = []

	func place(cam: Camera3D, markers: Array[Dictionary], origin: Vector2, zoom: float) -> void:
		labels.clear()
		var font := ThemeDB.fallback_font
		var area := Rect2(Vector2(6, 67), Vector2(CELL) - Vector2(12, 73))
		var occupied: Array[Rect2] = []
		for mark: Dictionary in markers:
			var title: String = mark.callout
			if title.is_empty():
				continue
			var p := (cam.unproject_position(mark.p) - origin) / zoom
			var size := Vector2(8 + font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x, 16)
			var box := _seat(p, size, area, occupied)
			occupied.append(box)
			labels.append({"p": p, "box": box, "title": title})
		queue_redraw()

	func _seat(anchor: Vector2, size: Vector2, area: Rect2, occupied: Array[Rect2]) -> Rect2:
		var fallback := Rect2(anchor.clamp(area.position, area.end - size), size)
		for radius in range(12, 150, 10):
			for i in 8:
				var direction := Vector2.UP.rotated(float(i) * TAU / 8.0)
				var offset := direction * (Vector2.ONE * radius + size * 0.5)
				var p := (anchor + offset - size * 0.5).clamp(area.position, area.end - size)
				var box := Rect2(p, size)
				if not box.grow(2.0).has_point(anchor) and not occupied.any(func(old): return old.intersects(box.grow(2.0))):
					return box
		# If the anchors are tightly clustered, put the remaining labels in the nearest free slot.
		var best := INF
		for y in range(int(area.position.y), int(area.end.y - size.y) + 1, 18):
			for x in range(int(area.position.x), int(area.end.x - size.x) + 1, 12):
				var box := Rect2(Vector2(x, y), size)
				var d := anchor.distance_squared_to(box.get_center())
				if d < best and not occupied.any(func(old): return old.intersects(box.grow(2.0))):
					best = d
					fallback = box
		return fallback

	func _draw() -> void:
		for label: Dictionary in labels:
			var box: Rect2 = label.box
			var p: Vector2 = label.p
			var tip := p.clamp(box.position, box.end)
			draw_line(p.move_toward(tip, 5.0), tip, Color(RED, 0.60), 1.0, true)
		for label: Dictionary in labels:
			var box: Rect2 = label.box
			draw_rect(box, Color(0.06, 0.035, 0.035, 0.92))
			draw_string(ThemeDB.fallback_font, box.position + Vector2(4, 12), label.title,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.76, 0.72))


func _dot(parent: Node3D, mesh: Mesh, mat: Material, mark: Dictionary, off: bool, opacity: float) -> MeshInstance3D:
	var dot := MeshInstance3D.new()
	dot.mesh = mesh
	dot.material_override = mat
	dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(dot)
	dot.global_position = mark.p
	var tint: Color = COLORS[mark.ink]
	tint.a = opacity
	dot.set_instance_shader_parameter("ink", tint)
	dot.set_instance_shader_parameter("off_hull", off)
	return dot


func _collider(ship, parent: Node3D) -> bool:
	var body: Node3D = ship.get_meta("collider", null)
	if not is_instance_valid(body):
		return false
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ink.albedo_color = COLORS.collider
	var count := 0
	for shape: CollisionShape3D in body.find_children("*", "CollisionShape3D", true, false):
		if shape.shape == null:
			continue
		var debug_mesh := shape.shape.get_debug_mesh()
		var edges := ArrayMesh.new()
		# Godot's debug mesh can contain faces as well as a line pass. Never copy the faces.
		for i in debug_mesh.get_surface_count():
			var primitive := debug_mesh.surface_get_primitive_type(i)
			if primitive == Mesh.PRIMITIVE_LINES or primitive == Mesh.PRIMITIVE_LINE_STRIP:
				edges.add_surface_from_arrays(primitive, debug_mesh.surface_get_arrays(i))
		if edges.get_surface_count() == 0:
			continue
		var lines := MeshInstance3D.new()
		lines.mesh = edges
		lines.material_override = ink
		lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(lines)
		lines.global_transform = shape.global_transform
		count += 1
	return count > 0
