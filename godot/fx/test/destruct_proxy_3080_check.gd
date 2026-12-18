extends SceneTree
## Refs #3080 (Bet D). The destruct stand-in must not change what the player sees: on a dense synthetic hull (with kit
## plates, authored and plain, Glasswright and Sunward), the wound rebuild draws the same triangles (positions, faces,
## normals, colours, the marks' data, cut lips and caps: bench/destruct_canon.gd) with the stand-in off and on, and with
## the wound pass in lane slices or serial; the death cut gives the same pieces triangle for triangle; the stand-in is
## built once per surface and reused by the next rebuild of the session; a second ship of the same hull, placed and
## turned elsewhere, reuses the first ship's stand-in and still draws exactly what it draws without it (Duet, PR 3093);
## and an evicted stand-in still returns valid overlay patches without storing or leaking overlay budget (Artoo, PR 3093).

const GUARD := preload("res://tools/ci/check_guard.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const CANON := preload("res://bench/destruct_canon.gd")

var world: Node3D
var fails := 0


# Cancel after the real final mesh is built, immediately before the guarded handoff.
class LateRebuild extends BREACH.RebuildWork:
	var saw_mesh := false

	func publish(result: Dictionary) -> void:
		saw_mesh = not result.get("meshes", {}).is_empty()
		cancel.stop()
		super.publish(result)


class LateAbort extends DEATH.CutAbort:
	var saw_mesh := false

	func publish_base(work: DEATH.CutWork, pieces: Array, meshes: Array[ArrayMesh]) -> bool:
		saw_mesh = not pieces.is_empty() and meshes.size() == pieces.size()
		cancel()
		return super.publish_base(work, pieces, meshes)


class LateLodAbort extends DEATH.CutAbort:
	var base: Array[ArrayMesh]
	var pieces_at_publish: Array
	var saw_replacement := false

	func publish_base(work: DEATH.CutWork, pieces: Array, meshes: Array[ArrayMesh]) -> bool:
		base = meshes.duplicate()
		pieces_at_publish = pieces
		return super.publish_base(work, pieces, meshes)

	func publish_lods(work: DEATH.CutWork, levels: Array, meshes: Array[ArrayMesh], elapsed: int) -> void:
		saw_replacement = work.base_ready() and meshes.size() == base.size() and meshes != base
		cancel()
		super.publish_lods(work, levels, meshes, elapsed)


func _late_cancel(damage: Dictionary, cut: Dictionary) -> void:
	# Run on main so the headless renderer can construct meshes.
	var rebuild := LateRebuild.new()
	BREACH.rebuild(rebuild, damage.merged({"mesh_on_worker": true}, true))
	_ok(rebuild.saw_mesh and rebuild.out.is_empty(), "late cancellation discards the completed wound meshes")
	var work := DEATH.CutWork.new()
	work.inputs = cut
	work.build_live_meshes = true
	var abort := LateAbort.new()
	DEATH._run_cut(work, abort, false)
	_ok(abort.saw_mesh and not work.base_ready() and work.pieces.is_empty() and work.base_meshes.is_empty() and work.lods.is_empty(),
		"late cancellation leaves no death base, meshes or LODs")
	var lod_abort := LateLodAbort.new()
	work = DEATH.CutWork.new()
	work.inputs = cut
	work.build_live_meshes = true
	DEATH._run_cut(work, lod_abort, false)
	_ok(lod_abort.saw_replacement and work.lod_meshes.is_empty() and work.lods.is_empty()
			and work.mesh_usec == 0 and work.stage() == "LOD",
		"cancelling at the LOD handoff discards the uploaded replacements and ready state")
	_ok(work.base_ready() and not work.pieces.is_empty() and is_same(work.pieces, lod_abort.pieces_at_publish)
			and work.base_meshes.size() == work.pieces.size() and work.base_meshes == lod_abort.base,
		"LOD cancellation preserves the published pieces and every original base mesh")


func _cap_regression(pieces: Array, length: float) -> void:
	for pc: Dictionary in pieces:
		if not pc.has("cap"):
			continue
		var cap: Array = pc["cap"].duplicate()
		var full := CANON.death_canon([{"cap": cap}], length)
		var removed := CANON.diff(full, CANON.death_canon([{}], length))
		var vertices: PackedVector3Array = cap[Mesh.ARRAY_VERTEX].duplicate()
		vertices[0] += Vector3.RIGHT
		cap[Mesh.ARRAY_VERTEX] = vertices
		var moved := CANON.diff(full, CANON.death_canon([{"cap": cap}], length))
		_ok(removed.has("death0_cap") and moved.has("death0_cap"), "comparison detects both a missing cap and a moved cap vertex")
		return
	_ok(false, "death cut supplied a cap for the comparison regression")


# Hold two builders at the same key on opposite sides of clear. Release the obsolete one first.
func _clear_during_build() -> void:
	PROXY.clear_session()
	var key := ["clear", 3080]
	var before := PROXY.builds
	var threads := [Thread.new(), Thread.new()]
	var gates := [Semaphore.new(), Semaphore.new()]
	var reserved := Semaphore.new()
	var points := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var idx := PackedInt32Array([0, 1, 2])
	var build := func(gate: Semaphore) -> PROXY.Stand:
		var pause := func() -> void:
			reserved.post()
			gate.wait()
		return PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, key, points, idx,
			PackedVector3Array(), Basis(), null, Transform3D(), pause)
	for i in 2:
		if i == 1:
			PROXY.clear_session()
		var err: Error = threads[i].start(build.bind(gates[i]))
		var deadline := Time.get_ticks_msec() + 5000
		while err == OK and not reserved.try_wait():
			if Time.get_ticks_msec() >= deadline:
				err = ERR_TIMEOUT
				break
			OS.delay_msec(1)
		if err != OK:
			for k in i + 1:
				gates[k].post()
				if threads[k].is_started():
					threads[k].wait_to_finish()
			_ok(false, "builders reached both reservation barriers")
			return
	var current: Mutex = PROXY._building[key]
	gates[0].post()
	var obsolete: Variant = threads[0].wait_to_finish()
	_ok(is_same(obsolete, null) and PROXY._cache.is_empty() and PROXY.builds == before and is_same(PROXY._building.get(key), current),
		"cleared builder cannot publish or erase the replacement reservation")
	gates[1].post()
	var fresh: Variant = threads[1].wait_to_finish()
	_ok(fresh is PROXY.Stand and PROXY.builds == before + 1 and PROXY._building.is_empty() and PROXY._order == [key]
			and is_same(PROXY._cache[key][0], fresh), "only the replacement builder publishes after clear")


func _init() -> void:
	GUARD.arm(self, "destruct_proxy_3080_check", 300.0)
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("ok   ", what)
	else:
		fails += 1
		printerr("FAIL ", what)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	_publication_budget()
	_shared_lip()
	_overlay_boundary()
	_surface_bounds()
	_midpoint_channels()
	_boundary_triangle()
	_naive_remap()
	_cut_blocks()
	for spec in [[true, "glasswrights"], [false, "glasswrights"], [true, "sunward"]]:
		await _case(bool(spec[0]), str(spec[1]))
	_two_ships()
	_evicted()
	_soup_bounded()
	_parts_null_safety()
	_proxy_undecided_not_counted()
	await _sunward_liner_with_proxy()
	_clear_during_build()
	_concurrent_cold_rebuilds()
	PROXY.enabled_override = -1
	PROXY.serial = false
	PROXY.lanes_override = -1
	PROXY.clear_session()
	if fails > 0:
		printerr("destruct_proxy_3080_check FAILED (%d)" % fails)
		quit(1)
		return
	print("destruct_proxy_3080_check PASS")
	quit()


