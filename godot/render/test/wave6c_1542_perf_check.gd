extends SceneTree
# Issue 1542 (Overnight Performance Wave 6C):
# 1. Pre-baked Vulkan shader bank (res://gen/shaders/) lookup in shader_keep.gd with exact SHA-256
#    verification and seamless fallback to inline Shader.new() on mismatch or missing bank.
# 2. Offline shader bank builder in render/build_assets.gd emitting valid .gdshader + .tres + index.json
#    matching runtime SKEEP.of(code) hashes across fx_hull, layers/shield, nebula_wake, blocker_visuals,
#    world/*, and map3d_shaders, plus stale-entry pruning.
# 3. fx_hull.gd shared_shader() still triggers note_late() on first runtime use after start_late_watch().
# 4. blocker_visuals.gd uses uniform tumble_clock = 0.0 without mutating world_living WRECK_SHADER code.
# 5. a4_props.gd reads pre-stamped albedo_mean metadata without GPU readback (falling back cleanly when
#    absent), build_assets.gd stamps exact albedo_mean, and board.gd warm_wreck_hulks() batches all
#    un-drawn hulks into ONE 2-frame warm draw.
# 6. export_presets.cfg excludes every LW_BOOK.RETIRED_KINDS atlas while keeping gen/rocks and gen/sky.res.
# 7. ShipyardPortrait and FleetPortrait 1-frame ImageTexture snapshot caches store, hit, LRU-evict, swap
#    WeakRef targets, and release all refs in clear_static() / StaticCaches.clear_all().
# 8. Title FX common-bucket prefetch and campaign Map3D fleet scene prefetch drain cleanly with 0 leaks.

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const SC := preload("res://render/shader_cache.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FX := preload("res://fx/fx.gd")
const SHIELD_LAYER := preload("res://fx/layers/shield.gd")
const LW_BOOK := preload("res://fx/layers/book.gd")
const FX_ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const BLOCKER := preload("res://world/blocker_visuals.gd")
const LIVING := preload("res://world/world_living.gd")
const WS := preload("res://world/world_shaders.gd")
const WAKE := preload("res://world/nebula_wake.gd")
const WORLD := preload("res://world/world.gd")
const WORLD_SKY := preload("res://world/world_sky.gd")
const WORLD_PLANET := preload("res://world/world_planet.gd")
const WORLD_BAKE := preload("res://world/world_bake.gd")
const MAP_SH := preload("res://ui/campaign/map3d_shaders.gd")
const MAP_SYS := preload("res://ui/campaign/map3d_system.gd")
const MAP3D := preload("res://ui/campaign/map3d.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BOARD := preload("res://render/board.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const YARD_PORTRAIT := preload("res://ui/campaign/shipyard_portrait.gd")
const FLEET_PORTRAIT := preload("res://ui/campaign/fleet_portrait.gd")
const DIAGRAM := preload("res://ui/theme/shipyard_diagram.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")

const TEST_ROOT := "user://wave6c_1542_perf_check_tmp"

var fails := 0


func _check(cond: bool, msg: String) -> void:
	if not cond:
		fails += 1
		push_error("FAIL: " + msg)
		print("FAIL: " + msg)


func _rm_tree(path: String) -> void:
	var abs_p := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_p):
		return
	var da := DirAccess.open(abs_p)
	if da == null:
		return
	da.list_dir_begin()
	var item := da.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var child := abs_p.path_join(item)
			if da.current_is_dir():
				_rm_tree(child)
			else:
				DirAccess.remove_absolute(child)
		item = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(abs_p)


func _make_solid_tex(col: Color, sz := 4) -> ImageTexture:
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _initialize() -> void:
	GUARD.arm(self, "wave6c_1542_perf_check")
	call_deferred("_run")


func _run() -> void:
	_rm_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT))

	_test_skeep_bank_lookup_and_fallback()
	var bank_dir := TEST_ROOT.path_join("bank_full/shaders")
	_test_build_shader_bank_and_parity(bank_dir)
	_test_fx_hull_late_watch(bank_dir)
	_test_blocker_tumble_clock_unmutated(bank_dir)
	await _test_albedo_mean_and_batched_wreck_warm()
	_test_export_presets_retired_lw_exclusion()
	_test_portrait_snapshot_caches()
	_test_prefetch_clean_drain()

	STATIC_CACHES.clear_all()
	_rm_tree(TEST_ROOT)

	if fails > 0:
		print("FAIL wave6c_1542_perf_check (%d failures)" % fails)
		quit(1)
		return
	print("PASS wave6c_1542_perf_check")
	quit(0)


