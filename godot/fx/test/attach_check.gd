extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 370: the attach point check. Every point the attach point service (fx/fx_hull.gd, "the attach point service")
# can hand an effect lies on the hull: within TOL_FRAC of the ship's length of its triangles (the export check's own limit,
# tools/recipe/check_export.py tol 0.012), plus the barrel or bell radius for an authored muzzle or engine exit (the point is
# the centre of the mouth, extras.radius from its rim). The core is the exception, as in the export check: it is inside the
# hull, so it must lie inside the hull's box. A skipped effect returns no point at all; skips are counted and reported.
#
# Hulls walked:
#   - every ship the game can build here: the A4 and recipe ships in godot/assets/ships/<CODE>/<CODE>.glb, through the real
#     ShipView when the built ship files (godot/gen) are present (Ryan's PC: all 36), else loaded straight from the glb;
#   - three stand-in shapes made here, so the check bites on GitHub where no ship files exist: a slab (a flat wedge that
#     leaves its box corners empty), a ring (a torus, its box centre in the hole) and a tower (a disc and a tall spire).
#     They carry a few authored points (on the surface by construction) and lack others, so every fallback runs.
# What is walked per hull: every authored point; the gun muzzles for every slot, weapon and 16 target directions (and
# the station rays they fall back to); wing launches; the core; breach anchors and surface samples; every movement jet
# ShipView fires (render/ship_view.gd jet_aims) and the hit-reaction corner jets (fx_ship.gd _rcs).
# A turret's muzzle (issue 560) is turned back by its turret's yaw before it is measured, since the triangles are the ship at
# rest; render/test/turret_check.gd proves the turned muzzle sits on the turned barrel.
# Behaviour proofs on the stand-ins: an authored muzzle wins over the ray; more shots than points cycle the points; a ray
# that finds no plating skips and is counted; a point moved off the hull is caught by this check's own distance walk.
#
#   godot --headless --path godot --script res://fx/test/attach_check.gd [-- --only CODE,CODE] [-- --out FILE.json]
# Distance: the closest point on the hull's triangles, in the fitted ship frame used by the effects.

const FX := preload("res://fx/fx.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const SV := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const TOL_FRAC := 0.012
const DIRS := 16

var failures := 0
var fx
var world: Node3D
var report := {"tolerance_of_length": TOL_FRAC, "hulls": {}}


class StandIn extends Node3D:
	var code := ""
	var attach = null


class HullDistance:
	# Leaves hold runs of triangles. Each parent box covers both children so it can prune an entire branch.
	const LEAF_VERTICES := 48  # 16 triangles
	var faces := PackedVector3Array()
	var box_min := PackedVector3Array()
	var box_max := PackedVector3Array()
	var first_leaf := 0

	func _init(mesh: TriangleMesh) -> void:
		if mesh == null:
			return
		faces = mesh.get_faces()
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


func _init() -> void:
	GUARD.arm(self, "attach_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("ATTACH FAIL: " + message)
		print("ATTACH FAIL: " + message)


func _args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size() and not a[i + 1].begins_with("--"):
			out[a[i].substr(2)] = a[i + 1]
			i += 2
		else:
			out[a[i].trim_prefix("--")] = true
			i += 1
	return out


func _run() -> void:
	var args := _args()
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0})
	_stand_ins()
	_scaled_radius()
	_brace_stance()
	var only: Array = str(args.get("only", "")).split(",", false) if args.has("only") else []
	var n_real := _real_hulls(only)
	print("[attach] real hulls walked: %d%s" % [n_real, "" if n_real > 0 else " (no real hull scenes or GLBs loaded: stand-ins only)"])
	var skipped := 0
	for code in report["hulls"]:
		skipped += int(report["hulls"][code]["skipped"])
	report["failures"] = failures
	report["skipped_total"] = skipped
	var missing: Array = report["missing_real_hulls"]
	var incomplete := n_real > 0 and not missing.is_empty()
	var verdict := "FAIL" if failures > 0 else ("SKIPPED" if incomplete else "PASS")
	report["real_hulls"] = n_real
	report["verdict"] = verdict
	if args.has("out"):
		var f := FileAccess.open(str(args["out"]), FileAccess.WRITE)
		f.store_string(JSON.stringify(report, " ", false))
		f.close()
	print("ATTACH_CHECK %s: %d real hulls, %d stand-ins, %d failures, %d effects skipped by the walk" % [verdict, n_real, report["hulls"].size() - n_real, failures, skipped])
	if verdict == "SKIPPED":
		print("CI_CHECK_SKIPPED: some expected real hulls were missing: " + ", ".join(missing) + " (stand-in assertions ran)")
	fx.release()
	world.queue_free()
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- the walk

