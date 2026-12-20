extends SceneTree

# Issue 4171 (Wave 4 phases 5C and 5D): what a played battle does with the work a frame can put off.
#   callbacks   cosmetic cards share about 2 ms a step, oldest first, and every contact callback still lands on its step
#   beams       moved beam particles go up as joined slot ranges, and never into a slot a later shot took
#   flipbooks   a batch draws only its living instances, in the order they were born
#   scrap       the split never waits for the scrap worker: a stuck or unstarted paint falls back to the hull's spare
#   cuts        no speculative cut starts while a hull breach rebuilds or a volley is in flight
#   ledger      power-down, scrap, wound installs and wreck pieces share one main-thread budget
#   teardown    the next battle on the same stage inherits none of it
# The pacing is off on a manual clock, so these set fx.pace themselves.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const DT := 1.0 / 60.0
const WAIT_MS := 20000

var failures := 0
var world: Node3D
var cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "combat_pacing_4171_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("ok: " if ok else "FAIL: ") + what)
	if not ok:
		failures += 1


func _fx(paced: bool, seed_v := 4171) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": seed_v, "director": true})
	fx.pace = 1 if paced else 0
	return fx


func _ship(fx: FX, id: String, faction: String, at: Vector3):
	var body := Node3D.new()
	world.add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 3.5, 5.5)
	box.subdivide_width = 8
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.5, 0.6, 0.7)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, paint)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "cut_on_arrival": false, "shielded": false})
	return fx.ship(id)


func _burn(us: int) -> void:
	var until := Time.get_ticks_usec() + us
	while Time.get_ticks_usec() < until:
		pass


func _wait_for(tid: int) -> bool:
	var deadline := Time.get_ticks_msec() + WAIT_MS
	while tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true


# ---------------------------------------------------------------- 5C: callbacks

func _callbacks() -> void:
	var fx := _fx(true)
	var ran: Array = []
	var firm := [0]
	var due: float = fx.now + DT * 0.5
	for i in 6:
		fx.later_soft(due, func l_soft() -> void:
			ran.append(i)
			_burn(1200))
	for i in 3:
		fx.later(due, func l_contact() -> void: firm[0] += 1)
	var rng_state: int = fx.rng.state
	fx.step(DT)
	_check(firm[0] == 3, "every contact callback runs on the step it is due (%d of 3)" % firm[0])
	_check(ran.size() >= 1 and ran.size() <= 2 and ran.size() + fx._soft_due.size() == 6,
		"cosmetic callbacks stop at the 2 ms budget and the rest wait (%d ran, %d wait)" % [ran.size(), fx._soft_due.size()])
	var steps := 1
	while not fx._soft_due.is_empty() and steps < 12:
		var before := ran.size()
		fx.step(DT)
		steps += 1
		if ran.size() == before:
			break
	_check(ran == [0, 1, 2, 3, 4, 5] and steps <= 6, "the rest follow in order, at least one a step (%s in %d steps)" % [ran, steps])
	_check(fx.rng.state == rng_state, "waiting draws no random number")

	# the flash of a hit is booked on its frame with the soft lane full; its venting gas waits behind
	fx._soft_spent = FX.SOFT_BUDGET_US
	var pics = fx.pictures()
	var live: int = pics.live
	WEAP._burst(fx, Vector3.ZERO, Vector3.UP, fx.now, 4.0, "flash", 0.3, Color.WHITE, 4.2, 20.0)
	_check(pics.live + _flips(fx) == live + 1 and fx._soft_due.is_empty(), "a booked flash never waits")
	WEAP._burst(fx, Vector3.ZERO, Vector3.UP, fx.now, 4.0, "cool", 0.5, Color.WHITE, 0.5)
	_check(fx._soft_due.size() == 1, "cooling gas waits for frame time")
	fx.step(DT)
	_check(fx._soft_due.is_empty() and pics.live + _flips(fx) == live + 2, "and joins its own animation on the next step")

	# with pacing off (captures, checks) the same calls run at once, in order
	var still := _fx(false)
	var order: Array = []
	for i in 4:
		still.later_soft(still.now + DT * 0.5, func l_now() -> void:
			order.append(i)
			_burn(900))
	still.step(DT)
	_check(order == [0, 1, 2, 3] and still._soft_due.is_empty(), "off the live clock nothing waits")
	_drop(still)
	_drop(fx)


