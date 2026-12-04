extends SceneTree
# Refs #2866. Measure the input to the lit draw. Godot's headless dummy renderer has no pixels.
const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_interiors_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		push_error("DEATH_INTERIORS: " + what)


func _run() -> void:
	var debris := ShaderMaterial.new()
	debris.shader = HULL.shared_shader(SH.hit_fragment_code(1), "interior proof fragments")
	FRAGMENTS.bind_interiors(debris)
	for faction: String in RUPTURE.INTERIOR_FACTIONS:
		if faction == "chorus":
			_check(RUPTURE.role_rgb(RUPTURE.interior_of(faction), "bone").is_equal_approx(Vector3(0.17, 0.15, 0.11)),
				"Chorus bone stays dark ochre")
			continue
		_measure_break(faction, debris)
	print("DEATH_INTERIORS failures=", failures)
	quit(1 if failures else 0)


# A torn test hull with a bounded room and no authored trim. Run the production cap and finish paths, not a test mesh of
# pre-coloured layers. The real asset checks cover crossings with authored trim and actual release nodes.
func _measure_break(faction: String, debris: ShaderMaterial) -> void:
	var skin := []
	skin.resize(Mesh.ARRAY_MAX)
	skin[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0, -2, -3), Vector3(0, 2, -3), Vector3(0, 2, 3), Vector3(0, -2, 3),
		Vector3(3, -2, -3), Vector3(3, 2, -3), Vector3(3, 2, 3), Vector3(3, -2, 3)])
	skin[Mesh.ARRAY_INDEX] = PackedInt32Array([4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
		1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7])
	var pc := {"surfs": [{"arrays": skin, "skin": true}], "authored": true, "faction": faction,
		"ragged": true, "L": 8.0, "section_scale": 3.0, "split_at": Vector3.ZERO, "split_axis": Vector3.RIGHT,
		"cap_kind": DEATH.CAP_GLASS if faction == "ithar" else DEATH.CAP_METAL}
	DEATH._seal_piece(pc)
	_check(pc.has("cap"), faction + ": the production cut emits a cap")
	if not pc.has("cap"): return
	var cap := DEATH._slag_material(pc)
	var plane := DEATH._rupture_depth_plane(pc, Vector3(1.5, 0, 0), PackedVector3Array(), 0, Vector3.ZERO, 8.0)
	var room := HULL.interior_material_v2(null, Transform3D.IDENTITY, {"count": 1,
		"mouths": [Vector4(0, 0, 0, 1)], "axes": [Vector4(-1, 0, 0, 1)]}, BREACH.wound_of(faction), 8.0)
	var wreck := HULL.interior_material_v2(null, Transform3D.IDENTITY, {}, BREACH.wound_of(faction), 8.0, 1.0)
	var roles: Basis = cap.get_shader_parameter("interior_roles")
	var cols: PackedVector3Array = debris.get_shader_parameter("fragment_roles")
	var row := RUPTURE.INTERIOR_FACTIONS.find(faction) * 3
	_check(cap.shader.code.contains(RUPTURE.SECTION) and room.shader.code.contains(RUPTURE.SECTION)
		and wreck.shader.code.contains(RUPTURE.SECTION) and debris.shader.code.contains(RUPTURE.SECTION)
		and room.get_shader_parameter("interior_roles") == roles and wreck.get_shader_parameter("interior_roles") == roles
		and cols[row] == roles.x and cols[row + 1] == roles.y and cols[row + 2] == roles.z,
		faction + ": break, live wound, wreck room and fragment share the bound role palette")
	var geom: Array = pc["cap"]
	var open := _measure(geom, cap, plane, false)
	var flat := _measure(geom, cap, plane, true)
	_check(open.layers == 3 and open.backing > maxf(open.deck, open.frame) + 0.10,
		faction + ": deck and frame fronts are physically ahead of the backing")
	_check(open.variance > 0.000016 and flat.variance < 0.00000001 and open.variance > flat.variance * 10.0,
		faction + ": bound colour and depth model rejects a flat-colour control on the same geometry")
	var front_share := _front_coverage(geom)
	if faction == "ithar":
		_check(front_share > 0.5 and front_share < 0.9, "glass panes and lattice cover most of the mouth without filling it")
	var flat_mesh := _measure(geom, cap, Vector4.ZERO, false)
	_check(flat_mesh.layers == 0, faction + ": a missing cut plane fails depth proof")
	print("DEATH_INTERIORS %s layers=%d deck=%.3f frame=%.3f backing=%.3f rgb_var=%.7f flat_var=%.7f front=%.2f"
		% [faction, open.layers, open.deck, open.frame, open.backing, open.variance, flat.variance, front_share])