func _walk(id: String, s, real: bool) -> Dictionary:
	var h = s.hull
	var tol: float = TOL_FRAC * h.L
	var surface := HullDistance.new(h.tm)
	var rows: Array = []
	var worst := [0.0]   # (an array: the lambda below writes it)
	var bad: Array = []
	var seen := {}
	var distances := {}
	var put := func(what: String, pt: Dictionary, allow := 0.0) -> void:
		if pt.is_empty():
			return
		var p: Vector3 = pt["p"]
		var key := "%s|%.3f|%.3f|%.3f" % [what, p.x, p.y, p.z]
		if seen.has(key):
			return
		seen[key] = true
		if not distances.has(p):
			distances[p] = surface.distance_to(p)
		var d: float = distances[p]
		var limit := tol + allow
		rows.append({"what": what, "src": str(pt.get("src", "")),
			"p": [snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)],
			"d": snappedf(d, 0.000001), "limit": limit})
		worst[0] = maxf(worst[0], d - allow)
		if d > limit:
			bad.append("%s %s (%s) is %.3f from the hull (limit %.3f)" % [h.code, what, str(pt.get("src", "")), d, limit])
	# authored points (the core is inside: inside the box)
	if h.get("points") != null:
		for k in h.points:
			for pt in h.points[k]:
				if k == "core":
					var bx: AABB = h.box.grow(tol)
					check(bx.has_point(pt["p"]), "%s hp_core %s is outside the hull's box" % [h.code, str(pt["p"])])
					continue
				# issue 2292: the radius in the fitted ship frame ("r"), not the glb's own units in extras
				var r: float = float(pt.get("r", (pt["ex"] as Dictionary).get("radius", 0.0))) if k in ["gun", "engine"] else 0.0
				if k == "engine" and r > 0.0:
					r = _fitted_nozzle_radius(h, pt)
				put.call("hp " + str(pt["name"]), _with(pt, "hp"), r)
	# the station rays (guns with no authored point fall back to these); on main a miss here was a box point
	for side in h.mounts:
		for m in h.mounts[side]:
			put.call("station " + side, _with(m, "ray"))
	var dirs: Array = []
	for i in DIRS:
		var a := TAU * i / DIRS
		dirs.append(h.c + Vector3(cos(a), 0.0, sin(a)) * h.L * 4.0)
	if not h.has_method("guns"):
		for t in dirs:
			for m in h.mounts_for(t, 4):
				put.call("mount", _with(m, "ray"))
		return _close(id, h, rows, bad, worst[0], tol)
	# gun muzzles: every slot the hull has points for, the unknown slot, every weapon it names, and none
	var slots := {-1: true}
	var weapons := {"": true}
	for pt in h.points.get("gun", []):
		slots[int(pt["slot"])] = true
		weapons[str(pt["weapon"])] = true
	for t in dirs:
		for sl in slots:
			for w in weapons:
				for heavy in [false, true]:
					for m in h.guns(int(sl), str(w), t, 6, heavy):
						if m.has("tur"):
							# issue 560: a turret muzzle comes back where the turned barrel puts it; the triangles here are the ship
							# at rest, so turn it back by its own turret's yaw and hold it to its barrel at rest
							var back: Transform3D = h.turret_xf(int(m["tur"]), 0.0) * h.turret_xf(int(m["tur"]), float(m["yaw"])).affine_inverse()
							var mr: Dictionary = m.duplicate()
							mr["p"] = back * (m["p"] as Vector3)
							mr["n"] = (back.basis * (m["n"] as Vector3)).normalized()
							mr["f"] = (back.basis * (m["f"] as Vector3)).normalized()
							put.call("gun (turret, turned back to rest)", mr, float(_radius_at(h, mr)))
						else:
							put.call("gun", m, float(_radius_at(h, m)))
	# wing launches, the core, wounds
	for t in dirs:
		for i in 3:
			put.call("bay", h.bay(i, t))
	var cp: Dictionary = h.core_point()
	if not cp.is_empty():
		check(h.box.grow(tol).has_point(cp["p"]), "%s core %s is outside the hull's box" % [h.code, str(cp["p"])])
	for sec in 3:
		for nth in 4:
			put.call("breach", h.breach_point(sec, nth))
		put.call("breach up", h.breach_point(sec, 1, Vector2(0.15, 0.75)))
		for j in 12:
			put.call("sample", h.surface_sample(sec, 2.5, "breach"))
	# movement jets: every row ShipView fires, at its own fitted beam and height when it is a ShipView
	var sv = s.root
	var L: float = float(sv.get("L")) if sv.get("L") != null and sv is SV else h.L
	var hw: float = float(sv.get("half_w")) if sv is SV else h.W * 0.5
	var hh: float = float(sv.get("half_h")) if sv is SV else h.H * 0.5
	for kind in ["couple", "retro", "aft", "side", "lift"]:
		for sgn in [1.0, -1.0]:
			for j in SV.jet_aims(kind, sgn, L, hw, hh):
				var o: Vector3 = (j[2] as Vector3).normalized()
				var aim: Vector3 = j[0]
				var through: Vector3 = aim - o * (aim - (h.core as Vector3)).dot(o)
				put.call("jet " + kind, h.jet(aim, through, o))
	# hit-reaction jets: fx_ship._rcs's corner candidates
	for sx in [-0.32, 0.32]:
		for sy in [-0.45, 0.45]:
			for sz in [-0.5, 0.5]:
				var rp: Vector3 = h.c + Vector3(sx * h.L, sy * h.H, sz * h.W)
				put.call("rcs corner", h.jet(rp, h.c, rp - h.c))
	return _close(id, h, rows, bad, worst[0], tol)


