extends RefCounted

const RUPTURE := preload("res://fx/layers/rupture.gd")
## Closed pieces with a shared index layout, drawn by one MultiMesh.
## Each control point is (x, bend height, z, half thickness), ordered around the cap centre.

const LOOK := preload("res://fx/faction_look.gd")
const RENDER_LOOK := preload("res://render/look.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const HULL := preload("res://fx/fx_hull.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const PLATE := 0
const RIB := 4
const GLASS := 8
const VARIANTS := 4
const STEPS_PER_EDGE := 5
const RIM := 6 * STEPS_PER_EDGE
const CAP := 1 + RIM * 4
const WALL_LEVELS := Vector4(0.66, 0.38, -0.44, -0.66)
const WALL_RINGS := 4
const VERTICES := 2 * CAP + 2 * RIM * WALL_RINGS
const DATA_COLUMNS := 9
const INTERIOR_ROW := DATA_COLUMNS * 4 - 1
const FINISH_SLOTS := 16
const COMPAT_FINISH_SLOTS := 3
const PROFILES := [
	# Buckled armour, one folded corner and one deep bite.
	[Vector4(.57,.12,-.05,.07), Vector4(.20,-.05,.27,.09), Vector4(-.18,-.06,.41,.06),
		Vector4(-.49,.04,.11,.11), Vector4(-.19,.18,-.09,.08), Vector4(.12,.02,-.38,.05)],
	[Vector4(.45,-.08,.02,.08), Vector4(.18,.14,.43,.065), Vector4(-.07,.10,.20,.07),
		Vector4(-.56,-.11,.09,.05), Vector4(-.27,-.02,-.33,.10), Vector4(.25,.03,-.29,.075)],
	# Crushed ribs, with a broken flange and a thicker web down the length.
	[Vector4(.65,-.13,.025,.045), Vector4(.14,.01,.18,.14), Vector4(-.16,.08,.13,.17),
		Vector4(-.63,.11,-.05,.075), Vector4(-.10,-.02,-.15,.15), Vector4(.24,.04,-.23,.08)],
	[Vector4(.63,.11,.06,.07), Vector4(.29,.02,.16,.14), Vector4(-.43,-.07,.19,.095),
		Vector4(-.56,.02,-.13,.15), Vector4(-.17,.10,-.13,.18), Vector4(.16,-.10,-.24,.08)],
	# Long fracture points taper to a thin edge. The middle keeps the thickness of broken glass.
	[Vector4(.66,.04,.015,.012), Vector4(.16,.01,.11,.065), Vector4(-.17,-.04,.36,.026),
		Vector4(-.35,-.01,.085,.085), Vector4(-.22,.07,-.09,.07), Vector4(.16,.08,-.21,.035)],
	[Vector4(.46,-.06,.025,.03), Vector4(.12,.02,.19,.095), Vector4(-.08,.09,.31,.016),
		Vector4(-.48,.02,.065,.055), Vector4(-.18,-.06,-.07,.07), Vector4(.16,-.02,-.35,.02)],
]
const CROWN := [0.095, -0.06, 0.045, -0.035, 0.03, 0.055]
const CENTRE_DEPTH := [0.075, 0.075, 0.15, 0.15, 0.12, 0.105]

static var _meshes: Array[Array] = []   # not GPU: vertex arrays (Packed arrays), not meshes
static var _atlas_image: Image


# Each template is [positions, normals, indices, chart]. Cap vertices share normals across the bend.
# The walls have their own normals and vertices, and meet the caps at the same positions.
static func templates() -> Array[Array]:
	if _meshes.is_empty():
		for profile in PROFILES.size() * 2:
			_meshes.append(_build(profile))
	return _meshes


static func atlas() -> ImageTexture:
	if _atlas_image == null:
		var meshes := templates()
		_atlas_image = Image.create_empty(VERTICES, meshes.size() * 3, false, Image.FORMAT_RGBAF)
		for profile in meshes.size():
			var vertices: PackedVector3Array = meshes[profile][0]
			var normals: PackedVector3Array = meshes[profile][1]
			var chart: PackedVector3Array = meshes[profile][3]
			for i in VERTICES:
				var v := vertices[i]
				var n := normals[i]
				var surface := 0 if i < CAP else (1 if i < CAP * 2 else 2)
				_atlas_image.set_pixel(i, profile * 3, Color(v.x, v.y, v.z, chart[i].z))
				_atlas_image.set_pixel(i, profile * 3 + 1, Color(n.x, n.y, n.z, surface))
				_atlas_image.set_pixel(i, profile * 3 + 2, Color(chart[i].x, chart[i].y, 0.0, 0.0))
	# The pool material owns the GPU texture. The static cache only holds CPU data.
	return ImageTexture.create_from_image(_atlas_image)


static func _build(profile: int) -> Array:
	var control := profile / 2
	var rim := PackedVector4Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 731 + profile * 97
	for edge in 6:
		var a: Vector4 = PROFILES[control][edge]
		var b: Vector4 = PROFILES[control][(edge + 1) % 6]
		for j in STEPS_PER_EDGE:
			var t := (j + rng.randf_range(-0.26, 0.26)) / STEPS_PER_EDGE if j > 0 else 0.0
			var q := a.lerp(b, t)
			var bite := rng.randf_range(0.80, 1.08) if j > 0 else rng.randf_range(0.94, 1.08)
			q.x *= bite
			q.z *= bite
			q.y += rng.randf_range(-0.006, 0.006)
			q.w *= rng.randf_range(0.92, 1.08)
			rim.append(q)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var chart := PackedVector3Array()
	normals.resize(VERTICES)
	# Three rows roll the painted faces down to the tear. A middle row gives bent and curled
	# pieces a smooth highlight across the fold. Both skins meet the flat-shaded fracture wall.
	for side in 2:
		var sign_y := 1.0 if side == 0 else -1.0
		var crown: float = CROWN[control]
		var depth: float = CENTRE_DEPTH[control]
		vertices.append(Vector3(0.0, crown + depth * sign_y, 0.0))
		chart.append(Vector3.ZERO)
		for ring in 4:
			var r: float = [0.53, 0.89, 0.97, 1.0][ring]
			var lift: float = [1.0, 1.04, 0.91, WALL_LEVELS[0]][ring]
			for q in rim:
				var curl := sin(q.x * 4.0 + q.z * 6.0) * (0.35 if profile % 2 else 0.14)
				var bend: float = (crown + curl * r) * (1.0 - r)
				var half := lerpf(q.w, depth, 0.28) if ring == 0 else q.w
				var point := Vector3(q.x * r, q.y * r + bend + half * lift * sign_y, q.z * r)
				vertices.append(point)
				chart.append(Vector3(point.x, point.z, r))
		var centre := side * CAP
		for i in RIM:
			var a := centre + 1 + i
			var b := centre + 1 + (i + 1) % RIM
			_add_face(vertices, normals, indices, centre, a, b, side == 1)
			for ring in 3:
				_add_face(vertices, normals, indices, a, a + RIM, b + RIM, side == 1)
				_add_face(vertices, normals, indices, a, b + RIM, b, side == 1)
				a += RIM
				b += RIM

	var walk := 0.0
	for i in RIM:
		var a := rim[i]
		var b := rim[(i + 1) % RIM]
		var span := Vector2(a.x - b.x, a.z - b.z).length()
		var start := vertices.size()
		for level in WALL_RINGS:
			var h: float = WALL_LEVELS[level]
			var upper := CAP - RIM
			var next := (i + 1) % RIM
			var pa := Vector3(a.x, a.y + a.w * h, a.z)
			var pb := Vector3(b.x, b.y + b.w * h, b.z)
			if level == 0 or level == WALL_RINGS - 1:
				var edge := upper if level == 0 else upper + CAP
				pa = vertices[edge + i]
				pb = vertices[edge + next]
			vertices.append_array(PackedVector3Array([pb, pa]))
			chart.append(Vector3(walk + span, h, 1.0))
			chart.append(Vector3(walk, h, 1.0))
		for level in WALL_RINGS - 1:
			var row := start + 2 * level
			_add_face(vertices, normals, indices, row, row + 1, row + 3, false)
			_add_face(vertices, normals, indices, row, row + 3, row + 2, false)
		walk += span
	for i in VERTICES:
		normals[i] = normals[i].normalized()
	return [vertices, normals, indices, chart]


static func _add_face(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array,
		a: int, b: int, c: int, reverse: bool) -> void:
	if reverse:
		var next := c
		c = b
		b = next
	indices.append_array(PackedInt32Array([a, b, c]))
	# Godot uses clockwise front faces.
	var normal := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a]).normalized()
	normals[a] += normal
	normals[b] += normal
	normals[c] += normal


