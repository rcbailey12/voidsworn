extends SceneTree
# Issue 3068: the graphics slice's test bed (bench/slice_vigil_prism.gd) sets up the same exchange every time, on rules
# alone (no battle scene, no hulls, no GPU):
#   - solo and crowd boards place the Vigil (V16_37) and the Prism (I15_11) on the same hexes and facings, with the same
#     three-hex, one-bend move, rock and nebula; the dead star is on the board;
#   - from the move's end a Sear battery bears on the Prism's starboard shield, at three hexes or more;
#   - the crowd is 18 ships in six factions plus strike craft, two capitals, all clear of the slice's hexes and each other;
#   - the rules accept the move (the battle plays the same command);
#   - Neon's numeric targets name measures the timing summary writes; the summary's drift and worst-frame arithmetic;
#   - the look_bench rows file names the two hull codes at cameras 170 and 26.
#   godot --headless --path godot -s res://bench/test/slice_vigil_prism_check.gd
const API := preload("res://rules/battle_api.gd")
const HT := preload("res://render/hull_table.gd")

var fails := 0


func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1


func _layout(bench, with_crowd: bool) -> Array:
	var api = API.new()
	var e: String = api.load_rules()
	check(e == "", "rules load (%s)" % e)
	api.new_battle_scenario(bench.scenario(with_crowd), bench.SLICE_SEED)
	return [api, bench.place_slice(api, with_crowd)]