func _flips(fx: FX) -> int:
	var n := 0
	for batch in fx.flip_batches.values():
		n += batch.live(fx.now)
	return n


# The same volleys with pacing on and off leave the random stream in the same place after every step.
func _random_parity() -> void:
	var states: Array = []
	for paced in [false, true]:
		var fx := _fx(paced)
		_ship(fx, "A", "sunward", Vector3(-30, 0, 0))
		_ship(fx, "B", "meridian", Vector3(30, 0, 0))
		var hit := {"hull": 5, "shield": 0, "section": "mid"}
		var row: Array = []
		for i in 100:
			if i % 25 == 0:
				var shot: Array = [["battery", "battery"], ["lance", "lance"], ["battery", "ion"], ["torp", "torp"]][i / 25]
				fx.volley("A", shot[0], "B", {"weapon_id": shot[1], "shots": [true, true], "hits": [hit, hit]})
			fx.step(DT)
			row.append(fx.rng.state)
		states.append(row)
		_drop(fx)
	_check(states[0] == states[1], "60 Hz volleys draw the same random numbers with pacing on and off")


# ---------------------------------------------------------------- 5C: particle pool and flipbooks

func _pool() -> void:
	var holder := Node3D.new()
	world.add_child(holder)
	var quad := [PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]), PackedVector3Array(), PackedInt32Array([0, 1, 2])]
	var pool := POOLS.Pool.new(8, StandardMaterial3D.new(), holder, "pacing_pool", quad)
	var packet := PackedFloat32Array()
	packet.resize(POOLS.STRIDE)
	var beam := {"from": Vector3.ZERO, "dir": Vector3.RIGHT, "particles": []}
	for i in 5:
		pool.emit(packet.duplicate())
		pool.bind_beam(beam, "ribbon")
	pool.flush()
	_check(pool.uploads == 1, "five new particles go up as one region (%d)" % pool.uploads)
	var parts: Array = beam["particles"]
	for i in [3, 0, 1]:
		pool.move_beam(parts[i], Vector3(1, 2, 3), Vector3.RIGHT, 9.0)
	_check(pool.uploads == 1, "moving a beam sends nothing by itself")
	pool.flush()
	_check(pool.uploads == 3, "three moved slots, two of them neighbours, go up as two regions (%d)" % (pool.uploads - 1))
	for part in parts:
		pool.move_beam(part, Vector3(4, 5, 6), Vector3.RIGHT, 7.0)
	pool.flush()
	_check(pool.uploads == 4 and pool._moved.is_empty(), "five neighbours go up as one region")
	for i in 3:
		pool.emit(packet.duplicate())   # slots 5, 6 and 7: the pool wraps and sends them
	# queue a move, then let later shots take the first two slots before the flush
	for part in parts:
		pool.move_beam(part, Vector3(7, 8, 9), Vector3.RIGHT, 5.0)
	for i in 2:
		pool.emit(packet.duplicate())   # slots 0 and 1 again
	var before: int = pool.uploads
	pool.flush()
	_check(pool.uploads == before + 2, "the new particles and the three slots the beam still owns (%d regions)" % (pool.uploads - before))
	var at: Vector3 = Vector3(parts[0]["data"][4], parts[0]["data"][5], parts[0]["data"][6])
	pool.move_beam(parts[0], Vector3.ONE, Vector3.RIGHT, 5.0)
	_check(pool._moved.is_empty() and at != Vector3.ONE and Vector3(parts[0]["data"][4], parts[0]["data"][5], parts[0]["data"][6]) == at,
		"a beam cannot move a slot a later shot took")
	holder.free()