func _publication_budget() -> void:
	var work := DEATH.CutWork.new()
	var late := DEATH.cold_cut_wall + 0.302
	work.set_stage("cut")
	_ok(not DEATH._cut_wall_open(late, work, {}), "a stuck cut still times out at the cold wall")
	for stage in ["seal", "piece hulls and sites"]:
		work.set_stage(stage)
		_ok(DEATH._cut_wall_open(late, work, {}), "partitioned pieces keep their finish window during " + stage)
	work.set_stage("piece meshes")
	_ok(DEATH._cut_wall_open(late, work, {}), "I15_11 keeps publishing its completed cut at 5302 ms")
	_ok(not DEATH._cut_wall_open(DEATH.cold_cut_wall + DEATH.PUBLICATION_GRACE, work, {}),
		"even a stuck mesh upload has a fixed wall deadline")

	var made := CANON.synthetic_ship(world, 16, false, true)
	var fx = made[0]
	var s = made[1]
	var part: MeshInstance3D = s.meshes[0]
	var before := part.get_active_material(0)
	fx._surface_warm.append(fx._warm_damage_surface.bind(s, part, 0))
	fx._step_mesh_work(0)
	_ok(fx._surface_warm.size() == 1, "a busy frame skips arrival work")
	fx._step_mesh_work(Time.get_ticks_usec() + 1000000)
	_ok(fx._surface_warm.is_empty() and not s._damage_surfaces.is_empty()
		and part.get_active_material(0) == before and s._orig.is_empty(),
		"idle time primes a private surface without changing the drawn hull or starting a wound")
	var mesh := ArrayMesh.new()
	var arrays := BoxMesh.new().get_mesh_arrays()
	var surfaces: Array = []
	for i in 3:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		surfaces.append({"mat": StandardMaterial3D.new(), "arrays": arrays})
	var pc := {"surfs": surfaces, "scorch": [Vector4.ZERO], "faction": "glasswrights"}
	var job := {"meshes": [], "out": [pc], "prepared_meshes": [mesh]}
	_ok(DEATH._cut_wall_open(late, null, job), "publication grace covers the joined base while it is painted")
	# Partitioned main-thread upload without prepared_meshes must keep grace after cut_work handoff.
	var handoff_cut := DEATH.CutWork.new()
	handoff_cut.build_live_meshes = false
	handoff_cut.split_route = "cut"
	handoff_cut.pieces = [pc]
	var handoff_job := {"death_priority": true}
	var handoff_tid := WorkerThreadPool.add_task(func() -> void: pass)
	WorkerThreadPool.wait_for_task_completion(handoff_tid)
	s.set_meta("cut_task", handoff_tid)
	s.set_meta("cut_work", handoff_cut)
	s.set_meta("cut_job", handoff_job)
	_ok(DEATH.finish_precompute(fx, s) and not s.has_meta("cut_work") and handoff_job.get("partitioned", false)
		and not handoff_job.has("prepared_meshes") and DEATH._cut_wall_open(late, null, handoff_job),
		"partitioned handoff without prepared_meshes retains finish grace at 5302 ms")
	while not DEATH.build_pieces(fx, s, handoff_job, 0):
		pass
	_ok(handoff_job.get("built", false) and (handoff_job.get("meshes", []) as Array).size() == 1
		and not DEATH._cut_wall_open(late, null, handoff_job),
		"partitioned handoff finishes main-thread upload and releases grace once built")
	s.remove_meta("cut_job")
	fx._piece_builds.clear()
	for i in 2:
		_ok(not DEATH.build_pieces(fx, s, job, 0) and job["meshes"].is_empty()
			and job.get("material_surface") == i + 1 and pc["hull_mats"].size() == i + 1,
			"one surface per expired slice, no partial wreck or duplicate paint")
	_ok(DEATH.build_pieces(fx, s, job, 0) and job["meshes"] == [mesh] and mesh.get_surface_count() == 3
		and pc["hull_mats"].size() == 3 and not job.has("upload_mesh"),
		"the same private mesh publishes once with all three surfaces")

	fx.death_story = true
	var room := {"mat": StandardMaterial3D.new(), "arrays": arrays, "interior": true}
	var cabin := {"surfs": [room], "faction": "sunward"}
	var shared: Material = DEATH._wreck_room(fx, room, cabin)
	var wreck := DEATH._piece_mesh(cabin, false, fx)
	var private_room := wreck.surface_get_material(0) as ShaderMaterial
	fx.now = 4.0
	DEATH._restamp_interiors(fx, wreck, cabin)
	_ok(private_room != null and private_room != shared and private_room == wreck.surface_get_material(0)
		and private_room.get_shader_parameter("fx_wreck_t0") == 4.0 and shared.get_shader_parameter("fx_wreck_t0") != 4.0,
		"split starts the private room clock without rebinding or retiming another wreck")

	var old := BREACH.Part.new()
	var ref := weakref(old)
	var rebuild := BREACH.RebuildWork.new()
	rebuild.retire({"parts": [old], "mesh_src": {}, "skin_a": arrays})
	old = null
	_ok(ref.get_ref() != null and rebuild.retired_buffers.size() == 2, "warm hit retains only the previous CPU buffers")
	rebuild.cancel.stop()
	var tid := WorkerThreadPool.add_task(BREACH.rebuild.bind(rebuild, {}))
	WorkerThreadPool.wait_for_task_completion(tid)
	_ok(ref.get_ref() == null and rebuild.retired_buffers.is_empty(), "worker releases the buffers even on cancellation")

	var baked := ArrayMesh.new()
	for i in 2:
		baked.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var patch := {"uv": PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.UP]),
		"triangle": PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK]), "contact": Vector3.ZERO,
		"weights": Vector3.RIGHT, "colors": PackedColorArray([Color.RED, Color.GREEN, Color.BLUE])}
	var pending := {}
	_ok(PILOT._painted_mesh(baked, patch, 1.0, pending, 0) == null and pending.has("next"),
		"expired paint budget leaves the scrap private")
	var end := Time.get_ticks_usec() + 1000000
	var resumed := PILOT._painted_mesh(baked, patch, 1.0, pending, end)
	var direct := PILOT._painted_mesh(baked, patch, 1.0, {}, end)
	_ok(pending.is_empty() and resumed != null and direct != null and resumed.get_surface_count() == 2
		and resumed.surface_get_arrays(0) == direct.surface_get_arrays(0),
		"scrap resumes with the same geometry, chart, tangents and paint as an uninterrupted pass")
	var edges := PackedVector3Array([Vector3.ZERO, Vector3.UP, Vector3.UP, Vector3.BACK])
	var ribbons := PILOT.seam_arrays(edges)
	_ok(PILOT.seam_mesh(edges, ribbons).surface_get_arrays(0) == PILOT.seam_mesh(edges).surface_get_arrays(0),
		"worker ribbon arrays and the direct seam produce identical meshes")
	fx.queue_free()


# Two cut edges leave the same welded corner. One edge has two kept faces.
# Morton visits the low-Z edge first, while the grid visits the high-Z edge
# first. Both the winning face and the order of the bevel slots must match.
func _shared_lip() -> void:
	PROXY.clear_session()
	var v := PackedVector3Array([Vector3(2, 1, 2), Vector3(2, 1, 2.5), Vector3(2, 1, 1.5),
		Vector3(1, 1, 2), Vector3(1, 1, 2.25), Vector3(1, 1, 1.75), Vector3(3.5, 1, 2),
		Vector3(12, 1, 2), Vector3(13, 1, 2), Vector3(12, 1, 3)])
	var idx := PackedInt32Array([0,1,3, 1,0,6, 0,2,5, 2,0,6, 0,1,4])
	while idx.size() < PROXY.MIN_TRIS * 3:
		idx.append(7)
		idx.append(8)
		idx.append(9)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	var hole := BREACH.hole(null, Vector3(2.6, 1, 2), Vector3.UP, 0.5, 0.0, 0.0, 0.42)
	hole.v2 = 0
	hole.tess = 0.0
	hole.ov = 0.0
	# Force both outgoing bevels into one weld slot. The second one must move.
	hole.th = BREACH.SW_BEVEL_WELD * 0.6
	var base := 7 << 32
	var key := BREACH._edge_key(v[0], v[1], 0.001)
	var first := []
	for mode in [0, 1]:
		PROXY.enabled_override = mode
		var sd := {"arrays": arr, "xf": Transform3D.IDENTITY, "authored": true, "mesh": ArrayMesh.new()}
		BREACH._prepare_surface(sd, 4.0)
		var edges := {}
		BREACH._surface(sd, [hole], [BREACH.Part.new()], edges, 0.001, 4.0, 0.001, 0.008, null, {}, base)
		var rim: Array[Dictionary] = []
		for ed: Dictionary in edges.values():
			if ed.has("k") and ed.has("r"): rim.append(ed)
		var shared: Dictionary = edges.get(key, {})
		_ok(sd.has("stand") == (mode == 1) and rim.size() == 2 and shared.get("k") == 2
				and shared.get("kt") == base + 4 and shared.get("rt") == base + 1,
			"shared lip %d: later kept face and removed owner survive the surface offset" % mode)
		var part := BREACH.Part.new()
		BREACH._emit_sunward_rim(rim, [hole], [part])
		var actual := [part.pos, part.nrm, part.col]
		if mode == 0:
			first = actual
			var swapped := BREACH.Part.new()
			rim.reverse()
			BREACH._emit_sunward_rim(rim, [hole], [swapped])
			var grid := CANON.wound_canon({"inside_a": BREACH._merged([hole], [part], false)}, 4.0)
			var other := CANON.wound_canon({"inside_a": BREACH._merged([hole], [swapped], false)}, 4.0)
			_ok(CANON.diff(grid, other).has("inside_lip"), "shared lip: reversing first visits changes drawn geometry")
		_ok(not part.pos.is_empty() and actual == first, "shared lip %d: exact welded bevel positions, normals and colors" % mode)
	PROXY.enabled_override = -1


