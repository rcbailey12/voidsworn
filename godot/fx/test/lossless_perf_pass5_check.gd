extends "res://fx/test/lossless_perf_pass4_check.gd"
# Issue 4313: combat hitches and the load, with nothing drawn differently. The pass 4 fleets play one seeded fight again,
# one set up under VS_LOSSLESS_PERF5=0 (the older paths) and one with the default, and everything the renderer takes from
# them is compared after every step. A beam's particles are compared while the shader draws them: the default leaves the
# unborn and the burnt out ones where they are. Then each part on its own: the layer scripts and the weapon table that no
# longer load in the fight, the upload gate, the worker lanes, the power-down text, the warm-up's pace and what it draws,
# and the shield colliders.

const GATE := preload("res://fx/fx_upload_gate.gd")
const PACE := preload("res://fx/fx_warm_pace.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SWITCH5 := "VS_LOSSLESS_PERF5"
const FIGHT := 96   # steps: both kills and eleven volleys
const LAYER_FILES := ["layers/flash.gd", "layers/core.gd", "layers/debris.gd", "layers/muzzle.gd", "layers/body.gd", "layers/trail.gd",
	"layers/impact.gd", "layers/shield.gd", "layers/scorch.gd", "fx_combat_vfx.gd", "fx_shield_cage.gd"]

var beam_seen := 0
var beam_stale := 0


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	cam.position = Vector3(0, 90, 110)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	_check_resident()
	_check_pace()
	await _check_gate()
	_check_lanes()
	_check_shields()
	var old := _side("0", 4313)
	var new := _side("", 4313)
	_check(not old.fx.perf5 and new.fx.perf5, "VS_LOSSLESS_PERF5=0 takes the older paths, the default the new ones")
	_check_weapon_table(old.fx, new.fx)
	_check_power_text(new.fx)
	_check_kill_arrays(new)
	_check_fight(old, new)
	_check(not DEATH.live_fight and not GATE.live(), "a fight stepped by hand never holds a worker or a lane")
	for side: Fleet in [old, new]:
		side.fx.release(false)
		side.place.queue_free()
	await process_frame
	await _check_warmup()
	world.queue_free()
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(DEATH._power_codes == [{}, {}] and not DEATH.live_fight, "the power-down text goes with the other static caches")
	print("LOSSLESS_PERF_PASS5 failures=%d" % failures)
	quit(1 if failures else 0)


func _effects(flag: String, seed: int, place: Node3D) -> Node3D:
	if flag.is_empty():
		OS.unset_environment(SWITCH5)
	else:
		OS.set_environment(SWITCH5, flag)
	var fx := super._effects("", seed, place)
	OS.unset_environment(SWITCH5)
	return fx


# ---------------------------------------------------------------- what the fight no longer loads

# Loading fx.gd brings the layers with it. The first hit used to load and parse them, 50 to 400 ms each on the main thread.
func _check_resident() -> void:
	var missing := LAYER_FILES.filter(func(file): return not ResourceLoader.has_cached("res://fx/" + file))
	_check(missing.is_empty(), "every layer script a hit asks for is resident before the first shot %s" % [missing])


func _check_weapon_table(old, new) -> void:
	WEIGHT._weapons.clear()
	old._warm_hull_adapters()
	var before := WEIGHT._weapons.size()
	new._warm_hull_adapters()
	var after := WEIGHT._weapons.duplicate()
	WEIGHT._weapons.clear()
	WEIGHT._load()
	_check(before == 0 and after.size() > 20 and after == WEIGHT._weapons, "the load cover reads the weapon weights, the same %d as the first shot would" % after.size())


# ---------------------------------------------------------------- the warm-up's pace

func _check_pace() -> void:
	var pace := PACE.new(2)
	var sizes := []
	for us in [9000, 9000, 9000, 9000]:
		pace.note(us)
		sizes.append(pace.size)
	_check(sizes == [4, 8, 16, 16], "quick frames double the batch up to its limit %s" % [sizes])
	pace.note(PACE.QUICK_US * 3)
	_check(pace.size == 2, "a slow frame, new pipelines, puts it back to the caller's batch")
	var steady := PACE.new(2)
	for i in 3:
		steady.note(200_000)
	_check(steady.size == 16, "a slow scene still counts as quick when every frame is the same length")
	var fixed := PACE.new(3, false)
	fixed.note(1000)
	_check(fixed.size == 3 and [fixed.added(), fixed.added(), fixed.added()] == [false, false, true], "with growth off each frame takes the caller's batch")


# ---------------------------------------------------------------- the upload gate

class Lane extends RefCounted:
	var order: Array[String] = []
	var lock := Mutex.new()
	var halt := false

	func stopped() -> bool:
		lock.lock()
		var now := halt
		lock.unlock()
		return now

	func stop() -> void:
		lock.lock()
		halt = true
		lock.unlock()

	func pass_one(name: String, bytes: int, dying: bool) -> void:
		GATE.enter(bytes, stopped, dying)
		lock.lock()
		order.append(name)
		lock.unlock()

	func passed() -> Array[String]:
		lock.lock()
		var now := order.duplicate()
		lock.unlock()
		return now


func _start(lane: Lane, name: String, bytes: int, dying := false) -> Thread:
	var thread := Thread.new()
	thread.start(lane.pass_one.bind(name, bytes, dying))
	return thread


# Until the lane passed `count` surfaces. The bound is far past every wait of the gate, so a loaded PC cannot fail it.
func _until(lane: Lane, count: int) -> void:
	for i in 5000:
		if lane.passed().size() >= count:
			return
		OS.delay_msec(1)


func _until_waiting(dying: int) -> void:
	for i in 5000:
		GATE._lock.lock()
		var now: int = GATE._dying
		GATE._lock.unlock()
		if now == dying:
			return
		OS.delay_msec(1)


func _check_gate() -> void:
	var never := func() -> bool: return false
	GATE.take_counts()
	GATE.frame_bytes = 1000
	var lane := Lane.new()
	var threads: Array[Thread] = [_start(lane, "a", 1 << 30), _start(lane, "b", 1 << 30)]
	_until(lane, 2)
	_check(lane.passed().size() == 2 and GATE.take_counts()["waits"] == 0, "with no live fight nothing waits, whatever its size")
	_join(threads)
	# One frame's share. The main thread keeps refilling with nothing, so the gate is live but the frame stays full.
	lane = Lane.new()
	GATE.refill(77)
	_check(GATE.live() and GATE.enter(1 << 30, never) == 0 and GATE._left == 1000, "the main thread never waits and takes no share")
	threads = [_start(lane, "first", 1500)]
	_until(lane, 1)
	threads.append(_start(lane, "late", 700))
	OS.delay_msec(20)
	var held := lane.passed()
	threads.append(_start(lane, "dying", 1800, true))
	_until_waiting(1)
	GATE.refill(77)   # 500 left: the dying hull's surface takes it, the older one still waits
	_until(lane, 2)
	OS.delay_msec(20)
	var second := lane.passed()
	GATE.refill(77)
	GATE.refill(77)
	_until(lane, 3)
	_check(held == ["first"], "a surface past the frame's share waits for the next frame %s" % [held])
	_check(second == ["first", "dying"] and lane.passed() == ["first", "dying", "late"],
		"a dying hull's surface goes before one that waited longer %s" % [lane.passed()])
	_join(threads)
	# Cancelled: at once, in no frame's share, and it leaves no dying mark behind.
	GATE.frame_bytes = 1
	GATE.refill(78)
	lane = Lane.new()
	threads = [_start(lane, "fill", 1 << 20)]
	_until(lane, 1)
	var left: int = GATE._left
	threads.append(_start(lane, "cancelled", 10, true))
	_until_waiting(1)
	lane.stop()
	_until(lane, 2)
	_join(threads)
	_check(lane.passed().size() == 2 and GATE._left == left and GATE.take_counts()["dying"] == 0, "a cancelled job leaves at once and gives its place back")
	# A fight that ends, or simply stops stepping, holds nobody.
	for how: String in ["another battle's end", "its own end", "a stalled clock"]:
		GATE.refill(79)
		lane = Lane.new()
		threads = [_start(lane, "fill", 1 << 20)]
		_until(lane, 1)
		threads.append(_start(lane, "held", 10))
		if how == "another battle's end":
			GATE.open(5)
			_check(GATE.live(), "a battle opens only its own gate")
		elif how == "its own end":
			GATE.open(79)
		_until(lane, 2)
		_check(lane.passed().size() == 2, "a waiting worker is let go by %s" % ("the wait's own limit" if how == "another battle's end" else how))
		_join(threads)
		GATE.open(79)
	GATE.frame_bytes = GATE.FRAME_BYTES
	GATE.take_counts()
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var arrays := box.get_mesh_arrays()
	_check(GATE.bytes_of(arrays) == 24 * 28 + 36 * 4 and GATE.bytes_of([]) == 0, "a surface is charged its vertices and its index")
	await process_frame


func _join(threads: Array[Thread]) -> void:
	for thread in threads:
		thread.wait_to_finish()


func _check_lanes() -> void:
	DEATH.live_fight = false
	var idle: int = DEATH._cut_lane_budget()
	DEATH.live_fight = true
	var live: int = DEATH._cut_lane_budget()
	DEATH.live_fight = false
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	_check(live == maxi(idle - threads / DEATH.LIVE_SPARE, 0) and DEATH._cut_lane_budget() == idle,
		"a live fight's cuts leave the main thread and the renderer room: %d lanes of %d" % [live, idle])


# ---------------------------------------------------------------- the kill frame

func _check_power_text(fx) -> void:
	var ship = fx.ship("sunward0")
	var source := (ship.meshes[0] as MeshInstance3D).get_active_material(0)
	var damage: ShaderMaterial = fx.hull_damage_template(source, ship.hull.L, false)
	for strain: bool in [false, true]:
		var a := damage.duplicate() as ShaderMaterial
		var b := damage.duplicate() as ShaderMaterial
		DEATH.power_material(a, strain)
		DEATH.power_material(b, strain)
		_check(a.shader == b.shader and a.shader.code == DEATH.power_code(damage.shader.code, strain),
			"the power-down shader (strain %s) is the text the patches make, and is made once" % strain)


# The triangles a kill cuts are in hand before it: every hull surface, and the hidden joint strips of a labelled hull.
func _check_kill_arrays(side: Fleet) -> void:
	var fx = side.fx
	var ship = fx.ship("sunward2")
	var face := MeshInstance3D.new()
	var strip := ArrayMesh.new()
	strip.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	face.mesh = strip
	face.visible = false
	var kept := [ship.hull.destruct_v2, ship.hull.destruct_faces]
	ship.hull.destruct_v2 = {"joint_faces": []}
	ship.hull.destruct_faces = {"cap_0": face}
	var key := [strip.get_instance_id(), 0]
	var cold: bool = not ship._arr_cache.has(key)
	fx._warm_cut_arrays(ship)
	_check(cold and ship._arr_cache.has(key) and ship._arr_cache[key] == strip.surface_get_arrays(0), "a labelled hull's joint strips are read before the kill")
	ship.hull.destruct_v2 = kept[0]
	ship.hull.destruct_faces = kept[1]
	var own := (ship.meshes[0] as MeshInstance3D).mesh as ArrayMesh
	_check(ship.current_arrays(ship.meshes[0], 0, true) == own.surface_get_arrays(0), "the cut's own surfaces are what the renderer holds")
	ship._arr_cache.erase(key)
	face.free()


# ---------------------------------------------------------------- the shield colliders

# The older build: the triangles read back from the skin, then the tree. Both poses, plain and the kept stage's hull space.
func _check_shields() -> void:
	var ball := SphereMesh.new()
	ball.radius = 7.0
	ball.height = 9.0
	ball.radial_segments = 40
	ball.rings = 20
	# and a sliver no entry ray meets, whose maps fall back to its own tips
	var sliver := []
	sliver.resize(Mesh.ARRAY_MAX)
	sliver[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(8.1, 0.7, 0.9), Vector3(8.101, 0.702, 0.903), Vector3(10, 2.3, 4.1)])
	sliver[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT])
	sliver[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 2, 3])
	var offset := Vector3(0.37, -1.21, 2.043)
	var jobs: Array[Dictionary] = []
	var wanted := []
	for stock: bool in [false, true]:
		for shape: String in ["ball", "ball without an index", "sliver"]:
			var given: Array = sliver if shape == "sliver" else ball.get_mesh_arrays()
			if shape == "ball without an index":
				var flat := SurfaceTool.new()
				flat.create_from_arrays(given)
				flat.deindex()
				given = flat.commit_to_arrays()
			var skin: ArrayMesh = SHIP._translated_shield_skin(given, offset)
			var solid := TriangleMesh.new()
			solid.create_from_faces(skin.get_faces())
			var bounds := skin.get_aabb()
			var points: PackedVector3Array = Transform3D(Basis.IDENTITY, offset) * (given[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			if stock:
				solid = TriangleMesh.new()
				solid.create_from_faces(Transform3D(Basis.IDENTITY, -offset) * skin.get_faces())
				bounds.position -= offset
				points = given[Mesh.ARRAY_VERTEX]
			wanted.append([solid.get_faces(), SHIP.shield_contacts(solid, bounds, points, given[Mesh.ARRAY_NORMAL])])
			jobs.append(SHIP.shield_solid_job(skin, given, offset, stock))
	DEATH.run_load_batch(SHIP.solve_shield_job.bind(jobs), jobs.size(), "shield colliders")
	var bad := []
	for i in jobs.size():
		var got: TriangleMesh = jobs[i]["solid"]
		if got.get_faces().to_byte_array() != (wanted[i][0] as PackedVector3Array).to_byte_array():
			bad.append([i, "collider"])
		if var_to_bytes(jobs[i]["contacts"]) != var_to_bytes(wanted[i][1]) or (wanted[i][1] as Array).size() != 6:
			bad.append([i, "contacts"])
	var tips: PackedVector3Array = Transform3D(Basis.IDENTITY, offset) * (sliver[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	_check((wanted[2][1] as Array).any(func(map): return map[0].size() == 1 and tips.has(map[0][0])), "the sliver takes a map from its own tip")
	_check(bad.is_empty(), "colliders and contact maps solved on workers match the older build to the byte %s" % [bad])


# ---------------------------------------------------------------- the same fight

func _state(side: Fleet) -> Dictionary:
	var out := super._state(side)
	var fx = side.fx
	var rows := []
	for key in fx.pools:
		var pool = fx.pools[key]
		rows.append([key, pool.emitted] if key == "plate" else [key, pool.emitted, pool.head])
	out["pools"] = _hash(rows)   # without the uploads: fewer is the point
	rows = []
	for beam: Dictionary in fx.dstate.get("beam_poses", []):
		rows.append([beam["from"], beam["dir"], beam["length"], beam["contact"]["p"], beam["end"]])
		for part: Dictionary in beam["particles"]:
			var p: PackedFloat32Array = part["data"]
			var ribbon: bool = part["role"] == "ribbon"
			var age: float = fx.now - (p[0] if ribbon else p[7])
			var drawn: bool = age >= -0.001 and age <= (p[1] if ribbon else p[11]) + 0.001   # the shader's own test
			rows.append([part["slot"], p] if drawn else [part["slot"]])
			beam_seen += int(drawn)
			beam_stale += int(not drawn)
	out["beams"] = _hash(rows)
	return out


func _check_fight(old: Fleet, new: Fleet) -> void:
	var first := {}
	var shot := 0
	var cuts := {}
	for step in FIGHT:
		for side: Fleet in ([old, new] if step % 2 == 0 else [new, old]):
			_move(side, (step + 1) * DT)
			if step % 9 == 0:
				for k in 3:
					_volley(side, shot + k)
			if step in [48, 66]:
				var id: String = {48: "sunward0", 66: "chorus2"}[step]
				side.fx.death(id, "blast")
				var cut: Variant = side.fx.ship(id).get_meta("cut_work", null)
				if cut != null:
					cuts.get_or_add("old" if side == old else "new", []).append([cut.lods_skipped(), cut.dying()])
				side.fx.anchor_wreck(id, side.fx.ship(id).root.global_position, 8.0)
			_settle(side.fx)
			side.fx.step(DT)
			_settle(side.fx)
		if step % 9 == 0:
			shot += 3
		var a := _state(old)
		var b := _state(new)
		for key in a:
			if not first.has(key) and a[key] != b[key]:
				first[key] = step
	_check(first.is_empty(), "%d steps of a 24-ship fight match in clock, rng, buffers, lights, cards, uniforms, hulls, wrecks and drawn beams (first differences %s)"
		% [FIGHT, first])
	_check(beam_seen > 100 and beam_stale > 100, "the fight has beam particles on screen and off it (%d and %d)" % [beam_seen, beam_stale])
	var sent := [0, 0]
	for key in ["spr", "smk", "rng", "dst", "rib", "nlance", "arc"]:
		if old.fx.pools.has(key):
			sent[0] += old.fx.pools[key].uploads
			sent[1] += new.fx.pools[key].uploads
	_check(sent[1] <= sent[0], "leaving the unseen ones alone never sends more buffer regions, %d for %d" % [sent[1], sent[0]])
	_check(cuts.has("new") and cuts["new"].all(func(row): return row == [true, true]) and cuts["old"].all(func(row): return row == [false, true]),
		"a dying hull's cut goes first and uploads its pieces once %s" % [cuts])


# ---------------------------------------------------------------- what the warm-up draws

# Every look (vertex layout, shader, blend, shadow) that is in the scene when a frame is drawn, for one whole warm-up.
func _warm_looks(flag: String) -> Dictionary:
	var place := Node3D.new()
	world.add_child(place)
	var fleet := Fleet.new()
	fleet.place = place
	fleet.fx = _effects(flag, 9, place)
	var fx = fleet.fx
	_add(fleet, _hull(fleet, "sunward0", "sunward", "Battleship"), Vector3.ZERO)
	_add(fleet, _hull(fleet, "glasswrights0", "glasswrights", "Battleship"), Vector3(30, 0, 0))
	for ship in fx.ships.values():
		while not PILOT.warm_scrap(fx, ship):   # hull prep stocks the scrap before the battle's warm-up draws it
			pass
	var out := {"looks": {}, "frames": 0, "meshes": 0}
	var fresh: Array[GeometryInstance3D] = []
	var added := func(node: Node) -> void:
		if node is GeometryInstance3D and fx.is_ancestor_of(node):
			fresh.append(node)
	var draw := func() -> void:
		var before: int = out["meshes"]
		for node in fresh:
			if is_instance_valid(node) and node.is_inside_tree():
				out["meshes"] += 1
				_note_looks(node, out["looks"])
		out["frames"] += int(out["meshes"] > before)   # only those that bring meshes in: the others wait for files
		fresh.clear()
		RenderingServer.frame_post_draw.emit()   # the headless renderer never says so itself
	node_added.connect(added)
	process_frame.connect(draw)
	fx.warmup_batch = 2
	await fx.warmup(cam)
	process_frame.disconnect(draw)
	node_added.disconnect(added)
	out["warmed"] = fx.warmed and fx._dim_veil == null and fx._dim_t0 < 0.0   # the warm dim leaves no card and no dip behind
	out["scrap"] = 0
	out["pairs"] = 0
	for ship in fx.ships.values():
		for pair: Array in PILOT.scrap_draws(fx, ship):
			var layout := int(pair[0]) & (((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
			var tail := " %s " % _paint(pair[1])
			out["pairs"] += 1
			out["scrap"] += int(out["looks"].keys().any(func(look: String): return look.contains(tail) and _layout_of(look) == layout))
	out["late"] = HULL.late_shader_names()   # the scrap's own shaders were asked for again just now, as a kill does
	fx.release(false)
	place.queue_free()
	await process_frame
	return out


func _note_looks(node: GeometryInstance3D, looks: Dictionary) -> void:
	var mesh: Mesh = null
	var tag := "mesh"
	if node is MeshInstance3D:
		mesh = (node as MeshInstance3D).mesh
	elif node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
		mesh = (node as MultiMeshInstance3D).multimesh.mesh
		tag = "multi"
	if mesh == null:
		return
	for si in mesh.get_surface_count():
		var layout := (mesh as ArrayMesh).surface_get_format(si) if mesh is ArrayMesh else -1
		var paint := node.material_override
		if paint == null and node is MeshInstance3D:
			paint = (node as MeshInstance3D).get_active_material(si)
		elif paint == null:
			paint = mesh.surface_get_material(si)
		for skin: Material in [paint, node.material_overlay]:
			while skin != null:
				looks["%s %x %s %d %s" % [tag, layout, _paint(skin), node.cast_shadow, node.transparency > 0.0]] = str(node.name)
				skin = skin.next_pass


# The vertex layout a look was drawn with, without the bits every array mesh carries.
func _layout_of(look: String) -> int:
	return look.get_slice(" ", 1).hex_to_int() & (((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)


func _paint(skin: Material) -> String:
	if skin is ShaderMaterial:
		return str((skin as ShaderMaterial).shader.code.hash())
	var base := skin as BaseMaterial3D
	return "base %d %d %d %s" % [base.transparency, base.shading_mode, base.cull_mode, base.no_depth_test] if base != null else skin.get_class()


func _check_warmup() -> void:
	HULL.reset_late()
	var new: Dictionary = await _warm_looks("")   # first: shaders are shared, and it must make them all itself
	HULL.reset_late()
	var old: Dictionary = await _warm_looks("0")
	var lost: Array = old["looks"].keys().filter(func(look): return not new["looks"].has(look))
	var more: Array = new["looks"].keys().filter(func(look): return not old["looks"].has(look))
	print("WARM before %d frames, %d meshes, %d looks; after %d frames, %d meshes, %d looks; new ones %s" % [old["frames"], old["meshes"],
		old["looks"].size(), new["frames"], new["meshes"], new["looks"].size(), more.map(func(look): return "%s (%s)" % [look, new["looks"][look]])])
	_check(old["warmed"] and new["warmed"] and lost.is_empty() and old["looks"].size() > 50, "the warm-up still draws every look it drew %s" % [lost])
	# never more frames than the fixed batch takes, however slow this PC is today: the pace falls back to that batch
	_check(new["meshes"] >= old["meshes"] and new["frames"] <= old["frames"] + 1, "every mesh comes in within the frames it took before, %d for %d"
		% [new["frames"], old["frames"]])
	_check(more.any(func(look: String): return new["looks"][look] == "DimWarm"), "and the screen dim of a big core flash")
	var strip := "%x %s" % [Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV
		| Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_INDEX, ""]
	_check(more.any(func(look: String): return look.contains(strip.strip_edges())), "and the torn face of a label split's joint strips")
	_check(new["scrap"] == new["pairs"] and old["scrap"] < old["pairs"], "and every look of the scrap a big hull throws, %d of %d where %d were drawn before"
		% [new["scrap"], new["pairs"], old["scrap"]])
	_check(new["late"].is_empty(), "no late shader, the scrap's included %s" % [new["late"]])
