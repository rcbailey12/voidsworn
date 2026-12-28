extends SceneTree
# Issue 4920 (PT10 G6-1): the death cut costs less worker time and hands back the same pieces, to the bit.
# `Main` at the end of this file is the cut as it was on main at 37d3fe86fb, copied by script and frozen. Every row below
# runs the same input through it and through the live fx_death.gd and compares the bytes, so a changed vertex, normal,
# tangent, index, seam sample, collider point or reach fails, and so does a changed order or the sign of a zero.
#   1. _piece_reach and _extreme_points on 400 seeded clouds: ties, sorted rows, far offsets, copies and points that are
#      not finite. The reach is also held against a plain search and must never fall short of it.
#   2. _cut_surface on 240 seeded surfaces: every mix of attributes, mirrored and stretched frames, labels with dropped
#      triangles, whole surfaces, wounds, and cuts with and without a plan.
#   3. Whole cuts of a dense six-surface hull in each faction, sound and wounded, on one thread and on the worker lanes.
#      Sunward and Meridian must keep their torn open bays (Playtest 8 note 037): bent room corners and raised lips.
#   4. The baked A16 fixture, a real authored hull.
# Then the times, old and new in turn in this one process. They are printed, not judged, because the runners vary.
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_cut_speedup_check.gd
# More real hulls (they are only read): -- C:/abs/V17_37.glb,sunward,Battleship C:/abs/H10_23.glb,meridian,Battleship

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PLAN := DEATH.PLAN
const PROXY := DEATH.PROXY
const SECTION := DEATH.SECTION
const TEARS := DEATH.TEARS
const CAPS := DEATH.CAPS
const BREACH := DEATH.BREACH
const CANON := preload("res://bench/destruct_canon.gd")
const FX := preload("res://fx/fx.gd")
const FLEETS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const OPEN_BAY := ["sunward", "meridian"]
const A16 := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

var failures := 0
var world: Node3D
var totals := {}   # stage -> [main ms, new ms]


