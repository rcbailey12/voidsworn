extends SceneTree
# Issue 4952 (PT10 G6-3): each hull surface's stand-in is built once, on the cut's free lanes, and shared by the pristine
# death cut and the first wound. The pieces and the wounds stay the same to the bit.
# `Main` at the end of this file is PROXY.build as it was on main at 359b6f0770, copied by script and frozen.
#   1. The builder: a dense hull and a tied triangle soup, at rest and posed, with and without normals, against `Main`:
#      in one piece, in slices on one thread, and in slices on the worker lanes.
#   2. Each faction: the pristine cut leaves one stand-in in the stock, and hit 1 builds none. The pieces match a cut on its
#      own stand-in, on one thread and on the lanes, and also on a stand-in kept from a slightly different pose. The first
#      wound matches one on its own stand-in, also after a cut at a pose 2^-24 rad away. The kept cut's keys (session and
#      disk) never see where a stand-in is kept. A wounded hull's cut shares nothing.
#   3. A cut the session store hands back builds no stand-in, so the load warm makes them: one worker a hull, one stand-in for
#      each pose its three ships hold (one of them is slid a unit), during the prep, or after the cover when the opening cuts
#      wait for it. No ship's hit 1 then builds one, nor does an arrival's after it has moved.
#   4. Every pool thread wanting one stand-in at once, two in opposite orders, and wounds against cuts, all finish: one build
#      each, no lane kept.
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_3_shared_stand_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := DEATH.CUT_CACHE
const FX := preload("res://fx/fx.gd")
const BREACH := DEATH.BREACH
const PROXY := DEATH.PROXY
const FLEETS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const JOIN_MS := 60000

var failures := 0
var world: Node3D
var planned := 0   # factions whose cut follows a plan, the only cuts that ask for a stand-in


func _init() -> void:
	GUARD.arm(self, "pt10_g6_3_shared_stand_check", 280.0)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	failures += int(not ok)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	DEATH._init_dirs()
	FX._watch_retired()
	PROXY.enabled_override = 1
	_check(PROXY.CACHE_MAX >= 128, "the wounds' cache holds a full battle's surfaces (%d)" % PROXY.CACHE_MAX)
	var dense: Array = CANON.dense_mesh(300).surface_get_arrays(0)
	_builder("dense hull", dense[Mesh.ARRAY_VERTEX], dense[Mesh.ARRAY_INDEX], dense[Mesh.ARRAY_NORMAL])
	_soup()
	var mesh := CANON.dense_mesh(200)
	for faction: String in FLEETS:
		await _faction(faction, mesh)
	_check(planned >= 5, "at least five factions cut along a plan, so the sharing above was used (%d)" % planned)
	await _kept_cut(mesh)
	_crowd(dense[Mesh.ARRAY_VERTEX], dense[Mesh.ARRAY_INDEX], dense[Mesh.ARRAY_NORMAL])
	PROXY.enabled_override = -1
	world.queue_free()
	await process_frame
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	PROXY.clear_session()
	DEATH.clear_static()
	print("PT10_G6_3_SHARED_STAND %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


# Run work on a pool worker, where the game's cuts and wounds run, and collect the helpers it left.
func _on_worker(work: Callable) -> void:
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(work, false, "4952 check"))
	_reap()


func _reap() -> void:
	var ids: Variant = DEATH.take_cut_helper_ids()
	if ids != null:
		for id: int in ids:
			WorkerThreadPool.wait_for_task_completion(id)


# ---------------------------------------------------------------- 1. the builder

static func _bytes(st: PROXY.Stand) -> PackedByteArray:
	return var_to_bytes([st.tris, st.order, st.nleaf, st.leaf_cen, st.leaf_rad, st.leaf_e2, st.leaf_axis, st.leaf_cos,
		st.ngroup, st.group_cen, st.group_rad, st.xf, st.rmax, st.span])


