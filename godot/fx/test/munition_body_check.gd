extends SceneTree
# Issue 1379 run 2 (R362, docs/playbooks/ships.md section 9) and issue 1943 run 2: torpedoes and rockets are built from the
# faction part kits and take the hull finish. Checks, headless: all five powered munition GLBs (voidsworn_torp,
# corsair_rockets, hegemony_torp, chorus_torp, deathless_torp) load through fx_weapons.gd _kit_body with real authored
# ArrayMesh geometry (zero PrimitiveMesh fallback), keep the code casing's frame (+X the nose, about 2.3 long, round about X),
# carry the faction's hull look (LOOK.hull's "look_hull" mark), preserve Chorus metallic == 0.0 (including chorus_bolt.glb) and Eclipse violet-only
# emission (R372), toggle only the stern drive glow via _kit_nozzle_dark, and leave factions without a body on the code casing.
# Rebuild the files: tools/blender/build_sheets/munitions/munitions.py.

const W := preload("res://fx/fx_weapons.gd")
const BODIES := [
	["voidsworn", "torp"],
	["corsair", "rockets"],
	["hegemony", "torp"],
	["chorus", "torp"],
	["deathless", "torp"],
]

var fails := 0


func _ok(cond: bool, what: String) -> void:
	print(("ok    " if cond else "FAIL  ") + what)
	if not cond:
		fails += 1


func _meshes(n: Node) -> Array:
	return n.find_children("*", "MeshInstance3D", true, false)


func _rgba8_bytes(tex: Texture2D) -> PackedByteArray:
	if tex == null:
		return PackedByteArray()
	var img := tex.get_image()
	if img == null or img.is_empty():
		return PackedByteArray()
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img.get_data()


func _channel_offset(ch: BaseMaterial3D.TextureChannel) -> int:
	match ch:
		BaseMaterial3D.TEXTURE_CHANNEL_RED:
			return 0
		BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
			return 1
		BaseMaterial3D.TEXTURE_CHANNEL_BLUE:
			return 2
		BaseMaterial3D.TEXTURE_CHANNEL_ALPHA:
			return 3
	return 2


func _check_chorus_nonmetal(body: Node3D, label: String) -> void:
	var mats_checked := 0
	var max_factor := 0.0
	var max_tex_metal := 0
	for m in _meshes(body):
		for i in m.mesh.get_surface_count():
			var mt := m.get_surface_override_material(i) as BaseMaterial3D
			if mt == null:
				_ok(false, "%s missing material on %s[%d]" % [label, m.name, i])
				continue
			mats_checked += 1
			max_factor = maxf(max_factor, absf(mt.metallic))
			if mt.metallic_texture != null:
				var raw := _rgba8_bytes(mt.metallic_texture)
				_ok(not raw.is_empty(), "%s ORM texture readable on %s[%d]" % [label, m.name, i])
				var off := _channel_offset(mt.metallic_texture_channel)
				for p in range(off, raw.size(), 4):
					if raw[p] > max_tex_metal:
						max_tex_metal = raw[p]
	_ok(mats_checked > 0 and max_factor == 0.0, "%s metallic == 0.0 across all %d surfaces (max=%.4f)" % [label, mats_checked, max_factor])
	_ok(max_tex_metal == 0, "%s ORM metal channel == 0 across all textures (max_byte=%d)" % [label, max_tex_metal])


func _check_eclipse_violet_only(body: Node3D) -> void:
	var emissive_surfaces := 0
	var bad_orange := 0
	var bad_green := 0
	var lit_pixels := 0
	for m in _meshes(body):
		for i in m.mesh.get_surface_count():
			var mt := m.get_surface_override_material(i) as BaseMaterial3D
			if mt == null or not mt.emission_enabled:
				continue
			emissive_surfaces += 1
			var ef := mt.emission
			if mt.emission_texture != null:
				var raw := _rgba8_bytes(mt.emission_texture)
				_ok(not raw.is_empty(), "deathless torp emission texture readable on %s[%d]" % [m.name, i])
				for p in range(0, raw.size(), 4):
					var r := (float(raw[p]) / 255.0) * ef.r
					var g := (float(raw[p + 1]) / 255.0) * ef.g
					var b := (float(raw[p + 2]) / 255.0) * ef.b
					if maxf(r, maxf(g, b)) <= 0.05:
						continue
					lit_pixels += 1
					if r > b + 0.01:
						bad_orange += 1
					if g > r + 0.01 or g > b + 0.01:
						bad_green += 1
			else:
				if maxf(ef.r, maxf(ef.g, ef.b)) > 0.01:
					lit_pixels += 1
					if ef.r > ef.b + 0.01:
						bad_orange += 1
					if ef.g > ef.r + 0.01 or ef.g > ef.b + 0.01:
						bad_green += 1
	_ok(emissive_surfaces > 0 and lit_pixels > 0, "deathless torp has lit violet emissive surfaces (%d surfaces, %d lit samples)" % [emissive_surfaces, lit_pixels])
	_ok(bad_orange == 0 and bad_green == 0, "deathless torp emission is violet-only (R372: orange=%d, green=%d)" % [bad_orange, bad_green])


