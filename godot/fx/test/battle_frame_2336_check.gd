extends SceneTree
# R466: no triangle rays during routine volley aim, stable projectile bodies,
# sliced wound installs, and unchanged exterior shadow ownership.

const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const DEATH := preload("res://fx/fx_death.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")


class CountingHull extends HULL:
	var calls := 0

	func ray(from: Vector3, dir: Vector3) -> Dictionary:
		calls += 1
		return super.ray(from, dir)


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


func _ship(id: String, at: Vector3, shielded := false):
	var root_3d := Node3D.new()
	world.add_child(root_3d)
	root_3d.position = at
	var outer := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(15.0, 2.0, 5.0)
	box.subdivide_width = 8
	var armor := ArrayMesh.new()
	armor.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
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
	fx.add_ship(id, root_3d, {"meshes": [outer, room], "shielded": shielded})
	_check(outer.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		and room.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and room.get_parent().name == &"interior_rooms"
		and room.global_position.is_equal_approx(at + Vector3(0.5, 0.0, 0.0)), "room pose and exterior shadows survive grouping")
	var ship = fx.ship(id)
	var hull := CountingHull.new()
	hull.code = id
	hull.analyse(root_3d, [outer, room], 56)
	ship.hull = hull
	return ship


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
	_check(a.hull.calls == 0 and b.hull.calls == 0, "routine salvo, miss and attributed PD need zero triangle rays")
	a.faction = "ithar"
	fx.volley(a.id, "battery", b.id, {"weapon_id": "turret", "shots": [true], "hits": [hit]})
	_check(b.hull.calls == 0, "the light needle turret is not a hero ray")
	a.faction = "voidsworn"
	var screen := fx.volley(a.id, "battery", b.id, {"shots": [true], "hits": [{"shield": 1.0, "hull": 0.0, "section": "prow"}]})
	_check(not b._shield_contacts.is_empty() and screen.get("hit_pts", []).size() == 1
		and b._shield_contacts[0].has(screen.hit_pts[0]) and b.hull.calls == 0,
		"routine shield hits use a contact on the cached fitted skin")
	for kind in ["lance", "gauss"]:
		b.hull.calls = 0
		fx.volley(a.id, kind, b.id, {"shots": [true], "hits": [hit]})
		_check(b.hull.calls > 0, "%s keeps first-surface rays" % kind)
	_projectiles()
	_mixed_room()
	_wreck_lods()
	await _damage(a, b)
	_check(fx.prof_take().has("frame_cpu"), "profile exposes total FX CPU for a step")
	world.free()
	FX.clear_static()
	print("battle_frame_2336_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


func _projectiles() -> void:
	var a := WEAP._projectile_body(fx, "star", 1.0, Color.RED, "ithar")
	var b := WEAP._projectile_body(fx, "star", 1.0, Color.BLUE, "ithar")
	_check(a != b and a.get_meta("motor") != b.get_meta("motor"), "simultaneous projectiles have independent bodies and materials")
	a.rotate_y(0.8)
	a.position = Vector3.ONE
	WEAP._ordnance_layers(a, false)
	var first := {"mesh": a}
	WEAP._projectile_free(fx, first)
	_check(not a.visible and not first.has("mesh"), "retired shot hides and relinquishes its body")
	fx.now = 0.1
	var c := WEAP._projectile_body(fx, "star", 2.0, Color.GREEN, "ithar")
	var motor: ShaderMaterial = c.get_meta("motor")
	_check(a == c and not c.visible and c.position == Vector3.ZERO and c.rotation.is_zero_approx()
		and c.scale.is_equal_approx(Vector3.ONE * 2.0 * fx.unit)
		and motor.get_shader_parameter("tint") == Vector3(0, 1, 0)
		and is_equal_approx(float(c.get_meta("exhaust").get_shader_parameter("born")), fx.now)
		and c.get_node("corona").visible, "reused body resets pose, tint, exhaust time and layers")
	WEAP._projectile_free(fx, {"mesh": b})
	WEAP._projectile_free(fx, {"mesh": c})


func _mixed_room() -> void:
	var imported := MeshInstance3D.new()
	var shell := ArrayMesh.new()
	var box := BoxMesh.new()
	var deck := StandardMaterial3D.new()
	deck.resource_name = "deck"
	var skin := StandardMaterial3D.new()
	for mat in [deck, skin]:
		shell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		shell.surface_set_material(shell.get_surface_count() - 1, mat)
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


func _wreck_lods() -> void:
	var plane := PlaneMesh.new()
	plane.subdivide_width = 24
	plane.subdivide_depth = 24
	var arrays := plane.surface_get_arrays(0)
	var levels := DEATH._wreck_lods(arrays)
	var original: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	_check(not levels.is_empty() and (levels.values()[0] as PackedInt32Array).size() < original.size(),
		"dense indexed wreck geometry offers a reduced-distance level")
	var mesh := DEATH._piece_geometry({"surfs": [{"arrays": arrays}]}, true)
	_check(mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] == original, "wreck keeps its full geometry for near views and contact")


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
