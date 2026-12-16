extends SceneTree
# Issue 4041: exercise the real warm-up, refit, faction delta and surface contact paths.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BOOK := FX.LW_BOOK
const W := FX.WEAP
const HD := preload("res://world/hull_debris.gd")
const SWITCH := "VS_LOSSLESS_PERF3"
var failures := 0


class CountingHull extends FX.HULL:
	var casts := 0

	func ray(from: Vector3, dir: Vector3) -> Dictionary:
		casts += 1
		return super.ray(from, dir)


func _init() -> void:
	GUARD.arm(self, "lossless_perf_pass3_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _ship(fx: FX, faction: String, guns: Array, at: Vector3, dense := false) -> void:
	var body := Node3D.new()
	fx.get_parent().add_child(body)
	body.position = at
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	if dense:
		box.subdivide_width = 40
		box.subdivide_depth = 24
	var mi := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mi.mesh = mesh
	body.add_child(mi)
	var hull := CountingHull.new()
	hull.code = faction
	fx.add_ship(faction, body, {"faction": faction, "cls": "Cruiser", "weapons": guns, "shielded": false,
		"cut_on_arrival": false, "hull_analysis": {"analysis": hull, "meshes": [mi]}})


func _paths(fx: FX) -> Array:
	var cache: Dictionary = fx.dstate.get("weapon_atlases", {})
	return cache.keys().filter(func(path): return path.begins_with(BOOK.DIR + "lw_") and cache[path] is Texture2D)


func _guns(tables: Dictionary, faction: String) -> Array:
	var guns := []
	for id in tables.FAC_WPOOL[faction]:
		guns.append({"kind": tables.W[id].k, "id": id})
	return guns


func _contacts(fx: FX) -> void:
	var target = fx.ship("corsair")
	var hull := target.hull as CountingHull
	var frame: Transform3D = target.xf()
	var from := frame * (Vector3.LEFT * 30.0)
	var rhythm := RandomNumberGenerator.new()
	rhythm.seed = 4041
	hull.casts = 0
	var hit := W._target(fx, target, frame.origin, from, true, {}, -1, 1.0, {}, rhythm, {}, false, true)
	_check(hull.tri_count > W.EXACT_AIM_MAX_TRIANGLES and hull.sp.has(hit.lp) and hit.ln.dot(Vector3.LEFT) > 0.0,
		"heavy aim and scatter select real incoming plating on a dense hull")
	var tg := {"lp": Vector3.LEFT * 6.0, "ln": Vector3.LEFT}
	W._set_surface_contact_frame(tg, frame)
	var at: float = fx.now + 0.5
	W._beam_burn(fx, "ion", target, tg, at, 0.7, Color.WHITE, 1.0, 3, Vector3.RIGHT)
	W._gauss_punch(fx, target, tg, at, Vector3.RIGHT, Color.WHITE, 1.0, 3)
	var far: Dictionary = tg.get("exit", {})
	_check(not far.is_empty() and hull.sp.has(far.lp) and is_equal_approx(far.lp.x, 6.0) and far.ln == Vector3.RIGHT,
		"the Gauss exit is an outward-facing sample on the far skin")
	_check(hull.casts == 0, "dense scatter, beam steps, ion tips and Gauss exit cast zero triangle rays")
	# A damaging hit already computed an exact exit when it placed the crater.
	target.add_mark(fx, "gauss", 3, tg.lp, tg.ln, Vector3.RIGHT)
	var before := hull.casts
	var marked := W._gauss_exit(target, tg.lp, Vector3.RIGHT)
	_check(hull.casts == before and not marked.is_empty() and marked.p.is_equal_approx(Vector3.RIGHT * 6.0)
		and marked.n == Vector3.RIGHT, "the exit effect reuses the exact crater without another ray")
	if not far.is_empty():
		target.root.rotate_y(0.6)
		W._refresh_surface_contact(target, far)
		_check(far.p.is_equal_approx(target.xf() * far.lp), "the delayed exit follows the moving hull")
	OS.set_environment(SWITCH, "0")
	hull.casts = 0
	W._target(fx, target, target.xf().origin, from, true, {}, -1, 1.0, {}, rhythm, {}, false, true)
	_check(hull.casts == 2, "rollback restores both first-surface aim rays")
	OS.unset_environment(SWITCH)


func _warm() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "seed": 4041})
	fx.defer_initial_cuts = true
	var all := BOOK.warm_paths()
	_check(all.size() == 111 and BOOK.warm_paths(fx) == all, "gallery and empty roster keep all 111 atlas paths")
	var tables: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json")).tables
	_ship(fx, "voidsworn", _guns(tables, "voidsworn"), Vector3.LEFT * 30.0)
	_ship(fx, "corsair", _guns(tables, "corsair"), Vector3.ZERO, true)
	OS.set_environment(SWITCH, "0")
	_check(BOOK.warm_paths(fx) == all, "rollback keeps all weapon layers")
	OS.set_environment(SWITCH, "on")
	await fx.warmup(cam, 0)
	var paths := _paths(fx)
	_check(paths.size() == 48 and paths.all(func(path): return path in all) and BOOK.warm_request(fx) == 0,
		"Sunward and Hullbreakers with every gun warm %d of 111 maps" % paths.size())
	var fired := 0
	for faction in ["voidsworn", "corsair"]:
		var target := "corsair" if faction == "voidsworn" else "voidsworn"
		for gun in _guns(tables, faction):
			var result := fx.volley(faction, gun.kind, target, {"weapon_id": gun.id, "shots": [true], "hits": [{"hull": 1.0}]})
			if not result.get("points", []).is_empty():
				fired += 1
	for i in 180:
		fx.step(1.0 / 60.0)
	_check(fired == 13 and _paths(fx) == paths and fx.dstate.get("lw_missing", {}).is_empty(),
		"all %d weapon slots fire with no missing or lazy weapon maps" % fired)
	_check(fx.late_shader_count() == 0, "no late shaders after the opening volleys")
	_ship(fx, "ithar", _guns(tables, "ithar"), Vector3.RIGHT * 30.0)
	await fx.warmup_delta(cam, fx.stage_warm_plan(), 0)
	paths = _paths(fx)
	_check(paths.size() == 69 and BOOK.warm_request(fx) == 0 and BOOK._pending.is_empty(),
		"Glasswright delta adds star, fracture, glints and shield maps under cover (%d)" % paths.size())
	for gun in _guns(tables, "ithar"):
		fx.volley("ithar", gun.kind, "corsair", {"weapon_id": gun.id, "shots": [true], "hits": [{"hull": 1.0}]})
	for i in 180:
		fx.step(1.0 / 60.0)
	_check(_paths(fx) == paths and fx.dstate.get("lw_missing", {}).is_empty() and fx.late_shader_count() == 0,
		"Glasswright volleys need no lazy maps or shaders")
	fx.ship("voidsworn").set_meta("warm_weapons", [["voidsworn", "gauss", "gauss"]])
	var plan := fx.stage_warm_plan()
	_check(plan.factions.is_empty() and plan.loadout.size() == 1, "a weapon-only refit needs no new faction")
	await fx.warmup_delta(cam, plan, 0)
	paths = _paths(fx)
	_check(paths.size() == 81 and BOOK.warm_request(fx) == 0 and BOOK._pending.is_empty(),
		"Gauss refit warms only its four new kinds (%d maps total)" % paths.size())
	_check(fx.late_shader_count() == 0, "no late shaders across stage deltas")
	_contacts(fx)
	fx.release(false)
	world.free()
	FX.clear_static()