# The hull BVH keeps the shipping mesh's triangle order. Resolve its hit back to the
# original part. Chorus scutes use the live paint on that part with their own chitin shading.
static func source(target, at: Vector3, normal: Vector3, live := false, frame = null) -> Dictionary:
	if target == null or target.hull.tm == null:
		return {}
	var pose: Transform3D = frame if frame is Transform3D else target.xf()
	var inv := pose.affine_inverse()
	var p := inv * at
	var out := (inv.basis * normal).normalized()
	var finish := _source_at(target, p, out, live)
	if not finish.is_empty():
		return finish
	# Running lights and other unpainted fittings can sit over the plate.
	var u := out.cross(Vector3.UP if absf(out.y) < 0.8 else Vector3.RIGHT).normalized() * 0.22
	var v := out.cross(u)
	for shift: Vector3 in [u, -u, v, -v]:
		finish = _source_at(target, p + shift, out, live)
		if not finish.is_empty():
			return finish
	return {}


static func _source_at(target, p: Vector3, out: Vector3, live: bool) -> Dictionary:
	var hit: Dictionary = target.hull.tm.intersect_segment(p + out * 0.13, p - out * 0.22)
	if hit.is_empty():
		return {}
	return _finish_hit(target, hit, live)


# A pilot mesh was cut from the dorsal shell. Locate its source patch on the installed
# hull, even if a damage rebuild has replaced the visible triangles since arrival.
static func paint_patch(target, p: Vector3, out: Vector3) -> Dictionary:
	if target.hull.tm == null: return {}
	var length: float = target.hull.L
	var hit: Dictionary = target.hull.tm.intersect_segment(p + out * length, p - out * length)
	if hit.is_empty(): return {}
	var patch := _face_patch(target, hit)
	if patch.is_empty(): return {}
	var a: Vector3i = patch["corners"]
	var row: Dictionary = patch["row"]
	var si := int(row["surface"])
	var material := _live_material(row)
	if material == null: return {}
	var arrays: Array = target.arrays_of(row["mesh"], si)
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if not ids.is_empty(): a = Vector3i(ids[a.x], ids[a.y], ids[a.z])
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var weights := Geometry3D.get_triangle_barycentric_coords(patch["point"], vertices[a.x], vertices[a.y], vertices[a.z])
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
	var chart := PackedVector2Array([uv[a.x], uv[a.y], uv[a.z]]) if not uv.is_empty() else PackedVector2Array()
	var from_part: Transform3D = (row["to_part"] as Transform3D).affine_inverse()
	return {"material": material, "source": row["paint"], "uv": chart, "weights": weights,
		"triangle": PackedVector3Array([from_part * vertices[a.x], from_part * vertices[a.y], from_part * vertices[a.z]]),
		"contact": hit["position"],
		"colors": PackedColorArray([colors[a.x], colors[a.y], colors[a.z]]) if not colors.is_empty() else PackedColorArray()}


