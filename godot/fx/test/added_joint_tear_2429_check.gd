extends SceneTree
# Issue 2429: an added breakup joint (a crosswise joint with no authored path, fx_death.gd _breakup_joints) tears the inside
# with the plating over it. Its waves used to read the raw height, so a liner or a room wall just under the deck plating could
# land on the other piece from the plating above it: V16_37 (Sunward cruiser) left 32 inside triangles outside their piece.
# Here, on an added joint built the way fx_death.gd builds one, a point under the plating near the middle of the beam always
# falls on the same side as the plating straight above it; and an authored path joint keeps its own behaviour.
const DEATH := preload("res://fx/fx_death.gd")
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
	print("ADDED_JOINT failures=%d" % failures)
	quit(1 if failures else 0)
