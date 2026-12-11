extends SceneTree
# Issues 3120 & 3635: all 5 galaxy variety plates must never draw a rectangle (exact 0 in outer ring raw and under
# 8x brightness stretch on BOTH source PNG and imported CompressedTexture2D, stepped halo inside inscribed ellipse,
# lossless mipmapped imports). Runtime battle and campaign map skies must deterministically select and bind all 5
# literal plate resource paths, scale resolution by quality tier (Low=512, Medium=1024, High/Ultra=2048), keep
# explicit bare "P1" callers and Shipyard Bay fixed on p1_galaxy / seed 0, and preserve Sector II's intentional
# no-galaxy Contested World rule (world_sky.gd:1484-1487).

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const WORLD := preload("res://world/world.gd")
const BAKE := preload("res://world/world_bake.gd")
const RING := 0.03
const EXPECTED_PLATES := ["p1_galaxy", "p2_sombrero", "p3_barred", "p4_elliptical", "p5_dwarf"]
const EXPECTED_PLATE_PATHS_2048 := [
	"res://world/sky/p1_galaxy_2048.png",
	"res://world/sky/p2_sombrero_2048.png",
	"res://world/sky/p3_barred_2048.png",
	"res://world/sky/p4_elliptical_2048.png",
	"res://world/sky/p5_dwarf_2048.png",
]
const EXPECTED_PLATE_PATHS_1024 := [
	"res://world/sky/p1_galaxy_1024.png",
	"res://world/sky/p2_sombrero_1024.png",
	"res://world/sky/p3_barred_1024.png",
	"res://world/sky/p4_elliptical_1024.png",
	"res://world/sky/p5_dwarf_1024.png",
]
const EXPECTED_PLATE_PATHS_512 := [
	"res://world/sky/p1_galaxy_512.png",
	"res://world/sky/p2_sombrero_512.png",
	"res://world/sky/p3_barred_512.png",
	"res://world/sky/p4_elliptical_512.png",
	"res://world/sky/p5_dwarf_512.png",
]
const EXPECTED_PATHS_BY_SIZE := {
	2048: EXPECTED_PLATE_PATHS_2048,
	1024: EXPECTED_PLATE_PATHS_1024,
	512: EXPECTED_PLATE_PATHS_512,
}
const MIN_MIPS := {2048: 10, 1024: 9, 512: 8}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "galaxy_edge_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _outer_ring_peaks(img: Image) -> Vector2:
	var work := img.duplicate() as Image
	if work.is_compressed():
		work.decompress()
	work.convert(Image.FORMAT_RGBA8)
	var w := work.get_width()
	var h := work.get_height()
	var bx := ceili(w * RING)
	var by := ceili(h * RING)
	var edge := 0.0
	var edge_x8 := 0.0
	for y in h:
		var in_band := y < by or y >= h - by
		for x in w:
			if not in_band and x >= bx and x < w - bx:
				continue
			var c := work.get_pixel(x, y)
			var raw_peak := maxf(maxf(c.r, c.g), maxf(c.b, c.a))
			edge = maxf(edge, raw_peak)
			edge_x8 = maxf(edge_x8, minf(raw_peak * 8.0, 1.0))
	return Vector2(edge, edge_x8)