static func _face_patch(target, hit: Dictionary) -> Dictionary:
	var face := int(hit["face_index"])
	# Face numbers belong to the BVH. A damage rebuild can replace or split the live mesh's triangles.
	for row in target.hull.bvh_ranges:
		var start := int(row["start"])
		if face >= start and face < start + int(row["count"]):
			var mi = row["mi"]
			if not is_instance_valid(mi):
				return {}
			var at: Vector3 = (row["to_part"] as Transform3D) * (hit["position"] as Vector3)
			var corners := HULL.face_corners(face - start, row["strip"])
			return {"row": row, "point": at, "corners": corners}
	return {}


static func _live_material(row: Dictionary) -> Material:
	var mi := row["mi"] as MeshInstance3D
	var surface := int(row["surface"])
	if mi.mesh == null or surface >= mi.mesh.get_surface_count(): return null
	return mi.get_active_material(surface)


static func _finish_hit(target, hit: Dictionary, live: bool) -> Dictionary:
	var patch := _face_patch(target, hit)
	if patch.is_empty(): return {}
	var row: Dictionary = patch["row"]
	var paint := row["paint"] as BaseMaterial3D
	var shader: ShaderMaterial
	if live:
		var material := _live_material(row)
		if material is BaseMaterial3D:
			paint = material
		elif material is ShaderMaterial and material.has_meta("fx_hull_source"):
			paint = material.get_meta("fx_hull_source") as BaseMaterial3D
			shader = material
	if paint == null: return {}
	var arrays: Array = target.arrays_of(row["mesh"], int(row["surface"]))
	return _finish(row["mi"].global_transform.basis, arrays, paint, patch["corners"], patch["point"], shader)


