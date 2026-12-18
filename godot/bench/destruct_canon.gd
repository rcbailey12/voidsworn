extends RefCounted
## Refs #3080. Shared by the stand-in's probe, its check and its PC job, and runs unchanged on a commit without the
## stand-in (the PC job copies it onto the control side): the test hulls, the wound marks and the job, and the canonical
## geometry of a wound rebuild and a death cut.
##
## Canonical geometry (Artoo on PR 3093: sums can hide a seam in a different place): every drawn triangle as its three
## vertices (position, normal, colour and the mark's CUSTOM0 for the wound's own meshes), rotated to start at its least
## vertex so winding is kept, sorted, and hashed per cell of the hull (L / 32) and per category:
##   surf<k>         rebuilt hull surface k, removed (zero-area) faces left out
##   inside          the wound's inside mesh (backs, walls, dressing, cups) without the cut lips
##   inside_lip      the cut lips (PART_LIP), the only part the shared-edge owner rule (issue 3080) can move
##   skin            the overlay skin
##   death<p>_<s>    death piece p, surface s
##   death<p>_cap    death piece p, separately uploaded cap
## Two runs match where every category has the same cells, counts and hashes.

const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")

const REAL := {"I15_11": ["glasswrights", "Cruiser"], "V16_37": ["sunward", "Cruiser"], "B21_11": ["chorus", "Cruiser"],
	"H10_23": ["meridian", "Battleship"], "C15s_23": ["hullbreakers", "Cruiser"], "D21_23": ["eclipse", "Cruiser"],
	"I8_37": ["glasswrights", "Ark"], "B22_11": ["chorus", "Carrier"]}
const LOOKS := [["torp", 3], ["macro", 3], ["lance", 3], ["plasma", 2], ["flak", 2]]


# A dense ellipsoid hull with fine ridges (about 2 * segs * segs * 0.42 triangles), a stand-in for the 858k Glasswright;
# plates adds six big flat kit plates to the same surface (the refine splits them under marks).
static func dense_mesh(segs: int, plates := false) -> ArrayMesh:
	var sm := SphereMesh.new()
	sm.radial_segments = segs
	sm.rings = maxi(8, int(segs * 0.42))
	sm.radius = 1.0
	sm.height = 2.0
	var arr: Array = sm.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in v.size():
		var p := v[i]
		var ridge := 1.0 + 0.012 * sin(p.x * 90.0) * sin(atan2(p.z, p.y) * 24.0)
		v[i] = Vector3(p.x * 12.0, p.y * 2.5 * ridge, p.z * 4.0 * ridge)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TANGENT] = null
	if plates:
		var vi: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var nv := v.size()
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		for k in 6:
			var x0 := -10.0 + k * 3.4
			for c in [Vector3(x0, 2.6, -1.5), Vector3(x0 + 3.0, 2.6, -1.5), Vector3(x0 + 3.0, 2.6, 1.5), Vector3(x0, 2.6, 1.5)]:
				v.append(c)
				uv.append(Vector2.ZERO)
			var b := nv + k * 4
			vi.append_array(PackedInt32Array([b, b + 2, b + 1, b, b + 3, b + 2]))
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_INDEX] = vi
		arr[Mesh.ARRAY_NORMAL] = null
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
	am.surface_set_material(0, StandardMaterial3D.new())
	return am


# The synthetic dense ship "P" on a fresh fx under world; returns [fx, ship, its MeshInstance3D].
# fx_in: add the ship to this running fx (id at pos) instead of a fresh manual one.
# mesh_in: share this mesh (two ships of one hull); yaw turns the ship about its up axis; local: the mesh's own place in
# the ship.
static func synthetic_ship(world: Node3D, segs: int, plates: bool, authored: bool, faction := "glasswrights", fx_in = null, id := "P",
		pos := Vector3.ZERO, mesh_in: Mesh = null, yaw := 0.0, local := Transform3D()) -> Array:
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	body.rotation.y = yaw
	var mi := MeshInstance3D.new()
	mi.mesh = mesh_in if mesh_in != null else dense_mesh(segs, plates)
	mi.transform = local
	body.add_child(mi)
	var fx = fx_in
	if fx == null:
		fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"camera": null, "quality": "max", "seed": 20261206})
		fx.defer_initial_cuts = true
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	if fx_in == null:
		fx._later.clear()
	var s = fx.ship(id)
	s.hull.authored = authored
	for i in 3:
		var x := (i - 1) * 7.0
		s._anchors["a%d" % i] = {"p": Vector3(x, 2.5, 0), "n": Vector3.UP, "t": {}}
		s._anchors["b%d" % i] = {"p": Vector3(x + 2.0, 2.3, 1.2), "n": Vector3(0, 0.9, 0.3).normalized(), "t": {}}
	return [fx, s, mi]


