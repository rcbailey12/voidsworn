extends SceneTree
# Issue 4961 (PT10 G6-4): a worker with cut lanes to spare runs the scorch halo in slices beside the rest of the wound's
# surface. The wound stays the same to the byte.
#   1. The join on its own: an earlier surface's skin, the slices in order, then the skin the rest added.
#   2. Each faction, on a hull of two surfaces: one thread (main's pass), no lane to spare, and the lanes give the same bytes for
#      a wound with holes, marks and an overlapping halo, for halos no triangle moves under (_surface leaves early), and for
#      halos on the skin that move nothing (it leaves late). In every list the halo stands ahead of the moved skin.
#   3. The same with a halo too small to slice, with VS_LOSSLESS_PERF6 off, with VS_DESTRUCT_LANES on, with kept overlay
#      copies thrown out all the time, and in a live fight whose every worker slot is taken.
#   4. A wound stopped part way gives nothing, or all of it, and hands every lane back.
#   5. The whole pool on wounds at once, each with lanes no thread is free to serve, finishes: the same bytes from all.
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_4_parallel_still_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := DEATH.BREACH
const PROXY := DEATH.PROXY
const GATE := DEATH.UPLOAD_GATE
const FLEETS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const POOL := "threading/worker_pool/max_threads"
const ALL_LANES := 1 << 20
const JOIN_MS := 60000


# Says stop from the looks-th time it is asked.
class LateStop extends HULL.GeometryCancel:
	var looks := 0

	func stopped() -> bool:
		_mutex.lock()
		looks -= 1
		var answer := looks < 0
		_mutex.unlock()
		return answer


var failures := 0
var opened := 0   # factions whose wound has an inside
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "pt10_g6_4_parallel_still_check", 280.0)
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
	var saved: int = ProjectSettings.get_setting(POOL, -1)
	var threads := saved if saved > 0 else OS.get_processor_count()
	ProjectSettings.set_setting(POOL, 512)   # lanes to reserve on any machine, however few threads there are to serve them
	_join()
	var mesh := CANON.dense_mesh(160)
	DEATH.take_cut_helper_work()
	for faction: String in FLEETS:
		await _faction(faction, mesh)
	_check(opened >= 4, "most factions' wounds are open holes (%d of 6)" % opened)
	var helped := int(DEATH.take_cut_helper_work().get("wound halo", 0))
	_check(helped > 0 or threads < 3, "helper lanes took part (%d items, %d threads)" % [helped, threads])
	await _corners(mesh, threads)
	ProjectSettings.set_setting(POOL, saved)
	PROXY.enabled_override = -1
	world.queue_free()
	await process_frame
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	PROXY.clear_session()
	DEATH.clear_static()
	print("PT10_G6_4_PARALLEL_STILL %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


# Run work on a pool worker, where the game's wounds run, and collect the helpers it left.
func _on_worker(work: Callable) -> void:
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(work, false, "4961 check"))
	_reap()


func _reap() -> void:
	var ids: Variant = DEATH.take_cut_helper_ids()
	if ids != null:
		for id: int in ids:
			WorkerThreadPool.wait_for_task_completion(id)


# ---------------------------------------------------------------- 1. the join

static func _skin(xs: Array):
	var pt = BREACH.Part.new()
	for x in xs:
		pt.opos.append(Vector3(x, 0, 0))
		pt.onrm.append(Vector3(0, x, 0))
		pt.ocol.append(Color(0, 0, x))
	return pt


static func _read(pt) -> Array:
	if pt == null:
		return ["none"]
	var out: Array = []
	for i in pt.opos.size():
		out.append([int(pt.opos[i].x), int(pt.onrm[i].y), int(pt.ocol[i].b)])
	return out if pt.onrm.size() == out.size() and pt.ocol.size() == out.size() else ["uneven"]


func _join() -> void:
	var parts: Array = [_skin([1, 2, 8, 9]), _skin([5]), null, null, _skin([4])]
	var halo: Array[Array] = [[_skin([3]), null, _skin([6]), null, _skin([])], [_skin([4, 5]), null, _skin([7]), null, null]]
	BREACH._join_halo(parts, PackedInt32Array([2, 0, 0, 0, 1]), halo)
	var want: Array = [_skin([1, 2, 3, 4, 5, 8, 9]), _skin([5]), _skin([6, 7]), null, _skin([4])]
	_check(parts.map(_read) == want.map(_read), "the join puts the slices in order between the earlier skin and the rest's, and leaves other marks alone")