# Use the original BVH ranges. Damage can replace the visible surface, but the
# fragment paint still comes from the original UVs.
static func warm_source(target) -> void:
	for row in target.hull.bvh_ranges:
		var paint: BaseMaterial3D = row["paint"]
		if paint != null and paint.albedo_texture != null:
			target.arrays_of(row["mesh"], int(row["surface"]), true)


static func _finish(world: Basis, arrays: Array, material: BaseMaterial3D, corners: Vector3i, at: Vector3,
		live: ShaderMaterial = null) -> Dictionary:
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	if uv.is_empty() or material.albedo_texture == null:
		return material_finish(material)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var a := corners.x
	var b := corners.y
	var c := corners.z
	if not indices.is_empty():
		a = indices[a]
		b = indices[b]
		c = indices[c]
	var weights := Geometry3D.get_triangle_barycentric_coords(at, vertices[a], vertices[b], vertices[c])
	var centre := uv[a] * weights.x + uv[b] * weights.y + uv[c] * weights.z
	var scale := Vector2(material.uv1_scale.x, material.uv1_scale.y)
	var offset := Vector2(material.uv1_offset.x, material.uv1_offset.y)
	var tint := material.albedo_color
	var maps := finish_maps(material)
	if live != null:
		var colour: Variant = live.get_shader_parameter("hull_albedo")
		var texture := live.get_shader_parameter("hull_color") as Texture2D
		if colour is Color and texture != null:
			tint = colour
			maps[0] = texture
			var live_scale: Vector3 = live.get_shader_parameter("hull_uv_scale")
			var live_offset: Vector3 = live.get_shader_parameter("hull_uv_offset")
			scale = Vector2(live_scale.x, live_scale.y)
			offset = Vector2(live_offset.x, live_offset.y)
	if maps[0] == null: return {}
	var edge := world * (vertices[b] - vertices[a])
	var across := world * (vertices[c] - vertices[a])
	var tangent := edge.normalized()
	var rise := across.slide(tangent).length()
	if edge.length_squared() < 1e-10 or rise < 1e-5:
		return {}
	var along_uv := (uv[b] - uv[a]) / edge.length()
	var across_uv := (uv[c] - uv[a] - along_uv * across.dot(tangent)) / rise
	return {"maps": maps, "uv": centre * scale + offset, "u": (along_uv * scale).limit_length(0.4),
		"v": (across_uv * scale).limit_length(0.4), "tint": tint.srgb_to_linear(),
		"finish": Vector4(material.roughness, material.metallic, material.metallic_specular, 1.0 if maps[1] != null else 0.0),
		"normal_scale": material.normal_scale if material.normal_enabled else 0.0, "slot": -1,
		"detail": detail_layer(material, world)}


# Issue 3064 run 2 (Neon look r1: the plates read soft, with no seams): the hull's faction micro-detail layer (issue 1777,
# the triplanar detail maps the live hull draws over its paint), as [albedo, normal, cycles per world unit], or [].
static func detail_layer(material: BaseMaterial3D, world: Basis) -> Array:
	if not material.detail_enabled or not material.uv2_triplanar or material.detail_albedo == null or material.detail_normal == null:
		return []
	var s := world.get_scale().abs()
	var per_unit := (absf(material.uv2_scale.x) + absf(material.uv2_scale.z)) * 0.5 / maxf((s.x + s.y + s.z) / 3.0, 1e-6)
	return [material.detail_albedo, material.detail_normal, per_unit]