func _plate(path: String, size: int) -> void:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	_check(img != null and not img.is_empty(), "%s loads" % path.get_file())
	if img == null or img.is_empty():
		return
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	_check(w == size and h == size / 2, "%s dimensions are %dx%d (got %dx%d)" % [path.get_file(), size, size / 2, w, h])
	var raw_peaks := _outer_ring_peaks(img)
	# Mean brightness on ellipses inscribed in the plate: a soft halo steps down to near black.
	var rings := [0.0, 0.0, 0.0]
	var half := Vector2(w - 1, h - 1) * 0.5
	for i in 72:
		var axis := Vector2.from_angle(TAU * float(i) / 72.0)
		for j in rings.size():
			var c := img.get_pixelv(Vector2i((Vector2.ONE + axis * [0.45, 0.60, 0.75][j]) * half))
			rings[j] += maxf(c.r, maxf(c.g, c.b)) / 72.0

	var import_txt := FileAccess.get_file_as_string(ProjectSettings.globalize_path(path + ".import"))
	_check(import_txt.contains("compress/mode=0") and import_txt.contains("mipmaps/generate=true")
		and import_txt.contains("process/fix_alpha_border=false") and import_txt.contains(".ctex")
		and not import_txt.contains("path.bptc"),
		"%s.import is lossless .ctex with mipmaps and no bptc" % path.get_file())
	_check(ResourceLoader.exists(path), "%s exists in ResourceLoader" % path.get_file())
	var tex := ResourceLoader.load(path) as Texture2D
	var timg := tex.get_image() if tex != null else null
	_check(tex != null and tex is CompressedTexture2D and tex.resource_path == path and timg != null
		and Vector2i(tex.get_size()) == Vector2i(size, size / 2)
		and timg.get_format() == Image.FORMAT_RGBA8 and timg.has_mipmaps()
		and timg.get_mipmap_count() >= int(MIN_MIPS[size]),
		"%s imports as lossless RGBA8 CompressedTexture2D %dx%d with mip-chain (mips=%d)" % [
			path.get_file(), size, size / 2, timg.get_mipmap_count() if timg != null else -1])
	var imp_peaks := _outer_ring_peaks(timg) if timg != null else Vector2(1.0, 1.0)
	print("%s: raw outer %d%% %.4f (x8 %.4f), imported outer %.4f (x8 %.4f), halo rings %.4f %.4f %.4f" % [
		path.get_file(), roundi(RING * 100.0), raw_peaks.x, raw_peaks.y, imp_peaks.x, imp_peaks.y, rings[0], rings[1], rings[2]])
	_check(raw_peaks.x == 0.0 and raw_peaks.y == 0.0,
		"%s: raw PNG outer ring must be exactly (0, 0, 0, 0) even under 8x stretch (found %.4f / x8 %.4f)" % [path.get_file(), raw_peaks.x, raw_peaks.y])
	_check(imp_peaks.x == 0.0 and imp_peaks.y == 0.0,
		"%s: imported CompressedTexture2D outer ring must be exactly (0, 0, 0, 0) even under 8x stretch (found %.4f / x8 %.4f)" % [path.get_file(), imp_peaks.x, imp_peaks.y])
	_check(rings[0] > rings[1] * 1.5 and rings[1] > rings[2] * 1.5 and rings[2] > 0.002,
		"%s: the halo must fade in steps inside the ellipse (%.4f, %.4f, %.4f)" % [path.get_file(), rings[0], rings[1], rings[2]])


