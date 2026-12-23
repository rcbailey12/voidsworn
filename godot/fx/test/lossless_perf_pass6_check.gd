extends "res://fx/test/lossless_perf_pass5_check.gd"
# Issue 4326: peak combat costs less CPU and draws the same battle. The pass 4 fleets play one seeded fight once more, one
# set up under VS_LOSSLESS_PERF6=0 (the older paths) and one with the default: beams, shells, torpedoes, wounds, vents, gas
# and three kills. After every step everything the renderer takes from them is compared, with every light's whole state,
# every uniform of every card, the queue of later events and, along the way, every triangle of the hulls and wrecks.
# Then the worker's part on its own (a wound and a death cut in each faction's hull, old code against new, to the byte),
# the small parts (the event queue, the light ranks, the key ships, a material's first uniforms), and the dying hull's cut
# that no longer waits behind living ships' (the bench's x014 stayed whole because its cut came too late), and a cut given
# up in the line, whose task must still find its turn (issue 4335: an exported game crashed there).
# Last the timings, old and new in turn while worker threads rebuild wounds beside them, as they do in the bench: printed,
# never judged. Every wait goes by the clock and lets frames pass, so a pool of 2 or 4 threads is never blocked.

const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const SWITCH6 := "VS_LOSSLESS_PERF6"
const FIGHT6 := 132
const DT6 := 1.0 / 32.0   # the bench's step: long enough for the big hulls to break up
const KILLS := {36: "sunward0", 48: "chorus2", 57: "meridian2"}
const WOUNDS := {12: "eclipse2", 21: "glasswrights0", 30: "chorus2", 39: "sunward2", 75: "hullbreakers2", 93: "eclipse0"}
const TIMED := 72        # steps a side
const TIMED_BLOCK := 12
const BUCKETS := ["later", "weap_death", "ships", "lights", "smoke"]
const LAYERS_PLAYED := ["L:l_surface_impact", "L:l_beam_plate", "L:l_penetration_vent", "L:l_wgas"]
const WALL_CLOCK: Array[StringName] = [&"_prep_pilot_scrap", &"collect_death_cut", &"_poll_dying_cut"]
const WAIT_MS := 30_000

var uniform_names := {}   # Shader -> the names of its uniforms
var most := {"lights": 0, "transit": 0, "passes": 0, "beams": 0, "fires": 0, "later": 0, "bodies": 0}   # the fight's peaks


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	cam.position = Vector3(0, 90, 110)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	_check(BREACH.perf6 and DEATH.PLAN.perf6, "the worker's part is on by default")
	DEATH.session_cut_off = true   # neither side may take the other's cut
	var old := _side("0", 4326)
	var new := _side("", 4326)
	_check(not old.fx.perf6 and new.fx.perf6, "VS_LOSSLESS_PERF6=0 takes the older paths, the default the new ones")
	_check_queue(old.fx, new.fx)
	_check_ranks(new.fx)
	_check_first_uniforms(old.fx, new.fx)
	await _check_fight6(old, new)
	_check_keys(new.fx)
	_check_dark_shadow(new.fx)
	for side: Fleet in [old, new]:
		side.fx.release(false)
		side.place.queue_free()
	await process_frame
	await _check_workers()
	await _check_dying_cut()
	await _check_lance_recut()
	await _check_turns_held()
	await _time_fight()
	_worker_paths(true)
	DEATH.session_cut_off = false
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(HULL.late_shader_count() == 0, "no shader is made late %s" % [HULL.late_shader_names()])
	_check(renderer_log.null_materials == 0, "the renderer met no freed material in the whole check (%d)" % renderer_log.null_materials)
	OS.remove_logger(renderer_log)
	print("LOSSLESS_PERF_PASS6 failures=%d" % failures)
	quit(1 if failures else 0)


func _effects(flag: String, seed: int, place: Node3D) -> Node3D:
	if flag.is_empty():
		OS.unset_environment(SWITCH6)
	else:
		OS.set_environment(SWITCH6, flag)
	var fx := super._effects("", seed, place)
	OS.unset_environment(SWITCH6)
	return fx


