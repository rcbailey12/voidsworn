extends SceneTree
# Issue 4308: the effects step does less work a frame and draws the same battle. Two effects nodes play one seeded 24-ship
# fight in step, one set up under VS_LOSSLESS_PERF4=0 (the older paths) and one with the default, and everything the
# renderer takes from them is compared after every step. The same is done for each buffer on its own, with timings (printed,
# never judged: this PC's load is not the check's business). Then the empty pools: drawn as themselves through every
# warm-up, at rest once empty, themselves again the moment something is emitted, and given back when the battle is parked.
# Then the bench's new spans. All through, the renderer never meets a freed material (issue 4319): not from a pool
# changing its material, and not from a wreck or stand-in deleted with the last ref to its own paint.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const VIEW := preload("res://render/ship_view.gd")
const WING := preload("res://render/squadron_wing.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const BENCH := preload("res://bench/perf_24ship_5a.gd")
const RECEIPT := preload("res://bench/perf_24ship_receipt.gd")
const SWITCH := "VS_LOSSLESS_PERF4"
const DT := 1.0 / 60.0
const STEPS := 150
const GUNS := {
	"sunward": [["battery", "battery"], ["lance", "lance"], ["torp", "torp"], ["battery", "autocannon"]],
	"hullbreakers": [["battery", "scatter"], ["torp", "htorp"], ["battery", "turret"], ["flak", "flak"]],
	"meridian": [["battery", "laser"], ["lance", "ion"], ["torp", "torp"], ["battery", "hturbo"]],
	"chorus": [["bio", "bioplasma"], ["bio", "tendril"], ["torp", "torp"], ["sq", "sporeb"]],
	"glasswrights": [["battery", "shard"], ["lance", "pulsar"], ["torp", "startorp"], ["battery", "turret"]],
	"eclipse": [["gauss", "gauss"], ["gauss", "nlance"], ["lance", "doom"], ["flak", "gsentry"]],
}
const CARD_UNIFORMS := ["born", "tear_normal", "axis_world", "velocity", "beam_len", "smoke_lpos", "smoke_lcol", "smoke_dyn_gain",
	"heat", "clock_now", "head_world", "newest_birth"]
const ENCOUNTER_LISTS := ["proj", "w2_beams", "w2_petals", "w2_rounds", "shield_surface_followers", "combat_attached_followers",
	"beam_poses", "round_tracks"]

var failures := 0
var renderer_log := RendererLog.new()
var world: Node3D
var cam: Camera3D


# One effects node with a world of its own, so both fights can run in step.
class Fleet extends RefCounted:
	var fx
	var place: Node3D
	var bodies: Array[Node3D] = []
	var rests: Array[Vector3] = []


# Issue 4319: counts the engine's own error for a drawn instance whose material is gone.
class RendererLog extends Logger:
	var null_materials := 0
	var _lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor: bool, _type: int, _traces: Array) -> void:
		if (code + rationale).contains("Parameter \"material\" is null"):
			_lock.lock()
			null_materials += 1
			_lock.unlock()


# The headless renderer keeps no texture, so this fragment pool keeps the table it sends.
class SentPool extends FRAGMENTS.Pool:
	var sent := PackedByteArray()

	func _send(table: PackedByteArray) -> void:
		sent = table
		super._send(table)


func _init() -> void:
	GUARD.arm(self, "lossless_perf_pass4_check")
	OS.add_logger(renderer_log)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	cam.position = Vector3(0, 90, 110)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var old := _side("0", 4308)
	var new := _side("", 4308)
	_check(not old.fx.perf4 and new.fx.perf4, "VS_LOSSLESS_PERF4=0 takes the older paths, the default the new ones")
	_check_poses(new)
	_check_shot_down(old, new)
	_fight(old, new)
	_check_wings(new)
	_check_gas(old, new)
	_check_flipbooks()
	_check_fragments(old, new)
	_check_smoke(old, new)
	for side: Fleet in [old, new]:
		side.fx.release(false)
		side.place.queue_free()
	await process_frame
	await _check_pools()
	await _check_pool_swaps()
	await _check_paint_outlives()
	_check_bench()
	world.queue_free()
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(renderer_log.null_materials == 0, "the renderer met no freed material in the whole check (%d)" % renderer_log.null_materials)
	OS.remove_logger(renderer_log)
	print("LOSSLESS_PERF_PASS4 failures=%d" % failures)
	quit(1 if failures else 0)


func _effects(flag: String, seed: int, place: Node3D) -> Node3D:
	if flag.is_empty():
		OS.unset_environment(SWITCH)
	else:
		OS.set_environment(SWITCH, flag)
	var fx := FX.new()
	place.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "shake": 0.0, "seed": seed})
	OS.unset_environment(SWITCH)
	return fx


func _side(flag: String, seed: int) -> Fleet:
	var side := Fleet.new()
	side.place = Node3D.new()
	world.add_child(side.place)
	side.fx = _effects(flag, seed, side.place)
	side.fx.warmed = true
	var column := 0
	for faction: String in GUNS:
		for k in 3:
			_add(side, _hull(side, "%s%d" % [faction, k], faction, ["Cruiser", "Frigate", "Battleship"][k]),
				Vector3(-60 + column * 24, 0, -30 + k * 30))
		_add(side, _wing(side, faction + "_wing", faction), Vector3(-60 + column * 24, 8, 50))
		column += 1
	return side


func _add(side: Fleet, body: Node3D, at: Vector3) -> void:
	body.position = at
	side.bodies.append(body)
	side.rests.append(at)


