extends SceneTree
# R466: no triangle rays during routine volley aim, stable projectile bodies,
# sliced wound installs, and unchanged exterior shadow ownership.

const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")


class CountingHull extends HULL:
	var calls := 0
	var test_muzzles: Array = []

	func ray(from: Vector3, dir: Vector3) -> Dictionary:
		calls += 1
		return super.ray(from, dir)

	func guns(slot: int, weapon: String, target_local: Vector3, n: int, bow_first := false, exact := false) -> Array:
		if not test_muzzles.is_empty():
			return test_muzzles
		return super.guns(slot, weapon, target_local, n, bow_first, exact)


class FixtureView extends Node3D:
	var code := "ring_fixture"
	var hull_res := "test:2336"


var fails := 0
var fx: FX
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "battle_frame_2336_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, label: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + label)


func _ship(id: String, at: Vector3, shielded := false, hollow := false):
	var root_3d := Node3D.new()
	world.add_child(root_3d)
	root_3d.position = at
	var outer := MeshInstance3D.new()
	var shape: PrimitiveMesh
	if hollow:
		var ring := TorusMesh.new()
		ring.inner_radius = 4.0
		ring.outer_radius = 8.0
		ring.rings = 32
		ring.ring_segments = 16
		shape = ring
	else:
		var box := BoxMesh.new()
		box.size = Vector3(15.0, 2.0, 5.0)
		box.subdivide_width = 8
		shape = box
	var armor := ArrayMesh.new()
	armor.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	armor.surface_set_material(0, StandardMaterial3D.new())
	outer.mesh = armor
	root_3d.add_child(outer)
	var room := MeshInstance3D.new()
	var inner := BoxMesh.new()
	inner.size = Vector3(3.0, 1.0, 1.0)
	var mat := StandardMaterial3D.new()
	mat.set_meta("fx_authored_interior", true)
	inner.material = mat
	room.mesh = inner
	room.position.x = 0.5
	root_3d.add_child(room)
	var hull := CountingHull.new()
	hull.code = id
	var meshes := [outer, room]
	fx.add_ship(id, root_3d, {"shielded": shielded, "hull_analysis": {"analysis": hull, "meshes": meshes}})
	_check(outer.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		and room.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and room.get_parent().name == &"interior_rooms"
		and room.global_position.is_equal_approx(at + Vector3(0.5, 0.0, 0.0)), "room pose and exterior shadows survive grouping")
	hull.calls = 0   # count volleys, not the initial hull analysis
	return fx.ship(id)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "shake": 0.0, "seed": 83})
	var a = _ship("attacker", Vector3(12, 0, -39))
	var b = _ship("target", Vector3.ZERO, true)
	var hit := {"shield": 0.0, "hull": 1.0, "section": "prow"}
	var opts := {"shots": [true, true, false], "hits": [hit, hit]}
	var result := fx.volley(a.id, "battery", b.id, opts)
	_check(result.get("points", []).size() == 3, "routine volley has two hits and a miss")
	if result.get("points", []).size() == 3:
		for i in 2:
			var lp: Vector3 = b.xf().affine_inverse() * (result.points[i] as Vector3)
			_check(b.hull.section_of(lp.x) == HULL.SEC_PROW and b.hull.sp.has(lp), "contact is a sampled exterior point on the rolled section")
		var inv: Transform3D = b.xf().affine_inverse()
		_check(b.hull.box.intersects_segment(inv * (result.muzzles[2].p as Vector3), inv * (result.points[2] as Vector3)) == null,
			"routine miss clears the whole hull")
	fx.volley(a.id, "torp", b.id, {"shots": [false], "pd_by_shot": {0: b.id}})
	var centre: Vector3 = b.to_world(b.hull.c)
	var whiff := WEAP._target(fx, b, centre, centre, false, {}, -1, 1.0)
	var in_hull: Transform3D = b.xf().affine_inverse()
	_check(not b.hull.box.has_point(in_hull * (whiff["pass"] as Vector3))
		and not b.hull.box.has_point(in_hull * (whiff["p"] as Vector3)),
		"a point-blank miss still exits past a supporting hull face")
	_check(a.hull.calls == 0 and b.hull.calls == 0, "routine salvo, miss and attributed PD need zero triangle rays")
	a.faction = "glasswrights"
	fx.volley(a.id, "battery", b.id, {"weapon_id": "turret", "shots": [true], "hits": [hit]})
	_check(b.hull.calls == 0, "the light needle turret is not a hero ray")
	a.faction = "sunward"
	_shields(b, Vector3.RIGHT)
	var ring = _ship("ring", Vector3(60, 0, 0), true, true)
	_shields(ring, Vector3.UP)
	_ring_hull(ring)
	for kind in ["lance", "gauss"]:
		b.hull.calls = 0
		fx.volley(a.id, kind, b.id, {"shots": [true], "hits": [hit]})
		_check(b.hull.calls > 0, "%s keeps first-surface rays" % kind)
	_guided(a, b)
	_bow_launch(a)
	for weapon in ["torp", "htorp", "startorp"]:
		_hero_flash(weapon)
	_projectiles()
	_mixed_room()
	_wreck_lods()
	await _seeded_exact_hits()
	await _seeded_break()
	await _wound_lifetime()
	await _damage(a, b)
	await _dead_damage(a, b)
	await _release_projectiles()
	_check(fx.prof_take().has("frame_cpu"), "profile exposes total FX CPU for a step")
	world.free()
	FX.clear_static()
	print("battle_frame_2336_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


func _shields(ship, axis: Vector3) -> void:
	_check(ship._shield_tm != null and not ship._shield_contacts.is_empty(), ship.id + " has a fitted shield")
	if ship._shield_tm == null:
		return
	if axis == Vector3.UP:
		_check(ship._shield_tm.intersect_ray(axis * 40.0, -axis).is_empty(), "fitted ring shield still has an open hole")
	var aim: Dictionary = ship.hull.sampled_hit(axis * 40.0, HULL.SEC_PROW)
	var centre: Vector3 = ship.hull.shield_centre()
	for outward: Vector3 in [axis, -axis]:
		var from: Vector3 = ship.to_world(centre + outward * 40.0)
		var contact: Dictionary = ship.sampled_shield_point(from, aim)
		_on_entry_skin(ship, from, outward, contact, "same hull sample")
		if axis == Vector3.UP:
			_on_entry_skin(ship, from, outward, ship.sampled_shield_point(from, {"p": centre}), "aim through the hole")
		for hull_damage in [0.0, 1.0]:
			var hit := {"shield": 1.0, "hull": hull_damage, "section": "prow"}
			var target := WEAP._target(fx, ship, ship.to_world(centre), from, true, hit, 0, 1.0)
			var entry: Dictionary = target.get("through", target)
			_on_entry_skin(ship, from, outward, entry, "shield-only or piercing")
	_check(ship.hull.calls == 0, ship.id + " routine shield and through hits used no live hull rays")


func _on_entry_skin(ship, from: Vector3, outward: Vector3, contact: Dictionary, label: String) -> void:
	var p: Vector3 = contact.get("local", Vector3.INF)
	var world_p: Vector3 = contact["p"]
	var world_n: Vector3 = contact["n"]
	var n: Vector3 = (ship.xf().basis.inverse() * world_n).normalized()
	# Test-only ray verifies the returned point really is on the visible skin.
	var on_skin: Dictionary = ship._shield_tm.intersect_ray(p + n * 0.04, -n) if p.is_finite() else {}
	_check(p.dot(outward) > 0.0 and world_n.dot(from - world_p) > 0.0
		and not on_skin.is_empty() and p.distance_to(on_skin["position"]) < 0.002,
		"%s %s from %s contacts the facing fitted skin" % [ship.id, label, outward])


func _ring_hull(ship) -> void:
	for outward: Vector3 in [Vector3.FORWARD, Vector3.BACK, Vector3.UP]:
		var from := outward * 45.0
		var before: int = ship.hull.calls
		var point: Dictionary = ship.hull.sampled_hit(from, HULL.SEC_PROW, 0, -outward)
		_check(ship.hull.calls == before, "routine ring hull aim did not raycast")
		var p: Vector3 = point["p"]
		var oracle: Dictionary = ship.hull.ray(from, p - from)
		_check((point["n"] as Vector3).dot(from - p) > 0.0 and not oracle.is_empty()
			and p.distance_to(oracle["p"]) < 0.01, "routine ring hull aim is on visible first plating")


func _guided(a, b) -> void:
	a.faction = "hullbreakers"
	# Deliberately stage one distant tube and one near tube. Without the
	# arrival clamp the second shot overtakes the shot breaking the shield.
	a.hull.test_muzzles = [
		{"p": Vector3(0, 0, -25), "n": Vector3.BACK, "src": "hp"},
		{"p": Vector3(0, 0, 20), "n": Vector3.BACK, "src": "hp"}]
	var count: int = fx.dstate.get("proj", []).size()
	var rays: int = a.hull.calls + b.hull.calls
	var now: float = fx.now
	var salvo := fx.volley(a.id, "torp", b.id, {"weapon_id": "htorp", "shots": [true, true], "break_k": 0,
		"hits": [{"shield": 1.0, "hull": 1.0, "section": "prow"}, {"shield": 0.0, "hull": 1.0, "section": "prow"}]})
	var projectiles: Array = fx.dstate.get("proj", []).slice(count)
	var impacts: Array = salvo["impacts"]
	_check(a.hull.calls + b.hull.calls == rays, "hero rockets keep the full hit without adding aim rays")
	_check(projectiles.size() == 8 and impacts.size() == 2
		and is_equal_approx(float(projectiles[0]["t1"]), now + float(impacts[0]) + WEAP.BREAK_HULL_BEAT)
		and float(projectiles[4]["t1"]) >= float(projectiles[0]["t1"]) + 0.0199,
		"guided salvo keeps the shield-break lead and orders the bodies by actual arrival")
	a.hull.test_muzzles = []


func _bow_launch(a) -> void:
	# C13 exports an orthogonal frame: up is still up, the barrel points forward.
	var seat := Vector3(7, -1, 0)
	var origin: Vector3 = a.to_world(seat)
	var guns: Array = a.hull.points["gun"]
	var extra := {}
	guns.append({"p": seat, "n": Vector3.UP, "f": Vector3.RIGHT, "weapon": "torp", "ex": extra})
	for bore in [false, true]:
		if bore:
			extra["launch_along_bore"] = true
		for side in [-1, 0, 1]:
			var to: Vector3 = origin + a.dir_world(Vector3(1, 0, side)) * 40.0
			WEAP._launch(fx, "torp", origin, a.dir_world(Vector3.UP), to, 1.0, 3.0, Color.WHITE,
				{"engine": Color.WHITE}, 0.75, 0, false, a, null, 1.0, "chorus")
			var p: Dictionary = fx.dstate["proj"].pop_back()
			var expected: Vector3 = a.dir_world(Vector3.RIGHT if bore else Vector3.UP)
			_check(p["mouth"]["n"].is_equal_approx(expected) and p["ed"].is_equal_approx(
				WEAP._launch_dir(expected, origin, to)), "booked slide and live hatch use the same tube axis")
			if bore:
				_check(p["ed"].is_equal_approx(expected), "C13 clears the bore before steering")
			else:
				_check(is_equal_approx(p["ed"].y, WEAP.LAUNCH_MAX_RISE), "deck launch keeps its rise")
			p["mesh"].queue_free()
	guns.pop_back()


func _hero_flash(weapon: String) -> void:
	var effects := FX.new()
	effects.manual = true
	world.add_child(effects)
	effects.setup({"quality": "low"})
	var faction := "glasswrights" if weapon == "startorp" else "hullbreakers"
	var result := effects.volley_at(Vector3(-34, 0, 0), "torp", Vector3.ZERO,
		{"faction": faction, "weapon_id": weapon, "shots": [true]})
	var at := float(result["impacts"][0])
	effects.now = at - 0.001
	effects.step(0.0)
	effects._flashes.clear()
	effects._refused.clear()
	effects.flash_log.clear()
	var prepared := effects.flash_ok(at - 0.8) and effects.flash_ok(at - 0.55)
	effects.now = at + 0.001
	effects.step(0.0)
	var hero := weapon != "torp"
	_check(prepared and effects.flash_log.size() == (3 if hero else 2),
		"%s %s the hero flash slot through the combined shot path" % [weapon, "takes" if hero else "leaves"])
	effects.now = at + 0.02
	effects.step(0.0)
	var cards := effects.find_children("*", "MeshInstance3D", true, false)
	if preload("res://fx/fx_layers.gd").on("impact"):
		var flash_key := "impact|weapons/impact/flash_" if weapon == "startorp" else "lw_flash_sunward_heavy_hit"
		for key in [flash_key, "core_body"]:
			var n_live := cards.filter(func(n: Node) -> bool:
				return n.get_meta("pic_key", "") == key and n.get_meta("pic_live", false)).size()
			_check(n_live == 1, "%s layered hit schedules one %s, not %d" % [weapon, key, n_live])
		var tight := effects.find_child("fx_staged_body", true, false) as MeshInstance3D
		_check(tight != null and (tight.material_override as ShaderMaterial).get_shader_parameter("impact_tight") == (weapon != "startorp"),
			"%s layered body is the tight ordnance fire (the star keeps its own)" % weapon)
		effects.free()
		return
	var flash := effects.find_child("fx_staged_flash", true, false) as MeshInstance3D
	var body := effects.find_child("fx_staged_body", true, false) as MeshInstance3D
	_check(flash != null and body != null, "%s schedules both flash and smoke body" % weapon)
	for key in ["impact|weapons/impact/flash_", "core_body"]:
		var count := cards.filter(func(n: Node) -> bool:
			return n.get_meta("pic_key", "") == key and n.get_meta("pic_live", false)).size()
		_check(count == 1, "%s schedules one %s, not %d" % [weapon, key, count])
	if flash != null and body != null:
		var fm := flash.material_override as ShaderMaterial
		var bm := body.material_override as ShaderMaterial
		var px: float = float(WEAP.LADDER_PX["torp"]) * (0.65 if faction == "hullbreakers" else 1.0)
		_check(is_equal_approx(float(fm.get_shader_parameter("min_pixels")), px)
			and is_equal_approx(float(bm.get_shader_parameter("min_pixels")), px * (0.72 if faction == "glasswrights" else 0.86))
			and is_equal_approx(float(fm.get_shader_parameter("soft_flash")), 0.0 if hero else 1.0)
			and is_equal_approx(float(bm.get_shader_parameter("intensity")), 3.8 if hero else 1.0),
			"%s keeps its staged flash and body dimensions and the booked brightness" % weapon)
	effects.free()


func _projectiles() -> void:
	var a := WEAP._projectile_body(fx, "star", 1.0, Color.RED, "glasswrights")
	var b := WEAP._projectile_body(fx, "star", 1.0, Color.BLUE, "glasswrights")
	_check(a != b and a.get_meta("motor") != b.get_meta("motor"), "simultaneous projectiles have independent bodies and materials")
	a.rotate_y(0.8)
	a.position = Vector3.ONE
	(a.get_meta("motor") as ShaderMaterial).set_shader_parameter("throttle", 0.0)
	(a.get_meta("exhaust") as ShaderMaterial).set_shader_parameter("tear_normal", Vector3.DOWN)
	WEAP._ordnance_layers(a, false)
	var first := {"mesh": a}
	WEAP._projectile_free(fx, first)
	WEAP.recycle_projectile(fx, a)
	_check(not a.visible and not first.has("mesh"), "retired shot hides and relinquishes its body")
	fx.now = 0.1
	var c := WEAP._projectile_body(fx, "star", 2.0, Color.GREEN, "glasswrights")
	var d := WEAP._projectile_body(fx, "star", 1.0, Color.WHITE, "glasswrights")
	_check(d != c, "recycling twice cannot lend one body to two shots")
	var motor: ShaderMaterial = c.get_meta("motor")
	_check(a == c and not c.visible and c.position == Vector3.ZERO and c.rotation.is_zero_approx()
		and c.scale.is_equal_approx(Vector3.ONE * 2.0 * fx.unit)
		and motor.get_shader_parameter("tint") == Vector3(0, 1, 0)
		and motor.get_shader_parameter("throttle") == 1.0
		and is_equal_approx(float(c.get_meta("exhaust").get_shader_parameter("born")), fx.now)
		and c.get_meta("exhaust").get_shader_parameter("tear_normal") == Vector3.UP
		and (c.get_node("corona").visible if not c.has_meta("baked_body") else (c.get_meta("baked_body")[1] as Node3D).visible),
		"reused body resets pose, tint, exhaust time and layers")
	WEAP._projectile_free(fx, {"mesh": b})
	WEAP._projectile_free(fx, {"mesh": c})
	WEAP._projectile_free(fx, {"mesh": d})


func _release_projectiles() -> void:
	var effects := FX.new()
	effects.manual = true
	world.add_child(effects)
	effects.setup({"quality": "low"})
	var shot := {"lk": "torp", "k": 1.0, "eng": Color.WHITE, "seed": 0.0}
	shot["mesh"] = WEAP._projectile_body(effects, "torp", 1.0, Color.WHITE)
	WEAP._kit_trail_start(effects, shot, {})
	var faded := shot.duplicate()
	WEAP._kit_trail_start(effects, faded, {})
	var nodes := [shot["mesh"], shot["trail"]["mi"], faded["trail"]["mi"]]
	faded.erase("mesh")
	WEAP._projectile_free(effects, faded)
	effects.dstate["proj"] = [shot]
	var bodies := []
	for i in WEAP.PROJECTILE_IDLE_CAP + 1:
		bodies.append(WEAP._projectile_body(effects, "torp", 1.0, Color.WHITE))
	for body in bodies:
		WEAP.recycle_projectile(effects, body)
	_check(bodies.back().is_queued_for_deletion(), "projectile pool frees overflow")
	nodes.append_array(bodies)
	effects.release()
	await process_frame
	for node in nodes:
		_check(not is_instance_valid(node), "FX release frees active and idle bodies, active trails and fading trails")
	effects.free()


func _mixed_room() -> void:
	var imported := MeshInstance3D.new()
	var shell := ArrayMesh.new()
	var shadow := ArrayMesh.new()
	var box := BoxMesh.new()
	var deck := StandardMaterial3D.new()
	deck.resource_name = "deck"
	var skin := StandardMaterial3D.new()
	for mat in [deck, skin]:
		shell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		shell.surface_set_material(shell.get_surface_count() - 1, mat)
		shadow.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		box.size *= 2.0
	shell.shadow_mesh = shadow
	imported.mesh = shell
	var painted := StandardMaterial3D.new()
	imported.set_surface_override_material(1, painted)
	imported.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["deck"]})
	world.add_child(imported)
	HULL.separate_imported_rooms(imported)
	var room := imported.get_node_or_null("interior_rooms") as MeshInstance3D
	_check(room != null and room.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and room.mesh.get_surface_count() == 1 and room.mesh.surface_get_material(0) == deck
		and imported.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and imported.mesh.get_surface_count() == 1
		and imported.get_active_material(0) == painted and shell.get_surface_count() == 2,
		"mixed imports move only the room surface to a shadowless child and preserve paint")
	var skin_shadow: ArrayMesh = imported.mesh.shadow_mesh
	_check(room != null and room.mesh.shadow_mesh == null and skin_shadow != null
		and skin_shadow.get_surface_count() == 1 and skin_shadow.get_aabb().size == Vector3.ONE * 2.0
		and shell.shadow_mesh == shadow and shadow.get_surface_count() == 2,
		"mixed imports remove room triangles from the skin shadow without altering the source")