# ABC fails the exact squared reach test by one float32 rounding step.
# Its 63 PAB neighbours in the first Morton leaf must not pull it into the overlay.
func _overlay_boundary() -> void:
	PROXY.clear_session()
	var a := Vector3(-0.149228588, -0.113385864, -0.00006675787)
	var b := a + Vector3(0.000002, 0, 0)
	var c := a + Vector3(0, 0.000002, 0)
	var p := Vector3(-0.148980066, -0.113137476, 0.00006675787)
	var idx := PackedInt32Array([0, 1, 2])
	for i in 19999:
		idx.append(3)
		idx.append(0)
		idx.append(1)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([a, b, c, p])
	arr[Mesh.ARRAY_INDEX] = idx
	var marks := [BREACH.surface(Vector3(65, 65, 35), Vector3.BACK, 98.5351725, 0.0)]
	var exact := []
	for mode in [0, 1]:
		PROXY.enabled_override = mode
		var sd := {"arrays": arr, "xf": Transform3D.IDENTITY, "authored": true, "mesh": ArrayMesh.new()}
		BREACH._prepare_surface(sd, 100.0)
		_ok(sd.has("stand") == (mode == 1), "overlay boundary %d: expected path" % mode)
		if sd.has("stand"):
			var g := PROXY.gather(sd["stand"], marks, 0.008)
			var still: PackedInt32Array = g["still"]
			_ok(sd["stand_slack"] == 0.0 and still.size() >= 2 and still[0] == 0
					and g["lin"][still[1]][0] == PROXY.O_PART,
				"overlay boundary: test the mixed leaf triangle by triangle")
		var part := BREACH.Part.new()
		BREACH._surface(sd, marks, [part], {}, 0.001, 100.0, 0.001, 0.008, null)
		var actual := [part.opos, part.onrm, part.ocol]
		if mode == 0:
			exact = actual
		_ok(part.opos.size() == 19999 * 3 and actual == exact,
			"overlay boundary %d: omit ABC and keep every PAB unchanged" % mode)
	PROXY.enabled_override = -1


func _surface_bounds() -> void:
	var mesh := CANON.dense_mesh(165, false)
	var far := BoxMesh.new().get_mesh_arrays()
	far[Mesh.ARRAY_VERTEX] = Transform3D(Basis.IDENTITY, Vector3(60, 0, 0)) * (far[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, far)
	mesh.surface_set_material(1, StandardMaterial3D.new())
	var pose := Transform3D(Basis(Vector3.UP, 0.47), Vector3(1, 2, 3))
	var made := CANON.synthetic_ship(world, 0, false, true, "glasswrights", null, "bounds", Vector3.ZERO, mesh, 0.0, pose)
	var s = made[1]
	s._orig = BREACH.gather(s)
	var xf: Transform3D = s._orig[0]["xf"]
	var hit := BREACH.dent(xf * Vector3(0, 2.5, 0), Vector3.UP, 1.5, 0.1, 7.0)
	var marks := [hit]
	var canon := {}
	for mode in [0, 1]:
		PROXY.enabled_override = mode
		var cache := {}
		var res := CANON.worker_rebuild(s, marks, cache)
		print("dense multi-surface proxy=", mode, " ms=", res["ms"], " phases=", res["surface_ms"])
		_ok(cache.keys() == [0] and res["surfs"].size() == 2 and res["surfs"][0] != null and res["surfs"][1] == null,
			"bounds %d: distant grid skipped without renumbering surfaces" % mode)
		var actual := CANON.wound_canon(res, s.hull.L)
		if mode == 0: canon = actual
		_ok(CANON.diff(canon, actual).is_empty(), "bounds %d: rotated dense wound matches grid" % mode)
	# Bypass the surface bound with the same input arrays and mesh-wide fallback.
	var tight: Array = s._orig
	s._orig = [tight[0].duplicate(), tight[1].duplicate()]
	for sd: Dictionary in s._orig:
		sd.erase("mesh")
	PROXY.enabled_override = 0
	var full := {}
	var reference := CANON.worker_rebuild(s, marks, full)
	_ok(full.size() == 2 and CANON.diff(canon, CANON.wound_canon(reference, s.hull.L)).is_empty(),
		"bounds: full scan and tight boxes give identical geometry")
	var far_hit := BREACH.dent(xf * Vector3(60, 0.5, 0), Vector3.UP, 1.0, 0.1, 8.0)
	_ok(BREACH._prepare_surfaces(tight, [far_hit], 1.0, {}, null) == PackedInt32Array([1]),
		"bounds: later hit reaches the second surface in its captured pose")
	PROXY.enabled_override = -1
	made[0].queue_free()


func _midpoint_channels() -> void:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.RIGHT, Vector3.UP])
	arr[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1,0,0,-1, 0,1,0,1])
	arr[Mesh.ARRAY_CUSTOM0] = PackedByteArray([9,8, 3,2])
	arr[Mesh.ARRAY_BONES] = PackedInt32Array([3,4, 5,6])
	var parents: Array[Vector2i] = [Vector2i(1,0), Vector2i(2,0)]
	var out := arr.duplicate()
	for k: int in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_BONES]:
		BREACH._extend_channel(out, k, 2, parents)
	var n := (Vector3(1,1,0).normalized() + Vector3.RIGHT).normalized()
	var t: PackedFloat32Array = out[Mesh.ARRAY_TANGENT]
	_ok(out[Mesh.ARRAY_NORMAL][3] == n and Vector3(t[12], t[13], t[14]) == n and t[15] == 1.0
			and out[Mesh.ARRAY_CUSTOM0].slice(6) == PackedByteArray([3,2])
			and out[Mesh.ARRAY_BONES].slice(6) == PackedInt32Array([5,6]) and arr[Mesh.ARRAY_NORMAL].size() == 2,
		"midpoints: normalized parents, first-parent W, byte and bone IDs, immutable source")


# Repeat the same face to reach the real stand-in threshold, then refine one copy.
# The origin belongs to piece zero even when float32 rounds cn - rn above zero.
func _boundary_triangle() -> void:
	var vl := PackedVector3Array([Vector3.ZERO, Vector3(2, 0, 0), Vector3(0, 2, 0)])
	var plan := {"L": 3.0, "n_main": 2, "n_frag": 0, "bite": {}, "chips": {}, "breaks": [
		{"at": Vector3.ZERO, "n": Vector3(1, 1, 0).normalized(), "side": Vector3.BACK,
			"k": 0.0, "zk": 0.0, "waves": []}]}
	_check_boundary(vl, plan, "origin")
	# The unpadded sphere ends just short of the machine, despite both far vertices being inside.
	var box := AABB(Vector3(0.009999996, -0.1, -0.1), Vector3(1, 0.2, 0.2))
	plan["mach"] = {"all": box, "boxes": [box], "piece": PackedInt32Array([1]),
		"x0": box.position.x, "bw": 1.0, "bins": [PackedInt32Array([0])]}
	plan["L"] = 10.0
	plan["breaks"] = [{"at": Vector3(0.3, 0, 0), "n": Vector3.RIGHT, "side": Vector3.BACK,
		"k": 0.0, "zk": 0.0, "waves": []}]
	_check_boundary(PackedVector3Array([Vector3(-0.28, 0, 0), Vector3(0.01, 0.00001, 0),
		Vector3(0.01, 0, 0.00001)]), plan, "machine")


