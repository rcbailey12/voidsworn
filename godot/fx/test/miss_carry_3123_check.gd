extends SceneTree
# godot --headless --path godot --script res://fx/test/miss_carry_3123_check.gd
# Issue 3123 run 2 (Ryan, Dec 6 playtest: a missed shot "just stops a little off the ship"): a miss carries on past the
# target. Beams and lasers, shells and bolts run two to four hull lengths past the pass point; torpedoes, rockets and the
# star fly about one and a half hull lengths on and self-destruct in the air, unless the rules burst the volley on the
# target (Spread Pattern, issue 3111), which draws its own contact. Point defence intercepts are not moved.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const MISS := preload("res://fx/layers/miss.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "miss_carry_3123_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _ship(fx, id: String, at: Vector3, faction: String) -> Node3D:
	var node := Node3D.new()
	root.add_child(node)
	node.global_position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 2, 3)
	mi.mesh = box
	node.add_child(mi)
	fx.add_ship(id, node, {"meshes": [mi], "shielded": false, "faction": faction})
	return node


func _miss(kind: String, weapon_id: String, extra := {}) -> Array:
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high"})
	fx.rng.seed = 3123
	_ship(fx, "A", Vector3(-60, 0, 0), "voidsworn")
	_ship(fx, "T", Vector3(0, 0, 0), "hegemony")
	var opts := {"weapon_id": weapon_id, "shots": [false, false], "hits": []}
	opts.merge(extra, true)
	fx.spr_kinds = {}
	var r: Dictionary = fx.volley("A", kind, "T", opts)
	if extra.get("burst", false):
		var rows: Array = fx.dstate.get("miss_log", []).filter(func(e): return e["how"] == "burst_left_to_rules")
		var projectiles: Array = fx.dstate.get("proj", [])
		var per_shot := 4 if weapon_id == "htorp" else 1
		var locked := rows.size() == 2 and projectiles.size() == 2 * per_shot
		if locked:
			for i in projectiles.size():
				var pass_point: Vector3 = rows[floori(float(i) / per_shot)]["pass"]
				locked = locked and (projectiles[i]["c"] as Vector3).is_equal_approx(pass_point)
		_check(locked, "%s Spread Pattern ends every projectile at its pass point" % weapon_id)
	var t := 0.0
	while t < 8.0:
		fx.step(1.0 / 30.0)
		t += 1.0 / 30.0
	if kind == "lance":
		# Two shots, each with just one muzzle flare and one muzzle cooldown.
		_check(fx.spr_kinds.get(13, 0) == 2 and fx.spr_kinds.get(18, 0) == 2,
			"carried beams add zero contact flares or afterglows beyond the two muzzle pairs (%s)" % str(fx.spr_kinds))
	var log: Array = (fx.dstate.get("miss_log", []) as Array).duplicate(true)
	fx.release()
	fx.queue_free()
	return log


func _run() -> void:
	for row in [["battery", "battery", "bolt"], ["lance", "lance", "beam"], ["gauss", "gauss", "bolt"]]:
		var log := _miss(row[0], row[1])
		var carried := log.filter(func(e): return e["how"] == "carry")
		_check(carried.size() == 2 and carried.all(func(e): return e["kind"] == row[2] and float(e["past"]) >= 2.4 * float(e["hull"])),
			"%s misses carry %s-style past the target at least 2.4 hull lengths (%s)" % [row[0], row[2], str(carried.map(func(e): return snappedf(float(e["past"]) / float(e["hull"]), 0.01)))])
		_check(not log.any(func(e): return e["how"] == "self_destruct"), "%s misses never self-destruct" % row[0])
	for row in [["torp", "torp"], ["torp", "htorp"], ["torp", "startorp"]]:
		var log := _miss(row[0], row[1])
		var carried := log.filter(func(e): return e["how"] == "carry")
		var blasts := log.filter(func(e): return e["how"] == "self_destruct")
		_check(carried.size() == 2 and carried.all(func(e): return float(e["past"]) >= 1.1 * float(e["hull"]) and float(e["past"]) <= 1.7 * float(e["hull"])),
			"%s misses fly a short way past (1.1 to 1.7 hull lengths)" % row[1])
		_check(blasts.size() == 2, "%s misses self-destruct in the air, one burst each (%d)" % [row[1], blasts.size()])
		var burst := _miss(row[0], row[1], {"burst": true})
		_check(not burst.any(func(e): return e["how"] == "self_destruct") and burst.any(func(e): return e["how"] == "burst_left_to_rules"),
			"%s Spread Pattern burst (issue 3111) leaves the burst to the rules' hits, no second one" % row[1])
	var pd := _miss("torp", "torp", {"pd": 2})
	_check(not pd.any(func(e): return e["how"] in ["carry", "self_destruct"]), "point defence intercepts keep their own end")
	print("MISS_CARRY failures=%d" % failures)
	quit(0 if failures == 0 else 1)
