extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1466 (Astra pass 2 on 20f34d01, findings 3, 1 and 2): wreck debris physics. Box stand-ins, no ship files:
#   1. settled plates: with every plate at rest the physics space sleeps (issue 1279's gate); a hull collider moving
#      through the plates wakes it and shoves a plate aside (Astra's probe: 0 units with the gate, 4 with the space
#      awake); a hull moving far from every plate, and a lone hull on an empty board, leave the space asleep;
#   2. a wreck's main pieces in a blocked hex (issue 1236, Ryan Nov 22): kept at real size, never pulled together or
#      removed, braked to rest close to where they parted;
#   3. the kill slow motion: plates thrown during it launch at the effect clock's speed, and plates in flight slow and
#      speed back up with the clock by the same ratio as a released wreck section;
#   4. issue 4441, Ryan's Playtest 9 pick (wrecks: keep, replacing 4135's pick 2A): a wreck the battle did not anchor stays
#      solid and at real size. It darkens, sinks below the ships and rests there until its ship rises or the battle ends. An
#      anchored cruiser wreck stays on the battle plane, cools for good and rests inside its hex;
#   5. every death has its own number, so what an old wreck leaves behind cannot touch a ship with the same id that rose
#      or died again;
#   6. an Eclipse hull that will rise leaves one violet "Rises next round" marker, gone the moment it is back.
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "wreck_contact_check", 240.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)
	print(("  ok   " if ok else "  FAIL ") + why)


func _fx(world: Node3D):
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0})
	return fx


func _hull(world: Node3D, at: Vector3) -> AnimatableBody3D:
	# as DEATH.add_collider makes it (layer, mask, group), with a box for the convex hull
	var body := AnimatableBody3D.new()
	body.sync_to_physics = false
	body.collision_layer = DEATH.HULL_LAYER
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3, 2, 3)
	cs.shape = box
	body.add_child(cs)
	body.add_to_group(DEATH.HULL_GROUP)
	world.add_child(body)
	body.global_position = at
	return body


func _frames(fx, n: int, mover: Node3D = null, step := Vector3.ZERO) -> void:
	for i in n:
		fx.step(1.0 / 60.0)
		if mover != null: mover.global_position += step
		await physics_frame


func _all_asleep(fx) -> bool:
	for b in fx.dstate["debris"]:
		if not (b as RigidBody3D).sleeping: return false
	return true


func _settled_plates(fx, world: Node3D) -> void:
	DEATH.spawn_debris(fx, Vector3(0, 0, 0), Vector3.ZERO, 6, 0.5)
	var end := Time.get_ticks_msec() + int((DEATH.DEBRIS_REST_S + 1.5) * 1000.0)
	while Time.get_ticks_msec() < end:
		await _frames(fx, 1)


# 1. a moving hull wakes the space near settled plates
func _contact(world: Node3D) -> void:
	var fx = _fx(world)
	var lone := _hull(world, Vector3(400, 0, 400))
	await _frames(fx, 40, lone, Vector3(0.1, 0, 0))
	check(not fx._phys_awake, "a lone moving hull on an empty board leaves the space asleep")
	lone.queue_free()
	await _settled_plates(fx, world)
	check(_all_asleep(fx), "every plate has come to rest")
	check(not fx._phys_awake, "the space sleeps once every plate is at rest")
	# a hull moving well clear of the plates
	var far := _hull(world, Vector3(-60, 0, 60))
	await _frames(fx, 40, far, Vector3(0.1, 0, 0))
	check(not fx._phys_awake, "a hull moving 60 units from the plates leaves the space asleep")
	far.queue_free()
	# a hull driven straight through the nearest plate, at a ship's travel pace (12 units a second)
	var plate: RigidBody3D = fx.dstate["debris"][0]
	for b in fx.dstate["debris"]:
		if (b as RigidBody3D).global_position.length() < plate.global_position.length(): plate = b
	var p0 := plate.global_position
	var hull := _hull(world, p0 + Vector3(-12, 0, 0))
	var woke := false
	for i in 150:
		await _frames(fx, 1, hull, Vector3(0.2, 0, 0))
		woke = woke or bool(fx._phys_awake)
	var moved := plate.global_position.distance_to(p0)
	print("WRECK_CONTACT plate moved %.2f units as the hull crossed it" % moved)
	check(woke, "a hull moving through settled plates wakes the physics space")
	check(moved > 1.0, "the crossing hull shoves the settled plate aside (%.2f units)" % moved)
	# the hull parks; the knocked plates settle and the space sleeps again
	var end := Time.get_ticks_msec() + int((DEATH.DEBRIS_REST_S + 1.5) * 1000.0)
	while Time.get_ticks_msec() < end:
		await _frames(fx, 1)
	check(not fx._phys_awake, "with the hull parked and the plates at rest again the space sleeps")
	hull.queue_free()
	fx.queue_free()
	await process_frame