func _wreck_lods() -> void:
	var plane := PlaneMesh.new()
	plane.subdivide_width = 24
	plane.subdivide_depth = 24
	var arrays := plane.surface_get_arrays(0)
	var levels := DEATH._wreck_lods(arrays)
	var original: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	_check(not levels.is_empty() and (levels.values()[0] as PackedInt32Array).size() < original.size(),
		"dense indexed wreck geometry offers a reduced-distance level")
	var mesh := DEATH._piece_geometry({"surfs": [{"arrays": arrays}]}, [levels])
	_check(mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] == original, "wreck keeps its full geometry for near views and contact")
	var rim := DEATH._open_edges(original)
	var capped_levels := DEATH._wreck_lods(arrays, true)
	var capped := DEATH._piece_geometry({"surfs": [{"arrays": arrays}], "cap": arrays}, [capped_levels])
	for reduced in capped_levels.values():
		_check(DEATH._open_edges(reduced) == rim, "a reduced wreck skin cannot change the edge that meets its cap")
	_check(capped.get_surface_count() == 2 and capped.surface_get_arrays(1)[Mesh.ARRAY_INDEX] == original,
		"the cut cap keeps its full geometry")


func _fixture_fx() -> FX:
	var effects := FX.new()
	effects.manual = true
	world.add_child(effects)
	effects.setup({"quality": "high", "shake": 0.0, "seed": 83})
	effects.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck
	return effects


