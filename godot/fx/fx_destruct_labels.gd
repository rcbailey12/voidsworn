extends RefCounted
# Stage 7 labels the root mesh per vertex. The ranges describe the export, not
# the current index order after a breach. Only the vertex channel is authoritative.


static func read(contract: Dictionary, seam_count: int) -> Dictionary:
	var v = contract.get("v2")
	if not v is Dictionary or _id(v.get("version"), 3) != 2:
		return {}
	var label = v.get("label")
	if not label is Dictionary or label.get("attribute") != "TEXCOORD_2" or _id(label.get("channel"), 1) != 0:
		return {}
	for key in ["segments", "joints", "legal", "joint_faces", "rooms"]:
		if not v.get(key) is Array:
			return {}
	var owners = v.get("owners")
	if not owners is Dictionary or not owners.get("turrets") is Dictionary or not owners.get("doors") is Dictionary:
		return {}
	for key in ["turrets", "doors"]:
		for owner in owners[key].values():
			if _id(owner, v["segments"].size()) < 0:
				return {}
	var ns: int = v["segments"].size()
	if ns < 2 or v["joints"].size() != seam_count or v["legal"].is_empty():
		return {}
	for i in ns:
		var row = v["segments"][i]
		if not row is Dictionary or _id(row.get("id"), ns) != i or not row.get("x") is Array or row["x"].size() != 2:
			return {}
		for x in row["x"]:
			if not (x is float or x is int) or not is_finite(float(x)):
				return {}
		var bits = row.get("bits")
		if not bits is Array or bits.size() != seam_count:
			return {}
		for bit in bits:
			if _id(bit, 2) < 0:
				return {}
	var edges := {}
	for i in seam_count:
		var row = v["joints"][i]
		if not row is Dictionary or _id(row.get("id"), seam_count) != i or _id(row.get("seam"), seam_count) != i or not row.get("pairs") is Array:
			return {}
		for pair in row["pairs"]:
			if not pair is Array or pair.size() != 2:
				return {}
			var a := _id(pair[0], ns)
			var b := _id(pair[1], ns)
			if a < 0 or b <= a or edges.has(Vector2i(a, b)):
				return {}
			if v["segments"][a]["bits"][i] == v["segments"][b]["bits"][i]:
				return {}
			edges[Vector2i(a, b)] = i
	var faces := {}
	for face in v["joint_faces"]:
		if not face is Dictionary or not face.get("node") is String or String(face["node"]).is_empty():
			return {}
		var a := _id(face.get("segment"), ns)
		var b := _id(face.get("other"), ns)
		var j := _id(face.get("joint"), seam_count)
		var edge := Vector2i(mini(a, b), maxi(a, b))
		if a < 0 or b < 0 or j < 0 or edges.get(edge, -1) != j or faces.has(Vector2i(a, b)):
			return {}
		faces[Vector2i(a, b)] = face["node"]
	for pair: Vector2i in faces:
		if not faces.has(Vector2i(pair.y, pair.x)) or faces[pair] == faces[Vector2i(pair.y, pair.x)]:
			return {}
	for opened in v["legal"]:
		if not opened is Array:
			return {}
		var seen := {}
		for j in opened:
			var id := _id(j, seam_count)
			if id < 0 or seen.has(id):
				return {}
			seen[id] = true
		var groups := group(v, opened)
		if groups.size() > 3 or (opened.is_empty() and groups.size() != 1):
			return {}
		# A joint between pieces must have a face on the skin. Some pairs
		# only meet inside the hull and do not have their own face strip.
		var piece := piece_ids(groups, ns)
		var split_joints := {}
		var faced_joints := {}
		for pair: Vector2i in edges:
			if piece[pair.x] == piece[pair.y]:
				continue
			split_joints[edges[pair]] = true
			if faces.has(pair):
				faced_joints[edges[pair]] = true
		for joint in split_joints:
			if not faced_joints.has(joint):
				return {}
	for room in v["rooms"]:
		if not room is Dictionary or _id(room.get("segment"), ns) < 0 or not room.get("role") is String:
			return {}
	return v


static func _id(value: Variant, limit: int) -> int:
	if not (value is int or value is float):
		return -1
	var f := float(value)
	if not is_finite(f) or f < 0.0 or f >= float(limit) or f != floorf(f):
		return -1
	return int(f)