func _builder(label: String, verts: PackedVector3Array, idx: PackedInt32Array, normals: PackedVector3Array) -> void:
	_check(PROXY.chunks(verts.size()) >= 2 and PROXY.chunks(idx.size() / 3) >= 2 and normals.size() == verts.size(),
		"%s: big enough to be built in slices (%d vertices, %d triangles)" % [label, verts.size(), idx.size() / 3])
	var pose := Transform3D(Basis(Vector3(0.2, 1, 0.1).normalized(), 0.37).scaled(Vector3(1.1, 0.9, 1.0)), Vector3(0.31, -4.07, 7.13))
	DEATH.take_cut_helper_work()
	for xf: Transform3D in [Transform3D.IDENTITY, pose]:
		for N: PackedVector3Array in [normals, PackedVector3Array()]:
			var P := xf * verts
			var nb := xf.basis.inverse().transposed()
			var t0 := Time.get_ticks_usec()
			var want := _bytes(Main.build(P, idx, N, nb, xf))
			var t1 := Time.get_ticks_usec()
			var one := _bytes(PROXY.build(P, idx, N, nb, xf))
			var t2 := Time.get_ticks_usec()
			var sliced := _bytes(PROXY.build(P, idx, N, nb, xf, true))   # on the main thread the slices run in turn
			var out: Array = [PackedByteArray()]
			var t3 := Time.get_ticks_usec()
			_on_worker(func() -> void: out[0] = _bytes(PROXY.build(P, idx, N, nb, xf, true)))
			var t4 := Time.get_ticks_usec()
			var how := "%s, %s, %s normals" % [label, "at rest" if xf == Transform3D.IDENTITY else "posed", "with" if not N.is_empty() else "without"]
			_check(one == want, "%s: in one piece it is main's stand-in to the byte" % how)
			_check(sliced == want, "%s: and in slices on one thread" % how)
			_check(out[0] == want, "%s: and in slices on the worker lanes" % how)
			print("PT10_G6_3 %s: main %.1f ms, one piece %.1f ms, on the lanes %.1f ms" % [how, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t4 - t3) / 1000.0])
	var work := DEATH.take_cut_helper_work()
	if DEATH.cut_lanes(2) == 2:   # a small runner may have no lane to spare
		_check(int(work.get("stand vertices", 0)) + int(work.get("stand codes", 0)) + int(work.get("stand leaves", 0)) > 0,
			"%s: helper lanes took slices (%s)" % [label, work])
	_check(DEATH._lanes_in_use == 0, "%s: every lane is handed back" % label)


# Corners on a coarse grid tie everywhere (equal codes, zeros of both signs), and the counts divide by nothing.
func _soup() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 4952
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for i in 40003:
		verts.append(Vector3(snappedf(r.randf_range(-9, 9), 0.25), snappedf(r.randf_range(-2, 2), 0.25), snappedf(r.randf_range(-4, 4), 0.25)))
		normals.append(Vector3.ZERO if i % 97 == 0 else Vector3(r.randf() - 0.5, r.randf() - 0.5, r.randf() - 0.5))
	var idx := PackedInt32Array()
	for i in 50021 * 3:
		idx.append(r.randi() % verts.size())
	_builder("tied soup", verts, idx, normals)
	var tiny := idx.slice(0, 3 * 65)
	_check(_bytes(PROXY.build(verts, tiny, normals, Basis(), Transform3D(), true)) == _bytes(Main.build(verts, tiny, normals, Basis())),
		"65 triangles (one patch and one over) are main's too")
	_check(PROXY.build(verts, PackedInt32Array(), normals, Basis(), Transform3D(), true).nleaf == 0, "and no triangles make an empty stand-in")


# ---------------------------------------------------------------- 2. each faction's pristine cut and first wound