# A solid authored material is still a live finish. Only missing source
# geometry/material/atlas capacity falls through to the faction palette.
static func material_finish(material: BaseMaterial3D) -> Dictionary:
	return {"maps": [null, null, null], "tint": material.albedo_color.srgb_to_linear(),
		"uv": Vector2.ZERO, "u": Vector2.ZERO, "v": Vector2.ZERO, "normal_scale": 0.0,
		"finish": Vector4(material.roughness, material.metallic, material.metallic_specular, 0.0), "slot": -1}


static func fallback_paint(faction: String) -> Color:
	var look := LOOK.of(faction)
	return look.get("fragment_paint", LOOK.ichor(faction) if faction == "chorus" else LOOK.core(faction))


# The break and its later beats may be in a moving wreck frame or outlive
# the original node. Save the first live hit patch while that node still exists.
# Issue 3064: a throw from inside the break or off a fitting still finds the hull, by casting through it from outside
# along the throw and then along the hull's axes.
static func death_source(ship, p: Vector3, n: Vector3, frame = null) -> Dictionary:
	var saved: Dictionary = ship.get_meta("death_debris", {})
	if ship.has_meta("death_hidden"):
		return saved.get("surface_finish", {}).duplicate()
	var finish := source(ship, p, n, true, frame)
	if finish.is_empty(): finish = _through_hull(ship, p, n, frame)
	if finish.is_empty(): finish = saved.get("surface_finish", {}).duplicate()
	return finish


# The Jolt death plates' finish: the death source, or for a hull with no material Godot's default surface it is drawn in.
# Issue 3064 run 2: it also carries the hull's own inside material for the plate's back face (inner_finish).
static func plate_source(ship, p: Vector3, n: Vector3, frame = null) -> Dictionary:
	var finish := death_source(ship, p, n, frame)
	if finish.is_empty() and _unpainted(ship): finish = material_finish(StandardMaterial3D.new()).merged({"default": true})
	if not finish.is_empty(): finish["inner"] = inner_finish(ship)
	return finish


# The hull's own authored inside (the Interior Kit liner, or a Glasswright's glass, the same surface the pilot scrap and
# the wreck interior read): its maps, tint, whether its colour is trusted (role table) and its chart cycles per world
# unit, so a plate's back face is that material, not a flat section colour (Neon look r1, one-model rule). {} if none.
static func inner_finish(ship) -> Dictionary:
	if ship.has_meta("plate_inner"): return ship.get_meta("plate_inner")
	var out := {}
	for mi in ship.meshes:
		if not out.is_empty(): break
		if not is_instance_valid(mi) or not ((mi as MeshInstance3D).mesh is ArrayMesh): continue
		var am := (mi as MeshInstance3D).mesh as ArrayMesh
		for i in am.get_surface_count():
			var m := am.surface_get_material(i)
			if m != null and m.has_meta("fx_hull_source"): m = m.get_meta("fx_hull_source")
			if not (m is BaseMaterial3D) or (m as BaseMaterial3D).albedo_texture == null or not HULL.interior_material(m): continue
			var role: Array = HULL.interior_role(m)
			if not int(role[0]) in [0, 3]: continue
			var b := m as BaseMaterial3D
			var density := _uv_density((mi as MeshInstance3D).global_basis, ship.arrays_of(am, i))
			if density <= 0.0: continue
			# Issue 4108: read pre-bake raw scalars from look_raw when present so V4 baked interiors match V3.
			var raw_meta: Variant = b.get_meta("look_raw") if b.has_meta("look_raw") else {}
			var raw: Dictionary = raw_meta if raw_meta is Dictionary else {}
			var normal_on := bool(raw.get("ne", b.normal_enabled))
			var maps := finish_maps(b)
			if not normal_on:
				maps[2] = null
			var tint_col: Color = raw.get("ac", b.albedo_color)
			var metal := float(raw.get("me", b.metallic))
			var nscale := float(raw.get("ns", b.normal_scale)) if normal_on else 0.0
			out = {"maps": maps, "tint": tint_col.srgb_to_linear(), "trusted": bool(role[1]),
				"finish": Vector2(b.roughness, metal), "normal_scale": nscale,
				"density": density}
			break
	ship.set_meta("plate_inner", out)
	return out