func _flipbooks() -> void:
	var fx := _fx(true)
	var batch = WEAP._flip_batch(fx, "impact")
	_check(batch != null and batch.ok, "the impact flipbook batches")
	if batch == null:
		_drop(fx)
		return
	var lives := [0.2, 1.0, 0.2, 1.0, 1.0]
	for i in lives.size():
		batch.emit(Vector3(i, 0, 0), 0.0, lives[i], 2.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
	_check(batch.mm.visible_instance_count == 5 and batch.node.visible, "five living instances are drawn, not the batch's capacity")
	batch.flush(0.5)
	var order: Array = []
	for i in batch.slots.count:
		order.append(int(batch.slots.rows[i * 20 + 3]))
	_check(order == [1, 3, 4] and batch.mm.visible_instance_count == 3, "the living close up in birth order (%s)" % [order])
	batch.flush(2.0)
	_check(batch.mm.visible_instance_count == 0 and not batch.node.visible, "an idle batch costs no draw call")
	for i in batch.cap + 3:
		batch.emit(Vector3(i, 0, 0), 3.0, 1.0, 2.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
	batch.flush(3.1)
	_check(batch.slots.count == batch.cap and int(batch.slots.rows[3]) == 3, "a full batch drops its oldest")
	_drop(fx)


# ---------------------------------------------------------------- 5D: scrap

func _scrap() -> void:
	var fx := _fx(true)
	var ship = _ship(fx, "SW", "sunward", Vector3.ZERO)
	var key := PILOT.death_key(ship)
	_check(key == PILOT.SUNWARD, "the fixture throws the Sunward scrap")
	var calls := 0
	while not PILOT.warm_scrap(fx, ship) and calls < 64:
		calls += 1
	var spare := PILOT.spare_scrap(fx, ship, key)
	_check(not spare.is_empty() and calls >= 1 and calls <= PILOT._scrap_specs(key).size(),
		"the load cover reads the scrap one mesh at a time and paints one spare (%d steps)" % calls)

	fx.manual = false
	# a worker that never finishes
	var gate := Semaphore.new()
	var work := PILOT.ScrapWork.new()
	var tid := WorkerThreadPool.add_task(func() -> void: gate.wait(), true)
	fx.register_scrap_task(tid, work)
	ship.set_meta("pilot_scrap_paint", {"rows": {}, "first": {}, "worker": work, "worker_tid": tid, "worker_idx": 0})
	var t0 := Time.get_ticks_usec()
	var prep := PILOT._consume_scrap(fx, ship, PILOT._scrap_specs(key), key)
	var took := Time.get_ticks_usec() - t0
	_check(not WorkerThreadPool.is_task_completed(tid) and work.cancelled and fx._scrap_tasks.is_empty(),
		"the split leaves a late worker running and lets it go (%d us)" % took)
	_check(took < 100000, "without waiting for it (%d us)" % took)
	_check(is_same(prep["first"], spare) and (prep["rows"] as Dictionary).is_empty(), "and throws the hull's spare piece")
	gate.post()

	# a paint that never started: no worker job is built or run on the split frame
	ship.set_meta("pilot_scrap_paint", {"rows": {}, "first": {}, "interior_source": null, "load_idx": 0})
	prep = PILOT._consume_scrap(fx, ship, PILOT._scrap_specs(key), key)
	_check(not prep.has("worker") and not prep.has("load_idx") and (prep["rows"] as Dictionary).is_empty() and is_same(prep["first"], spare),
		"an unstarted paint is not run on the split frame")
	var a := PILOT._mount_scrap(prep["first"])
	var b := PILOT._mount_scrap(prep["first"])
	_check(a != b and a.mesh == b.mesh and a.mesh != null, "the spare is mounted as often as it is needed")
	a.free()
	b.free()

	# a worker that did finish is collected and its pieces are the hull's own paint
	PILOT.prepare_scrap_async(fx, ship, key, Time.get_ticks_usec() + 5000000)
	var started: Dictionary = ship.get_meta("pilot_scrap_paint") if ship.has_meta("pilot_scrap_paint") else {}
	_check(started.has("worker_tid") and await _wait_for(int(started["worker_tid"])), "the scrap worker finishes")
	prep = PILOT._consume_scrap(fx, ship, PILOT._scrap_specs(key), key)
	_check((prep["rows"] as Dictionary).size() >= 1 and not is_same(prep["first"], spare) and fx._scrap_tasks.is_empty(),
		"a finished worker's pieces are used (%d rows)" % (prep["rows"] as Dictionary).size())
	fx.manual = true
	FX.drain_retired()
	_drop(fx)


# ---------------------------------------------------------------- 5D: cuts, wounds and the shared budget

func _cuts() -> void:
	var fx := _fx(true)
	var a = _ship(fx, "A", "hullbreakers", Vector3(-20, 0, 0))
	var b = _ship(fx, "B", "meridian", Vector3(20, 0, 0))
	_check(not fx.hold_speculative_cut(), "a quiet battle may cut ahead")
	a.add_mark(fx, "macro", 1, Vector3(0, 1.75, 0), Vector3.UP, Vector3.DOWN)
	_check(a.damage_pending() and fx.hold_speculative_cut(), "a hull breach on a worker holds speculative cuts")
	fx._first_cut("B", b)
	_check(not b.has_meta("cut_task") and fx._later.size() >= 1, "the first cut of another ship waits and asks again")
	DEATH.precompute(fx, b)
	_check(b.has_meta("cut_task"), "a cut a death asks for itself never waits")
	_check(await _wait_for(int(b.get_meta("cut_task")) if b.has_meta("cut_task") else -1) and await _wait_for(a._dmg_task), "the workers finish")
	for i in 12:
		fx.step(DT)
		if not a.damage_pending():
			break
	_check(not a.damage_pending() and not fx.hold_speculative_cut(), "the hold ends with the rebuild")

	# the wound materials outlive the rebuild
	var kept: Array = []
	for n in a._hole_nodes:
		kept.append((n as MeshInstance3D).material_override)
	a.add_mark(fx, "macro", 1, Vector3(5, 1.75, 0), Vector3.UP, Vector3.DOWN)
	_check(await _wait_for(a._dmg_task), "a second wound rebuilds")
	for i in 12:
		fx.step(DT)
		if not a.damage_pending():
			break
	var again: Array = []
	for n in a._hole_nodes:
		again.append((n as MeshInstance3D).material_override)
	_check(not kept.is_empty() and kept == again, "a rebuild reuses the ship's wound materials (%d)" % kept.size())

	# a volley in flight holds them for as long as it flies, however long the guns keep going
	var hit := {"hull": 5, "shield": 0, "section": "mid"}
	var shot := {"weapon_id": "battery", "shots": [true], "hits": [hit]}
	fx.volley("B", "battery", "A", shot)
	_check(fx._volleys_until > fx.now and fx.hold_speculative_cut(), "a volley in flight holds speculative cuts")
	var held := true
	var from: float = fx.now
	while fx.now < from + 12.0:
		fx.now = fx._volleys_until - 0.01   # the next volley leaves before this one has played out
		held = held and fx.hold_speculative_cut()
		fx.volley("B", "battery", "A", shot)
		held = held and fx.hold_speculative_cut()
	_check(held, "twelve seconds of unbroken fire never lets one start")
	# quiet guns, then a volley, with nobody asking in between: an old hold must not shorten the new one
	fx.now = fx._volleys_until + 30.0
	fx.volley("B", "battery", "A", shot)
	_check(fx.hold_speculative_cut(), "a volley after a quiet spell holds them from its first moment")
	fx.now = fx._volleys_until - 0.01
	_check(fx.hold_speculative_cut(), "to its last")
	fx.now = fx._volleys_until
	_check(not fx.hold_speculative_cut(), "and quiet guns hold nothing")
	_check(FX.spec_cut_limit() >= 1, "at least one lane is left for them")

	# the comparison switch covers the hold as well, on the live clock
	var env: String = FX._pace_env
	fx._volleys_until = fx.now + 100.0
	fx.manual = false
	fx.pace = -1
	FX._pace_env = "1"
	_check(fx.paced() and fx.hold_speculative_cut(), "VS_FX_PACE=1 holds on the live clock")
	FX._pace_env = "0"
	_check(not fx.paced() and not fx.hold_speculative_cut(), "VS_FX_PACE=0 holds nothing")
	FX._pace_env = env
	fx.manual = true
	fx.pace = 0
	_check(not fx.hold_speculative_cut(), "a capture on the manual clock is never held")
	_drop(fx)


func _ledger() -> void:
	var fx := _fx(true)
	fx.step(DT)
	_check(DEATH._power_left(fx) <= DEATH.POWER_BUDGET and DEATH._power_left(fx) > 0, "a fresh step has power-down time")
	DEATH._power_spend(fx, 1500)
	_check(fx.work_left() <= FX.LIVE_WORK_BUDGET - 1500, "power-down time comes out of the shared budget")
	fx.work_done(FX.LIVE_WORK_BUDGET)
	_check(fx.work_left() <= 0 and DEATH._power_left(fx) <= 0, "work done elsewhere closes the power-down for the step")
	# wreck pieces asked for at the split are inside it as well: one piece, not all of them
	var deadlines: Array = []
	for paced in [1, 0]:
		fx.pace = paced
		var ship = _ship(fx, "cut%d" % paced, "hullbreakers", Vector3(paced * 40, 0, 0))
		DEATH.precompute(fx, ship)
		_check(await _wait_for(int(ship.get_meta("cut_task", -1))) and DEATH.finish_precompute(fx, ship), "the cut is ready")
		var job: Dictionary = ship.get_meta("cut_job") if ship.has_meta("cut_job") else {}
		fx._piece_builds.clear()
		fx.work_done(FX.LIVE_WORK_BUDGET)
		fx.finish_death_pieces_now(ship, job)
		deadlines.append([bool(job.get("built", false)), (job.get("meshes", []) as Array).size(), (job.get("out", []) as Array).size()])
	_check(not deadlines[0][0] and deadlines[0][1] < deadlines[0][2], "a spent frame does not build every wreck piece at the split (%s)" % [deadlines[0]])
	_check(deadlines[1][0], "off the live clock they all finish there (%s)" % [deadlines[1]])
	fx.pace = 1
	# two ships whose split falls on one step open on two
	var one = fx.ship("cut1")
	var two = fx.ship("cut0")
	fx.step(DT)
	_check(fx.take_split_turn(one, fx.now + 1.0) and not fx.take_split_turn(two, fx.now + 1.0), "two splits take two steps")
	_check(fx.take_split_turn(two, fx.now), "a split at its deadline never waits")
	_drop(fx)


# A dying hull's uniforms hold what the clock says, and the ones that stopped moving are left alone.
func _dying() -> void:
	var fx := _fx(false)
	var ship = _ship(fx, "D", "hullbreakers", Vector3.ZERO)
	fx.death("D", "big", {"contact": Vector3(3, 1.75, 0)})
	var ok := true
	var seen := 0
	for i in 30:
		fx.step(DT)
		if ship.has_meta("death_hidden") or not ship.has_meta("death_start"):
			break
		var age: float = fx.now - float(ship.get_meta("death_start"))
		var mats: Array = ship.get_meta("death_power", [])
		for m: ShaderMaterial in mats:
			seen += 1
			ok = ok and is_equal_approx(float(m.get_shader_parameter("death_age")), age if ship.death_big else 1.0)
		if not mats.is_empty() and ship.death_big and float(ship.get_meta("death_blackout_at", -1.0)) < 0.0:
			ok = ok and is_equal_approx(float(mats[0].get_shader_parameter("fx_power")), 1.0 - smoothstep(0.0, 0.18, age))
	_check(ok and seen > 0, "the dying hull's lights and strain clock follow the effect clock (%d reads)" % seen)
	_drop(fx)


func _teardown() -> void:
	var fx := _fx(true)
	var ship = _ship(fx, "T", "sunward", Vector3.ZERO)
	while not PILOT.warm_scrap(fx, ship):
		pass
	fx._soft_spent = FX.SOFT_BUDGET_US
	for i in 5:
		fx.later_soft(fx.now, func l_left() -> void: _burn(10))
	fx._spec_cuts[999999] = true
	fx._volleys_until = fx.now + 9.0
	var pool: POOLS.Pool = fx.pools["spr"]
	var packet := PackedFloat32Array()
	packet.resize(POOLS.STRIDE)
	pool.emit(packet)
	pool._moved[0] = {"slot": 0, "serial": pool.emitted - 1, "data": packet}
	_check(fx._soft_due.size() == 5 and fx.dstate.has("pilot_spare_scrap"), "a battle leaves with work waiting")
	fx.reset_encounter()
	var spare: Dictionary = fx.dstate.get("pilot_spare_scrap", {})
	_check(fx._soft_due.is_empty() and fx._spec_cuts.is_empty() and fx._volleys_until < fx.now and pool._moved.is_empty() and spare.is_empty(),
		"the next battle on the stage inherits none of it")
	_drop(fx)


func _drop(fx: FX) -> void:
	var bodies: Array = []
	for s in fx.ships.values():
		if is_instance_valid(s.root):
			bodies.append(s.root)
	fx.release(false)
	fx.free()
	for body in bodies:
		if is_instance_valid(body):
			body.free()


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0.0, 95.0, 120.0), Vector3.ZERO)
	cam.current = true
	_callbacks()
	_random_parity()
	_pool()
	_flipbooks()
	await _scrap()
	await _cuts()
	await _ledger()
	_dying()
	_teardown()
	world.queue_free()
	await process_frame
	FX.drain_retired()
	_check(FX.retired_count() == 0, "no retired job is left")
	STATIC_CACHES.clear_all()
	print("combat_pacing_4171_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