func _test_skeep_bank_lookup_and_fallback() -> void:
	var unit_dir := TEST_ROOT.path_join("bank_unit")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(unit_dir))
	var code := "shader_type spatial;\nrender_mode unshaded;\nvoid fragment() { ALBEDO = vec3(0.25, 0.5, 0.75); }\n"
	var full_hash := SKEEP.shader_hash(code)
	var sid := SKEEP.shader_id(code)
	var spath := unit_dir.path_join(sid + ".gdshader")
	var sf := FileAccess.open(spath, FileAccess.WRITE)
	_check(sf != null and sf.store_string(code), "unit bank wrote .gdshader")
	if sf != null:
		sf.close()
	var idx_path := unit_dir.path_join("index.json")
	var idxf := FileAccess.open(idx_path, FileAccess.WRITE)
	var idx_data := {"version": 1, "count": 1, "shaders": {sid: {"sha256": full_hash, "shader": spath}}}
	_check(idxf != null and idxf.store_string(JSON.stringify(idx_data)), "unit bank wrote index.json")
	if idxf != null:
		idxf.close()

	# 1a. Pre-baked bank HIT
	SKEEP.clear_static()
	SKEEP.set_bank_dir(unit_dir)
	_check(not SKEEP.has(code), "SKEEP.has() is false before first SKEEP.of()")
	var sh1 := SKEEP.of(code)
	_check(sh1 != null, "SKEEP.of() returns Shader on bank hit")
	_check(sh1.resource_path.ends_with(sid + ".gdshader"), "SKEEP.of() loaded static .gdshader: " + sh1.resource_path)
	_check(sh1.code == code, "SKEEP.of() loaded exact shader code")
	_check(SKEEP.bank_hits == 1 and SKEEP.bank_misses == 0, "SKEEP recorded 1 bank hit and 0 misses")
	_check(SKEEP.has(code), "SKEEP.has() is true after SKEEP.of()")
	var sh1_again := SKEEP.of(code)
	_check(sh1_again == sh1, "SKEEP.of() caches hit in memory on second call")
	_check(SKEEP.bank_hits == 1 and SKEEP.bank_misses == 0, "second SKEEP.of() did not reload from disk")

	# 1b. Hash mismatch falls back cleanly to inline Shader.new()
	var bad_f := FileAccess.open(idx_path, FileAccess.WRITE)
	var bad_data := {"version": 1, "count": 1, "shaders": {sid: {"sha256": "0".repeat(64), "shader": spath}}}
	_check(bad_f != null and bad_f.store_string(JSON.stringify(bad_data)), "unit bank wrote mismatched index.json")
	if bad_f != null:
		bad_f.close()
	SKEEP.clear_static()
	SKEEP.set_bank_dir(unit_dir)
	var sh_mismatch := SKEEP.of(code)
	_check(sh_mismatch != null and sh_mismatch.code == code, "hash mismatch falls back to valid inline Shader")
	_check(sh_mismatch.resource_path.is_empty(), "hash mismatch creates inline Shader (empty resource_path)")
	_check(SKEEP.bank_hits == 0 and SKEEP.bank_misses == 1, "hash mismatch counts as 1 miss, 0 hits")

	# 1c. Absent bank directory falls back cleanly to inline Shader.new()
	SKEEP.clear_static()
	SKEEP.set_bank_dir(TEST_ROOT.path_join("does_not_exist"))
	var sh_missing := SKEEP.of(code)
	_check(sh_missing != null and sh_missing.code == code, "missing bank falls back to valid inline Shader")
	_check(sh_missing.resource_path.is_empty(), "missing bank creates inline Shader")
	_check(SKEEP.bank_hits == 0 and SKEEP.bank_misses == 1, "missing bank counts as 1 miss, 0 hits")
	SKEEP.clear_static()


