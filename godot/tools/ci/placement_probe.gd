extends RefCounted
# Issue 2861. Test and bench only. The production surface-origin helper from 2533 is not on this base.
const HULL := preload("res://fx/fx_hull.gd")
const WORLD_ROOT := preload("res://tools/ci/world_root.gd")
const TOLERANCE := 0.012
# These are the six exterior pilots named in ship_exteriors_plan.md (2569), not arbitrary ships of each faction.
const PILOTS := {
	"V16_37": ["sunward", "Cruiser"],
	"H10_23": ["meridian", "Battleship"],
	"C14s_23": ["hullbreakers", "Destroyer"],
	"I15_11": ["glasswrights", "Cruiser"],
	"D21_23": ["eclipse", "Cruiser"],
	"B20_11": ["chorus", "Destroyer"],
}


static func game_sized(ship, code: String) -> bool:
	return WORLD_ROOT.at_game_size(ship, WORLD_ROOT.game_length(code, PILOTS[code][1]))


# Independently read the rendered exterior LOD0 triangles, not the physics collider or the sampled attach points.
# The initial frame is the unscaled ShipView above the fitted glb. To measure later, use ship.xf() (not root.global_transform).
static func hull_surface(ship) -> Surface:
	return Surface.new(HULL.faces_of(ship.root, ship.meshes))


static func point_distance(surface: Surface, world_point: Vector3, frame: Transform3D) -> float:
	if not world_point.is_finite():
		return INF
	# Shield transforms may be non-uniform (the ellipsoid fallback). Fit those triangles in game units first.
	return surface.distance_to(frame.affine_inverse() * world_point)


static func shield_surface(ship) -> Surface:
	var shell: MeshInstance3D = ship._shield_mi
	if not is_instance_valid(shell) or shell.mesh == null:
		return Surface.new(PackedVector3Array())
	var faces := shell.mesh.get_faces()
	var local: Transform3D = ship.xf().affine_inverse() * shell.global_transform
	for i in faces.size():
		faces[i] = local * faces[i]
	return Surface.new(faces)


static func off_hull(distance: float, length: float, allowance := 0.0) -> bool:
	return not is_finite(distance) or distance > length * TOLERANCE + allowance


# The triangle distance walk used by attach_check, with the triangles supplied by the caller.
class Surface:
	# Leaves hold runs of triangles. Each parent box covers both children so it can prune an entire branch.
	const LEAF_VERTICES := 48  # 16 triangles
	var faces := PackedVector3Array()
	var box_min := PackedVector3Array()
	var box_max := PackedVector3Array()
	var first_leaf := 0

	func _init(triangles: PackedVector3Array) -> void:
		faces = triangles
		if faces.is_empty():
			return
		var leaves := ceili(float(faces.size()) / LEAF_VERTICES)
		first_leaf = nearest_po2(leaves)
		box_min.resize(2 * first_leaf)
		box_max.resize(2 * first_leaf)
		for leaf in leaves:
			var start := leaf * LEAF_VERTICES
			var lo := faces[start]
			var hi := lo
			for i in range(start + 1, mini(start + LEAF_VERTICES, faces.size())):
				lo = lo.min(faces[i])
				hi = hi.max(faces[i])
			box_min[first_leaf + leaf] = lo
			box_max[first_leaf + leaf] = hi
		# Pad the tree with the last bounds, so empty leaves cannot widen the parent boxes.
		var last_leaf := first_leaf + leaves - 1
		for node in range(last_leaf + 1, 2 * first_leaf):
			box_min[node] = box_min[last_leaf]
			box_max[node] = box_max[last_leaf]
		for node in range(first_leaf - 1, 0, -1):
			var left := node * 2
			box_min[node] = box_min[left].min(box_min[left + 1])
			box_max[node] = box_max[left].max(box_max[left + 1])

	func distance_to(p: Vector3) -> float:
		return INF if faces.is_empty() else sqrt(_nearest_squared(p, 1, INF))

	func _nearest_squared(p: Vector3, node: int, best: float) -> float:
		if node >= first_leaf:
			var start := (node - first_leaf) * LEAF_VERTICES
			for i in range(start, mini(start + LEAF_VERTICES, faces.size()), 3):
				best = minf(best, _triangle_distance_squared(p, faces[i], faces[i + 1], faces[i + 2]))
				if best == 0.0:
					return 0.0
			return best
		# Search the nearer box first to get an upper bound for pruning the farther box.
		var left := node * 2
		var right := left + 1
		var dl := p.distance_squared_to(p.clamp(box_min[left], box_max[left]))
		var dr := p.distance_squared_to(p.clamp(box_min[right], box_max[right]))
		if dr < dl:
			if dr < best:
				best = _nearest_squared(p, right, best)
			if dl < best:
				best = _nearest_squared(p, left, best)
		else:
			if dl < best:
				best = _nearest_squared(p, left, best)
			if dr < best:
				best = _nearest_squared(p, right, best)
		return best

	static func _triangle_distance_squared(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
		var ab := b - a
		var bc := c - b
		var ca := a - c
		var normal := ab.cross(c - a)
		var area_squared := normal.length_squared()
		# The three edge signs say whether the plane projection is inside the triangle.
		if area_squared > 0.0 and ab.cross(p - a).dot(normal) >= 0.0 \
				and bc.cross(p - b).dot(normal) >= 0.0 and ca.cross(p - c).dot(normal) >= 0.0:
			var height := (p - a).dot(normal)
			return height * height / area_squared
		# Outside the face, or on a degenerate triangle, the closest point lies on an edge.
		return minf(_edge_distance_squared(p - a, ab),
			minf(_edge_distance_squared(p - b, bc), _edge_distance_squared(p - c, ca)))

	static func _edge_distance_squared(offset: Vector3, edge: Vector3) -> float:
		var length_squared := edge.length_squared()
		if length_squared == 0.0:
			return offset.length_squared()
		var t := clampf(offset.dot(edge) / length_squared, 0.0, 1.0)
		return (offset - edge * t).length_squared()

