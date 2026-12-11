extends SceneTree
# Issues 3120 & 3635: all 5 galaxy variety plates must never draw a rectangle (exact 0 in outer ring even under
# 8x brightness stretch, stepped halo inside inscribed ellipse, lossless mipmapped imports), and runtime battle
# and campaign map skies must deterministically select and bind all 5 plates while preserving Sector II's
# intentional no-galaxy Contested World rule (world_sky.gd:1438-1441).

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const WORLD := preload("res://world/world.gd")
const BAKE := preload("res://world/world_bake.gd")
const RING := 0.03
const EXPECTED_PLATES := ["p1_galaxy", "p2_sombrero", "p3_barred", "p4_elliptical", "p5_dwarf"]
const MIN_MIPS := {2048: 10, 1024: 9, 512: 8}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "galaxy_edge_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _plate(path: String, size: int) -> void:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	_check(img != null and not img.is_empty(), "%s loads" % path.get_file())
	if img == null or img.is_empty():
		return
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	_check(w == size and h == size / 2, "%s dimensions are %dx%d (got %dx%d)" % [path.get_file(), size, size / 2, w, h])
	var bx := ceili(w * RING)
	var by := ceili(h * RING)
	var edge := 0.0
	var edge_x8 := 0.0
	for y in h:
		var in_band := y < by or y >= h - by
		for x in w:
			if not in_band and x >= bx and x < w - bx:
				continue
			var c := img.get_pixel(x, y)
			var raw_peak := maxf(maxf(c.r, c.g), maxf(c.b, c.a))
			edge = maxf(edge, raw_peak)
			edge_x8 = maxf(edge_x8, minf(raw_peak * 8.0, 1.0))
	# Mean brightness on ellipses inscribed in the plate: a soft halo steps down to near black.
	var rings := [0.0, 0.0, 0.0]
	var half := Vector2(w - 1, h - 1) * 0.5
	for i in 72:
		var axis := Vector2.from_angle(TAU * float(i) / 72.0)
		for j in rings.size():
			var c := img.get_pixelv(Vector2i((Vector2.ONE + axis * [0.45, 0.60, 0.75][j]) * half))
			rings[j] += maxf(c.r, maxf(c.g, c.b)) / 72.0
	print("%s: outer %d%% ring peak %.4f (x8 %.4f), halo rings %.4f %.4f %.4f" % [
		path.get_file(), roundi(RING * 100.0), edge, edge_x8, rings[0], rings[1], rings[2]])
	_check(edge == 0.0 and edge_x8 == 0.0,
		"%s: the outer ring must be exactly (0, 0, 0, 0) even under 8x stretch (found %.4f / x8 %.4f)" % [path.get_file(), edge, edge_x8])
	_check(rings[0] > rings[1] * 1.5 and rings[1] > rings[2] * 1.5 and rings[2] > 0.002,
		"%s: the halo must fade in steps inside the ellipse (%.4f, %.4f, %.4f)" % [path.get_file(), rings[0], rings[1], rings[2]])

	var import_txt := FileAccess.get_file_as_string(ProjectSettings.globalize_path(path + ".import"))
	_check(import_txt.contains("compress/mode=0") and import_txt.contains("mipmaps/generate=true")
		and import_txt.contains("process/fix_alpha_border=false") and import_txt.contains(".ctex")
		and not import_txt.contains("path.bptc"),
		"%s.import is lossless .ctex with mipmaps and no bptc" % path.get_file())
	_check(ResourceLoader.exists(path), "%s exists in ResourceLoader" % path.get_file())
	var tex := ResourceLoader.load(path) as Texture2D
	var timg := tex.get_image() if tex != null else null
	_check(tex != null and tex.resource_path == path and timg != null
		and Vector2i(tex.get_size()) == Vector2i(size, size / 2)
		and timg.get_format() == Image.FORMAT_RGBA8 and timg.has_mipmaps()
		and timg.get_mipmap_count() >= int(MIN_MIPS[size]),
		"%s imports as lossless RGBA8 %dx%d with mip-chain (mips=%d)" % [
			path.get_file(), size, size / 2, timg.get_mipmap_count() if timg != null else -1])