# Issue 2292: a muzzle's extras.radius is in the glb's own units. Under a ship scaled to its game length the walk must
# allow the radius in the ship frame: KB1CC's and SB4's bomb mouths (a bore radius 0.064 of the glb, drawn 23 long) failed
# at 1.456 and 0.759 while the allowance stayed 0.064.
func _scaled_radius() -> void:
	var root3 := Node3D.new()
	var scene := Node3D.new()
	scene.scale = Vector3.ONE * 15.0
	root3.add_child(scene)
	var hp := Marker3D.new()
	hp.name = "hp_w0_bombs_T_0"
	hp.position = Vector3(0.4, 0.0, 0.0)
	hp.set_meta("extras", {"kind": "gun", "radius": 0.064, "slot": 0, "weapon": "bombs", "arc": "T"})
	scene.add_child(hp)
	world.add_child(root3)
	var h = preload("res://fx/fx_hull.gd").new()
	h._read_points(root3)
	var pts: Array = h.points.get("gun", [])
	check(pts.size() == 1 and is_equal_approx(float(pts[0].get("r", 0.0)), 0.96),
		"a muzzle radius is carried in the ship frame (0.064 under a 15x scale is 0.96, got %s)" % [pts[0].get("r") if pts.size() == 1 else "no point"])
	root3.queue_free()


func _fitted_nozzle_radius(h, pt: Dictionary) -> float:
	# Reuse the radius fx_hull fitted from this authored exit for the live plume.
	if h.nozzles_from_kit:
		for nozzle in h.nozzles:
			if nozzle["p"] == pt["p"] and (nozzle["d"] as Vector3).is_equal_approx(pt["f"]):
				return float(nozzle["r"])
	check(false, "%s %s has no fitted nozzle" % [h.code, pt["name"]])
	return 0.0


func _radius_at(h, m: Dictionary) -> float:
	if m.is_empty() or str(m.get("src", "")) != "hp":
		return 0.0
	for pt in h.points.get("gun", []):
		if (pt["p"] as Vector3).is_equal_approx(m["p"]):
			return float(pt.get("r", (pt["ex"] as Dictionary).get("radius", 0.0)))
	return 0.0


static func _with(pt: Dictionary, src: String) -> Dictionary:
	var out := pt.duplicate()
	out["src"] = src
	return out


func _close(id: String, h, rows: Array, bad: Array, worst: float, tol: float) -> Dictionary:
	for b in bad:
		check(false, b)
	var counts: Dictionary = h.attach_counts.duplicate(true) if h.get("attach_counts") != null else {}
	var sk: int = h.skipped() if h.has_method("skipped") else 0
	var authored := {}
	if h.get("points") != null:
		for k in h.points:
			authored[k] = (h.points[k] as Array).size()
	var line := "[attach] %s: %d points walked, worst %.4f past the limit %.4f, %d off the hull; authored %s; skipped %d; %s" % [
		h.code, rows.size(), worst, tol, bad.size(), str(authored), sk, str(counts)]
	print(line)
	var out := {"id": id, "length": h.L, "tolerance": tol, "walked": rows.size(), "off_hull": bad.size(), "authored": authored,
		"counts": counts, "skipped": sk, "core_authored": h.get("core_authored") == true, "bad": bad, "rows": rows}
	report["hulls"][h.code] = out
	return out


# ---------------------------------------------------------------- the stand-in shapes

func _mesh_of(m: PrimitiveMesh, xf := Transform3D.IDENTITY) -> MeshInstance3D:
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, m.get_mesh_arrays())
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.transform = xf
	return mi