func _test_build_shader_bank_and_parity(bank_dir: String) -> void:
	var res := BUILD_ASSETS.build_shader_bank(bank_dir)
	_check(bool(res.get("ok", false)), "build_shader_bank succeeded: " + str(res.get("error", "")))
	var count := int(res.get("count", 0))
	_check(count >= 120, "build_shader_bank emitted >= 120 shaders (got %d)" % count)

	var idx_path := bank_dir.path_join("index.json")
	_check(FileAccess.file_exists(idx_path), "shader bank index.json exists")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
	_check(parsed is Dictionary and int(parsed.get("count", 0)) == count, "index.json count matches emitted count")
	var shaders_dict: Dictionary = parsed.get("shaders", {}) if parsed is Dictionary else {}
	_check(shaders_dict.size() == count, "index.json shaders table size matches count")

	# Validate every emitted .gdshader and .tres material loads cleanly with exact SHA-256 parity.
	var checked_tres := 0
	for id_var in shaders_dict:
		var id := str(id_var)
		var row: Dictionary = shaders_dict[id]
		var spath := str(row.get("shader", ""))
		var mpath := str(row.get("material", ""))
		var want_sha := str(row.get("sha256", ""))
		_check(FileAccess.file_exists(spath) and FileAccess.file_exists(mpath), "bank files exist for " + id)
		var mat := ResourceLoader.load(mpath, "ShaderMaterial", ResourceLoader.CACHE_MODE_IGNORE) as ShaderMaterial
		_check(mat != null and mat.shader != null, "bank .tres loads as ShaderMaterial with Shader for " + id)
		if mat != null and mat.shader != null:
			_check(SKEEP.shader_hash(mat.shader.code) == want_sha, "bank SHA-256 parity for " + id)
			checked_tres += 1
	_check(checked_tres == count, "all %d bank .tres ShaderMaterials verified" % count)

	# Verify stale shader pruning on second run.
	var stale_sh := bank_dir.path_join("s_0000000000000000.gdshader")
	var stale_tr := bank_dir.path_join("s_0000000000000000.tres")
	var f1 := FileAccess.open(stale_sh, FileAccess.WRITE)
	if f1 != null:
		f1.store_string("shader_type spatial;\n")
		f1.close()
	var f2 := FileAccess.open(stale_tr, FileAccess.WRITE)
	if f2 != null:
		f2.store_string("[gd_resource type=\"ShaderMaterial\" format=3]\n[resource]\n")
		f2.close()
	var res2 := BUILD_ASSETS.build_shader_bank(bank_dir)
	_check(bool(res2.get("ok", false)) and int(res2.get("pruned", 0)) == 2,
		"second build_shader_bank pruned 2 stale files (got %d)" % int(res2.get("pruned", 0)))
	_check(not FileAccess.file_exists(stale_sh) and not FileAccess.file_exists(stale_tr), "stale bank files removed")

	# Point SKEEP at the freshly built bank and assert 100% bank hits across all production subsystems.
	SKEEP.clear_static()
	HULL.clear_shader_cache()
	BLOCKER.clear_static()
	SKEEP.set_bank_dir(bank_dir)

	var probes: Array = []
	# fx_hull.gd
	probes.append(["fx_hull:exterior", HULL.shared_shader(HULL.EXTERIOR)])
	probes.append(["fx_hull:interior_live", HULL.shared_shader(HULL.interior_code(false))])
	var dm: ShaderMaterial = HULL.damage_material(null, Transform3D.IDENTITY, {}, 10.0, false, false)
	probes.append(["fx_hull:damage_live", dm.shader if dm != null else null])
	# fx/layers/shield.gd (routed through SKEEP.of)
	var fx_inst = FX.new()
	fx_inst.compat = false
	probes.append(["fx_layers:shield_emissive", SHIELD_LAYER._emissive_shader(fx_inst)])
	fx_inst.free()
	# world/nebula_wake.gd (routed through SKEEP.of)
	probes.append(["world:nebula_wake_high", SKEEP.of(WAKE.field_shader(WAKE.HIGH_POINTS))])
	probes.append(["world:nebula_wake_low", SKEEP.of(WAKE.field_shader(WAKE.LOW_POINTS))])
	# world/blocker_visuals.gd
	var bm: ShaderMaterial = BLOCKER.wreck_material()
	probes.append(["world:blocker_wreck", bm.shader if bm != null else null])
	# world/* (world, world_living, world_sky, world_planet, world_bake)
	probes.append(["world:cloud", SKEEP.of(WORLD.CLOUD_SHADER.replace("%NOISE%", WS.NOISE))])
	probes.append(["world:tail", SKEEP.of(WORLD.TAIL_SHADER)])
	probes.append(["world_living:fog_nebula", SKEEP.of(LIVING._fog_shader(false))])
	probes.append(["world_living:gas_storm_hi", SKEEP.of(LIVING._gas_card_shader(true, true, true))])
	probes.append(["world_sky:sky", SKEEP.of(WORLD_SKY.SKY)])
	probes.append(["world_planet:sphere", SKEEP.of(WORLD_PLANET.SPHERE)])
	probes.append(["world_bake:sky_hdr", SKEEP.of(WORLD_BAKE._bake_target_code(WORLD_SKY.bake_code(), true))])
	# ui/campaign/map3d_shaders.gd + map3d_system.gd
	probes.append(["map3d:bh_lensed", SKEEP.of(MAP_SYS.CODES["BH_LENSED"])])
	probes.append(["map3d:map_sky", SKEEP.of(MAP_SH.map_sky())])
	probes.append(["map3d:dead_hull_split", SKEEP.of(MAP_SH.dead_hull(true))])
	probes.append(["map3d:briefing_world", SKEEP.of(MAP_SH.briefing_world())])

	for p in probes:
		var label := str(p[0])
		var sh: Shader = p[1] as Shader
		_check(sh != null and sh.resource_path.ends_with(".gdshader"),
			"runtime probe hit pre-baked shader bank for %s (path=%s)" % [label, "" if sh == null else sh.resource_path])
	_check(SKEEP.bank_misses == 0, "zero bank misses across all %d runtime probes (misses=%d)" % [probes.size(), SKEEP.bank_misses])
	_check(SKEEP.bank_hits >= probes.size(), "bank_hits (%d) >= probe count (%d)" % [SKEEP.bank_hits, probes.size()])