func _fixture_mesh(ring: bool) -> ArrayMesh:
	var room := BoxMesh.new()
	room.size = Vector3(3, 1, 1)
	var plating: PrimitiveMesh
	if ring:
		var torus := TorusMesh.new()
		torus.inner_radius = 4.0
		torus.outer_radius = 8.0
		torus.rings = 32
		torus.ring_segments = 16
		plating = torus
	else:
		var box := BoxMesh.new()
		box.size = Vector3(18, 2.5, 6)
		box.subdivide_width = 26
		box.subdivide_depth = 9
		plating = box
	var mesh := ArrayMesh.new()
	for shape: PrimitiveMesh in [room, plating]:
		var finish := StandardMaterial3D.new()
		finish.resource_name = "deck" if shape == room else "fixture_hull"
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
		mesh.surface_set_material(mesh.get_surface_count() - 1, finish)
	return mesh


func _fixture_ship(effects: FX, id: String, at: Vector3, mesh: ArrayMesh, ring: bool) -> SHIP:
	var view := FixtureView.new()
	world.add_child(view)
	view.position = at
	view.rotation.y = 0.32 if at == Vector3.ZERO else -0.18
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	view.add_child(mi)
	mi.position = Vector3(0.12716, 0.042, -0.13317)
	mi.rotation.z = 0.093
	view.set_meta("voidsworn_destruct", {"version": 1, "interior_materials": ["deck"], "seams":
		[{"p": [-4.2, 0, 0], "n": [1, 0, 0]}, {"p": [3.5, 0, 0], "n": [1, 0, 0]}]})
	HULL.separate_imported_rooms(view)
	var prepared := await SHIP.begin_hull_analysis(effects, view, id, false, [])
	var task: int = prepared["geometry"]["tid"]
	while task >= 0 and not WorkerThreadPool.is_task_completed(task):
		await process_frame
	effects.add_ship(id, view, {"faction": "eclipse" if ring else "hullbreakers", "cls": "Cruiser" if ring else "Battle-barge",
		"size": 1.1, "shielded": false, "cut_on_arrival": not ring, "hull_analysis": prepared})
	return effects.ship(id)


