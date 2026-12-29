extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3112 (Ryan, Dec 6 2026: "rockets/torpedoes seem to jump out of the ship, stop and then accerlate, it doesnt look
# smooth"). A torpedo, a rocket volley and a star round are launched and stepped frame by frame at 60 fps. From the
# hatch to the target each round's on-screen speed must only rise: no frame may be more than 5% slower than the fastest
# frame before it (the old curve stopped dead at ignition), no frame may jump (no step longer than three times the frame
# before it once the round is moving), the first slide frame leaves the mouth from rest, and the round still meets
# ignition and impact on their old times. The slide still starts at the mouth and stays dark (1379, Ryan Nov 21).
const FX := preload("res://fx/fx.gd")
const FXW := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const DT := 1.0 / 60.0
const MAX_DROP := 0.05
var failures := 0

func _init() -> void:
	GUARD.arm(self, "launch_speed_curve_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _run() -> void:
	var old := OS.get_environment("VS_LAYER_SPLIT")
	for arm in [["off", "off"], ["", "default"], ["all", "all"]]:
		OS.set_environment("VS_LAYER_SPLIT", str(arm[0]))
		LAYERS.reset()
		await _check_mode(str(arm[1]))
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	FX.clear_static()
	quit(1 if failures else 0)

func _check_layer_set(mode: String) -> void:
	var got: Array = LAYERS.resolved()
	if mode == "off":
		check(got.is_empty(), "mode %s: expected no active layers (got %s)" % [mode, got])
	elif mode == "default":
		check(got == LAYERS.DEFAULT, "mode %s: expected FxLayers.DEFAULT %s (got %s)" % [mode, LAYERS.DEFAULT, got])
	else:
		var want: Array = LAYERS.LAYERS.filter(func(l): return not (l in LAYERS.NEVER_ALL))
		check(got == want, "mode %s: expected all non-scorch layers %s (got %s)" % [mode, want, got])

func _check_mode(mode: String) -> void:
	var before := failures
	var traced := 0
	_check_layer_set(mode)
	var cases := [
		# kind, tube normal, target, flight speed (the battle's _shot speeds), label
		["torp", Vector3(1, 0, 0), Vector3(60, 2, 10), 62.0, "bow tube, long"],
		["torp", Vector3.UP, Vector3(25, 2, -8), 62.0, "deck tube, short"],
		["torp", Vector3(0, 0, 1), Vector3(40, 0, 0), 62.0, "side tube"],
		["rockets", Vector3.UP, Vector3(60, 2, 10), 85.0, "deck rack, long"],
		["rockets", Vector3(1, 0, 0), Vector3(14, 2, 3), 85.0, "bow rack, point blank"],
		["star", Vector3.UP, Vector3(40, 2, 6), 55.0, "star"],
	]
	for c in cases:
		var world := Node3D.new()
		root.add_child(world)
		var fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"quality": "high", "shake": 0.0})
		var lk: String = c[0]
		var from := Vector3(0, 2, 0)
		var to: Vector3 = c[2]
		var tf := 1.0
		var ti := tf + from.distance_to(to) / float(c[3]) + 0.25
		var rhythm := RandomNumberGenerator.new()
		rhythm.seed = 3112
		fx.dstate["proj"] = []
		FXW._launch(fx, lk, from, c[1], to, tf, ti, Color.WHITE, {"engine": Color(1.0, 0.6, 0.3)}, 1.0, 0, false, null, rhythm, 1.0, "meridian")
		var rounds: Array = (fx.dstate["proj"] as Array).duplicate()
		check(not rounds.is_empty(), "%s %s: nothing launched" % [lk, c[4]])
		var want_layers := mode != "off"
		for p in rounds:
			check(p.has("baked_wake") == want_layers, "%s %s (%s): baked_wake=%s (want %s)" % [lk, c[4], mode, p.has("baked_wake"), want_layers])
			if want_layers:
				check(float(p.get("layer_pulse", 0.0)) > 0.0, "%s %s (%s): layer_pulse missing on layered round" % [lk, c[4], mode])
			if lk == "star":
				var mesh := p.get("mesh") as Node3D
				check(mesh != null and mesh.has_meta("baked_body") == want_layers and mesh.has_meta("baked_star_tail") == want_layers,
					"%s %s (%s): star baked body/tail matches layer mode" % [lk, c[4], mode])
		var tracks := []
		for p in rounds:
			tracks.append([])
		var t_end := 0.0
		for p in rounds:
			t_end = maxf(t_end, float(p["t1"]))
		while fx.now < t_end + DT:
			fx.step(DT)
			for r in rounds.size():
				var p: Dictionary = rounds[r]
				if p.has("pos") and fx.now >= float(p["lt"]) and fx.now < float(p["t1"]) and is_instance_valid(p.get("mesh")):
					(tracks[r] as Array).append([fx.now, p["pos"]])
		check(not fx.dstate.has("lw_missing"), "%s %s (%s): missing weapon layer atlases %s" % [lk, c[4], mode, fx.dstate.get("lw_missing", {})])
		for r in rounds.size():
			var p: Dictionary = rounds[r]
			var track: Array = tracks[r]
			check(track.size() > 10, "%s %s: only %d traced frames" % [lk, c[4], track.size()])
			if track.size() < 3:
				continue
			traced += 1
			var l0: Vector3 = p["l0"]
			var first: Vector3 = track[0][1]
			var push := (p["a"] as Vector3).distance_to(l0)
			check(first.distance_to(l0) < 0.2 * push, "%s %s: first slide frame %.3f from the mouth (push %.3f), it should leave from rest" % [lk, c[4], first.distance_to(l0), push])
			var peak := 0.0
			var prev_step := 0.0
			var worst := 0.0
			var worst_at := 0.0
			var speeds := PackedFloat32Array()
			for i in range(1, track.size()):
				var dt: float = float(track[i][0]) - float(track[i - 1][0])
				var step: float = (track[i][1] as Vector3).distance_to(track[i - 1][1])
				var v := step / maxf(dt, 1e-6)
				speeds.append(v)
				if peak > 0.0:
					var drop := 1.0 - v / peak
					if drop > worst:
						worst = drop
						worst_at = float(track[i][0])
				if prev_step > 0.05 * fx.unit:
					check(step <= 3.0 * prev_step + 0.02, "%s %s: position jumps at t=%.3f (%.3f after %.3f)" % [lk, c[4], float(track[i][0]), step, prev_step])
				prev_step = step
				peak = maxf(peak, v)
			check(worst <= MAX_DROP, "%s %s: speed drops %.0f%% at t=%.3f (ignition %.3f); it must only rise" % [lk, c[4], worst * 100.0, worst_at, float(p["t0"])])
			# ignition keeps its old time: the round is at its ignition point at t0
			var at_ignition := FXW._bez(p["a"], p["b"], p["c"], FXW._flight_e(p, 0.0))
			check(at_ignition.distance_to(p["a"]) < 1e-4, "%s %s: flight starts away from the ignition point" % [lk, c[4]])
			print("LAUNCH_TRACE mode=%s %s %s frames=%d slide_pow=%.2f s0=%.2f speed first=%.1f ignition=%.1f last=%.1f worst_drop=%.1f%%" % [
				mode, lk, c[4], track.size(), float(FXW._launch_curve(p)["slide_pow"]), float(FXW._launch_curve(p)["s0"]),
				speeds[0], _speed_at(track, float(p["t0"])), speeds[speeds.size() - 1], worst * 100.0])
		for p in rounds:
			if is_instance_valid(p.get("mesh")):
				(p["mesh"] as Node).queue_free()
		fx.dstate["proj"] = []
		fx.queue_free()
		await process_frame
		world.queue_free()
		await process_frame
	_check_prediction_not_kept()
	print("LAUNCH_SPEED_CURVE mode=%s failures=%d rounds=%d" % [mode, failures - before, traced])

# Artoo on PR 3135: point defence books its streaks at the order, before the live mouth refresh moves the path. That
# early read must not fix the curve; the first read after the refresh does.
func _check_prediction_not_kept() -> void:
	var p := {"lt": 0.3, "t0": 1.0, "t1": 2.0, "l0": Vector3.ZERO, "a": Vector3(2, 0, 0), "b": Vector3(10, 0, 0), "c": Vector3(30, 0, 0), "mouth": {}}
	FXW._launch_curve(p)
	check(not p.has("launch_curve"), "a curve read before the mouth refresh was kept")
	p.erase("mouth")
	p["a"] = Vector3(3, 0, 1)
	var live: Dictionary = FXW._launch_curve(p)
	check(p.has("launch_curve") and p["launch_curve"] == live, "the first read after the mouth refresh was not kept")

func _speed_at(track: Array, t: float) -> float:
	for i in range(1, track.size()):
		if float(track[i][0]) >= t:
			return (track[i][1] as Vector3).distance_to(track[i - 1][1]) / maxf(float(track[i][0]) - float(track[i - 1][0]), 1e-6)
	return 0.0
