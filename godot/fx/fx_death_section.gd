extends RefCounted
## Issue 4249 (Wave B2 of 4239): the section cap fit, kit and UV charts, split out of fx_death.gd with no change in behaviour.
## SectionFit and FleshCapFit fit an opening to the ragged hull; the _section_* kit builds its decks, walls and modules; the
## charts give cap and room faces their UVs. fx_death.gd keeps an alias for both classes and a facade for each function.
## Worker lanes run these: never `== null`, `!= null` or `not <Object>` here (issue 3499).
## Preloads the cut types, the plan math and rupture.gd only; never fx_death.gd.

const CUT_TYPES := preload("res://fx/fx_death_cut_types.gd")
const PLAN := preload("res://fx/fx_death_plan_math.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
const CutAbort := CUT_TYPES.CutAbort
const CAP_METAL := CUT_TYPES.CAP_METAL
const CAP_GLASS := CUT_TYPES.CAP_GLASS
const CAP_FLESH := CUT_TYPES.CAP_FLESH
const CAP_RIB := CUT_TYPES.CAP_RIB
const CAP_DECK := CUT_TYPES.CAP_DECK
const CAP_WALL := CUT_TYPES.CAP_WALL
const CAP_MACHINERY := CUT_TYPES.CAP_MACHINERY
const CAP_CORE := CUT_TYPES.CAP_CORE
const STAGING_UNITS_PER_PIXEL := CUT_TYPES.STAGING_UNITS_PER_PIXEL


# An opening's fit in the ship frame. Sample the real ragged surface at each kit vertex, then stop short of the
# first skin hit behind it. Fitting each vertex matters on tapered bows and on the edges of a long oblique seam.
class SectionFit:
	var centre: Vector3
	var x: Vector3
	var y: Vector3
	var inward: Vector3
	var bounds: AABB
	var opening: TriangleMesh
	var shell: TriangleMesh
	var rooms: TriangleMesh
	var envelope: TriangleMesh
	var depth: float
	var quantum: float
	var samples := {}
	var enclosed := {}

	func point(p: Vector2, at: float) -> Vector3:
		if not samples.has(p):
			var mid := centre + x * p.x + y * p.y
			var span := bounds.size.length()
			var h := opening.intersect_segment(mid - inward * span, mid + inward * span)
			var front: Vector3 = h.get("position", mid)
			var room := depth
			for axis in 3:
				if absf(inward[axis]) < 0.0001: continue
				var stop := bounds.end[axis] if inward[axis] > 0.0 else bounds.position[axis]
				room = minf(room, (stop - front[axis]) / inward[axis])
			room = maxf(0.0, room)
			# Issue 3499: is_same(..., null) returns static bool, avoiding OPCODE_OPERATOR (`!= null`, `== null`, `not <Object>`) bytecode cache races across worker lanes.
			if not is_same(shell, null) and room > quantum * 2.0:
				var hit := shell.intersect_segment(front + inward * quantum * 2.0, front + inward * room)
				if not hit.is_empty():
					var hit_pos: Vector3 = hit["position"]
					room = front.distance_to(hit_pos) * 0.78
			samples[p] = Vector4(front.x, front.y, front.z, room)
		var sample: Vector4 = samples[p]
		return Vector3(sample.x, sample.y, sample.z) + inward * sample.w * at

	func inside(p: Vector3) -> bool:
		if is_same(envelope, null): return true
		if not enclosed.has(p):
			# Require cross-section enclosure (vertical or beam), never bow-to-stern alone:
			# on open-ring hulls, fore/aft rays cross empty space between spine and arcs.
			var cross := (not envelope.intersect_ray(p, Vector3.UP).is_empty() and not envelope.intersect_ray(p, Vector3.DOWN).is_empty()
				or not envelope.intersect_ray(p, Vector3.FORWARD).is_empty() and not envelope.intersect_ray(p, Vector3.BACK).is_empty())
			enclosed[p] = cross and (not envelope.intersect_ray(p, y).is_empty() and not envelope.intersect_ray(p, -y).is_empty()
				or not envelope.intersect_ray(p, x).is_empty() and not envelope.intersect_ray(p, -x).is_empty())
		return enclosed[p]

	func shows_room(footprint: PackedVector2Array, rect: Rect2) -> bool:
		if is_same(rooms, null): return false
		# A fitted room is needed only where the opening does not already look into
		# the ship's own deck or machinery. Count hits in front of this bay's seal.
		var visible := 0
		var tried := 0
		for iy: float in [0.24, 0.43, 0.62, 0.78]:
			for ix: float in [0.20, 0.40, 0.60, 0.80]:
				var p := rect.position + rect.size * Vector2(ix, iy)
				if not Geometry2D.is_point_in_polygon(p, footprint): continue
				tried += 1
				var a := point(p, 0.0)
				var b := point(p, 0.78)
				if not a.is_equal_approx(b) and not rooms.intersect_segment(a, b).is_empty():
					visible += 1
		return visible >= 2 and visible * 3 >= tried


static func _section_envelope(pieces: Array, abort: CutAbort) -> TriangleMesh:
	var faces := PackedVector3Array()
	for pc: Dictionary in pieces:
		var surfs: Array = pc["surfs"]
		for sd: Dictionary in surfs:
			if not bool(sd.get("skin", false)): continue
			_section_faces(sd, faces, abort)
			if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


# A Chorus seal can pass the vertex fit but bridge a hollow in the shell. Sample
# the face as well as its edges. Only the welded contact gets a numerical margin.
class FleshCapFit:
	const AXES := [Vector3.UP, Vector3.BACK, Vector3.RIGHT]
	var shell: TriangleMesh
	var weld_epsilon: float
	var faces := PackedVector3Array()
	var enclosed := {}

	func _init(outer_skin: TriangleMesh, length: float) -> void:
		shell = outer_skin
		weld_epsilon = maxf(length * 0.00001, 0.00001)

	func inside(p: Vector3) -> bool:
		if enclosed.has(p): return enclosed[p]
		if faces.is_empty(): faces = shell.get_faces()
		var fits := _contains(p)
		enclosed[p] = fits
		return fits

	func _contains(p: Vector3) -> bool:
		# From inside, the first hit must leave the skin. Require both rays on
		# two axes so one bad edge or opening does not decide containment.
		var inside_axes := 0
		var weld_squared := weld_epsilon * weld_epsilon
		for axis: Vector3 in AXES:
			var exits := 0
			for dir: Vector3 in [axis, -axis]:
				# Start just behind the point to pick up a hit at the weld itself.
				var hit := shell.intersect_ray(p - dir * weld_epsilon, dir)
				if hit.is_empty(): continue
				var hit_pos: Vector3 = hit["position"]
				if p.distance_squared_to(hit_pos) <= weld_squared: return true
				# Godot faces are clockwise. intersect_ray flips its normal to
				# oppose the ray, so recover the outward normal from the face.
				var i := int(hit["face_index"]) * 3
				var outward := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i])
				if outward.dot(dir) > 0.0: exits += 1
			if exits == 2:
				inside_axes += 1
				if inside_axes == 2: return true
		return false

	func face_inside(a: Vector3, b: Vector3, c: Vector3) -> bool:
		if not inside(a) or not inside(b) or not inside(c): return false
		var ab := (a + b) * 0.5
		var bc := (b + c) * 0.5
		var ca := (c + a) * 0.5
		return (inside(ab) and inside(bc) and inside(ca) and inside((a + b + c) / 3.0)
			and inside((a + ab) * 0.5) and inside((b + ab) * 0.5)
			and inside((b + bc) * 0.5) and inside((c + bc) * 0.5)
			and inside((c + ca) * 0.5) and inside((a + ca) * 0.5)
			and inside((a + bc) * 0.5) and inside((b + ca) * 0.5) and inside((c + ab) * 0.5))