func _init() -> void:
	GUARD.arm(self, "pt10_g6_cut_speedup_check", 900.0 if not OS.get_cmdline_user_args().is_empty() else 220.0)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	failures += int(not ok)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	DEATH._init_dirs()
	_reach_clouds()
	_surfaces()
	for faction: String in FLEETS:
		await _fleet_cut(faction, 200 if faction == "sunward" else 120)   # Sunward's plating is dense enough for every lane batch
	await _real_hull(A16, "hullbreakers", "Battle-barge")
	for arg: String in OS.get_cmdline_user_args():
		var row := arg.split(",")
		if row.size() == 3: await _real_hull(row[0], row[1], row[2])
	for stage: String in totals:
		var t: Array = totals[stage]
		print("PT10_G6 total %-8s main_ms=%.1f new_ms=%.1f (%.2fx)" % [stage, t[0], t[1], float(t[0]) / maxf(float(t[1]), 0.001)])
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	print("PT10_G6_CUT_SPEEDUP %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


# ---------------------------------------------------------------- 1. reach and collider points

func _reach_clouds() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4920
	var reach_bad := 0
	var short := 0
	var points_bad := 0
	for k in 400:
		var pc := {"surfs": []}
		var n := [1, 2, 5, 40, 700, 3000][k % 6] as int
		var size: float = [0.01, 1.0, 30.0, 4000.0][k % 4]
		var mid: Vector3 = Vector3(r.randf_range(-1, 1), r.randf_range(-1, 1), r.randf_range(-1, 1)) * size * [0.0, 3.0, 200.0][k % 3]
		var cloud := PackedVector3Array()
		for part in 1 + k % 3:
			var pv := PackedVector3Array()
			for i in n:
				var p := Vector3(r.randf_range(-1, 1), r.randf_range(-0.3, 0.3), r.randf_range(-0.4, 0.4))
				match k % 5:
					1: p = p.snapped(Vector3.ONE * 0.25)              # many exact ties
					2: p.x = float(i) / n                             # sorted bow to stern: a new record at almost every vertex
					3: p = Vector3(cos(i * 0.7), p.y, sin(i * 0.7))   # a ring: every vertex about equally far
					4: p = pv[i - 1] if i % 2 == 1 else p             # copies, as a flat-shaded mesh has
				pv.append(mid + p * size)
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = pv
			if part == 2: pc["cap"] = arr
			else: pc["surfs"].append({"arrays": arr})
			cloud.append_array(pv)
		var got := DEATH._piece_reach(pc)
		reach_bad += int(var_to_bytes(got) != var_to_bytes(Main._piece_reach(pc)))
		short += int(got < _true_reach(cloud))
		if k % 7 == 0:
			for bad: Vector3 in [Vector3(NAN, 0, 0), Vector3(0, INF, 0), Vector3(0, 0, -INF)]: cloud.insert(r.randi() % cloud.size(), bad)
		points_bad += int(var_to_bytes(DEATH._extreme_points(cloud)) != var_to_bytes(Main._extreme_points(cloud)))
	_check(reach_bad == 0, "reach: the same number to the bit on 400 clouds (%d differ)" % reach_bad)
	_check(short == 0, "reach: never short of the farthest vertex (%d short)" % short)
	_check(points_bad == 0, "collider points: the same points in the same order on 400 clouds (%d differ)" % points_bad)
	_check(DEATH._piece_reach({"surfs": []}) == -1.0, "reach: a piece without vertices still says -1")
	var stop := DEATH.CutAbort.new()
	stop.cancel()
	_check(DEATH._piece_reach({"surfs": [{"arrays": [PackedVector3Array([Vector3.ONE])]}]}, stop) == -1.0, "reach: a cancelled cut stops at once")


# The farthest vertex from the middle of the box, on the board plane, by plain search.
static func _true_reach(cloud: PackedVector3Array) -> float:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for p in cloud:
		lo = lo.min(p)
		hi = hi.max(p)
	var mid := (lo + hi) * 0.5
	var far := 0.0
	for p in cloud:
		far = maxf(far, (p.x - mid.x) * (p.x - mid.x) + (p.z - mid.z) * (p.z - mid.z))
	return sqrt(far)


# ---------------------------------------------------------------- 2. one surface at a time

func _surfaces() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 37
	var seen := {"mirror": 0, "labels": 0, "whole": 0, "wounds": 0, "plan": 0, "warp": 0, "split": 0, "tangents": 0, "bare": 0}
	var bad := ""
	for k in 240:
		var box := BoxMesh.new()
		box.size = Vector3(12.0, 2.0, 4.0)
		box.subdivide_width = r.randi_range(0, 14)
		box.subdivide_height = r.randi_range(0, 3)
		box.subdivide_depth = r.randi_range(0, 6)
		var arr := _rich(box.get_mesh_arrays(), r)
		for key: int in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
			if r.randf() < 0.25: arr[key] = null
		if k % 9 == 0: arr[Mesh.ARRAY_INDEX] = null   # an unindexed surface: every third vertex starts a triangle
		var stretch := Vector3(r.randf_range(0.4, 1.8), r.randf_range(0.4, 1.8), r.randf_range(0.4, 1.8))
		if k % 3 == 0: stretch.z = -stretch.z
		var xf := Transform3D(Basis.from_euler(Vector3(0, r.randf_range(-0.3, 0.3), 0)) * Basis.from_scale(stretch), Vector3(r.randf(), 0, 0))
		var interior := r.randf() < 0.4
		var sd := {"arrays": arr, "xf": xf, "mat": null, "interior": interior, "skin": not interior and r.randf() < 0.5, "fmt": 0}
		var ns := r.randi_range(1, 5)
		var idx: Variant = arr[Mesh.ARRAY_INDEX]
		var tris: int = ((idx as PackedInt32Array).size() if idx is PackedInt32Array else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
		var job := {"L": 14.0, "faction": FLEETS[k % 6], "organic": k % 6 == 3, "authored": r.randf() < 0.7}
		var plan := {}
		var warp: Array = []
		match k % 4:
			0:
				var labels := PackedInt32Array()   # runs of neighbours, some of them dropped
				var at := 0
				for t in tris:
					if r.randf() < 0.2: at = r.randi_range(-1, ns - 1)
					labels.append(at)
				sd["label_pieces"] = labels
			1: sd["whole_piece"] = r.randi_range(0, ns - 1)
			2:
				plan = _plan(r, 14.0, bool(job["authored"]))
				ns = int(plan["n_main"]) + int(plan["n_frag"])
				if r.randf() < 0.2: sd["anchor"] = Vector3(r.randf_range(-6, 6), 0, 0)
			3: warp = PLAN._waves(r, 14.0, 0.7, 3) if r.randf() < 0.5 else []
		if r.randf() < 0.3: sd["open_wounds"] = [_wound(Vector3(r.randf_range(-4, 4), 1.0, 0.0))]
		var seeds := PackedVector3Array()
		for c in ns: seeds.append(Vector3(-6.0 + 12.0 * (c + 0.5) / ns, r.randf_range(-1, 1), r.randf_range(-1, 1)))
		var old := DEATH._blank_pieces(job, plan, ns, ns)
		var new := DEATH._blank_pieces(job, plan, ns, ns)
		Main._cut_surface(job, sd, old, ns, plan, warp, seeds, null)
		DEATH._cut_surface(job, sd, new, ns, plan, warp, seeds, null)
		var why := _differ(old, new)
		if bad.is_empty() and not why.is_empty(): bad = "surface %d: %s" % [k, why]
		seen["mirror"] += int(xf.basis.determinant() < 0.0)
		seen["labels"] += int(sd.has("label_pieces"))
		seen["whole"] += int(sd.has("whole_piece"))
		seen["wounds"] += int(sd.has("open_wounds"))
		seen["plan"] += int(not plan.is_empty())
		seen["warp"] += int(not warp.is_empty())
		seen["split"] += int(new.filter(func(pc: Dictionary) -> bool: return int(pc["n"]) > 0).size() > 1)
		seen["tangents"] += int(arr[Mesh.ARRAY_TANGENT] != null)
		seen["bare"] += int(arr[Mesh.ARRAY_NORMAL] == null)
	_check(bad.is_empty(), "surfaces: 240 seeded surfaces come out the same to the byte %s" % bad)
	_check(seen.values().min() >= 15, "surfaces: every kind of input was drawn often enough %s" % seen)


# A box with every attribute a painted hull carries.
static func _rich(arr: Array, r: RandomNumberGenerator) -> Array:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	var tng: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
	for i in v.size():
		uv2.append(Vector2(v[i].x, v[i].z) * 0.1)
		col.append(Color(r.randf(), r.randf(), r.randf(), 1.0))
		if r.randf() < 0.3: tng[i * 4 + 3] = -tng[i * 4 + 3]
	arr[Mesh.ARRAY_TANGENT] = tng
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_COLOR] = col
	return arr


# Two torn breaks, a drilled bite and thrown chips, as fracture_plan lays them out.
static func _plan(r: RandomNumberGenerator, L: float, authored: bool) -> Dictionary:
	var breaks: Array = []
	for x: float in [-0.21 * L, 0.16 * L]:
		breaks.append({"at": Vector3(x, 0, 0), "n": Vector3(1, 0, 0.1).normalized(), "k": 0.12, "side": Vector3.BACK, "zk": 0.2,
			"waves": PLAN._waves(r, L, L * 0.012, 3)})
	return {"L": L, "n_main": 3, "n_frag": 3, "scorch": [], "authored": authored, "breaks": breaks,
		"bite": {"c": Vector3(-0.1 * L, 1.0, 0.0), "rx": 0.075 * L, "ry": 0.068 * L, "drill": 0.06 * L, "out": Vector3.UP,
			"waves": PLAN._waves(r, L, 0.1, 2), "subs": PackedVector3Array([Vector3(-0.1 * L, 1.0, 0.0)]), "first": 3},
		"chips": {"band": 0.03 * L, "per": 1, "reach": 0.035 * L, "first": 4,
			"seeds": PackedVector3Array([Vector3(-0.21 * L, 0.9, 0.45), Vector3(0.16 * L, 0.9, -0.45)])}}


static func _wound(at: Vector3) -> BREACH.Ent:
	var e := BREACH.hole(null, at, Vector3.UP, 0.78, 0.0, 0.0, 0.42)
	e.cut = 0.3
	return e


# ---------------------------------------------------------------- 3 and 4. whole cuts

func _fleet_cut(faction: String, segs: int) -> void:
	var job := _fleet_job(faction, segs)
	var sound: int = await _compare("%s sound" % faction, job, faction in OPEN_BAY, 1)
	# On the job for the Sunward and Meridian liners, as the game does, and on the plating so all six factions lose some.
	job["open_wounds"] = [_wound(Vector3(0.6, 2.2, 0.3)), _wound(Vector3(-5.0, 2.0, -0.6))]
	job["surfs"][0]["open_wounds"] = job["open_wounds"]
	var wounded: int = await _compare("%s wounded" % faction, job, faction in OPEN_BAY, 1)
	_check(wounded < sound, "%s: the wounds took plating away (%d vertices, %d before)" % [faction, wounded, sound])


# A dense painted shell with its liner, a deck, bulkheads, a mirrored set of fittings and a turret. The Chorus is left
# without a plan, so it ruptures along warped lines.
func _fleet_job(faction: String, segs: int) -> Dictionary:
	var r := RandomNumberGenerator.new()
	r.seed = hash(faction)
	var L := 24.0
	var shell: Array = CANON.dense_mesh(segs).surface_get_arrays(0)
	var st := SurfaceTool.new()
	st.create_from_arrays(shell)
	st.generate_tangents()
	shell = _rich(st.commit_to_arrays(), r)
	var surfs: Array = [{"arrays": shell, "skin": true, "xf": Transform3D(Basis.from_euler(Vector3(0, 0.01, 0)), Vector3.ZERO)}]
	surfs.append({"arrays": shell, "interior": true, "room_finish": true, "xf": Transform3D(Basis.from_scale(Vector3.ONE * 0.9), Vector3.ZERO)})
	for row: Array in [[Vector3(20, 0.1, 5), Vector3(0, -0.4, 0)], [Vector3(0.1, 2.6, 4.5), Vector3(-0.21 * L, 0, 0)], [Vector3(0.1, 2.6, 4.5), Vector3(0.16 * L, 0, 0)]]:
		surfs.append({"arrays": _box(row[0], 26, r), "interior": true, "kit_detail": true, "xf": Transform3D(Basis.IDENTITY, row[1])})
	surfs.append({"arrays": _box(Vector3(16, 0.5, 1.0), 20, r), "xf": Transform3D(Basis.from_scale(Vector3(1, 1, -1)), Vector3(0, 2.6, 0))})
	surfs.append({"arrays": _box(Vector3(1.2, 0.6, 1.2), 6, r), "anchor": Vector3(6, 2.6, 0), "tur": 0, "xf": Transform3D(Basis.IDENTITY, Vector3(6, 2.6, 0))})
	for sd: Dictionary in surfs:
		sd.merge({"mat": null, "interior": false, "skin": false, "fmt": 0})
	var organic := faction == "chorus"
	var plan := {} if organic else _plan(r, L, true)
	var job := {"faction": faction, "L": L, "authored": not organic, "organic": organic, "ragged": true, "sites": false, "plan": plan,
		"cap_kind": DEATH.CAP_FLESH if organic else (DEATH.CAP_GLASS if faction == "glasswrights" else DEATH.CAP_METAL),
		"warp": PLAN._waves(r, L, L * 0.05, 3) if organic else [], "surfs": surfs,
		"seeds": PackedVector3Array([Vector3(-8, 0, 0), Vector3(-1, 0.2, 0), Vector3(7, 0, 0.3)])}
	if faction in OPEN_BAY: job["wreck_skin"] = 0.012 * L
	return job


static func _box(size: Vector3, steps: int, r: RandomNumberGenerator) -> Array:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = steps
	box.subdivide_height = steps / 4
	box.subdivide_depth = steps / 2
	return _rich(box.get_mesh_arrays(), r)


# A real exported hull: the game's own job for it, from the ship's own fracture plan.
func _real_hull(path: String, faction: String, cls: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.get_base_dir(), state) != OK:
		_check(false, "%s loads" % path)
		return
	var ship: Node3D = doc.generate_scene(state)
	world.add_child(ship)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 4920})
	fx.defer_initial_cuts = true
	fx.add_ship("g6", ship, {"faction": faction, "cls": cls, "size": 1.0, "shielded": false})
	var s = fx.ship("g6")
	DEATH.precompute(fx, s, "big", true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(not job.has("labels") and s.hull.authored, "%s: an authored hull on the planned cut" % path.get_file())
	await _compare(path.get_file().get_basename().get_slice("_unbaked", 0), job, job.has("wreck_skin") and faction in OPEN_BAY, 3)
	fx.release(false)
	fx.queue_free()
	ship.queue_free()
	await process_frame


# Returns the vertex count of the new cut.
func _compare(label: String, job: Dictionary, open_bay: bool, rounds: int) -> int:
	var old: Array = []
	var new: Array = []
	var best := {}   # stage -> [main, new]
	DEATH.cut_serial = true
	for k in rounds * 2:
		var side := k % 2
		PROXY.clear_session()   # each side builds the hull's stand-in itself
		var work := DEATH.CutWork.new()
		var t0 := Time.get_ticks_usec()
		var pieces: Array = Main.cut(job, work) if side == 0 else DEATH._cut(job, null, false, work)
		var t1 := Time.get_ticks_usec()
		if side == 0: Main._piece_hulls(pieces)
		else: DEATH._piece_hulls(pieces)
		var t2 := Time.get_ticks_usec()
		var times := work.surface_usec.duplicate()
		times.merge({"hulls": t2 - t1, "whole": t2 - t0})
		for stage: String in times:
			var row: Array = best.get_or_add(stage, [1e18, 1e18])
			row[side] = minf(row[side], float(times[stage]) / 1000.0)
		if side == 0: old = pieces
		else: new = pieces
	DEATH.cut_serial = false
	var why := _differ(old, new)
	_check(why.is_empty(), "%s: %d pieces, %d vertices, the same to the byte as main's cut %s" % [label, new.size(), _vertices(new), why])
	var line := ""
	for stage: String in best:
		var row: Array = best[stage]
		line += " %s=%.1f/%.1f" % [stage, row[0], row[1]]
		var sum: Array = totals.get_or_add(stage, [0.0, 0.0])
		sum[0] += row[0]
		sum[1] += row[1]
	print("PT10_G6 %s one thread, best of %d, main/new ms:%s" % [label, rounds, line])
	# The game cuts on a low-priority worker that borrows helper lanes.
	var out: Array = [[]]
	var t := Time.get_ticks_usec()
	FX._watch_retired()
	var tid := WorkerThreadPool.add_task(func() -> void:
		var pieces: Array = DEATH._cut(job, DEATH.CutAbort.new(), false, DEATH.CutWork.new())
		DEATH._piece_hulls(pieces)
		out[0] = pieces)
	while not WorkerThreadPool.is_task_completed(tid):
		await process_frame
	WorkerThreadPool.wait_for_task_completion(tid)
	print("PT10_G6 %s on the worker lanes: new_ms=%.1f" % [label, float(Time.get_ticks_usec() - t) / 1000.0])
	why = _differ(old, out[0])
	_check(why.is_empty() and DEATH._lanes_in_use == 0, "%s: the worker lanes give the same pieces and hand every lane back %s" % [label, why])
	_sound(label, new)
	if open_bay: _torn_bays(label, job, new)
	return _vertices(new)


# What each piece must be, whatever main did.
func _sound(label: String, pieces: Array) -> void:
	var bad_frames := 0
	var bad_verts := 0
	var bad_index := 0
	var short := 0
	var off := 0
	for pc: Dictionary in pieces:
		var cloud := PackedVector3Array()
		var rows: Array = pc["surfs"].map(func(sd: Dictionary) -> Array: return sd["arrays"])
		if pc.has("cap"): rows.append(pc["cap"])
		for arr: Array in rows:
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			cloud.append_array(v)
			for p in v: bad_verts += int(not p.is_finite())
			if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array:
				for n: Vector3 in arr[Mesh.ARRAY_NORMAL]: bad_frames += int(not n.is_finite() or absf(n.length() - 1.0) > 1e-4)
			if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array:
				var tng: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
				for i in tng.size() / 4:
					var t := Vector3(tng[i * 4], tng[i * 4 + 1], tng[i * 4 + 2])
					bad_frames += int(not t.is_finite() or absf(t.length() - 1.0) > 1e-4 or absf(tng[i * 4 + 3]) != 1.0)
			if arr[Mesh.ARRAY_INDEX] is PackedInt32Array:
				for i: int in arr[Mesh.ARRAY_INDEX]: bad_index += int(i < 0 or i >= v.size())
		if cloud.is_empty(): continue
		short += int(float(pc["reach"]) < _true_reach(cloud))
		off += int(absf(float(pc["reach"]) - _true_reach(cloud)) > 1e-5)
	_check(bad_verts == 0 and bad_frames == 0 and bad_index == 0,
		"%s: finite vertices, unit normals, unit tangents with a side of exactly 1 or -1, valid corners (%d, %d, %d bad)" % [label, bad_verts, bad_frames, bad_index])
	_check(short == 0 and off == 0, "%s: every reach holds its farthest vertex, within 1e-5" % label)


# Playtest 8 note 037: the rooms along the tear are bent and the opening keeps its raised lips.
func _torn_bays(label: String, job: Dictionary, pieces: Array) -> void:
	var plan: Dictionary = job["plan"]
	var ns := int(plan["n_main"]) + int(plan["n_frag"])
	var raw := DEATH._blank_pieces(job, plan, ns, int(plan["n_main"]))
	for sd: Dictionary in job["surfs"]:
		DEATH._cut_surface(job, sd, raw, ns, plan, job["warp"], job["seeds"], null)
	var before := {}
	for pc: Dictionary in raw:
		for sd: Dictionary in pc["surfs"]:
			for p: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]: before[p] = true
	var bent := 0
	var lips := 0
	for pc: Dictionary in pieces:
		for sd: Dictionary in pc["surfs"]:
			if not bool(sd["interior"]): continue
			for p: Vector3 in sd["arrays"][Mesh.ARRAY_VERTEX]: bent += int(not before.has(p))
		if pc.has("cap"):
			for c: Color in pc["cap"][Mesh.ARRAY_COLOR]: lips += int(c.g > 0.9)
	_check(bent > 0 and lips > 0, "%s: the open bays stay torn (%d bent room corners, %d raised lip corners)" % [label, bent, lips])