func _section(fx, at: Vector3, length := 6.0) -> RigidBody3D:
	var rb := RigidBody3D.new()
	rb.gravity_scale = 0.0
	rb.axis_lock_linear_y = true
	rb.collision_layer = DEATH.DEBRIS_LAYER
	rb.collision_mask = DEATH.HULL_LAYER
	rb.freeze = true
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, 2, 3)
	cs.shape = box
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.name = "mesh"
	var bm := BoxMesh.new()
	bm.size = Vector3(length, 2, 3)
	mi.mesh = bm
	rb.add_child(mi)
	fx.phys_root.add_child(rb)
	rb.global_position = at
	return rb


func _in_jolt(rb: RigidBody3D) -> bool:
	return not rb.freeze and rb.process_mode != Node.PROCESS_MODE_DISABLED


# 2. a wreck's main pieces in a blocked hex (Ryan, Nov 22: no shrinking, no folding one half into the other, nothing
# vanishing): two halves parting at 3 units a second, and spinning, keep their real size, are not pulled together or removed, and come
# to rest a short way from where they parted
func _brake(world: Node3D) -> void:
	var fx = _fx(world)
	var c := Vector3(50, 0, 50)
	DEATH.anchor_wreck(fx, "w1", c, 8.0)
	var a := _section(fx, c + Vector3(-6, 0, 0), 12.0)
	var b := _section(fx, c + Vector3(6, 0, 0), 12.0)
	var wk := {"id": "w1", "t0": fx.now, "nodes": [a, b], "mats": [], "lights": [], "fires": [], "speed": 1.0, "frags": [], "heat_births": {}, "cut_events": []}
	fx.dstate["wrecks"].append(wk)
	DEATH._release_section(fx, wk, a, Vector3(-3, 0, 0), Vector3(0.4, 1.5, 0.8), [], 24.0, true, 0)
	DEATH._release_section(fx, wk, b, Vector3(3, 0, 0), Vector3(0.6, -1.2, 0.0), [], 24.0, true, 1)
	var gap0: float = DEATH.leash_centre(a).distance_to(DEATH.leash_centre(b))
	var end_t: float = fx.now + DEATH.LEASH_SETTLED + 2.0
	while fx.now < end_t:
		await _frames(fx, 1)
	var gap: float = DEATH.leash_centre(a).distance_to(DEATH.leash_centre(b))
	var spd := 0.0
	var turn := 0.0   # Artoo on PR 1737: they start turning (no story damping here) and must stop turning too
	for nd in [a, b]:
		if not (nd as RigidBody3D).freeze:
			spd = maxf(spd, (nd as RigidBody3D).linear_velocity.length())
			turn = maxf(turn, (nd as RigidBody3D).angular_velocity.length())
	for f in wk["fires"]:
		if f.has("vel"): spd = maxf(spd, (f["vel"] as Vector3).length())
		if f.has("ang"): turn = maxf(turn, (f["ang"] as Vector3).length())
	var k: float = (a.get_node("mesh") as MeshInstance3D).transform.basis.get_scale().x
	print("WRECK_CONTACT brake: gap %.2f to %.2f, fastest %.2f, turn %.2f, scale %.2f, both kept %s" % [gap0, gap, spd, turn, k, is_instance_valid(a) and is_instance_valid(b)])
	check(is_instance_valid(a) and is_instance_valid(b) and wk["nodes"].size() == 2, "both halves are kept")
	check(is_equal_approx(k, 1.0), "at their real size (scale %.2f)" % k)
	check(gap >= gap0, "they are never pulled toward each other (gap %.2f, at the part %.2f)" % [gap, gap0])
	check(gap <= gap0 + 8.0, "a brake stops them close to where they parted (gap %.2f)" % gap)
	check(spd < 0.3, "and they come to rest (fastest %.2f)" % spd)
	check(turn < 0.3, "and stop turning, though released spinning (fastest turn %.2f rad/s)" % turn)
	fx.queue_free()
	await process_frame