func _check_boundary(vl: PackedVector3Array, plan: Dictionary, label: String) -> void:
	var idx := PackedInt32Array([0, 1, 2])
	var dense := PackedInt32Array()
	for i in PROXY.MIN_TRIS:
		dense.append_array(idx)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = vl
	arr[Mesh.ARRAY_INDEX] = idx
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.UP, Vector3.RIGHT])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	arr[Mesh.ARRAY_COLOR] = PackedColorArray([Color.RED, Color.GREEN, Color.BLUE])
	var exact := {}
	for mode in [0, 1]:
		PROXY.enabled_override = mode
		var pre := PROXY.plan_pieces(vl, dense, plan, DEATH._piece_at)
		_ok(pre.is_empty() if mode == 0 else pre.size() == PROXY.MIN_TRIS and pre[0] == -1,
			"%s: tangent patch needs exact edge tests (mode=%d)" % [label, mode])
		var result := DEATH._refine(plan, vl, arr, idx, float(plan["L"]) * DEATH.REFINE_EPS_SKIN, false, null, false, pre.slice(0, 1))
		if mode == 0:
			exact = result
			if plan.has("mach"):
				_ok(exact["idx"].size() == 9, "machine: exact cut produces three triangles")
			else:
				_ok(exact["idx"].size() > 3, "boundary: exact cut subdivides at the origin")
		else:
			_ok(result["idx"] == exact["idx"] and result["piece"] == exact["piece"]
				and result["vl"] == exact["vl"] and result["arr"] == exact["arr"],
				"%s: identical indices, pieces, positions and attributes" % label)
	PROXY.enabled_override = -1


# Independent first-seen lookup per piece. Shared vertices change local index
# across the seam and must be transformed exactly once, even under reflection.
func _naive_remap() -> void:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var v := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ONE, Vector3.BACK])
	var idx := PackedInt32Array([2, 0, 1, 3, 2, 4, 1, 3, 2])
	var labels := PackedInt32Array([0, 1, 0])
	var xf := Transform3D(Basis.from_scale(Vector3(-2, 1, 3)), Vector3.ONE)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.RIGHT, Vector3.ONE.normalized(), Vector3.BACK, Vector3.LEFT])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.ONE, Vector2.UP, Vector2.DOWN, Vector2.RIGHT])
	var sd := {"arrays": arr, "xf": xf, "label_pieces": labels, "mat": StandardMaterial3D.new()}
	var pieces := DEATH._blank_pieces({}, {}, 2, 2)
	DEATH._cut_surface({}, sd, pieces, 2, {}, [], PackedVector3Array(), null)
	for p in 2:
		var order := PackedInt32Array()
		var expected := PackedInt32Array()
		for t in labels.size():
			if labels[t] != p: continue
			for corner: int in [0, 2, 1]:
				var source := idx[3 * t + corner]
				if not order.has(source): order.append(source)
				expected.append(order.find(source))
		var actual: Array = pieces[p]["surfs"][0]["arrays"]
		_ok(actual[Mesh.ARRAY_INDEX] == expected and actual[Mesh.ARRAY_VERTEX].size() == order.size(),
			"remap: mirrored winding and local indices for piece %d" % p)
		for i in order.size():
			var src := order[i]
			var normal: Vector3 = arr[Mesh.ARRAY_NORMAL][src]
			_ok(actual[Mesh.ARRAY_VERTEX][i] == xf * v[src]
				and actual[Mesh.ARRAY_NORMAL][i] == (xf.basis * normal).normalized()
				and actual[Mesh.ARRAY_TEX_UV][i] == arr[Mesh.ARRAY_TEX_UV][src],
				"remap: piece %d vertex %d matches original source" % [p, i])


func _cut_blocks() -> void:
	var box := BoxMesh.new()
	box.subdivide_width = 60
	box.subdivide_height = 60
	box.subdivide_depth = 60
	var arr := box.get_mesh_arrays()
	var sd := {"arrays": arr, "xf": Transform3D(Basis.from_scale(Vector3(-2, 1, 3)), Vector3.ZERO),
		"mat": StandardMaterial3D.new(), "interior": true}
	var plan := {"L": 3.0, "n_main": 2, "n_frag": 0, "bite": {}, "chips": {}, "breaks": [
		{"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.BACK, "k": 0.0, "zk": 0.0, "waves": []}]}
	var job := {"L": 3.0, "faction": "glasswrights"}
	var seeds := PackedVector3Array([Vector3.LEFT, Vector3.RIGHT])
	for authored in [false, true]:
		job["authored"] = authored
		sd["interior"] = not authored
		sd["skin"] = authored
		var serial := DEATH._blank_pieces(job, plan, 2, 2)
		var parallel := DEATH._blank_pieces(job, plan, 2, 2)
		PROXY.enabled_override = 0
		DEATH._cut_surface(job, sd, serial, 2, plan, [], seeds, null)
		PROXY.enabled_override = 1
		var work := DEATH.CutWork.new()
		var tid := WorkerThreadPool.add_task(func() -> void:
			DEATH._cut_surface(job, sd, parallel, 2, plan, [], seeds, null, work, true))
		WorkerThreadPool.wait_for_task_completion(tid)
		var ids = DEATH.take_cut_helper_ids()
		if ids != null:
			for id in ids: WorkerThreadPool.wait_for_task_completion(id)
		_ok(serial[0]["n"] > 0 and serial[1]["n"] > 0 and serial == parallel,
			"death blocks: mirrored pieces, attributes and samples match serial (authored=%s)" % authored)
		print("death surface authored=", authored, " usec=", work.surface_usec)
	PROXY.enabled_override = -1


# Kept overlay copies stay inside their budget however many ship poses use one stand-in, and the least recently used
# go first (a copy used again outlives newer ones).
func _soup_bounded() -> void:
	PROXY.clear_session()
	var sm := SphereMesh.new()
	var arr: Array = sm.get_mesh_arrays()
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var st: PROXY.Stand = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080b", 0], P, idx, N, Basis(), null)
	var per := PROXY.LEAF * 3
	PROXY.soup_cap = per * 10
	var pose := func(k: int) -> Transform3D: return Transform3D(Basis(), Vector3(k, 0, 0))
	var over := 0
	for k in 10:
		PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(k))
	PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(0))   # used again: now the most recent
	var lift := int(round(0.01 * 1e7))
	PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(10))   # over the budget: the least recently used make room
	_ok(st.soup.has([0, lift, pose.call(0)]) and not st.soup.has([0, lift, pose.call(1)]),
		"the copy used again outlives older unused ones")
	for k in range(11, 60):
		PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01, pose.call(k))
		if PROXY._soup_verts > PROXY.soup_cap:
			over += 1
	_ok(over == 0 and PROXY._soup_verts <= PROXY.soup_cap, "60 ship poses on one stand-in keep at most the copy budget (%d of %d vertices)" % [PROXY._soup_verts, PROXY.soup_cap])
	_ok(st.soup.has([0, lift, pose.call(59)]) and not st.soup.has([0, lift, pose.call(1)]), "the newest copy is kept and an old unused one is gone")
	PROXY.soup_cap = PROXY.SOUP_MAX
	PROXY.clear_session()


# A worker still holding a stand-in after it was evicted gets its overlay copy, but keeps and charges none (Artoo, PR 3093).
func _evicted() -> void:
	PROXY.clear_session()
	var sm := SphereMesh.new()
	var arr: Array = sm.get_mesh_arrays()
	var P: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var N: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var st: PROXY.Stand = PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080", 0], P, idx, N, Basis(), null)
	var v0: int = PROXY._soup_verts
	var live: Array = PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01)
	var live_pos: PackedVector3Array = live[0]
	var live_nrm: PackedVector3Array = live[1]
	_ok(PROXY._soup_verts == v0 + live_pos.size() and st.soup.size() == 1 and st.soup_at.size() == 1,
		"a cached stand-in keeps its overlay copy and charges it")
	var one := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var tri := PackedInt32Array([0, 1, 2])
	for k in PROXY.CACHE_MAX:
		PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["t3080", k + 1], one, tri, PackedVector3Array(), Basis(), null)
	_ok(not PROXY._cache.has(["t3080", 0]) and not st.live and PROXY._soup_verts == v0,
		"eviction drops it and gives its copies back to the budget")
	var late: Array = PROXY.lifted(st, 1, P, idx, N, Basis(), 0.01)
	var late_pos: PackedVector3Array = late[0]
	var late_nrm: PackedVector3Array = late[1]
	var want_v := (mini(2 * PROXY.LEAF, st.tris) - PROXY.LEAF) * 3
	_ok(late_pos.size() == want_v and late_nrm.size() == want_v and late_pos[0].is_finite() and late_nrm[0].is_finite(),
		"a worker holding the evicted stand-in still gets a valid patch (%d verts)" % late_pos.size())
	_ok(PROXY._soup_verts == v0 and st.soup.is_empty() and st.soup_at.is_empty(),
		"and the evicted stand-in keeps and charges nothing (budget %d, start %d)" % [PROXY._soup_verts, v0])
	# Recomputing patch 0 on the evicted stand-in must return the exact same lifted patch and still leak 0 budget.
	var replay: Array = PROXY.lifted(st, 0, P, idx, N, Basis(), 0.01)
	_ok((replay[0] as PackedVector3Array) == live_pos and (replay[1] as PackedVector3Array) == live_nrm,
		"an evicted stand-in recomputes a previously cached patch identically")
	_ok(PROXY._soup_verts == v0 and st.soup.is_empty() and st.soup_at.is_empty(),
		"recomputing on an evicted stand-in leaks 0 overlay budget (budget %d, start %d)" % [PROXY._soup_verts, v0])
	PROXY.clear_session()