func _faction(faction: String, mesh: ArrayMesh) -> void:
	var place := Node3D.new()
	world.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 0, false, true, faction, null, "P", Vector3.ZERO, mesh)
	var fx = made[0]
	var s = made[1]
	var ents: Array = CANON.ents(fx, s)
	PROXY.clear_session()
	var built := PROXY.builds
	DEATH.precompute(fx, s)
	var cut: DEATH.CutWork = s.get_meta("cut_work", null)
	var inputs: Dictionary = cut.inputs
	while s.has_meta("cut_task") and not DEATH.finish_precompute(fx, s):
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	var along_plan: bool = not (job["plan"] as Dictionary).is_empty()
	planned += int(along_plan)
	var want := 1 if along_plan else 0
	_check(PROXY.builds == built + want and PROXY._stock.size() == want and PROXY._cache.is_empty() and PROXY._cut_cache.is_empty()
		and not (job["out"] as Array).is_empty(),
		"%s: the pristine cut left %d stand-in in the stock and none of its own (%d built)" % [faction, PROXY._stock.size(), PROXY.builds - built])

	# the first hit finds it there, and the wound is the one a stand-in of its own gives
	if not along_plan:
		var surface: Dictionary = BREACH.gather(s)[0]
		_on_worker(func() -> void: BREACH.warm_surface(surface))
	built = PROXY.builds
	var shared := _wound(CANON.worker_rebuild(s, ents))
	_check(PROXY.builds == built and shared.size() > 4096, "%s: hit 1 after the cut builds no stand-in (%d)" % [faction, PROXY.builds - built])
	PROXY.clear_session()
	_check(_wound(CANON.worker_rebuild(s, ents)) == shared and PROXY.builds == built + 1, "%s: the wound is the same to the byte on its own stand-in" % faction)

	_keys(faction, inputs, mesh)
	_pieces(faction, job, along_plan)
	if along_plan:
		_tilted(faction, s, job["plan"])
	if faction == "hullbreakers":
		var plain := job.duplicate()
		plain["authored"] = false   # the other road through _cut_surface: no split along the tears first
		_pieces(faction + ", not authored", plain, along_plan)

	# a wounded hull shares nothing: its cut reads the holed surface
	PROXY.clear_session()
	await CANON.rebuild(self, fx, s, ents)
	_check(s.damage_revision > 0 and PROXY._cache.size() == 1 and PROXY._cut_cache.is_empty(), "%s: the wound has its stand-in" % faction)
	var pieces: Array = await CANON.death_pieces(self, fx, s)
	var hurt: Dictionary = s.get_meta("cut_job", {})
	_check(not pieces.is_empty() and not hurt["surfs"].any(func(sd: Dictionary) -> bool: return sd.has("stand")),
		"%s: the wounded hull's cut names no shared stand-in" % faction)
	_check(PROXY._cache.size() == 1 and PROXY._cut_cache.size() == (1 if not (hurt["plan"] as Dictionary).is_empty() else 0),
		"%s: and keeps its own apart (%d with the wounds', %d with the cuts')" % [faction, PROXY._cache.size(), PROXY._cut_cache.size()])
	_check(DEATH._lanes_in_use == 0, "%s: every lane is handed back" % faction)
	fx.release(false)
	place.queue_free()
	await process_frame


static func _wound(out: Dictionary) -> PackedByteArray:
	return var_to_bytes([out.get("surfs"), out.get("inside_a"), out.get("skin_a")])


# The same surfaces with no word of where their stand-in is kept: main's inputs.
static func _stripped(inputs: Dictionary) -> Dictionary:
	var out := inputs.duplicate()
	out["surfs"] = (inputs["surfs"] as Array).map(func(sd: Dictionary) -> Dictionary:
		var d := sd.duplicate()
		d.erase("stand")
		return d)
	return out


func _keys(faction: String, inputs: Dictionary, mesh: ArrayMesh) -> void:
	var stand: Dictionary = inputs["surfs"][0].get("stand", {})
	_check(is_same(stand.get("mesh"), mesh) and stand.get("si") == 0, "%s: the pristine surface names its mesh and surface" % faction)
	var key := DEATH._cut_key(inputs)
	var main_key := DEATH._cut_key(_stripped(inputs))
	var disk := CACHE.key_for(DEATH.disk_inputs(key))
	_check(not key["surfs"][0].has("stand") and var_to_bytes(key) == var_to_bytes(main_key),
		"%s: the session key is main's" % faction)
	_check(not disk.is_empty() and disk == CACHE.key_for(DEATH.disk_inputs(main_key)), "%s: and so is the disk key (%s)" % [faction, disk.left(12)])