func _seeded_exact_hits() -> void:
	# World contacts recorded with the unsplit fixture on a423b96c, before
	# sampling moved to the worker. A prior salvo also advances the aim stream.
	var expected := {"lance": Vector3(-0.128607, -0.567421, -7.959124), "gauss": Vector3(-2.212483, 1.798919, -6.666933)}
	var mesh := _fixture_mesh(true)
	for kind in expected:
		var effects := _fixture_fx()
		var a := await _fixture_ship(effects, "A", Vector3(13, 3, -37), mesh, true)
		var b := await _fixture_ship(effects, "T", Vector3.ZERO, mesh, true)
		_check(a.hull.tm == b.hull.tm and a.hull.sp != b.hull.sp, "two ship ids share the BVH without sharing their seeded aim")
		var hit := {"hull": 4, "shield": 0, "section": "mid"}
		effects.volley(a.id, "battery", b.id, {"shots": [true, true], "hits": [hit, hit]})
		var shot := effects.volley(a.id, kind, b.id, {"shots": [true], "hits": [hit], "quad": 1 if kind == "gauss" else -1})
		var points: Array = shot.get("points", [])
		_check(points.size() == 1 and (points[0] as Vector3).distance_to(expected[kind]) < 0.0001,
			"%s hits the pre-cache first surface on the same ring and seed" % kind)
		effects.free()
		a.root.free()
		b.root.free()