# Direct regression checks for Gemini Code Assist + Codex #3250 blockers (PR 3670):
# 1) _still_overlays called on a fresh null-filled parts array must allocate Part slots cleanly without null deref.
# 2) VS_DESTRUCT_LANES=1 multi-chunk _surface merge (nch > 1) on a fresh null-filled parts array must merge cleanly,
#    match serial output, and prove real WorkerThreadPool helper work when cut lanes are available.
func _parts_null_safety() -> void:
	# Part A: _still_overlays on fresh null-filled parts array
	PROXY.enabled_override = 1
	PROXY.lanes_override = 0
	PROXY.serial = false
	PROXY.clear_session()
	var made_a: Array = CANON.synthetic_ship(world, 192, true, true, "glasswrights", null, "PN_A")
	var fx_a = made_a[0]
	var s_a = made_a[1]
	var L_a: float = s_a.hull.L
	var ents_a: Array = CANON.ents(fx_a, s_a)
	# Add a wide surface-only mark so still leaves (fl == 0 with overlay reach) are guaranteed present.
	ents_a.append(BREACH.surface(Vector3(0.0, 2.5, 0.0), Vector3.UP, L_a * 0.45, 7.3, BREACH.S_ION))
	var surfs_a: Array = BREACH.gather(s_a)
	var sd_a: Dictionary = (surfs_a[0] as Dictionary).duplicate()
	BREACH._prepare_surface(sd_a, L_a / 16.0)
	var stand_a: PROXY.Stand = sd_a.get("stand") as PROXY.Stand
	_ok(not is_same(stand_a, null), "parts_null_safety: dense surface built a stand-in")
	var g_a: Dictionary = PROXY.gather(stand_a, ents_a, L_a * 1.6e-3, 0.0, BREACH._proxy_marks(ents_a))
	var still_a: PackedInt32Array = g_a["still"]
	_ok(not still_a.is_empty(), "parts_null_safety: stand-in produced still overlay leaves (%d pairs)" % [still_a.size() / 2])
	var null_parts_a: Array = []
	null_parts_a.resize(ents_a.size())
	var arr_a: Array = sd_a["arrays"]
	var xf_a: Transform3D = sd_a["xf"]
	BREACH._still_overlays(stand_a, still_a, g_a["lists"], g_a["maps"], g_a["lin"], null_parts_a,
		sd_a["P"], sd_a["idx"], arr_a[Mesh.ARRAY_NORMAL], xf_a.basis.inverse().transposed(), L_a * 0.0006, xf_a)
	var still_verts := 0
	for p in null_parts_a:
		if not is_same(p, null):
			still_verts += (p as BREACH.Part).opos.size()
	_ok(still_verts > 0, "parts_null_safety: _still_overlays populated fresh null-filled parts (%d overlay verts)" % still_verts)
	fx_a.queue_free()

	# Part B: VS_DESTRUCT_LANES=1 multi-chunk _surface merge (nch > 1) on fresh null-filled parts array + helper work
	PROXY.enabled_override = 1
	PROXY.lanes_override = 1
	PROXY.serial = false
	PROXY.clear_session()
	# 264 segments (~58k tris) with wide non-refining marks keeps cand >= 3 * SLICE (nch >= 3) without a 20k refine stall.
	var made_b: Array = CANON.synthetic_ship(world, 264, false, true, "glasswrights", null, "PN_B")
	var fx_b = made_b[0]
	var s_b = made_b[1]
	var L_b: float = s_b.hull.L
	var h_b := BREACH.hole(s_b.hull, Vector3(0.0, 2.4, 0.0), Vector3.UP, L_b * 0.14, 0.7, 0.14, 11.1, BREACH.S_BREACH)
	h_b.tess = 0.0
	var c_b1 := BREACH.crater(Vector3(-4.0, 2.4, 0.0), Vector3.UP, L_b * 0.48, L_b * 0.04, 17.7, BREACH.S_PLASMA)
	c_b1.tess = 0.0
	c_b1.ov = 0.0
	var c_b2 := BREACH.crater(Vector3(4.0, -2.4, 0.0), Vector3.DOWN, L_b * 0.48, L_b * 0.04, 23.3, BREACH.S_SHELL)
	c_b2.tess = 0.0
	c_b2.ov = 0.0
	var ents_b: Array = [h_b, c_b1, c_b2]
	var surfs_b: Array = BREACH.gather(s_b)
	var sd_b: Dictionary = (surfs_b[0] as Dictionary).duplicate()
	BREACH._prepare_surface(sd_b, L_b / 16.0)
	var q_b := L_b * 2e-4
	var cell_b := L_b / 16.0
	var ovl_b := L_b * 0.0006
	var null_parts_b: Array = []
	null_parts_b.resize(ents_b.size())
	var edges_b := {}
	var sprof_b := {}
	var box_b: Array = [null]
	DEATH.take_cut_helper_work()
	var tid_b := WorkerThreadPool.add_task(func() -> void:
		box_b[0] = BREACH._surface(sd_b, ents_b, null_parts_b, edges_b, q_b, cell_b, ovl_b, q_b * 8.0, null, sprof_b, 0)
	)
	WorkerThreadPool.wait_for_task_completion(tid_b)
	var hids_b = DEATH.take_cut_helper_ids()
	if not is_same(hids_b, null):
		for hid in (hids_b as Array):
			WorkerThreadPool.wait_for_task_completion(int(hid))
	var helper_work: Dictionary = DEATH.take_cut_helper_work()
	var slices_used := int(sprof_b.get("slices", 0))
	var merged_verts := 0
	for p in null_parts_b:
		if not is_same(p, null):
			var pt := p as BREACH.Part
			merged_verts += pt.pos.size() + pt.opos.size()
	_ok(slices_used >= 2, "parts_null_safety: VS_DESTRUCT_LANES=1 ran multi-chunk merge (slices=%d)" % slices_used)
	_ok(not is_same(box_b[0], null) and merged_verts > 0,
		"parts_null_safety: multi-chunk _surface merged into fresh null-filled parts (%d verts)" % merged_verts)
	var helper_items := int(helper_work.get("wound vertices", 0)) + int(helper_work.get("wound triangles", 0))
	if DEATH.cut_lanes(2) > 0:
		_ok(helper_items > 0, "parts_null_safety: VS_DESTRUCT_LANES=1 proved real helper work (%s)" % str(helper_work))
	else:
		_ok(true, "parts_null_safety: single-lane host (cut_lanes=0), helper work skipped cleanly")
	# Compare multi-chunk output against serial single-chunk on the exact same prepared surface and null-filled parts.
	PROXY.serial = true
	var null_parts_ser: Array = []
	null_parts_ser.resize(ents_b.size())
	var edges_ser := {}
	var sprof_ser := {}
	var res_ser = BREACH._surface(sd_b, ents_b, null_parts_ser, edges_ser, q_b, cell_b, ovl_b, q_b * 8.0, null, sprof_ser, 0)
	_ok(int(sprof_ser.get("slices", 0)) == 1 and not is_same(res_ser, null),
		"parts_null_safety: serial baseline ran as 1 slice")
	var c_lanes: Dictionary = CANON.wound_canon({"surfs": [box_b[0]], "inside_a": BREACH._merged(ents_b, _filled_parts(null_parts_b), false), "skin_a": BREACH._merged(ents_b, _filled_parts(null_parts_b), true)}, L_b)
	var c_ser: Dictionary = CANON.wound_canon({"surfs": [res_ser], "inside_a": BREACH._merged(ents_b, _filled_parts(null_parts_ser), false), "skin_a": BREACH._merged(ents_b, _filled_parts(null_parts_ser), true)}, L_b)
	var d_lanes: Dictionary = CANON.diff(c_ser, c_lanes)
	_ok(d_lanes.is_empty(), "parts_null_safety: multi-chunk merge matches serial geometry exactly %s" % str(d_lanes))
	PROXY.serial = false
	PROXY.lanes_override = -1
	fx_b.queue_free()


