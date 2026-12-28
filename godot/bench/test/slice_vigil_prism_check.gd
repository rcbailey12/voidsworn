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
const WORLD := preload("res://world/world.gd")
const MAP_GEN := preload("res://rules/map_gen.gd")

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
		return {"load": {"worst_frame_ms": load_w}, "frame_ms": {"p99": p99, "worst": worst}, "late_shaders": late, "late_watch": true,
			"events": {"first_volley": {"worst_frame_ms": fu}, "first_shield_break": {"worst_frame_ms": fu * 0.9},
				"first_wound": {"worst_frame_ms": fu * 0.8}, "first_death": {"worst_frame_ms": fu * 0.5}},
			"flash": {"busiest_second": fl}, "memory_parked": {"texture_mb": tex, "buffer_mb": buf, "process_rss_mb": tex * 3.0},
			"ship_textures": {"V16_37": {"payload_mb": 40.0}, "I15_11": {"payload_mb": 30.0}}}
	var rows: Array = [row.call(9, 30.0, 1400.0, 1200.0, 900.0, 100.0, 50.0, 2), row.call(0, 7.0, 15.0, 200.0, 12.0, 100.0, 50.0, 3),
		row.call(1, 8.0, 16.0, 240.0, 14.0, 104.0, 50.0, 1), row.call(0, 7.5, 14.0, 210.0, 13.0, 103.0, 51.0, 2),
		row.call(0, 6.0, 10.0, 170.0, 9.0, 101.0, 50.0, 2)]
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
	check(is_equal_approx(sm["rss_drift_after_battle2_pct"], 4.0), "five parked stages use battle 2 as the RSS baseline")
	check(S._memory_drift(rows.slice(0, 4), "texture_mb") == null, "four battles cannot prove five-battle drift")
	var partial := rows.duplicate(true)
	partial[3]["memory_parked"]["process_rss_mb"] = null
	partial[3]["memory_parked"]["buffer_mb"] = 0
	partial[3]["late_watch"] = false
	var incomplete: Dictionary = bench._timing_summary(partial)
	check(incomplete.rss_drift_after_battle2_pct == null and incomplete.buffer_drift_after_battle2_pct == null,
		"missing RSS and zero GPU counters are unmeasured")
	check(incomplete.warm_late_shaders_max == null, "disabled shader watch cannot pass")
	var fx := {"flash_log": PackedFloat64Array([0.1]), "flash_area_log": [], "flash_area_logging": false}
	bench._start_flashes(fx)
	fx.flash_log.append_array(PackedFloat64Array([1.0, 0.75, 0.0, 0.5]))
	fx.flash_area_log.resize(8)
	var flash: Dictionary = bench._flash_busiest(fx)
	check(flash.counted == 4 and flash.requests == 8 and flash.busiest_second == 3 and flash.cap == 3 and flash.within_cap,
		"only new flash admissions count in (T - 1, T], even with out-of-order bookings")
	fx.flash_log.append(0.875)
	check(not bench._flash_busiest(fx).within_cap, "four flashes within one second exceed FLASH_CAP")
	# Artoo on 2c2d9b7d: a warm run that never reached a first use leaves the measure unmeasured, never green
	var short: Array = rows.duplicate(true)
	(short[2]["events"] as Dictionary).erase("first_wound")
	var sm2: Dictionary = bench._timing_summary(short)
	check(sm2["warm_first_use_worst_frame_ms"] == null, "a warm run without its wound leaves first use unmeasured (%s)" % str(sm2["warm_first_use_worst_frame_ms"]))
	check(sm2.warm_late_shaders_max == null, "a missing warm event cannot pass the shader target")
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
	# Neon on run 1: full-size frames, ships off the Hollow Sun's disc, the attacker on the target's lit (+x) side
	if lm is Dictionary:
		var sizes: Array = [lm.get("cell", []), lm.get("crop", {}).get("170", []), lm.get("crop", {}).get("26", [])]
		check(sizes.all(func(z): return (z as Array).map(func(v): return int(v)) == [1920, 1080]),
			"look_bench rows save full 1920 x 1080 frames at both cameras (%s)" % str(sizes))
		for r in lm.get("rows", []):
			var ta: Array = r.get("tgt_at", [34, 0])
			var aa: Array = r.get("att_at", [-34, 0])
			check(Vector2(float(ta[0]), float(ta[1])).length() > S.DISC_R.y * S.DISC_RSH * 1.05 and float(aa[0]) > float(ta[0]),
				"row %s: target %s outside the disc and haze, attacker %s on its lit side" % [str(r["id"]), str(ta), str(aa)])
	# the disc model is world.gd's own: these numbers move together or the check fails
	var profile := WORLD.playable_well_profile(3)
	check(is_equal_approx(profile.drop, S.DISC_DROP) and is_equal_approx(profile.core_r, S.DISC_RSH)
		and Vector2(profile.tilt_deg, profile.roll_deg).is_equal_approx(S.DISC_TILT_DEG),
		"the slice matches the playable Sector 3 core, drop and tilt")
	var wsrc := FileAccess.get_file_as_string("res://world/world.gd")
	for needle in ['opts.get("tilt_deg", disc_tilt)', 'opts.get("roll_deg", %.1f)' % S.DISC_TILT_DEG.y, "var base_radius := 15.0 * s",
			'opts.get("disc_outer_k", 3.8)', "reach_k := disc_out_k * (%.1f / 3.8)" % S.DISC_R.y, "Rsh * reach_k", "Rsh * %.2f" % S.DISC_R.x,
			"center.y -= profile.drop", "dead_star(center, profile.scale, profile)"]:
		check(wsrc.contains(needle), "world.gd dead_star still has '%s'" % needle)
	check(FileAccess.get_file_as_string("res://world/sky/hollow_sun_shader.gd").contains("const DEFAULT_SIZE_SCALE := %.1f" % (S.DISC_RSH / (15.0 * profile.scale))),
		"the shared radius and the playable scale give the expected shadow")
	check(FileAccess.get_file_as_string("res://render/board.gd").contains("const HS := %.1f" % S.HEX_S), "board hexes are still %.0f across" % S.HEX_S)
	check(not S.disc_clear(0.0, 3.0, 10.0, 30.0, Vector2(-25, 6)), "the former shallow well catches a hull three rows in front")
	for offset in MAP_GEN._disk(3):
		if MAP_GEN._cloud_distance(offset) == 3:
			check(S.disc_clear(offset.x, offset.y), "the live disc clears ring three at %s" % offset)
	check(S.disc_clear(-5.0, 0.0), "a hull five hexes to the dead star's low side has the disc under it")
	var ds: Dictionary = solo["deadstar"]
	var used: Array = [solo["att_start"], solo["tgt_at"]]
	used.append_array(solo["move"]["path"])
	for f in R.footOf(T):
		used.append(f)
	var bad := used.filter(func(h): return not S.disc_clear(float(h["q"]) - float(ds["q"]), float(h["r"]) - float(ds["r"])))
	check(bad.is_empty(), "every hex the slice flies through or parks on is clear of the Hollow Sun's disc (%s)" % str(bad))
	# the silhouette's extent, and the process RAM reader
	var sil := Image.create_empty(64, 36, false, Image.FORMAT_RGB8)
	sil.fill_rect(Rect2i(10, 12, 30, 5), Color.WHITE)
	var ex: Dictionary = S.silhouette_extent(sil)
	check(int(ex["w"]) == 30 and int(ex["h"]) == 5 and int(ex["x0"]) == 10, "silhouette extent reads a 30 x 5 bar (%s)" % str(ex))
	check(int(S.silhouette_extent(Image.create_empty(8, 8, false, Image.FORMAT_RGB8))["w"]) == 0, "an empty silhouette is 0 long")
	# Artoo on dd96ca70: the stamp strip lies over a picture's bottom rows. A small off-centre hull plus a bright strip:
	# measuring the picture (the old route) reads the strip as ship; the raw mask route reads the hull alone.
	var crop := Image.create_empty(640, 360, false, Image.FORMAT_RGB8)
	crop.fill_rect(Rect2i(40, 50, 40, 6), Color.WHITE)
	var stamped := crop.duplicate() as Image
	stamped.fill_rect(Rect2i(0, 330, 640, 30), Color.WHITE)
	check(int(S.silhouette_extent(stamped)["w"]) != 40, "the old route (measuring the stamped picture) misreads the length (%d px)" % int(S.silhouette_extent(stamped)["w"]))
	var gpath := OS.get_user_data_dir().path_join("slice_check_godot.mask")
	var bpath := OS.get_user_data_dir().path_join("slice_check_blender.mask")
	check(S.write_mask(crop, gpath) == OK, "the raw mask writes")
	var bimg := Image.create_empty(640, 360, false, Image.FORMAT_RGB8)
	bimg.fill_rect(Rect2i(39, 49, 41, 7), Color.WHITE)
	S.write_mask(bimg, bpath)
	var gm: Image = S.read_mask(gpath, Vector2i(640, 360))
	var bmk: Image = S.read_mask(bpath, Vector2i(640, 360))
	check(gm != null and bmk != null and S.read_mask(gpath, Vector2i(64, 36)) == null, "raw masks read back at their size only")
	var cmp: Dictionary = S.silhouette_compare(gm, bmk, 3.0)
	check(int(cmp["godot_px"]) == 40 and int(cmp["blender_px"]) == 41 and bool(cmp["measured"]) and is_equal_approx(float(cmp["diff_pct"]), 2.5)
		and bool(cmp["within_bar"]), "the raw route measures 40 vs 41 px, +2.5%%, within 3%% (%s px, %s px, %s)" % [str(cmp["godot_px"]), str(cmp["blender_px"]), str(cmp["diff_pct"])])
	var edge := Image.create_empty(640, 360, false, Image.FORMAT_RGB8)
	edge.fill_rect(Rect2i(0, 100, 200, 8), Color.WHITE)
	S.write_mask(edge, gpath)
	var cut: Dictionary = S.silhouette_compare(S.read_mask(gpath, Vector2i(640, 360)), bmk, 3.0)
	check(not bool(cut["measured"]) and cut["diff_pct"] == null and cut["within_bar"] == null and bool(cut["godot_clipped"]),
		"a silhouette cut by the crop's edge is not measured")
	DirAccess.remove_absolute(gpath)
	DirAccess.remove_absolute(bpath)
	var rss: Dictionary = S._process_rss()
	if OS.get_name() == "Linux" or OS.get_name() == "Windows":
		check(rss.get("process_rss_mb") != null and float(rss["process_rss_mb"]) > 10.0, "process RAM is read (%s)" % str(rss))
	bench.free()
	print("SLICE_SETUP failures=%d" % fails)
	quit(1 if fails > 0 else 0)