func _hp(parent: Node3D, name: String, p: Vector3, fwd: Vector3, up: Vector3, extras := {}) -> Node3D:
	var n := Node3D.new()
	n.name = name
	var z := -fwd.normalized()
	var x := up.normalized().cross(z).normalized()
	n.transform = Transform3D(Basis(x, z.cross(x), z), p)
	if not extras.is_empty():
		n.set_meta("extras", extras)
	parent.add_child(n)
	return n


func _stand(code: String, pos: Vector3, parts: Array) -> StandIn:
	var node := StandIn.new()
	node.code = code
	node.name = code
	world.add_child(node)
	node.position = pos
	for p in parts:
		node.add_child(p)
	return node


func _add(id: String, node: StandIn, cls: String) -> Object:
	var meshes: Array = []
	for c in node.get_children():
		if c is MeshInstance3D:
			meshes.append(c)
	fx.add_ship(id, node, {"faction": "eclipse", "cls": cls, "size": 0.8, "meshes": meshes, "shielded": false})
	return fx.ship(id)


func _stand_ins() -> void:
	# slab: a flat wedge (bow +X), 24 long, 1 thick, 12 wide at the stern: its box corners at the bow are empty
	var wedge := PrismMesh.new()
	wedge.size = Vector3(12.0, 24.0, 1.0)   # the triangle's base 12 (z after the turn), its height 24 (x), 1 thick (y)
	wedge.left_to_right = 0.5
	var slab_xf := Transform3D(Basis(Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)), Vector3.ZERO)   # mesh x to z, y to x, z to y
	var slab := _stand("ST_slab", Vector3(-60, 0, 0), [_mesh_of(wedge, slab_xf)])
	# its authored muzzles: slot 0 two macro barrels on the top face, slot 1 one lance at the bow tip, and a core
	_hp(slab, "hp_w0_hbattery_T_0", Vector3(-4, 0.5, 1.0), Vector3(1, 0, 0), Vector3.UP, {"radius": 0.1})
	_hp(slab, "hp_w0_hbattery_T_1", Vector3(-4, 0.5, -1.0), Vector3(1, 0, 0), Vector3.UP, {"radius": 0.1})
	_hp(slab, "hp_w1_lance_F_0", Vector3(12, 0, 0), Vector3(1, 0, 0), Vector3.UP)
	_hp(slab, "hp_core", Vector3(-4, 0, 0), Vector3(1, 0, 0), Vector3.UP)
	# ring: a torus 18 across with a 3 thick tube, lying flat; nothing at its centre
	var torus := TorusMesh.new()
	torus.inner_radius = 6.0
	torus.outer_radius = 9.0
	torus.rings = 48
	torus.ring_segments = 16
	var ring := _stand("ST_ring", Vector3(0, 0, 0), [_mesh_of(torus)])
	_hp(ring, "hp_w0_torp_F_0", Vector3(9, 0, 0), Vector3(1, 0, 0), Vector3.UP, {"radius": 0.2})
	_hp(ring, "hp_breach_0", Vector3(0, 0, -9), Vector3(1, 0, 0), Vector3(0, 0, -1), {"section": "mid", "side": "P"})
	_hp(ring, "hp_breach_1", Vector3(7.5, 1.5, 0), Vector3(1, 0, 0), Vector3.UP, {"section": "prow", "side": "S"})
	# tower: a disc 16 across and 1 thick, a spire 1.6 across rising 14 above it; no authored points at all
	var disc := CylinderMesh.new()
	disc.top_radius = 8.0
	disc.bottom_radius = 8.0
	disc.height = 1.0
	disc.radial_segments = 48
	var spire := CylinderMesh.new()
	spire.top_radius = 0.6
	spire.bottom_radius = 0.8
	spire.height = 14.0
	spire.radial_segments = 16
	var tower := _stand("ST_tower", Vector3(60, 0, 0), [_mesh_of(disc), _mesh_of(spire, Transform3D(Basis(), Vector3(0, 7.5, 0)))])
	var S = _add("slab", slab, "Cruiser")
	var R = _add("ring", ring, "Tomb-ark")
	var T = _add("tower", tower, "Cruiser")

	# behaviour proofs, before the walk adds its own counts
	# 1. an authored muzzle wins, and more shots than points cycle them (contract: "When shots outnumber points" 3)
	# The two fixed barrels face the bow, so test cycling against a target both can bear on.
	var ahead := Vector3(40, 0, 0)
	var g: Array = S.hull.guns(0, "hbattery", ahead, 5)
	var srcs := {}
	var at := {}
	for m in g:
		srcs[str(m.get("src", "none"))] = true
		at["%.2f" % (m["p"] as Vector3).z] = int(at.get("%.2f" % (m["p"] as Vector3).z, 0)) + 1
	check(srcs.keys() == ["hp"], "slab slot 0 fires from its authored muzzles (got %s)" % str(srcs.keys()))
	check(at.size() == 2 and absi(int(at.values()[0]) - int(at.values()[1])) == 1, "five shots over two muzzles cycle them 3 and 2 (got %s)" % str(at))
	var g2: Array = S.hull.guns(0, "hbattery", ahead, 5)
	check((g2[0]["p"] as Vector3) != (g[0]["p"] as Vector3), "the next volley starts at the other muzzle (the rotating offset)")
	# 2. a weapon with no authored point falls back to the surface ray, never a box point
	var gr: Array = T.hull.guns(0, "hbattery", Vector3(0, 0, 40), 3)
	check(not gr.is_empty() and not (gr[0] as Dictionary).is_empty() and str(gr[0]["src"]) == "ray", "the tower's guns fall back to the surface ray")
	check(T.hull.attach_counts.get("gun", {}).get("ray", 0) == 3, "three ray answers counted on the tower")
	# 3. a hull with no plating at all (no triangles): every request is skipped and counted, none is placed on its box
	var empty := _stand("ST_empty", Vector3(0, 0, 80), [])
	var E = _add("empty", empty, "Cruiser")
	var asks: Array = [E.hull.bay(0, Vector3(40, 0, 0)), E.hull.core_point(),
		E.hull.jet(Vector3(5, 0, 2), Vector3(5, 0, 0), Vector3(0, 0, 1)), E.hull.surface_sample(1, 0.0)]
	asks.append_array(E.hull.guns(0, "hbattery", Vector3(0, 0, 40), 3))
	var placed := 0
	for a in asks:
		if not (a as Dictionary).is_empty():
			placed += 1
	check(placed == 0, "a hull with no triangles places nothing (%d of %d placed)" % [placed, asks.size()])
	check(E.hull.skipped() == asks.size(), "every one of its %d requests is counted as a skip (got %d)" % [asks.size(), E.hull.skipped()])
	fx.remove_ship("empty")
	# the ring has no bay: its launch is found on its plating (the ray through the hole misses, the deck above is found)
	var b: Dictionary = R.hull.bay(0, Vector3(40, 0, 0))
	check(not b.is_empty() and str(b["src"]) == "ray", "the ring's launch with no bay starts on its plating (got %s)" % str(b))
	# 4. the ring's core is the centre of volume of its triangles (it has no hp_core): its box centre, in the hole
	check(not R.hull.core_authored, "the ring has no authored core")
	# 5. breach anchors come from the authored points of their section
	var br: Dictionary = R.hull.breach_point(2, 0)
	check(not br.is_empty() and (br["p"] as Vector3).is_equal_approx(Vector3(7.5, 1.5, 0)), "the ring's prow wound sits on hp_breach_1")
	# 6. this check catches a point off the hull: a copy of the slab with one muzzle 3 units above its plate
	var broken := _stand("ST_slab_broken", Vector3(-60, 0, 40), [_mesh_of(wedge, slab_xf)])
	_hp(broken, "hp_w0_hbattery_T_0", Vector3(-4, 3.5, 1.0), Vector3(1, 0, 0), Vector3.UP, {"radius": 0.1})
	var Bk = _add("slab_broken", broken, "Cruiser")
	var before := failures
	print("[attach] the next refusal is expected: a muzzle moved 3 units off a copy of the stand-in slab")
	var wb := _walk("slab_broken", Bk, false)
	var refused := failures - before
	failures = before   # the expected refusal is the proof, not a failure of the check
	check(refused >= 1 and int(wb["off_hull"]) >= 1, "the walk refuses a muzzle 3 units off the hull")
	report["hulls"].erase("ST_slab_broken")
	fx.remove_ship("slab_broken")
	for id in ["slab", "ring", "tower"]:
		_walk(id, fx.ship(id), false)