# Connected components after removing the open edges. Pieces are in stern-to-bow
# order, like the existing death layout, even though exported IDs are bow first.
static func group(v: Dictionary, opened: Array) -> Array:
	var open_ids := PackedInt32Array()
	for id in opened:
		open_ids.append(int(id))
	var parent := PackedInt32Array()
	for i in v["segments"].size():
		parent.append(i)
	for joint in v["joints"]:
		if int(joint["id"]) in open_ids:
			continue
		for pair in joint["pairs"]:
			var a := _leader(parent, int(pair[0]))
			var b := _leader(parent, int(pair[1]))
			parent[a] = b
	var by_root := {}
	for i in parent.size():
		(by_root.get_or_add(_leader(parent, i), []) as Array).append(i)
	var groups: Array = by_root.values()
	groups.sort_custom(func(a: Array, b: Array) -> bool:
		var ax := extent(v, a)
		var bx := extent(v, b)
		if ax.x + ax.y != bx.x + bx.y:
			return ax.x + ax.y < bx.x + bx.y
		if ax.x != bx.x:
			return ax.x < bx.x
		return a[0] > b[0])
	return groups


static func _leader(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		i = parent[i]
	return i


static func extent(v: Dictionary, ids: Array) -> Vector2:
	var x := Vector2(INF, -INF)
	for id in ids:
		var span: Array = v["segments"][id]["x"]
		x.x = minf(x.x, span[0])
		x.y = maxf(x.y, span[1])
	return x


static func piece_ids(groups: Array, count: int) -> PackedInt32Array:
	var piece := PackedInt32Array()
	piece.resize(count)
	for i in groups.size():
		for id in groups[i]:
			piece[id] = i
	return piece


static func choose(v: Dictionary, limit: int, distances: PackedFloat32Array) -> Array:
	var best: Array = []
	var cost := INF
	for candidate: Array in v["legal"]:
		if candidate.size() > limit or candidate.size() < best.size():
			continue
		var score := 0.0
		for j in candidate:
			score += distances[int(j)]
		if candidate.size() > best.size() or score < cost:
			best = candidate
			cost = score
	return best


# Runs on the cut worker. Every referenced vertex must have an exact segment,
# even on two labels that currently share one piece. Reject the whole split on
# mixed or missing labels rather than silently losing a wound or a room.
static func triangles(arr: Array, fmt: int, piece: PackedInt32Array, cancelled: Callable) -> PackedInt32Array:
	var out := PackedInt32Array()
	if arr.size() != Mesh.ARRAY_MAX or not arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return out
	if (fmt & Mesh.ARRAY_FORMAT_CUSTOM0) == 0:
		return out
	if ((fmt >> Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) & Mesh.ARRAY_FORMAT_CUSTOM_MASK) != Mesh.ARRAY_CUSTOM_RG_FLOAT:
		return out
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var count: int = verts.size()
	var raw_labels: Variant = arr[Mesh.ARRAY_CUSTOM0]
	if not raw_labels is PackedFloat32Array:
		return out
	var labels: PackedFloat32Array = raw_labels
	if labels.size() != count * 2:
		return out
	var raw_idx: Variant = arr[Mesh.ARRAY_INDEX]
	var idx := PackedInt32Array()
	if raw_idx is PackedInt32Array:
		idx = raw_idx
	var indexed: bool = not idx.is_empty()
	var corners: int = idx.size() if indexed else count
	if corners == 0 or corners % 3 != 0:
		return out
	out.resize(corners / 3)
	for t in range(0, corners, 3):
		if (t & 1023) == 0 and cancelled.is_valid() and bool(cancelled.call()):
			return PackedInt32Array()
		var a: int = idx[t] if indexed else t
		var b: int = idx[t + 1] if indexed else t + 1
		var c: int = idx[t + 2] if indexed else t + 2
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= count:
			return PackedInt32Array()
		var id := _id(labels[a * 2], piece.size())
		var id_f := float(id)
		if id < 0 or labels[b * 2] != id_f or labels[c * 2] != id_f:
			return PackedInt32Array()
		out[t / 3] = -1 if a == b or b == c or c == a else piece[id]   # breach's removed triangles
	return out