# Mean chart length per world unit over up to 64 triangles of a surface (0 with no UVs).
static func _uv_density(world: Basis, arrays: Array) -> float:
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if uv.is_empty(): return 0.0
	var tris := (ids.size() if not ids.is_empty() else v.size()) / 3
	var step := maxi(1, tris / 64)
	var chart := 0.0
	var length := 0.0
	for t in range(0, tris, step):
		for k in 3:
			var a := ids[t * 3 + k] if not ids.is_empty() else t * 3 + k
			var b := ids[t * 3 + (k + 1) % 3] if not ids.is_empty() else t * 3 + (k + 1) % 3
			chart += uv[a].distance_to(uv[b])
			length += (world * (v[a] - v[b])).length()
	return chart / length if length > 1e-6 else 0.0


static func _through_hull(target, at: Vector3, normal: Vector3, frame = null) -> Dictionary:
	if target == null or target.hull.tm == null: return {}
	var pose: Transform3D = frame if frame is Transform3D else target.xf()
	var inv := pose.affine_inverse()
	var p := inv * at
	var c: Vector3 = target.hull.c
	if not p.is_finite(): p = c
	var reach := maxf(float(target.hull.L), 1.0) * 2.0
	for dir: Vector3 in [(inv.basis * normal).normalized(), (p - c).normalized(), Vector3.UP, Vector3.RIGHT, Vector3.LEFT,
			Vector3.FORWARD, Vector3.BACK, Vector3.DOWN]:
		if not dir.is_finite() or dir.is_zero_approx(): continue
		for from: Vector3 in [p, c]:
			var hit: Dictionary = target.hull.tm.intersect_segment(from + dir * reach, from)
			if hit.is_empty(): continue
			var finish := _finish_hit(target, hit, true)
			if not finish.is_empty(): return finish
	return {}


static func _unpainted(target) -> bool:
	for mi in target.meshes:
		if not is_instance_valid(mi) or (mi as MeshInstance3D).mesh == null: continue
		for i in (mi as MeshInstance3D).mesh.get_surface_count():
			if (mi as MeshInstance3D).get_active_material(i) == null: return true
	return false


# Stations are board props, not live ShipViews. Sample actual authored
# triangles and their active materials without inventing a victim ship.
static func station_sites(station: Node3D, count: int) -> Array[Dictionary]:
	var meshes: Array[Node] = station.find_children("*", "MeshInstance3D", true, false)
	if station is MeshInstance3D: meshes.push_front(station)
	meshes.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool:
		return _world_span(a) > _world_span(b))
	var sites: Array[Dictionary] = []
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			var material := mi.get_active_material(i) as BaseMaterial3D
			if material == null: continue
			var arrays := mi.mesh.surface_get_arrays(i)
			var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var triangles := (indices.size() if not indices.is_empty() else v.size()) / 3
			if triangles < 1: continue
			for j in count - sites.size():
				var t := mini(roundi((j + 0.5) * triangles / count), triangles - 1) * 3
				var a := indices[t] if not indices.is_empty() else t
				var b := indices[t + 1] if not indices.is_empty() else t + 1
				var c := indices[t + 2] if not indices.is_empty() else t + 2
				var point := (v[a] + v[b] + v[c]) / 3.0
				var axis := (mi.global_basis * (v[c] - v[a])).cross(mi.global_basis * (v[b] - v[a])).normalized()
				if axis.is_zero_approx(): continue
				sites.append({"p": mi.to_global(point), "n": axis,
					"finish": _finish(mi.global_basis, arrays, material, Vector3i(t, t + 1, t + 2), point)})
			if sites.size() >= count: return sites
	return sites