# ---------------------------------------------------------------- every real hull present

func _real_hulls(only: Array) -> int:
	var base := "res://assets/ships"
	var da := DirAccess.open(base)
	var man: Dictionary = SV.manifest()
	var installed: Dictionary = man.get("ships", {})
	var codes := {}
	if only.is_empty():
		if da != null:
			for code in da.get_directories(): codes[code] = true
		for code in installed: codes[code] = true
	else:
		for code in only: codes[code] = true
	var missing := []
	report["missing_real_hulls"] = missing
	var by_code := {}
	for key in HT.AI_HULLS:
		by_code[str(HT.AI_HULLS[key])] = str(key).split("|")
	var n := 0
	var x := 0.0
	var sorted := codes.keys()
	sorted.sort()
	for code in sorted:
		var glb := base.path_join(code).path_join(code + ".glb")
		var entry = installed.get(code, {})
		var path := str(entry.get("res", "")) if entry is Dictionary else ""
		var built := not path.is_empty() and ResourceLoader.exists(path, "PackedScene")
		if not built and not FileAccess.file_exists(glb):
			if installed.has(code) or not only.is_empty(): missing.append(code)
			continue
		var fc: Array = by_code.get(code, ["meridian", "Cruiser"])
		var fac := str(fc[0]) if FLOOK.has(str(fc[0])) else "meridian"
		var cls := str(fc[1]) if FLOOK.has(str(fc[0])) else "Cruiser"
		var root3: Node3D
		var want: float = ROOT.game_length(code, cls)   # ShipView's own length for this hull (HULL_LEN, else its class)
		x += 80.0
		if built:
			var sv = SV.new()
			world.add_child(sv)
			sv.setup({"id": code, "fac": fac, "cls": cls, "facing": 0, "code": code}, Vector3(x, 0, 200), true)
			sv.set_process(false)
			if sv.hull_source != "ships":
				check(false, "%s: %s did not load as the authored hull" % [code, path])
				sv.queue_free()
				continue
			root3 = sv
		else:
			var doc := GLTFDocument.new()
			var st := GLTFState.new()
			if doc.append_from_file(ProjectSettings.globalize_path(glb), st) != OK:
				check(false, "%s: its glb does not load" % code)
				continue
			var scene: Node = doc.generate_scene(st)
			if not scene is Node3D:
				if scene != null: scene.free()
				check(false, "%s: its glb did not make a 3D scene" % code)
				continue
			var node := StandIn.new()
			node.code = code
			world.add_child(node)
			node.position = Vector3(x, 0, 200)
			# Issues 1309 and 1355: the hull scaled to its class length under the unscaled stand-in, as ShipView draws it
			# (tools/ci/world_root.gd); left at the glb's own size, about one unit long, the hit test misses small parts
			ROOT.hold(world, scene as Node3D, want, -1.0, node)
			root3 = node
		# The attach walk uses the hull analysis. Building each fitted shield does not affect its points or triangles.
		fx.add_ship("real_" + code, root3, {"faction": fac, "cls": cls, "size": 1.0, "code": code, "shielded": false})
		var s = fx.ship("real_" + code)
		check(ROOT.at_game_size(s, want), "%s: %s" % [code, ROOT.size_note(s, want)])
		_walk("real_" + code, s, true)
		fx.remove_ship("real_" + code)
		root3.queue_free()
		n += 1
	return n

