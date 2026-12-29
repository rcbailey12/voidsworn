extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1713 (Ryan, Nov 22 2026: "torpedoes all seem to go up and then down, why? I'd think we'd keep it flat"):
# a torpedo or rocket slides out of its tube (1379, kept) at no more than about 20 degrees up, then flies flat to the
# target: no point of its flight rises above the higher of its ignition point and its target.
const FX := preload("res://fx/fx.gd")
const FXW := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
var failures := 0

func _init() -> void:
	GUARD.arm(self, "torpedo_flat_flight_check")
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
	_check_layer_set(mode)
	var world := Node3D.new()
	root.add_child(world)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})
	var fac := {"engine": Color(1.0, 0.6, 0.3)}
	var cases := [
		["torp", Vector3.UP, "deck tube", "sunward", true],
		["torp", Vector3(0.3, 0.9, 0.2).normalized(), "tilted deck tube", "sunward", true],
		["torp", Vector3(1, 0, 0), "bow tube", "sunward", true],
		["torp", Vector3(0, 0, 1), "side tube", "sunward", true],
		["torp", Vector3(1, 0, 0), "hullbreaker bow tube", "hullbreakers", true],
		["torp", Vector3(1, 0, 0), "glasswright bow tube", "glasswrights", true],
		["torp", Vector3(1, 0, 0), "directorate bow tube", "meridian", true],
		["torp", Vector3(1, 0, 0), "chorus bow tube", "chorus", true],
		["torp", Vector3(1, 0, 0), "eclipse bow tube", "eclipse", true],
		["rockets", Vector3.UP, "deck rack", "hullbreakers", true],
		["star", Vector3.UP, "star", "glasswrights", true],
	]
	var checked := 0
	var accented := {}
	var rhythm := RandomNumberGenerator.new()
	for c in cases:
		# Each look gets a repeatable draw with both a plain round and an accent.
		rhythm.seed = 2465
		var launch_fac: String = c[3]
		var uses_baked_wake: bool = c[4]
		# Both size factors: the volley's variation size (vsize, which _shot folds into k) and the shot's own pulse (R504:
		# the cap holds on their product, for torpedoes only).
		for case_i in 6:
			var vsize: float = 1.0 if case_i < 3 else 1.6
			var to: Vector3 = [Vector3(60, 2, 10), Vector3(25, 2, -8), Vector3(90, 0, 0)][case_i % 3]
			var from := Vector3(0, 2, 0)
			fx.dstate["proj"] = []
			FXW._launch(fx, c[0], from, c[1], to, 1.0, 3.0, Color.WHITE, fac, vsize, 0, false, null, rhythm, 1.0, launch_fac, "", false, false, vsize)
			var expected := 4 if c[0] == "rockets" else 1
			check(fx.dstate["proj"].size() == expected, "%s to %s launched %d rounds (want %d)" % [c[2], to, fx.dstate["proj"].size(), expected])
			for p in fx.dstate["proj"]:
				var a: Vector3 = p["a"]
				var ed: Vector3 = p["ed"]
				check(ed.y <= 0.35, "%s %s: slide rises at most about 20 degrees (sine %.2f)" % [c[0], c[2], ed.y])
				var top := maxf(a.y, (p["c"] as Vector3).y) + 0.05
				var peak := -INF
				for s in 41:
					peak = maxf(peak, FXW._bez(p["a"], p["b"], p["c"], float(s) / 40.0).y)
				check(peak <= top, "%s %s to %s: flight stays flat (peak %.2f, limit %.2f)" % [c[0], c[2], to, peak, top])
				checked += 1
				if is_instance_valid(p["mesh"]):
					var round_node := p["mesh"] as Node3D
					var base := float(FXW.ROUND_SIZE[c[0]])
					var pulse := float(p["k_raw"]) / base   # both factors: vsize times the shot pulse (uncapped)
					var drawn_pulse: float = round_node.scale.x / (base * fx.unit * (0.55 if c[0] == "rockets" else 1.0))
					if pulse > FXW.TORP_PULSE_CAP:
						accented[c[0]] = true
					var want: float = minf(pulse, FXW.TORP_PULSE_CAP) if c[0] == "torp" else pulse
					check(is_equal_approx(float(p["k"]) / base, want), "%s trail and ignition scale %.3f should match the drawn round %.3f" % [c[0], float(p["k"]) / base, want])
					check(is_equal_approx(drawn_pulse, want),
						"%s drawn size %.3f should be %.3f (size product %.3f, torpedo cap %.2f)" % [c[0], drawn_pulse, want, pulse, FXW.TORP_PULSE_CAP])
					var want_baked: bool = (mode != "off") and uses_baked_wake
					check(p.has("baked_wake") == want_baked, "%s (%s) uses the wake for layer mode %s" % [c[0], launch_fac, mode])
					if want_baked:
						check(is_equal_approx(float(p.get("layer_pulse", 0.0)), want),
							"%s baked flight layers use the same capped or uncapped pulse %.3f" % [c[0], want])
					if c[0] == "star":
						check(round_node.has_meta("baked_body") == want_baked and round_node.has_meta("baked_star_tail") == want_baked,
							"%s (%s) star baked body/tail matches layer mode %s" % [c[0], launch_fac, mode])
					round_node.queue_free()
				else:
					check(false, "%s launches without a drawn round" % c[0])
	check(accented.has("torp") and accented.has("rockets") and accented.has("star"), "size check exercises the accent for all three torpedo looks")
	check(not fx.dstate.has("lw_missing"), "mode %s: missing weapon layer atlases %s" % [mode, fx.dstate.get("lw_missing", {})])
	fx.dstate["proj"] = []
	print("TORPEDO_FLAT_FLIGHT mode=%s failures=%d rounds=%d" % [mode, failures - before, checked])
	fx.queue_free()
	await process_frame
	world.queue_free()
	await process_frame