func _test_fx_hull_late_watch(bank_dir: String) -> void:
	SKEEP.clear_static()
	HULL.clear_shader_cache()
	SKEEP.set_bank_dir(bank_dir)

	HULL.start_late_watch()
	var sh := HULL.shared_shader(HULL.EXTERIOR, "wave6c_late_probe")
	_check(sh != null and sh.resource_path.ends_with(".gdshader"), "late_watch probe still loaded from shader bank")
	_check(HULL.late_shader_count() == 1, "fx_hull.shared_shader triggered note_late() on first runtime use (count=%d)" % HULL.late_shader_count())
	var names := HULL.late_shader_names()
	var saw_probe := false
	for n in names:
		if str(n).contains("wave6c_late_probe"):
			saw_probe = true
			break
	_check(saw_probe, "late_shader_names() recorded wave6c_late_probe: " + str(names))
	# Second call for same shader must NOT trigger note_late() again.
	var sh2 := HULL.shared_shader(HULL.EXTERIOR, "wave6c_late_probe_repeat")
	_check(sh2 == sh, "second shared_shader() call returns cached Shader")
	_check(HULL.late_shader_count() == 1, "second shared_shader() call did not increment late_shader_count")
	HULL.reset_late()
	SKEEP.clear_static()
	HULL.clear_shader_cache()


func _test_blocker_tumble_clock_unmutated(bank_dir: String) -> void:
	SKEEP.clear_static()
	BLOCKER.clear_static()
	SKEEP.set_bank_dir(bank_dir)
	var expected_code: String = LIVING.WRECK_SHADER.replace("%NOISE%", WS.NOISE)
	var wm: ShaderMaterial = BLOCKER.wreck_material()
	_check(wm != null and wm.shader != null, "blocker_visuals.wreck_material() returns valid ShaderMaterial")
	if wm != null and wm.shader != null:
		_check(absf(float(wm.get_shader_parameter("tumble_clock"))) < 1e-6,
			"blocker_visuals sets uniform tumble_clock = 0.0")
		_check(wm.shader.code == expected_code,
			"blocker_visuals keeps exact unmutated world_living WRECK_SHADER code")
		_check(wm.shader == SKEEP.of(expected_code),
			"blocker_visuals shares exact Shader instance with world_living")
	BLOCKER.clear_static()
	SKEEP.clear_static()