# An installed A4 hull (gen = the installed godot/gen) as ship "P" on a fresh fx; [] when it cannot load.
static func real_ship(world: Node3D, gen: String, code: String) -> Array:
	if not REAL.has(code):
		printerr("CANON unknown hull ", code)
		return []
	var row: Array = REAL[code]
	SV.manifest_path = gen.path_join("manifest.json")
	var path := gen.path_join("ships/%s.scn" % code)
	var ships: Dictionary = SV.manifest().get("ships", {})
	if not ships.has(code) or not ResourceLoader.exists(path, "PackedScene"):
		printerr("CANON missing A4 scene: ", path)
		return []
	ships[code]["res"] = path
	var sv := SV.new()
	world.add_child(sv)
	seed(2070)
	sv.setup({"id": "P", "code": code, "fac": row[0], "cls": row[1], "facing": 0, "hp": 100, "maxHp": 100, "size": 1.0}, Vector3.ZERO, true)
	sv.set_process(false)
	if not sv.a4:
		printerr("CANON did not load the A4 hull: ", code)
		return []
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "seed": 20261026, "shake": 0.0})
	fx.defer_initial_cuts = true
	fx.add_ship("P", sv, {"faction": row[0], "cls": row[1], "code": code, "size": 1.0, "shielded": false})
	return [fx, fx.ship("P")]


# All three sections' planned stage 4 marks plus five weapon looks on the hull's side: the same marks on every commit.
static func ents(fx, s) -> Array:
	var out: Array = []
	for i in 3:
		out.append_array(s._plan(fx, i, 4))
	var h = s.hull
	for j in LOOKS.size():
		var hit: Dictionary = h.hit_point(h.c + Vector3(0, h.H, h.W) * 3.0, j % 3)
		if hit.is_empty():
			continue
		out.append_array(BREACH.marks_for(h, LOOKS[j][0], LOOKS[j][1], hit["p"], hit["n"], -(hit["n"] as Vector3), 1.3 + j, str(s.faction)))
	return BREACH.cap_holes(out)


# Worker-only measurements and cache checks leave the scene untouched.
static func worker_rebuild(s, ents_in: Array, cache := {}) -> Dictionary:
	if s._orig.is_empty():
		s._orig = BREACH.gather(s)
	var h = s.hull
	var job := {"surfs": s._orig, "ents": ents_in, "q": h.L * 2e-4, "cell": h.L / 16.0, "ovl": h.L * 0.0006, "hull": h,
		"organic": s.faction == "chorus", "wound_kind": int(s.fac.get("wound_kind", 0)), "mesh_on_worker": false}
	var work := BREACH.RebuildWork.new()
	work.surface_cache = cache
	var tid := WorkerThreadPool.add_task(BREACH.rebuild.bind(work, job))
	WorkerThreadPool.wait_for_task_completion(tid)
	var helpers = DEATH.take_cut_helper_ids()
	if helpers != null:
		for hid in helpers:
			WorkerThreadPool.wait_for_task_completion(hid)
	return work.out


# Run the ship's actual damage request and apply. Wait before flush so a dense hull may exceed the drain deadline.
static func rebuild(tree: SceneTree, fx, s, marks: Array) -> Dictionary:
	if s.has_meta("cut_job"):
		s.remove_meta("cut_job")   # no speculative refresh of the previous, already joined cut
	s._ents = [marks, [], []]
	s._dmg_request(fx)
	if s._dmg_task < 0:
		return {}
	while not WorkerThreadPool.is_task_completed(s._dmg_task):
		await tree.process_frame
	s.flush_damage(fx)
	return s._dmg_job.get("out", {})


# The cut must read the applied arrays, not a second copy gathered from the pristine mesh.
static func matches_damage(s, inputs: Dictionary) -> bool:
	if not s.cut_matches_damage(inputs) or not s._dmg_job.has("out"):
		return false
	var wounds: Array = s._dmg_job.get("ents", []).filter(func(e): return e.has_cut())
	if s.faction == "sunward" and inputs.get("open_wounds", []) != wounds:
		return false
	if inputs.has("labels") and inputs["labels"].get("wounds", []) != wounds:
		return false
	var rebuilt := false
	for arr in s._dmg_job["out"]["surfs"]:
		if arr == null:
			continue
		rebuilt = true
		if not inputs["surfs"].any(func(sd): return is_same(arr, sd["arrays"])):
			return false
	return rebuilt or wounds.is_empty()


# The death cut's pieces (the precompute on its worker, then finish); [] when the ship has no cut. Await it.
static func death_pieces(tree: SceneTree, fx, s) -> Array:
	var was_dead: bool = s.dead
	if not s.hull.destruct_v2.is_empty():
		DEATH._freeze_label_frames(s, s.root.global_transform.affine_inverse())
		s.dead = true   # labelled hulls only cut the final snapshot
	DEATH.precompute(fx, s)
	s.dead = was_dead
	if not s.has_meta("cut_job"):
		return []
	var job: Dictionary = s.get_meta("cut_job")
	var matched := matches_damage(s, job)
	while s.has_meta("cut_task") and not WorkerThreadPool.is_task_completed(s.get_meta("cut_task")):
		await tree.process_frame
	DEATH.finish_precompute(fx, s)
	if not matched:
		printerr("CANON death cut missed the applied wound inputs")
		return []
	return job.get("out", [])


# ---------------------------------------------------------------- canonical geometry