static func _section_trim_flesh_face(cap: Dictionary, fit: FleshCapFit, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color, depth: int, abort: CutAbort) -> void:
	if not is_same(abort, null) and abort.cancelled(): return
	if fit.face_inside(a, b, c):
		_cap_tri(cap, a, b, c, ca, cb, cc)
		return
	if depth == 0: return
	var ab := (a + b) * 0.5
	var bc := (b + c) * 0.5
	var ac := (c + a) * 0.5
	var cab := ca.lerp(cb, 0.5)
	var cbc := cb.lerp(cc, 0.5)
	var cac := cc.lerp(ca, 0.5)
	_section_trim_flesh_face(cap, fit, a, ab, ac, ca, cab, cac, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ab, b, bc, cab, cb, cbc, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ac, bc, c, cac, cbc, cc, depth - 1, abort)
	_section_trim_flesh_face(cap, fit, ab, bc, ac, cab, cbc, cac, depth - 1, abort)


static func _section_trim_flesh(cap: Dictionary, envelope: TriangleMesh, length: float, abort: CutAbort) -> void:
	# Fit the complete patch, including the collar and the shallow fallback.
	# Cut back only the offending portions, to keep the lip and its cut edge
	# together wherever the cap already fits. Keep the original UV chart space.
	# Refine suspect faces to eighths. Don't chase the weld down to floating-point
	# precision: an open crease in the rim can otherwise thrash the cut worker.
	var fit := FleshCapFit.new(envelope, length)
	var verts: PackedVector3Array = cap["v"]
	var colors: PackedColorArray = cap["c"]
	var n := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	for i in range(0, verts.size(), 3):
		if (i & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		_section_trim_flesh_face(n, fit, verts[i], verts[i + 1], verts[i + 2],
			colors[i], colors[i + 1], colors[i + 2], 3, abort)
	for key: String in n: cap[key] = n[key]


static func _section_faces(sd: Dictionary, faces: PackedVector3Array, abort: CutAbort) -> void:
	var arr: Array = sd["arrays"]
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nv := verts.size()
	var tri_count := idx.size() / 3
	for t in tri_count:
		if (t & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var base := t * 3
		var ia := idx[base]
		var ib := idx[base + 1]
		var ic := idx[base + 2]
		if ia < 0 or ia >= nv or ib < 0 or ib >= nv or ic < 0 or ic >= nv:
			continue
		faces.append(verts[ia])
		faces.append(verts[ib])
		faces.append(verts[ic])


static func _section_trimesh(faces: PackedVector3Array) -> TriangleMesh:
	if faces.is_empty(): return null
	var mesh := TriangleMesh.new()
	return mesh if mesh.create_from_faces(faces) else null


static func _section_shell(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	var surfs: Array = pc["surfs"]
	var skin_only: bool = surfs.any(func(sd: Dictionary) -> bool: return bool(sd.get("skin", false)))
	var faces := PackedVector3Array()
	for sd: Dictionary in surfs:
		if bool(sd.get("interior", false)) or int(sd.get("tur", -1)) >= 0: continue
		if skin_only and not bool(sd.get("skin", false)): continue
		_section_faces(sd, faces, abort)
		if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


static func _section_rooms(pc: Dictionary, abort: CutAbort) -> TriangleMesh:
	var faces := PackedVector3Array()
	var surfs: Array = pc["surfs"]
	for sd: Dictionary in surfs:
		if not bool(sd.get("kit_detail", false)): continue
		_section_faces(sd, faces, abort)
		if not is_same(abort, null) and abort.cancelled(): return null
	return _section_trimesh(faces)


# The torn hull keeps the actual kit rooms. Where a break needs a new wall, fit the Interior Kit V2 section
# profiles (girders, bulkhead pass-through and collared machinery) to the real opening and skin.
static func _section_kit(cap: Dictionary, pc: Dictionary, outline: PackedVector3Array, rim: PackedVector3Array, indices: PackedInt32Array,
		polygon: PackedVector2Array, centre: Vector3, x: Vector3, y: Vector3, inward: Vector3, lip_depth: float,
		bounds: AABB, quantum: float, abort: CutAbort) -> bool:
	var rect := Rect2(polygon[0], Vector2.ZERO)
	for p in polygon: rect = rect.expand(p)
	var narrow := minf(rect.size.x, rect.size.y)
	# A slot narrower than three pixels at the battle camera only needs the cold cut face.
	# Hundreds of hairline plating loops on a high-detail hull otherwise get invisible deck meshes.
	if narrow <= maxf(quantum * 8.0, STAGING_UNITS_PER_PIXEL * 3.0) or indices.is_empty(): return false
	var inset := Geometry2D.offset_polygon(polygon, -narrow * 0.04, Geometry2D.JOIN_MITER)
	if inset.is_empty(): return false
	var faces := PackedVector3Array()
	for i in indices: faces.append(outline[i])
	var fit := SectionFit.new()
	fit.opening = TriangleMesh.new()
	if not fit.opening.create_from_faces(faces): return false
	fit.centre = centre
	fit.x = x
	fit.y = y
	fit.inward = inward
	fit.bounds = bounds
	fit.quantum = quantum
	var authored := bool(pc.get("authored", false))
	var kind := int(pc.get("cap_kind", CAP_METAL))
	# Keep the approved Chorus fit and the recessed Glasswright bay. Metal gets a deeper bay, not a slab at the lip.
	var reach := 6.2 if kind == CAP_METAL else (4.0 if authored else 0.56)
	fit.depth = minf(lip_depth * reach, narrow * (0.66 if kind == CAP_METAL else 0.52))
	if authored and kind != CAP_FLESH:
		if not cap.has("rooms"): cap["rooms"] = _section_rooms(pc, abort)
		fit.rooms = cap["rooms"]
		# Let the authored room occupy the mouth. The old depth limit was tied to the
		# lip, placing a false wall across the first row of kit details on thick hulls.
		# SectionFit still clamps each vertex to its first real shell hit.
		var tagged := not is_same(fit.rooms, null)
		var room_depth := minf(narrow * (1.20 if tagged else 0.85), float(pc.get("L", 1.0)) * (0.17 if tagged else 0.13))
		fit.depth = maxf(fit.depth, room_depth)
	fit.envelope = cap.get("envelope")
	if not cap.has("shell"): cap["shell"] = _section_shell(pc, abort)
	fit.shell = cap["shell"]
	var faction := str(pc.get("faction", "sunward"))
	if faction.is_empty(): faction = "sunward"
	var interior_cut: Dictionary = RUPTURE.interior_of(faction).get("cut", {})
	var bend := float(interior_cut.get("bend", 0.0))
	if not is_same(abort, null) and abort.cancelled(): return false
	if kind != CAP_FLESH:
		if not _section_recess(cap, fit, outline, rim, polygon, indices, inset, abort): return false
		# The seal shrinks toward its backing. Keep freestanding modules away
		# from its sloping side faces so they cannot share the liner's plane.
		var inner := Geometry2D.offset_polygon(polygon, -narrow * 0.08, Geometry2D.JOIN_MITER)
		for footprint in inner:
			if not is_same(abort, null) and abort.cancelled(): break
			if fit.shows_room(footprint, rect): continue
			_section_modules(cap, fit, footprint, rect, narrow, kind == CAP_GLASS, faction, bend)
		return true
	if authored:
		# Keep the ship's own organs and hoops in front of an envelope-fitted seal.
		return _section_recess(cap, fit, outline, rim, polygon, indices, inset, abort, true)
	var covered := false
	for footprint in inset:
		if not is_same(abort, null) and abort.cancelled(): break
		covered = true
		# The old hulls have no authored bone; put two curved struts in the membrane opening.
		_section_bone(cap, fit, footprint, rect, narrow)
	return covered


static func _inside_rim(fit: SectionFit, edge: Vector3, candidate: Vector3) -> Vector3:
	if fit.inside(candidate): return candidate
	for t: float in [0.5, 0.25, 0.125]:
		var p := edge.lerp(candidate, t)
		if fit.inside(p): return p
	return edge


# The rim, liner and backing share the same ordered vertices. The recessed bay closes the cut itself,
# not just the inset footprint that holds the freestanding modules.
static func _section_recess(cap: Dictionary, fit: SectionFit, outline: PackedVector3Array, rim: PackedVector3Array,
		polygon: PackedVector2Array, indices: PackedInt32Array, inset: Array[PackedVector2Array], abort: CutAbort,
		strict_rim := false) -> bool:
	var winding := 0.0
	var scale := 0.90
	for i in polygon.size():
		var side := polygon[i].cross(polygon[(i + 1) % polygon.size()])
		if is_zero_approx(side): continue
		if winding != 0.0 and side * winding < 0.0:
			# The centre cannot see every edge. Use the local inset instead of crossing a notch.
			scale = 1.0
			break
		winding = signf(side)
	var mouth := PackedVector3Array()
	var back := PackedVector3Array()
	var has_depth := false
	for i in polygon.size():
		if (i & 63) == 0 and not is_same(abort, null) and abort.cancelled(): return false
		var edge := polygon[i]
		var q := edge * scale if scale < 1.0 else _section_inset_point(edge, inset)
		var p := fit.point(q, 0.88)
		# Pull both sides of the liner inside tapered skin before welding it to the lip.
		var lip_uv := edge.lerp(q, 0.38)
		var lip := fit.point(lip_uv, 0.13)
		if not fit.inside(lip):
			if strict_rim:
				lip = _inside_rim(fit, outline[i], lip)
			else:
				# Pull a rejected corner inward along the opening, never toward the outside point (issue 3374).
				var rim_in := fit.point(q, 0.0)
				lip = fit.point(lip_uv, 0.04)
				if not fit.inside(lip): lip = fit.point(q, 0.04)
				if not fit.inside(lip): lip = rim_in
				if not fit.inside(lip): lip = outline[i].move_toward(rim_in, fit.quantum * 4.0)
				if not fit.inside(lip): return false
		if not fit.inside(p):
			# Step back toward the skin at a tight corner without punching a hole in the backing.
			# The Chorus strict path keeps its accepted depths; the other factions may step to the skin (issue 3374).
			for depth: float in ([0.66, 0.44, 0.22] if strict_rim else [0.66, 0.44, 0.22, 0.08, 0.0]):
				p = fit.point(q, depth)
				if fit.inside(p): break
			# Where no depth fits, pull inward along the opening instead of stepping toward an outside point.
			if not fit.inside(p):
				if strict_rim:
					p = _inside_rim(fit, outline[i], p)
				else:
					var rim_in := fit.point(q, 0.0)
					p = outline[i].move_toward(rim_in, fit.quantum * 8.0)
					if not fit.inside(p): p = lip
					if not fit.inside(p): return false
		has_depth = has_depth or (p - fit.point(q, 0.0)).dot(fit.inward) > fit.quantum * 2.0
		mouth.append(lip)
		back.append(p)
	if not has_depth: return false
	if not is_same(fit.shell, null):
		_section_clear_backing(fit, back, mouth, indices, abort)
	var patch := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	var wall := Color(CAP_WALL.r, CAP_WALL.g, 0.88)
	for i in range(0, indices.size(), 3):
		_cap_lit_tri(patch, back[indices[i]], back[indices[i + 1]], back[indices[i + 2]], -fit.inward,
			wall, wall, wall)
	var near := Color(CAP_WALL.r, CAP_WALL.g, 0.13)
	var far := Color(CAP_WALL.r, CAP_WALL.g, 0.86)
	var orientation := -1.0 if Geometry2D.is_polygon_clockwise(polygon) else 1.0
	for i in mouth.size():
		var j := (i + 1) % mouth.size()
		var edge := polygon[j] - polygon[i]
		var cavity := (fit.x * -edge.y + fit.y * edge.x) * orientation
		_cap_lit_tri(patch, mouth[i], mouth[j], back[j], cavity, near, near, far)
		_cap_lit_tri(patch, mouth[i], back[j], back[i], cavity, near, far, far)
	# If the fit rejected a face, let the caller use the complete shallow seal, never a partial bay.
	var patch_v: PackedVector3Array = patch["v"]
	if patch_v.size() != indices.size() + rim.size() * 6: return false
	for i in rim.size(): rim[i] = mouth[i]
	var cap_v: PackedVector3Array = cap["v"]
	cap_v.append_array(patch_v)
	cap["v"] = cap_v
	var cap_n: PackedVector3Array = cap["n"]
	cap_n.append_array(patch["n"] as PackedVector3Array)
	cap["n"] = cap_n
	var cap_c: PackedColorArray = cap["c"]
	cap_c.append_array(patch["c"] as PackedColorArray)
	cap["c"] = cap_c
	return true


static func _section_clear_backing(fit: SectionFit, back: PackedVector3Array, mouth: PackedVector3Array,
		indices: PackedInt32Array, abort: CutAbort) -> void:
	# The tapered skin can run nearly parallel to an interpolated backing
	# triangle even when its three fit points are inside. Pull that triangle
	# off the shell together with its shared liner vertices, leaving the lip welded.
	var gap := clampf(fit.bounds.size.length() * 0.0007, 0.004, 0.016)
	var close := {}
	for i in range(0, indices.size(), 3):
		if (i & 255) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var a := back[indices[i]]
		var b := back[indices[i + 1]]
		var c := back[indices[i + 2]]
		var n := (b - a).cross(c - a).normalized()
		if n.is_zero_approx(): continue
		var p := (a + b + c) / 3.0
		var h := fit.shell.intersect_segment(p - n * gap, p + n * gap)
		if h.is_empty(): continue
		var hit_nrm: Vector3 = h["normal"]
		if absf(n.dot(hit_nrm)) < 0.90: continue
		for j in range(i, i + 3): close[indices[j]] = true
	for i: int in close:
		var toward := mouth[i] - back[i]
		# Do not pull a backing across its room to fix a subpixel contact, and never push it outside the envelope.
		var moved := back[i] + fit.inward * (-minf(gap * 3.0, maxf(0.0, -toward.dot(fit.inward)) * 0.12))
		if fit.inside(moved): back[i] = moved


static func _section_inset_point(edge: Vector2, inset: Array[PackedVector2Array]) -> Vector2:
	var nearest := edge
	var best := INF
	for footprint in inset:
		for i in footprint.size():
			var p := Geometry2D.get_closest_point_to_segment(edge, footprint[i], footprint[(i + 1) % footprint.size()])
			var d := edge.distance_squared_to(p)
			if d >= best: continue
			best = d
			nearest = p
	# Retain a little of the original edge so two rim vertices cannot collapse onto one inset corner.
	return edge.lerp(nearest, 0.90)


static func _section_modules(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, rect: Rect2,
		narrow: float, glass: bool, faction: String, bend: float) -> void:
	var left := rect.position.x
	var floor_y := rect.position.y
	var w := rect.size.x
	var h := rect.size.y
	var t := narrow * (0.076 if glass else 0.043)
	if glass:
		var levels := PackedFloat32Array([0.20, 0.49, 0.76])
		for k in levels.size():
			var vertical := floor_y + h * levels[k]
			var deck := Rect2(left, vertical - t, w, 2.0 * t)
			var front := 0.23 + 0.18 * k
			_section_members(cap, fit, footprint, deck, front, front + 0.10, CAP_DECK, bend)
		var across_t := PackedFloat32Array([0.23, 0.54, 0.78])
		for k in across_t.size():
			var across := left + w * across_t[k]
			_section_members(cap, fit, footprint, Rect2(across - t * 0.62, floor_y, t * 1.24, h),
				0.39 + 0.085 * k, 0.54 + 0.085 * k, CAP_RIB, bend * -0.45)
	else:
		# Deck slabs have a deeper run and a separate flange underneath. The rear portal is open,
		# not a flat bulkhead with a picture of a doorway.
		for k in 2:
			var vertical := floor_y + h * (0.24 + 0.42 * k)
			var front := 0.25 + 0.14 * k
			var skew := bend * 1.5 * (1.0 if k == 0 else -1.0)
			_section_members(cap, fit, footprint, Rect2(left, vertical - t * 0.4, w, t * 0.8),
				front, 0.78, CAP_DECK, skew)
			_section_members(cap, fit, footprint, Rect2(left, vertical - t * 1.24, w, t * 0.68),
				front + 0.06, 0.51 + 0.13 * k, CAP_RIB, skew)
		var portal_w := w * (0.62 if faction == "meridian" else 0.53)
		var portal := Rect2(Vector2(left + (w - portal_w) * 0.45, floor_y + h * 0.28), Vector2(portal_w, h * 0.36))
		for edge_x: float in [portal.position.x, portal.end.x]:
			var skew := (edge_x - portal.get_center().x) * 0.74 if faction == "eclipse" else bend * t * 1.8
			# Legs terminate below the header. A stacked pair with the same back
			# plane stamped two triangles across each upper corner.
			var leg := Rect2(edge_x - t, portal.position.y, 2.0 * t, portal.size.y - t * 0.54)
			var corners := PackedVector2Array([leg.position, Vector2(leg.end.x, leg.position.y),
				leg.end - Vector2(skew, 0.0), Vector2(leg.position.x - skew, leg.end.y)])
			_section_profile(cap, fit, footprint, corners, 0.50, 0.73, CAP_RIB)
		_section_members(cap, fit, footprint, Rect2(portal.position.x, portal.end.y - t * 0.5, portal.size.x, t),
			0.51, 0.73, CAP_RIB)
	# A nested collar and a smaller inset lens/cap are separate solids at the back of one bay.
	# Use the kit's hexagonal crystal section for glass and octagonal machinery collars for metal.
	var centre := Vector2(left + w * (0.38 if glass else 0.63), floor_y + h * (0.36 if glass else 0.47))
	var radius := narrow * (0.11 if glass else 0.12)
	var sides := 6 if glass else 8
	var collar := PackedVector2Array()
	var lens := PackedVector2Array()
	for i in sides:
		var radial := Vector2.from_angle(TAU * float(i) / float(sides))
		collar.append(centre + radial * radius)
		lens.append(centre + radial * radius * 0.56)
	_section_profile(cap, fit, footprint, collar, 0.68, 0.84, CAP_MACHINERY)
	_section_profile(cap, fit, footprint, lens, 0.62, 0.672, CAP_CORE)


static func _section_members(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, strip: Rect2,
		front: float, back: float, role: Color, skew := 0.0) -> void:
	var corners := PackedVector2Array([strip.position, Vector2(strip.end.x, strip.position.y),
		strip.end, Vector2(strip.position.x, strip.end.y)])
	var rise := minf(strip.size.x, strip.size.y) * skew
	corners[1].y += rise
	corners[2].y += rise
	_section_profile(cap, fit, footprint, corners, front, back, role)


static func _section_profile(cap: Dictionary, fit: SectionFit, footprint: PackedVector2Array, profile: PackedVector2Array,
		front: float, back: float, role: Color) -> void:
	for clipped in Geometry2D.intersect_polygons(footprint, profile):
		_section_loft(cap, fit, clipped, front, back, role, true)


static func _section_loft(cap: Dictionary, fit: SectionFit, ring: PackedVector2Array, front: float, back: float, role: Color,
		whole := false) -> bool:
	# Godot culls clockwise. Keep the volume's outward normals even if the
	# source loop or its clipping op returned the opposite winding.
	if whole and Geometry2D.is_polygon_clockwise(ring) != (fit.x.cross(fit.y).dot(fit.inward) < 0.0):
		ring = ring.duplicate()
		ring.reverse()
	var tris := Geometry2D.triangulate_polygon(ring)
	if tris.is_empty(): return false
	var a := PackedVector3Array()
	var b := PackedVector3Array()
	for p in ring:
		a.append(fit.point(p, front))
		b.append(fit.point(p, back))
	var cap_v: PackedVector3Array = cap["v"]
	var first := cap_v.size()
	for i in range(0, tris.size(), 3):
		var rev := whole and fit.x.cross(fit.y).dot(fit.inward) < 0.0
		var j := tris[i + (2 if rev else 1)]
		var k := tris[i + (1 if rev else 2)]
		_section_tri(cap, fit, a[tris[i]], a[j], a[k], role, front, front, front)
		_section_tri(cap, fit, b[tris[i]], b[k], b[j], role, back, back, back)
	cap_v = cap["v"]
	if cap_v.size() == first: return false
	for i in ring.size():
		var j := (i + 1) % ring.size()
		_section_tri(cap, fit, a[i], b[i], b[j], role, front, back, back)
		_section_tri(cap, fit, a[i], b[j], a[j], role, front, back, front)
	# Keep a fitted module only when all of its faces fit. A clipped face cannot be left open.
	cap_v = cap["v"]
	if whole and cap_v.size() - first != (tris.size() + ring.size() * 3) * 2:
		cap_v.resize(first)
		cap["v"] = cap_v
		var cap_n: PackedVector3Array = cap["n"]
		cap_n.resize(first)
		cap["n"] = cap_n
		var cap_c: PackedColorArray = cap["c"]
		cap_c.resize(first)
		cap["c"] = cap_c
		return false
	return true


static func _section_tri(cap: Dictionary, fit: SectionFit, a: Vector3, b: Vector3, c: Vector3,
		role: Color, da: float, db: float, dc: float) -> void:
	if fit.inside(a) and fit.inside(b) and fit.inside(c) and fit.inside((a + b + c) / 3.0):
		_cap_tri(cap, a, b, c, Color(role.r, role.g, da), Color(role.r, role.g, db), Color(role.r, role.g, dc))


static func _section_bone(cap: Dictionary, fit: SectionFit, polygon: PackedVector2Array, rect: Rect2, narrow: float) -> void:
	for level: float in [0.32, 0.62]:
		var h := rect.position.y + rect.size.y * level
		var crossings := PackedFloat32Array()
		for i in polygon.size():
			var a := polygon[i]
			var b := polygon[(i + 1) % polygon.size()]
			if (a.y <= h and b.y > h) or (b.y <= h and a.y > h):
				crossings.append(lerpf(a.x, b.x, (h - a.y) / (b.y - a.y)))
		crossings.sort()
		for i in range(0, crossings.size() - 1, 2):
			var lo := crossings[i]
			var hi := crossings[i + 1]
			var wa := minf(narrow * 0.024, minf((hi - lo) * 0.045, fit.depth * 0.08))
			var a := fit.point(Vector2(lerpf(lo, hi, 0.13), h), 0.65)
			var m := fit.point(Vector2(lerpf(lo, hi, 0.48), h), 0.38)
			var b := fit.point(Vector2(lerpf(lo, hi, 0.87), h), 0.72)
			_cap_bone(cap, a, m, -fit.inward, wa, wa * 1.22)
			_cap_bone(cap, m, b, -fit.inward, wa * 1.22, wa * 0.64)


static func _cap_lit_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, facing: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	if (c - a).cross(b - a).dot(facing) < 0.0:
		_cap_tri(cap, a, c, b, ca, cc, cb)
	else:
		_cap_tri(cap, a, b, c, ca, cb, cc)


static func _cap_tri(cap: Dictionary, a: Vector3, b: Vector3, c: Vector3, color: Color,
		color_b := Color.TRANSPARENT, color_c := Color.TRANSPARENT) -> void:
	var n := (c - a).cross(b - a)   # Godot's front face is clockwise.
	if not a.is_finite() or not b.is_finite() or not c.is_finite() or n.length_squared() < 1e-20: return
	n = n.normalized()
	var cap_v: PackedVector3Array = cap["v"]
	var cap_n: PackedVector3Array = cap["n"]
	var cap_c: PackedColorArray = cap["c"]
	cap_v.append(a)
	cap_v.append(b)
	cap_v.append(c)
	cap_n.append(n)
	cap_n.append(n)
	cap_n.append(n)
	cap_c.append(color)
	cap_c.append(color if color_b.a == 0.0 else color_b)
	cap_c.append(color if color_c.a == 0.0 else color_c)
	cap["v"] = cap_v
	cap["n"] = cap_n
	cap["c"] = cap_c


# Stage 7's Interior Kit V2 uses one trim repeat per 5.5 percent of hull length.
static func _section_texel_scale(length: float) -> float:
	return 1.0 / maxf(length * 0.055, 0.001)


# RMS texels per unit over the hull skin's mapped world area. Ignore
# degenerate triangles but count valid geometry with zero UV area.
static func _hull_texel_density(surfs: Array, pixels: float, abort: CutAbort = null) -> float:
	if pixels <= 0.0: return 0.0
	var area := 0.0
	var uv_area := 0.0
	for sd: Dictionary in surfs:
		if not bool(sd.get("skin", false)): continue
		var arr: Array = sd["arrays"]
		if not arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array: continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var xf: Transform3D = sd.get("xf", Transform3D.IDENTITY)
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array(range(v.size()))
		for i in range(0, idx.size(), 3):
			if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return 0.0
			var a := idx[i]
			var b := idx[i + 1]
			var c := idx[i + 2]
			var measure := (xf.basis * (v[b] - v[a])).cross(xf.basis * (v[c] - v[a])).length()
			if measure <= 1e-12: continue
			area += measure
			uv_area += absf((uv[b] - uv[a]).cross(uv[c] - uv[a]))
	return pixels * sqrt(uv_area / area) if area > 0.0 else 0.0


# A dominant-axis chart cannot collapse on the face it describes. Keep the chart
# in ship space, so neighbouring triangles on a flat deck sample the same trim.
static func _section_chart(n: Vector3) -> Vector2i:
	var a := n.abs()
	if a.x >= maxf(a.y, a.z): return Vector2i(2, 1)
	return Vector2i(0, 2 if a.y >= a.z else 1)


static func _section_frame(n: Vector3, u: Vector3, v: Vector3) -> Vector4:
	var t := u.slide(n).normalized()
	if t.length_squared() < 0.5: t = n.cross(v).normalized()
	return Vector4(t.x, t.y, t.z, -1.0 if n.cross(t).dot(v) < 0.0 else 1.0)


# Issue 3599: compute scalar-double longest-edge residual-cancelled UVs for sub-texel and
# extreme-aspect slivers so 32-bit PackedVector2Array storage keeps ~15 digits of along-edge
# apex precision (exact double-precision stretch ~1.000000). A bounded 5-entry 1-ULP parity
# tie-break resolves float32 subtraction ties on 1-ULP triangles without moving away from
# exact isometry or running on normal slivers.
static func _section_sliver_uvs(va: Vector3, vb: Vector3, vc: Vector3, ref_n: Vector3, scale: float, out_uv: PackedVector2Array) -> Vector3:
	var ax: float = float(va.x)
	var ay: float = float(va.y)
	var az: float = float(va.z)
	var bx: float = float(vb.x)
	var by: float = float(vb.y)
	var bz: float = float(vb.z)
	var cx: float = float(vc.x)
	var cy: float = float(vc.y)
	var cz: float = float(vc.z)
	var abx: float = bx - ax
	var aby: float = by - ay
	var abz: float = bz - az
	var acx: float = cx - ax
	var acy: float = cy - ay
	var acz: float = cz - az
	var bcx: float = cx - bx
	var bcy: float = cy - by
	var bcz: float = cz - bz
	var d_ab2: float = abx * abx + aby * aby + abz * abz
	var d_ac2: float = acx * acx + acy * acy + acz * acz
	var d_bc2: float = bcx * bcx + bcy * bcy + bcz * bcz
	var k0: int = 0
	var k1: int = 1
	var k2: int = 2
	var e1x: float = abx
	var e1y: float = aby
	var e1z: float = abz
	var e2x: float = acx
	var e2y: float = acy
	var e2z: float = acz
	var max_e2: float = d_ab2
	if d_bc2 > max_e2 and d_bc2 >= d_ac2:
		k0 = 1
		k1 = 2
		k2 = 0
		e1x = bcx
		e1y = bcy
		e1z = bcz
		e2x = -abx
		e2y = -aby
		e2z = -abz
		max_e2 = d_bc2
	elif d_ac2 > max_e2:
		k0 = 2
		k1 = 0
		k2 = 1
		e1x = -acx
		e1y = -acy
		e1z = -acz
		e2x = -bcx
		e2y = -bcy
		e2z = -bcz
		max_e2 = d_ac2
	if max_e2 <= 1e-60:
		out_uv[0] = Vector2.ZERO
		out_uv[1] = Vector2.ZERO
		out_uv[2] = Vector2.ZERO
		return Vector3.ZERO
	var run: float = sqrt(max_e2)
	var ux: float = e1x / run
	var uy: float = e1y / run
	var uz: float = e1z / run
	var d0: float = e2x * ux + e2y * uy + e2z * uz
	var d1: float = run - d0
	var alpha: float = d0 / run
	var rx: float = e1y * e2z - e1z * e2y
	var ry: float = e1z * e2x - e1x * e2z
	var rz: float = e1x * e2y - e1y * e2x
	var rise: float = sqrt(rx * rx + ry * ry + rz * rz) / run
	var sign_h: float = 1.0 if (rx * float(ref_n.x) + ry * float(ref_n.y) + rz * float(ref_n.z)) >= 0.0 else -1.0
	var v_apex: float = sign_h * rise * scale
	var base_uv0: Vector2 = Vector2(-d0 * scale, 0.0)
	var base_uv1: Vector2 = Vector2(d1 * scale, 0.0)
	var u0_f32: float = float(base_uv0.x)
	var u1_f32: float = float(base_uv1.x)
	var u_apex0: float = (u1_f32 - u0_f32) * alpha + u0_f32
	var base_uv2: Vector2 = Vector2(u_apex0, v_apex)
	out_uv[k0] = base_uv0
	out_uv[k1] = base_uv1
	out_uv[k2] = base_uv2
	var ab32: Vector3 = vb - va
	var ac32: Vector3 = vc - va
	var area32: float = ab32.cross(ac32).length()
	if area32 <= 1e-12 or scale <= 0.0:
		return Vector3(ux, uy, uz)
	var run32: float = ab32.length()
	var rise32: float = area32 / run32
	var inv_run32: float = 1.0 / run32
	var proj32: float = ac32.dot(ab32 / run32)
	# 0.75 * 2^-23 lies strictly inside [0.75, 1.5) ULPs for every normal float32 mantissa in [1, 2).
	var step0: float = absf(u0_f32) * 8.940696716308594e-8
	var step1: float = absf(u1_f32) * 8.940696716308594e-8
	var best_r: float = INF
	var best_uv0: Vector2 = base_uv0
	var best_uv1: Vector2 = base_uv1
	var best_uv2: Vector2 = base_uv2
	for step: int in 5:
		var cand_uv0: Vector2 = base_uv0
		var cand_uv1: Vector2 = base_uv1
		var cand_uv2: Vector2 = base_uv2
		if step > 0:
			var s0: float = 0.0
			var s1: float = 0.0
			if step == 1: s1 = 1.0
			elif step == 2: s0 = 1.0
			elif step == 3: s1 = -1.0
			else: s0 = -1.0
			cand_uv0 = Vector2(u0_f32 + s0 * step0, 0.0)
			cand_uv1 = Vector2(u1_f32 + s1 * step1, 0.0)
			var cl: float = -float(cand_uv0.x)
			var cr: float = float(cand_uv1.x)
			var ca: float = (cl + cr) * alpha - cl
			cand_uv2 = Vector2(ca, v_apex)
			out_uv[k0] = cand_uv0
			out_uv[k1] = cand_uv1
			out_uv[k2] = cand_uv2
		var sv: Vector2 = (out_uv[1] - out_uv[0]) * inv_run32
		var tv: Vector2 = ((out_uv[2] - out_uv[0]) - sv * proj32) / rise32
		var det: float = absf(sv.cross(tv))
		var sum_sq: float = sv.length_squared() + tv.length_squared()
		var best_sq: float = 0.5 * (sum_sq + sqrt(maxf(0.0, sum_sq * sum_sq - 4.0 * det * det)))
		var worst: float = det / sqrt(maxf(best_sq, 1e-24))
		var ratio: float = sqrt(maxf(best_sq, 0.0)) / maxf(worst, 1e-24)
		if is_finite(worst) and worst >= scale * 0.5 and ratio < best_r:
			best_r = ratio
			best_uv0 = cand_uv0
			best_uv1 = cand_uv1
			best_uv2 = cand_uv2
			if best_r <= 1.15 and worst >= scale * 0.90:
				break
	out_uv[k0] = best_uv0
	out_uv[k1] = best_uv1
	out_uv[k2] = best_uv2
	return Vector3(ux, uy, uz)


static func _section_cap_charts(arr: Array, scale: float, abort: CutAbort, exact := false) -> void:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var uv := PackedVector2Array()
	var tangents := PackedFloat32Array()
	uv.resize(verts.size())
	tangents.resize(verts.size() * 4)
	var sliver_uv := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	for i in range(0, verts.size(), 3):
		if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return
		var axes := _section_chart(normals[i])
		var u := Vector3.ZERO
		var v := Vector3.ZERO
		u[axes.x] = 1.0
		v[axes.y] = 1.0
		var origin := Vector3.ZERO
		var phase := Vector2.ZERO
		var local_frame := false
		if exact:
			u = u.slide(normals[i]).normalized()
			v = normals[i].cross(u)
			origin = verts[i]
			var ab := verts[i + 1] - origin
			var ac := verts[i + 2] - origin
			var max_edge_sq := maxf(ab.length_squared(), maxf(ac.length_squared(), (ac - ab).length_squared()))
			var cross_v := ab.cross(ac)
			var area_sq := cross_v.length_squared()
			# Issue 3599: center phase in [-0.5, 0.5) on normal triangles, and project sub-texel or
			# extreme-aspect slivers onto a scalar-double longest-edge residual-cancelled UV frame so
			# diagonal long runs never cancel the short altitude or introduce along-edge shear.
			if area_sq > 0.0 and area_sq * scale * scale >= max_edge_sq * 1e-8 and area_sq >= max_edge_sq * max_edge_sq * 1e-8:
				phase = Vector2(fposmod(origin.dot(u) * scale + 0.5, 1.0) - 0.5, fposmod(origin.dot(v) * scale + 0.5, 1.0) - 0.5)
			else:
				local_frame = true
				var sliver_u: Vector3 = _section_sliver_uvs(origin, verts[i + 1], verts[i + 2], normals[i], scale, sliver_uv)
				if sliver_u.length_squared() > 0.5:
					u = sliver_u
					var vn := normals[i].cross(u)
					if vn.length_squared() > 1e-12: v = vn.normalized()
		var t := _section_frame(normals[i], v.cross(normals[i]) * signf(v.cross(normals[i]).dot(u)), v)
		if local_frame:
			uv[i] = sliver_uv[0]
			uv[i + 1] = sliver_uv[1]
			uv[i + 2] = sliver_uv[2]
			for j in range(i, i + 3):
				for k in 4: tangents[j * 4 + k] = t[k]
		else:
			for j in range(i, i + 3):
				var p := verts[j] - origin
				uv[j] = (Vector2(p.dot(u), p.dot(v)) if exact else Vector2(p[axes.x], p[axes.y])) * scale + phase
				for k in 4: tangents[j * 4 + k] = t[k]
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TANGENT] = tangents


# Preserve the artist's trim on good triangles. Legacy exports with all-zero UVs,
# and individual broken UV faces in newer exports, get a real local chart instead.
# Split only the corners that need a different frame. Positions and triangle order stay put.
static func _section_room_charts(arr: Array, scale: float, project: bool, abort: CutAbort, exact := false) -> bool:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var count := verts.size()
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array else PackedVector3Array()
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array else PackedVector2Array()
	var tangents: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array else PackedFloat32Array()
	var colors: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] is PackedColorArray else PackedColorArray()
	var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] is PackedVector2Array else PackedVector2Array()
	var has_uv := uv.size() == verts.size()
	var has_tangents := tangents.size() == verts.size() * 4 and normals.size() == verts.size()
	normals.resize(verts.size())
	uv.resize(verts.size())
	tangents.resize(verts.size() * 4)
	var sliver_uv := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	for i in range(0, indices.size(), 3):
		if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return false
		var ia := indices[i]
		var ib := indices[i + 1]
		var ic := indices[i + 2]
		var ab := verts[ib] - verts[ia]
		var ac := verts[ic] - verts[ia]
		var n := ac.cross(ab).normalized()
		if n.is_zero_approx(): continue
		var ub := uv[ib] - uv[ia]
		var uc := uv[ic] - uv[ia]
		var det := ub.cross(uc)
		var chart := project or not has_uv or not is_finite(det) or absf(det) < 1e-10
		if not chart and has_tangents:
			var valid := true
			for id: int in [ia, ib, ic]:
				var t := Vector3(tangents[id * 4], tangents[id * 4 + 1], tangents[id * 4 + 2])
				if not t.is_finite() or t.slide(normals[id]).length_squared() < 0.25:
					valid = false
					break
			if valid: continue
		var axes := _section_chart(n)
		var u := Vector3.ZERO
		var v := Vector3.ZERO
		if chart:
			u[axes.x] = 1.0
			v[axes.y] = 1.0
			if exact:
				u = u.slide(n).normalized()
				v = n.cross(u)
			else:
				u = v.cross(n) * signf(v.cross(n).dot(u))
		else:
			u = (ab * uc.y - ac * ub.y) * signf(det)
			v = (ac * ub.x - ab * uc.x) * signf(det)
		var phase := Vector2.ZERO
		var local_frame := false
		if exact and chart:
			var origin := verts[ia]
			var max_edge_sq := maxf(ab.length_squared(), maxf(ac.length_squared(), (ac - ab).length_squared()))
			var cross_v := ab.cross(ac)
			var area_sq := cross_v.length_squared()
			if area_sq > 0.0 and area_sq * scale * scale >= max_edge_sq * 1e-8 and area_sq >= max_edge_sq * max_edge_sq * 1e-8:
				phase = Vector2(fposmod(origin.dot(u) * scale + 0.5, 1.0) - 0.5, fposmod(origin.dot(v) * scale + 0.5, 1.0) - 0.5)
			else:
				local_frame = true
				var sliver_u: Vector3 = _section_sliver_uvs(origin, verts[ib], verts[ic], n, scale, sliver_uv)
				if sliver_u.length_squared() > 0.5:
					u = sliver_u
					var vn := n.cross(u)
					if vn.length_squared() > 1e-12: v = vn.normalized()
		for j in range(i, i + 3):
			var id := indices[j]
			var p := verts[id]
			var nn := normals[id] if not normals[id].is_zero_approx() else n
			var t := _section_frame(nn, u, v)
			indices[j] = verts.size()
			verts.append(p)
			normals.append(nn)
			if local_frame:
				uv.append(sliver_uv[j - i])
			else:
				var q := p - verts[ia]
				var projected_uv := Vector2(q.dot(u), q.dot(v)) if exact else Vector2(p[axes.x], p[axes.y])
				uv.append(projected_uv * scale + phase if chart else uv[id])
			tangents.append_array(PackedFloat32Array([t.x, t.y, t.z, t.w]))
			if not colors.is_empty(): colors.append(colors[id])
			if not uv2.is_empty(): uv2.append(uv2[id])
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = indices
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TANGENT] = tangents
	if not colors.is_empty(): arr[Mesh.ARRAY_COLOR] = colors
	if not uv2.is_empty(): arr[Mesh.ARRAY_TEX_UV2] = uv2
	return verts.size() != count