# The worker's code reads one switch for the whole game, so it changes only while no worker runs.
func _worker_paths(new: bool) -> void:
	BREACH.perf6 = new
	DEATH.PLAN.perf6 = new


func _awhile(what: String, ready: Callable, limit := WAIT_MS) -> bool:
	var from := Time.get_ticks_msec()
	while not ready.call():
		if Time.get_ticks_msec() - from >= limit:
			_check(false, "%s within %d ms" % [what, limit])
			return false
		await process_frame
	return true


func _idle(fx) -> bool:
	for tid in fx._death_cut_tasks:
		if not WorkerThreadPool.is_task_completed(tid):
			return false
	for job in fx._shield_jobs.values():
		if not WorkerThreadPool.is_task_completed(job["task"]):
			return false
	for tid in fx._scrap_tasks:
		if not WorkerThreadPool.is_task_completed(tid):
			return false
	for ship in fx.ships.values():
		if int(ship._dmg_task) >= 0 and not WorkerThreadPool.is_task_completed(ship._dmg_task):
			return false
	return true


# As _settle, with frames going by instead of a sleep.
func _settled(fx) -> void:
	await _awhile("the fight's workers done", _idle.bind(fx))
	for pass_i in 64:
		if fx._damage_ready.is_empty() and fx._piece_builds.is_empty() and fx._surface_warm.is_empty():
			return
		fx._step_mesh_work(Time.get_ticks_usec() + 1_000_000)


# ---------------------------------------------------------------- the fight, in step

func _orders(side: Fleet, step: int, shot: int) -> void:
	_move(side, (step + 1) * DT6)
	if step % 9 == 0:
		for k in 3:
			_volley(side, shot + k)
	if WOUNDS.has(step) and not side.fx.ship(WOUNDS[step]).dead:
		_hurt(side, WOUNDS[step], 3.0 - step % 5)
	if KILLS.has(step):
		var id: String = KILLS[step]
		side.fx.death(id, "blast")
		side.fx.anchor_wreck(id, side.fx.ship(id).root.global_position, 8.0)


func _check_fight6(old: Fleet, new: Fleet) -> void:
	var first := {}
	var spent := {}
	var geometry := 0
	old.fx.prof_take()
	new.fx.prof_take()
	HULL.reset_late()
	paused = true   # the engine moves no loose plate while one side waits for its workers
	for step in FIGHT6:
		for side: Fleet in ([old, new] if step % 2 == 0 else [new, old]):
			_worker_paths(side.fx.perf6)
			_orders(side, step, step / 9 * 3)
			await _settled(side.fx)
			side.fx.step(DT6)
			await _settled(side.fx)
		_add_up(spent, new.fx.prof_take())
		for frame in 2:   # what either side freed this step is gone for both
			await process_frame
		var a := _state6(old, step)
		var b := _state6(new, step)
		geometry += int(a.has("triangles"))
		for key in a:
			if not first.has(key) and a[key] != b[key]:
				first[key] = step
		most["lights"] = maxi(most["lights"], new.fx._lpool.filter(func(light): return light.visible).size())
		most["transit"] = maxi(most["transit"], new.fx._tpool.filter(func(light): return light.visible).size())
		most["passes"] = maxi(most["passes"], new.fx._lit_hulls.size())
		most["beams"] = maxi(most["beams"], (new.fx.dstate.get("beam_poses", []) as Array).size())
		most["later"] = maxi(most["later"], new.fx._later.size())
		for wreck in new.fx.dstate.get("wrecks", []):
			most["fires"] = maxi(most["fires"], wreck["fires"].size())
	paused = false
	_check(first.is_empty(), "%d steps of a 24-ship fight match in clock, rng, pools, buffers, lights, cards, uniforms, queue, hulls, wrecks and beams (first differences %s)"
		% [FIGHT6, first])
	_check(geometry > 5, "and in every triangle of every hull, plate and wreck, looked at %d times" % geometry)
	_check(LAYERS_PLAYED.all(func(key): return spent.has(key)), "the fight plays surface impacts, beam plates, vents and weapon gas %s"
		% [LAYERS_PLAYED.filter(func(key): return not spent.has(key))])
	_check(most["later"] > 50 and most["lights"] > 8 and most.values().min() > 0,
		"with lights, shots and beams that light the hulls they pass, wreck fires, loose bodies and queued events in it %s" % most)
	for id: String in KILLS.values():
		_check(new.fx.wreck_pieces(id) > 1 and new.fx.wreck_pieces(id) == old.fx.wreck_pieces(id),
			"%s broke into the same %d pieces" % [id, new.fx.wreck_pieces(id)])
	_check(HULL.late_shader_count() == 0, "the fight makes no late shader %s" % [HULL.late_shader_names()])


