extends SceneTree
# Issue 120 and R466: the former exact browser gate, through real Godot run starts.
const Campaign := preload("res://campaign/campaign.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const SEEDS := 500


func _initialize() -> void:
	GUARD.arm(self, "hunter_assign_enum_check")
	_run.call_deferred()


func _run() -> void:
	var c := Campaign.new()
	var error := c.load_tables()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	c.persist_on = false
	c.fixed_clock = true
	var runs := 0
	for fac in c.RUN_FACTIONS:
		for seed in range(1, SEEDS + 1):
			c.UID = 1
			c.seed_rng(seed)
			c.META = c.defaultMeta()
			c.newRun("vex", fac, {}, false)
			var run = c.RUN
			var a = run.get("hunterAssign") if run is Dictionary else null
			if not a is Array or a.size() != 3 or a[0] == a[1] or a[1] == a[2] or a.any(func(h): return h == fac or h not in run["foes"]):
				printerr("FAIL: hunter assignment for %s seed %d: %s" % [fac, seed, str(a)])
				quit(1)
				return
			runs += 1
	if runs != 6 * SEEDS:
		printerr("FAIL: the six player factions did not all run")
		quit(1)
		return
	print("PASS: exact Hunter assignment constraints across %d Godot runs" % runs)
	quit(0)