func _hull(side: Fleet, id: String, faction: String, cls: String) -> Node3D:
	var body := Node3D.new()
	side.place.add_child(body)
	var box := BoxMesh.new()
	box.size = Vector3(15, 2.4, 5)
	box.subdivide_width = 8
	box.subdivide_depth = 3
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	side.fx.add_ship(id, body, {"faction": faction, "cls": cls, "size": 1.0, "meshes": [mi], "cut_on_arrival": false,
		"shielded": id.ends_with("1") and not faction in ["chorus", "eclipse"]})
	return body


func _wing(side: Fleet, id: String, faction: String) -> Node3D:
	var view := VIEW.new()
	side.place.add_child(view)
	view.set_process(false)
	var craft := WING.new()
	view.squad_kind = "fighter"
	view.hull = craft
	view.add_child(craft)
	craft.setup(faction, view.squad_kind, 2.0, 2)
	side.fx.add_ship(id, view, {"faction": faction, "cls": "Squadron", "size": 0.1, "squadron": true, "cut_on_arrival": false,
		"meshes": craft.find_children("*", "MeshInstance3D", true, false)})
	return view


# A ship's frame is kept only inside a window, and never past the ship's own update.
func _check_poses(side: Fleet) -> void:
	var fx = side.fx
	var ship = fx.ship("sunward0")
	fx.hold_poses()
	var held: Transform3D = ship.xf()
	fx.free_poses()
	ship.root.position += Vector3(3, 0, 0)
	_check(ship.xf() == ship.root.global_transform * ship.hull_motion() and ship.xf() != held, "outside a window a ship's frame is live")
	fx.hold_poses()
	_check(ship.xf() == ship.root.global_transform * ship.hull_motion(), "a new window reads the ship's new frame")
	fx.free_poses()
	ship.root.position -= Vector3(3, 0, 0)


# Two torpedoes fly at one hull and point defence stops the first. Whoever listens for that may move the hull there and
# then, and the second must still aim at where the hull is now.
func _check_shot_down(old: Fleet, new: Fleet) -> void:
	var aimed := []
	for side: Fleet in [old, new]:
		var fx = side.fx
		var ship = fx.ship("meridian0")
		var home: Vector3 = ship.root.position
		ship.root.position = Vector3.ZERO
		var heard := [0]
		var move := func(_at: Vector3) -> void:
			heard[0] += 1
			ship.root.position.x = 7.0
		fx.torpedo_shot_down.connect(move)
		var rounds := []
		for dead_at: float in [fx.now, INF]:
			rounds.append({"lk": "torp", "t0": fx.now - 0.5, "t1": fx.now + 0.5, "a": Vector3(0, 0, 30), "b": Vector3(0, 0, 15),
				"c": Vector3.ZERO, "booked_mid": Vector3(0, 0, 15), "booked_end": Vector3.ZERO, "k": 1.0, "last": fx.now, "seed": 0.5,
				"col": Color.WHITE, "eng": 1.0, "faction": "sunward", "mesh": null, "dead_at": dead_at, "aim_ship": ship,
				"aim_contact": {"surface_frame": ship.xf(), "lp": Vector3.ZERO, "ln": Vector3.UP}})
		fx.dstate["proj"] = rounds.duplicate()
		fx.step(DT)
		fx.torpedo_shot_down.disconnect(move)
		aimed.append([heard[0], rounds[0]["c"].x, rounds[1]["c"].x])
		fx.dstate["proj"] = []
		ship.root.position = home
	_check(aimed[0] == aimed[1] and aimed[1] == [1, 0.0, 7.0],
		"a hull moved by a shoot-down's listener is aimed at where it now is, either way %s" % [aimed])
	_check(SHIP.pose_window == 0, "no window outlives the step")


# ---------------------------------------------------------------- the fight, in step

func _fight(old: Fleet, new: Fleet) -> void:
	var first := {}
	var spent := {"old": {}, "new": {}}
	var each := {"old": {}, "new": {}}
	var seen := {"smoke": 0, "gas": 0, "flip": 0, "fires": 0, "linked": 0}
	var shot := 0
	old.fx.prof_take()
	new.fx.prof_take()
	new.fx.time_impacts = true   # as the bench asks; the old side plays as the game does
	for step in STEPS:
		for side: Fleet in ([old, new] if step % 2 == 0 else [new, old]):
			_move(side, (step + 1) * DT)
			if step % 9 == 0 and step < 126:
				for k in 3:
					_volley(side, shot + k)
			if step in [48, 66]:
				# held to its hex, as the battle does: the main pieces brake and the rest are pulled in
				var id: String = {48: "sunward0", 66: "chorus2"}[step]
				side.fx.death(id, "blast")
				side.fx.anchor_wreck(id, side.fx.ship(id).root.global_position, 8.0)
			_settle(side.fx)
			side.fx.step(DT)
			_settle(side.fx)
			var name := "old" if side == old else "new"
			var took: Dictionary = side.fx.prof_take()
			_add_up(spent[name], took)
			for key in ["weap_death", "lights", "smoke", "pools"]:
				each[name].get_or_add(key, []).append(took[key])
		if step % 9 == 0:
			shot += 3
		var a := _state(old)
		var b := _state(new)
		for key in a:
			if not first.has(key) and a[key] != b[key]:
				first[key] = step
		seen["smoke"] = maxi(seen["smoke"], new.fx.lit_smoke_count())
		seen["gas"] = maxi(seen["gas"], new.fx.gas_batch._held)
		for batch in new.fx.flip_batches.values():
			if batch.ok:
				seen["flip"] = maxi(seen["flip"], batch.slots.count)
		for wreck in new.fx.dstate.get("wrecks", []):
			for fire in wreck["fires"]:
				seen["fires"] += 1
				seen["linked"] += int(fire.has("main"))
	_check(first.is_empty(), "%d steps of a 24-ship fight match in clock, rng, pools, buffers, lights, cards, uniforms, hulls and wrecks (first differences %s)"
		% [STEPS, first])
	_check(seen["smoke"] > 0 and seen["flip"] > 0 and seen["fires"] > 0 and new.fx.pools["plate"].emitted > 0
		and new.fx.smoke_uploads > 0, "the fight reaches lit smoke, flipbooks, wreck fires and hull fragments %s" % seen)
	_check(seen["linked"] > 0, "a wreck's fires keep whether they move one of its main pieces")
	for key in ["weap_death", "lights", "smoke", "pools"]:
		# the middle frame, not the average: whichever fight reaches a shared cache first pays to fill it for both
		each["old"][key].sort()
		each["new"][key].sort()
		_time(key, each["old"][key][STEPS / 2], each["new"][key][STEPS / 2], 1)
	var prof: Dictionary = spent["new"]
	_check(prof.has("lights") and prof.has("smoke") and prof.has("pools") and not prof.has("lights_pools"),
		"the step times lights, smoke and pools apart")
	var parts := 0
	for key: String in prof:
		if key.begins_with("impact:"):
			parts += prof[key]
	_check(prof.has("impact:react") and prof.has("impact:shell") and prof.has("impact:shield") and parts > 0
		and parts <= int(prof.get("L:l_surface_impact", 0)) + int(prof.get("volley", 0)),
		"the impact parts are timed inside the impact (%d of %d us)" % [parts, prof.get("L:l_surface_impact", 0)])
	_check(spent["old"].has("L:l_surface_impact") and not spent["old"].keys().any(func(key): return key.begins_with("impact:")),
		"normal play times no impact parts")