func _seeded_break() -> void:
	var effects := _fixture_fx()
	var ship := await _fixture_ship(effects, "T", Vector3.ZERO, _fixture_mesh(false), false)
	for i in 730:
		if i == 72:
			effects.rng.seed = 11
			seed(2070)
			effects.death(ship.id, "blast")
		var task: int = ship.get_meta("cut_task", -1)
		while task >= 0 and not WorkerThreadPool.is_task_completed(task):
			await process_frame
		effects.step(1.0 / 60.0)
		if ship.dead and effects.now >= float(ship.get_meta("death_split", 0.0)) + 8.0:
			break
	# The three transforms eight seconds after the split, re-pinned on main with PR 2382 (its per-kill lean changes the
	# barge's start pose) and again with PR 2430 (its crosswise-break height flattening moves the piece centres, not their
	# rotation); this PR leaves the layout unchanged on both bases. Two pieces remain joined, so the first two
	# have the same orientation.
	var joined := Basis(Vector3(0.99507713, 0.010692885, -0.09852741), Vector3(-0.024946285, 0.9891769, -0.14459239),
		Vector3(0.0959148, 0.14633855, 0.98457366))
	var lone := Basis(Vector3(0.69132465, 0.01069289, -0.7224659), Vector3(-0.11304963, 0.9891769, -0.09353624),
		Vector3(0.713645, 0.14633857, 0.6850497))
	var expected := [Transform3D(joined, Vector3(-6.65790653, -0.93392748, 1.79362440)),
		Transform3D(joined, Vector3(-1.25934935, -0.31821179, 1.33352995)),
		Transform3D(lone, Vector3(7.61567640, 0.26903871, -4.55205250))]
	var seen := {}
	for wreck in effects.dstate.get("wrecks", []):
		for piece: Node3D in wreck["nodes"]:
			var index := int(piece.get_meta("piece_i"))
			var valid := index >= 0 and index < expected.size()
			var pose := piece.global_transform
			_check(valid and pose.origin.distance_to(expected[index].origin) < 0.001
				and pose.basis.is_equal_approx(expected[index].basis),
				"piece %d keeps its pre-cache rest position and rotation" % index)
			seen[index] = true
	_check(seen.size() == expected.size(), "the seeded break still makes all three original pieces")
	effects.free()
	ship.root.free()