func _test_albedo_mean_and_batched_wreck_warm() -> void:
	# 5a. a4_props.texture_mean() reads stamped albedo_mean meta without GPU readback, and falls back when absent.
	var red_tex := _make_solid_tex(Color(1.0, 0.0, 0.0, 1.0))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = red_tex
	var fallback_col: Color = A4P.texture_mean(mat)
	_check(absf(fallback_col.r - 1.0) < 0.02 and absf(fallback_col.g) < 0.02 and absf(fallback_col.b) < 0.02,
		"a4_props.texture_mean fallback reads texture pixels when metadata is absent: " + str(fallback_col))

	var sentinel_mat := Color(0.12, 0.34, 0.56, 1.0)
	mat.set_meta("albedo_mean", sentinel_mat)
	var from_mat_meta: Color = A4P.texture_mean(mat)
	_check(from_mat_meta.is_equal_approx(sentinel_mat),
		"a4_props.texture_mean returns stamped material albedo_mean metadata without pixel readback")

	var mat_tex_meta := StandardMaterial3D.new()
	var blue_tex := _make_solid_tex(Color(0.0, 0.0, 1.0, 1.0))
	var sentinel_tex := Color(0.22, 0.44, 0.66, 1.0)
	blue_tex.set_meta("albedo_mean", sentinel_tex)
	mat_tex_meta.albedo_texture = blue_tex
	var from_tex_meta: Color = A4P.texture_mean(mat_tex_meta)
	_check(from_tex_meta.is_equal_approx(sentinel_tex),
		"a4_props.texture_mean returns stamped texture albedo_mean metadata")

	# 5b. build_assets.stamp_material_albedo_mean stamps accurate mean on material.
	var green_tex := _make_solid_tex(Color(0.2, 0.8, 0.4, 1.0))
	var mat_build := StandardMaterial3D.new()
	mat_build.albedo_texture = green_tex
	var stamped_ok: bool = BUILD_ASSETS.stamp_material_albedo_mean(mat_build, {})
	_check(stamped_ok and mat_build.has_meta("albedo_mean"), "build_assets stamped albedo_mean metadata")
	var built_col: Color = mat_build.get_meta("albedo_mean") as Color
	_check(absf(built_col.r - 0.2) < 0.02 and absf(built_col.g - 0.8) < 0.02 and absf(built_col.b - 0.4) < 0.02,
		"build_assets stamped accurate albedo_mean color: " + str(built_col))

	# 5c. board.gd warm_wreck_hulks() batches all un-drawn hulks into ONE 2-frame warm draw.
	var hulk_dir := TEST_ROOT.path_join("hulk_fixture")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(hulk_dir))
	var hulk_scn_path := hulk_dir.path_join("tiny_hulk.scn")
	var tiny_root := Node3D.new()
	var tiny_mi := MeshInstance3D.new()
	tiny_mi.mesh = BoxMesh.new()
	tiny_root.add_child(tiny_mi)
	tiny_mi.owner = tiny_root
	var tiny_ps := PackedScene.new()
	tiny_ps.pack(tiny_root)
	tiny_root.free()
	_check(ResourceSaver.save(tiny_ps, hulk_scn_path) == OK, "saved temp hulk PackedScene fixture")

	var board := BOARD.new()
	var cam := Camera3D.new()
	root.add_child(board)
	root.add_child(cam)
	if board.props == null:
		board.props = Node3D.new()
		board.add_child(board.props)
	board.stage_hulk_stock = true
	board.VW = {"units": [
		{"id": "u1", "fac": "sunward"},
		{"id": "u2", "fac": "hullbreakers"},
		{"id": "u3", "fac": "glasswrights"},
	]}
	var codes: Array = board._wreck_hulk_codes()
	_check(codes.size() >= 3, "board has >= 3 wreck hulk codes to batch-warm (got %d)" % codes.size())

	var ships_manifest := {}
	for code in codes:
		ships_manifest[str(code)] = {"res": hulk_scn_path, "src": "wave6c_fixture_" + str(code)}
	var mf_path := hulk_dir.path_join("manifest.json")
	var mff := FileAccess.open(mf_path, FileAccess.WRITE)
	_check(mff != null and mff.store_string(JSON.stringify({"ships": ships_manifest})), "wrote temp hulk manifest")
	if mff != null:
		mff.close()

	var prev_mf := SHIP_VIEW.manifest_path
	SHIP_VIEW.clear_static()
	SHIP_VIEW.manifest_path = mf_path

	var stocks := {}
	for code in codes:
		var k := SHIP_VIEW.hull_asset_key(str(code))
		_check(not k.is_empty(), "hull_asset_key non-empty for " + str(code))
		var st := {"scene": tiny_ps, "paint": {}, "drawn": false}
		board._hulk_stock[k] = st
		stocks[str(code)] = st

	var frames_before := Engine.get_process_frames()
	await board.warm_wreck_hulks(cam, func() -> bool: return true)
	var frames_elapsed := Engine.get_process_frames() - frames_before
	_check(board._warm_hulks.size() == codes.size(),
		"warm_wreck_hulks created all %d hulks (got %d)" % [codes.size(), board._warm_hulks.size()])
	_check(frames_elapsed <= 3,
		"warm_wreck_hulks warmed %d hulks in ONE 2-frame batch (frames=%d, serial would be %d+)" % [codes.size(), frames_elapsed, codes.size() * 2])
	for code in codes:
		var node: Node3D = board._warm_hulks.get(str(code)) as Node3D
		_check(node != null and not node.visible, "warmed hulk %s hidden after batch draw" % str(code))
		_check(bool(stocks[str(code)].get("drawn", false)), "warmed hulk %s stock marked drawn=true" % str(code))
	SHIP_VIEW.clear_static()
	SHIP_VIEW.manifest_path = prev_mf
	board.free()
	cam.free()
	await process_frame