func _check_battle_plate_bindings() -> void:
	# Pick up to 5 distinct seeds (using raw seeds 1..5 as fallback if seed variety regresses),
	# then verify live world.build() binds all 5 literal 2048 plate paths as unique textures.
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "neb"}, "units": [{"q": 0, "r": 0}]}
	var tried_plates := {}
	var sampled_seeds: Array[int] = []
	for sd in range(1, 200):
		var chosen_plate := SKY.galaxy_plate_for_seed(sd)
		if tried_plates.has(chosen_plate):
			continue
		tried_plates[chosen_plate] = sd
		sampled_seeds.append(sd)
		if sampled_seeds.size() == EXPECTED_PLATE_PATHS_2048.size():
			break
	for fallback_sd in range(1, 6):
		if sampled_seeds.size() >= EXPECTED_PLATE_PATHS_2048.size():
			break
		if not sampled_seeds.has(fallback_sd):
			sampled_seeds.append(fallback_sd)

	var unique_paths := {}
	var seed_by_path := {}
	for sd: int in sampled_seeds:
		var env := Environment.new()
		var w = WORLD.new()
		root.add_child(w)
		await w.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": sd,
			"hex_world": hw, "environment": env, "quality": "high"})
		var mat: ShaderMaterial = w._sky_mat
		var gtex: Texture2D = mat.get_shader_parameter("gal_tex") as Texture2D if mat != null else null
		var bound_path := gtex.resource_path if gtex != null else ""
		_check(w.has_player_sky() and mat != null
			and is_equal_approx(float(mat.get_shader_parameter("gal_enabled")), 1.0)
			and gtex != null and not bound_path.is_empty()
			and EXPECTED_PLATE_PATHS_2048.has(bound_path),
			"battle seed %d binds a valid literal 2048 galaxy plate (got %s)" % [sd, bound_path if not bound_path.is_empty() else "<null>"])
		if not bound_path.is_empty():
			unique_paths[bound_path] = true
			if not seed_by_path.has(bound_path):
				seed_by_path[bound_path] = sd
		w.queue_free()
		await process_frame

	_check(unique_paths.size() == EXPECTED_PLATE_PATHS_2048.size(),
		"battle runtime bound %d/%d distinct literal galaxy paths (unique=%s, seeds=%s)" % [
			unique_paths.size(), EXPECTED_PLATE_PATHS_2048.size(), str(unique_paths.keys()), str(sampled_seeds)])
	for lit_path: String in EXPECTED_PLATE_PATHS_2048:
		_check(unique_paths.has(lit_path), "battle runtime covered literal plate path %s" % lit_path)

	# Replay determinism on a non-P1 battle seed.
	var replay_lit := "res://world/sky/p2_sombrero_2048.png"
	if seed_by_path.has(replay_lit):
		var replay_sd: int = int(seed_by_path[replay_lit])
		var env_r := Environment.new()
		var w_r = WORLD.new()
		root.add_child(w_r)
		await w_r.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": replay_sd,
			"hex_world": hw, "environment": env_r, "quality": "high"})
		var gtex_r: Texture2D = w_r._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w_r._sky_mat != null else null
		_check(gtex_r != null and gtex_r.resource_path == replay_lit,
			"battle seed %d replays deterministically with %s" % [replay_sd, replay_lit])

		# Quality-tier resolution on live battle sky (no explicit galaxy_res override).
		for tier_case in [
			["low", "res://world/sky/p2_sombrero_512.png", 512],
			["medium", "res://world/sky/p2_sombrero_1024.png", 1024],
			["high", "res://world/sky/p2_sombrero_2048.png", 2048],
			["ultra", "res://world/sky/p2_sombrero_2048.png", 2048],
		]:
			var q_name: String = tier_case[0]
			var q_lit: String = tier_case[1]
			var q_res: int = int(tier_case[2])
			var env_q := Environment.new()
			var w_q = WORLD.new()
			root.add_child(w_q)
			await w_q.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": replay_sd,
				"hex_world": hw, "environment": env_q, "quality": q_name})
			var qtex: Texture2D = w_q._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w_q._sky_mat != null else null
			var qpath := qtex.resource_path if qtex != null else "<null>"
			_check(qtex != null and qpath == q_lit and int(w_q._sky_landmarks.get("galaxy_res", -1)) == q_res,
				"battle quality='%s' binds %s (got %s, res=%s)" % [q_name, q_lit, qpath, str(w_q._sky_landmarks.get("galaxy_res", -1))])
			w_q.queue_free()
			await process_frame

		# Explicit bare "P1" preview caller MUST strictly stay on p1_galaxy across non-P1 seeds (never swap).
		for non_p1_lit: String in [
			"res://world/sky/p2_sombrero_2048.png",
			"res://world/sky/p3_barred_2048.png",
			"res://world/sky/p4_elliptical_2048.png",
			"res://world/sky/p5_dwarf_2048.png",
		]:
			if not seed_by_path.has(non_p1_lit):
				continue
			var nsd: int = int(seed_by_path[non_p1_lit])
			w_r.apply_sky_preview({"stage": 3, "companion": "P1", "seed": nsd, "star_style": "STB", "quality": "high"})
			var p1tex: Texture2D = w_r._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w_r._sky_mat != null else null
			var p1path := p1tex.resource_path if p1tex != null else "<null>"
			_check(p1tex != null and p1path == "res://world/sky/p1_galaxy_2048.png",
				"explicit bare companion='P1' stays on res://world/sky/p1_galaxy_2048.png for seed %d (got %s)" % [nsd, p1path])
		w_r.queue_free()
		await process_frame