# the mean speed of plates from..to in the pool (one throw each)
func _mean_speed(fx, from: int, to: int) -> float:
	var s := 0.0
	for i in range(from, to):
		s += (fx.dstate["debris"][i] as RigidBody3D).linear_velocity.length()
	return s / maxf(to - from, 1)


# 3. plates keep pace with the kill slow motion
func _slowmo(world: Node3D) -> void:
	var fx = _fx(world)
	# launch: the same throw at full speed and in the slow beat
	fx.rng.seed = 7
	DEATH.spawn_debris(fx, Vector3(0, 0, -200), Vector3.ZERO, 8, 0.5)
	var full := _mean_speed(fx, 0, 8)
	fx.kill_slowmo = true
	fx.death_slowmo()
	for i in 6: fx.step(1.0 / 60.0)
	var spd: float = fx.anim_speed()
	fx.rng.seed = 7
	DEATH.spawn_debris(fx, Vector3(0, 0, -200), Vector3.ZERO, 8, 0.5)
	var slow := _mean_speed(fx, 8, 16)
	print("WRECK_CONTACT launch: full %.2f, slow %.2f at clock %.2f" % [full, slow, spd])
	check(spd < 0.5, "the kill slow motion has slowed the effect clock (%.2f)" % spd)
	check(absf(slow / full - spd) < 0.02, "a plate thrown in the slow beat launches at the clock's speed (%.2f of full)" % (slow / full))
	# in flight: the clock eases back up and the plates speed up by the same ratio as a released section
	var sec := _section(fx, Vector3(0, 0, -300))
	var wk := {"id": "s1", "t0": fx.now, "nodes": [sec], "mats": [], "lights": [], "fires": [], "speed": fx.anim_speed(), "frags": [], "heat_births": {}, "cut_events": []}
	fx.dstate["wrecks"].append(wk)
	DEATH._release_section(fx, wk, sec, Vector3(4, 0, 0), Vector3.ZERO, [], 6.0, true, 0)
	var p0 := _mean_speed(fx, 8, 16)
	var s0 := sec.linear_velocity.length()
	var c0: float = fx.anim_speed()
	var end := Time.get_ticks_msec() + 900
	while Time.get_ticks_msec() < end:
		fx.step(1.0 / 60.0)
		await physics_frame
	var c1: float = fx.anim_speed()
	var pr := _mean_speed(fx, 8, 16) / maxf(p0, 1e-6)
	var sr := sec.linear_velocity.length() / maxf(s0, 1e-6)
	print("WRECK_CONTACT in flight: clock %.2f to %.2f, plates x%.2f, section x%.2f" % [c0, c1, pr, sr])
	check(c1 > c0 + 0.3, "the clock eased back after the beat")
	check(absf(pr - sr) < 0.05 and absf(pr - c1 / c0) < 0.05, "plates in flight follow the clock as the section does")
	# Artoo on PR 1476: on a speed-change step a plate thrown before DEATH.update is already at the new speed and must not
	# be scaled again, while a plate already in flight is. The step's order, by hand: clock change, a throw, the update.
	var held: RigidBody3D = fx.dstate["debris"][8]
	var hv := held.linear_velocity.length()
	fx._speed = 0.5
	DEATH.spawn_debris(fx, Vector3(0, 0, -400), Vector3.ZERO, 1, 0.5)
	var fresh: RigidBody3D = fx.dstate["debris"][fx.dstate["debris"].size() - 1]
	var fv := fresh.linear_velocity.length()
	DEATH._debris_speed(fx)
	print("WRECK_CONTACT speed step: held x%.3f (want %.3f), fresh x%.3f (want 1)" % [held.linear_velocity.length() / maxf(hv, 1e-6), 0.5 / c1, fresh.linear_velocity.length() / maxf(fv, 1e-6)])
	check(absf(held.linear_velocity.length() / maxf(hv, 1e-6) - 0.5 / c1) < 0.01, "a plate in flight is scaled once on a speed-change step")
	check(absf(fresh.linear_velocity.length() / maxf(fv, 1e-6) - 1.0) < 0.001, "a plate thrown on that step at the new speed is not scaled again")
	fx.queue_free()
	await process_frame