func _state6(side: Fleet, step: int) -> Dictionary:
	var out := _state(side)
	var fx = side.fx
	var rows := []
	for light: OmniLight3D in fx._lpool + fx._tpool:
		rows.append([light.visible, light.light_energy, light.position, light.light_color, light.omni_range, light.omni_attenuation,
			light.light_volumetric_fog_energy, light.shadow_enabled, light.get_groups().map(func(group): return str(group))])
	fx._ensure_lit()
	rows.append([fx._lit_n, fx._lit_pos.slice(0, fx._lit_n), fx._lit_col.slice(0, fx._lit_n), fx._lit_energy.slice(0, fx._lit_n),
		fx._lit_range.slice(0, fx._lit_n), fx._lit_atten.slice(0, fx._lit_n), fx._lit_peak.slice(0, fx._lit_n)])
	out["every light"] = _hash(rows)
	out["queue"] = _hash(_queued(fx))
	out["dying"] = _hash(KILLS.values().map(func(id): return fx.ship(id).get_meta("death_power_sent", PackedFloat64Array())))
	rows = []
	for body: RigidBody3D in side.place.find_children("*", "RigidBody3D", true, false):
		rows.append([body.global_transform, body.linear_velocity, body.angular_velocity, body.linear_damp, body.angular_damp,
			body.sleeping, body.freeze, body.visible])
	out["loose bodies"] = _hash(rows)
	most["bodies"] = maxi(most["bodies"], rows.size())
	if step % 6 == 0:
		out["every uniform"] = _hash(_every_uniform(side))
	if step % 22 == 21 or step == FIGHT6 - 1:
		out["triangles"] = _hash(_triangles(side))
	return out


# The later events as they will come, but for three: a pilot scrap part is made once for both sides, by whichever asks first,
# and the two that look whether a cut's worker is done are there or not as that worker was quick.
func _queued(fx) -> Array:
	var rows: Array = fx._later.filter(func(entry): return not entry[1].get_method() in WALL_CLOCK)
	rows.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[2] < b[2]))
	return rows.map(func(entry): return [entry[0], str(entry[1].get_method()), entry.size()])


func _every_uniform(side: Fleet) -> Array:
	var rows := []
	for node: GeometryInstance3D in side.place.find_children("*", "GeometryInstance3D", true, false):
		var mats: Array = [node.material_override, node.material_overlay]
		if node is MeshInstance3D:
			for i in (node as MeshInstance3D).get_surface_override_material_count():
				mats.append((node as MeshInstance3D).get_active_material(i))
		for mat: Material in mats:
			if not mat is ShaderMaterial:
				continue
			var shader := (mat as ShaderMaterial).shader
			if not uniform_names.has(shader):
				# A wreck's piece copies the dying hull's age in whichever slice of the wall clock builds it, on every path.
				# The hull's own is in "dying".
				uniform_names[shader] = shader.get_shader_uniform_list().map(func(uniform): return uniform["name"]).filter(
					func(name): return name != "death_age")
			for name: String in uniform_names[shader]:
				var value: Variant = (mat as ShaderMaterial).get_shader_parameter(name)
				rows.append(value if not value is Object else (value as Resource).resource_path)
	return rows


func _triangles(side: Fleet) -> Array:
	var rows := []
	for node: MeshInstance3D in side.place.find_children("*", "MeshInstance3D", true, false):
		if not node.mesh is ArrayMesh:
			continue
		for i in node.mesh.get_surface_count():
			rows.append(_hash(node.mesh.surface_get_arrays(i)))
	return rows


# ---------------------------------------------------------------- the small parts

