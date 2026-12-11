extends SceneTree
# Issue 2966 r6 probe: cut a written GLB the way the game does, then list every pair of overlapping, parallel faces
# that sit closer than a gap on one wreck piece (they fight for depth and shadow), by the two surfaces they come from.
const DEATH = preload("res://fx/fx_death.gd")
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")

func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(args[0], state)
	var ship: Node3D = doc.generate_scene(state)
	var world := Node3D.new()
	root.add_child(world)
	preload("res://fx/fx_hull.gd").separate_imported_rooms(ship)
	var holder := ROOT.hold(world, ship, -1.0, -1.0)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": args[2] if args.size() > 2 else "strain", "quality": args[3] if args.size() > 3 else "low", "camera": null, "shake": 0.0})
	fx.add_ship("p", holder, {"faction": "voidsworn", "cls": "Cruiser", "size": 0.8})
	var s = fx.ship("p")
	fx.death("p", "big")
	var until := Time.get_ticks_msec() + 20000
	while not s.has_meta("death_split_route") and Time.get_ticks_msec() < until:
		fx.step(1.0 / 60.0)
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	var gap := float(args[1]) if args.size() > 1 else 0.002
	print("hull c ", s.hull.c)
	print("route ", s.get_meta("death_split_route", ""), " L ", s.hull.L, " pieces ", (job.get("out", []) as Array).size())
	for pi in (job.get("out", []) as Array).size():
		var pc: Dictionary = job.out[pi]
		var tris: Array = []   # [a, b, c, label]
		for si in (pc.surfs as Array).size():
			var sd: Dictionary = pc.surfs[si]
			var arr: Array = sd.arrays
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(v.size()))
			var mat = sd.get("mat")
			var label := "%s%s%s" % [mat.resource_name if mat != null else "?", " joint" if sd.has("joint_face") else "", " in" if sd.get("interior", false) else ""]
			for i in range(0, idx.size(), 3): tris.append([v[idx[i]], v[idx[i + 1]], v[idx[i + 2]], label])
			# Issue 2966 r7: Godot's front face is clockwise, so a front face's winding cross product points against its vertex
			# normals. A triangle wound the other way shades as a back face (cull_disabled flips NORMAL) and reads near black
			# from the side that should be lit.
			var nn = arr[Mesh.ARRAY_NORMAL]
			if nn != null and (nn as PackedVector3Array).size() == v.size():
				var flipped := 0
				var flipped_area := 0.0
				var area := 0.0
				for i in range(0, idx.size(), 3):
					var g: Vector3 = (v[idx[i + 1]] - v[idx[i]]).cross(v[idx[i + 2]] - v[idx[i]])
					var a := g.length() * 0.5
					area += a
					var vn: Vector3 = nn[idx[i]] + nn[idx[i + 1]] + nn[idx[i + 2]]
					if a > 1e-9 and g.dot(vn) > 0.0:
						flipped += 1
						flipped_area += a
				if flipped > 0:
					print("piece %d WINDING %s: %d of %d triangles wound as back faces (%.1f%% of area)" % [pi, label, flipped, idx.size() / 3, 100.0 * flipped_area / maxf(area, 1e-9)])
		if pc.has("cap"):
			var cv: PackedVector3Array = pc.cap[Mesh.ARRAY_VERTEX]
			var cc: PackedColorArray = pc.cap[Mesh.ARRAY_COLOR]
			for i in range(0, cv.size(), 3): tris.append([cv[i], cv[i + 1], cv[i + 2], "cap%.2f/%.2f" % [cc[i].r, cc[i].g]])
			var cn = pc.cap[Mesh.ARRAY_NORMAL]
			if cn != null and (cn as PackedVector3Array).size() == cv.size():
				var cf := {}
				for i in range(0, cv.size(), 3):
					var g: Vector3 = (cv[i + 1] - cv[i]).cross(cv[i + 2] - cv[i])
					if g.length() > 2e-9 and g.dot(cn[i] + cn[i + 1] + cn[i + 2]) > 0.0:
						var k := "cap%.2f/%.2f" % [cc[i].r, cc[i].g]
						cf[k] = int(cf.get(k, 0)) + 1
				for k in cf: print("piece %d WINDING %s: %d triangles wound as back faces" % [pi, k, cf[k]])
		var cen := Vector3.ZERO
		for t in tris: cen += t[0]
		cen /= maxf(tris.size(), 1)
		print("piece %d frag=%s tris=%d centre %s cap=%s" % [pi, pc.get("frag", false), tris.size(), cen, pc.has("cap")])
		var found := _pairs(tris, gap * float(s.hull.L))
		var box := AABB()
		for k in found:
			print("piece %d frag=%s %s: %d pairs, gap %.5f..%.5f, at %s" % [pi, pc.get("frag", false), k, found[k][0], found[k][1], found[k][2], found[k][3]])
	quit(0)