# Effect-clock steps for the wreck lives below: headless frames, not the 60 a second the physics frames are paced at.
func _steps(fx, n: int) -> void:
	for i in n:
		fx.step(1.0 / 60.0)
		await process_frame


# A box hull with authored seams, as breakup_check.gd builds it.
func _seamed(fx, world: Node3D, id: String, faction: String, cls: String, at := Vector3.ZERO, length := 8.0, joints := [0.6]):
	var holder := Node3D.new()
	world.add_child(holder)
	holder.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length * 0.15, length * 0.25)
	box.subdivide_width = 23
	box.subdivide_height = 2
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var seams: Array = []
	for x: float in joints: seams.append({"p": [x, 0.0, 0.0], "n": [1.0, 0.0, 0.0]})
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": seams, "interior_materials": [], "machines": []})
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0})
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 30000:
		await _steps(fx, 1)
		if (fx.ship(id).get_meta("cut_job", {}) as Dictionary).get("built", false): break
	return fx.ship(id)


func _wreck(fx, id: String) -> Dictionary:
	for w: Dictionary in fx.dstate.get("wrecks", []):
		if w["id"] == id: return w
	return {}


# Steps until the ship has split and hands back its wreck.
func _split(fx, id: String) -> Dictionary:
	for i in 60 * 8:
		await _steps(fx, 1)
		var w := _wreck(fx, id)
		if not w.is_empty(): return w
	return {}


func _skins(w: Dictionary) -> Array:
	var out: Array = []
	for nd in w["nodes"] + w["frags"]:
		if is_instance_valid(nd): DEATH._collect_skins(nd, out)
	return out


func _paint(node) -> Dictionary:
	var out := {}
	var skins: Array = []
	if is_instance_valid(node): DEATH._collect_skins(node, skins)
	for mi: MeshInstance3D in skins:
		if mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as ShaderMaterial
			if m != null and m.get_shader_parameter(&"hull_albedo") is Color: out[m] = m.get_shader_parameter(&"hull_albedo")
	return out