static func wound_canon(res: Dictionary, L: float) -> Dictionary:
	var cats := {}
	var cell := L / 32.0
	var k := 0
	for a in res.get("surfs", []):
		if a != null:
			_add(cats, "surf%d" % k, a, cell, false, -1)
		k += 1
	if res.get("inside_a") != null:
		_add(cats, "inside", res["inside_a"], cell, true, 0)
		_add(cats, "inside_lip", res["inside_a"], cell, true, 1)
	if res.get("skin_a") != null:
		_add(cats, "skin", res["skin_a"], cell, true, -1)
	return _seal(cats)


static func death_canon(pieces: Array, L: float) -> Dictionary:
	var cats := {}
	var cell := L / 32.0
	for p in pieces.size():
		var surfs: Array = pieces[p].get("surfs", [])
		for j in surfs.size():
			_add(cats, "death%d_%d" % [p, j], surfs[j]["arrays"], cell, false, -1)
		if pieces[p].has("cap"):
			_add(cats, "death%d_cap" % p, pieces[p]["cap"], cell, false, -1)
	return _seal(cats)


# Which categories differ between two canons: {category: [cells differing, triangles in a, triangles in b]}.
static func diff(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	var keys := {}
	for c in a:
		keys[c] = true
	for c in b:
		keys[c] = true
	for c in keys:
		var ca: Dictionary = a.get(c, {"cells": {}, "tris": 0})
		var cb: Dictionary = b.get(c, {"cells": {}, "tris": 0})
		var n := 0
		var cells := {}
		for x in ca["cells"]:
			cells[x] = true
		for x in cb["cells"]:
			cells[x] = true
		for x in cells:
			if ca["cells"].get(x, "") != cb["cells"].get(x, ""):
				n += 1
		if n > 0:
			out[c] = [n, int(ca["tris"]), int(cb["tris"])]
	return out


# lip: -1 every triangle, 0 all but the cut lips, 1 only the cut lips (by the vertex colour's part, red = PART_LIP).
static func _add(cats: Dictionary, cat: String, arr: Array, cell: float, wound_mesh: bool, lip: int) -> void:
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx = arr[Mesh.ARRAY_INDEX]
	var N = arr[Mesh.ARRAY_NORMAL]
	var C = arr[Mesh.ARRAY_COLOR]
	var C0 = arr[Mesh.ARRAY_CUSTOM0] if wound_mesh else null
	var has_i := idx != null and not (idx as PackedInt32Array).is_empty()
	var has_n := N != null and (N as PackedVector3Array).size() == P.size()
	var has_c := C != null and (C as PackedColorArray).size() == P.size()
	var has_c0 := C0 != null and (C0 as PackedFloat32Array).size() == P.size() * 4
	var nt := ((idx as PackedInt32Array).size() if has_i else P.size()) / 3
	var bucket: Dictionary = cats.get(cat, {})
	var vs := ["", "", ""]
	for t in nt:
		var ia := [0, 0, 0]
		for j in 3:
			ia[j] = (idx as PackedInt32Array)[t * 3 + j] if has_i else t * 3 + j
		if has_i and ia[0] == ia[1] and ia[1] == ia[2]:
			continue   # a removed face stays in the buffer as a zero-area one
		if lip >= 0:
			var is_lip := has_c and absf((C as PackedColorArray)[ia[0]].r - BREACH.PART_LIP) < 1e-4
			if is_lip != (lip == 1):
				continue
		var cen := Vector3.ZERO
		for j in 3:
			var i: int = ia[j]
			var p := P[i]
			cen += p
			var line := "%.5f,%.5f,%.5f" % [p.x, p.y, p.z]
			if has_n:
				var n: Vector3 = (N as PackedVector3Array)[i]
				line += "/%.3f,%.3f,%.3f" % [n.x, n.y, n.z]
			if has_c:
				var c: Color = (C as PackedColorArray)[i]
				line += "/%.3f,%.3f,%.3f" % [c.r, c.g, c.b]
			if has_c0:
				var f: PackedFloat32Array = C0
				line += "/%.4f,%.4f,%.4f,%.4f" % [f[i * 4], f[i * 4 + 1], f[i * 4 + 2], f[i * 4 + 3]]
			vs[j] = line
		var r := 0
		if vs[1] < vs[r]:
			r = 1
		if vs[2] < vs[r]:
			r = 2
		var tri: String = vs[r] + "|" + vs[(r + 1) % 3] + "|" + vs[(r + 2) % 3]
		var q := (cen / 3.0 / cell).floor()
		var key := "%d,%d,%d" % [int(q.x), int(q.y), int(q.z)]
		if not bucket.has(key):
			bucket[key] = []
		(bucket[key] as Array).append(tri)
	cats[cat] = bucket


static func _seal(cats: Dictionary) -> Dictionary:
	var out := {}
	for cat in cats:
		var cells := {}
		var tris := 0
		for key in cats[cat]:
			var lines := PackedStringArray(cats[cat][key])
			lines.sort()
			tris += lines.size()
			cells[key] = "%d:%s" % [lines.size(), "\n".join(lines).md5_text()]
		out[cat] = {"cells": cells, "tris": tris}
	return out