func _add_up(total: Dictionary, part: Dictionary) -> void:
	for key in part:
		total[key] = int(total.get(key, 0)) + int(part[key])


func _time(what: String, old_us: int, new_us: int, frames: int) -> void:
	print("TIME %-12s before %8.1f us a frame, after %8.1f" % [what, float(old_us) / frames, float(new_us) / frames])


func _move(side: Fleet, t: float) -> void:
	for i in side.bodies.size():
		var body := side.bodies[i]
		if not is_instance_valid(body):
			continue
		body.position = side.rests[i] + Vector3(sin(t * 1.3 + i), 0, cos(t * 0.9 + i)) * 0.8
		body.rotation = Vector3(0, sin(t + i) * 0.1, 0)
		if body.get_child_count() > 0 and body.get_child(0) is MeshInstance3D:
			(body.get_child(0) as Node3D).rotation = Vector3(sin(t * 2.0 + i) * 0.02, 0, 0)


func _volley(side: Fleet, shot: int) -> void:
	var factions := GUNS.keys()
	var from := "%s%d" % [factions[shot % 6], shot % 3]
	var to := "%s%d" % [factions[(shot + 1 + shot / 6) % 6], (shot / 2) % 3]
	if from == to or side.fx.ship(from).dead or side.fx.ship(to).dead:
		return
	var gun: Array = GUNS[factions[shot % 6]][(shot / 3) % 4]
	var hits := []
	for k in 4:
		hits.append({"shield": 6 if to.ends_with("1") else 0, "hull": 0 if to.ends_with("1") else 9 + k,
			"section": ["mid", "prow", "mid", "eng"][k], "crit": k == 3 and shot % 5 == 0})
	side.fx.volley(from, gun[0], to, {"weapon_id": gun[1], "slot": 0, "shots": [true, true, shot % 4 != 0, true], "hits": hits,
		"quad": shot % 4})


# Worker jobs and the wall-clock share of mesh work end whenever this PC lets them. Both sides finish theirs between steps.
func _settle(fx) -> void:
	for wait in 4000:
		var busy := false
		for tid in fx._death_cut_tasks:
			busy = busy or not WorkerThreadPool.is_task_completed(tid)
		for job in fx._shield_jobs.values():
			busy = busy or not WorkerThreadPool.is_task_completed(job["task"])
		for tid in fx._scrap_tasks:
			busy = busy or not WorkerThreadPool.is_task_completed(tid)
		for ship in fx.ships.values():
			busy = busy or (int(ship._dmg_task) >= 0 and not WorkerThreadPool.is_task_completed(ship._dmg_task))
		if not busy:
			break
		OS.delay_msec(1)
	for pass_i in 64:
		if fx._damage_ready.is_empty() and fx._piece_builds.is_empty() and fx._surface_warm.is_empty():
			return
		fx._step_mesh_work(Time.get_ticks_usec() + 1_000_000)


