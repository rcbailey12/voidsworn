extends "res://world/stop_sky_shots.gd"
# Issue 1272: first battle load at a stop after the sector's plain sky is already baked (as the sector map does), so the
# number is the extra cost a mood stop adds. Loads a plain stop first (primes the bake cache), frees it, then times the
# target stop: ms from begin_with to the end of warm-up, and the worst frame in the first 180 frames after it.
# godot --path godot --resolution 1280x720 --script res://world/stop_sky_timing.gd -- --stop-kind plain|boss|salvage|rival [--no-stop]
# Run each kind in its own process with an empty profile (APPDATA) so the disk bake cache starts empty every time.
var no_stop := false   # --no-stop: the same stop's scene and fleet with no mood, the baseline for that stop
const RUN := {"sector": 2, "map": {"fac": "hegemony", "region": "frontier", "biome": {"rock": "stone", "planet": 4},
	"cols": [[{"type": "battle"}], [{"type": "elite"}, {"type": "event"}], [{"type": "boss"}]]}}

func _load(kind: String) -> Array:
	var fac := "corsair" if kind == "rival" else "hegemony"
	var enemies := ["c_raider", "c_raider", "c_raider"] if kind == "rival" else ["h_picket", "h_dominion", "h_picket"]
	var sc := {"seed": 1272, "sector": 2, "admiral": "vex", "fleet": ["penitent", "harrow", "warden", "warden"],
		"enemies": enemies, "fac": fac, "obj": "rout", "shape": "open", "map": "graveyard" if kind == "salvage" else "storm",
		"dep": "line", "kind": "boss" if kind == "boss" else "battle", "node": 7 if kind != "prime" else 3}
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = str(OS.get_environment("VS_TIMING_QUALITY")) if OS.get_environment("VS_TIMING_QUALITY") != "" else "high"
	var api = API.new()
	api.load_rules()
	api.new_battle_scenario(sc, 1272)
	api.R.B["biome"] = RUN["map"]["biome"]
	api.R.B["cfg"]["node"] = sc["node"]
	b.args["sector_setting"] = WORLD.sector_setting(RUN)
	if not no_stop: b.args["stop"] = MAIN.stop_of(api, RUN)
	root.add_child(b)
	b.tips_off = true
	b.battle_cfg = sc
	var t0 := Time.get_ticks_usec()
	b.begin_with(api)
	while b.warming or b.busy:
		await process_frame
	var load_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	var last := Time.get_ticks_usec()
	for i in 180:
		await process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	return [b, load_ms, worst]


func _process(delta: float) -> bool:
	return super._process(delta) if started != 0 else false


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		if argv[i] == "--mode": mode = argv[i + 1]
	if mode == "r512_lookdev":
		await super._run()
		return
	started = 0
	root.size = Vector2i(1280, 720)
	BL.set_look("cine", false)
	var kind := "plain"
	for i in argv.size() - 1:
		if argv[i] == "--stop-kind": kind = argv[i + 1]
	no_stop = "--no-stop" in argv
	var target_no_stop := no_stop
	no_stop = false
	var prime: Array = await _load("prime")
	no_stop = target_no_stop
	print("STOP_TIMING prime plain load_ms %.0f worst_frame_ms %.1f" % [prime[1], prime[2]])
	prime[0].queue_free()
	for i in 10: await process_frame
	var r: Array = await _load(kind)
	print("STOP_TIMING %s%s load_ms %.0f worst_frame_ms %.1f mood %s" % [kind, " no-stop" if no_stop else "", r[1], r[2], r[0].world.setting.get("mood", "none")])
	quit(0)


# Issue 3242: look-dev A/B measurements use the same setup and output arguments as pictures.
func _run_extra_lookdev_part() -> bool:
	if part != "timing":
		return false
	await _part_timing()
	return true


func _median(vals: Array) -> float:
	if vals.is_empty(): return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[s.size() / 2])


func _p95(vals: Array) -> float:
	if vals.is_empty(): return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[mini(s.size() - 1, int(floor(float(s.size()) * 0.95)))])


func _measure_case(b, label: String, cam_r: float, focus: Vector3, hero_dir: Vector3, animate: bool,
		hero_radius: Variant = null) -> Dictionary:
	var footprint: Variant = b.world._sky_landmarks["hs_extent"] if hero_radius == null else hero_radius
	if not _require_preview_hero(b, cam_r, focus, hero_dir, footprint).has_area():
		return {}
	_set_fx_clock_frozen(b, true)
	var vrid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vrid, true)
	for i in 45:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(i) * 0.0167)
		else: RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
		await process_frame
	var gpus: Array = []
	var frames: Array = []
	var draws: Array = []
	var last := Time.get_ticks_usec()
	for i in 120:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(45 + i) * 0.0167)
		else: RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
		await process_frame
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(vrid)
		if is_finite(gpu_ms) and gpu_ms > 0.0:
			gpus.append(gpu_ms)
		draws.append(RenderingServer.viewport_get_render_info(vrid, 0, 2))
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var tex_mib := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / (1024.0 * 1024.0)
	return {
		"label": label,
		"cam_r": cam_r,
		"samples": gpus.size(),
		"gpu_median_ms": snappedf(_median(gpus), 0.001),
		"gpu_p95_ms": snappedf(_p95(gpus), 0.001),
		"frame_median_ms": snappedf(_median(frames), 0.001),
		"frame_p95_ms": snappedf(_p95(frames), 0.001),
		"draw_calls": int(_median(draws)),
		"texture_mib": snappedf(tex_mib, 0.1),
	}