static func _cap_bone(cap: Dictionary, a: Vector3, b: Vector3, n: Vector3, wa: float, wb: float) -> void:
	if a.distance_squared_to(b) < 1e-12: return
	var side := (b - a).normalized().cross(n).normalized()
	var up := side.cross((b - a).normalized())
	var ra := PackedVector3Array()
	var rb := PackedVector3Array()
	var col := CAP_RIB
	for i in 6:
		var radial := side * cos(TAU * i / 6.0) + up * sin(TAU * i / 6.0)
		ra.append(a + radial * wa)
		rb.append(b + radial * wb)
	for i in 6:
		var j := (i + 1) % 6
		_cap_tri(cap, ra[i], ra[j], rb[j], col)
		_cap_tri(cap, ra[i], rb[j], rb[i], col)
	for i in range(1, 5):
		_cap_tri(cap, ra[0], ra[i + 1], ra[i], col)
		_cap_tri(cap, rb[0], rb[i], rb[i + 1], col)


# The same on plain arrays, so the worker cut can do it ahead of the death (issue 484 profiling: 2.4 ms per big break on
# the death frame in the sandbox).
static func _piece_sites_in(sp: PackedVector3Array, sn: PackedVector3Array, seeds: PackedVector3Array, cen: Vector3, count: int, plan := {}, index := -1, off_break := 0.0) -> PackedVector3Array:
	var own := 0
	var best := INF
	for i in seeds.size():
		var d := cen.distance_to(seeds[i])
		if d < best:
			best = d
			own = i
	if not plan.is_empty() and index >= 0: own = index
	var cand := PackedVector3Array()
	for i in range(0, sp.size(), maxi(1, sp.size() / 400)):
		var q: Vector3 = sp[i]
		if sn[i].y < 0.25: continue
		var mine := 0
		if not plan.is_empty():
			# issue 484: the plan's own pieces; never a site in the bite (that plating is gone)
			if PLAN._plan_assign(plan, q) != PLAN._plan_main(plan, q): continue
			if off_break > 0.0 and _near_break(plan, q, float(plan["L"]) * off_break): continue
			mine = PLAN._plan_main(plan, q)
		else:
			var bd := INF
			for k in seeds.size():
				var d := q.distance_to(seeds[k])
				if d < bd:
					bd = d
					mine = k
		if mine == own or seeds.size() < 2: cand.append(q)
	var out := PackedVector3Array()
	if cand.is_empty(): return out
	if plan.is_empty():
		out.append(cand[cand.size() / 2])
		while out.size() < count and out.size() < cand.size():
			var far := cand[0]
			var fd := -1.0
			for q in cand:
				var nd := INF
				for o in out: nd = minf(nd, q.distance_to(o))
				if nd > fd:
					fd = nd
					far = q
			out.append(far)
		return out
	# issue 484: not spread as far apart as possible (that made an even ring of blasts); random plating, seeded by the
	# piece, so blasts come in clumps and gaps
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector3i((cen * 100.0).round())) + index
	while out.size() < count:
		out.append(cand[r.randi_range(0, cand.size() - 1)])
	return out


static func _near_break(plan: Dictionary, q: Vector3, reach: float) -> bool:
	var breaks: Array = plan["breaks"]
	for b: Dictionary in breaks:
		if absf(PLAN._break_f(b, q)) < reach: return true
	return false