static func _vertices(pieces: Array) -> int:
	var n := 0
	for pc: Dictionary in pieces: n += int(pc["n"])
	return n


# Where two sets of pieces first differ, byte by byte, or "".
static func _differ(a: Array, b: Array) -> String:
	if a.size() != b.size(): return "(%d pieces against %d)" % [a.size(), b.size()]
	for c in a.size():
		var pa: Dictionary = a[c]
		var pb: Dictionary = b[c]
		if pa.keys() != pb.keys(): return "(piece %d: %s against %s)" % [c, pa.keys(), pb.keys()]
		for key: String in pa:
			if key == "surfs":
				if pa[key].size() != pb[key].size(): return "(piece %d: %d surfaces against %d)" % [c, pa[key].size(), pb[key].size()]
				for i in pa[key].size():
					for part: String in pa[key][i]:
						if part != "arrays" and var_to_bytes(pa[key][i][part]) != var_to_bytes(pb[key][i].get(part)): return "(piece %d surface %d: %s)" % [c, i, part]
					for j in Mesh.ARRAY_MAX:
						if var_to_bytes(pa[key][i]["arrays"][j]) != var_to_bytes(pb[key][i]["arrays"][j]): return "(piece %d surface %d: array %d)" % [c, i, j]
			elif not key.ends_with("_usec") and var_to_bytes(pa[key]) != var_to_bytes(pb[key]): return "(piece %d: %s)" % [c, key]
	return ""


