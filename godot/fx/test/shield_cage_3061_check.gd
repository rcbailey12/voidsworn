extends SceneTree
# Issue 3061 (R554, RULEBOOK 6.11): the shield cage.
#  1. Shape, on a hull with a thin waist and a thin mast (and on real ships with --glb): the cage stands clear of every
#     hull face (minimum, 5th percentile, median and largest clearance as a share of the cross span), no hull corner
#     lies outside it, and it is smoother than the old fitted shell (angle between neighbouring faces).
#  2. Rest: a shielded ship draws no shield at rest (no mesh shown, so no light added).
#  3. Hit: only the struck side lights (the shader's mask, mirrored here on every cage vertex), and a weak shield's
#     ripple is tighter and hotter. The shader text is checked so the mirror stays honest.
#  4. Collapse: 1.225 s close kept, no whole-cage fill; the old shell stays reachable by VS_SHIELD_LOOK=fitted.
#  5. Cache: the cage's shape parameters are in the skin key, so an old skin is never reused.
# Real ships: godot --headless --path godot --script res://fx/test/shield_cage_3061_check.gd -- --glb A.glb --glb B.glb
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const SHIELD_CACHE := preload("res://fx/fx_shield_cache.gd")

var failures := 0


func _init() -> void:
	# real hulls take minutes in GDScript (both bakes and the clearance search per hull)
	GUARD.arm(self, "shield_cage_3061_check", 1800.0 if "--glb" in OS.get_cmdline_user_args() else 240.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


# ---------------------------------------------------------------- shape metrics

static func _closest_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	# Ericson, Real-Time Collision Detection 5.1.5
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0: return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3: return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6: return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var denom := 1.0 / (va + vb + vc)
	return a + ab * (vb * denom) + ac * (vc * denom)


# Clearance of every cage vertex from the hull (exact closest point on the hull triangles, bucketed on a grid of cell
# `reach`; a vertex with no triangle within reach counts as reach).
static func _clearances(hull: PackedVector3Array, verts: PackedVector3Array, reach: float) -> PackedFloat32Array:
	var grid := {}
	for t in range(0, hull.size(), 3):
		var lo := hull[t].min(hull[t + 1]).min(hull[t + 2])
		var hi := hull[t].max(hull[t + 1]).max(hull[t + 2])
		var a := Vector3i((lo / reach).floor())
		var b := Vector3i((hi / reach).floor())
		for x in range(a.x, b.x + 1):
			for y in range(a.y, b.y + 1):
				for z in range(a.z, b.z + 1):
					var k := Vector3i(x, y, z)
					if not grid.has(k):
						grid[k] = []
					(grid[k] as Array).append(t)
	# at most about 5000 cage points, spread evenly over the mesh order (GDScript is slow on a real hull)
	var every := maxi(1, verts.size() / 5000)
	var out := PackedFloat32Array()
	out.resize((verts.size() + every - 1) / every)
	for i in range(0, verts.size(), every):
		var p := verts[i]
		var c := Vector3i((p / reach).floor())
		var best := reach * reach
		var seen := {}
		for x in range(c.x - 1, c.x + 2):
			for y in range(c.y - 1, c.y + 2):
				for z in range(c.z - 1, c.z + 2):
					var list = grid.get(Vector3i(x, y, z))
					if list == null:
						continue
					for t in list:
						if seen.has(t):
							continue
						seen[t] = true
						var q := _closest_on_tri(p, hull[t], hull[t + 1], hull[t + 2])
						best = minf(best, p.distance_squared_to(q))
		out[i / every] = sqrt(best)
	return out


# Hull corners that ray parity reads as outside the cage (+x and +y rays, both must read even). Parity alone also
# misreads a corner where a ray grazes a cage seam or vertex, so each one is then settled by _side (Artoo on PR 3091).
static func _strays(hull: PackedVector3Array, cage: TriangleMesh, every: int) -> PackedInt32Array:
	var found := PackedInt32Array()
	for i in range(0, hull.size(), every):
		var out := 0
		for dir in [Vector3(1, 0.013, 0.007), Vector3(0.011, 1, 0.017)]:
			var start := hull[i]
			var crossings := 0
			for n in 64:
				var h := cage.intersect_ray(start, dir)
				if h.is_empty():
					break
				crossings += 1
				start = (h["position"] as Vector3) + dir * 1e-3
			if crossings % 2 == 0:
				out += 1
		if out == 2:
			found.append(i)
	return found


# Which side of the cage a point is on, from its nearest cage surface: the outward pseudo-normal (the outward normals of
# every cage triangle tied for nearest, so a nearest point on an edge or vertex reads right) against the offset to the
# point. Returns {"outside": bool, "depth": signed distance, outside positive}. Exact, and independent of ray seams.
static func _side(p: Vector3, cv: PackedVector3Array, ci: PackedInt32Array, orient: float) -> Dictionary:
	var best := INF
	var near: Array[int] = []
	for t in range(0, ci.size(), 3):
		var q := _closest_on_tri(p, cv[ci[t]], cv[ci[t + 1]], cv[ci[t + 2]])
		var d := p.distance_squared_to(q)
		if d < best - 1e-12:
			best = d
			near = [t]
		elif d <= best + 1e-12:
			near.append(t)
	var n := Vector3.ZERO
	var q0 := _closest_on_tri(p, cv[ci[near[0]]], cv[ci[near[0] + 1]], cv[ci[near[0] + 2]])
	for t in near:
		n += (cv[ci[t + 1]] - cv[ci[t]]).cross(cv[ci[t + 2]] - cv[ci[t]]).normalized() * orient
	var side := (p - q0).dot(n)
	return {"outside": side > 0.0, "depth": sqrt(best) * (1.0 if side > 0.0 else -1.0), "q": q0}


# +1 when the cage's triangle winding faces out (positive signed volume), -1 when it faces in.
static func _orient(cv: PackedVector3Array, ci: PackedInt32Array) -> float:
	var vol := 0.0
	for t in range(0, ci.size(), 3):
		vol += cv[ci[t]].dot(cv[ci[t + 1]].cross(cv[ci[t + 2]]))
	return 1.0 if vol >= 0.0 else -1.0


# A shot from far outside along `dir` (pointing in) aimed at hull corner p: the first thing it meets is the cage, ahead
# of p. Returns the gap between that cage hit and p along the shot (negative or -INF when the cage is missed or behind
# p). Its own brute-force ray test over every cage triangle, with a small edge tolerance, so a shot through a seam or a
# vertex still counts as a hit (TriangleMesh.intersect_ray can slip between two triangles on an exact edge).
static func _shot_gap(p: Vector3, dir: Vector3, cv: PackedVector3Array, ci: PackedInt32Array, far: float) -> float:
	var o := p - dir * far
	var best := INF
	for t in range(0, ci.size(), 3):
		var a := cv[ci[t]]
		var e1 := cv[ci[t + 1]] - a
		var e2 := cv[ci[t + 2]] - a
		var pv := dir.cross(e2)
		var det := e1.dot(pv)
		if absf(det) < 1e-20:
			continue
		var inv := 1.0 / det
		var tv := o - a
		var u := tv.dot(pv) * inv
		if u < -1e-6 or u > 1.0 + 1e-6:
			continue
		var qv := tv.cross(e1)
		var w := dir.dot(qv) * inv
		if w < -1e-6 or u + w > 1.0 + 1e-6:
			continue
		var d := e2.dot(qv) * inv
		if d > 0.0 and d < best:
			best = d
	if best == INF:
		return -INF
	return far - best


# Angles (degrees) between the normals of faces that share an edge.
static func _dihedrals(arrays: Array) -> PackedFloat32Array:
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var normals := PackedVector3Array()
	var areas := PackedFloat32Array()
	var edges := {}
	var total := 0.0
	for t in range(0, idx.size(), 3):
		var n := (v[idx[t + 2]] - v[idx[t]]).cross(v[idx[t + 1]] - v[idx[t]])
		normals.append(n.normalized() if n.length_squared() > 1e-20 else Vector3.ZERO)
		areas.append(n.length() * 0.5)
		total += n.length() * 0.5
	# slivers (under 2 percent of the mean face area) have no visible normal of their own: they never light as a crease
	var tiny := total / maxf(float(areas.size()), 1.0) * 0.02
	for t in areas.size():
		if areas[t] < tiny:
			normals[t] = Vector3.ZERO
	var out := PackedFloat32Array()
	for t in range(0, idx.size(), 3):
		for e in 3:
			var a := idx[t + e]
			var b := idx[t + (e + 1) % 3]
			var key := Vector2i(mini(a, b), maxi(a, b))
			if edges.has(key):
				var o: int = edges[key]
				var n1 := normals[t / 3]
				var n2 := normals[o]
				if n1 != Vector3.ZERO and n2 != Vector3.ZERO:
					out.append(rad_to_deg(acos(clampf(n1.dot(n2), -1.0, 1.0))))
			else:
				edges[key] = t / 3
	return out


static func _pct(values: PackedFloat32Array, q: float) -> float:
	var s := values.duplicate()
	s.sort()
	if s.is_empty():
		return 0.0
	return s[clampi(int(q * (s.size() - 1)), 0, s.size() - 1)]


static func _cross_span(box: AABB) -> float:
	var axis := box.get_longest_axis_index()
	return maxf(minf(box.size[(axis + 1) % 3], box.size[(axis + 2) % 3]), 0.05)


# Bake both shapes for one hull and measure them.
func _measure(label: String, faces: PackedVector3Array, every := 1, names := PackedStringArray()) -> Dictionary:
	var box := AABB(faces[0], Vector3.ZERO)
	for p in faces:
		box = box.expand(p)
	var span := _cross_span(box)
	var row := {"label": label, "length": box.size[box.get_longest_axis_index()], "span": span, "hull_tris": faces.size() / 3}
	for cage in [false, true]:
		var t0 := Time.get_ticks_msec()
		var arrays := SHIP.finish_shield_geometry(SHIP.bake_shield_geometry(box, faces, null, cage))
		var ms := Time.get_ticks_msec() - t0
		var tag := "cage" if cage else "fitted"
		if arrays.is_empty():
			_check(false, "%s %s: the bake made a mesh" % [label, tag])
			continue
		print("    %s %s baked in %d ms" % [label, tag, ms])
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var tm := TriangleMesh.new()
		tm.create_from_faces(mesh.get_faces())
		var cl := _clearances(faces, verts, span * 0.4)
		var dh := _dihedrals(arrays)
		var r := {"ms": ms, "verts": verts.size(),
			"min": _pct(cl, 0.0) / span, "p5": _pct(cl, 0.05) / span, "median": _pct(cl, 0.5) / span,
			"max": _pct(cl, 1.0) / span,
			"angle_median": _pct(dh, 0.5), "angle_p99": _pct(dh, 0.99), "angle_p999": _pct(dh, 0.999), "angle_max": _pct(dh, 1.0)}
		var strays := _strays(faces, tm, every)
		r["strays"] = strays.size()
		r["outside"] = strays.size()   # the fitted shell: parity only (a comparison number; it has hundreds)
		if cage:
			# Artoo on PR 3091: settle every parity stray exactly, name it, and shoot it from its own side
			var ci: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var orient := _orient(verts, ci)
			var far := box.size.length() * 2.0
			var gaps := PackedFloat32Array()
			r["outside"] = 0
			for i in strays:
				var sd := _side(faces[i], verts, ci, orient)
				var part := names[i / 3] if i / 3 < names.size() else "hull"
				var dir := (faces[i] - (sd["q"] as Vector3)).normalized()
				var gap := _shot_gap(faces[i], dir, verts, ci, far)
				gaps.append(gap)
				if sd["outside"]:
					r["outside"] += 1
				print("    %s stray corner %s (%s): %s, %.4f of the cross span from the cage; a shot from that side meets the cage %.3f of the cross span ahead of it" % [
					label, faces[i], part, "OUTSIDE" if sd["outside"] else "inside (a ray seam misread)", absf(sd["depth"]) / span, gap / span])
			# and the hull's most exposed corner on each of 26 sides (barrel tips, masts, fins), shot from that side
			var c := box.get_center()
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					for z in [-1, 0, 1]:
						if x == 0 and y == 0 and z == 0:
							continue
						# skewed off the axes, so no shot runs exactly along a grid line of the cage
						var d := (Vector3(x, y, z) + Vector3(0.013, 0.007, 0.011)).normalized()
						var bi := 0
						var bd := -INF
						for k in range(0, faces.size(), every):
							var v := (faces[k] - c).dot(d)
							if v > bd:
								bd = v
								bi = k
						var sg := _shot_gap(faces[bi], -d, verts, ci, far)
						gaps.append(sg)
						if sg < span * 0.1:
							print("    %s shot from side (%d, %d, %d) at corner %s (%s): the cage is met %.3f of the cross span ahead of it" % [
								label, x, y, z, faces[bi], names[bi / 3] if bi / 3 < names.size() else "hull", sg / span])
			r["shot_min"] = _pct(gaps, 0.0) / span
			r["folds"] = CAGE.folded(verts, ci).size()
			r["shots"] = gaps.size()
		row[tag] = r
		print("  %s %-6s: clearance min %.3f p5 %.3f median %.3f max %.3f of the cross span (%.2f); hull corners outside %d (parity strays %d); face angles median %.1f p99 %.1f p99.9 %.1f max %.1f deg; %d verts; bake %d ms" % [
			label, tag, r.min, r.p5, r.median, r.max, span, r.outside, r.strays, r.angle_median, r.angle_p99, r.angle_p999, r.angle_max, r.verts, ms])
		if r.has("shot_min"):
			print("  %s cage: %d vertices on face pairs bent past %d deg (folds)" % [label, r.folds, int(CAGE.FOLD_DEG)])
			print("  %s cage: %d shots (26 sides at the most exposed corners, plus each stray) all meet the cage first; the closest is %.3f of the cross span ahead of the hull" % [label, r.shots, r.shot_min])
	return row


func _box_faces(centre: Vector3, size: Vector3) -> PackedVector3Array:
	var b := BoxMesh.new()
	b.size = size
	var out := PackedVector3Array()
	for p in b.get_faces():
		out.append(p + centre)
	return out


func _glb_faces(path: String, names := PackedStringArray()) -> PackedVector3Array:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var faces := PackedVector3Array()
	if doc.append_from_file(path, state) != OK:
		return faces
	var scene := doc.generate_scene(state)
	if scene == null:
		return faces
	var stack: Array[Node] = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var name := String(mi.name).to_lower()
		if name.begins_with("hp_") or name.contains("_inside") or name.contains("collider") or name.contains("lod"):
			continue
		var xf := Transform3D.IDENTITY
		var part: Node = mi
		while part != null and part != scene:
			if part is Node3D:
				xf = (part as Node3D).transform * xf
			part = part.get_parent()
		for p in mi.mesh.get_faces():
			faces.append(xf * p)
		for t in mi.mesh.get_faces().size() / 3:
			names.append(String(mi.name))
	scene.free()
	return faces


# ---------------------------------------------------------------- runtime

func _box_ship(world: Node3D, fx, sid: String, faction: String, pos: Vector3):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(22.0, 4.5, 7.5)
	mi.mesh = bm
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.85, "meshes": [mi], "shielded": true})
	return fx.ship(sid)