# ---------------------------------------------------------------- 2. each faction

# Two surfaces, the second the first moved up a little, so the second's skin always joins lists that hold the first's.
func _job(s, marks: Array) -> Dictionary:
	var row: Dictionary = BREACH.gather(s)[0]
	var above := row.duplicate()
	var xf: Transform3D = row["xf"]
	above["xf"] = Transform3D(xf.basis, xf.origin + Vector3(0, 0.07, 0))
	var L: float = s.hull.L
	return {"surfs": [row, above], "ents": marks, "q": L * 2e-4, "cell": L / 16.0, "ovl": L * 0.0006, "hull": s.hull,
		"organic": s.faction == "chorus", "wound_kind": int(s.fac.get("wound_kind", 0)), "mesh_on_worker": false}


# One wound from cold stand-ins, as a ship's first hit makes it.
func _wound(job: Dictionary, how: String) -> Dictionary:
	PROXY.clear_session()
	PROXY.serial = how == "one thread"
	var taken := ALL_LANES if how == "no lane" else 0
	DEATH._lanes_in_use += taken
	var out: Array = [{}]
	_on_worker(func() -> void: out[0] = BREACH.compute(job, {}))
	DEATH._lanes_in_use -= taken
	PROXY.serial = false
	return out[0]


static func _bytes(res: Dictionary) -> PackedByteArray:
	return var_to_bytes([res.get("surfs"), res.get("inside_a"), res.get("skin_a")])


static func _slices(res: Dictionary) -> int:
	return int(res.get("surface_ms", {}).get("halo_slices", 0))


# The wound three ways; returns the lanes' one.
func _same(label: String, job: Dictionary, sliced := true) -> Dictionary:
	var one := _wound(job, "one thread")
	var none := _wound(job, "no lane")
	var lanes := _wound(job, "lanes")
	var want := _bytes(one)
	_check(one.get("skin_a") != null and _bytes(none) == want and _slices(one) == 0 and _slices(none) == 0,
		"%s: with no lane to spare it is the one-thread wound, made in one pass (%d bytes)" % [label, want.size()])
	_check(_bytes(lanes) == want and (_slices(lanes) >= 4 if sliced else _slices(lanes) == 0),
		"%s: and with lanes, in %d slices, the same to the byte" % [label, _slices(lanes)])
	_check(DEATH._lanes_in_use == 0, "%s: every lane is handed back" % label)
	return lanes


# One end of the hull hurt, and a halo over all of it that every other mark lies in.
func _hurt(fx, s) -> Array:
	var marks: Array = CANON.ents(fx, s).filter(func(e) -> bool: return e.c.x < -2.0)
	marks.append(BREACH.surface(Vector3(0, 2.5, 0), Vector3.UP, s.hull.L * 0.45, 7.3))
	return marks


func _faction(faction: String, mesh: ArrayMesh) -> void:
	var place := Node3D.new()
	world.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 0, false, true, faction, null, "P", Vector3.ZERO, mesh)
	var fx = made[0]
	var s = made[1]
	var job := _job(s, _hurt(fx, s))
	var res := _same("%s, %d marks" % [faction, job["ents"].size()], job)
	opened += int(res.get("inside_a") != null)
	_check(not res["surfs"].has(null), "%s: both surfaces are dented or cut" % faction)
	_halo_first(faction, job)

	# Their middles lie far above the hull, so not one patch is a candidate and _surface leaves before it starts.
	var high: Array = [BREACH.surface(Vector3(0, 14, 0), Vector3.UP, 26.0, 1.1), BREACH.surface(Vector3(-3, 13, 0.5), Vector3.UP, 24.0, 2.3, BREACH.S_SCORCH)]
	res = _same(faction + ", halos alone", _job(s, high))
	_check(res["surfs"] == [null, null] and not res["surface_ms"].has("order") and res.get("skin_a") != null,
		"%s: halos alone move no triangle and all of them are drawn" % faction)

	# In the skin, with the faction's own test on the way the hull faces: a few patches are looked at and nothing moves.
	var low: Array = [BREACH.surface(Vector3(0, 2.5, 0), Vector3.UP, 10.8, 3.7), BREACH.surface(Vector3(3, 2.4, 1), Vector3.UP, 7.0, 5.9, BREACH.S_SCORCH)]
	for e in low:
		e.v2 = int(BREACH.wound_of(faction).get("kind", 0))
	res = _same(faction + ", halos on the skin", _job(s, low))
	_check(res["surfs"] == [null, null] and res["surface_ms"].has("tris") and res.get("skin_a") != null,
		"%s: halos on the skin move no triangle either" % faction)
	fx.release(false)
	place.queue_free()
	await process_frame