func _part_timing() -> void:
	# Diagnostic preview A/B timing and same-seed RGBA8 vs RGBA16F bake/load/VRAM measurements.
	# This is NOT the RULEBOOK 3.9 / #207 binding gate (which runs separately via bench/scene_gate.tscn).
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
	if b == null:
		quit(1)
		return
	var focus := Vector3.ZERO
	var flagship = null
	for v in b.views.values():
		focus += v.position
		if str(v.u.get("side", "")) == "player" and flagship == null: flagship = v
	focus /= maxf(1.0, float(b.views.size()))
	var c26_focus: Vector3 = flagship.position if flagship != null else focus
	var dome := _battle_dome(b)
	var sun_dir: Vector3 = dome["hs_world"]

	# Explicit same-seed RGBA8 vs RGBA16F cold bake, warm disk load, and texture memory A/B.
	var nonce := Time.get_ticks_msec()
	var tag8 := "timing8_%d" % nonce
	var cold8: Dictionary = await b.world.rebake_sky_preview(false, tag8)
	await _wait_baker_idle(b.world._baker)
	BAKER.evict_memory(String(cold8.get("cache_key", "")))
	var warm8: Dictionary = await b.world.rebake_sky_preview(false, tag8)

	var tag16 := "timing16_%d" % nonce
	var cold16: Dictionary = await b.world.rebake_sky_preview(true, tag16)
	await _wait_baker_idle(b.world._baker)
	BAKER.evict_memory(String(cold16.get("cache_key", "")))
	var warm16: Dictionary = await b.world.rebake_sky_preview(true, tag16)

	var rows := {}
	# Baseline is the player default sky on the old RGBA8 bake (the control arm; battles bake RGBA16F since 1502 run 2).
	await b.world.rebake_sky_preview(false, tag8)
	rows["baseline_rgba8_c170"] = await _measure_case(b, "baseline_rgba8_c170", 170.0, focus, sun_dir, false)
	rows["baseline_rgba8_c26"] = await _measure_case(b, "baseline_rgba8_c26", 26.0, c26_focus, sun_dir, false)

	# Preview cases run on RGBA16F sky bake + HS3 + P1 + ST-B + gas detail.
	await b.world.rebake_sky_preview(true, tag16)
	for spec in [
		["hs3_p1_stb_static", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"animate_disc": false, "quality": quality, "viewport_height": float(res.y)}, false],
		["hs3_p1_stb_anim", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"animate_disc": true, "quality": quality, "viewport_height": float(res.y)}, true],
	]:
		var key: String = spec[0]
		b.world.apply_sky_preview(spec[1])
		for shot in [[170.0, focus], [26.0, c26_focus]]:
			var radius: float = shot[0]
			var label := "%s_c%d" % [key, int(radius)]
			rows[label] = await _measure_case(b, label, radius, shot[1], sun_dir, bool(spec[2]))
	# The new gas branches aren't in the Sun's shot. Time the other two directions as well.
	rows["p1_veil_c26"] = await _measure_case(b, "p1_veil_c26", 26.0, c26_focus, dome["gal_world"], false, SKY.GALAXY_HERO_RADIUS_DEG)
	rows["nebula_bank_c170"] = await _measure_case(b, "nebula_bank_c170", 170.0, focus, dome["bank_world"], false, SKY.NEBULA_HERO_RADIUS_DEG)
	if _capture_failed:
		return

	var summary := {
		"scope": "diagnostic_preview_ab_only",
		"binding_gate_note": "See bench207/summary.json (res://bench/scene_gate.tscn) for the RULEBOOK 3.9 #207 binding gate.",
		"resolution": "%dx%d" % [res.x, res.y],
		"quality": quality,
		"renderer": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"sky_bake_ab": {
			"rgba8": {
				"format": cold8["format"],
				"bytes": cold8["bytes"],
				"mib": cold8["mib"],
				"cold_bake_ms": cold8["elapsed_ms"],
				"warm_disk_load_ms": warm8["elapsed_ms"],
			},
			"rgba16f": {
				"format": cold16["format"],
				"is_rgbah": cold16["is_rgbah"],
				"bytes": cold16["bytes"],
				"mib": cold16["mib"],
				"cold_bake_ms": cold16["elapsed_ms"],
				"warm_disk_load_ms": warm16["elapsed_ms"],
			},
			"vram_delta_mib": snappedf(float(cold16["mib"]) - float(cold8["mib"]), 0.01),
		},
		"delta_c170_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c170"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c170"]["gpu_median_ms"]), 0.001),
		"delta_c170_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c170"]["gpu_median_ms"]), 0.001),
		"delta_c26_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c26"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c26"]["gpu_median_ms"]), 0.001),
		"delta_c26_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c26"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c26"]["gpu_median_ms"]), 0.001),
		"rows": rows,
	}
	var out_name := "timing_%dx%d.json" % [res.x, res.y]
	_write_json(out_name, summary)
	print("SKY_R512_TIMING %s (diagnostic preview A/B) c170_base_rgba8=%.3fms c170_static=%.3fms (d=%.3fms) c170_anim=%.3fms (d=%.3fms) bake8=%.1fms/%.1fms bake16=%.1fms/%.1fms" % [
		summary["resolution"],
		rows["baseline_rgba8_c170"]["gpu_median_ms"],
		rows["hs3_p1_stb_static_c170"]["gpu_median_ms"], summary["delta_c170_static_gpu_ms"],
		rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"], summary["delta_c170_anim_gpu_ms"],
		cold8["elapsed_ms"], warm8["elapsed_ms"], cold16["elapsed_ms"], warm16["elapsed_ms"],
	])
	b.queue_free()
	await _frames(4)