func _test_export_presets_retired_lw_exclusion() -> void:
	var cfg_path := "res://export_presets.cfg"
	_check(FileAccess.file_exists(cfg_path), "export_presets.cfg exists")
	var txt := FileAccess.get_file_as_string(cfg_path)
	var exclude_raw := ""
	for line in txt.split("\n"):
		var s := line.strip_edges()
		if s.begins_with("exclude_filter=\"") and s.ends_with("\""):
			exclude_raw = s.substr(16, s.length() - 17)
			break
	_check(not exclude_raw.is_empty(), "parsed exclude_filter from export_presets.cfg")
	var patterns := PackedStringArray()
	for part in exclude_raw.split(","):
		var pat := part.strip_edges()
		if not pat.is_empty():
			patterns.append(pat)

	var matches_exclude := func(rel_path: String) -> bool:
		for pat in patterns:
			if rel_path.matchn(pat):
				return true
		return false

	_check(LW_BOOK.RETIRED_KINDS.size() == 10, "LW_BOOK.RETIRED_KINDS has 10 retired kinds")
	for kind in LW_BOOK.RETIRED_KINDS:
		var sample := "fx/atlases/weapons/%s/%s_color.png" % [str(kind), str(kind)]
		_check(matches_exclude.call(sample), "export_presets.cfg excludes retired kind " + str(kind))

	_check(not matches_exclude.call("fx/atlases/weapons/lw_muzzle_pop/lw_muzzle_pop_color.png"),
		"active lw_muzzle_pop atlas is NOT excluded")
	_check(not matches_exclude.call("gen/rocks/rock_a.res"), "gen/rocks/* is NOT excluded")
	_check(not matches_exclude.call("gen/sky.res"), "gen/sky.res is NOT excluded")
	_check(not matches_exclude.call("gen/shaders/index.json"), "gen/shaders/* is NOT excluded")