func _check_shipyard_bay_fixed_sky() -> void:
	# Shipyard Bay (build_bay_sky) must keep its original fixed _sky_seed == 0 and p1_galaxy plate across sectors.
	var bay_runs := [
		{"sector": 1, "map": {"fac": "voidsworn", "biome": {"rock": "ice", "planet": 2}, "cols": []}},
		{"sector": 2, "map": {"fac": "hegemony", "biome": {"rock": "stone", "planet": 4}, "cols": []}},
		{"sector": 3, "map": {"fac": "corsair", "biome": {"rock": "carbon", "planet": 6}, "cols": []}},
	]
	for run_dict: Dictionary in bay_runs:
		var env_bay := Environment.new()
		var wb = WORLD.new()
		root.add_child(wb)
		wb.build_bay_sky(env_bay, run_dict, Vector3(0.2, 0.1, -0.9).normalized(), 1080.0)
		var bmat: ShaderMaterial = wb._sky_mat
		var btex: Texture2D = bmat.get_shader_parameter("gal_tex") as Texture2D if bmat != null else null
		var bpath := btex.resource_path if btex != null else "<null>"
		var expected_bay := "res://world/sky/p1_galaxy_512.png" if wb.quality == "low" else "res://world/sky/p1_galaxy_2048.png"
		_check(wb._sky_seed == 0 and bmat != null
			and is_equal_approx(float(bmat.get_shader_parameter("gal_enabled")), 1.0)
			and btex != null and bpath == expected_bay,
			"build_bay_sky sector %d keeps fixed _sky_seed=0 and %s (seed=%d, got %s)" % [
				int(run_dict["sector"]), expected_bay, wb._sky_seed, bpath])
		wb.queue_free()
		await process_frame