func _init() -> void:
	var S = load("res://bench/slice_vigil_prism.gd")
	var bench = S.new()
	var solo_r: Array = _layout(bench, false)
	var api = solo_r[0]
	var solo: Dictionary = solo_r[1]
	check(bool(solo.get("ok", false)), "solo board placed (%s)" % str(solo.get("error", "")))
	var crowd_r: Array = _layout(bench, true)
	var capi = crowd_r[0]
	var crowd: Dictionary = crowd_r[1]
	check(bool(crowd.get("ok", false)), "crowd board placed (%s)" % str(crowd.get("error", "")))
	if not bool(solo.get("ok", false)) or not bool(crowd.get("ok", false)):
		bench.free()
		print("SLICE_SETUP failures=%d" % fails)
		quit(1)
		return
	for k in ["att_start", "tgt_at", "rock", "nebula", "broadside", "deadstar"]:
		check(str(solo[k]) == str(crowd[k]), "solo and crowd agree on %s (%s)" % [k, str(solo[k])])
	check(str(solo["move"]["path"]) == str(crowd["move"]["path"]), "solo and crowd fly the same path")
	var R = api.R
	var A = null
	var T = null
	for u in R.B["units"]:
		if str(u["id"]) == str(solo["att"]):
			A = u
		if str(u["id"]) == str(solo["tgt"]):
			T = u
	check(A != null and T != null, "both slice ships are on the board")
	check(HT.code_for(str(A["fac"]), str(A["cls"])) == "V16_37", "the attacker draws V16_37 (%s %s)" % [A["fac"], A["cls"]])
	check(HT.code_for(str(T["fac"]), str(T["cls"])) == "I15_11", "the target draws I15_11 (%s %s)" % [T["fac"], T["cls"]])
	check(R.B["map"].get("deadstar") is Dictionary, "the board has the dead star")
	var mv: Dictionary = solo["move"]
	check(int(solo["move_hexes"]) == 3 and int(solo["turns"]) == 1, "the move enters three hexes with one bend (%d, %d)" % [int(solo["move_hexes"]), int(solo["turns"])])
	check(S._bend_ok(mv, int(A["facing"])), "the move is a bend inside the burn (no slips, reverses or climbs)")
	var d_end: int = S._hex_dist(float(mv["q"]), float(mv["r"]), float(T["q"]), float(T["r"]))
	check(d_end >= 3, "the broadside crosses three hexes or more (%d)" % d_end)
	var p: Dictionary = api.preview_fire_at(str(solo["att"]), int(solo["broadside"]), str(solo["tgt"]), mv)
	check(bool(p.get("bears", false)), "the Sear battery bears from the end of the move")
	check(int(p.get("quad", -1)) == 1, "it strikes the starboard shield (quad %d)" % int(p.get("quad", -1)))
	var path_keys := {}
	for st in mv["path"]:
		path_keys[S._key(st["q"], st["r"])] = true
	check(str(solo["rock"]) != "" and R.B["terrain"].get(str(solo["rock"])) == "rock", "a rock beside the move (%s)" % str(solo["rock"]))
	check(not path_keys.has(str(solo["rock"])), "the rock is off the path")
	check((solo["nebula"] as Array).size() >= 2, "a nebula edge along the move (%d hexes)" % (solo["nebula"] as Array).size())
	for n in solo["nebula"]:
		check(R.B["terrain"].get(str(n)) == "neb" and not path_keys.has(str(n)), "nebula %s is gas, off the path" % str(n))
	# the crowd
	var CR = capi.R
	var ships := 0
	var facs := {}
	var taken := {}
	var overlap := 0
	var on_slice := 0
	var keep := path_keys.duplicate()
	keep[S._key(T["q"], T["r"])] = true
	keep[str(solo["rock"])] = true
	for n in solo["nebula"]:
		keep[str(n)] = true
	for u in CR.B["units"]:
		if CR.jt(u.get("dead")):
			continue
		if not CR.jt(u.get("isSq")):
			ships += 1
			facs[str(u["fac"])] = true
		var mine: bool = str(u["id"]) == str(crowd["att"]) or str(u["id"]) == str(crowd["tgt"])
		for f in CR.footOf(u):
			var k: String = S._key(f["q"], f["r"])
			if taken.has(k):
				overlap += 1
			taken[k] = true
			if not mine and keep.has(k):
				on_slice += 1
	check(ships == 20, "the crowd board has 20 ships (%d)" % ships)
	check(facs.size() == 6, "all six factions are on the crowd board (%s)" % str(facs.keys()))
	check((crowd["capitals"] as Array).size() == 2, "two capitals to kill (%s)" % str(crowd["capitals"]))
	check(overlap == 0, "no two ships share a hex")
	check(on_slice == 0, "no crowd ship sits on the slice's path, rock, nebula or target")
	# the rules take the move, as the battle's command path will
	var ok_move: bool = api.move(str(solo["att"]), mv)
	check(ok_move, "the rules accept the slice move")
	var ev: Array = api.take_events()
	check(ev.any(func(e): return str(e.get("t", "")) == "move"), "the move plays as a move event")
	# targets and summary arithmetic
	var tg = JSON.parse_string(FileAccess.get_file_as_string(bench.TARGETS_PATH))
	check(tg is Dictionary and (tg.get("numeric", []) as Array).size() >= 10, "Neon's numeric targets load")
	var row := func(late: int, p99: float, worst: float, load_w: float, fu: float, tex: float, buf: float, fl: int) -> Dictionary:
		return {"load": {"worst_frame_ms": load_w}, "frame_ms": {"p99": p99, "worst": worst}, "late_shaders": late,
			"events": {"first_volley": {"worst_frame_ms": fu}, "first_shield_break": {"worst_frame_ms": fu * 0.9},
				"first_wound": {"worst_frame_ms": fu * 0.8}, "first_death": {"worst_frame_ms": fu * 0.5}},
			"flash": {"busiest_second": fl}, "memory_after_free": {"texture_mb": tex, "buffer_mb": buf},
			"ship_textures": {"V16_37": {"payload_mb": 40.0}, "I15_11": {"payload_mb": 30.0}}}
	var rows: Array = [row.call(9, 30.0, 1400.0, 1200.0, 900.0, 100.0, 50.0, 2), row.call(0, 7.0, 15.0, 200.0, 12.0, 100.0, 50.0, 3),
		row.call(1, 8.0, 16.0, 240.0, 14.0, 104.0, 50.0, 1), row.call(0, 7.5, 14.0, 210.0, 13.0, 103.0, 51.0, 2)]
	var sm: Dictionary = bench._timing_summary(rows)
	for t in tg.get("numeric", []):
		check(sm.has(str(t["measure"])), "the summary writes %s" % str(t["measure"]))
	check(is_equal_approx(float(sm["cold_worst_frame_ms"]), 1400.0), "cold worst frame is the session 1 worst (%s)" % str(sm["cold_worst_frame_ms"]))
	check(is_equal_approx(float(sm["warm_load_worst_frame_ms"]), 240.0), "warm load worst skips session 1 (%s)" % str(sm["warm_load_worst_frame_ms"]))
	check(is_equal_approx(float(sm["warm_first_use_worst_frame_ms"]), 14.0), "warm first-use worst (%s)" % str(sm["warm_first_use_worst_frame_ms"]))
	check(int(sm["warm_late_shaders_max"]) == 1, "warm late shaders max (%s)" % str(sm["warm_late_shaders_max"]))
	check(is_equal_approx(float(sm["texture_drift_after_battle2_pct"]), 4.0), "texture drift after battle 2 is 4%% (%s)" % str(sm["texture_drift_after_battle2_pct"]))
	check(is_equal_approx(float(sm["buffer_drift_after_battle2_pct"]), 2.0), "buffer drift after battle 2 is 2%% (%s)" % str(sm["buffer_drift_after_battle2_pct"]))
	check(int(sm["flash_busiest_second_max"]) == 3, "busiest flash second over every session (%s)" % str(sm["flash_busiest_second_max"]))
	# Artoo on 2c2d9b7d: a warm run that never reached a first use leaves the measure unmeasured, never green
	var short: Array = rows.duplicate(true)
	(short[2]["events"] as Dictionary).erase("first_wound")
	var sm2: Dictionary = bench._timing_summary(short)
	check(sm2["warm_first_use_worst_frame_ms"] == null, "a warm run without its wound leaves first use unmeasured (%s)" % str(sm2["warm_first_use_worst_frame_ms"]))
	check(str(sm2["first_use_missing"]) == str(["session 0: first_wound"]), "and names what is missing (%s)" % str(sm2["first_use_missing"]))
	# the first-use window is one second by the clock: at 4 ms frames it holds about 250 frames, not 60
	var frames: Array = []
	var ends: Array = []
	for j in 600:
		frames.append(50.0 if j == 200 else 4.0)
		ends.append((j + 1) * 0.004)
	var w: Dictionary = S.window_worst({"frame": 10, "t": 0.04}, frames, ends, 1.0)
	check(absi(int(w["window_frames"]) - 250) <= 1 and is_equal_approx(float(w["worst_frame_ms"]), 50.0), "a one-second window by the clock (%d frames, worst %s)" % [int(w["window_frames"]), str(w["worst_frame_ms"])])
	var w2: Dictionary = S.window_worst({"frame": 590, "t": 2.36}, frames, ends, 1.0)
	check(int(w2["window_frames"]) == 10, "a window cut by the end of the run keeps what it has (%d frames)" % int(w2["window_frames"]))
	# the beat list and the look_bench rows
	check(bench.BEATS.size() == 8 and str(bench.BEATS[0][0]) == "plan" and str(bench.BEATS[7][0]) == "wreck", "seven beats, the last as breakup and wreck")
	var lm = JSON.parse_string(FileAccess.get_file_as_string("res://bench/look_moments_slice_vigil_prism.json"))
	check(lm is Dictionary and (lm.get("cameras", []) as Array).map(func(c): return int(c)) == [170, 26], "look_bench rows at cameras 170 and 26")
	var codes := {}
	for r in (lm.get("rows", []) if lm is Dictionary else []):
		var tgt: Array = r["tgt"]
		var code: String = HT.code_for(str(tgt[0]), str(tgt[1]))
		check(code == str(r["expect_code"]), "row %s draws %s" % [str(r["id"]), code])
		codes[code] = int(codes.get(code, 0)) + 1
		check(bool(r.get("deadstar", false)), "row %s is on the dead-star board" % str(r["id"]))
	check(int(codes.get("V16_37", 0)) == 4 and int(codes.get("I15_11", 0)) == 4, "four rows each: intact, stage 2, stage 4, wreck (%s)" % str(codes))
	bench.free()
	print("SLICE_SETUP failures=%d" % fails)
	quit(1 if fails > 0 else 0)