func _pieces(label: String, job: Dictionary, along_plan: bool) -> void:
	var want := 1 if along_plan else 0
	DEATH.cut_serial = true
	PROXY.clear_session()
	var own: Array = DEATH._cut(_stripped(job), null, false, DEATH.CutWork.new())
	var own_kept := Vector2i(PROXY._stock.size(), PROXY._cut_cache.size())
	PROXY.clear_session()
	var shared: Array = DEATH._cut(job, null, false, DEATH.CutWork.new())
	var shared_kept := Vector2i(PROXY._stock.size(), PROXY._cut_cache.size())
	var why := _differ(own, shared)
	_check(own_kept == Vector2i(0, want) and shared_kept == Vector2i(want, 0) and not own.is_empty() and why.is_empty(),
		"%s: %d pieces, the same to the byte on the shared stand-in as on the cut's own %s" % [label, own.size(), why])
	DEATH.cut_serial = false
	PROXY.clear_session()
	var out: Array = [[]]
	_on_worker(func() -> void: out[0] = DEATH._cut(job, DEATH.CutAbort.new(), false, DEATH.CutWork.new()))
	why = _differ(own, out[0])
	_check(why.is_empty() and DEATH._lanes_in_use == 0, "%s: and on the worker lanes %s" % [label, why])
	# A stand-in kept from a pose a little off (another ship of the hull) widens its bounds by the difference.
	PROXY.clear_session()
	var row: Dictionary = job["surfs"][0]
	var xf: Transform3D = row["xf"]
	var arr: Array = row["arrays"]
	var off := Transform3D(xf.basis, xf.origin + Vector3(0.02, 0, 0))
	var st := PROXY.stocked({"mesh": row["stand"]["mesh"], "si": 0, "xf": off, "arrays": arr}, BREACH._corners(arr), true)
	var built := PROXY.builds
	DEATH.cut_serial = true
	why = _differ(own, DEATH._cut(job, null, false, DEATH.CutWork.new()))
	DEATH.cut_serial = false
	_check(PROXY.slack_for(st, xf) > 0.02 and PROXY.builds == built and why.is_empty(), "%s: and on one kept from a pose 0.02 away %s" % [label, why])


# A wound's overlay follows the order of its stand-in's patches, so a cut at a nearby pose must never decide it (Astra, PR
# 4955). A flat plate shows it best: the smallest tilt puts its triangles in another order.
func _tilted(faction: String, s, plan: Dictionary) -> void:
	var arr := _plate()
	var plate := ArrayMesh.new()
	plate.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var tilt := Transform3D(Basis(Vector3(0, 0, 1), -pow(2.0, -24.0)), Vector3.ZERO)
	var mark: Array = [BREACH.surface(Vector3.ZERO, Vector3.UP, 1.0, 0.3)]
	var hull: Array = s._orig
	var wound := func(xf: Transform3D) -> PackedByteArray:
		var row: Dictionary = hull[0].duplicate()
		row.merge({"mesh": plate, "arrays": arr, "xf": xf, "aabb": xf * plate.get_aabb(), "lods": {}}, true)
		s._orig = [row]
		return var_to_bytes(CANON.worker_rebuild(s, mark).get("skin_a"))
	PROXY.clear_session()
	var own: PackedByteArray = wound.call(tilt)
	PROXY.clear_session()
	wound.call(Transform3D.IDENTITY)
	var near: PackedByteArray = wound.call(tilt)
	_check(own.size() > 4096 and near.size() == own.size() and near != own,
		"%s: on a plate tilted 2^-24 rad, a stand-in from the level pose draws the overlay in another order" % faction)
	PROXY.clear_session()
	var idx := BREACH._corners(arr)
	PROXY.plan_pieces(arr[Mesh.ARRAY_VERTEX], idx, plan, DEATH._piece_at, 0.0, null,
		{"mesh": plate, "si": 0, "arrays": arr, "xf": Transform3D.IDENTITY, "at": Transform3D.IDENTITY})
	_check(PROXY._stock.size() == 1 and PROXY._cache.is_empty(), "%s: the level cut leaves that stand-in in the stock" % faction)
	_check(wound.call(tilt) == own, "%s: and the tilted wound after it is the same to the byte as with no cut before it" % faction)
	s._orig = hull