func _check_campaign_map_plate_bindings() -> void:
	var base_run := {
		"sector": 1,
		"map": {
			"fac": "hegemony",
			"region": "frontier",
			"biome": {"rock": "stone", "planet": 4},
			"cols": [[{"type": "shipyard"}], [{"type": "battle"}]],
			"edges": [[0, 1]],
		},
	}
	var base_setting := WORLD.sector_setting(base_run)
	var cam_dir := Vector3(0.0, 0.79, 0.62).normalized()

	var env := Environment.new()
	var w = WORLD.new()
	root.add_child(w)
	var tried_plates := {}
	var sampled_lseeds: Array[int] = []
	for lseed in range(100, 700):
		var comp := SKY.campaign_map_sky_composition(int(base_setting["seed"]), 1, "frontier", lseed, base_setting, cam_dir, 36.0)
		var comp_plate := String(comp.get("gal_plate", ""))
		if comp_plate.is_empty() or tried_plates.has(comp_plate):
			continue
		tried_plates[comp_plate] = lseed
		sampled_lseeds.append(lseed)
		if sampled_lseeds.size() == EXPECTED_PLATE_PATHS_2048.size():
			break
	for fallback_ls in range(100, 105):
		if sampled_lseeds.size() >= EXPECTED_PLATE_PATHS_2048.size():
			break
		if not sampled_lseeds.has(fallback_ls):
			sampled_lseeds.append(fallback_ls)

	var unique_paths := {}
	var seed_by_path := {}
	for lseed: int in sampled_lseeds:
		var lm: Dictionary = w.build_campaign_map_sky(env, base_run, {
			"bake": false, "prime_planet": false, "quality": "high", "region": "frontier",
			"layout_seed": lseed, "fov": 36.0, "cam_dir": cam_dir,
		})
		var mat: ShaderMaterial = w._sky_mat
		var gtex: Texture2D = mat.get_shader_parameter("gal_tex") as Texture2D if mat != null else null
		var bound_path := gtex.resource_path if gtex != null else ""
		_check(w.has_player_sky() and mat != null
			and is_equal_approx(float(mat.get_shader_parameter("gal_enabled")), 1.0)
			and gtex != null and EXPECTED_PLATE_PATHS_2048.has(bound_path)
			and String(lm.get("gal_tex_path", "")) == bound_path,
			"campaign map layout_seed %d binds a valid literal 2048 galaxy plate (got %s)" % [lseed, bound_path if not bound_path.is_empty() else "<null>"])
		if not bound_path.is_empty():
			unique_paths[bound_path] = true
			if not seed_by_path.has(bound_path):
				seed_by_path[bound_path] = lseed

	_check(unique_paths.size() == EXPECTED_PLATE_PATHS_2048.size(),
		"campaign map runtime bound %d/%d distinct literal galaxy paths (unique=%s)" % [
			unique_paths.size(), EXPECTED_PLATE_PATHS_2048.size(), str(unique_paths.keys())])
	for lit_path: String in EXPECTED_PLATE_PATHS_2048:
		_check(unique_paths.has(lit_path), "campaign map runtime covered literal plate path %s" % lit_path)

	# Determinism + quality-tier resolution on campaign map sky (no explicit galaxy_res override).
	var barred_lit := "res://world/sky/p3_barred_2048.png"
	if seed_by_path.has(barred_lit):
		var replay_seed: int = int(seed_by_path[barred_lit])
		var lm_a: Dictionary = w.build_campaign_map_sky(env, base_run, {
			"bake": false, "prime_planet": false, "quality": "high", "region": "frontier",
			"layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir,
		})
		var path_a: String = (w._sky_mat.get_shader_parameter("gal_tex") as Texture2D).resource_path
		var lm_b: Dictionary = w.build_campaign_map_sky(env, base_run, {
			"bake": false, "prime_planet": false, "quality": "high", "region": "frontier",
			"layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir,
		})
		var path_b: String = (w._sky_mat.get_shader_parameter("gal_tex") as Texture2D).resource_path
		_check(path_a == path_b and path_a == barred_lit and lm_a["gal_plate"] == lm_b["gal_plate"],
			"campaign map layout_seed %d replays deterministically with %s" % [replay_seed, path_a])

		for tier_case in [
			["low", "res://world/sky/p3_barred_512.png", 512],
			["medium", "res://world/sky/p3_barred_1024.png", 1024],
			["high", "res://world/sky/p3_barred_2048.png", 2048],
		]:
			var q_name: String = tier_case[0]
			var q_lit: String = tier_case[1]
			var q_res: int = int(tier_case[2])
			var lm_q: Dictionary = w.build_campaign_map_sky(env, base_run, {
				"bake": false, "prime_planet": false, "quality": q_name, "region": "frontier",
				"layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir,
			})
			var qtex: Texture2D = w._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w._sky_mat != null else null
			var qpath := qtex.resource_path if qtex != null else "<null>"
			_check(qtex != null and qpath == q_lit and int(lm_q.get("galaxy_res", -1)) == q_res,
				"campaign map quality='%s' binds %s (got %s, res=%s)" % [q_name, q_lit, qpath, str(lm_q.get("galaxy_res", -1))])

		# Explicit bare companion="P1" override on build_campaign_map_sky must bind p1_galaxy, not p3_barred.
		w.build_campaign_map_sky(env, base_run, {
			"bake": false, "prime_planet": false, "quality": "high", "region": "frontier",
			"layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir, "companion": "P1",
		})
		var p1tex: Texture2D = w._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w._sky_mat != null else null
		var p1path := p1tex.resource_path if p1tex != null else "<null>"
		_check(p1tex != null and p1path == "res://world/sky/p1_galaxy_2048.png",
			"campaign map explicit bare companion='P1' binds res://world/sky/p1_galaxy_2048.png (got %s)" % p1path)

	# Preserve world_sky.gd intentional Sector II Contested World no-galaxy landmark rule.
	var s2_world_run := {
		"sector": 2,
		"map": {
			"fac": "hegemony",
			"region": "world",
			"biome": {"rock": "stone", "planet": 3},
			"cols": [[{"type": "shipyard"}], [{"type": "battle"}]],
			"edges": [[0, 1]],
		},
	}
	var s2_setting := WORLD.sector_setting(s2_world_run)
	var all_omitted := true
	for lseed in range(1, 26):
		var c2 := SKY.campaign_map_sky_composition(int(s2_setting["seed"]), 2, "world", lseed, s2_setting, cam_dir, 36.0)
		if String(c2.get("gal_mode", "")) != "omitted" or String(c2.get("companion", "")) != "" or String(c2.get("gal_plate", "")) != "":
			all_omitted = false
			break
	_check(all_omitted, "Sector II world region omits galaxy across all 25 tested seeds (world_sky.gd:1484-1487)")
	var lm_s2: Dictionary = w.build_campaign_map_sky(env, s2_world_run, {
		"bake": false, "prime_planet": false, "region": "world", "layout_seed": 202, "fov": 36.0, "cam_dir": cam_dir,
	})
	var mat_s2: ShaderMaterial = w._sky_mat
	_check(w.has_player_sky() and mat_s2 != null
		and is_zero_approx(float(mat_s2.get_shader_parameter("gal_enabled")))
		and mat_s2.get_shader_parameter("gal_tex") == null
		and String(lm_s2.get("gal_plate", "")) == "",
		"Sector II world live runtime build_campaign_map_sky keeps gal_enabled=0 and clears gal_tex")

	w.queue_free()
	await process_frame