func _test_portrait_snapshot_caches() -> void:
	YARD_PORTRAIT.clear_static()
	FLEET_PORTRAIT.clear_static()
	_check(YARD_PORTRAIT.cache_size() == 0 and FLEET_PORTRAIT.cache_size() == 0, "portrait caches start empty")

	# Test bounded LRU put/get/evict for ShipyardPortrait and FleetPortrait.
	var t1 := _make_solid_tex(Color(1, 0, 0, 1))
	var t2 := _make_solid_tex(Color(0, 1, 0, 1))
	var t3 := _make_solid_tex(Color(0, 0, 1, 1))
	var t4 := _make_solid_tex(Color(1, 1, 0, 1))
	for mod in [YARD_PORTRAIT, FLEET_PORTRAIT]:
		mod.put_cached("k1", t1, 3)
		mod.put_cached("k2", t2, 3)
		mod.put_cached("k3", t3, 3)
		_check(mod.cache_size() == 3, "portrait cache stores 3 entries")
		_check(mod.get_cached("k1") == t1, "portrait cache hit returns stored ImageTexture and refreshes LRU")
		mod.put_cached("k4", t4, 3)
		_check(mod.cache_size() == 3, "portrait cache stays bounded at cap 3")
		_check(mod.get_cached("k2") == null, "portrait cache evicted LRU entry k2")
		_check(mod.get_cached("k1") == t1 and mod.get_cached("k4") == t4, "portrait cache retained MRU entries")

	# Test WeakRef target texture swap (TextureRect + ShipyardDiagram + dead target safety).
	var old_tex := _make_solid_tex(Color(0.1, 0.1, 0.1, 1.0))
	var new_tex := _make_solid_tex(Color(0.9, 0.9, 0.9, 1.0))
	var tr_yard := TextureRect.new()
	tr_yard.texture = old_tex
	var tr_fleet := TextureRect.new()
	tr_fleet.texture = old_tex
	var tr_dead := TextureRect.new()
	tr_dead.texture = old_tex
	var diag := DIAGRAM.new()
	diag._ship_tex = old_tex
	var fake_yard_art := {"cached": false, "_snapshot_targets": []}
	var fake_fleet_art := {"cached": false, "_snapshot_targets": []}
	YARD_PORTRAIT.bind_target(fake_yard_art, tr_yard)
	YARD_PORTRAIT.bind_target(fake_yard_art, diag)
	YARD_PORTRAIT.bind_target(fake_yard_art, tr_dead)
	FLEET_PORTRAIT.bind_target(fake_fleet_art, tr_fleet)
	FLEET_PORTRAIT.bind_target(fake_fleet_art, tr_dead)
	tr_dead.free()
	YARD_PORTRAIT._apply_snapshot_targets(fake_yard_art["_snapshot_targets"], old_tex, new_tex)
	FLEET_PORTRAIT._apply_snapshot_targets(fake_fleet_art["_snapshot_targets"], old_tex, new_tex)
	_check(tr_yard.texture == new_tex, "ShipyardPortrait swapped live TextureRect to ImageTexture")
	_check(diag._ship_tex == new_tex, "ShipyardPortrait swapped live ShipyardDiagram ship texture")
	_check(tr_fleet.texture == new_tex, "FleetPortrait swapped live TextureRect to ImageTexture")
	tr_yard.free()
	tr_fleet.free()
	diag.free()

	# Verify StaticCaches.clear_all() releases both caches completely.
	STATIC_CACHES.clear_all()
	_check(YARD_PORTRAIT.cache_size() == 0 and YARD_PORTRAIT.pending_count() == 0,
		"StaticCaches.clear_all() clears ShipyardPortrait cache and pending list")
	_check(FLEET_PORTRAIT.cache_size() == 0 and FLEET_PORTRAIT.pending_count() == 0,
		"StaticCaches.clear_all() clears FleetPortrait cache and pending list")


func _test_prefetch_clean_drain() -> void:
	# 8a. Title-screen FX common-bucket prefetch and clean drain.
	FX_ATLAS_STOCK.clear_static()
	var common := FX_ATLAS_STOCK.common_fx_paths()
	_check(common.size() > 0, "FxAtlasStock.common_fx_paths() returns common atlas list")
	var has_retired := false
	for p in common:
		for rk in LW_BOOK.RETIRED_KINDS:
			if p.contains("/" + str(rk) + "/"):
				has_retired = true
				break
	_check(not has_retired, "FxAtlasStock.common_fx_paths() contains zero RETIRED_KINDS paths")
	var queued := FX_ATLAS_STOCK.prefetch_common_fx()
	_check(queued >= 0, "FxAtlasStock.prefetch_common_fx() ran cleanly (queued=%d)" % queued)
	FX_ATLAS_STOCK.drain_pending()
	_check(FX_ATLAS_STOCK.pending_count() == 0, "FxAtlasStock.drain_pending() leaves 0 pending loads")
	FX_ATLAS_STOCK.clear_static()
	_check(FX_ATLAS_STOCK.cached_count() == 0 and FX_ATLAS_STOCK.pending_count() == 0,
		"FxAtlasStock.clear_static() leaves 0 cached and 0 pending")

	# 8b. Campaign Map3D fleet scene prefetch and clean retirement.
	var camp = CAMPAIGN.new()
	var load_err: String = camp.load_tables()
	_check(load_err.is_empty(), "Campaign.load_tables() succeeded: " + load_err)
	camp.persist_on = false
	camp.fixed_clock = true
	camp.teaching_tips = false
	camp.rng.rnd_seed(1542)
	camp.newRun("vex", "sunward")
	var m3d := MAP3D.new()
	m3d._prefetch_fleet_scenes(camp)
	m3d._retire_fleet_prefetches()
	_check(m3d._prefetched_fleet_scenes.is_empty(), "Map3D._retire_fleet_prefetches() clears tracked ship paths")
	m3d.free()
	SHIP_VIEW.clear_static()
