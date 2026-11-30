extends SceneTree
# Issue 2429: an added breakup joint (a crosswise joint with no authored path, fx_death.gd _breakup_joints) tears the inside
# with the plating over it. Its waves used to read the raw height, so a liner or a room wall just under the deck plating could
# land on the other piece from the plating above it: V16_37 (Sunward cruiser) left 32 inside triangles outside their piece.
# Here, on an added joint built the way fx_death.gd builds one, a point under the plating near the middle of the beam always
# falls on the same side as the plating straight above it; and an authored path joint keeps its own behaviour.
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "added_joint_tear_2429_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var L := 23.2
	var W := 3.6
	var c := Vector3(0.0, 0.9, 0.0)
	var r := RandomNumberGenerator.new()
	var split := 0
	var tried := 0
	for seed in 12:
		r.seed = 2429 + seed
		var yw := deg_to_rad(12.0) * (1.0 if seed % 2 == 0 else -1.0)
		var n := Vector3(cos(yw), 0.0, sin(yw))
		var b := {"at": Vector3(-5.5, c.y, c.z), "n": n, "side": Vector3(-n.z, 0.0, n.x).normalized(), "zk": 0.0,
			"k": r.randf_range(0.45, 0.8) * 0.25, "waves": DEATH._waves(r, L, L * 0.012, 3), "cy": c.y, "cz": c.z, "hw": W * 0.5}
		for i in 40:
			for j in 9:
				var x := -5.5 + (float(i) / 39.0 - 0.5) * 1.2
				var z := (float(j) / 8.0 - 0.5) * W * 0.6   # the middle of the beam, where decks sit under the plating
				var top := Vector3(x, c.y + 1.0, z)
				var under := Vector3(x, c.y + 0.6, z)
				var ft := DEATH._break_f(b, top)
				var fu := DEATH._break_f(b, under)
				if absf(ft) < 0.05 or absf(fu) < 0.05: continue   # right on the tear: the cut refines there (REFINE_EPS)
				tried += 1
				if signf(ft) != signf(fu): split += 1
	print("ADDED_JOINT points=%d under_on_other_side=%d" % [tried, split])
	if tried < 1000 or split > 0:
		failures += 1
		push_error("an inside point under the plating fell on the other piece from the plating over it: %d of %d" % [split, tried])
	_production()
	print("ADDED_JOINT failures=%d" % failures)
	quit(1 if failures else 0)


# Artoo on a0b2ec28: the joint above is hand-built, so it cannot catch fracture_plan failing to pass the new fields. Here a
# real plan on a box cruiser with two crosswise joints and no paths: every crosswise break carries cy, cz and hw, and the
# same under-the-plating property holds on the plan's own breaks.
func _production() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 60, 1)
	cam.look_at(Vector3.ZERO)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": cam, "shake": 0.0})
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	mi.mesh = box
	holder.add_child(mi)
	var seams := [{"p": [-4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}, {"p": [4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}]
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": seams, "interior_materials": [], "machines": []})
	fx.add_ship("p", holder, {"faction": "voidsworn", "cls": "Cruiser", "size": 1.0})
	var s = fx.ship("p")
	s.set_meta("last_hit", [Vector3(5.0, 1.5, 0.0), Vector3.DOWN, 0.0])
	var r := RandomNumberGenerator.new()
	var crosswise := 0
	var missing := 0
	var split := 0
	for seed in 6:
		r.seed = 2429 + seed
		var plan: Dictionary = DEATH.fracture_plan(fx, s, r)
		for b in plan.get("breaks", []):
			if b.has("parent") or b.has("path"): continue
			crosswise += 1
			if not (b.has("cy") and b.has("cz") and b.has("hw")):
				missing += 1
				continue
			var c: Vector3 = b["at"]
			for i in 30:
				for j in 7:
					var x := c.x + (float(i) / 29.0 - 0.5) * 1.6
					var z := float(b["cz"]) + (float(j) / 6.0 - 0.5) * float(b["hw"]) * 1.2
					var ft := DEATH._break_f(b, Vector3(x, float(b["cy"]) + 1.2, z))
					var fu := DEATH._break_f(b, Vector3(x, float(b["cy"]) + 0.6, z))
					if absf(ft) < 0.05 or absf(fu) < 0.05: continue
					if signf(ft) != signf(fu): split += 1
	print("ADDED_JOINT production crosswise=%d missing_fields=%d under_on_other_side=%d" % [crosswise, missing, split])
	if crosswise < 6 or missing > 0 or split > 0:
		failures += 1
		push_error("fracture_plan: %d crosswise breaks, %d without cy/cz/hw, %d inside points torn from their plating" % [crosswise, missing, split])
	world.queue_free()