# Everything one step leaves for the renderer, a hash a section.
func _state(side: Fleet) -> Dictionary:
	var fx = side.fx
	var out := {"rng": fx.rng.state, "clock": fx.now}
	var rows := []
	for key in fx.pools:
		var pool = fx.pools[key]
		if key == "plate":
			rows.append([key, pool.emitted, pool.uploads, pool.particles, pool.mi.multimesh.visible_instance_count])
		else:
			rows.append([key, pool.emitted, pool.uploads, pool.head, pool.last_packet])
	out["pools"] = _hash(rows)
	rows = []
	for key in fx.flip_batches:
		var batch = fx.flip_batches[key]
		if batch.ok:
			rows.append([key, batch.slots.count, batch.slots.emitted, batch.slots.ends, batch.mm.buffer, batch.mm.visible_instance_count,
				batch.node.visible])
	out["flipbooks"] = _hash(rows)
	out["gas"] = _hash([fx.gas_batch._ends, fx.gas_batch._held, fx.gas_batch.emitted, fx.gas_batch.mm.buffer, fx.gas_batch.node.visible])
	rows = []
	for light: OmniLight3D in fx._lpool + fx._tpool:
		rows.append([light.visible, light.light_energy, light.position, light.light_color, light.omni_range, light.shadow_enabled])
	out["lights"] = _hash(rows)
	out["smoke picks"] = _hash([fx._smoke_last_lpos, fx._smoke_last_lcol, fx.smoke_uploads, fx._smoke_held, fx._smoke_nodes.size()])
	rows = []
	var uniforms := []
	for node: GeometryInstance3D in side.place.find_children("*", "GeometryInstance3D", true, false):
		rows.append([node.global_transform, node.visible])
		var mat := node.material_override as ShaderMaterial
		if mat != null and fx.is_ancestor_of(node):
			for uniform in CARD_UNIFORMS:
				uniforms.append(mat.get_shader_parameter(uniform))
	out["nodes"] = _hash(rows)
	out["uniforms"] = _hash(uniforms)
	rows = []
	for id in fx.ships:
		var ship = fx.ships[id]
		if not ship.gone and is_instance_valid(ship.root):
			rows.append([id, ship.xf(), ship.dead, ship.last_displayed_contact_frame])
	out["ships"] = _hash(rows)
	rows = []
	for wreck in fx.dstate.get("wrecks", []):
		rows.append([wreck["nodes"].size(), wreck.get("settled")])
		for fire in wreck["fires"]:
			var piece = fire.get("node")
			rows.append([fire.get("vel"), fire.get("ang"), fire.get("until"), piece.global_transform if is_instance_valid(piece) else null])
	out["wrecks"] = _hash(rows)
	out["lists"] = str(ENCOUNTER_LISTS.map(func(key): return [key, fx.dstate.has(key), (fx.dstate.get(key, []) as Array).size()]))
	return out


func _hash(value: Variant) -> int:
	return hash(var_to_bytes(value))


func _check_wings(side: Fleet) -> void:
	var fx = side.fx
	var ids := func() -> Array: return WEAP._wings(fx).map(func(ship): return ship.id)
	var before: Array = ids.call()
	_check(before.size() == 6 and WEAP._wings(fx) == WEAP._wings(fx), "all six wings are found among the hulls")
	fx.remove_ship("meridian_wing")
	_check(ids.call() == before.filter(func(id): return id != "meridian_wing"), "a wing that leaves leaves the list")
	var again := _wing(side, "meridian_wing", "meridian")
	side.bodies.append(again)
	side.rests.append(Vector3.ZERO)
	_check(ids.call().has("meridian_wing") and ids.call().size() == 6, "a wing that arrives joins it")


# ---------------------------------------------------------------- each buffer on its own

func _check_gas(old: Fleet, new: Fleet) -> void:
	var same := true
	var spent := [0, 0]
	var start: float = maxf(old.fx.now, new.fx.now)
	for side: Fleet in [old, new]:
		side.fx.gas_batch.clear()
	for frame in 600:
		var now := start + frame * DT
		for i in 2:
			var gas = [old, new][(frame + i) % 2].fx.gas_batch
			if frame % 40 == 0 and frame < 300:
				for k in 9:
					gas.emit("sunward", Vector3(k, 0, frame), Vector3.UP, now, 6.0, 1.0 + 0.4 * k, 0.8, Vector3.RIGHT, 0.5, 1.0, k % 2 == 0)
			var from := Time.get_ticks_usec()
			gas.flush(now)
			spent[(frame + i) % 2] += Time.get_ticks_usec() - from
		var a = old.fx.gas_batch
		var b = new.fx.gas_batch
		same = same and a._ends == b._ends and a._held == b._held and a.node.visible == b.node.visible and a.mm.buffer == b.mm.buffer
	_check(same and new.fx.gas_batch._held == 0 and new.fx.gas_batch.emitted > 0, "gas puffs park on the same frame either way")
	_time("gas", spent[0], spent[1], 600)


func _slots(gather: bool) -> FLIPS.Slots:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.instance_count = 96
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	world.add_child(node)
	var slots := FLIPS.Slots.new(mm, node)
	slots.gather = gather
	return slots


func _check_flipbooks() -> void:
	var both: Array[FLIPS.Slots] = [_slots(false), _slots(true)]
	var draw := RandomNumberGenerator.new()
	draw.seed = 7
	var spent := [0, 0]
	var wrong := ""
	var filled := 0
	for frame in 400:
		var now := frame * DT
		var born := []
		# quiet, a steady fight, and a salvo that overfills the batch several times over
		for k in ([0, 3, 40][frame / 40 % 3] if frame < 330 else 0):
			born.append([Transform3D(Basis(Vector3(draw.randf(), 0, 1), Vector3.UP, Vector3.BACK), Vector3(k, frame, 0)),
				Color(draw.randf(), 1, 0, 0), Color(now, draw.randf(), 1, 1), now + draw.randf() * 0.7])
		for i in 2:
			var at := (frame + i) % 2
			var from := Time.get_ticks_usec()
			for row in born:
				both[at].emit(row[0], row[1], row[2], row[3])
			both[at].flush(now, 0.1)
			spent[at] += Time.get_ticks_usec() - from
		var a := both[0]
		var b := both[1]
		filled = maxi(filled, a.count)
		if wrong.is_empty() and (a.count != b.count or a.ends != b.ends or a.next_end != b.next_end or a.mm.buffer != b.mm.buffer
				or a.rows != b.rows or a.mm.visible_instance_count != b.mm.visible_instance_count
				or a.node.visible != b.node.visible or a.live(now) != b.live(now)):
			wrong = "frame %d, %d and %d alive" % [frame, a.count, b.count]
	_check(wrong.is_empty() and filled == 96 and both[1].count == 0 and both[1].mm.buffer.size() == 96 * FLIPS.Slots.FLOATS,
		"flipbook buffers match to the byte, idle, busy and overfull %s" % wrong)
	_time("flipbook", spent[0], spent[1], 400)
	for slots in both:
		slots.node.queue_free()