func _wound_lifetime() -> void:
	var effects := _fixture_fx()
	var mesh := _fixture_mesh(true)
	var ship := await _fixture_ship(effects, "T", Vector3.ZERO, mesh, true)
	var hit := {"hull": 4, "shield": 0, "section": "mid"}
	var attacker := await _fixture_ship(effects, "A", Vector3(13, 3, -37), mesh, true)
	var shot := effects.volley(attacker.id, "battery", ship.id, {"shots": [true], "hits": [hit]})
	var at: float = effects.now + float(shot.impacts[0])
	var contact: Vector3 = ship.xf().affine_inverse() * (shot.points[0] as Vector3)
	_check(ship._marks.is_empty(), "a cached contact is not a wound before impact")
	effects.now = at + 0.001
	effects.step(0.0)
	_check(ship._marks.size() == 1 and (ship._marks[0].c as Vector3).distance_to(contact) < 0.001,
		"a new wound starts at that shot's sampled contact")
	shot = effects.volley(attacker.id, "battery", ship.id, {"shots": [true], "hits": [hit]})
	at = effects.now + float(shot.impacts[0])
	effects.remove_ship(ship.id)
	ship.root.free()
	var replacement := await _fixture_ship(effects, "T", Vector3.ZERO, mesh, true)
	effects.now = at + 0.001
	effects.step(0.0)
	_check(replacement.hull.tm == ship.hull.tm and replacement._marks.is_empty() and replacement._mark_n == 0,
		"a cached hull and reused ship id cannot inherit a wound or an old shot")
	effects.free()
	attacker.root.free()
	replacement.root.free()
	var next_battle := _fixture_fx()
	var next_target := await _fixture_ship(next_battle, "T", Vector3.ZERO, mesh, true)
	_check(next_target.hull.tm == ship.hull.tm and next_target._marks.is_empty()
		and next_target.hull._rng.state == replacement.hull._rng.state,
		"the next battle reuses geometry but starts with unwounded armor and fresh aim")
	next_battle.free()
	next_target.root.free()