# 64 by 64 squares, level, each two triangles.
static func _plate() -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	for z in 65:
		for x in 65:
			verts.append(Vector3(x * 0.25 - 8.0, 0.0, z * 0.25 - 8.0))
			normals.append(Vector3.UP)
			if x < 64 and z < 64:
				var a := z * 65 + x
				idx.append_array(PackedInt32Array([a, a + 1, a + 66, a, a + 66, a + 65]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


# Where two sets of pieces first differ, byte by byte, or "" (as pt10_g6_cut_speedup_check.gd).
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


# ---------------------------------------------------------------- 3. a kept cut, and the load warm

# Three ships of one hull under the load cover, as battle.gd prepares them, with no stand-in kept from before: one whose mesh
# is slid a unit (render/rest_pose.gd slides a hull to clear another), one at rest, and one far off and turned, whose pose is
# a rounding error from the second's. [their place, fx, the ships, how many poses they hold]
func _battle(mesh: ArrayMesh, off_cover: bool) -> Array:
	var place := Node3D.new()
	world.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 0, false, true, "hullbreakers", null, "P", Vector3.ZERO, mesh)
	var fx = made[0]
	var slid: Array = CANON.synthetic_ship(place, 0, false, true, "hullbreakers", fx, "Q", Vector3(60, 0, 0), mesh, 0.0, Transform3D(Basis(), Vector3(1, 0, 0)))
	var far: Array = CANON.synthetic_ship(place, 0, false, true, "hullbreakers", fx, "R", Vector3(731.7, -12.3, 419.9), mesh, 2.2)
	var fleet: Array = [slid[1], made[1], far[1]]
	PROXY.clear_session()
	fx.manual = false   # the prep waits on steps the frames take
	var ready: bool = await fx.prepare_battle_hulls(off_cover)
	fx.manual = true
	_check(ready, "the prep finishes (off cover: %s)" % off_cover)
	var poses := {}
	for s in fleet:
		poses[s._orig[0]["xf"]] = true
	_check(poses.size() >= 2, "the three ships hold %d poses" % poses.size())
	return [place, fx, fleet, poses.size()]


func _finish_warm(fx) -> void:
	for tid: int in fx._death_cut_tasks.keys():
		while not fx.join_death_cut(tid, 0):
			OS.delay_msec(1)
	_reap()


# The slid ship is hit first: no other pose is near enough to share the stand-in it takes, so each must have its own ready.
func _first_hits(label: String, fx, fleet: Array) -> void:
	var marks: Array = fleet.map(func(s) -> Array: return CANON.ents(fx, s))
	var built := PROXY.builds
	var got: Array = []
	for i in fleet.size():
		got.append(_wound(CANON.worker_rebuild(fleet[i], marks[i])))
	_check(PROXY.builds == built, "%s: hit 1 on each of %d ships builds no stand-in (%d)" % [label, fleet.size(), PROXY.builds - built])
	var same := true
	for i in fleet.size():
		PROXY.clear_session()
		same = same and got[i].size() > 4096 and _wound(CANON.worker_rebuild(fleet[i], marks[i])) == got[i]
	_check(same and PROXY.builds == built + fleet.size(), "%s: and each wound is the same to the byte on its own stand-in" % label)


func _kept_cut(mesh: ArrayMesh) -> void:
	var disk_was: bool = CACHE.off
	CACHE.off = true   # the session's store only: this check leaves no file behind
	DEATH.clear_static()
	var hits := DEATH.session_cut_hits
	var built := PROXY.builds
	var first := await _battle(mesh, false)
	_finish_warm(first[1])
	_check(DEATH.session_cut_hits == hits and PROXY.builds == built + first[3], "a cold battle: its cuts and its warm share one build a pose (%d)" % (PROXY.builds - built))
	_first_hits("a cold battle", first[1], first[2])
	await _end(first)

	built = PROXY.builds
	var second := await _battle(mesh, false)
	_finish_warm(second[1])
	_check(DEATH.session_cut_hits == hits + 3 and second[2].all(func(s) -> bool: return s.get_meta("cut_job", {}).get("session_cut", false)),
		"the next battle takes the kept cuts (%d)" % (DEATH.session_cut_hits - hits))
	_check(PROXY.builds == built + second[3] and PROXY._stock.size() == second[3], "and the warm builds the stand-ins those never asked for (%d)" % (PROXY.builds - built))
	for s in second[2]:
		second[1]._warm_stands(s)
	_check(second[1]._death_cut_tasks.is_empty(), "no ship's pose is made twice")
	_first_hits("kept cuts", second[1], second[2])
	await _end(second)

	# Opening cuts wait for the cover to go, and so does the warm.
	built = PROXY.builds
	var third := await _battle(mesh, true)
	var fx = third[1]
	_check(PROXY.builds == built and fx._death_cut_tasks.is_empty() and fx._surface_warm.is_empty(), "no stand-in is built or queued under that cover")
	fx.cover_warm_done()
	_check(fx._surface_warm.size() == 3, "the cover's end queues each ship's warm (%d)" % fx._surface_warm.size())
	fx._step_mesh_work(Time.get_ticks_usec() + 1000000)
	_check(fx._death_cut_tasks.size() == 1, "an idle slice hands all three to one worker (%d)" % fx._death_cut_tasks.size())
	_finish_warm(fx)
	_check(PROXY.builds == built + third[3], "which builds one stand-in a pose (%d)" % (PROXY.builds - built))
	fx.cover_warm_done()
	fx._step_mesh_work(Time.get_ticks_usec() + 1000000)
	_check(fx._death_cut_tasks.is_empty(), "a repeated cover's end builds nothing twice")
	_first_hits("after the cover", fx, third[2])
	await _end(third)
	DEATH.clear_static()
	CACHE.off = disk_was

	# An arrival has no prep. Its warm keeps the surfaces its first wound will read, so moving on does not cost it the stand-in.
	var place := Node3D.new()
	world.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 0, false, true, "hullbreakers", null, "P", Vector3.ZERO, mesh)
	var late = made[1]
	PROXY.clear_session()
	built = PROXY.builds
	_check(late._orig.is_empty(), "an arrival has read none of its surfaces")
	made[0]._warm_stands(late)
	_finish_warm(made[0])
	late.root.position = Vector3(31.7, -2.3, 19.9)
	late.root.rotation.y = 1.1
	late._dmg_request(made[0])
	_check(PROXY.builds == built + 1 and not late.damage_pending() and late.damage_revision == 0, "its warm builds one stand-in and starts no wound")
	_first_hits("an arrival that has moved", made[0], [late])
	await _end([place, made[0]])