# 4. the wreck that lies low
func _clear_wreck(world: Node3D) -> void:
	for spec in [["hullbreakers", "Frigate"], ["glasswrights", "Destroyer"], ["chorus", "Frigate"], ["meridian", "Cruiser"]]:
		var tag := "%s %s" % spec
		var fx = _fx(world)
		var s = await _seamed(fx, world, "low", spec[0], spec[1])
		var live = await _seamed(fx, world, "live", spec[0], spec[1], Vector3(0.0, 0.0, 40.0))
		fx.death(s.id, "blast")
		var w := await _split(fx, "low")
		check(not w.is_empty() and w["fate"] == "clear", "%s: a wreck nobody anchored lies low" % tag)
		if w.is_empty(): continue
		var t0 := float(w["t0"])
		var parts: Array = w["nodes"] + w["frags"]
		var sizes := {}
		var paint := {}
		for nd: Node3D in parts:
			sizes[nd] = nd.global_basis.get_scale()
			paint.merge(_paint(nd))
		var skins := _skins(w)
		var whole := true
		var solid := true
		var level := true
		var held := false
		var hottest := 1.0
		var high := {}
		# the first goes on until its wreck is off the books, the rest until they have sunk
		var to_rest: bool = spec[0] == "hullbreakers"
		var last: float = DEATH.WRECK_SETTLE_AGE + 1.0 if to_rest else BREAKUP.CLEAR_LIFE_S + BREAKUP.CLEAR_SINK_S + 0.3
		while fx.now < t0 + last:
			await _steps(fx, 3)
			var age: float = fx.now - t0
			for nd in parts:
				whole = whole and is_instance_valid(nd) and (nd.global_basis.get_scale() as Vector3).is_equal_approx(sizes[nd])
				if not is_instance_valid(nd): continue
				if age < BREAKUP.CLEAR_LIFE_S - 0.02 and nd in w["nodes"]: high[nd] = nd.global_position.y
			for mi in skins: solid = solid and is_instance_valid(mi) and mi.transparency == 0.0 and mi.is_visible_in_tree()
			hottest = 0.0
			for m: ShaderMaterial in w["mats"]: hottest = maxf(hottest, float(m.get_shader_parameter("heat")))
			if age > 0.5 and age < 1.4: held = held or hottest == 1.0
			if age < BREAKUP.CLEAR_FADE_S:
				for m in paint: level = level and m.get_shader_parameter(&"hull_albedo") == paint[m]
		check(whole and solid and parts.size() >= 2 and not skins.is_empty(),
			"%s: every piece is still there %.1f s later, solid and at real size (%d parts)" % [tag, last, parts.size()])
		var dark := not paint.is_empty()
		for m in paint: dark = dark and absf((m.get_shader_parameter(&"hull_albedo") as Color).r - (paint[m] as Color).r * BREAKUP.CLEAR_SHADE) < 0.01
		check(level and dark, "%s: its plating keeps its paint until %.1f s, then goes dark (%d paints)" % [tag, BREAKUP.CLEAR_FADE_S, paint.size()])
		if not (w["mats"] as Array).is_empty() and not w["organic"]:
			check(held and hottest == 0.0, "%s: its torn faces hold full heat, then go cold (%.2f)" % [tag, hottest])
		var least := INF
		for nd in high: least = minf(least, float(high[nd]) - nd.global_position.y)
		check(least >= BREAKUP.CLEAR_SINK.x - 0.01 and least <= BREAKUP.CLEAR_SINK.y + 0.01, "%s: it sinks below the ships (%.2f units)" % [tag, least])
		if to_rest:
			var at: Array = parts.map(func(nd): return nd.global_position)
			await _steps(fx, 60)
			var drift := 0.0
			for i in parts.size(): drift = maxf(drift, (parts[i].global_position as Vector3).distance_to(at[i]))
			check(w["settled"] and w["laid"] and drift < 0.001, "%s: then it rests and costs nothing (moved %.4f in a second)" % [tag, drift])
		var live_fine: bool = not live.dead and not live.meshes.is_empty()
		for mi: MeshInstance3D in live.meshes:
			live_fine = live_fine and mi.transparency == 0.0 and mi.visible and is_equal_approx(mi.position.y, 0.0)
			if mi.mesh == null: continue
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i)
				var tone: Variant = m.get_shader_parameter(&"hull_albedo") if m is ShaderMaterial else (m.albedo_color if m is BaseMaterial3D else null)
				live_fine = live_fine and (tone == null or tone == Color.WHITE)
		check(live_fine, "%s: a live sister ship keeps its paint and its height" % tag)
		if spec[1] == "Frigate": fx.clear_wreck("low")
		else:
			for node: Node in fx.encounter_nodes(): node.free()   # the order battle.gd reset_encounter takes them in
			fx.reset_encounter()
		await _steps(fx, 2)
		var left := 0
		for nd in parts:
			if is_instance_valid(nd): left += 1
		check(_wreck(fx, "low").is_empty() and left == 0 and (spec[1] != "Frigate" or (w["retired"] and DEATH._plates_of(fx, int(w["gen"])).is_empty())),
			"%s: %s takes every piece away (%d left)" % [tag, "its ship's return" if spec[1] == "Frigate" else "the end of the battle", left])
		fx.queue_free()
		await process_frame


# 4. the wreck that stays
func _hulk(world: Node3D) -> void:
	# the second died well off its hex's middle, so its two halves have to come in
	for spec in [["sunward", 13.0, [-2.6, 2.6], 1.5], ["chorus", 13.0, [0.8], 6.5]]:
		var fx = _fx(world)
		fx.dstate["physics_on"] = false   # its sections move on the effect clock
		var s = await _seamed(fx, world, "hulk", spec[0], "Cruiser", Vector3(spec[3], 0.0, 0.5), spec[1], spec[2])
		var r := 8.0   # battle.gd's rest radius of a hex 10 to its corner
		fx.anchor_wreck(s.id, Vector3.ZERO, r)
		fx.death(s.id, "blast")
		var w := await _split(fx, "hulk")
		var t0 := float(w["t0"])
		for i in 60 * 20:
			if fx.now >= t0 + 17.0: break
			await _steps(fx, 1)
		var solid := true
		for mi: MeshInstance3D in _skins(w): solid = solid and mi.transparency == 0.0 and mi.is_visible_in_tree()
		check(w["fate"] == "hulk" and is_same(_wreck(fx, "hulk"), w) and solid, "%s cruiser in a blocked hex: its wreck stays whole" % spec[0])
		check(bool(w.get("cold", false)), "%s cruiser wreck: cold for good by 17 s" % spec[0])
		var over := 0.0
		for nd: Node3D in w["nodes"]:
			var at: Vector3 = DEATH.leash_centre(nd)
			over = maxf(over, Vector2(at.x, at.z).length() + DEATH.leash_half(nd) - 10.0)
		print("WRECK_CONTACT %s hulk: farthest tip %.2f past its hex" % [spec[0], over])
		check(over <= 10.0 * DEATH.HULK_OVERHANG + 0.35, "%s cruiser wreck rests within %.0f%% of its hex's edge (%.2f of 10)" % [
			spec[0], DEATH.HULK_OVERHANG * 100.0, over])
		fx.queue_free()
		await process_frame