func _check_fragments(old: Fleet, new: Fleet) -> void:
	var pools: Array[SentPool] = []
	for fleet: Fleet in [old, new]:
		var mat: ShaderMaterial = fleet.fx.mat(SH.hit_fragment_code(FRAGMENTS.FINISH_SLOTS), 0, "", "hit fragments")
		pools.append(SentPool.new(384, mat, FRAGMENTS.FINISH_SLOTS, fleet.fx, FRAGMENTS.templates()[0], FRAGMENTS.atlas()))
	_check(not pools[0].keep_rows and pools[1].keep_rows, "a fragment pool follows its own effects node's switch")
	var draw := RandomNumberGenerator.new()
	draw.seed = 11
	var spent := [0, 0]
	var wrong := ""
	var filled := 0
	var sent := []
	for frame in 620:
		var now := frame * DT
		var long_lived := frame / 50 % 3 == 2   # none ends while these overfill the pool
		var born: Array[PackedFloat32Array] = []
		for k in ([0, 2, 9][frame / 50 % 3] if frame < 300 else 0):
			var piece := PackedFloat32Array()
			for value in 20:
				piece.append(draw.randf())
			piece[7] = now
			piece[11] = 4.0 + draw.randf() if long_lived else 0.2 + draw.randf() * 1.6
			born.append(piece)
		for i in 2:
			var at := (frame + i) % 2
			var mine := born.map(func(piece): return piece.duplicate())
			var from := Time.get_ticks_usec()
			for piece in mine:
				pools[at].emit(piece, {})
			pools[at].flush(now)
			spent[at] += Time.get_ticks_usec() - from
		filled = maxi(filled, pools[0].particles.size())
		if wrong.is_empty() and (pools[0].particles != pools[1].particles or pools[0].uploads != pools[1].uploads
				or pools[0].mi.multimesh.visible_instance_count != pools[1].mi.multimesh.visible_instance_count
				or pools[0].sent != pools[1].sent):
			wrong = "frame %d" % frame
		if frame == 120:
			sent = [pools[1].sent, pools[1].particles.duplicate(true)]
	# not only the same as each other: the rows sent are the living pieces in order, then zeros
	var table := PackedFloat32Array()
	for piece in sent[1]:
		table.append_array(piece)
	var used := table.size()
	table.resize(pools[1].cap * FRAGMENTS.DATA_COLUMNS * 4)
	_check(used > 0 and sent[0] == table.to_byte_array(), "the fragment table sent is the living pieces and zeros past them")
	_check(wrong.is_empty() and filled == pools[1].cap and pools[1].particles.is_empty(),
		"fragment tables match to the byte, filling, full and emptying %s" % wrong)
	_time("fragments", spent[0], spent[1], 620)


# 160 lit cards on 40 points under 24 moving lights; some move, some go back to the picture pool, one is made outside it.
func _check_smoke(old: Fleet, new: Fleet) -> void:
	var sides := [old, new]
	var cards := [[], []]
	var loose := []
	var spent := [0, 0]
	var wrong := ""
	var held := 0
	for at in 2:
		var fx = sides[at].fx
		fx._clear_smoke()
		for light: OmniLight3D in fx._lpool + fx._tpool:
			light.visible = false
		for i in 160:
			var card: MeshInstance3D = fx.picture("pass4_smoke", _smoke_card.bind(fx), "pass4_smoke")
			card.position = Vector3(i % 40 * 3.0 - 60.0, 0, 0)
			card.material_override.set_shader_parameter("velocity", Vector3(0, 0, 1.0) if i % 80 < 20 else Vector3.ZERO)
			card.material_override.set_shader_parameter("born", 0.0)
			cards[at].append(card)
		var own := MeshInstance3D.new()
		own.material_override = _smoke_card(fx)
		sides[at].place.add_child(own)
		fx.lit_smoke(own)
		loose.append(own)
	for frame in 120:
		for i in 2:
			var at := (frame + i) % 2
			var fx = sides[at].fx
			fx.now = 500.0 + frame * DT
			for k in 24:
				var light: OmniLight3D = fx._lpool[k]
				light.visible = frame < 100
				light.light_energy = 2.0 + k % 5
				light.omni_range = 18.0
				light.position = Vector3(k * 5.0 - 60.0 + sin(frame * 0.2 + k) * 4.0, 2, sin(frame * 0.1))
			if frame == 40:
				for k in range(0, 160, 7):
					var card: MeshInstance3D = cards[at][k]
					fx.free_picture(weakref(card), int(card.get_meta("pic_gen", -1)))
			if frame == 60:
				loose[at].visible = false
			fx.step_count += 1   # a new step: the lights are read again
			var from := Time.get_ticks_usec()
			fx._update_smoke()
			spent[at] += Time.get_ticks_usec() - from
		held = maxi(held, new.fx._smoke_held.count(1))
		if wrong.is_empty() and _smoke_state(old.fx) != _smoke_state(new.fx):
			wrong = "frame %d" % frame
	_check(wrong.is_empty() and held > 40, "%d stacked, moving and returned smoke cards take the same lights and uploads %s" % [held, wrong])
	_check(new.fx._smoke_nodes.size() == 160 - 23 and new.fx._smoke_held.count(1) == 0, "returned and hidden cards leave, and dark ones let go of their lights")
	_time("smoke cards", spent[0], spent[1], 120)