# Thousands of events in and out, many at one time: the same heap after every one, so the same order for any that tie.
func _check_queue(old, new) -> void:
	var kept := [old._later, new._later]
	var same := true
	var draw := RandomNumberGenerator.new()
	draw.seed = 4326
	for fx in [old, new]:
		fx._later = []
	var out := [[], []]
	for i in 3000:
		var fill: bool = i < 1200 or (i < 2000 and draw.randf() < 0.5)
		var at := float(draw.randi() % 40) if draw.randf() < 0.7 else draw.randf() * 40.0
		for k in 2:
			var fx = [old, new][k]
			if fill:
				fx._queue_later([at, Callable(), i])
			elif not fx._later.is_empty():
				out[k].append(fx._pop_later())
		same = same and old._later == new._later
	_check(same and out[0] == out[1] and out[0].size() > 1000, "the event queue holds and gives the same events in the same order (%d)" % out[0].size())
	old._later = kept[0]
	new._later = kept[1]


# The brightest first as the old sort has them, and where two tie the quick way says so and leaves it to that sort.
func _check_ranks(fx) -> void:
	var draw := RandomNumberGenerator.new()
	draw.seed = 11
	var kept: PackedFloat64Array = fx._rank
	var wrong := 0
	var quick := 0
	var tied := 0
	for round_i in 400:
		var n := draw.randi() % 90
		var rows := []
		var ranks := PackedFloat64Array()
		for i in n:
			var rank := draw.randf() * 9.0
			if draw.randf() < 0.1:
				rank = 0.0
			elif round_i % 4 == 0 and i > 0 and draw.randf() < 0.05:
				rank = ranks[draw.randi() % i]
			ranks.append(rank)
			rows.append([rank, i])
		fx._rank = ranks
		var got := []
		got.resize(n)
		var lit := {}
		for rank in ranks:
			if rank > 0.0:
				lit[rank] = int(lit.get(rank, 0)) + 1
		var ties: bool = lit.values().any(func(count): return count > 1)
		if not fx._order_by_rank(got, rows, n):
			tied += 1
			wrong += int(not ties)
			continue
		quick += 1
		var sorted := rows.duplicate()
		sorted.sort_custom(func(a, b): return a[0] > b[0])
		wrong += int(ties or got.filter(func(row): return row[0] > 0.0) != sorted.filter(func(row): return row[0] > 0.0))
	for bad: float in [NAN, -1.0]:
		fx._rank = PackedFloat64Array([3.0, bad, 1.0])
		wrong += int(fx._order_by_rank([null, null, null], [[0], [1], [2]], 3))
	fx._rank = kept
	_check(wrong == 0 and quick > 100 and tied > 10, "lights rank as the old sort ranks them, %d lists quickly and %d with ties by that sort" % [quick, tied])


func _check_keys(fx) -> void:
	var draw := RandomNumberGenerator.new()
	draw.seed = 5
	var points := PackedVector3Array()
	for i in 500:
		points.append(Vector3(draw.randf_range(-80, 80), draw.randf_range(-6, 6), draw.randf_range(-60, 80)))
	fx.director.note_volley(fx.now, "sunward1", "eclipse1")
	fx.director.note_death(fx.now, "hullbreakers0")
	fx.director.step(fx, DT)
	var many: PackedByteArray = fx.director.keys_of(points, points.size())
	var near := 0
	var wrong := 0
	for i in points.size():
		var key: bool = fx.director.is_key(points[i])
		near += int(key)
		wrong += int((not many.is_empty() and many[i] != 0) != key)
	_check(wrong == 0 and near > 0 and near < points.size() and not fx.director.idle(), "the key fight's lights are found together as they were one by one (%d of %d)" % [near, points.size()])