static func _blank(ents: Array) -> Array:
	return ents.map(func(_e): return BREACH.Part.new())


# The first surface on the lanes, its lists already holding one corner of an earlier one, against the halo pass on its own.
func _halo_first(label: String, job: Dictionary) -> void:
	var ents: Array = job["ents"]
	var q: float = job["q"]
	var sd: Dictionary = job["surfs"][0].duplicate()
	BREACH._prepare_surface(sd, job["cell"])
	var xf: Transform3D = sd["xf"]
	var g := PROXY.gather(sd["stand"], ents, q * 8.0, float(sd.get("stand_slack", 0.0)), BREACH._proxy_marks(ents))
	var halo := _blank(ents)
	BREACH._still_overlays(sd["stand"], g["still"], g["lists"], g["maps"], g["lin"], halo, sd["P"], sd["idx"],
		sd["arrays"][Mesh.ARRAY_NORMAL], xf.basis.inverse().transposed(), job["ovl"], xf)
	var got: Array = ents.map(func(_e): return _skin([77]))
	var prof := {}
	_on_worker(func() -> void: BREACH._surface(sd, ents, got, {}, q, job["cell"], job["ovl"], q * 8.0, null, prof))
	var right := true
	var both := 0   # marks with a halo and moved skin: the only ones whose order can go wrong
	for i in ents.size():
		var n: int = halo[i].opos.size()
		right = right and got[i].opos[0].x == 77.0 and got[i].opos.slice(1, n + 1) == halo[i].opos \
			and got[i].onrm.slice(1, n + 1) == halo[i].onrm and got[i].ocol.slice(1, n + 1) == halo[i].ocol
		both += int(n > 0 and got[i].opos.size() > n + 1)
	_check(right and both > 0 and int(prof.get("halo_slices", 0)) >= 2,
		"%s: each list holds the earlier surface, the halo, then the moved skin (%d marks have both)" % [label, both])


# ---------------------------------------------------------------- 3 to 5. the corners

