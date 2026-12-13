extends RefCounted
# Issue 3539 / 1502 run 2: paired RGBA8 control (VS_SKY_HDR_BAKE=0) vs default RGBA16F head measurement
# on nebula_storm and deep_storm at cameras 26 and 170 (VRAM, cold bake, warm disk load, steady frame ms).
# Kept in its own script outside look_bench.gd so non-measuring look_bench.tscn picture runs stay classified as shared.

const BAKER := preload("res://world/world_bake.gd")
const CASES := [
	{"name": "nebula_storm", "biome": {"rock": "ice", "planet": 2}, "fac": "voidsworn", "seed": 1502},
	{"name": "deep_storm", "biome": {"rock": "carbon", "planet": 6}, "fac": "deathless", "seed": 1503},
]
const ARMS := [
	{"arm": "rgba8", "env": "0", "expect_hdr": false},
	{"arm": "rgba16f", "env": "", "expect_hdr": true},
]


static func _median_ms(vals: Array) -> float:
	if vals.is_empty():
		return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[s.size() / 2])


static func _p95_ms(vals: Array) -> float:
	if vals.is_empty():
		return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[mini(s.size() - 1, int(floor(float(s.size()) * 0.95)))])


static func run(lb) -> void:
	var had_hdr := OS.has_environment("VS_SKY_HDR_BAKE")
	var old_hdr := OS.get_environment("VS_SKY_HDR_BAKE")
	var had_cache := OS.has_environment("VS_WORLD_CACHE")
	var old_cache := OS.get_environment("VS_WORLD_CACHE")
	var scratch_cache := OS.get_temp_dir().path_join("look_bench_sky_hdr_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(scratch_cache)
	OS.set_environment("VS_WORLD_CACHE", scratch_cache)
	var out_dir: String = lb.out.path_join("sky_hdr")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var terrain := {}
	for k in lb.STORM_HEXES:
		terrain[k] = "storm"
	var rows: Array = []
	var by_sky := {}
	var q := str(lb.args.get("env-quality", "max"))
	var tree: SceneTree = lb.get_tree()
	for sc in CASES:
		var sky_name: String = sc["name"]
		by_sky[sky_name] = {}
		for arm_cfg in ARMS:
			var arm_name: String = arm_cfg["arm"]
			var env_val: String = arm_cfg["env"]
			var expect_hdr: bool = bool(arm_cfg["expect_hdr"]) and RenderingServer.get_current_rendering_method() != "gl_compatibility"
			if env_val == "":
				OS.unset_environment("VS_SKY_HDR_BAKE")
			else:
				OS.set_environment("VS_SKY_HDR_BAKE", env_val)
			if lb.wld != null and is_instance_valid(lb.wld):
				lb.world.remove_child(lb.wld)
				lb.wld.queue_free()
				lb.wld = null
				await tree.process_frame
			BAKER.clear_static()
			await tree.process_frame
			lb.wld = load(lb.WORLD_PATH).new()
			lb.world.add_child(lb.wld)
			lb.wld.build({"map": {}, "terrain": terrain, "units": [{"q": 0, "r": 0}], "round": 1},
				{"biome": sc["biome"], "fac": sc["fac"], "hex_world": lb._hex, "camera": lb.cam, "environment": lb.env,
				"quality": q, "seed": int(sc["seed"]), "sky_stage": 1, "key_light": lb._bench_key()})
			var t0 := Time.get_ticks_msec()
			await tree.process_frame
			while int(lb.wld.pending_bakes) > 0 and Time.get_ticks_msec() - t0 < 120000:
				await tree.process_frame
			var baker = BAKER.service(tree)
			var t_save := Time.get_ticks_msec()
			while baker != null and bool(baker.busy_status().get("busy", false)) and Time.get_ticks_msec() - t_save < 30000:
				await tree.process_frame
			var hdr_on: bool = lb.wld._sky_hdr_enabled()
			if hdr_on != expect_hdr:
				lb.failed = "sky_hdr %s %s hdr_enabled=%s, expected %s" % [sky_name, arm_name, str(hdr_on), str(expect_hdr)]
			var initial_fmt := int(lb.wld.sky_bake_format)
			var want_fmt := Image.FORMAT_RGBAH if expect_hdr else Image.FORMAT_RGBA8
			if not lb.headless and initial_fmt != want_fmt:
				lb.failed = "sky_hdr %s %s initial world.build bound format=%d, expected %d" % [sky_name, arm_name, initial_fmt, want_fmt]
			var tag := "skyhdr_%s_%s" % [sky_name, arm_name]
			var cold: Dictionary = await lb.wld.rebake_sky_preview(hdr_on, tag)
			t_save = Time.get_ticks_msec()
			while baker != null and bool(baker.busy_status().get("busy", false)) and Time.get_ticks_msec() - t_save < 30000:
				await tree.process_frame
			var key := str(cold.get("cache_key", ""))
			if not key.is_empty():
				BAKER.evict_memory(key)
			var warm: Dictionary = await lb.wld.rebake_sky_preview(hdr_on, tag)
			if not lb.headless and str(warm.get("source", "")) not in ["loaded", "loaded RGBA16F"]:
				lb._warn("sky_hdr %s %s warm load source was %s (expected disk load)" % [sky_name, arm_name, str(warm.get("source", ""))])
			var frames_out := {}
			var frame_samples: Array = []
			for cam_r in [26, 170]:
				lb._cam(Vector3.ZERO, float(cam_r))
				for k in 16:
					await lb._step()
				if not lb.headless:
					var img: Image = lb._grab()
					if img == null:
						lb.failed = "sky_hdr empty frame for %s %s c%d" % [sky_name, arm_name, cam_r]
					else:
						var fname := "%s_%s_c%d.png" % [sky_name, arm_name, cam_r]
						var fpath := out_dir.path_join(fname)
						var err: Error = preload("res://tools/picture_provenance.gd").save_png(img, fpath, preload("res://tools/picture_provenance.gd").capture_stage())
						if err != OK or not FileAccess.file_exists(fpath) or not FileAccess.file_exists(fpath + ".provenance.json"):
							lb.failed = "sky_hdr failed saving %s (err=%d)" % [fname, int(err)]
						else:
							frames_out["c%d" % cam_r] = "sky_hdr/" + fname
							lb.report["stills"].append({"part": "sky_hdr", "id": "%s_%s" % [sky_name, arm_name], "cam": cam_r, "file": "sky_hdr/" + fname, "step": lb.steps})
				if cam_r == 170 and not lb.headless:
					var last_t := Time.get_ticks_usec()
					for k in 60:
						await lb._step()
						var now_t := Time.get_ticks_usec()
						frame_samples.append(float(now_t - last_t) / 1000.0)
						last_t = now_t
			var tex_mib := snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / (1024.0 * 1024.0), 0.01)
			var vid_mib := snappedf(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0), 0.01)
			var row := {
				"sky": sky_name,
				"arm": arm_name,
				"env_flag": env_val if env_val != "" else "unset",
				"hdr_enabled": hdr_on,
				"initial_bound_format": initial_fmt,
				"bake_format": int(warm.get("format", cold.get("format", -1))),
				"is_rgbah": bool(warm.get("is_rgbah", cold.get("is_rgbah", false))),
				"width": int(cold.get("width", 0)),
				"height": int(cold.get("height", 0)),
				"bake_bytes": int(cold.get("bytes", 0)),
				"bake_mib": float(cold.get("mib", 0.0)),
				"cold_bake_ms": float(cold.get("elapsed_ms", 0.0)),
				"cold_source": str(cold.get("source", "")),
				"warm_disk_load_ms": float(warm.get("elapsed_ms", 0.0)),
				"warm_source": str(warm.get("source", "")),
				"write_failed": int(baker.write_failed) if baker != null else 0,
				"texture_mem_mib": tex_mib,
				"video_mem_mib": vid_mib,
				"frame_median_ms": snappedf(_median_ms(frame_samples), 0.01),
				"frame_p95_ms": snappedf(_p95_ms(frame_samples), 0.01),
				"frames": frames_out,
			}
			rows.append(row)
			by_sky[sky_name][arm_name] = row
			lb._log("sky_hdr %s %s: fmt=%d mib=%.2f cold=%.1fms (%s) warm=%.1fms (%s) tex=%.1fMiB vid=%.1fMiB med=%.2fms" % [
				sky_name, arm_name, int(row["bake_format"]), float(row["bake_mib"]), float(row["cold_bake_ms"]),
				str(row["cold_source"]), float(row["warm_disk_load_ms"]), str(row["warm_source"]),
				tex_mib, vid_mib, float(row["frame_median_ms"])])
	var deltas := {}
	for sc in CASES:
		var sky_name: String = sc["name"]
		var r8: Dictionary = by_sky[sky_name].get("rgba8", {})
		var r16: Dictionary = by_sky[sky_name].get("rgba16f", {})
		deltas[sky_name] = {
			"bake_mib": snappedf(float(r16.get("bake_mib", 0.0)) - float(r8.get("bake_mib", 0.0)), 0.01),
			"cold_bake_ms": snappedf(float(r16.get("cold_bake_ms", 0.0)) - float(r8.get("cold_bake_ms", 0.0)), 0.1),
			"warm_disk_load_ms": snappedf(float(r16.get("warm_disk_load_ms", 0.0)) - float(r8.get("warm_disk_load_ms", 0.0)), 0.1),
			"texture_mem_mib": snappedf(float(r16.get("texture_mem_mib", 0.0)) - float(r8.get("texture_mem_mib", 0.0)), 0.01),
			"video_mem_mib": snappedf(float(r16.get("video_mem_mib", 0.0)) - float(r8.get("video_mem_mib", 0.0)), 0.01),
			"frame_median_ms": snappedf(float(r16.get("frame_median_ms", 0.0)) - float(r8.get("frame_median_ms", 0.0)), 0.01),
		}
	var summary := {
		"commit": str(lb.args.get("commit", "")),
		"godot": str(lb.report.get("godot", "")),
		"adapter": str(lb.report.get("adapter", "")),
		"renderer": RenderingServer.get_current_rendering_method(),
		"size": [lb.W, lb.H],
		"quality": q,
		"rows": rows,
		"rgba16f_minus_rgba8": deltas,
	}
	lb.report["parts"]["sky_hdr"] = summary
	var sf := FileAccess.open(out_dir.path_join("summary.json"), FileAccess.WRITE)
	if sf != null:
		sf.store_string(JSON.stringify(summary, " ") + "\n")
		sf.close()
	BAKER.clear_static()
	if had_hdr: OS.set_environment("VS_SKY_HDR_BAKE", old_hdr)
	else: OS.unset_environment("VS_SKY_HDR_BAKE")
	if had_cache: OS.set_environment("VS_WORLD_CACHE", old_cache)
	else: OS.unset_environment("VS_WORLD_CACHE")
	for f in DirAccess.get_files_at(scratch_cache):
		DirAccess.remove_absolute(scratch_cache.path_join(f))
	DirAccess.remove_absolute(scratch_cache)