func _debris() -> void:
	var ship := FX.SHIP_VIEW.new()
	ship.hull = Node3D.new()
	ship.add_child(ship.hull)
	var part := MeshInstance3D.new()
	ship.hull.add_child(part)
	part.position = Vector3(1, 0.25, 0.5)
	ship.hull_base = Vector3(0, 1.25, 0)
	var low := HD._mesh_pose(ship, part, null)
	ship.band_y = 2.5
	ship.hull_base.y += ship.band_y
	var high := HD._mesh_pose(ship, part, null)
	var low_key := HD.CACHE.key_for({"route": HD.ROUTE, "surfs": [HD.DEATH._key_surf({"xf": low})]})
	var high_key := HD.CACHE.key_for({"route": HD.ROUTE, "surfs": [HD.DEATH._key_surf({"xf": high})]})
	_check(low == high and not low_key.is_empty() and low_key == high_key, "debris fit and cache key ignore band 2.5")
	OS.set_environment(SWITCH, "0")
	_check(HD._mesh_pose(ship, part, null).origin == low.origin + Vector3.UP * 2.5, "rollback restores the elevated fit")
	ship.free()


func _run() -> void:
	OS.unset_environment(SWITCH)
	OS.unset_environment("VS_LOSSLESS_PERF2")
	OS.unset_environment("VS_LAYER_SPLIT")
	FX.FX_LAYERS.reset()
	_check(W.lossless_perf3(), "Pass 3 is on by default")
	await _warm()
	_debris()
	print("lossless perf pass 3 failures=%d" % failures)
	quit(1 if failures else 0)