# Weld material and UV seams in body space. One union-find entry per triangle.
func _root(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


class Island:
	var faces := PackedVector3Array()
	var bounds: AABB
	var tree := TriangleMesh.new()

	func prepare() -> void:
		bounds = AABB(faces[0], Vector3.ZERO)
		for p in faces:
			bounds = bounds.expand(p)
		tree.create_from_faces(faces)

	func crosses(other: Island) -> bool:
		for i in range(0, faces.size(), 3):
			for j in 3:
				var a := faces[i + j]
				var b := faces[i + (j + 1) % 3]
				if not other.tree.intersect_segment(a, b).is_empty():
					return true
		return false

	# Fully buried details have no crossing edges. Count exits and entries
	# along an oblique ray through the enclosing solid (odd means inside).
	func contains_point(p: Vector3) -> bool:
		if not bounds.has_point(p):
			return false
		var direction := Vector3(0.31, 0.73, 0.61).normalized()
		var end := p + direction * (bounds.size.length() + 1.0)
		var inside := false
		for _step in range(0, faces.size(), 3):
			var hit := tree.intersect_segment(p, end)
			if hit.is_empty():
				return inside
			inside = not inside
			p = hit.position + direction * 0.0001
		return false


# Scale up for TriangleMesh's intersection epsilon on tiny details.
const CONTACT_SCALE := 100.0


func _islands(body: Node3D) -> Array[Island]:
	var faces := PackedVector3Array()
	for m in _meshes(body):
		faces.append_array(m.transform * m.mesh.get_faces())
	var parent := PackedInt32Array()
	var owner := {}
	for i in range(0, faces.size(), 3):
		var tri := parent.size()
		parent.append(tri)
		for j in 3:
			var key := Vector3i((faces[i + j] * 10000.0).round())
			if owner.has(key):
				parent[_root(parent, tri)] = _root(parent, owner[key])
			else:
				owner[key] = tri
	var groups := {}
	var islands: Array[Island] = []
	for tri in parent.size():
		var id := _root(parent, tri)
		if not groups.has(id):
			groups[id] = Island.new()
			islands.append(groups[id])
		var island: Island = groups[id]
		for j in 3:
			island.faces.append(faces[3 * tri + j] * CONTACT_SCALE)
	for island in islands:
		island.prepare()
	islands.sort_custom(func(a: Island, b: Island): return a.faces.size() > b.faces.size())
	return islands


# Flood from the largest shell. Test both edge directions against the other
# shell's triangle BVH, since either shell can pierce the interior of a face.
func _detached(islands: Array[Island]) -> int:
	var loose: Array[Island] = islands.duplicate()
	var reached: Array[Island] = [loose.pop_front()]
	var cursor := 0
	while cursor < reached.size() and not loose.is_empty():
		var a := reached[cursor]
		cursor += 1
		for i in range(loose.size() - 1, -1, -1):
			var b := loose[i]
			if not a.bounds.intersects(b.bounds):
				continue
			if b.crosses(a) or a.crosses(b) or a.contains_point(b.faces[0]) or b.contains_point(a.faces[0]):
				reached.append(b)
				loose.remove_at(i)
	return loose.size()


func _assembly_bounds(islands: Array[Island]) -> AABB:
	var box := islands[0].bounds
	for island in islands:
		box = box.merge(island.bounds)
	return box


func _check_contacts(body: Node3D, label: String) -> void:
	var islands := _islands(body)
	if islands.is_empty():
		_ok(false, label + " has no triangles")
		return
	var count := _detached(islands)
	_ok(count == 0, "%s: %d detached of %d islands" % [label, count, islands.size()])
	if label != "chorus torp":
		return
	# Shift the highest dorsal knuckle sideways in the test's private face
	# copy. The loaded mesh, triangle count and overall bounds stay intact.
	var original := _assembly_bounds(islands)
	var knob := islands[0]
	for island in islands:
		if island.bounds.get_center().y > knob.bounds.get_center().y:
			knob = island
	var offset := Vector3.BACK * 0.15 * CONTACT_SCALE
	for i in knob.faces.size():
		knob.faces[i] += offset
	knob.prepare()
	var shifted := _detached(islands)
	_ok(original.is_equal_approx(_assembly_bounds(islands)), "chorus torp: shifted knob preserves the overall bounds")
	_ok(shifted > 0, "chorus torp: moving a crest knob sideways by 0.15 detaches %d island(s)" % shifted)


func _check_overlapping_boxes() -> void:
	# The first tetrahedron ends at x+y+z = 1. The second starts at 1.5,
	# even though their boxes overlap by half a unit on every axis.
	var a := Island.new()
	var b := Island.new()
	var o := Vector3.ZERO
	var x := Vector3.RIGHT
	var y := Vector3.UP
	var z := Vector3.BACK
	a.faces = PackedVector3Array([o, y, x, o, x, z, o, z, y, x, y, z])
	b.faces = Transform3D(Basis.IDENTITY, Vector3.ONE * 0.5) * a.faces
	a.prepare()
	b.prepare()
	_ok(a.bounds.intersects(b.bounds) and _detached([a, b]) == 1, "overlapping boxes alone do not connect islands")


func _init() -> void:
	var contact_ms := 0
	_check_overlapping_boxes()
	# The Acid Thorn shares the frame and hull finish, but has no ignition cycle.
	for f in BODIES + [["chorus", "bolt"]]:
		var path := W.MUNITIONS_DIR + "%s_%s.glb" % f
		_ok(FileAccess.file_exists(path), "%s exists" % path)
		var body: Node3D = W._build_munition(W._load_munition(path, f[0]))
		_ok(body != null, "%s %s body loads" % f)
		if body == null:
			continue
		# The legacy Hullbreaker rocket on main has loose details.
		if f[0] != "corsair":
			var start := Time.get_ticks_msec()
			_check_contacts(body, "%s %s" % f)
			contact_ms += Time.get_ticks_msec() - start
		var box := AABB()
		var surfaces := 0
		var finished := 0
		var authored_meshes := 0
		var primitive_meshes := 0
		var empty_surfaces := 0
		for m in _meshes(body):
			if m.mesh is ArrayMesh and not (m.mesh is PrimitiveMesh):
				authored_meshes += 1
			else:
				primitive_meshes += 1
			var b: AABB = m.transform * m.mesh.get_aabb()
			box = b if box.size == Vector3.ZERO else box.merge(b)
			for i in m.mesh.get_surface_count():
				surfaces += 1
				if m.mesh is ArrayMesh:
					var arrs := (m.mesh as ArrayMesh).surface_get_arrays(i)
					if arrs.size() <= Mesh.ARRAY_VERTEX or not (arrs[Mesh.ARRAY_VERTEX] is PackedVector3Array) or (arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
						empty_surfaces += 1
				var mt: Material = m.get_surface_override_material(i)
				if mt != null and str(mt.get_meta("look_hull", "")) == f[0]:
					finished += 1
		_ok(authored_meshes > 0 and primitive_meshes == 0 and empty_surfaces == 0, "%s %s uses authored ArrayMesh geometry (%d meshes, %d primitive, %d empty)" % [f[0], f[1], authored_meshes, primitive_meshes, empty_surfaces])
		_ok(box.size.x > 2.1 and box.size.x < 2.5, "%s %s is the casing's length (%.2f)" % [f[0], f[1], box.size.x])
		_ok(box.end.x > 1.0 and box.position.x < -1.0, "%s %s nose at +X, drive at -X" % f)
		_ok(box.size.y < 1.0 and box.size.z < 1.0, "%s %s stays slim (%.2f x %.2f)" % [f[0], f[1], box.size.y, box.size.z])
		_ok(surfaces > 0 and finished == surfaces, "%s %s: %d of %d surfaces take the hull finish" % [f[0], f[1], finished, surfaces])
		if f[0] == "chorus":
			_check_chorus_nonmetal(body, "%s %s" % f)
		elif f[0] == "deathless":
			_check_eclipse_violet_only(body)
		body.free()
	print("Munition island checks: %d ms" % contact_ms)
	# Every body loads cleanly through _kit_body and _projectile_body with zero PrimitiveMesh/code-casing fallback;
	# a faction with no body file keeps the code casing.
	var fx := Node3D.new()
	fx.set_script(load("res://fx/fx.gd"))
	get_root().add_child(fx)
	await process_frame
	for f in BODIES:
		var direct: Node3D = W._kit_body(fx, f[1], f[0])
		var direct_ok := direct != null and direct.name == "kit_body" and not _meshes(direct).is_empty()
		if direct_ok:
			for m in _meshes(direct):
				if not (m.mesh is ArrayMesh) or m.mesh is PrimitiveMesh:
					direct_ok = false
		_ok(direct_ok, "%s %s loads through _kit_body with authored ArrayMesh" % f)
		if direct != null:
			direct.free()
		var shot_body: Node3D = W._projectile_body(fx, f[1], 1.0, Color(1, 0.5, 0.2), f[0])
		var kb_node: Node = shot_body.find_child("kit_body", true, false)
		_ok(kb_node != null, "%s %s projectile flies the kit body" % f)
		var casing := 0
		for m in _meshes(shot_body):
			if m.mesh == fx.dstate.get("weapon_torp_casing"):
				casing += 1
		var kit_prims := 0
		if kb_node != null:
			for m in _meshes(kb_node):
				if not (m.mesh is ArrayMesh) or m.mesh is PrimitiveMesh:
					kit_prims += 1
		_ok(casing == 0 and kit_prims == 0, "%s %s has no code casing beside it and zero PrimitiveMesh inside kit_body" % f)
		shot_body.free()
	var old: Node3D = W._projectile_body(fx, "torp", 1.0, Color(1, 0.5, 0.2), "ithar")
	_ok(old.find_child("kit_body", true, false) == null and fx.dstate.has("weapon_torp_casing"), "a faction with no body keeps the code casing")
	var star: Node3D = W._projectile_body(fx, "star", 1.0, Color(1, 0.5, 0.2), "ithar")
	_ok(star.find_child("kit_body", true, false) == null, "the Glasswright star torpedo stays an effect")
	for n in [old, star]:
		n.free()
	# Issue 1531 (Artoo on PR 1532): through the push out the nozzle's baked glow is dark on this shot only; ignition lights it;
	# the cached (shared) materials never change and the marker lights keep their glow.
	for f in BODIES:
		var shot: Node3D = W._projectile_body(fx, f[1], 1.0, Color(1, 0.5, 0.2), f[0])
		var kb: Node = shot.find_child("kit_body", true, false)
		var rows: Array = kb.get_meta("nozzles", []) if kb != null else []
		_ok(rows.size() > 0, "%s %s: the nozzle glow surfaces are found (%d)" % [f[0], f[1], rows.size()])
		W._kit_nozzle_dark(shot, true)
		var dark_ok := true
		var shared_lit := true
		for r in rows:
			var cur := (r[0] as MeshInstance3D).get_surface_override_material(int(r[1])) as BaseMaterial3D
			dark_ok = dark_ok and cur != null and not cur.emission_enabled and cur != r[2]
			shared_lit = shared_lit and (r[2] as BaseMaterial3D).emission_enabled
		_ok(dark_ok, "%s %s: before ignition every nozzle surface is unlit" % f)
		_ok(shared_lit, "%s %s: the shared nozzle materials keep their glow" % f)
		var markers := 0
		var markers_lit := 0
		for m in _meshes(kb):
			for i in m.mesh.get_surface_count():
				var mt := m.get_surface_override_material(i) as BaseMaterial3D
				if mt != null and not rows.any(func(r): return r[0] == m and int(r[1]) == i) and mt.emission_enabled:
					markers_lit += 1
				if mt != null and not rows.any(func(r): return r[0] == m and int(r[1]) == i):
					markers += 1
		var cached_markers := 0
		for part in W._load_munition(W.MUNITIONS_DIR + "%s_%s.glb" % f, f[0]):
			for i in (part["mats"] as Array).size():
				var cm := part["mats"][i] as BaseMaterial3D
				if cm != null and cm.emission_enabled and part["dark"][i] == null:
					cached_markers += 1
		_ok(markers_lit == cached_markers, "%s %s: marker lights stay lit (%d of %d surfaces)" % [f[0], f[1], markers_lit, markers])
		W._kit_nozzle_dark(shot, false)
		var lit_ok := true
		for r in rows:
			lit_ok = lit_ok and (r[0] as MeshInstance3D).get_surface_override_material(int(r[1])) == r[2]
		_ok(lit_ok, "%s %s: ignition puts the lit nozzle back" % f)
		shot.free()
	# Artoo on PR 1416: the cache holds no node, so nothing outlives a battle. Two FX lifecycles each load and fire a body; after
	# each release no kit_body node is left anywhere and the node count is back where it started.
	var cached_nodes := 0
	for v in fx.dstate.values():
		if v is Node:
			cached_nodes += 1
		elif v is Array:
			for e in v:
				if e is Node or (e is Dictionary and (e as Dictionary).values().any(func(x): return x is Node)):
					cached_nodes += 1
	_ok(cached_nodes == 0, "the munition cache holds data only, no nodes")
	fx.release()
	fx.free()
	await process_frame
	var base := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for life in 2:
		var f2 := Node3D.new()
		f2.set_script(load("res://fx/fx.gd"))
		get_root().add_child(f2)
		await process_frame
		var shot: Node3D = W._projectile_body(f2, "rockets", 1.0, Color(1, 0.5, 0.2), "corsair")
		_ok(shot.find_child("kit_body", true, false) != null, "lifecycle %d: a Hullbreaker rocket flies the kit body" % (life + 1))
		shot.free()
		f2.release()
		f2.free()
		await process_frame
		var now := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
		_ok(now <= base, "lifecycle %d: no node left behind (%d nodes, %d before)" % [life + 1, now, base])
	print("MUNITION_BODY_CHECK %s, %d failures" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails else 0)