func _smoke_card(fx) -> ShaderMaterial:
	return fx.mat(SH.DEATH_FLIPBOOK, 2, "", "death_flipbook")


func _smoke_state(fx) -> Array:
	return [fx._smoke_last_lpos, fx._smoke_last_lcol, fx._smoke_held, fx._smoke_vel, fx._smoke_born, fx.smoke_uploads,
		fx._smoke_mats.map(func(mat): return [mat.get_shader_parameter("smoke_lpos"), mat.get_shader_parameter("smoke_lcol"),
			mat.get_shader_parameter("smoke_dyn_gain")])]


# ---------------------------------------------------------------- empty pools at rest

func _rested(fx) -> Array:
	return fx.pools.keys().filter(func(key): return fx.pools[key] is FX.RestPool and fx.pools[key].resting)


# What each pool is drawn with: its own material and layers, whatever its rest flag says.
func _drawn(fx) -> Dictionary:
	var out := {}
	for key in fx.pools:
		out[key] = [fx.pools[key].mi.material_override, fx.pools[key].mi.layers, fx.pools[key].mi.visible]
	return out


# A reinforcement's own warm-up, a step a frame. Each pass looks first at what the frame just gone drew with: in some of
# those the late watch is back on while the arrival's stand-ins are still in the picture.
func _arrive(fleet: Fleet, whole: Dictionary) -> Dictionary:
	var fx = fleet.fx
	var out := {"at_once": false, "frames": 0, "watched": 0, "own": 0}
	var look := func() -> void:
		if fx.get_node_or_null("fx_warm_arrival") != null:
			out["frames"] += 1
			out["watched"] += int(HULL.late_watch)
			out["own"] += int(_drawn(fx) == whole)
		fx.step(DT)
	process_frame.connect(look)
	_add(fleet, _hull(fleet, "eclipse0", "eclipse", "Cruiser"), Vector3(30, 0, 0))
	fx.warm_arrival(fx.ship("eclipse0"))   # the battle defers this to after the frame's step, so the next draw is its first
	out["at_once"] = _drawn(fx) == whole
	while fx.arrivals_pending():
		await process_frame
	process_frame.disconnect(look)
	return out


func _drawn_whole(seen: Dictionary) -> bool:
	return seen["at_once"] and seen["watched"] > 1 and seen["own"] == seen["frames"]