static func _filled_parts(parts_in: Array) -> Array:
	var out: Array = []
	out.resize(parts_in.size())
	for i in parts_in.size():
		out[i] = BREACH.Part.new() if is_same(parts_in[i], null) else parts_in[i]
	return out


# Verify an all-(-1) undecided PROXY.plan_pieces result never increments CutWork.proxy_surfaces_cut or _refine proxy_assigned,
# while a decided dense cut surface with pre[t] >= 0 does (Codex Run 3 catch on PR 3670).
func _proxy_undecided_not_counted() -> void:
	PROXY.enabled_override = 1
	PROXY.clear_session()
	var am: ArrayMesh = CANON.dense_mesh(165, false)
	var arr: Array = am.surface_get_arrays(0)
	var vl: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nt := idx.size() / 3
	_ok(PROXY.wants(nt), "proxy_undecided: test mesh is dense enough for stand-in (%d tris)" % nt)
	# A machine box covering the entire hull forces PROXY.plan_decided() false on every leaf -> non-empty all-(-1) array.
	var seeds := PackedVector3Array([Vector3(-4.0, 0.0, 0.0), Vector3(4.0, 0.0, 0.0)])
	var br := {"at": Vector3.ZERO, "n": Vector3.RIGHT, "side": Vector3.FORWARD, "k": 0.0, "zk": 0.0, "waves": []}
	var undecided_plan := {"L": 24.0, "n_main": 2, "n_frag": 0, "breaks": [br], "bite": {}, "chips": {},
		"mach": {"all": AABB(Vector3(-100, -100, -100), Vector3(200, 200, 200)), "bins": [], "x0": -100.0, "bw": 200.0, "boxes": [], "piece": PackedInt32Array()}}
	var pre_undec: PackedInt32Array = PROXY.plan_pieces(vl, idx, undecided_plan, DEATH._piece_at)
	var max_undec := -1
	for v: int in pre_undec:
		if v > max_undec:
			max_undec = v
	_ok(pre_undec.size() == nt and max_undec == -1,
		"proxy_undecided: plan_pieces returned non-empty all-(-1) array (%d entries, max=%d)" % [pre_undec.size(), max_undec])
	# Direct _refine check with all-(-1) pre must report proxy_assigned == 0.
	var rf_undec: Dictionary = DEATH._refine(undecided_plan, vl, arr, idx, 24.0 * DEATH.REFINE_EPS_SKIN, false, null, false, pre_undec)
	_ok(not rf_undec.is_empty() and int(rf_undec.get("proxy_assigned", -1)) == 0,
		"proxy_undecided: _refine with all-(-1) pre reports proxy_assigned=0 (got %d)" % int(rf_undec.get("proxy_assigned", -1)))
	# Direct _cut_surface check with all-(-1) undecided plan must keep work.proxy_surfaces_cut == 0.
	var sd := {"arrays": arr, "xf": Transform3D.IDENTITY, "mat": StandardMaterial3D.new(), "interior": false, "fmt": am.surface_get_format(0)}
	var job_u := {"L": 24.0, "faction": "glasswrights", "authored": false, "organic": false, "seeds": seeds, "plan": undecided_plan}
	var work_u := DEATH.CutWork.new()
	var pieces_u: Array = DEATH._blank_pieces(job_u, undecided_plan, 2, 2)
	DEATH._cut_surface(job_u, sd, pieces_u, 2, undecided_plan, [], seeds, null, work_u)
	_ok(work_u.proxy_surfaces_cut == 0,
		"proxy_undecided: _cut_surface with all-(-1) pre leaves proxy_surfaces_cut=0 (got %d)" % work_u.proxy_surfaces_cut)
	# Positive check: removing the all-encompassing mach box lets decided leaves produce pre[t] >= 0 -> proxy_surfaces_cut == 1.
	var decided_plan := {"L": 24.0, "n_main": 2, "n_frag": 0, "breaks": [br], "bite": {}, "chips": {}}
	var job_d := {"L": 24.0, "faction": "glasswrights", "authored": false, "organic": false, "seeds": seeds, "plan": decided_plan}
	var work_d := DEATH.CutWork.new()
	var pieces_d: Array = DEATH._blank_pieces(job_d, decided_plan, 2, 2)
	DEATH._cut_surface(job_d, sd, pieces_d, 2, decided_plan, [], seeds, null, work_d)
	_ok(work_d.proxy_surfaces_cut == 1,
		"proxy_undecided: _cut_surface with decided pre[t] >= 0 records proxy_surfaces_cut=1 (got %d)" % work_d.proxy_surfaces_cut)
	PROXY.clear_session()


static func _dorsal_liner_y(surfs: Array, x: float, z: float) -> float:
	var best_y := -INF
	var orig := Vector3(x, 3.0, z)
	for sd: Dictionary in surfs:
		if not sd.get("room_finish", false):
			continue
		var arr: Array = sd["arrays"]
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ix_v: Variant = arr[Mesh.ARRAY_INDEX]
		var ix: PackedInt32Array = ix_v if ix_v is PackedInt32Array else PackedInt32Array()
		var n_tri: int = (ix.size() / 3) if not ix.is_empty() else (vs.size() / 3)
		for t: int in n_tri:
			var a: Vector3 = vs[ix[t * 3]] if not ix.is_empty() else vs[t * 3]
			var b: Vector3 = vs[ix[t * 3 + 1]] if not ix.is_empty() else vs[t * 3 + 1]
			var c: Vector3 = vs[ix[t * 3 + 2]] if not ix.is_empty() else vs[t * 3 + 2]
			var hit: Variant = Geometry3D.ray_intersects_triangle(orig, Vector3.DOWN, a, b, c)
			if hit is Vector3 and (hit as Vector3).y > best_y:
				best_y = (hit as Vector3).y
	return best_y