# The shader's struck-side mask (fx_shield_cage.gd SHADER, the hits loop), for a point lp (hull units, shield frame).
static func _hit_mask(lp: Vector3, rad: Vector3, hit: Vector3, spread_in: float, weak: float, wpx: float) -> float:
	var un := (lp / rad).normalized()
	var hn := (hit / rad).normalized()
	var side := smoothstep(0.0, 0.3, un.dot(hn))
	var spread := clampf(spread_in * lerpf(1.0, 0.55, weak), wpx * 12.0, rad.length() * 0.6)
	var d := lp.distance_to(hit)
	return side * (1.0 - smoothstep(spread * 0.5, spread, d))


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var glbs: Array[String] = []
	for i in args.size():
		if args[i] == "--glb" and i + 1 < args.size():
			glbs.append(args[i + 1])
	OS.set_environment("VS_SHIELD_LOOK", "")
	OS.set_environment("VS_SHIELD_REST", "")
	OS.set_environment("VS_SHIELD_SHAPE", "")

	# 1. Shape: two hull blocks joined by a thin waist, with a thin mast on one block.
	print("1. shape")
	var faces := _box_faces(Vector3(-7, 0, 0), Vector3(8, 4, 4))
	faces.append_array(_box_faces(Vector3(7, 0, 0), Vector3(8, 4, 4)))
	faces.append_array(_box_faces(Vector3(0, 0, 0), Vector3(6.5, 1, 1)))
	faces.append_array(_box_faces(Vector3(7, 3.5, 0), Vector3(0.08, 3.0, 0.08)))
	var row := _measure("waist+mast", faces)
	if row.has("cage") and row.has("fitted"):
		var c: Dictionary = row["cage"]
		var f: Dictionary = row["fitted"]
		_check(c["outside"] == 0, "no hull corner lies outside the cage (got %d)" % c["outside"])
		_check(c["shot_min"] >= 0.15, "a shot from each of 26 sides meets the cage before the hull's most exposed corner (closest %.3f of the cross span)" % c["shot_min"])
		_check(c["min"] >= 0.15, "the cage stands at least 15 percent of the cross span off every hull face (min %.3f)" % c["min"])
		_check(c["median"] >= 0.18 and c["median"] <= 0.45, "typical clearance sits near Neon's 18 to 25 percent band (median %.3f)" % c["median"])
		_check(c["min"] > f["max"] * 0.9, "the cage stands further out than the old fitted shell (cage min %.3f, fitted max %.3f)" % [c["min"], f["max"]])
		_check(c["angle_p99"] < f["angle_p99"], "the cage is smoother than the fitted shell (p99 face angle %.1f vs %.1f deg)" % [c["angle_p99"], f["angle_p99"]])
		_check(c["angle_p999"] < 30.0, "no crease on the cage (99.9th percentile face angle %.1f deg)" % c["angle_p999"])
		_check(c["folds"] == 0, "the cage never folds over itself (%d vertices on face pairs past %d deg)" % [c["folds"], int(CAGE.FOLD_DEG)])
	# Issue 3061 run 1 (PC): the baked I15_11 cage folded 171 deg where two hull parts meet across a slot. A hull with a
	# slot between two blocks and a row of thin fins folded the same way before the unfold pass.
	var slot := _box_faces(Vector3(-5, 0, 0), Vector3(8, 4, 4))
	slot.append_array(_box_faces(Vector3(6, 0, 0), Vector3(8, 4, 4)))
	for k in 6:
		slot.append_array(_box_faces(Vector3(-8 + k * 3.0, 2.5, 0), Vector3(0.2, 2.5, 3)))
	var srow := _measure("slot+fins", slot)
	if srow.has("cage"):
		var c: Dictionary = srow["cage"]
		_check(c["folds"] == 0, "slot+fins: the cage never folds over itself (%d vertices on face pairs past %d deg; max face angle %.1f)" % [c["folds"], int(CAGE.FOLD_DEG), c["angle_max"]])
		_check(c["outside"] == 0 and c["shot_min"] >= 0.1, "slot+fins: nothing outside, and every shot meets the cage first (%d outside, closest %.3f)" % [c["outside"], c["shot_min"]])
	for path in glbs:
		var names := PackedStringArray()
		var gf := _glb_faces(path, names)
		if gf.is_empty():
			_check(false, "could not read hull faces from " + path)
			continue
		var every := maxi(1, gf.size() / 6000)
		var r := _measure(path.get_file().get_basename(), gf, every, names)
		if r.has("cage"):
			var c: Dictionary = r["cage"]
			# Artoo on PR 3091: no tolerance. Parity strays are settled exactly by the nearest cage face (_side).
			_check(c["outside"] == 0, "%s: no hull corner lies outside the cage (%d parity strays, each settled as inside; fitted shell %d strays)" % [r["label"], c["strays"], (r["fitted"] as Dictionary).get("strays", -1)])
			_check(c["shot_min"] >= 0.10, "%s: a shot from each side meets the cage before the hull's most exposed corner, and before every stray (closest %.3f of the cross span)" % [r["label"], c["shot_min"]])
			_check(c["min"] >= 0.12, "%s: the cage clears every hull face (min %.3f of the cross span)" % [r["label"], c["min"]])
			_check(c["folds"] == 0, "%s: the cage never folds over itself (%d vertices on face pairs past %d deg; max face angle %.1f)" % [r["label"], c["folds"], int(CAGE.FOLD_DEG), c["angle_max"]])

	# 2 to 4. Runtime on box ships of the four shielded factions.
	print("2-4. runtime")
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 130, 110), Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 0.0})
	var code: String = CAGE.SHADER
	_check(not code.contains("glow_all") and not code.contains("alive * 0.28"), "the cage shader has no whole-shell glow or fill")
	_check(not code.contains("atan("), "the cage pattern space never wraps an angle (no pinch at bow or stern)")
	_check(code.contains("vec3 hn = snorm(h.xyz / rad);\n\t\tfloat face = dot(un, hn);")
		and code.contains("float side = smoothstep(0.0, 0.3, face);")
		and code.contains("float spread = clamp(hitw[i].z * mix(1.0, 0.55, weak), wpx * 12.0, maxR * 0.6);")
		and code.contains("float m = side * (1.0 - smoothstep(spread * 0.5, spread, d));"), "the mirrored struck-side mask matches the shader")
	_check(code.contains("float heat = mix(1.0, 1.8, weak);"), "a weak shield's ripple runs hotter")
	_check(code.contains("hint_depth_texture") and code.contains("#ifndef CAGE_LOW"), "the depth edge has a cheaper fallback")
	var shielded := ["sunward", "meridian", "hullbreakers", "glasswrights"]
	var wpx := 2.0 * 170.0 * tan(deg_to_rad(22.5)) / 1080.0
	for i in shielded.size():
		var fac: String = shielded[i]
		var s = _box_ship(world, fx, "cg_" + fac, fac, Vector3((i - 1.5) * 40.0, 0.0, 0.0))
		_check(s != null and s._cage and s._shield_mat != null and (s._shield_mat.shader.code as String).contains("rest_sides"),
			"%s: the shield is the cage" % fac)
		if s == null or s._shield_mat == null:
			continue
		for k in 5:
			fx.step(0.1)
		_check(not s._shield_mi.visible, "%s: clear at rest (nothing drawn, no light added)" % fac)
		# a hit on the starboard side
		var pt: Dictionary = s.shield_point(s.root.global_position + Vector3(0.0, 2.0, 60.0))
		var lp: Vector3 = pt["local"]
		s.shield_hit(fx, lp, fx.now, 1.4, 16.0, 0.66, 0.8)
		fx.step(0.05)
		_check(s._shield_mi.visible, "%s: a hit shows the cage" % fac)
		var rad: Vector3 = s.hull.shield_radii()
		var spread: float = (s._hitw[s._hit_i] as Vector4).z
		var verts: PackedVector3Array = (s._shield_mi.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var lit_far := 0
		var lit := 0
		for v in verts:
			var m := _hit_mask(v, rad, lp, spread, 1.0 - float(s._hitk[s._hit_i]), wpx)
			if m > 0.0:
				lit += 1
				if (v / rad).normalized().dot((lp / rad).normalized()) <= 0.0:
					lit_far += 1
		_check(lit > 0 and lit_far == 0, "%s: only the struck side lights (%d cage points lit, %d past the struck half)" % [fac, lit, lit_far])
		var sp := rad.length() * 0.5
		var full := clampf(sp * lerpf(1.0, 0.55, 0.2), wpx * 12.0, rad.length() * 0.6)
		var weak := clampf(sp * lerpf(1.0, 0.55, 0.9), wpx * 12.0, rad.length() * 0.6)
		_check(weak < full, "%s: a weak shield's ripple is tighter (%.2f vs %.2f)" % [fac, weak, full])
		_check(is_equal_approx(float(s._hitk[s._hit_i]), 0.8), "%s: the hit carries the shield left (0.8)" % fac)
		s.shield_break(fx, 1, lp)
		_check(is_equal_approx(float(s._shield_mat.get_shader_parameter("brk_close")), 1.225), "%s: the collapse closes in 1.225 s" % fac)
		for k in 20:
			fx.step(0.1)
		_check(not s._shield_mi.visible, "%s: clear again after the collapse" % fac)
	var max_per_sec := 0
	for a in fx.flash_log:
		var n := 0
		for b in fx.flash_log:
			if b >= a and b < a + 1.0:
				n += 1
		max_per_sec = maxi(max_per_sec, n)
	_check(max_per_sec <= 3, "cage hits and collapses stay inside the flash counter (max %d a second)" % max_per_sec)

	# 4. The control: the old fitted shell and its shader, by the dev flag.
	OS.set_environment("VS_SHIELD_LOOK", "fitted")
	var old = _box_ship(world, fx, "cg_control", "meridian", Vector3(0, 0, 60))
	_check(old != null and not old._cage and (old._shield_mat.shader.code as String).contains("glow_all"),
		"VS_SHIELD_LOOK=fitted brings back the old shell and shader for the control row")
	OS.set_environment("VS_SHIELD_LOOK", "")
	OS.set_environment("VS_SHIELD_REST", "edge")
	_check(CAGE.rest_edge(), "VS_SHIELD_REST=edge turns on Neon's mid option")
	OS.set_environment("VS_SHIELD_REST", "")
	_check(not CAGE.rest_edge(), "the game look is clear at rest")

	# 4b. Issue 3061 run 6 (Neon r5): the Glasswright bow blew out at cam 26. Mirror the glass light of the cascade at
	# its brightest (all three hue bands on one ridge, a glint) and at its faintest read, r5 against now.
	_check(code.contains("float ridge = seam;") and code.contains("float fp = "),
		"the glass ridge is the baked cell line, held to its own width by the pixel footprint on a grazing bow spire")
	_check(code.contains("float hold = mix(0.65, 1.0 / max(life, 0.45), 1.0 - smoothstep(0.30, 0.65, bp));"),
		"the glass hold ramps in over the second half of the sweep only")
	_check(not code.contains("smoothstep(0.65, 0.30"),
		"the glass hold avoids GLSL-undefined descending smoothstep(0.65, 0.30, bp)")
	_check(is_equal_approx(1.0 - smoothstep(0.30, 0.65, 0.65), 0.0),
		"the glass hold ramp is 0.0 at bp = 0.65")
	_check(is_equal_approx(1.0 - smoothstep(0.30, 0.65, 0.475), 0.5),
		"the glass hold ramp is 0.5 at bp = 0.475")
	_check(is_equal_approx(1.0 - smoothstep(0.30, 0.65, 0.30), 1.0),
		"the glass hold ramp is 1.0 at bp = 0.30")
	_check(code.contains("add2 = add2 <= GLASS_KNEE ? add2 : GLASS_KNEE + (GLASS_CEIL - GLASS_KNEE)"),
		"the glass light has a soft ceiling")
	var peak_r5 := 0.0
	var peak_now := 0.0
	var faint_same := true
	for step_i in 33:
		var ba := 0.1 + step_i * 0.035
		var life := 1.0 - ba / 1.6
		var bp := 1.0 - clampf((ba - 0.08) / (1.225 - 0.08), 0.0, 1.0)
		var hold_r5 := 1.0 / maxf(life, 0.45)
		var hold_now := lerpf(0.65, hold_r5, 1.0 - smoothstep(0.30, 0.65, bp))
		for hs: float in [0.2, 0.6, 1.0, 1.4, 1.8]:
			var raw := hs * 2.5 * 1.0 + 0.7 * 1.6
			var r5 := raw * hold_r5 * life
			var now := CAGE.glass_soft(raw * hold_now) * life
			peak_r5 = maxf(peak_r5, r5)
			peak_now = maxf(peak_now, now)
		# the faint edge of the cascade at the battle camera (+0.95 s): a third of a band on a ridge, no glint
		if absf(ba - 0.95) < 0.02:
			var faint := 0.3 * 2.5 * 0.3 * hold_r5
			faint_same = faint_same and is_equal_approx(CAGE.glass_soft(faint), faint) and is_equal_approx(hold_now, hold_r5)
	print("   glass peak (linear, before C and gain): r5 %.2f, now %.2f" % [peak_r5, peak_now])
	_check(peak_now <= CAGE.GLASS_CEIL and peak_now < peak_r5 * 0.5, "the glass peak is at most half of r5's and under the ceiling (%.2f vs %.2f)" % [peak_now, peak_r5])
	_check(faint_same, "the late sweep's faint ridges at +0.95 s keep r5's light (the battle camera read)")

	# 5. Cache keys.
	var box := AABB(Vector3(-11, -2.25, -3.75), Vector3(22, 4.5, 7.5))
	var bf := _box_faces(Vector3.ZERO, box.size)
	_check(SHIELD_CACHE.key_for(box, bf, CAGE.shape_tag()) != SHIELD_CACHE.key_for(box, bf),
		"a cage skin and a fitted skin of one hull never share a cache key")
	_check(CAGE.shape_tag().contains("%.3f" % CAGE.CLEARANCE), "the clearance is in the skin key")

	fx.release()
	world.queue_free()
	await process_frame
	FX.clear_static()
	print("shield_cage_3061_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