func _check_pools() -> void:
	HULL.reset_late()
	HULL.pause_late_watch()
	var place := Node3D.new()
	world.add_child(place)
	var fx = _effects("", 9, place)
	var fleet := Fleet.new()
	fleet.fx = fx
	fleet.place = place
	_add(fleet, _hull(fleet, "sunward0", "sunward", "Cruiser"), Vector3.ZERO)
	var whole := _drawn(fx)
	var resting := ["smk", "spr", "stk", "null", "shd", "dst"]
	fx.step(DT)
	_check(_drawn(fx) == whole, "before the warm-up every pool draws as itself")
	# the whole warm-up, a step a frame, as the battle runs it under its cover
	var seen := [0, 0]
	var watch := func() -> void:
		if not fx.warmed:
			fx.step(DT)
			seen[0] += 1
			seen[1] += int(_drawn(fx) == whole)
	process_frame.connect(watch)
	await fx.warmup(cam, 0)   # no frames drawn after it: the headless renderer never reports one
	process_frame.disconnect(watch)
	_check(fx.warmed and HULL.late_watch and seen[0] > 0 and seen[1] == seen[0],
		"every pool draws as itself in all %d frames of the warm-up" % seen[0])
	fx.now += 60.0
	fx.step(DT)
	_check(_rested(fx) == resting, "once the warm-up's own particles end every empty pool rests %s" % [_rested(fx)])
	_check(fx.pools["shd"].mi.layers == 0, "the opaque chips at rest are on no layer")
	# hiding a blended pool would reorder the others (see RestPool): it stays in the list, at its place, reading no screen
	var ring: ShaderMaterial = fx.pools["rng"].mi.material_override
	var screen := func(mat: ShaderMaterial) -> bool: return mat.shader.code.contains("hint_screen_texture")
	var placed := func(key: String) -> bool:
		var mi: MeshInstance3D = fx.pools[key].mi
		var mat: ShaderMaterial = mi.material_override
		return (mi.visible and mi.layers == whole[key][1] and mat != whole[key][0] and mat.shader == ring.shader
			and not screen.call(mat) and mat.render_priority == whole[key][0].render_priority)
	_check(screen.call(whole["dst"][0]) and ["smk", "spr", "stk", "null", "dst"].all(placed),
		"a blended pool at rest keeps its place and priority in the draw list and reads no screen")
	# each pool through its public call: itself at once, for as long as it lives, and at rest after
	var p := Vector3.ZERO
	var up := Vector3.UP
	var calls := {
		"smk": func(t, life): fx.spr(p, t, life, Color.WHITE, 1.0, 1.0, 2.0, 3),
		"spr": func(t, life): fx.spr(p, t, life, Color.WHITE, 1.0, 1.0, 2.0, 1),
		"stk": func(t, life): fx.stk(p, t, life, Color.WHITE, 1.0, 1.0, 0.1, 1, up),
		"null": func(t, life): fx.null_trace(p, up, t, life - 0.70, Color.WHITE, 1.0),
		"shd": func(t, life): fx.shd(p, t, life, up, 1.0, 1.0),
		"dst": func(t, life): fx.dst(p, t, life, 1.0, 2.0, 0, 0.5),
	}
	var bad := []
	for key in calls:
		calls[key].call(fx.now + 0.3, 0.9)   # born a little later, as most are
		var others := resting.filter(func(other): return other != key)
		if _rested(fx) != others or _drawn(fx)[key] != whole[key]:
			bad.append([key, "not itself at once", _rested(fx)])
		if absf(fx.pools[key].ends - (fx.now + 1.2)) > 0.001:
			bad.append([key, "ends at %.4f, not %.4f" % [fx.pools[key].ends, fx.now + 1.2]])
		var until: float = fx.now + 1.2
		while fx.now < until:
			fx.step(DT)
			if fx.now < until and _drawn(fx)[key] != whole[key]:
				bad.append([key, "at rest %.3f s early" % (until - fx.now)])
		for i in 5:
			fx.step(DT)
		if not key in _rested(fx):
			bad.append([key, "not at rest when empty"])
	_check(bad.is_empty(), "each pool is itself from its first emit to its last particle's end, then rests %s" % [bad])
	# a longer particle emitted first keeps the pool drawn past a shorter, later one, and a looping one keeps it for good
	fx.dst(p, fx.now, 2.0, 1.0, 2.0, 0, 0.5)
	fx.dst(p, fx.now, 0.1, 1.0, 2.0, 0, 0.5)
	for i in 60:
		fx.step(DT)
	_check(not "dst" in _rested(fx), "the last to end decides, not the last emitted")
	var loops := FX.RestPool.new(4, fx.mat(SH.RING), place, "loops", FX.POOLS.quad_shape()).idle_as(fx.mat(SH.RING))
	loops.emit(FX.POOLS.pack(Vector4(0, 0, 0, fx.now), Vector4(0, 1, 0, 0.1), Vector4.ONE, Vector4.ONE, Vector4(0.5, 0, 0, 0)))
	loops.rest(fx.now + 1000.0)
	_check(not loops.resting, "a looping particle never ends")
	# another warm-up under way (an arrival's, a kept stage's): all themselves until it is over
	HULL.pause_late_watch()
	fx.step(DT)
	_check(_drawn(fx) == whole, "a later warm-up draws every pool as itself again")
	HULL.start_late_watch()
	fx.now += 10.0
	fx.step(DT)
	_check(_rested(fx) == resting, "and they rest when it ends")
	_check(HULL.late_shader_count() == 0, "no shader is made late (%s)" % [HULL.late_shader_names()])
	for i in 2:   # out and back again, so the arrival meets pools a fight has used
		fx.dst(p, fx.now, 0.1, 1.0, 2.0, 0, 0.5)
		fx.shd(p, fx.now, 0.1, up, 1.0, 1.0)
		fx.step(DT)
		fx.now += 1.0
		fx.step(DT)
	_check(_rested(fx) == resting, "the pools rest again after each use")
	var late := HULL.late_shader_count()
	var seen_new: Dictionary = await _arrive(fleet, whole)
	_check(_drawn_whole(seen_new), "every pool draws as itself from an arrival's start through all its frames %s" % seen_new)
	var arrival_late := HULL.late_shader_count() - late
	fx.now += 10.0
	fx.step(DT)
	_check(_rested(fx) == resting, "and they rest once the arrival is in %s" % [_rested(fx)])
	# the wait for the render thread is timed only when the bench asks
	fx.prof_take()
	fx.step(DT)
	_check(not fx.prof_take().has("force_sync"), "the step does not wait for the render thread by itself")
	fx.probe_sync = true
	fx.step(DT)
	_check(fx.prof_take().has("force_sync"), "the bench's probe times that wait")
	fx.probe_sync = false
	# parked for the title and back for the next battle
	fx.park_encounter()
	_check(_drawn(fx) == whole, "parking gives every pool itself back")
	fx.reset_encounter()
	fx.step(DT)
	_check(_drawn(fx) == whole, "the next battle draws them until its own warm-up is over")
	fx.cover_warm_done()
	HULL.start_late_watch()
	fx.step(DT)
	_check(_rested(fx) == resting, "then they rest again")
	fx.release(false)
	place.queue_free()
	await process_frame
	var before_place := Node3D.new()
	world.add_child(before_place)
	var before = _effects("0", 9, before_place)
	before.warmed = true
	HULL.start_late_watch()
	before.step(DT)
	_check(_rested(before).is_empty() and before.pools["dst"].mi.layers != 0, "VS_LOSSLESS_PERF4=0 leaves every pool drawn as itself")
	before.cover_warm_done()
	var plain := Fleet.new()
	plain.fx = before
	plain.place = before_place
	late = HULL.late_shader_count()
	var seen_old: Dictionary = await _arrive(plain, _drawn(before))
	_check(_drawn_whole(seen_old) and HULL.late_shader_count() - late == arrival_late,
		"an arrival draws the same way there, with as many late shaders %s" % [[seen_old, arrival_late]])
	before.release(false)
	before_place.queue_free()
	HULL.pause_late_watch()


# ---------------------------------------------------------------- the renderer never meets a freed material (issue 4319)