# A new material starts with the same uniforms, the first of its shader and the next: every shader text that asks for one of
# the shared masks or colours, and one that asks for none.
func _check_first_uniforms(old, new) -> void:
	var wrong := []
	var some := 0
	var texts := ["shader_type spatial;\nvoid fragment() { ALBEDO = vec3(1.0); }"]
	var constants := (SH as Script).get_script_constant_map()
	for name: String in constants:
		var text: Variant = constants[name]
		if text is String and text.contains("shader_type") and ["kit_flow", "kit_tail", "w2_flow", "plume_fields", "lamp_atlas", "seam_art",
				"eclipse_sheath"].any(func(uniform): return text.contains(" %s" % uniform)):
			texts.append(text)
	for text: String in texts:
		var rows := []
		for fx in [old, new, new]:
			var mat: ShaderMaterial = fx.mat(text, 1, "", "pass6 uniforms")
			var row := []
			for uniform: Dictionary in mat.shader.get_shader_uniform_list():
				var value: Variant = mat.get_shader_parameter(uniform["name"])
				row.append([uniform["name"], value if not value is Object else value.get_instance_id()])
				some += int(value != null)
			rows.append([row, mat.render_priority])
		if rows[0] != rows[1] or rows[0] != rows[2]:
			wrong.append(rows)
	_check(wrong.is_empty() and texts.size() > 3 and some > texts.size(),
		"a material's first uniforms are the older path's, looked up or remembered (%d shaders, %d values) %s" % [texts.size(), some, wrong])


# ---------------------------------------------------------------- the worker's part

# Everything plain in a worker's result, its own timings aside.
func _plain(value: Variant, rows: Array, path := "", seen := {}) -> Array:
	match typeof(value):
		TYPE_DICTIONARY:
			for key in value:
				if not str(key) in ["phases", "surface_ms", "ms", "stand"] and not str(key).ends_with("usec"):
					_plain(value[key], rows, "%s/%s" % [path, key], seen)
		TYPE_ARRAY:
			rows.append([path, value.size()])
			for i in value.size():
				_plain(value[i], rows, "%s/%d" % [path, i], seen)
		TYPE_OBJECT:
			if value is RefCounted and not value is Resource and not seen.has(value.get_instance_id()):
				seen[value.get_instance_id()] = true
				for property: Dictionary in value.get_property_list():
					if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
						_plain(value.get(property["name"]), rows, "%s.%s" % [path, property["name"]], seen)
		TYPE_CALLABLE, TYPE_RID, TYPE_SIGNAL:
			pass
		_:
			rows.append([path, _hash(value)])
	return rows


func _both_ways(work: Callable, spent: Array) -> Array:
	var rows := [[], []]
	for turn in 2:
		_worker_paths(turn == 1)
		PROXY.clear_session()
		var from := Time.get_ticks_usec()
		var result: Variant = work.call()
		spent[turn] += Time.get_ticks_usec() - from
		var helpers: Variant = DEATH.take_cut_helper_ids()
		if helpers != null:
			for tid: int in helpers:
				await _awhile("a cut's helper done", WorkerThreadPool.is_task_completed.bind(tid))
				WorkerThreadPool.wait_for_task_completion(tid)
		_plain(result, rows[turn])
	_worker_paths(true)
	return rows


func _check_workers() -> void:
	var wounds := [0, 0]
	var cuts := [0, 0]
	var place := Node3D.new()
	world.add_child(place)
	for faction: String in GUNS:
		var made := CANON.synthetic_ship(place, 36, true, true, faction)
		var fx = made[0]
		var ship = made[1]
		var marks := CANON.ents(fx, ship)
		ship._orig = BREACH.gather(ship)
		var hull = ship.hull
		var job := {"surfs": ship._orig, "ents": marks, "q": hull.L * 2e-4, "cell": hull.L / 16.0, "ovl": hull.L * 0.0006, "hull": hull,
			"organic": faction == "chorus", "wound_kind": int(ship.fac.get("wound_kind", 0)), "mesh_on_worker": false}
		var wound: Array = await _both_ways(func(): return BREACH.compute(job.duplicate()), wounds)
		await CANON.rebuild(self, fx, ship, marks)
		DEATH.precompute(fx, ship, "blast")
		var cut: DEATH.CutWork = ship.get_meta("cut_work", null)
		var pieces: Array = [[], []]
		if cut != null:
			await _awhile("%s's cut done" % faction, WorkerThreadPool.is_task_completed.bind(cut.task))
			pieces = await _both_ways(func(): return DEATH._cut(cut.inputs.duplicate()), cuts)
		_check(wound[0] == wound[1] and wound[0].size() > 50 and pieces[0] == pieces[1] and pieces[0].size() > 50,
			"%s: a hull with %d wounds and its cut are the same to the byte (%d and %d parts)" % [faction, marks.size(), wound[0].size(), pieces[0].size()])
		fx.release(true)
	place.queue_free()
	await process_frame
	FX.drain_retired()
	for row: Array in [["wound", wounds], ["cut", cuts]]:
		print("TIME %-12s before %8.1f ms a job, after %8.1f" % [row[0], row[1][0] / 6000.0, row[1][1] / 6000.0])