static func _world_span(mi: MeshInstance3D) -> float:
	return (mi.get_aabb().size * mi.global_basis.get_scale().abs()).length_squared() if mi.mesh != null else 0.0


static func finish_maps(material: BaseMaterial3D) -> Array:
	var orm := material.get_texture(BaseMaterial3D.TEXTURE_ORM)
	if orm == null:
		var rough := material.get_texture(BaseMaterial3D.TEXTURE_ROUGHNESS)
		var metal := material.get_texture(BaseMaterial3D.TEXTURE_METALLIC)
		# Older glTFs use a StandardMaterial3D pointing both channels at the same packed map.
		if rough != null and rough == metal and material.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_GREEN \
				and material.metallic_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_BLUE:
			orm = rough
	return [material.albedo_texture, orm, material.normal_texture if material.normal_enabled else null]


# Keep the victim's profile even when there is no exterior atlas patch or an atlas slot is full.
static func with_interior(finish: Dictionary, faction: String) -> Dictionary:
	finish["interior"] = maxi(0, RUPTURE.INTERIOR_FACTIONS.find(faction))
	return finish


static func bind_interiors(mat: ShaderMaterial) -> void:
	var roles := PackedVector3Array()
	var cut := PackedVector3Array()
	var light := PackedVector4Array()
	for faction: String in RUPTURE.INTERIOR_FACTIONS:
		var look := RUPTURE.interior_of(faction)
		var rooms := RUPTURE.section_roles(look)
		var edge := RUPTURE.section_cut(look)
		roles.append_array(PackedVector3Array([rooms.x, rooms.y, rooms.z]))
		cut.append_array(PackedVector3Array([edge.x, edge.y, edge.z]))
		var glow := RUPTURE.light_rgb(look)
		light.append(Vector4(glow.x, glow.y, glow.z, float(look.get("wall_max", 0.11))))
	mat.set_shader_parameter("fragment_roles", roles)
	mat.set_shader_parameter("fragment_cut", cut)
	mat.set_shader_parameter("fragment_light", light)