func _brace_stance() -> void:
	var pic := SubViewport.new(); pic.size = Vector2i(1920, 1080); root.add_child(pic); var cam := Camera3D.new(); cam.fov = 45.0; pic.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, cos(0.98), sin(0.98)) * 170.0, Vector3.ZERO); fx.camera = cam; var made: Array[Node] = []; var ids: Array[String] = []
	var mk := func(id: String, fac: String, pos: Vector3, h := 0, two := false, cls := "Cruiser", sq := false) -> SV:
		var sv := SV.new(); world.add_child(sv); made.append(sv); sv.set_process(false); sv.hull = Node3D.new(); sv.add_child(sv.hull)
		var b := BoxMesh.new(); b.size = Vector3(14.0, 3.0, 5.0); var m := _mesh_of(b); sv.hull.add_child(m); sv.meshes = [m]; sv.fac = fac; sv.L = 29.0 if two else 17.3
		sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0) if two else Vector3.ZERO; sv._ring(); sv.set_marker(true); sv.step_board_mark_alpha(0.0, 1.0); sv.set_mark_visibility(true, false); sv.position = pos; sv.rotation.y = SV.yaw_of(h)
		fx.add_ship(id, sv, {"faction": fac, "cls": cls, "meshes": [m], "shielded": false, "squadron": sq, "cut_on_arrival": false}); ids.append(id); return sv
	var marks := func(sv: SV) -> int:
		var n := sv.get_node_or_null("fx_brace_stance") as MeshInstance3D
		if n == null or not n.visible or n.mesh == null or n.mesh.get_surface_count() < 2: return 0
		var v := (n.mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(); return 4 if v == 48 else (2 if v == 24 else -1)
	var pts := func(mi: MeshInstance3D) -> Array:
		var out: Array = []
		for si in mi.mesh.get_surface_count():
			var vs: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for i in range(0, vs.size(), 6): out.append([cam.unproject_position(mi.global_transform * ((vs[i] + vs[i + 5]) * 0.5)), cam.unproject_position(mi.global_transform * ((vs[i + 1] + vs[i + 2]) * 0.5))])
		return out
	var clear_px := func(sv: SV) -> float:
		var bm := sv.get_node_or_null("fx_brace_stance") as MeshInstance3D; var fa := sv.get_node_or_null("fx_phase_fold_a") as MeshInstance3D; var fb := sv.get_node_or_null("fx_phase_fold_b") as MeshInstance3D
		if bm == null or fa == null or fb == null or not bm.visible or not fa.visible or not fb.visible: return -1.0
		var fsegs: Array = (pts.call(fa) as Array) + (pts.call(fb) as Array); var best := INF
		for s1_v in pts.call(bm):
			for s2_v in fsegs:
				var cp := Geometry2D.get_closest_points_between_segments((s1_v as Array)[0] as Vector2, (s1_v as Array)[1] as Vector2, (s2_v as Array)[0] as Vector2, (s2_v as Array)[1] as Vector2)
				best = minf(best, cp[0].distance_to(cp[1]) - 3.5)
		return best
	var sw: SV = mk.call("bs_sw", "sunward", Vector3.ZERO, 0); var gw: SV = mk.call("bs_gw", "glasswrights", Vector3(0.0, 0.0, HT.HEX_ACROSS), 0)
	fx.sync_ship("bs_gw", {"braced": true, "covered": null}); fx.sync_ship("bs_sw", {"braced": false, "covered": "bs_gw"}); fx.finish_sync(); check(marks.call(gw) == 0 and marks.call(sw) == 0, "glasswright alone cannot brace or cover")
	fx.sync_ship("bs_gw", {"braced": true, "covered": "bs_sw", "fold": true}); fx.sync_ship("bs_sw", {"braced": true, "covered": null}); fx.finish_sync(); var rf_ok: bool = marks.call(sw) == 4 and marks.call(gw) == 2
	fx.sync_ship("bs_sw", {"braced": false}); fx.sync_ship("bs_gw", {"covered": null}); fx.finish_sync(); fx.sync_ship("bs_sw", {"braced": true}); fx.sync_ship("bs_gw", {"covered": "bs_sw", "fold": true}); fx.finish_sync()
	check(rf_ok and marks.call(sw) == 4 and marks.call(gw) == 2, "both sync orders match; covered glasswright gets 2 tabs and 0 hooks")
	var gw_mi := gw.get_node("fx_brace_stance") as MeshInstance3D; var xf_fold := gw_mi.global_transform; fx.sync_ship("bs_gw", {"fold": false}); fx.step(0.016); check(gw_mi.global_transform.is_equal_approx(xf_fold), "cover tabs stay fixed on fold spend")
	fx.sync_ship("bs_gw", {"fold": true}); fx.step(0.016); var lock_ok := true; var min_clear := INF
	for h in 6:
		gw.rotation.y = SV.yaw_of(h); sw.rotation.y = SV.yaw_of(h); gw.set_selected(h == 1); gw.set_mark_visibility(h != 1, h == 1); cam.look_at_from_position(Vector3(sin(float(h) * 0.4) * sin(0.98), cos(0.98), cos(float(h) * 0.4) * sin(0.98)) * 170.0, Vector3.ZERO); fx.step(0.016)
		var rx := Vector3(cam.global_basis.x.x, 0.0, cam.global_basis.x.z).normalized(); var want_b := Basis(rx, Vector3.UP, Vector3(-rx.z, 0.0, rx.x))
		if not gw_mi.global_transform.basis.is_equal_approx(want_b) or not (sw.get_node("fx_brace_stance") as MeshInstance3D).global_transform.basis.is_equal_approx(want_b): lock_ok = false
		min_clear = minf(min_clear, float(clear_px.call(gw)))
	check(lock_ok and min_clear >= 2.0, "camera-axis lock across 6 headings/orbit/selection and fold clearance >= 2 px (%.2f)" % min_clear)
	gw.set_selected(false); gw.set_mark_visibility(true, false); cam.look_at_from_position(Vector3(0.0, cos(0.98), sin(0.98)) * 170.0, Vector3.ZERO); var d2: SV = mk.call("bs_d2", "sunward", Vector3(-35.0, 0.0, 0.0), 1, true); var g2: SV = mk.call("bs_g2", "glasswrights", Vector3(35.0, 0.0, 0.0), 4, true)
	fx.sync_ship("bs_d2", {"braced": true}); fx.sync_ship("bs_g2", {"covered": "bs_d2", "fold": true}); fx.step(0.016); var d2_c := d2.mark_cells(); var d2_mi := d2.get_node("fx_brace_stance") as MeshInstance3D
	check(marks.call(d2) == 4 and d2.find_children("fx_brace*", "", true, false).size() == 1 and d2_mi.global_position.is_equal_approx(Vector3((d2_c[0].x + d2_c[1].x) * 0.5, d2_mi.global_position.y, (d2_c[0].y + d2_c[1].y) * 0.5)) and marks.call(g2) == 2 and float(clear_px.call(g2)) >= 2.0, "2-cell mark_cells shoulders at 60/240 deg and fold clearance")
	fx.sync_ship("bs_sw", {"hp": 80}); fx.sync_ship("bs_gw", {"hp": 80}); fx.finish_sync(); check(marks.call(sw) == 4 and marks.call(gw) == 2, "partial updates preserve brace/cover")
	var m1: SV = mk.call("bs_m1", "meridian", Vector3(18.0, 0.0, 0.0), 2); var m2: SV = mk.call("bs_m2", "meridian", Vector3(36.0, 0.0, 18.0), 3); var m3: SV = mk.call("bs_m3", "meridian", Vector3(-18.0, 0.0, 18.0), 0); fx.sync_ship("bs_m1", {"covered": "bs_sw"}); fx.sync_ship("bs_m2", {"covered": "bs_m1"}); fx.sync_ship("bs_m3", {"relayBy": {"id": "bs_sw", "v": 0.25}}); fx.finish_sync()
	check(marks.call(m1) == 2 and marks.call(m2) == 0 and marks.call(m3) == 0, "wall brace multi-cover; no chain; relay alone gets no tabs")
	fx.sync_ship("bs_m1", {"braced": true}); fx.finish_sync(); var mid_b: bool = marks.call(m1) == 4; fx.sync_ship("bs_m1", {"braced": false}); fx.finish_sync(); check(mid_b and marks.call(m1) == 2, "cover -> own Brace -> cover")
	sw.set_mark_visibility(false, false); fx.step(0.016); var h_ring: bool = marks.call(sw) == 0; sw.set_mark_visibility(true, false); sw.set_cut_overlay_alpha(0.0); fx.step(0.016); var h_cut: bool = marks.call(sw) == 0; sw.set_cut_overlay_alpha(1.0); sw.step_board_mark_alpha(0.0, 0.0); fx.step(0.016); var h_zoom: bool = marks.call(sw) == 0
	sw.step_board_mark_alpha(0.0, 1.0); sw.set_mark_visibility(false, true); fx.reduce_flashing = true; fx.reduce_motion = true; sw.ring.scale = Vector3(1.07, 1.0, 1.07); fx.step(0.016); var sw_mi := sw.get_node("fx_brace_stance") as MeshInstance3D; var rf_f := float((sw_mi.mesh.surface_get_material(1) as ShaderMaterial).get_shader_parameter("fade")); var rm_v := (sw_mi.mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	sw.ring.scale = Vector3(0.93, 1.0, 0.93); fx.step(0.016); check(h_ring and h_cut and h_zoom and is_equal_approx(rf_f, 0.60) and rm_v == (sw_mi.mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] as PackedVector3Array), "hide on rings-off/cinema/zoom, 60% reduce flashing, still reduce motion")
	fx.reduce_flashing = false; fx.reduce_motion = false; sw.ring.scale = Vector3.ONE; sw.set_mark_visibility(true, false); fx.sync_ship("bs_sw", {"braced": false}); fx.finish_sync(); var rel_z: bool = marks.call(gw) == 0 and marks.call(m1) == 0
	fx.sync_ship("bs_sw", {"braced": true}); fx.finish_sync(); fx.remove_ship("bs_sw"); fx.sync_ship("bs_gw", {"hp": 70}); fx.finish_sync(); var rem_z: bool = marks.call(gw) == 0 and marks.call(m1) == 0 and sw.find_children("fx_brace*", "", true, false).is_empty()
	var sw2: SV = mk.call("bs_sw", "sunward", Vector3.ZERO, 0); fx.sync_ship("bs_sw", {"braced": true}); fx.finish_sync(); check(rel_z and rem_z and marks.call(sw2) == 4 and marks.call(gw) == 0, "protector release/removal clears recipients; ID reuse evicts stale cover")
	var sq: SV = mk.call("bs_sq", "sunward", Vector3(0.0, 0.0, -18.0), 0, false, "Squadron", true); var st: SV = mk.call("bs_st", "sunward", Vector3(0.0, 0.0, -36.0), 0, false, "Station", false); fx.sync_ship("bs_sq", {"braced": true, "covered": "bs_sw"}); fx.sync_ship("bs_st", {"braced": true, "covered": "bs_sw"}); fx.sync_ship("bs_m2", {"covered": "bs_sq"}); fx.finish_sync(); check(marks.call(sq) == 0 and marks.call(st) == 0 and marks.call(m2) == 0, "non-ships get no marks and cannot cover")
	for id in ids: fx.remove_ship(id)
	for n in made: n.queue_free()
	fx.camera = null; pic.queue_free()