func _damage(a, b) -> void:
	for ship in [a, b]:
		ship.add_mark(fx, "macro", 1, Vector3(0, 1, 0), Vector3.UP, Vector3.DOWN)
		_check(ship.damage_pending(), "hull wound started a worker")
		if not ship.damage_pending():
			return
	while not WorkerThreadPool.is_task_completed(a._dmg_task) or not WorkerThreadPool.is_task_completed(b._dmg_task):
		await process_frame
	var cue := [false]
	fx.later(fx.now + 0.01, func() -> void: cue[0] = true)
	fx.step(0.03)
	_check(cue[0] and (a.damage_pending() != b.damage_pending()), "due cue and at most one wound install on the first step")
	fx.step(0.01)
	_check(not a.damage_pending() and not b.damage_pending() and fx.prof.has("breach_apply"),
		"the next step installs the other wound without losing its counter")


func _dead_damage(a, b) -> void:
	for ship in [a, b]:
		ship.add_mark(fx, "macro", 1, Vector3(3, 1, 0), Vector3.UP, Vector3.DOWN)
		_check(ship._dmg_task >= 0, "a second distant mark starts a wound worker")
		if ship._dmg_task < 0:
			return
		while not WorkerThreadPool.is_task_completed(ship._dmg_task):
			await process_frame
		fx.queue_damage_apply(ship, ship._dmg_task)
	b.dead = true
	fx._step_mesh_work(Time.get_ticks_usec())
	_check(not b.damage_pending(), "a ship killed while waiting drains its ready wound ahead of the live queue")