func _corners(mesh: ArrayMesh, threads: int) -> void:
	var place := Node3D.new()
	world.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 0, false, true, "sunward", null, "P", Vector3.ZERO, mesh)
	var fx = made[0]
	var s = made[1]
	var job := _job(s, _hurt(fx, s))
	_same("a halo too small to slice", _job(s, [BREACH.surface(Vector3(0, 0, 4), Vector3.BACK, 0.5, 0.3)]), false)
	BREACH.perf6 = false
	_same("the older paths", job)
	BREACH.perf6 = true
	PROXY.soup_cap = 3000
	_same("no room to keep overlay copies", job)
	PROXY.soup_cap = PROXY.SOUP_MAX
	var want := _bytes(_wound(job, "one thread"))

	# A hull dense enough, and a crater wide enough, for the rest to be cut in slices too (32768 triangles or more a surface).
	var wide = BREACH.crater(Vector3(-7, 2.4, 0), Vector3.UP, 6.0, 0.5, 17.7)
	wide.tess = 0.0
	var big = CANON.synthetic_ship(place, 0, false, true, "sunward", fx, "Q", Vector3(80, 0, 0), CANON.dense_mesh(264))[1]
	var dense := _job(big, [wide, BREACH.surface(Vector3(0, 2.5, 0), Vector3.UP, 10.8, 7.3)])
	PROXY.lanes_override = 1
	var turns := _wound(dense, "no lane")
	var nested := _wound(dense, "lanes")
	PROXY.lanes_override = -1
	var chunks := int(nested.get("surface_ms", {}).get("slices", 0))
	_check(_bytes(nested) == _bytes(turns) and _slices(turns) == 0 and _slices(nested) >= 4 and chunks >= 4,
		"with VS_DESTRUCT_LANES the rest's own %d slices nest in the batch with %d of the halo's" % [chunks, _slices(nested)])

	DEATH.take_cut_helper_work()
	GATE.refill(4961)
	GATE._cpu_active = GATE.held_limit()
	var busy := _wound(job, "lanes")
	GATE._cpu_active = 0
	GATE.open(4961)
	_check(_bytes(busy) == want and _slices(busy) >= 4 and not DEATH.take_cut_helper_work().has("wound halo"),
		"in a live fight with every worker slot taken no helper joins, and the wound makes itself")

	var short := 0
	var clean := true
	for looks: int in [1, 4, 9, 16, 30, 60, 5000]:
		PROXY.clear_session()
		var stop := LateStop.new()
		stop.looks = looks
		var out: Array = [{}]
		_on_worker(func() -> void: out[0] = BREACH.compute(job, {}, stop))
		short += int(out[0].is_empty())
		clean = clean and (out[0].is_empty() or _bytes(out[0]) == want) and DEATH._lanes_in_use == 0
	_check(clean and short > 0 and short < 7, "a stopped wound gives nothing, one that is not gives all (%d of 7 stopped)" % short)

	_crowd(job, threads)
	fx.release(false)
	place.queue_free()
	await process_frame


static func _one_surface(job: Dictionary, sd: Dictionary, prof: Dictionary) -> PackedByteArray:
	var parts := _blank(job["ents"])
	var q: float = job["q"]
	var arrays: Variant = BREACH._surface(sd.duplicate(), job["ents"], parts, {}, q, job["cell"], job["ovl"], q * 8.0, null, prof)
	return var_to_bytes([arrays, parts.map(func(pt) -> Array: return [pt.pos, pt.nrm, pt.col, pt.opos, pt.onrm, pt.ocol, pt.cup_f, pt.cup_o])])


# Twice as many wounds as threads. The first ones wait until they hold the whole pool, so their helpers find no thread.
func _crowd(job: Dictionary, threads: int) -> void:
	PROXY.clear_session()
	var sd: Dictionary = job["surfs"][0].duplicate()
	BREACH._prepare_surface(sd, job["cell"])
	PROXY.serial = true
	var want := _one_surface(job, sd, {})
	PROXY.serial = false
	var arrived := Semaphore.new()
	var go := Semaphore.new()
	var got: Array = []
	got.resize(threads * 2)
	var profs: Array = got.map(func(_v) -> Dictionary: return {})
	var tasks: Array[int] = []
	for i in threads * 2:
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			if i < threads:
				arrived.post()
				go.wait()
			got[i] = _one_surface(job, sd, profs[i])
		, true, "4961 crowd"))
	var held := 0
	var until := Time.get_ticks_msec() + 10000
	while held < threads and Time.get_ticks_msec() < until:
		if arrived.try_wait():
			held += 1
		else:
			OS.delay_msec(1)
	for i in threads:
		go.post()
	until = Time.get_ticks_msec() + JOIN_MS
	for tid in tasks:
		while not WorkerThreadPool.is_task_completed(tid):
			if Time.get_ticks_msec() >= until:
				_check(false, "%d wounds on %d threads all finish" % [tasks.size(), threads])
				return
			OS.delay_msec(1)
		WorkerThreadPool.wait_for_task_completion(tid)
	_reap()
	var sliced := profs.filter(func(prof: Dictionary) -> bool: return int(prof.get("halo_slices", 0)) >= 2).size()
	_check(held == threads and sliced >= threads and got.all(func(b) -> bool: return b == want) and DEATH._lanes_in_use == 0,
		"%d wounds at once hold all %d threads and all finish, %d in slices, the same to the byte" % [tasks.size(), threads, sliced])