class Pool:
	var cap: int
	var emitted := 0
	var mi: MultiMeshInstance3D
	var particles: Array[PackedFloat32Array] = []
	var _slots: Array = []
	var _until := PackedFloat32Array()
	var _data: ImageTexture
	var _material: ShaderMaterial
	var _dirty := false
	var _next_end := INF
	# Issue 4308 (false under VS_LOSSLESS_PERF4=0): the uploaded rows are kept, so while every piece still flies a new one only
	# adds its own row; the whole table is written again only after a piece leaves it.
	var keep_rows := true
	var _rows := PackedFloat32Array()   # the first _packed particles, in order
	var _packed := 0
	var _ended_inside := false          # a piece that ended sits between two living ones until the next emission

	func _init(capacity: int, material: ShaderMaterial, slots: int, parent: Node3D, shape: Array, meshes: Texture2D) -> void:
		cap = capacity
		keep_rows = parent.get("perf4") != false
		_material = material
		_slots.resize(slots)
		_until.resize(slots)
		_data = ImageTexture.create_from_image(Image.create_empty(DATA_COLUMNS, cap, false, Image.FORMAT_RGBAF))
		material.set_shader_parameter("fragment_instances", _data)
		material.set_shader_parameter("fragment_meshes", meshes)
		material.set_shader_parameter("glass_profile", GLASS)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = shape[0]
		arrays[Mesh.ARRAY_NORMAL] = shape[1]
		arrays[Mesh.ARRAY_INDEX] = shape[2]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = mesh
		batch.instance_count = cap
		batch.visible_instance_count = 0
		batch.custom_aabb = POOLS.BIG
		for i in cap:
			batch.set_instance_transform(i, Transform3D.IDENTITY)
		mi = MultiMeshInstance3D.new()
		mi.name = "fx_hit_fragments"
		mi.multimesh = batch
		mi.material_override = material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		STAGE_IN.add_visible_layer(mi, RENDER_LOOK.FRONT_LAYER)
		parent.add_child(mi)

	# A binding stays pinned until every piece that uses it has expired. Reusing it
	# early would repaint pieces in mid-flight. No image reads, uploads or downsampling.
	func bind_finish(finish: Dictionary, now: float, until: float) -> void:
		if finish.is_empty():
			return
		var maps: Array = finish["maps"]
		if maps[0] == null: return
		var available := -1
		for i in _slots.size():
			if _slots[i] == maps:
				finish["slot"] = i
				_until[i] = maxf(_until[i], until)
				return
			if available < 0 and _until[i] <= now:
				available = i
		if available < 0:
			return
		_slots[available] = maps
		_until[available] = until
		finish["slot"] = available
		for i in maps.size():
			_material.set_shader_parameter("%s_%d" % [["hull_color", "hull_orm", "hull_normal"][i], available], maps[i])

	func emit(particle: PackedFloat32Array, finish: Dictionary) -> void:
		var slot := int(finish.get("slot", -1))
		var uv: Vector2 = finish.get("uv", Vector2.ZERO)
		var u: Vector2 = finish.get("u", Vector2.ZERO)
		var v: Vector2 = finish.get("v", Vector2.ZERO)
		var tint: Color = finish.get("tint", Color.WHITE)
		var factors: Vector4 = finish.get("finish", Vector4.ONE)
		particle.append_array(PackedFloat32Array([uv.x, uv.y, u.x, u.y, v.x, v.y, slot, finish.get("normal_scale", 0.0),
			tint.r, tint.g, tint.b, factors.x, factors.y, factors.z, factors.w, float(finish.get("interior", 0))]))
		if particles.size() == cap and (not keep_rows or _ended_inside or _next_end <= _now):
			_drop_expired(_now)
		if particles.size() == cap:
			particles.pop_front()
			_repack()
		particles.append(particle)
		_next_end = minf(_next_end, particle[7] + particle[11])
		emitted += 1
		_dirty = true

	# Issue 1467: rows stay put between emissions. The shader already hides a row past its life, so an expiry only
	# trims dead rows off the end of the draw (no texture work); the texture is rebuilt and uploaded only when pieces
	# are added, and nothing is uploaded once every piece is gone.
	var uploads := 0   # texture uploads so far (the frame-rate check counts them)
	var _now := 0.0

	func _drop_expired(now: float) -> void:
		var live: Array[PackedFloat32Array] = []
		for particle in particles:
			if particle[7] + particle[11] > now:
				live.append(particle)
		particles = live
		_ended_inside = false
		_repack()

	func _repack() -> void:
		_rows.clear()
		_packed = 0

	func flush(now: float) -> void:
		_now = now
		if not _dirty and now < _next_end:
			return
		if _dirty and keep_rows and not _ended_inside and now < _next_end:
			_dirty = false
			mi.multimesh.visible_instance_count = particles.size()
			_send_rows()
			return
		if _dirty:
			_drop_expired(now)
		_commit(now)

	func _commit(now: float) -> void:
		var upload := _dirty
		_dirty = false
		_next_end = INF
		var last_live := -1
		var living := 0
		for i in particles.size():
			var expires := particles[i][7] + particles[i][11]
			if expires > now:
				last_live = i
				living += 1
				_next_end = minf(_next_end, expires)
		particles.resize(last_live + 1)
		_ended_inside = living < particles.size()
		if _packed > particles.size():
			_packed = particles.size()
			_rows.resize(_packed * DATA_COLUMNS * 4)
		mi.multimesh.visible_instance_count = particles.size()
		if upload and keep_rows and not particles.is_empty():
			_send_rows()
		elif upload and not particles.is_empty():
			var data := PackedFloat32Array()
			for particle in particles:
				data.append_array(particle)
			data.resize(cap * DATA_COLUMNS * 4)
			_send(data.to_byte_array())

	func _send_rows() -> void:
		for i in range(_packed, particles.size()):
			_rows.append_array(particles[i])
		_packed = particles.size()
		_rows.resize(cap * DATA_COLUMNS * 4)   # zeros past the last piece
		_send(_rows.to_byte_array())
		_rows.resize(_packed * DATA_COLUMNS * 4)

	func _send(table: PackedByteArray) -> void:
		_data.update(Image.create_from_data(DATA_COLUMNS, cap, false, Image.FORMAT_RGBAF, table))
		uploads += 1