func _front_coverage(arr: Array) -> float:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var tint: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var layers := PackedVector3Array()
	var back := PackedVector3Array()
	for i in range(0, verts.size(), 3):
		if tint[i].r >= 0.68:
			back.append_array(verts.slice(i, i + 3))
		elif tint[i].r >= 0.4:
			layers.append_array(verts.slice(i, i + 3))
	var frame := TriangleMesh.new()
	var wall := TriangleMesh.new()
	if not frame.create_from_faces(layers) or not wall.create_from_faces(back): return 0.0
	var front_hits := 0
	var wall_hits := 0
	for v in 35:
		for u in 49:
			var ray := Vector3(-1.0, lerpf(-1.80, 1.80, v / 34.0), lerpf(-2.80, 2.80, u / 48.0))
			var end := ray + Vector3.RIGHT * 4.0
			var w := wall.intersect_segment(ray, end)
			if w.is_empty(): continue
			wall_hits += 1
			var face := frame.intersect_segment(ray, end)
			if not face.is_empty() and (face.position as Vector3).x < (w.position as Vector3).x:
				front_hits += 1
	return float(front_hits) / maxi(wall_hits, 1)


func _measure(arr: Array, mat: ShaderMaterial, plane: Vector4, flat: bool) -> Dictionary:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var paint: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var nearest := [INF, INF, INF]
	var total := 0.0
	var sum := Vector3.ZERO
	var energy := 0.0
	var rooms: Basis = mat.get_shader_parameter("interior_roles")
	var cut: Basis = mat.get_shader_parameter("interior_cut")
	var shape: Vector4 = mat.get_shader_parameter("interior_structure")
	var scale: float = mat.get_shader_parameter("section_scale")
	for i in range(0, verts.size(), 3):
		var role := paint[i].r
		if role < 0.4: continue
		var and_back := role >= 0.68
		var layer := 2 if and_back else (0 if role >= 0.53 else 1)
		var centre := (verts[i] + verts[i + 1] + verts[i + 2]) / 3.0
		var measured := plane.dot(Vector4(centre.x, centre.y, centre.z, 1.0))
		if measured > 0.0:
			nearest[layer] = minf(nearest[layer], measured)
		var depth := lerpf((paint[i].b + paint[i + 1].b + paint[i + 2].b) / 3.0, clampf(measured, 0.0, 1.0), 0.26)
		var c := cut.z if flat else _colour_model(centre * (7.0 / scale), depth, layer, rooms, cut, shape)
		var area := (verts[i + 1] - verts[i]).cross(verts[i + 2] - verts[i]).length() * 0.5
		total += area
		sum += c * area
		energy += c.length_squared() * area
	var mean := sum / maxf(total, 0.0001)
	var variance := maxf(0.0, energy / maxf(total, 0.0001) - mean.length_squared())
	return {"layers": nearest.size() - nearest.count(INF), "deck": nearest[0], "frame": nearest[1],
		"backing": nearest[2], "variance": variance}


# CPU reference for the linear pigment and AO leading into the shader. This deliberately omits the GPU's derivative
# filtering, specular and scene lights. A capture is still needed to judge their final on-screen read.
func _colour_model(p: Vector3, depth: float, layer: int, rooms: Basis, cut: Basis, shape: Vector4) -> Vector3:
	var warp := sin(p.z * 2.8 + p.x * 1.7) * shape.z
	var deck := _line(p.y * shape.x + warp, 0.12)
	var frame := _line(p.z * shape.y + p.x * 0.48 + warp * 0.40, 0.10)
	var band := sin(p.dot(Vector3(1.7, 2.9, 3.4)) + depth * 5.3)
	var mottle := 0.5 + 0.5 * band * sin(p.dot(Vector3(3.1, -2.1, 0.7)))
	var occ := lerpf(0.98, 0.40, depth) * lerpf(1.0, 0.52, 1.0 - maxf(deck, frame))
	var pigment := ([rooms.y, rooms.z, rooms.x][layer] as Vector3).lerp(cut.x,
		maxf(deck * 0.38, frame * 0.55) * (0.36 + 0.64 * mottle))
	pigment = pigment.lerp(cut.z, (1.0 - smoothstep(0.20, 0.82, depth)) * (0.12 + 0.53 * mottle))
	return pigment * (0.72 + 0.40 * mottle) * lerpf(0.46, 1.0, occ)


func _line(at: float, width: float) -> float:
	return 1.0 - smoothstep(width, width + 0.005, absf(fposmod(at + 0.5, 1.0) - 0.5))