# A light met dark with its shadow left on comes up when its turn comes, and its row still knows about the shadow.
func _check_dark_shadow(fx) -> void:
	var light: OmniLight3D = fx._lpool[0]
	light.visible = false
	light.shadow_enabled = true
	fx._read_rows()
	fx._light_on(0, light, light.position, light.light_color)
	_check(light.visible and fx._row_on[0] == 3, "a dark light with its shadow on lights up, and its row keeps both (%s, %d)" % [light.visible, fx._row_on[0]])


# ---------------------------------------------------------------- the dying hull's cut

# Living ships' cuts hold every low-priority lane, one more of them waits, and a hull dies. The older path queues its cut
# behind them all, and at the wall's end it stays whole: route "none", the bench's x014. Now it takes a helper lane, out of
# the same shared budget, and breaks up while they still run. When other cuts' helpers have the whole budget at the kill, it
# goes as soon as they give a lane back. A pool with no lane to spare (2 threads) queues it as before.
func _check_dying_cut() -> void:
	var wall := DEATH.cold_cut_wall
	var budget := DEATH._cut_lane_budget()
	var spare := budget > 0
	var seen := {}
	for arm: Array in [["before", "0", false], ["after", "", false], ["busy", "", true]]:
		var side := _hulls(arm[1], 21, [["living", "sunward", "Cruiser"], ["dying", "hullbreakers", "Battleship"]])
		var fx = side.fx
		fx.worker_meshes = false
		var moves: bool = fx.perf6 and spare
		var hog := LaneHog.new(DEATH.low_lanes())
		for tid in hog.tasks:
			fx._death_cut_tasks[tid] = true
		DEATH.precompute(fx, fx.ship("living"), "blast")
		var waits: DEATH.CutWork = fx.ship("living").get_meta("cut_work", null)
		DEATH.cold_cut_wall = 60.0 if moves else 0.5
		var taken := 0
		while arm[2] and DEATH.take_cut_lane():
			taken += 1
		var ship = fx.ship("dying")
		fx.death("dying", "blast")
		var job: Dictionary = ship.get_meta("cut_job", {})
		var from := Time.get_ticks_msec()
		var early := 0
		while not ship.has_meta("death_hidden") and Time.get_ticks_msec() - from < (WAIT_MS if moves else 3500):
			fx.step(DT)
			await process_frame
			if taken > 0:
				early += 1
				if early == 12:
					early = fx.rushed_cuts
					while taken > 0:
						DEATH.free_cut_lane()
						taken -= 1
		while taken > 0:
			DEATH.free_cut_lane()
			taken -= 1
		var held: bool = hog.tasks.all(func(tid): return not WorkerThreadPool.is_task_completed(tid))
		seen[arm[0]] = [held, waits != null and waits.stage() == "cut queued", fx.rushed_cuts, fx.wreck_pieces("dying") > 1]
		if moves:
			seen[arm[0]].append_array([str(job.get("split_route", "")), early])
		for tid in hog.tasks:
			fx._death_cut_tasks.erase(tid)
		hog.leave()
		await _awhile("the queued cuts done", _idle.bind(fx))
		await _end_hulls(side)
		FX.drain_retired()
	DEATH.cold_cut_wall = wall
	_check(seen["before"] == [true, true, 0, false], "on the older path a dying hull's cut waits behind living ships' cuts and the hull stays whole %s" % [seen["before"]])
	for name: String in ["after", "busy"]:
		_check(seen[name] == ([true, true, 1, true, "cut", 0] if spare else [true, true, 0, false]),
			"now it breaks up while they still hold their lanes, at once or when a helper is done, where the pool has a lane to spare (%s, %d) %s" % [name, budget, seen[name]])
	_check(DEATH._lanes_in_use == 0, "and every lane is given back (%d)" % DEATH._lanes_in_use)