static func _pairs(tris: Array, gap: float) -> Dictionary:
	var buckets := {}
	var nrm: Array = []
	for i in tris.size():
		var t: Array = tris[i]
		var n: Vector3 = (t[1] - t[0]).cross(t[2] - t[0])
		if n.length_squared() < 1e-14:
			nrm.append(Vector3.ZERO)
			continue
		n = n.normalized()
		var c := n
		if c.x < -1e-6 or (absf(c.x) <= 1e-6 and (c.y < -1e-6 or (absf(c.y) <= 1e-6 and c.z < 0.0))): c = -c
		nrm.append(c)
		var key := Vector3i(roundi(c.x * 60.0), roundi(c.y * 60.0), roundi(c.z * 60.0))
		if not buckets.has(key): buckets[key] = []
		buckets[key].append(i)
	var out := {}
	for key in buckets:
		var ids: Array = buckets[key]
		if ids.size() < 2: continue
		var n: Vector3 = nrm[ids[0]]
		var u := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
		var w := n.cross(u)
		var ds: Array = []
		for i in ids: ds.append([(tris[i][0] as Vector3).dot(n), i])
		ds.sort_custom(func(a, b): return a[0] < b[0])
		for a in ds.size():
			var b := a + 1
			while b < ds.size() and ds[b][0] - ds[a][0] < gap:
				var i: int = ds[a][1]
				var j: int = ds[b][1]
				if tris[i][3] != tris[j][3] or true:
					var ta := [Vector2(tris[i][0].dot(u), tris[i][0].dot(w)), Vector2(tris[i][1].dot(u), tris[i][1].dot(w)), Vector2(tris[i][2].dot(u), tris[i][2].dot(w))]
					var tb := [Vector2(tris[j][0].dot(u), tris[j][0].dot(w)), Vector2(tris[j][1].dot(u), tris[j][1].dot(w)), Vector2(tris[j][2].dot(u), tris[j][2].dot(w))]
					if _overlap(ta, tb, gap * 0.05):
						var labels := [tris[i][3], tris[j][3]]
						labels.sort()
						var opp: bool = ((tris[i][1] - tris[i][0]).cross(tris[i][2] - tris[i][0])).dot((tris[j][1] - tris[j][0]).cross(tris[j][2] - tris[j][0])) < 0.0
						var ai: float = ((tris[i][1] - tris[i][0]).cross(tris[i][2] - tris[i][0])).length() * 0.5
						var aj: float = ((tris[j][1] - tris[j][0]).cross(tris[j][2] - tris[j][0])).length() * 0.5
						var k := "%s | %s %s small=%s n=%s" % [labels[0], labels[1], "opp" if opp else "same", snappedf(minf(ai, aj), 0.0001) < 0.001, Vector3(n.snapped(Vector3.ONE * 0.1))]
						var c: Vector3 = (tris[i][0] + tris[i][1] + tris[i][2]) / 3.0
						var g: float = ds[b][0] - ds[a][0]
						if not out.has(k): out[k] = [0, INF, 0.0, c]
						out[k][0] += 1
						out[k][1] = minf(out[k][1], g)
						out[k][2] = maxf(out[k][2], g)
				b += 1
	return out

static func _overlap(a: Array, b: Array, m: float) -> bool:
	for tri in [a, b]:
		for k in 3:
			var e: Vector2 = tri[(k + 1) % 3] - tri[k]
			var ax := Vector2(-e.y, e.x)
			if ax.length_squared() < 1e-18: return false
			ax = ax.normalized()
			var lo_a := INF; var hi_a := -INF; var lo_b := INF; var hi_b := -INF
			for p in a: lo_a = minf(lo_a, p.dot(ax)); hi_a = maxf(hi_a, p.dot(ax))
			for p in b: lo_b = minf(lo_b, p.dot(ax)); hi_b = maxf(hi_b, p.dot(ax))
			if hi_a <= lo_b + m or hi_b <= lo_a + m: return false
	return true