func _end(battle: Array) -> void:
	battle[1].release(false)
	battle[0].queue_free()
	await process_frame


# ---------------------------------------------------------------- 4. every thread at once

func _crowd(P: PackedVector3Array, idx: PackedInt32Array, N: PackedVector3Array) -> void:
	FX.drain_retired()
	PROXY.clear_session()
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads <= 0:
		threads = OS.get_processor_count()
	var arrived := Semaphore.new()
	var full: Array = [false]
	# The one that builds waits here, its key reserved, until every thread of the pool is in the call below.
	var hold := func() -> void:
		var until := Time.get_ticks_msec() + 10000
		var seen := 0
		while seen < threads and Time.get_ticks_msec() < until:
			if arrived.try_wait():
				seen += 1
			else:
				OS.delay_msec(1)
		OS.delay_msec(50)   # the last of them reach the builder's lock
		full[0] = seen == threads
	var got: Array = []
	got.resize(threads)
	var built := PROXY.builds
	var tasks: Array[int] = []
	for i in threads:
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			arrived.post()
			got[i] = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["4952 one"], P, idx, N, Basis(), null, Transform3D(), hold, true)
		, true, "4952 crowd"))
	if not _joined(tasks):
		_check(false, "%d threads wanting one stand-in all finish" % threads)
		return
	_check(full[0] and PROXY.builds == built + 1 and got.all(func(st: Variant) -> bool: return st is PROXY.Stand and is_same(st, got[0])),
		"%d threads, the whole pool, want one stand-in: one builds it with no helper free, all take it" % threads)
	_check(_bytes(got[0]) == _bytes(Main.build(P, idx, N, Basis())), "and it is main's to the byte")
	_reap()

	# Half of them want A then B, half B then A.
	var pair: Array = []
	pair.resize(threads * 2)
	built = PROXY.builds
	tasks.clear()
	for i in threads:
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			for k in 2:
				var at := (i + k) % 2
				pair[i * 2 + at] = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["4952 pair", at], P, idx, N, Basis(), null, Transform3D(), Callable(), true)
		, true, "4952 crossed"))
	if not _joined(tasks):
		_check(false, "%d threads wanting two stand-ins in opposite orders all finish" % threads)
		return
	var same := PROXY.builds == built + 2 and not is_same(pair[0], pair[1])
	for i in pair.size():
		same = same and pair[i] is PROXY.Stand and is_same(pair[i], pair[i % 2])
	_check(same, "wanted in opposite orders, two stand-ins are built once each (%d)" % (PROXY.builds - built))
	_reap()

	# Wounds and cuts want one surface at once: a wound holds its own key while it waits for the stock's.
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = P
	arr[Mesh.ARRAY_NORMAL] = N
	arr[Mesh.ARRAY_INDEX] = idx
	PROXY.clear_session()
	built = PROXY.builds
	tasks.clear()
	for i in threads:
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			var sd := {"si": 0, "xf": Transform3D.IDENTITY, "arrays": arr}
			got[i] = PROXY.stand_for(sd, P, idx) if i % 2 == 0 else PROXY.stocked(sd, idx, i % 4 == 1)
		, true, "4952 wounds and cuts"))
	if not _joined(tasks):
		_check(false, "%d threads, wounds and cuts on one surface, all finish" % threads)
		return
	same = PROXY.builds == built + 1
	for i in threads:
		same = same and got[i] is PROXY.Stand and is_same(got[i], got[i % 2])
	var want := _bytes(Main.build(P, idx, N, Transform3D.IDENTITY.basis.inverse().transposed()))
	_check(same and threads >= 2 and not is_same(got[0], got[1]) and _bytes(got[0]) == want and _bytes(got[1]) == want,
		"wounds and cuts on one surface at once: one build (%d), the wounds on their own copy of it" % (PROXY.builds - built))
	_reap()
	_check(PROXY._building.is_empty() and DEATH._lanes_in_use == 0, "no key stays reserved and every lane is handed back")