# A lance kills a hull whose last damage refresh is still in the line. The death gives that cut up and cuts again along the
# beam. With one helper lane free, the lance cut gets it, never the cut nobody will draw, and that one is not made at all
# once its turn comes. Without a lane to spare (2 threads) the lance cut is the next one in the line.
func _check_lance_recut() -> void:
	var side := _hulls("", 23, [["lanced", "hullbreakers", "Battleship"]])
	var fx = side.fx
	fx.worker_meshes = false
	var ship = fx.ship("lanced")
	var wall := DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 60.0
	var hog := LaneHog.new(DEATH.low_lanes())
	for tid in hog.tasks:
		fx._death_cut_tasks[tid] = true
	DEATH.precompute(fx, ship, "blast")
	var refresh: DEATH.CutWork = ship.get_meta("cut_work", null)
	var taken := 0
	while DEATH._lanes_in_use < DEATH._cut_lane_budget() - 1 and DEATH.take_cut_lane():
		taken += 1
	var spare := DEATH._lanes_in_use < DEATH._cut_lane_budget()
	fx.death("lanced", "cut")
	var lance: DEATH.CutWork = ship.get_meta("cut_work", null)
	var fresh: bool = refresh != null and lance != null and not is_same(refresh, lance)
	_check(fresh and fx.rushed_cuts == int(spare) and fx._cut_turns.has(lance.task) == not spare,
		"a lance kill moves its own cut to the free helper lane, not the refresh it gives up (moved %d, a lane free %s)" % [fx.rushed_cuts, spare])
	if spare:
		await _awhile("the lance cut's pieces", func() -> bool: return lance.base_ready())
		_check(hog.tasks.all(func(tid): return not WorkerThreadPool.is_task_completed(tid)), "and it is made while living ships' cuts hold every low lane")
	for i in taken:
		DEATH.free_cut_lane()
	for tid in hog.tasks:
		fx._death_cut_tasks.erase(tid)
	hog.leave()
	await _awhile("the lance kill's cuts done", _idle.bind(fx))
	_check(fresh and lance.base_ready() and refresh.stage() == "cut queued", "the refresh is never made, before or after (%s)" % ("none" if refresh == null else refresh.stage()))
	DEATH.cold_cut_wall = wall
	await _end_hulls(side)
	FX.drain_retired()
	_check(DEATH._lanes_in_use == 0, "and every lane is given back once more (%d)" % DEATH._lanes_in_use)


# Issue 4335: a cut given up while its task still waits for a lane, in each way the game does it: a newer refresh or a gone
# ship drops it, a kill moves it to a helper lane, or the battle ends. The task runs later all the same and calls its turn, so
# the turn has to live until then. An exported game does not look first: it read a freed turn as a null object and crashed
# (0xC0000005 in Callable::callp on a pool thread). A debug build skips such a call and says nothing, so this asks for the
# turn itself. A cut that was dropped is never made, one that moved is made once, and no turn outlives its task.
func _check_turns_held() -> void:
	for way: String in ["drop", "move", "end"]:
		var side := _hulls("", 27, [["held", "hullbreakers", "Battleship"]])
		var fx = side.fx
		var ship = fx.ship("held")
		var hog := LaneHog.new(DEATH.low_lanes())
		var made: Array[int] = []
		fx.next_cut_for = ship
		var tid: int = fx.submit_death_cut(_count_cut.bind(made))
		var turn: WeakRef = weakref(fx._cut_turns.get(tid))
		var waited := not WorkerThreadPool.is_task_completed(tid) and turn.get_ref() != null
		var moved := tid
		match way:
			"drop":
				fx.drop_death_cut(tid)
			"move":
				await _awhile("a cut that has waited its turn", func() -> bool: return Time.get_ticks_msec() - turn.get_ref().since >= fx.TURN_MS)
				moved = fx.hurry_death_cut(tid)
			"end":
				fx.release(false)
		var spare := DEATH._cut_lane_budget() > 0
		var let_go: bool = not fx._cut_turns.has(tid) or (way == "move" and not spare)
		var queued := not WorkerThreadPool.is_task_completed(tid)
		var alive := turn.get_ref() != null
		_check(waited and let_go and queued and alive and (moved != tid) == (way == "move" and spare),
			"%s: a cut given up in the line leaves its task a turn to call (waited %s, let go %s, queued %s, alive %s)" % [way, waited, let_go, queued, alive])
		hog.leave()
		if way == "end":
			side.place.queue_free()
			await process_frame
		else:
			await _awhile("%s: its cuts done" % way, _idle.bind(fx))
			await _end_hulls(side)
		FX.drain_retired()   # joins what the battle left
		_check(made.size() == (0 if way == "drop" else 1) and turn.get_ref() == null,
			"%s: made %d times, and the turn goes with its task (%s)" % [way, made.size(), turn.get_ref()])
	_check(DEATH._lanes_in_use == 0, "and no lane is kept (%d)" % DEATH._lanes_in_use)