# ---------------------------------------------------------------- main at 37d3fe86fb, frozen

# Never edit these to follow fx_death.gd: they are what it is held against. Copied from it by script, comments left out.
# `cut` is main's one-thread path through _cut. The helpers this issue did not touch are the live ones.
class Main:
	static func cut(job: Dictionary, progress: DEATH.CutWork) -> Array:
		var seeds: PackedVector3Array = job["seeds"]
		var plan: Dictionary = job.get("plan", {})
		var ns := seeds.size() if plan.is_empty() else int(plan["n_main"]) + int(plan["n_frag"])
		var pieces: Array = DEATH._blank_pieces(job, plan, ns, ns if plan.is_empty() else int(plan["n_main"]))
		for sd: Dictionary in job["surfs"]:
			_cut_surface(job, sd, pieces, ns, plan, job.get("warp", []), seeds, null, progress)
		var has_open_bay_skin: bool = job.has("wreck_skin") or (not pieces.is_empty() and (pieces[0] as Dictionary).has("wreck_skin"))
		var envelope: TriangleMesh = SECTION._section_envelope(pieces, null) if bool(job.get("authored", false)) else null
		var cut_faction: String = str(job.get("faction", ""))
		if has_open_bay_skin and (cut_faction == "sunward" or cut_faction == "meridian") and not plan.is_empty():
			var frag_skin := PackedVector3Array()
			for fpc: Dictionary in pieces:
				if bool(fpc.get("frag", false)): TEARS._open_bay_append_skin(fpc, frag_skin, null)
			for pc_item: Dictionary in pieces:
				if bool(pc_item.get("frag", false)): continue
				var pfaces := PackedVector3Array()
				TEARS._open_bay_append_skin(pc_item, pfaces, null)
				pfaces.append_array(frag_skin)
				TEARS._polish_open_bay_piece(pc_item, plan, SECTION._section_trimesh(pfaces), null)
			if cut_faction == "meridian": DEATH._breach_internal_end_caps(pieces, plan, envelope, null, false, false)
		for pc: Dictionary in pieces: CAPS._seal_edges(pc, null)
		var sides := {}
		for pc: Dictionary in pieces:
			for key: AABB in ((pc.get("_seal", {}) as Dictionary).get("ends", {}) as Dictionary).values(): sides[key] = int(sides.get(key, 0)) + 1
		if bool(job.get("seam_tell", false)): DEATH._trace_tell(pieces)
		for pc: Dictionary in pieces: CAPS._seal_loops(pc, null, envelope, sides)
		return pieces


	static func _piece_reach(pc: Dictionary, abort: DEATH.CutAbort = null) -> float:
		var lists: Array = []
		var surfs: Array = pc["surfs"]
		for sd: Dictionary in surfs:
			var s_arr: Array = sd["arrays"]
			var v: Variant = s_arr[Mesh.ARRAY_VERTEX]
			if v is PackedVector3Array:
				var pv: PackedVector3Array = v
				if not pv.is_empty(): lists.append(pv)
		if pc.has("cap"):
			var cap_arr: Array = pc["cap"]
			var v: Variant = cap_arr[Mesh.ARRAY_VERTEX]
			if v is PackedVector3Array:
				var pv: PackedVector3Array = v
				if not pv.is_empty(): lists.append(pv)
		if lists.is_empty(): return -1.0
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for verts: PackedVector3Array in lists:
			for i in verts.size():
				if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return -1.0
				var v := verts[i]
				lo = lo.min(v)
				hi = hi.max(v)
		var mid := (lo + hi) * 0.5
		var far := 0.0
		for verts: PackedVector3Array in lists:
			for i in verts.size():
				if (i & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return -1.0
				var v := verts[i]
				far = maxf(far, (v.x - mid.x) * (v.x - mid.x) + (v.z - mid.z) * (v.z - mid.z))
		return sqrt(far)


	static func _extreme_points(src: PackedVector3Array) -> PackedVector3Array:
		var pts := PackedVector3Array()
		for p in src:
			if is_finite(p.x) and is_finite(p.y) and is_finite(p.z):
				pts.append(p)
		if pts.size() <= 4:
			return pts
		var keep := {}
		for d in DEATH._dirs:
			var bi := 0
			var bd := -INF
			for i in pts.size():
				var k := pts[i].dot(d)
				if k > bd:
					bd = k
					bi = i
			keep[bi] = true
		var out := PackedVector3Array()
		for i: int in keep:
			out.append(pts[i])
		return out


	static func _piece_hulls(pieces: Array, abort: DEATH.CutAbort = null) -> void:
		for pc: Dictionary in pieces:
			if not is_same(abort, null) and abort.cancelled():
				return
			var pts: PackedVector3Array = pc["pts"]
			var cen := Vector3.ZERO
			for p in pts:
				cen += p
			cen /= maxf(float(pts.size()), 1.0)
			pc["cen"] = cen
			var hp := _extreme_points(pts)
			for i in hp.size():
				hp[i] -= cen
			pc["hull"] = hp
			var tr := Time.get_ticks_usec()
			pc["reach"] = _piece_reach(pc, abort)
			pc["reach_usec"] = Time.get_ticks_usec() - tr


	static func _classify_block(begin: int, end: int, idx: PackedInt32Array, vl: PackedVector3Array,
			tri_piece: PackedInt32Array, pre: PackedInt32Array, whole_piece: int, flip: bool, labelled: bool,
			open_wounds: Array, is_sunward_liner: bool, liners: Array[DEATH.LinerWound], plan: Dictionary,
			warp: Array, seeds: PackedVector3Array, pieces: Array, abort: DEATH.CutAbort) -> Dictionary:
		var ns := pieces.size()
		var n_main_cut := int(plan.get("n_main", ns))
		var needs_center := (not labelled and tri_piece.is_empty()) or not open_wounds.is_empty()
		var collect_edge := not labelled and plan.is_empty()
		var proxy_assigned_tris := 0
		var buckets: Array[PackedInt32Array] = []
		var edges: Array[PackedVector3Array] = []
		for c in ns:
			buckets.append(PackedInt32Array())
			if collect_edge:
				edges.append(PackedVector3Array())
		var fast := PLAN.perf6
		var pts: PLAN.Points = PLAN.Points.new(plan) if fast else null
		var marks: BREACH.Marks = BREACH.Marks.new(open_wounds) if fast and not open_wounds.is_empty() and not is_sunward_liner else null
		var linings: DEATH.LinerWounds = DEATH.LinerWounds.new(liners) if fast and is_sunward_liner else null
		for t in range(begin * 3, end * 3, 3):
			if (t & 1023) == 0 and not is_same(abort, null) and abort.cancelled(): return {}
			var a := idx[t]
			var b := idx[t + 1]
			var cc := idx[t + 2]
			var q := (vl[a] + vl[b] + vl[cc]) / 3.0 if needs_center else Vector3.ZERO
			if not open_wounds.is_empty():
				if fast:
					if is_sunward_liner:
						if linings.contains_any(q, vl[a], vl[b], vl[cc]): continue
					elif marks.removes_any(q, vl[a], vl[b], vl[cc]): continue
				elif is_sunward_liner:
					var cut_by_wound := false
					for wound: DEATH.LinerWound in liners:
						if wound.contains(q) or wound.contains(vl[a]) or wound.contains(vl[b]) or wound.contains(vl[cc]):
							cut_by_wound = true
							break
					if cut_by_wound:
						continue
				elif BREACH.removed_by(q, open_wounds) >= 0 or BREACH.removed_by(vl[a], open_wounds) >= 0 \
						or BREACH.removed_by(vl[b], open_wounds) >= 0 or BREACH.removed_by(vl[cc], open_wounds) >= 0:
					continue
			var best := 0
			var bd := 1e18
			var bd2 := 1e18
			if whole_piece >= 0:
				best = whole_piece
			elif not tri_piece.is_empty():
				best = tri_piece[t / 3]
				if best == DEATH.DEFER_PIECE and not labelled:
					var middle := (vl[a] + vl[b] + vl[cc]) / 3.0
					best = pts.piece_at(middle) if fast else PLAN._piece_at(plan, middle)
				if best < 0: continue
			elif not plan.is_empty():
				var pk_pre: int = pre[t / 3] if not pre.is_empty() else -1
				if pk_pre >= 0:
					proxy_assigned_tris += 1
				best = pk_pre if pk_pre >= 0 else (pts.piece_at(q) if fast else PLAN._piece_at(plan, q))
			else:
				var qw: Vector3 = q
				if not warp.is_empty(): qw = q + Vector3(1.0, 0.4, 0.6) * PLAN._wave_sum(warp, q)
				for c in ns:
					var dd := qw.distance_squared_to(seeds[c])
					if dd < bd:
						bd2 = bd
						bd = dd
						best = c
					elif dd < bd2:
						bd2 = dd
			if is_sunward_liner and best >= n_main_cut:
				continue
			buckets[best].append(a)
			buckets[best].append(cc if flip else b)
			buckets[best].append(b if flip else cc)
			if collect_edge and sqrt(bd2) - sqrt(bd) < 0.6:
				var e_arr: PackedVector3Array = edges[best]
				if e_arr.size() < 64:
					e_arr.append(q)
					edges[best] = e_arr
		return {"buckets": buckets, "hits": proxy_assigned_tris, "edges": edges}


	static func _cut_surface(job: Dictionary, sd: Dictionary, pieces: Array, ns: int, plan: Dictionary, warp: Array, seeds: PackedVector3Array, abort: DEATH.CutAbort, progress: DEATH.CutWork = null, helpers := false) -> void:
		if not is_same(abort, null) and abort.cancelled(): return
		var start := Time.get_ticks_usec()
		var proxy_assigned_tris := 0
		var arr: Array = sd["arrays"]
		var xf: Transform3D = sd["xf"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var vl := xf * v
		var flip := xf.basis.determinant() < 0.0
		var section: bool = bool(sd.get("interior", false)) and str(job.get("faction", "")) != "chorus" and not bool(job.get("organic", false))
		var normal_basis := xf.basis.inverse().transposed() if section else xf.basis
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] is PackedInt32Array and not (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
			idx = arr[Mesh.ARRAY_INDEX]
		else:
			idx.resize(v.size())
			for i in v.size():
				idx[i] = i
		var tri_piece: PackedInt32Array = sd.get("label_pieces", PackedInt32Array())
		var whole_piece := int(sd.get("whole_piece", -1))
		var open_wounds: Array = sd.get("open_wounds", [])
		var surf_faction: String = str(job.get("faction", ""))
		var open_bay_faction: bool = surf_faction == "sunward" or surf_faction == "meridian"
		var is_sunward_liner: bool = bool(sd.get("room_finish", false)) and open_bay_faction and not sd.has("joint_face")
		if is_sunward_liner and open_wounds.is_empty() and job.has("open_wounds"):
			open_wounds = job["open_wounds"]
		var labelled := not tri_piece.is_empty() or whole_piece >= 0
		var route_plan := plan
		var nv: int = v.size()
		if not plan.is_empty():
			if sd.has("anchor"):
				tri_piece.resize(idx.size() / 3)
				var anchor: Vector3 = sd["anchor"]
				tri_piece.fill(PLAN._piece_at(plan, anchor))
			elif bool(job.get("authored", false)):
				var inside := bool(sd.get("interior", false))
				var sp: Dictionary = plan
				var has_ws: bool = job.has("wreck_skin") or (not pieces.is_empty() and (pieces[0] as Dictionary).has("wreck_skin"))
				var sunward_open_bay: bool = inside and not is_sunward_liner and has_ws and open_bay_faction
				if ((inside or bool(sd.get("skin", false))) and plan.has("mach")) or sunward_open_bay:
					sp = plan.duplicate()
					sp.erase("mach")
					if sunward_open_bay:
						sp["bite"] = {}
						sp["chips"] = {}
				var whole_f: bool = open_bay_faction
				var pre_margin: float = maxf(float(plan["L"]) * DEATH.SMALL_PART_WELD, 1e-6) * 2.0 if inside and whole_f else 0.0
				var pre_rf: PackedInt32Array = PROXY.plan_pieces(vl, idx, sp, DEATH._piece_at, pre_margin, PLAN.Points.new(sp) if PLAN.perf6 else null)
				var defer_skin := helpers and not inside and not labelled and idx.size() / 3 >= DEATH.CUT_BLOCK_TRIS * 2
				route_plan = sp
				var rf := DEATH._refine(sp, vl, arr, idx, float(plan["L"]) * (DEATH.REFINE_EPS if inside else DEATH.REFINE_EPS_SKIN), inside, abort, whole_f, pre_rf, defer_skin)
				if rf.is_empty(): return
				proxy_assigned_tris += int(rf.get("proxy_assigned", 0))
				vl = rf["vl"]
				arr = rf["arr"]
				idx = rf["idx"]
				tri_piece = rf["piece"]
				nv = vl.size()
		var classify_start := Time.get_ticks_usec()
		var liners: Array[DEATH.LinerWound] = []
		if is_sunward_liner:
			for e: BREACH.Ent in open_wounds:
				if e.has_cut(): liners.append(DEATH.LinerWound.new(e))
		var pre: PackedInt32Array = PROXY.plan_pieces(vl, idx, plan, DEATH._piece_at, 0.0, PLAN.Points.new(plan) if PLAN.perf6 else null) if not plan.is_empty() and tri_piece.is_empty() and whole_piece < 0 else PackedInt32Array()
		var nt := idx.size() / 3
		var blocks := ceili(float(nt) / DEATH.CUT_BLOCK_TRIS) if helpers and not labelled and nt >= DEATH.CUT_BLOCK_TRIS * 2 else 1
		var lanes := DEATH._reserve_cut_lanes(blocks - 1, true) if blocks > 1 else 0
		var buckets: Array[PackedInt32Array] = []
		var collect_edge := not labelled and route_plan.is_empty()
		if lanes > 0:
			var results: Array[Dictionary] = []
			results.resize(blocks)
			DEATH._run_cut_batch(func(k: int) -> void:
				results[k] = _classify_block(k * DEATH.CUT_BLOCK_TRIS, mini((k + 1) * DEATH.CUT_BLOCK_TRIS, nt), idx, vl,
					tri_piece, pre, whole_piece, flip, labelled, open_wounds, is_sunward_liner, liners, route_plan, warp, seeds, pieces, abort),
				blocks, lanes, "death cut triangles")
			for row: Dictionary in results:
				if row.is_empty() or (not is_same(abort, null) and abort.cancelled()): return
				proxy_assigned_tris += int(row["hits"])
				var local: Array[PackedInt32Array] = row["buckets"]
				if buckets.is_empty():
					buckets = local
				else:
					for c in ns:
						buckets[c].append_array(local[c])
				if collect_edge:
					var row_edges: Array[PackedVector3Array] = row["edges"]
					for c in ns:
						DEATH._append_edge_sites(pieces[c], row_edges[c])
		else:
			var row := _classify_block(0, nt, idx, vl, tri_piece, pre, whole_piece, flip, labelled,
				open_wounds, is_sunward_liner, liners, route_plan, warp, seeds, pieces, abort)
			if row.is_empty(): return
			buckets = row["buckets"]
			proxy_assigned_tris += int(row["hits"])
			if collect_edge:
				var row_edges: Array[PackedVector3Array] = row["edges"]
				for c in ns:
					DEATH._append_edge_sites(pieces[c], row_edges[c])
	
		var pack_start := Time.get_ticks_usec()
		var remap := PackedInt32Array()
		remap.resize(nv)
		var normals := PackedVector3Array()
		var tangents := PackedFloat32Array()
		if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == nv:
			normals = (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
		if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == nv * 4:
			tangents = (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).duplicate()
		for c in ns:
			if not is_same(abort, null) and abort.cancelled(): return
			var tri: PackedInt32Array = buckets[c]
			if tri.is_empty():
				continue
			var order := PackedInt32Array()
			var nidx := PackedInt32Array()
			nidx.resize(tri.size())
			for i in tri.size():
				if (i & 8191) == 0 and not is_same(abort, null) and abort.cancelled(): return
				var o := tri[i]
				var m := remap[o]
				if m <= 0:
					if m == 0:
						if not normals.is_empty():
							normals[o] = (normal_basis * normals[o]).normalized()
						if not tangents.is_empty():
							var base := o * 4
							var tv := (xf.basis * Vector3(tangents[base], tangents[base + 1], tangents[base + 2])).normalized()
							tangents[base] = tv.x
							tangents[base + 1] = tv.y
							tangents[base + 2] = tv.z
							if flip: tangents[base + 3] = -tangents[base + 3]
					order.append(o)
					m = order.size()
					remap[o] = m
				nidx[i] = m - 1
			var na: Array = []
			na.resize(Mesh.ARRAY_MAX)
			var pv := PackedVector3Array()
			pv.resize(order.size())
			for i in order.size():
				var o := order[i]
				pv[i] = vl[o]
				remap[o] = -1
			na[Mesh.ARRAY_VERTEX] = pv
			if not normals.is_empty():
				var dn := PackedVector3Array()
				dn.resize(order.size())
				for i in order.size():
					dn[i] = normals[order[i]]
				na[Mesh.ARRAY_NORMAL] = dn
			if not tangents.is_empty():
				var dt := PackedFloat32Array()
				dt.resize(order.size() * 4)
				for i in order.size():
					var o4 := order[i] * 4
					dt[i * 4] = tangents[o4]
					dt[i * 4 + 1] = tangents[o4 + 1]
					dt[i * 4 + 2] = tangents[o4 + 2]
					dt[i * 4 + 3] = tangents[o4 + 3]
				na[Mesh.ARRAY_TANGENT] = dt
			for key: int in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
				if arr[key] is PackedVector2Array and (arr[key] as PackedVector2Array).size() == nv:
					var s2: PackedVector2Array = arr[key]
					var d2 := PackedVector2Array()
					d2.resize(order.size())
					for i in order.size():
						d2[i] = s2[order[i]]
					na[key] = d2
			if arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == nv:
				var sc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
				var dc := PackedColorArray()
				dc.resize(order.size())
				for i in order.size():
					dc[i] = sc[order[i]]
				na[Mesh.ARRAY_COLOR] = dc
			na[Mesh.ARRAY_INDEX] = nidx
			var pc: Dictionary = pieces[c]
			var projected := bool(sd.get("room_finish", false)) or sd.has("joint_face")
			var fmt := int(sd.get("fmt", 0))
			if section:
				var cut_chart := job.has("wreck_skin") and sd.has("joint_face")
				var scale := float(job.get("cut_uv_scale", SECTION._section_texel_scale(float(job.get("L", 1.0))))) if cut_chart else SECTION._section_texel_scale(float(job.get("L", 1.0)))
				if SECTION._section_room_charts(na, scale, projected, abort, cut_chart):
					fmt &= ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
				if not is_same(abort, null) and abort.cancelled(): return
			var pc_surfs: Array = pc["surfs"]
			var surf_row: Dictionary = {"arrays": na, "mat": sd["mat"], "interior": sd.get("interior", false), "fmt": fmt, "tur": int(sd.get("tur", -1)), "skin": bool(sd.get("skin", false))}
			if bool(sd.get("room_finish", false)): surf_row["room_finish"] = true
			if bool(sd.get("kit_detail", false)): surf_row["kit_detail"] = true
			if bool(sd.get("fixture_lens", false)): surf_row["fixture_lens"] = true
			if sd.has("source_slot"):
				surf_row["source_slot"] = sd["source_slot"]
				surf_row["source_pose"] = xf
			if sd.has("joint_face"):
				surf_row["joint_face"] = sd["joint_face"]
				surf_row["joint"] = sd["joint"]
				surf_row["other_piece"] = sd["other_piece"]
			pc_surfs.append(surf_row)
			pc["n"] = int(pc["n"]) + order.size()
			var step := maxi(1, order.size() / 120)
			var points: PackedVector3Array = pc["pts"]
			for i in range(0, order.size(), step):
				points.append(pv[i])
			pc["pts"] = points
		if not is_same(progress, null):
			progress.note_surface_times(classify_start - start, pack_start - classify_start, Time.get_ticks_usec() - pack_start)
			if proxy_assigned_tris > 0:
				progress.note_proxy_surface()