# 5. one id, three lives: killed, back, killed again while the first wreck's clock would still have been running
func _generations(world: Node3D) -> void:
	var fx = _fx(world)
	var s = await _seamed(fx, world, "g", "eclipse", "Frigate")
	fx.death("g", "blast")
	var first := await _split(fx, "g")
	var t1 := float(first["t0"])
	await _steps(fx, 24)
	fx.clear_wreck("g")
	fx.remove_ship("g")
	s = await _seamed(fx, world, "g", "eclipse", "Frigate")
	check(first["retired"] and _wreck(fx, "g").is_empty(), "a ship that comes back takes its old wreck off the board at once")
	var root_id: int = s.root.get_instance_id()
	for i in 60 * 6:
		if fx.now > t1 + BREAKUP.CLEAR_LIFE_S + 0.4: break
		await _steps(fx, 1)
	var up: bool = is_instance_id_valid(root_id) and is_same(fx.ship("g"), s) and not s.dead
	for mi: MeshInstance3D in s.meshes: up = up and is_instance_valid(mi) and mi.is_visible_in_tree() and mi.transparency == 0.0
	check(up, "the old wreck's end never touches the ship that rose")
	fx.death("g", "blast")
	var second := await _split(fx, "g")
	check(int(second["gen"]) > int(first["gen"]), "each death has its own number (%d, then %d)" % [int(first["gen"]), int(second["gen"])])
	# an old wreck still on the board beside the new one: each keeps its own clock, and neither goes when the other lies down
	var stale := {"id": "g", "t0": fx.now - BREAKUP.CLEAR_LIFE_S + 0.1, "nodes": [], "frags": [], "mats": [], "lights": [],
		"fires": [], "speed": 1.0, "fate": "clear", "gen": int(first["gen"]), "heat_births": {}, "cut_events": []}
	(fx.dstate["wrecks"] as Array).push_front(stale)
	var t2 := float(second["t0"])
	while fx.now < t2 + BREAKUP.CLEAR_LIFE_S + 0.1: await _steps(fx, 1)
	var kept := 0
	for nd in second["nodes"]:
		if is_instance_valid(nd) and not nd.is_queued_for_deletion(): kept += 1
	check(stale.get("laid", false) and kept == (second["nodes"] as Array).size() and kept >= 2 and not second.get("laid", true),
		"an older wreck lies down on its own clock and leaves the newer one alone (%d pieces)" % kept)
	fx.clear_wreck("g")
	check(stale.get("retired", false) and second["retired"] and _wreck(fx, "g").is_empty(), "the ship's next return clears both")
	fx.queue_free()
	await process_frame


# Wrap the real plate ring while a wreck that lies low still owns plates, without a park between throws.
func _recycled_plate(world: Node3D) -> void:
	var fx = _fx(world)
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, 2, 0.5, 0.0, {"gen": 1})
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, DEATH.DEBRIS_CAP - 2, 0.5)
	var plate: RigidBody3D = fx.dstate["debris"][0]
	var mesh := plate.get_node("mesh") as MeshInstance3D
	var own: RigidBody3D = fx.dstate["debris"][1]
	var w := {"id": "p", "fate": "clear", "gen": 1, "nodes": [], "lights": [], "t0": fx.now - BREAKUP.CLEAR_LIFE_S - 0.1}
	fx.dstate["wrecks"].append(w)
	DEATH._age_clear_wrecks(fx)
	check(own.visible and (own.get_node("mesh") as MeshInstance3D).transparency == 0.0, "a wreck that lies low keeps its loose plates, solid")
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, 1, 0.5, 0.0, {"gen": 2})
	check(plate.get_meta("debris_piece")["gen"] == 2 and mesh.transparency == 0.0
		and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "a reused plate starts solid, with its shadow")
	fx.clear_wreck("p")
	check(plate.visible and not own.visible, "clearing the wreck parks only the plates it still owns")
	fx.queue_free()
	await process_frame


