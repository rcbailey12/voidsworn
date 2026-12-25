extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3001 (Astra audit Dec 5, GFX-04 and GFX-05). Box ships at the battle camera, headless. Asserts:
#   GFX-04: a volley from a hull with no muzzle that bears (here a flank-sac hull whose sacs are missing) still draws its
#     shots and the target's hit visuals, from the shooter's own hull core, never from a stand-in gun on its skin; a hull
#     with muzzles keeps them (no stand-in);
#   GFX-05: the electrical short (rules.gd arcShort, a standalone hull hit with shield_short) takes the ion look, the same
#     family as an ion lock hit, never the plain shell bite.
#   godot --headless --path godot --script res://fx/test/effects_3001_check.gd

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "effects_3001_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
	else:
		print("  ok  ", message)


func _world() -> Array:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.position = Vector3(0, 150, 80)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max", "reduce_flashing": false, "shake": 0.0, "unit": 1.0})
	return [world, fx]


func _ship(world: Node3D, fx, id: String, at: Vector3, faction: String) -> void:
	var r := Node3D.new()
	world.add_child(r)
	r.position = at
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(12, 3, 4)
	bm.subdivide_width = 11
	bm.subdivide_height = 2
	bm.subdivide_depth = 3
	mi.mesh = bm
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi]})


func _advance(fx, seconds: float) -> void:
	var end: float = fx.now + seconds
	while fx.now < end:
		fx.step(1.0 / 60.0)
		await process_frame


func _families(log: Array) -> Dictionary:
	var out := {}
	for e in log:
		out[str(e["fam"])] = int(out.get(str(e["fam"]), 0)) + 1
	return out


func _missing_mount() -> void:
	var wf := _world()
	var world: Node3D = wf[0]
	var fx = wf[1]
	_ship(world, fx, "A", Vector3(0, 0, 30), "chorus")
	_ship(world, fx, "B", Vector3(20, 0, 30), "sunward")
	_ship(world, fx, "T", Vector3(0, 0, -30), "meridian")
	await _advance(fx, 0.5)
	var A = fx.ship("A")
	# A flank-sac hull with no authored sac mouth: the hull refuses every muzzle (fx_hull.gd guns(), "A missing or jammed
	# mouth must not turn into a gun on the skin"), which is the audit's missing-mount case.
	A.hull.flank_sacs = [0, 1] as Array[int]
	var skips_before: int = A.hull.skipped()
	fx.dstate["hit_logging"] = true
	fx.dstate["hit_log"] = []
	var r: Dictionary = fx.volley("A", "battery", "T", {"weapon_id": "turret", "shots": [true, true],
		"hits": [{"shield": 0, "hull": 6, "section": "mid", "crit": false}, {"shield": 0, "hull": 6, "section": "mid", "crit": false}]})
	_check(A.hull.skipped() > skips_before, "GFX-04: the hull really found no muzzle (counted as a skip), so the fallback is exercised")
	await _advance(fx, 2.5)
	var log: Array = fx.dstate["hit_log"]
	_check(int(r.get("skipped", 0)) == 0 and (r.get("fires", []) as Array).size() == 2,
		"GFX-04: a missing mount still fires both shots (skipped %d, fires %d)" % [int(r.get("skipped", 0)), (r.get("fires", []) as Array).size()])
	_check((r.get("impacts", []) as Array).size() == 2, "GFX-04: both hits get impact times, so the battle times them like any volley")
	_check(not log.is_empty(), "GFX-04: the target's hit visuals play (%d hit pieces logged)" % log.size())
	var muzzles: Array = r.get("muzzles", [])
	var on_core := not muzzles.is_empty()
	for m in muzzles:
		on_core = on_core and bool(m.get("fallback", false)) and (m["p"] as Vector3).distance_to(A.to_world(A.hull.core)) < 0.01
	_check(on_core, "GFX-04: the flank-sac hull's shots leave from its own core, not a stand-in gun on its skin")
	# A metal hull with plating: the stand-in sits on the plating that faces the target.
	var B = fx.ship("B")
	var plate_mount := {}
	var weap: Script = load("res://fx/fx_weapons.gd")   # called by name, so the check still loads (and fails) without it
	if weap.get_script_method_list().any(func(m): return m["name"] == "_mount_fallback"):
		plate_mount = weap.call("_mount_fallback", B, B.xf().affine_inverse() * fx.ship("T").to_world(fx.ship("T").hull.c))
	var core_w: Vector3 = B.to_world(B.hull.core)
	_check(bool(plate_mount.get("fallback", false)) and (plate_mount["p"] as Vector3).distance_to(core_w) > 0.5
		and (plate_mount["p"] as Vector3).z < core_w.z,
		"GFX-04: on a plated hull the stand-in muzzle sits on the plating facing the target")
	# A normal hull keeps its own muzzles.
	fx.dstate["hit_log"] = []
	var rb: Dictionary = fx.volley("B", "battery", "T", {"weapon_id": "turret", "shots": [true],
		"hits": [{"shield": 0, "hull": 6, "section": "mid", "crit": false}]})
	var normal := not (rb.get("muzzles", []) as Array).is_empty()
	for m in rb.get("muzzles", []):
		normal = normal and not bool(m.get("fallback", false))
	_check(normal, "GFX-04: a hull whose plating bears keeps its own muzzles (no stand-in)")
	fx.dstate["hit_logging"] = false
	await _advance(fx, 2.0)
	world.queue_free()


func _short_look() -> void:
	var looks := {}
	for kind in ["short", "ion", "plain"]:
		var wf := _world()
		var world: Node3D = wf[0]
		var fx = wf[1]
		_ship(world, fx, "A", Vector3(0, 0, 30), "meridian")
		_ship(world, fx, "T", Vector3(0, 0, -30), "sunward")
		await _advance(fx, 0.5)
		var hit := {"unit": "A", "target": "T", "quad": 0, "shield": 0, "hull": 4, "crit": false, "float": false}
		if kind == "short":
			hit.merge({"shield_short": true, "weapon": "arc_short", "fx_look": "arc_short"})   # as rules.gd names it (issue 4556)
		elif kind == "ion":
			hit["regenLock"] = true
		fx.dstate["hit_logging"] = true
		fx.dstate["hit_log"] = []
		fx.standalone_hit("T", hit, fx.ship("A").to_world(fx.ship("A").hull.c), false)
		await _advance(fx, 2.5)
		looks[kind] = _families(fx.dstate["hit_log"])
		fx.dstate["hit_logging"] = false
		world.queue_free()
		await process_frame
	print("  families: ", looks)
	_check(not (looks["short"] as Dictionary).is_empty(), "GFX-05: the electrical short draws a hit")
	_check(not (looks["short"] as Dictionary).has("shell"), "GFX-05: the electrical short is not a plain shell bite")
	_check((looks["short"] as Dictionary).keys() == (looks["ion"] as Dictionary).keys(),
		"GFX-05: the electrical short uses the ion look (same families as an ion lock hit)")
	_check((looks["plain"] as Dictionary).has("shell"), "GFX-05: control: a plain standalone hull hit stays a shell bite")


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _missing_mount()
	await _short_look()
	print("effects_3001_check: " + ("PASS" if failures == 0 else "FAIL " + str(failures)))
	quit(0 if failures == 0 else 1)