func _run() -> void:
	_check(Array(SKY.GALAXY_PLATES) == EXPECTED_PLATES,
		"SKY.GALAXY_PLATES matches approved 5-galaxy set (%s)" % str(SKY.GALAXY_PLATES))
	for size: int in [2048, 1024, 512]:
		for lit_path: String in EXPECTED_PATHS_BY_SIZE[size]:
			_plate(lit_path, size)
	var sh: String = SKY.SKY_PREVIEW
	_check(not sh.contains("pow(max(gs.rgb"), "the sky shader must not lift the plate's faint light with pow()")
	_check(not sh.contains("min(inner.x, inner.y)"), "the sky shader must not clip the plate with a box")
	_check(sh.contains("float radial_mask = fray * (1.0 - smoothstep(0.80, 0.98, length((guv - 0.5) * 2.0)));"),
		"the sky shader clips the plate with its inscribed ellipse")
	_check(not sh.contains("(0.14 * rim)"), "the rim warp stays small so it never samples the clamped edge")
	_check(SKY.GALAXY_WIDTH_MIN_DEG >= 12.0 and SKY.GALAXY_WIDTH_MAX_DEG <= 14.0,
		"the plate stays 12 to 14 degrees wide (Ryan Dec 7, medium) (now %.1f to %.1f)" % [SKY.GALAXY_WIDTH_MIN_DEG, SKY.GALAXY_WIDTH_MAX_DEG])
	var hw := deg_to_rad(SKY.GALAXY_WIDTH_MAX_DEG * 0.5)
	_check(is_equal_approx(SKY.galaxy_support_radius(hw, hw * 0.5), asin(hw * 1.02)),
		"the shader cone just encloses the ellipse's long half-axis")
	await _check_battle_plate_bindings()
	await _check_shipyard_bay_fixed_sky()
	await _check_campaign_map_plate_bindings()
	WORLD.clear_static()
	BAKE.clear_static()
	await process_frame
	print("galaxy_edge_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