# Combined #2966 r3 + #3080 regression: on a dense Sunward hull with _inside_skin (room_finish), live open_wounds,
# bite shaft, and thrown chips/fragments, an active #3080 stand-in (pre[t] >= 0) must still open _inside_skin over
# live wounds, bite, and chip pockets, drop all fragment liner faces, and match exact mode identically.
func _sunward_liner_with_proxy() -> void:
	var L16 := 14.5
	var liner_box := BoxMesh.new()
	liner_box.size = Vector3(13.2, 1.48, 3.0)
	liner_box.subdivide_width = 80
	liner_box.subdivide_height = 24
	liner_box.subdivide_depth = 30
	var arr: Array = liner_box.get_mesh_arrays()
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var nt := idx.size() / 3
	_ok(PROXY.wants(nt), "sunward_liner_proxy: dense inside_skin mesh uses stand-in (%d tris)" % nt)
	var breach := BREACH.hole(null, Vector3(0.6, 1.0, 0.0), Vector3.UP, 0.78, 0.0, 0.0, 0.42)
	breach.cut = 0.14
	var plan := {
		"L": L16, "n_main": 3, "n_frag": 3, "scorch": [], "authored": true,
		"bite": {
			"c": Vector3(-1.4, 1.0, 0.0), "rx": 1.05, "ry": 0.95,
			"drill": 0.85, "out": Vector3.UP, "waves": [],
			"subs": PackedVector3Array([Vector3(-1.4, 1.0, 0.0)]), "first": 3,
		},
		"chips": {
			"band": 0.42, "per": 1, "reach": 0.48, "first": 4,
			"seeds": PackedVector3Array([Vector3(-3.0, 0.90, 0.45), Vector3(2.2, 0.90, -0.45)]),
		},
		"breaks": [
			{"at": Vector3(-3.0, 0.0, 0.0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": []},
			{"at": Vector3(2.2, 0.0, 0.0), "n": Vector3.RIGHT, "k": 0.0, "side": Vector3.BACK, "zk": 0.0, "waves": []},
		],
	}
	var seeds := PackedVector3Array([Vector3(-5.0, 0.0, 0.0), Vector3(-0.4, 0.0, 0.0), Vector3(4.5, 0.0, 0.0)])
	var liner_mat := StandardMaterial3D.new()
	liner_mat.resource_name = "test_inside_skin"
	liner_mat.set_meta("fx_authored_interior", true)
	var shell := BoxMesh.new()
	shell.size = Vector3(L16, 2.0, 3.5)
	shell.subdivide_width = 28
	shell.subdivide_depth = 8
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shell.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(1, liner_mat)
	PROXY.clear_session()
	for is_authored: bool in [true, false]:
		var tag := "authored" if is_authored else "plain"
		var made := CANON.synthetic_ship(world, 0, false, is_authored, "sunward", null, "liner", Vector3.ZERO, mesh)
		var fx = made[0]
		var s = made[1]
		s._orig = BREACH.gather(s)   # allow an empty first rebuild, before any hit
		s.hull.wreck_skin_ratio = 0.16 / L16
		s.set_meta("death_cut_layout", {"cause": "blast", "plan": plan, "seeds": seeds, "warp": []})
		var exact := {}
		var previous := {}
		var pcs_on: Array = []
		for mode in [0, 1]:
			PROXY.enabled_override = mode
			s._dmg_surface_cache = {}
			var closed := {}
			for state in ["closed", "open", "reclosed"]:
				var opened: bool = state == "open"
				await CANON.rebuild(self, fx, s, [breach] if opened else [])
				var built := PROXY.builds
				var pcs := await CANON.death_pieces(self, fx, s)
				var job: Dictionary = s.get_meta("cut_job", {})
				var label := "%s/%s/proxy%d" % [tag, state, mode]
				_ok(pcs.size() == 6 and s.cut_matches_damage(job) and not s.cut_matches_damage(previous)
						and job.get("open_wounds", []) == ([breach] if opened else [])
						and job["surfs"][1].get("room_finish", false) == is_authored,
					"%s: production cut receives the current surfaces and wound revision" % label)
				if pcs.size() != 6:
					fx.queue_free()
					return
				previous = job
				var geometry := CANON.death_canon(pcs, L16)
				if state == "closed":
					closed = geometry
				_ok((not CANON.diff(closed, geometry).is_empty()) == opened,
					"%s: only the open wound changes the returned death pieces" % label)
				if mode == 0:
					exact[state] = geometry
					continue
				_ok(job["proxy_surfaces_cut"] == 1 and (state == "closed" or PROXY.builds == built)
						and CANON.diff(exact[state], geometry).is_empty(),
					"%s: cached production cut matches exact geometry" % label)
				# Only authored hulls classify the second surface as a room liner.
				if is_authored:
					var y := _dorsal_liner_y(pcs[1]["surfs"], 0.6, 0.0)
					_ok(y < 0.0 if opened else y > 0.5, "%s: liner follows the wound (y=%.2f)" % [label, y])
					if opened:
						pcs_on = pcs
		if not is_authored:
			fx.queue_free()
			continue
		var frag_liners := 0
		for pi: int in range(3, 6):
			for fsd: Dictionary in pcs_on[pi]["surfs"]:
				if fsd.get("room_finish", false):
					frag_liners += 1
		_ok(frag_liners == 0, "sunward_liner_proxy: thrown bite and chip fragments drop all liner surfaces")
		var p1_surfs: Array = pcs_on[1]["surfs"]
		var y_wound := _dorsal_liner_y(p1_surfs, 0.6, 0.0)
		var y_bite := _dorsal_liner_y(p1_surfs, -1.4, 0.0)
		var y_chip0 := _dorsal_liner_y(p1_surfs, -2.82, 0.45)
		var y_chip1 := _dorsal_liner_y(p1_surfs, 2.02, -0.45)
		var y_intact := _dorsal_liner_y(p1_surfs, 0.6, 1.15)
		_ok(y_wound < 0.0 and y_bite < 0.0 and y_chip0 < 0.0 and y_chip1 < 0.0 and y_intact > 0.5,
			"sunward_liner_proxy/%s: proxy path opens inside_skin over wound/bite/chips and keeps intact flank (wound=%.2f bite=%.2f c0=%.2f c1=%.2f intact=%.2f)" % [
				tag, y_wound, y_bite, y_chip0, y_chip1, y_intact])
		fx.queue_free()
	PROXY.clear_session()


# Concurrent multi-hull cold-rebuild stress test on two explicit OS threads (Codex blocker #1, issue 3250):
# Uses Thread.new() so 2-vCPU CI runners cannot starve the barrier behind WorkerThreadPool's low-priority slot limit.
# Round 1: two distinct dense hulls (ithar + voidsworn) collide on simultaneous cold stand-in builds.
# Round 2: two ships sharing one dense mesh collide on simultaneous cold stand-in build (_building mutex contention).
func _concurrent_cold_rebuilds() -> void:
	# Round 1: two distinct dense hulls cold-rebuilding simultaneously on two OS threads (165 segs = ~22.8k tris >= MIN_TRIS)
	var m1: Array = CANON.synthetic_ship(world, 165, false, true, "glasswrights", null, "C1")
	var m2: Array = CANON.synthetic_ship(world, 165, false, true, "sunward", null, "C2")
	var s1 = m1[1]
	var s2 = m2[1]
	var e1: Array = CANON.ents(m1[0], s1)
	var e2: Array = CANON.ents(m2[0], s2)
	PROXY.enabled_override = 0
	PROXY.lanes_override = 0
	PROXY.serial = false
	PROXY.clear_session()
	s1._orig = []
	s2._orig = []
	var off1: Dictionary = CANON.wound_canon(CANON.worker_rebuild(s1, e1), s1.hull.L)
	var off2: Dictionary = CANON.wound_canon(CANON.worker_rebuild(s2, e2), s2.hull.L)

	PROXY.enabled_override = 1
	PROXY.lanes_override = 1
	PROXY.serial = false
	PROXY.clear_session()
	var builds_r1 := PROXY.builds
	s1._orig = BREACH.gather(s1)
	s2._orig = BREACH.gather(s2)
	var j1 := {"surfs": s1._orig, "ents": e1, "q": s1.hull.L * 2e-4, "cell": s1.hull.L / 16.0, "ovl": s1.hull.L * 0.0006,
		"hull": s1.hull, "organic": false, "wound_kind": int(s1.fac.get("wound_kind", 0)), "mesh_on_worker": false}
	var j2 := {"surfs": s2._orig, "ents": e2, "q": s2.hull.L * 2e-4, "cell": s2.hull.L / 16.0, "ovl": s2.hull.L * 0.0006,
		"hull": s2.hull, "organic": false, "wound_kind": int(s2.fac.get("wound_kind", 0)), "mesh_on_worker": false}
	var w1 := BREACH.RebuildWork.new()
	var w2 := BREACH.RebuildWork.new()
	var gate_lock := Mutex.new()
	var arrived: Array[int] = [0]
	var overlapped: Array[bool] = [false]
	var timed_out: Array[bool] = [false]
	var wait_gate := func() -> bool:
		gate_lock.lock()
		arrived[0] = arrived[0] + 1
		var deadline := Time.get_ticks_msec() + 5000
		while arrived[0] < 2 and not timed_out[0]:
			if Time.get_ticks_msec() >= deadline:
				timed_out[0] = true
				break
			gate_lock.unlock()
			OS.delay_msec(1)
			gate_lock.lock()
		if arrived[0] >= 2 and not timed_out[0]:
			overlapped[0] = true
		var ok_go: bool = overlapped[0] and not timed_out[0]
		gate_lock.unlock()
		return ok_go
	var t1 := Thread.new()
	var t2 := Thread.new()
	var err1 := t1.start(func() -> void:
		if not wait_gate.call():
			return
		BREACH.rebuild(w1, j1)
	)
	var err2 := t2.start(func() -> void:
		if not wait_gate.call():
			return
		BREACH.rebuild(w2, j2)
	)
	if err1 == OK:
		t1.wait_to_finish()
	if err2 == OK:
		t2.wait_to_finish()
	var hids = DEATH.take_cut_helper_ids()
	if not is_same(hids, null):
		for hid in (hids as Array):
			WorkerThreadPool.wait_for_task_completion(int(hid))
	var on1: Dictionary = CANON.wound_canon(w1.out, s1.hull.L)
	var on2: Dictionary = CANON.wound_canon(w2.out, s2.hull.L)
	var d1: Dictionary = CANON.diff(off1, on1)
	var d2: Dictionary = CANON.diff(off2, on2)
	_ok(err1 == OK and err2 == OK and not timed_out[0] and overlapped[0] and arrived[0] == 2,
		"concurrent_cold: round 1 workers genuinely overlapped at barrier (arrived=%d, overlapped=%s, timed_out=%s)" % [arrived[0], str(overlapped[0]), str(timed_out[0])])
	_ok(PROXY.builds - builds_r1 == 2, "concurrent_cold: two distinct dense hulls built two stand-ins concurrently (delta=%d)" % [PROXY.builds - builds_r1])
	_ok(d1.is_empty() and d2.is_empty(), "concurrent_cold: both concurrent cold rebuilds match stand-in off (%s / %s)" % [str(d1), str(d2)])

	# Round 2: two ships sharing one dense mesh collide on cold stand-in build (_building lock deduplicates build)
	var shared_mesh: Mesh = (m1[2] as MeshInstance3D).mesh
	var m3: Array = CANON.synthetic_ship(world, 165, false, true, "glasswrights", null, "C3", Vector3(240.0, 0.0, 120.0), shared_mesh, 1.3)
	var s3 = m3[1]
	var e3: Array = CANON.ents(m3[0], s3)
	PROXY.enabled_override = 0
	s3._orig = []
	var off3: Dictionary = CANON.wound_canon(CANON.worker_rebuild(s3, e3), s3.hull.L)
	PROXY.enabled_override = 1
	PROXY.clear_session()
	var builds_r2 := PROXY.builds
	s1._orig = BREACH.gather(s1)
	s3._orig = BREACH.gather(s3)
	j1["surfs"] = s1._orig
	var j3 := {"surfs": s3._orig, "ents": e3, "q": s3.hull.L * 2e-4, "cell": s3.hull.L / 16.0, "ovl": s3.hull.L * 0.0006,
		"hull": s3.hull, "organic": false, "wound_kind": int(s3.fac.get("wound_kind", 0)), "mesh_on_worker": false}
	var w1b := BREACH.RebuildWork.new()
	var w3b := BREACH.RebuildWork.new()
	arrived[0] = 0
	overlapped[0] = false
	timed_out[0] = false
	var t1b := Thread.new()
	var t3b := Thread.new()
	var err1b := t1b.start(func() -> void:
		if not wait_gate.call():
			return
		BREACH.rebuild(w1b, j1)
	)
	var err3b := t3b.start(func() -> void:
		if not wait_gate.call():
			return
		BREACH.rebuild(w3b, j3)
	)
	if err1b == OK:
		t1b.wait_to_finish()
	if err3b == OK:
		t3b.wait_to_finish()
	var hids2 = DEATH.take_cut_helper_ids()
	if not is_same(hids2, null):
		for hid in (hids2 as Array):
			WorkerThreadPool.wait_for_task_completion(int(hid))
	var d1b: Dictionary = CANON.diff(off1, CANON.wound_canon(w1b.out, s1.hull.L))
	var d3b: Dictionary = CANON.diff(off3, CANON.wound_canon(w3b.out, s3.hull.L))
	_ok(err1b == OK and err3b == OK and not timed_out[0] and overlapped[0] and arrived[0] == 2,
		"concurrent_cold: round 2 shared-mesh workers genuinely overlapped at barrier (arrived=%d, overlapped=%s, timed_out=%s)" % [arrived[0], str(overlapped[0]), str(timed_out[0])])
	_ok(PROXY.builds - builds_r2 == 1, "concurrent_cold: shared mesh built stand-in once under contention (delta=%d)" % [PROXY.builds - builds_r2])
	_ok(d1b.is_empty() and d3b.is_empty(), "concurrent_cold: both contended shared-mesh workers match off (%s / %s)" % [str(d1b), str(d3b)])
	PROXY.lanes_override = -1
	m1[0].queue_free()
	m2[0].queue_free()
	m3[0].queue_free()


# Two ships of one hull: the mesh sits off-centre and turned in each ship, and the second ship is far away and turned,
# so its pose differs from the first by float rounding only.
func _two_ships() -> void:
	PROXY.lanes_override = -1
	PROXY.serial = false
	var local := Transform3D(Basis(Vector3(0.2, 1, 0).normalized(), 0.37), Vector3(0.31, 0.07, -0.13))
	var a: Array = CANON.synthetic_ship(world, 192, true, true, "glasswrights", null, "P", Vector3.ZERO, null, 0.0, local)
	var mesh: Mesh = (a[2] as MeshInstance3D).mesh
	var b: Array = CANON.synthetic_ship(world, 192, true, true, "glasswrights", null, "P", Vector3(731.7, -12.3, 419.9), mesh, 2.2, local)
	PROXY.enabled_override = 1
	PROXY.clear_session()
	var ents_a: Array = CANON.ents(a[0], a[1])
	a[1]._orig = []
	CANON.worker_rebuild(a[1], ents_a)
	var built := PROXY.builds
	var ents_b: Array = CANON.ents(b[0], b[1])
	b[1]._orig = []
	var cache := {}
	var on: Dictionary = CANON.wound_canon(CANON.worker_rebuild(b[1], ents_b, cache), b[1].hull.L)
	var slack: float = cache[0]["stand_slack"]
	_ok(PROXY.builds == built, "two ships of one hull share one stand-in (built %d, after the second ship %d; slack %s)" % [built, PROXY.builds, str(slack)])
	PROXY.enabled_override = 0
	b[1]._orig = []
	var off: Dictionary = CANON.wound_canon(CANON.worker_rebuild(b[1], ents_b), b[1].hull.L)
	var d: Dictionary = CANON.diff(off, on)
	_ok(d.is_empty(), "the second ship draws the same wound on the shared stand-in as without it %s" % str(d))
	PROXY.enabled_override = -1
	a[0].queue_free()
	b[0].queue_free()


func _case(authored: bool, faction := "glasswrights") -> void:
	var tag := "%s/%s" % [faction, "authored" if authored else "plain"]
	var made: Array = CANON.synthetic_ship(world, 192, true, authored, faction)
	var fx = made[0]
	var s = made[1]
	var L: float = s.hull.L
	_ok(PROXY.wants(s.hull.tri_count), "%s: the %d triangle hull is dense enough for the stand-in" % [tag, s.hull.tri_count])
	var ents: Array = CANON.ents(fx, s)
	_ok(ents.size() > 4, "%s: %d wound marks" % [tag, ents.size()])

	# the wound rebuild: stand-in off, on (lane slices), on (serial), then on again from the session's stand-in
	var canon := {}
	var pieces := {}
	var removed := 0
	PROXY.clear_session()
	var built := PROXY.builds
	for mode in ["off", "on", "serial"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.serial = mode == "serial"
		PROXY.lanes_override = 1   # the slices on free lanes (off by default until the PC timing run)
		s._dmg_surface_cache = {}
		var res: Dictionary = await CANON.rebuild(self, fx, s, ents)
		canon[mode] = CANON.wound_canon(res, L)
		if mode == "off":
			removed = int(canon[mode]["surf0"]["tris"])
		if mode != "serial":
			var cut: Array = await CANON.death_pieces(self, fx, s)
			var job: Dictionary = s.get_meta("cut_job", {})
			_ok(not cut.is_empty() and s.cut_matches_damage(job) and is_same(job["surfs"][0]["arrays"], res["surfs"][0]),
				"%s/%s: death uses the applied wound surface and current damage revision" % [tag, mode])
			if faction == "sunward":
				_ok(not job.get("open_wounds", []).is_empty(), "%s/%s: live wounds reached the cut" % [tag, mode])
			pieces[mode] = CANON.death_canon(cut, L)
			if faction == "glasswrights" and authored and mode == "on":
				_cap_regression(cut, L)
				_late_cancel(s._dmg_job, job)
	_ok(canon["off"].has("inside_lip") and canon["off"].has("skin") and canon["off"].has("inside"),
		"%s: the wound has cut lips, inside and overlay skin to compare" % tag)
	var d: Dictionary = CANON.diff(canon["off"], canon["on"])
	_ok(d.is_empty(), "%s: the wound with the stand-in draws the same triangles as the full mesh pass (%d kept hull faces) %s" % [tag, removed, str(d)])
	d = CANON.diff(canon["on"], canon["serial"])
	_ok(d.is_empty(), "%s: lane slices draw the same as the serial pass %s" % [tag, str(d)])
	PROXY.serial = false
	_ok(PROXY.builds > built, "%s: the stand-in was built for the dense surface" % tag)
	built = PROXY.builds
	d = CANON.diff(canon["off"], CANON.wound_canon(CANON.worker_rebuild(s, ents), L))
	_ok(PROXY.builds == built, "%s: the next rebuild reuses the session's stand-in (built %d, now %d)" % [tag, built, PROXY.builds])
	_ok(d.is_empty(), "%s: the reused stand-in draws the same wound %s" % [tag, str(d)])

	# the death cut: the same pieces, triangle for triangle
	_ok(not (pieces["off"] as Dictionary).is_empty(), "%s: the death cut made pieces (%d piece surfaces)" % [tag, pieces["off"].size()])
	d = CANON.diff(pieces["off"], pieces["on"])
	_ok(d.is_empty(), "%s: death pieces with the stand-in are the same triangles %s" % [tag, str(d)])
	PROXY.enabled_override = -1
	fx.queue_free()
	await process_frame