func _check_battle_plate_bindings() -> void:
	# Find one deterministic battle seed for each of the 5 approved plates.
	var battle_seeds := {}
	for sd in range(1, 500):
		var plate := SKY.galaxy_plate_for_seed(sd)
		if not battle_seeds.has(plate):
			battle_seeds[plate] = sd
		if battle_seeds.size() == EXPECTED_PLATES.size():
			break
	_check(battle_seeds.size() == EXPECTED_PLATES.size(),
		"battle seed sweep covers all %d galaxy plates (got %s)" % [EXPECTED_PLATES.size(), str(battle_seeds.keys())])
	if battle_seeds.size() != EXPECTED_PLATES.size():
		return

	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "neb"}, "units": [{"q": 0, "r": 0}]}
	var bound_paths := {}
	for plate: String in EXPECTED_PLATES:
		var sd: int = int(battle_seeds[plate])
		var env := Environment.new()
		var w = WORLD.new()
		root.add_child(w)
		await w.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": sd,
			"hex_world": hw, "environment": env, "quality": "max"})
		var mat: ShaderMaterial = w._sky_mat
		var gtex: Texture2D = mat.get_shader_parameter("gal_tex") as Texture2D if mat != null else null
		var expected_path := SKY.galaxy_plate_path(plate, 2048)
		_check(w.has_player_sky() and mat != null
			and is_equal_approx(float(mat.get_shader_parameter("gal_enabled")), 1.0)
			and gtex != null and gtex.resource_path == expected_path
			and String(w._sky_landmarks.get("gal_plate", "")) == plate
			and String(w._sky_landmarks.get("gal_tex_path", "")) == expected_path,
			"battle seed %d binds %s onto sky material (got %s)" % [sd, expected_path, gtex.resource_path if gtex != null else "<null>"])
		bound_paths[plate] = gtex.resource_path if gtex != null else ""

		# Replay determinism: rebuilding with the same seed binds the exact same plate texture.
		if plate == EXPECTED_PLATES[0]:
			var env2 := Environment.new()
			var w2 = WORLD.new()
			root.add_child(w2)
			await w2.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": sd,
				"hex_world": hw, "environment": env2, "quality": "max"})
			var gtex2: Texture2D = w2._sky_mat.get_shader_parameter("gal_tex") as Texture2D if w2._sky_mat != null else null
			_check(gtex2 != null and gtex2.resource_path == expected_path,
				"battle seed %d replays identically with %s" % [sd, expected_path])
			w2.queue_free()

		w.queue_free()
		await process_frame
	_check(bound_paths.values().size() == EXPECTED_PLATES.size(), "battle runtime bound all 5 distinct galaxy plates")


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

	# Find one deterministic layout_seed for each of the 5 approved plates on Sector I frontier.
	var map_seeds := {}
	for lseed in range(100, 700):
		var comp := SKY.campaign_map_sky_composition(int(base_setting["seed"]), 1, "frontier", lseed, base_setting, cam_dir, 36.0)
		var plate := String(comp.get("gal_plate", ""))
		if not plate.is_empty() and not map_seeds.has(plate):
			map_seeds[plate] = lseed
		if map_seeds.size() == EXPECTED_PLATES.size():
			break
	_check(map_seeds.size() == EXPECTED_PLATES.size(),
		"campaign map seed sweep covers all %d galaxy plates (got %s)" % [EXPECTED_PLATES.size(), str(map_seeds.keys())])
	if map_seeds.size() != EXPECTED_PLATES.size():
		return

	var env := Environment.new()
	var w = WORLD.new()
	root.add_child(w)
	for plate: String in EXPECTED_PLATES:
		var lseed: int = int(map_seeds[plate])
		var lm: Dictionary = w.build_campaign_map_sky(env, base_run, {
			"bake": false, "prime_planet": false, "region": "frontier", "layout_seed": lseed, "fov": 36.0, "cam_dir": cam_dir,
		})
		var mat: ShaderMaterial = w._sky_mat
		var gtex: Texture2D = mat.get_shader_parameter("gal_tex") as Texture2D if mat != null else null
		var expected_path := SKY.galaxy_plate_path(plate, 2048)
		_check(w.has_player_sky() and mat != null
			and is_equal_approx(float(mat.get_shader_parameter("gal_enabled")), 1.0)
			and gtex != null and gtex.resource_path == expected_path
			and String(lm.get("gal_plate", "")) == plate
			and String(lm.get("gal_tex_path", "")) == expected_path,
			"campaign map layout_seed %d binds %s onto sky material (got %s)" % [lseed, expected_path, gtex.resource_path if gtex != null else "<null>"])

	# Determinism check on campaign map sky binding.
	var replay_seed: int = int(map_seeds["p3_barred"])
	var lm_a: Dictionary = w.build_campaign_map_sky(env, base_run, {
		"bake": false, "prime_planet": false, "region": "frontier", "layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir,
	})
	var path_a: String = (w._sky_mat.get_shader_parameter("gal_tex") as Texture2D).resource_path
	var lm_b: Dictionary = w.build_campaign_map_sky(env, base_run, {
		"bake": false, "prime_planet": false, "region": "frontier", "layout_seed": replay_seed, "fov": 36.0, "cam_dir": cam_dir,
	})
	var path_b: String = (w._sky_mat.get_shader_parameter("gal_tex") as Texture2D).resource_path
	_check(path_a == path_b and path_a == SKY.galaxy_plate_path("p3_barred", 2048) and lm_a["gal_plate"] == lm_b["gal_plate"],
		"campaign map layout_seed %d replays deterministically with %s" % [replay_seed, path_a])

	# Preserve world_sky.gd:1438-1441 intentional Sector II Contested World no-galaxy landmark rule.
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
	_check(all_omitted, "Sector II world region omits galaxy across all 25 tested seeds (world_sky.gd:1438-1441)")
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
	for plate: String in EXPECTED_PLATES:
		for size in [2048, 1024, 512]:
			_plate(SKY.galaxy_plate_path(plate, size), size)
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
	await _check_campaign_map_plate_bindings()
	WORLD.clear_static()
	BAKE.clear_static()
	await process_frame
	print("galaxy_edge_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