# Rest, wake, park and reset, with the renderer taking every change in between.
func _check_pool_swaps() -> void:
	var before := renderer_log.null_materials
	var place := Node3D.new()
	world.add_child(place)
	var fx = _effects("", 9, place)
	await process_frame
	var swaps := 0
	for i in 4:
		for key in fx.pools:
			if fx.pools[key] is FX.RestPool:
				fx.pools[key].rest(fx.now + 1000.0)
				swaps += int(fx.pools[key].resting)
		await process_frame
		if i % 2 == 0:
			fx._wake_pools()
		else:
			fx.park_encounter()
			fx.reset_encounter()
		await process_frame
	_check(swaps == 24 and renderer_log.null_materials == before, "%d pool rests, woken, parked and reset, meet no freed material" % swaps)
	fx.release(false)
	place.queue_free()
	await process_frame


# A node holding the only ref to its surface paint, as a wreck's rooms and a warm-up's stand-ins do. The mesh lives on,
# as theirs do in the caches: with the mesh gone too the renderer has no surface to ask about.
func _painted(parent: Node, mesh: Mesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	parent.add_child(mi)
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	return mi


# In a call of its own: a caller's leftover temporary would hold the paint and hide the fault.
func _paint_of(mi: MeshInstance3D) -> WeakRef:
	return weakref(mi.get_surface_override_material(0))


# Each delete is a frame's only one: any other instance freed first would settle the renderer's list and hide the fault.
func _check_paint_outlives() -> void:
	var place := Node3D.new()
	world.add_child(place)
	var fx = _effects("", 9, place)
	var mesh := BoxMesh.new()
	var hulk := Node3D.new()
	fx.phys_root.add_child(hulk)
	_painted(hulk, mesh)
	var stand_ins := Node3D.new()
	fx.add_child(stand_ins)
	_painted(stand_ins, mesh)
	await process_frame
	var before := renderer_log.null_materials
	hulk.queue_free()
	await process_frame
	await process_frame
	_check(renderer_log.null_materials == before, "a wreck deleted during the battle takes its paint after its instance")
	before = renderer_log.null_materials
	stand_ins.queue_free()
	await process_frame
	await process_frame
	_check(renderer_log.null_materials == before, "a warm-up's stand-in does too")
	var gone := _painted(fx, mesh)
	var paint := _paint_of(gone)
	before = renderer_log.null_materials
	gone.queue_free()
	await process_frame
	await process_frame
	_check(renderer_log.null_materials == before and paint.get_ref() == null, "a mesh straight under the effects does too, and its paint is not kept past it")
	var moved := _painted(fx, mesh)
	fx.remove_child(moved)
	_check(not moved.has_meta("fx_surface_paint"), "a node only moving keeps nothing extra")
	fx.phys_root.add_child(moved)
	await process_frame
	before = renderer_log.null_materials
	fx.park_encounter()
	moved.free()   # as main clears a kept stage
	await process_frame
	_check(renderer_log.null_materials == before, "a wreck cleared from a parked stage does too")
	fx.reset_encounter()
	_painted(fx, mesh)
	await process_frame
	before = renderer_log.null_materials
	place.queue_free()   # as a battle leaves: the effects node releases itself on the way out
	await process_frame
	await process_frame
	_check(renderer_log.null_materials == before, "a battle that leaves with wrecks in it does too")
	await _check_warm_cut_short(mesh, true)
	await _check_warm_cut_short(mesh, false)


# A battle left in the middle of its warm-up: draws still out of the tree, in a wreck's dark paint that parking lets go of.
func _check_warm_cut_short(mesh: Mesh, waiting: bool) -> void:
	var place := Node3D.new()
	world.add_child(place)
	var fx = _effects("", 9, place)
	var off := Node3D.new()
	var draw := _painted(off, mesh)
	draw.set_surface_override_material(0, fx.dark_interior(StandardMaterial3D.new()))
	if waiting:
		off.remove_child(draw)
		off.free()
		fx._warm_parked = [[draw, place]]
	else:
		fx._warm_off_tree = off
	fx.park_encounter()
	await process_frame
	var before := renderer_log.null_materials
	place.queue_free()
	await process_frame
	await process_frame
	_check(renderer_log.null_materials == before and not is_instance_valid(draw),
		"a battle left mid warm-up does too, its draw %s" % ("waiting to enter the tree" if waiting else "under the unfinished root"))


# ---------------------------------------------------------------- the 24-ship bench

func _check_bench() -> void:
	var args := PackedStringArray(["--out", "x", "--commit", "a".repeat(40), "--mode", "stress", "--resolution", "2560x1440"])
	_check(not RECEIPT.parse(args).is_empty() and not RECEIPT.parse(args).has("probe-sync"), "the bench's sync probe is off by default")
	_check(RECEIPT.parse(args + PackedStringArray(["--probe-sync"])).get("probe-sync") == true
		and RECEIPT.parse(args + PackedStringArray(["--probe-sync", "0", "--gate-5f"])).get("probe-sync") == false
		and RECEIPT.parse(args + PackedStringArray(["--probe-sync", "maybe"])).is_empty(), "--probe-sync parses as --gate-5f does")
	var gfx := FX.new()
	var spans := {"world.step": 900, "battle.marks_and_plates": 40, "ship.idle[p1/CC-01]": 5, "ship.idle[e2/BB-03]": 7}
	var row := BENCH.sample(root.get_viewport_rid(), gfx, BENCH.pipelines(), "combat", 0, 16.0, [], {}, 40, spans)
	gfx.free()
	_check(row["cpu_usec"] == spans, "a frame's row keeps every span, each ship's own included")
	var bare := row.duplicate()
	bare.erase("cpu_usec")
	var sums: Dictionary = RECEIPT.summarize([row, row.duplicate(), bare])["combat"]["cpu_usec"]
	_check(sums == {"world.step": 1800, "battle.marks_and_plates": 80, "ship.idle": 24}, "the summary adds the ships up by kind %s" % sums)