static func _count_cut(made: Array[int]) -> void:
	made.append(1)


# ---------------------------------------------------------------- the timings

# Threads that rebuild one wounded hull over and over, as many as the pool runs cuts, until told to leave.
class Crew extends RefCounted:
	var _threads: Array[Thread] = []
	var _over := HULL.GeometryCancel.new()

	func _init(jobs: Array, count: int) -> void:
		for i in count:
			var thread := Thread.new()
			thread.start(_work.bind(jobs[i % jobs.size()]), Thread.PRIORITY_LOW)
			_threads.append(thread)

	func _work(job: Dictionary) -> void:
		while not _over.stopped():
			BREACH.compute(job.duplicate(), {}, _over)

	func leave() -> void:
		_over.stop()
		for thread in _threads:
			thread.wait_to_finish()
		_threads.clear()


func _time_fight() -> void:
	var place := Node3D.new()
	world.add_child(place)
	var jobs := []
	var makers := []
	for faction: String in ["sunward", "chorus", "eclipse", "glasswrights"]:
		var made := CANON.synthetic_ship(place, 24, true, true, faction)
		var ship = made[1]
		var hull = ship.hull
		jobs.append({"surfs": BREACH.gather(ship), "ents": CANON.ents(made[0], ship), "q": hull.L * 2e-4, "cell": hull.L / 16.0,
			"ovl": hull.L * 0.0006, "hull": hull, "organic": faction == "chorus", "wound_kind": int(ship.fac.get("wound_kind", 0)),
			"mesh_on_worker": false})
		makers.append(made[0])
	var old := _side("0", 77)
	var new := _side("", 77)
	var each := [{}, {}]
	var steps := [0, 0]
	old.fx.prof_take()
	new.fx.prof_take()
	for block in TIMED / TIMED_BLOCK * 2:
		var at := (block + block / 2) % 2   # old new, new old
		var side: Fleet = [old, new][at]
		_worker_paths(side.fx.perf6)
		var crew_now := Crew.new(jobs, DEATH.low_lanes())
		for i in TIMED_BLOCK:
			_orders(side, steps[at], steps[at] / 9 * 3)
			await _settled(side.fx)
			side.fx.step(DT6)
			await _settled(side.fx)
			var took: Dictionary = side.fx.prof_take()
			for key: String in BUCKETS:
				each[at].get_or_add(key, []).append(int(took.get(key, 0)))
			steps[at] += 1
		crew_now.leave()
	_worker_paths(true)
	for key: String in BUCKETS:
		var sums := []
		for at in 2:
			sums.append(each[at][key].reduce(func(sum, us): return sum + us, 0))
			each[at][key].sort()
		_time(key, sums[0], sums[1], TIMED)
		_time(key + " mid", each[0][key][TIMED / 2], each[1][key][TIMED / 2], 1)
	_check(old.fx.rng.state == new.fx.rng.state and old.fx._later.size() == new.fx._later.size(), "the timed fights drew the same numbers too")
	for side: Fleet in [old, new]:
		side.fx.release(false)
		side.place.queue_free()
	for fx in makers:
		fx.release(true)
	place.queue_free()
	await process_frame