func _joined(tasks: Array[int]) -> bool:
	var until := Time.get_ticks_msec() + JOIN_MS
	for tid in tasks:
		while not WorkerThreadPool.is_task_completed(tid):
			if Time.get_ticks_msec() >= until:
				return false
			OS.delay_msec(1)
		WorkerThreadPool.wait_for_task_completion(tid)
	return true


# ---------------------------------------------------------------- main at 359b6f0770, frozen

# Never edit this to follow fx_destruct_proxy.gd: it is what the builder is held against.
class Main:
	static func build(P: PackedVector3Array, idx: PackedInt32Array, N: PackedVector3Array, nb: Basis, xf := Transform3D()) -> PROXY.Stand:
		var t_ms := Time.get_ticks_msec()
		var st := PROXY.Stand.new()
		var nt := idx.size() / 3
		st.tris = nt
		st.xf = xf
		if nt == 0:
			return st
		var spread := PROXY._morton_table()
		var nv := P.size()
		var has_n := N.size() == nv
		var NR := PackedVector3Array()
		if has_n:
			NR.resize(nv)
		var lo := P[0]
		var hi := P[0]
		var rmax2 := 0.0
		if xf == Transform3D.IDENTITY:
			if has_n:
				for i in nv:
					var p := P[i]
					lo = lo.min(p)
					hi = hi.max(p)
					rmax2 = maxf(rmax2, p.length_squared())
					NR[i] = (nb * N[i]).normalized()
			else:
				for i in nv:
					var p := P[i]
					lo = lo.min(p)
					hi = hi.max(p)
					rmax2 = maxf(rmax2, p.length_squared())
		else:
			var inv := xf.affine_inverse()
			if has_n:
				for i in nv:
					var p := P[i]
					lo = lo.min(p)
					hi = hi.max(p)
					rmax2 = maxf(rmax2, (inv * p).length_squared())
					NR[i] = (nb * N[i]).normalized()
			else:
				for i in nv:
					var p := P[i]
					lo = lo.min(p)
					hi = hi.max(p)
					rmax2 = maxf(rmax2, (inv * p).length_squared())
		var span := (hi - lo).max(Vector3.ONE * 1e-6)
		st.span = span.length()
		st.rmax = sqrt(rmax2)
		var sc := Vector3(1023.0, 1023.0, 1023.0) / span
		var lox := lo.x
		var loy := lo.y
		var loz := lo.z
		var scx := sc.x
		var scy := sc.y
		var scz := sc.z
		var codes := PackedInt64Array()
		codes.resize(nt)
		for t in nt:
			var t3 := t * 3
			var a := P[idx[t3]]
			var b := P[idx[t3 + 1]]
			var c := P[idx[t3 + 2]]
			var qx := clampi(int(((a.x + b.x + c.x) * (1.0 / 3.0) - lox) * scx), 0, 1023)
			var qy := clampi(int(((a.y + b.y + c.y) * (1.0 / 3.0) - loy) * scy), 0, 1023)
			var qz := clampi(int(((a.z + b.z + c.z) * (1.0 / 3.0) - loz) * scz), 0, 1023)
			var mcode: int = spread[qx] | (spread[qy] << 1) | (spread[qz] << 2)
			codes[t] = (mcode << 32) | t
		codes.sort()
		var order := PackedInt32Array()
		order.resize(nt)
		for i in nt:
			order[i] = int(codes[i] & 0xFFFFFFFF)
		st.order = order
		var nleaf := (nt + PROXY.LEAF - 1) / PROXY.LEAF
		st.nleaf = nleaf
		st.leaf_cen.resize(nleaf)
		st.leaf_rad.resize(nleaf)
		st.leaf_e2.resize(nleaf)
		st.leaf_axis.resize(nleaf)
		st.leaf_cos.resize(nleaf)
		var tn := PackedVector3Array()
		tn.resize(PROXY.LEAF)
		for l in nleaf:
			var s := l * PROXY.LEAF
			var e := mini(s + PROXY.LEAF, nt)
			var a0 := P[idx[order[s] * 3]]
			var blo := a0
			var bhi := a0
			var e2 := 0.0
			var axis := Vector3.ZERO
			for k in range(s, e):
				var t: int = order[k]
				var i0 := idx[t * 3]
				var i1 := idx[t * 3 + 1]
				var i2 := idx[t * 3 + 2]
				var a := P[i0]
				var b := P[i1]
				var c := P[i2]
				blo = blo.min(a).min(b).min(c)
				bhi = bhi.max(a).max(b).max(c)
				e2 = maxf(e2, maxf(a.distance_squared_to(b), maxf(b.distance_squared_to(c), c.distance_squared_to(a))))
				var n := (NR[i0] + NR[i1] + NR[i2]) if has_n else Vector3.ZERO
				n = n.normalized() if n.length_squared() > 1e-20 else Vector3.ZERO
				tn[k - s] = n
				axis += n
			var cen := (blo + bhi) * 0.5
			st.leaf_cen[l] = cen
			st.leaf_rad[l] = (bhi - blo).length() * 0.5
			st.leaf_e2[l] = e2
			var ax := axis.normalized() if axis.length_squared() > 1e-20 else Vector3.ZERO
			var cmin := 1.0 if ax != Vector3.ZERO else -2.0
			for k in e - s:
				if tn[k] == Vector3.ZERO:
					cmin = -2.0   # a triangle with no usable normal: never take the whole-patch overlay answer
					break
				cmin = minf(cmin, tn[k].dot(ax))
			st.leaf_axis[l] = ax
			st.leaf_cos[l] = cmin
		var ngroup := (nleaf + PROXY.GROUP - 1) / PROXY.GROUP
		st.ngroup = ngroup
		st.group_cen.resize(ngroup)
		st.group_rad.resize(ngroup)
		for g in ngroup:
			var s := g * PROXY.GROUP
			var e := mini(s + PROXY.GROUP, nleaf)
			var blo := st.leaf_cen[s]
			var bhi := blo
			for l in range(s, e):
				var r := Vector3.ONE * st.leaf_rad[l]
				blo = blo.min(st.leaf_cen[l] - r)
				bhi = bhi.max(st.leaf_cen[l] + r)
			var cen := (blo + bhi) * 0.5
			var rad := 0.0
			for l in range(s, e):
				rad = maxf(rad, cen.distance_to(st.leaf_cen[l]) + st.leaf_rad[l])
			st.group_cen[g] = cen
			st.group_rad[g] = rad
		st.build_ms = Time.get_ticks_msec() - t_ms
		return st