# 6. the marker
func _marks(fx) -> Array:
	return fx.phys_root.get_children().filter(func(n): return (n as Node).name.begins_with("fx_riser_mark") and not n.is_queued_for_deletion())


func _riser(world: Node3D) -> void:
	# the caller's word decides: an Eclipse hull that rises is marked; one that will not, or another faction's, never is
	for spec in [["eclipse", true, 1], ["eclipse", false, 0], ["hullbreakers", true, 0]]:
		var fx = _fx(world)
		var at := Vector3(4.0, 0.0, -3.0)
		var s = await _seamed(fx, world, "r", spec[0], "Frigate", at)
		fx.death("r", "blast", {"rises": spec[1]})
		await _split(fx, "r")
		await _steps(fx, 40)
		var marks := _marks(fx)
		check(marks.size() == int(spec[2]), "%s, rises %s: %d marker(s)" % [spec[0], spec[1], marks.size()])
		if int(spec[2]) == 1 and marks.size() == 1:
			var mark: Node3D = marks[0]
			var words := mark.get_node("words") as Label3D
			check(words.text == "Rises next round" and words.modulate.b > words.modulate.g and words.modulate.r > words.modulate.g,
				"the marker says it in violet (%s)" % str(words.modulate))
			check(Vector2(mark.global_position.x - at.x, mark.global_position.z - at.z).length() < 0.5, "it sits where the hull died")
			await _steps(fx, ceili((BREAKUP.CLEAR_LIFE_S + 0.25) * 60.0) - 40)
			check(not _wreck(fx, "r").is_empty() and is_instance_valid(mark) and _marks(fx).size() == 1, "it stays beside the dark wreck, still one")
			fx.clear_wreck("r")
			check(_wreck(fx, "r").is_empty(), "the rise takes the old wreck away")
			fx.remove_ship("r")
			s = await _seamed(fx, world, "r", spec[0], "Frigate", at)
			check(_marks(fx).is_empty(), "the marker goes the moment the hull reassembles")
			fx.death("r", "blast", {"rises": true})
			await _split(fx, "r")
			await _steps(fx, 10)
			check(_marks(fx).size() == 1, "a second rise is marked again")
			fx.reset_encounter()
			check(_marks(fx).is_empty() and not fx.dstate.has("riser_marks"), "reset drops the marker and ship before another step")
		fx.queue_free()
		await process_frame
	# with no word from the caller the battle's own unit row answers, and a rise the rules call off takes the marker with it
	var script := GDScript.new()
	script.source_code = "extends Node3D\nvar VU := {}\n"
	script.reload()
	var host := Node3D.new()
	host.set_script(script)
	world.add_child(host)
	var fx = _fx(host)
	await _seamed(fx, world, "v", "eclipse", "Destroyer")
	host.get("VU")["v"] = {"dead": false}
	fx.death("v", "blast")
	await _split(fx, "v")
	await _steps(fx, 30)
	check(_marks(fx).is_empty(), "no marker before the battle has the hull down as dead")
	host.get("VU")["v"] = {"dead": true, "rising": 3}
	await _steps(fx, 30)
	check(_marks(fx).size() == 1, "marked once the battle says which round it rises")
	host.get("VU")["v"] = {"dead": true, "rising": null}
	await _steps(fx, 30)
	check(_marks(fx).is_empty(), "a rise the rules call off takes the marker with it")
	host.get("VU")["v"]["rising"] = 4
	DEATH._watch_riser(fx, fx.ship("v"))
	DEATH._update_riser_marks(fx)
	check(_marks(fx).size() == 1, "a marker is live when the stage parks")
	fx.park_encounter()
	check(_marks(fx).is_empty() and not fx.dstate.has("riser_marks"), "parking drops the marker and ship before another step")
	host.queue_free()
	await process_frame


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	await _contact(world)
	await _brake(world)
	await _slowmo(world)
	await _clear_wreck(world)
	await _hulk(world)
	await _generations(world)
	await _recycled_plate(world)
	await _riser(world)
	world.queue_free()
	await process_frame
	print("WRECK_CONTACT %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)
