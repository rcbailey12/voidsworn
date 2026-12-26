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
const FX_WEAPONS := preload("res://fx/fx_weapons.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const SHIELD_LAYER := preload("res://fx/layers/shield.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const TRAIL_LAYER := preload("res://fx/layers/trail.gd")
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

const NEBULA_HULLS := preload("res://world/nebula_hulls.gd")
const DEAD_WRECK := preload("res://render/dead_wreck.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEATH_BEATS := preload("res://fx/fx_death_beats.gd")
const MANIFEST := "res://render/test/shader_bank_manifest.txt"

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


# Issue 4174: the reviewed labels (shader_bank_manifest.txt).
func _manifest() -> Array[String]:
	var out: Array[String] = []
	for line in FileAccess.get_file_as_string(MANIFEST).split("\n"):
		var label := line.strip_edges()
		if not label.is_empty() and not label.begins_with("#"):
			out.append(label)
	return out


# A built bank holds the manifest's labels, each once, and nothing else. Every difference is printed by name.
func _check_manifest(index_shaders: Dictionary, where: String) -> void:
	var want := _manifest()
	var built := {}
	for id in index_shaders:
		var label := str((index_shaders[id] as Dictionary).get("source", ""))
		_check(not built.has(label), "%s: label %s names two shaders" % [where, label])
		built[label] = str(id)
	var added := PackedStringArray()
	var removed := PackedStringArray()
	for label in built:
		if not label in want:
			added.append("+ %s (%s)" % [label, built[label]])
	for label in want:
		if not built.has(label):
			removed.append("- " + label)
	added.sort()
	if not added.is_empty() or not removed.is_empty():
		print("[shader bank] %s differs from %s:\n%s" % [where, MANIFEST, "\n".join(added + removed)])
	_check(added.is_empty() and removed.is_empty() and index_shaders.size() == want.size(),
		"%s: exact manifest parity (built %d, reviewed %d, added %d, removed %d)" % [where, index_shaders.size(), want.size(), added.size(), removed.size()])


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
	_test_runtime_variants_hit_bank(bank_dir)
	_test_build_assets_cli_if_needed_and_albedo_upgrade()
	_test_cold_checkout_build_assets_shaders_only()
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
	_check(SKEEP.misses.size() == 1 and SKEEP.misses[0]["reason"] == "no bank index", "a checkout with no bank says so")
	SKEEP.clear_static()

	# 1d. Issue 4174: a miss says what it was, where it was looked for, why it failed, in which phase and for whom.
	var good := FileAccess.open(idx_path, FileAccess.WRITE)
	_check(good != null and good.store_string(JSON.stringify(idx_data)), "unit bank wrote index.json again")
	if good != null:
		good.close()
	SKEEP.set_bank_dir(unit_dir)
	SKEEP.set_phase("arrival")
	var told: Array = []
	SKEEP.on_miss = func(row: Dictionary) -> void: told.append(row)
	var other := code + "// not in the bank\n"
	var sh_other := SKEEP.of(other, "wave6c probe")
	_check(sh_other != null and sh_other.code == other, "a miss still answers with the safe inline Shader")
	_check(told.size() == 1 and SKEEP.misses.size() == 1, "one miss, one row, one call to the test's hook")
	if told.size() == 1:
		var row: Dictionary = told[0]
		_check(row["hash"] == other.sha256_text() and str(row["hash"]).length() == 64, "the row holds the full hash")
		_check(row["label"] == "wave6c probe" and row["reason"] == "not in index" and row["phase"] == "arrival",
			"the row names the source, the reason and the phase: " + SKEEP.miss_line(row))
		_check(row["path"] == unit_dir.path_join(SKEEP.shader_id(other) + ".gdshader"), "the row names the path looked for")
		_check(str(row["caller"]).begins_with("wave6c_1542_perf_check.gd:"), "the row names its first caller: " + str(row["caller"]))
		_check(SKEEP.miss_report().contains(str(row["hash"])), "miss_report lists it")
	SKEEP.of(other, "again")
	_check(SKEEP.misses.size() == 1, "a source kept in memory is not a second miss")
	HULL.shared_shader(code + "// through shared_shader\n", "shared probe")
	_check(SKEEP.misses.size() == 2 and SKEEP.misses[1]["label"] == "shared probe"
		and str(SKEEP.misses[1]["caller"]).begins_with("wave6c_1542_perf_check.gd:"), "shared_shader passes its label and is never the caller")
	HULL.clear_shader_cache()
	SKEEP.clear_static()
	_check(SKEEP.misses.is_empty() and SKEEP.phase == "boot" and not SKEEP.on_miss.is_valid(), "clear_static drops the rows, the phase and the hook")
	SKEEP.set_bank_dir(unit_dir)
	SKEEP._ensure_bank_index()
	SKEEP._bank_index[SKEEP.shader_id(other)] = SKEEP.shader_hash(other)   # listed, never written
	SKEEP.of(other)
	_check(SKEEP.misses.size() == 1 and SKEEP.misses[0]["reason"] == "shader file missing", "an indexed file that is gone says so")
	SKEEP.clear_static()


func _test_build_shader_bank_and_parity(bank_dir: String) -> void:
	var res := BUILD_ASSETS.build_shader_bank(bank_dir)
	_check(bool(res.get("ok", false)), "build_shader_bank succeeded: " + str(res.get("error", "")))
	var count := int(res.get("count", 0))

	var idx_path := bank_dir.path_join("index.json")
	_check(FileAccess.file_exists(idx_path), "shader bank index.json exists")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
	_check(parsed is Dictionary and int(parsed.get("count", 0)) == count, "index.json count matches emitted count")
	var shaders_dict: Dictionary = parsed.get("shaders", {}) if parsed is Dictionary else {}
	_check(shaders_dict.size() == count, "index.json shaders table size matches count")
	_check_manifest(shaders_dict, "build_shader_bank")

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
	_check(int(res2.get("rewritten", -1)) == 0,
		"second build_shader_bank skipped rewriting unchanged shader bank files (rewritten=%d)" % int(res2.get("rewritten", -1)))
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
	# fx/layers/shield.gd + fx_weapons.gd + Wave 6A FLIPS & CombatBatch (both standard and compat)
	for compat_flag in [false, true]:
		var csuf := "_compat" if compat_flag else ""
		var fx_inst = FX.new()
		fx_inst.compat = compat_flag
		probes.append(["fx_layers:shield_emissive" + csuf, SHIELD_LAYER._emissive_shader(fx_inst)])
		probes.append(["fx_weapons:flipbook" + csuf, FX_WEAPONS._weapon_shader(fx_inst)])
		probes.append(["fx_weapons:flipbook_routed" + csuf, FX_WEAPONS._weapon_shader(fx_inst, true)])
		var wcode: String = FX_WEAPONS._weapon_shader_code(fx_inst)
		var fb_sh: Shader = FLIPS._cached_shader(fx_inst, wcode)
		probes.append(["fx:flipbook_batch" + csuf, fb_sh])
		var cb_mix_sh: Shader = FLIPS.CombatBatch._cached_shader(fx_inst, COMBAT_VFX.SHADER_VOLUMETRIC, "mix")
		probes.append(["fx:combat_vfx_batch_mix" + csuf, cb_mix_sh])
		var cb_add_sh: Shader = FLIPS.CombatBatch._cached_shader(fx_inst, COMBAT_VFX.SHADER_EMISSIVE, "add")
		probes.append(["fx:combat_vfx_batch_add" + csuf, cb_add_sh])
		for bpair in [
			["FLIPS" + csuf, fb_sh],
			["CombatBatch_mix" + csuf, cb_mix_sh],
			["CombatBatch_add" + csuf, cb_add_sh],
		]:
			var blabel := str(bpair[0])
			var bsh: Shader = bpair[1] as Shader
			_check(bsh != null, "Wave 6A batched shader compiled non-null for " + blabel)
			if bsh != null:
				var bid := SKEEP.shader_id(bsh.code)
				var bsha := SKEEP.shader_hash(bsh.code)
				var brow: Dictionary = shaders_dict.get(bid, {}) if shaders_dict.get(bid) is Dictionary else {}
				_check(str(brow.get("sha256", "")) == bsha,
					"Wave 6A %s batched shader SHA-256 matches shader bank index (%s)" % [blabel, bid])
		fx_inst.free()
	# Issue 4149: the shield cage and its refraction pass, through the path a battle builds them by
	var fx_shield = FX.new()
	var refract_mat: ShaderMaterial = CAGE.refract_material(fx_shield, -1)
	probes.append(["fx:shield_cage", CAGE.material(fx_shield, -1).shader])
	probes.append(["fx:shield_refract", refract_mat.shader])
	_check(refract_mat.render_priority == CAGE.REFRACT_PRIORITY and SKEEP.shader_hash(refract_mat.shader.code) == SKEEP.shader_hash(CAGE.REFRACT),
		"the shield refraction shader comes out of the bank unchanged")
	fx_shield.free()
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

	var unique_probes := {}
	for p in probes:
		var label := str(p[0])
		var sh: Shader = p[1] as Shader
		_check(sh != null and sh.resource_path.ends_with(".gdshader"),
			"runtime probe hit pre-baked shader bank for %s (path=%s)" % [label, "" if sh == null else sh.resource_path])
		if sh != null:
			unique_probes[sh.resource_path] = true
	_check(SKEEP.bank_misses == 0, "zero bank misses across all %d runtime probes (misses=%d)" % [probes.size(), SKEEP.bank_misses])
	_check(SKEEP.bank_hits >= unique_probes.size(),
		"bank_hits (%d) >= unique probe shader count (%d across %d probes)" % [SKEEP.bank_hits, unique_probes.size(), probes.size()])


# Issue 4174 (the 77/78 miss): build each production variant the way a battle does, with the bank on and any miss a failure.
func _test_runtime_variants_hit_bank(bank_dir: String) -> void:
	SKEEP.clear_static()
	HULL.clear_shader_cache()
	SKEEP.set_bank_dir(bank_dir)
	SKEEP.set_phase("variants")
	SKEEP.on_miss = func(row: Dictionary) -> void: _check(false, "production variant missed the bank: " + SKEEP.miss_line(row))
	var fog := NEBULA_HULLS.new()
	var made := {}
	for alpha in [false, true]:
		for no_fog in [false, true]:
			var paint := StandardMaterial3D.new()
			paint.disable_fog = no_fog
			if alpha:
				paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var where := "%s %s" % ["alpha" if alpha else "opaque", "no fog" if no_fog else "fog"]
			var live := HULL.damage_material(paint, Transform3D.IDENTITY, {}, 10.0)
			var worn := {"live": live, "fixed wreck": HULL.damage_material(paint, Transform3D.IDENTITY, {}, 10.0, false, true)}
			for strain in [false, true]:
				worn["power strain" if strain else "power"] = DEATH.power_material(live.duplicate(), strain)
			for role: String in worn.keys():
				var m: ShaderMaterial = worn[role]
				made["%s %s" % [where, role]] = m.shader
				var copy := HULL.wreck_copy_shader(m.shader)
				made["%s %s wreck copy" % [where, role]] = copy
				if role != "fixed wreck":
					_check(copy != m.shader and copy.code.contains("DEPTH = FRAGCOORD.z"), "%s %s has a composed wreck copy" % [where, role])
				for worn_shader: Shader in [m.shader, copy]:   # the nebula's override over the same surface
					var hull := ShaderMaterial.new()
					hull.shader = worn_shader
					fog._material(hull)
					_check(hull.shader.code.contains("fog_disabled"), "%s %s leaves the nebula with fog off" % [where, role])
					made["%s %s nebula %d" % [where, role, int(worn_shader == copy)]] = hull.shader
				if role == "fixed wreck":
					made["%s cold" % where] = DEAD_WRECK.cold_shader(m.shader.code)
	var craft := CRAFT.SKIN_MAT.duplicate() as ShaderMaterial
	fog._material(craft)
	made["strike craft in a nebula"] = craft.shader
	made["cold room"] = DEAD_WRECK.cold_shader(HULL.interior_code(true))
	made["cold slag"] = DEAD_WRECK.cold_shader(DEATH.SLAG)
	made["cold board wreck"] = DEAD_WRECK.cold_shader(LIVING.WRECK_SHADER.replace("%NOISE%", WS.NOISE))
	made["board hatch"] = SC.for_code(BOARD.hatch_code())
	for label in made:
		var sh: Shader = made[label]
		_check(sh != null and sh.resource_path.begins_with(bank_dir), "%s comes out of the bank (%s)" % [label, "" if sh == null else sh.resource_path])
	_check(SKEEP.bank_misses == 0, "%d production variants, no bank miss (%d)" % [made.size(), SKEEP.bank_misses])
	fog.free()
	SKEEP.clear_static()
	HULL.clear_shader_cache()


func _run_build_assets_cli(extra_args: Array) -> Dictionary:
	var out: Array = []
	var args: Array = ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--"]
	args.append_array(extra_args)
	var rc := OS.execute(OS.get_executable_path(), args, out, true)
	var log_txt := "\n".join(out)
	var has_err := ("SCRIPT ERROR" in log_txt) or ("Parse Error" in log_txt) or ("ERROR:" in log_txt)
	if rc != 0 or has_err:
		printerr(log_txt)
	return {"rc": rc, "log": log_txt, "has_err": has_err}


func _write_temp_ship_glb(ships_dir: String, code: String, albedo_col: Color) -> bool:
	var dir := ships_dir.path_join(code)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var r := Node3D.new()
	r.name = code
	var mi := MeshInstance3D.new()
	mi.name = code.to_lower() + "_hull"
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	var mat := StandardMaterial3D.new()
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(albedo_col)
	mat.albedo_texture = ImageTexture.create_from_image(img)
	am.surface_set_material(0, mat)
	mi.mesh = am
	r.add_child(mi)
	mi.owner = r
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	doc.append_from_scene(r, st)
	var ok := doc.write_to_filesystem(st, ProjectSettings.globalize_path(dir.path_join(code + ".glb"))) == OK
	r.free()
	return ok


func _read_scene_albedo_mean(scn_path: String) -> Variant:
	var ps := ResourceLoader.load(scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate()
	var found: Variant = null
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.mesh.get_surface_count() == 0:
			continue
		var m := mi.get_active_material(0) as BaseMaterial3D
		if m != null and m.has_meta("albedo_mean"):
			found = m.get_meta("albedo_mean")
			break
	inst.free()
	return found


func _test_build_assets_cli_if_needed_and_albedo_upgrade() -> void:
	var cli_root := TEST_ROOT.path_join("cli_if_needed")
	var ships_dir := cli_root.path_join("ships")
	var gen_dir := cli_root.path_join("gen")
	var code := "ZZ1542A"
	var tint := Color(0.25, 0.70, 0.45, 1.0)
	_check(_write_temp_ship_glb(ships_dir, code, tint), "wrote temp GLB fixture %s for CLI --if-needed check" % code)

	# 1. Initial --ships-only build generates ship scene, albedo_mean metadata, AND shader bank.
	var r_init := _run_build_assets_cli(["--ships-only", "--ships", ships_dir, "--gen", gen_dir])
	_check(int(r_init["rc"]) == 0 and not bool(r_init["has_err"]),
		"build_assets.gd --ships-only exited 0 with 0 errors (rc=%d)" % int(r_init["rc"]))
	var shaders_dir := gen_dir.path_join("shaders")
	var idx_path := shaders_dir.path_join("index.json")
	var scn_path := gen_dir.path_join("ships/%s.scn" % code)
	_check(FileAccess.file_exists(scn_path) and FileAccess.file_exists(idx_path),
		"build_assets.gd --ships-only created ship scene and gen/shaders/index.json")

	# 2. Delete gen/shaders while keeping all ships 100% up-to-date, then run --if-needed.
	_rm_tree(shaders_dir)
	_check(not FileAccess.file_exists(idx_path), "removed gen/shaders before --if-needed check")
	var r_if := _run_build_assets_cli(["--if-needed", "--ships", ships_dir, "--gen", gen_dir])
	_check(int(r_if["rc"]) == 0 and not bool(r_if["has_err"]),
		"build_assets.gd --if-needed exited 0 with 0 errors when all ships are up-to-date (rc=%d)" % int(r_if["rc"]))
	_check(FileAccess.file_exists(idx_path),
		"build_assets.gd --if-needed created gen/shaders/index.json even when zero ships needed rebuilding")
	var parsed_if = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
	var if_shaders: Dictionary = parsed_if.get("shaders", {}) if parsed_if is Dictionary else {}
	_check_manifest(if_shaders, "build_assets.gd --if-needed")
	if not if_shaders.is_empty():
		var sample_id := str(if_shaders.keys()[0])
		var sample_row: Dictionary = if_shaders[sample_id]
		_check(FileAccess.file_exists(str(sample_row.get("shader", ""))) and FileAccess.file_exists(str(sample_row.get("material", ""))),
			"build_assets.gd --if-needed emitted .gdshader and .tres files")

	# Verify idempotency + stale prune on a second --if-needed run.
	var stale_path := shaders_dir.path_join("s_deadbeefcafebabe.gdshader")
	var sf := FileAccess.open(stale_path, FileAccess.WRITE)
	if sf != null:
		sf.store_string("shader_type spatial;\n")
		sf.close()
	var r_if2 := _run_build_assets_cli(["--if-needed", "--ships", ships_dir, "--gen", gen_dir])
	_check(int(r_if2["rc"]) == 0 and not bool(r_if2["has_err"]),
		"second build_assets.gd --if-needed exited 0 cleanly")
	_check(str(r_if2["log"]).contains("rewritten 0, pruned 1"),
		"second --if-needed skipped unchanged files and pruned stale shader (log: %s)" % str(r_if2["log"]).strip_edges().right(180))
	_check(not FileAccess.file_exists(stale_path), "stale shader removed by --if-needed")

	# 3. Strip albedo_mean from existing V4 ship scene + manifest and verify --upgrade-v4 restores it AND refreshes shader bank.
	var ps_strip := ResourceLoader.load(scn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	_check(ps_strip != null, "loaded %s.scn to strip albedo_mean for upgrade check" % code)
	if ps_strip != null:
		var inst := ps_strip.instantiate()
		for n in inst.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var m := mi.get_active_material(si) as BaseMaterial3D
				if m != null and m.has_meta("albedo_mean"):
					m.remove_meta("albedo_mean")
		var ps_out := PackedScene.new()
		ps_out.pack(inst)
		inst.free()
		_check(ResourceSaver.save(ps_out, scn_path, ResourceSaver.FLAG_COMPRESS) == OK,
			"saved stripped %s.scn without albedo_mean" % code)
	_check(_read_scene_albedo_mean(scn_path) == null, "stripped scene is missing albedo_mean before --upgrade-v4")
	var mf_path := gen_dir.path_join("manifest.json")
	var mf_raw = JSON.parse_string(FileAccess.get_file_as_string(mf_path))
	if mf_raw is Dictionary and mf_raw.get("ships") is Dictionary and mf_raw["ships"].has(code):
		(mf_raw["ships"][code] as Dictionary).erase("albedo_mean_v")
		var mf_w := FileAccess.open(mf_path, FileAccess.WRITE)
		if mf_w != null:
			mf_w.store_string(JSON.stringify(mf_raw, "  "))
			mf_w.close()
	_rm_tree(shaders_dir)
	var r_upg := _run_build_assets_cli(["--upgrade-v4", "--ships", ships_dir, "--gen", gen_dir])
	_check(int(r_upg["rc"]) == 0 and not bool(r_upg["has_err"]),
		"build_assets.gd --upgrade-v4 exited 0 with 0 errors (rc=%d)" % int(r_upg["rc"]))
	var restored_mean: Variant = _read_scene_albedo_mean(scn_path)
	_check(restored_mean is Color and absf((restored_mean as Color).r - tint.r) < 0.04
		and absf((restored_mean as Color).g - tint.g) < 0.04 and absf((restored_mean as Color).b - tint.b) < 0.04,
		"build_assets.gd --upgrade-v4 restored albedo_mean metadata cleanly: " + str(restored_mean))
	var mf_after = JSON.parse_string(FileAccess.get_file_as_string(mf_path))
	var upgraded_ver := int(mf_after["ships"][code].get("albedo_mean_v", 0)) if (mf_after is Dictionary and mf_after.get("ships") is Dictionary and mf_after["ships"].has(code)) else 0
	_check(upgraded_ver == BUILD_ASSETS.ALBEDO_MEAN_VER,
		"build_assets.gd --upgrade-v4 recorded albedo_mean_v=%d in manifest" % BUILD_ASSETS.ALBEDO_MEAN_VER)
	_check(FileAccess.file_exists(idx_path),
		"build_assets.gd --upgrade-v4 also generated gen/shaders/index.json")

	# 4. Verify --shaders-only CLI emits valid .gdshader files with 0 errors and matching SHA-256.
	var only_gen := cli_root.path_join("gen_shaders_only")
	var r_only := _run_build_assets_cli(["--shaders-only", "--gen", only_gen])
	_check(int(r_only["rc"]) == 0 and not bool(r_only["has_err"]),
		"build_assets.gd --shaders-only exited 0 with 0 errors (rc=%d)" % int(r_only["rc"]))
	var only_idx_path := only_gen.path_join("shaders/index.json")
	_check(FileAccess.file_exists(only_idx_path), "build_assets.gd --shaders-only wrote index.json")
	var only_parsed = JSON.parse_string(FileAccess.get_file_as_string(only_idx_path))
	var only_shaders: Dictionary = only_parsed.get("shaders", {}) if only_parsed is Dictionary else {}
	var only_ok := 0
	for id_var in only_shaders:
		var row: Dictionary = only_shaders[id_var]
		var sh := ResourceLoader.load(str(row.get("shader", "")), "Shader", ResourceLoader.CACHE_MODE_IGNORE) as Shader
		if sh != null and SKEEP.shader_hash(sh.code) == str(row.get("sha256", "")):
			only_ok += 1
	_check_manifest(only_shaders, "build_assets.gd --shaders-only")
	_check(only_ok == only_shaders.size(),
		"build_assets.gd --shaders-only verified %d/%d .gdshader files with matching SHA-256" % [only_ok, only_shaders.size()])


# Issue 4234: mirror project.godot + non-test scripts/shaders/tables/.import sidecars with NO .godot/imported/ cache,
# then run build_assets.gd -- --shaders-only in a real subprocess so any compile-time texture preload fails immediately.
func _copy_cold_project_dir(src_abs: String, dst_abs: String) -> void:
	DirAccess.make_dir_recursive_absolute(dst_abs)
	var da := DirAccess.open(src_abs)
	if da == null:
		return
	da.list_dir_begin()
	var item := da.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var src_child := src_abs.path_join(item)
			var dst_child := dst_abs.path_join(item)
			if da.current_is_dir():
				if item != ".godot" and item != "gen" and item != "addons" and item != "test":
					_copy_cold_project_dir(src_child, dst_child)
			else:
				# issue 4287: project.godot names the boot splash, and the engine reads that picture straight from disk
				var keep := item == "project.godot" or item == "boot_splash.png" \
					or item.ends_with(".gd") \
					or item.ends_with(".gdshader") \
					or item.ends_with(".gdshaderinc") \
					or item.ends_with(".tres") \
					or item.ends_with(".json") \
					or item.ends_with(".import")
				if keep:
					var bytes := FileAccess.get_file_as_bytes(src_child)
					var wf := FileAccess.open(dst_child, FileAccess.WRITE)
					if wf != null:
						wf.store_buffer(bytes)
						wf.close()
		item = da.get_next()
	da.list_dir_end()


func _test_cold_checkout_build_assets_shaders_only() -> void:
	var cold_root := TEST_ROOT.path_join("cold_checkout_4234")
	var cold_proj := cold_root.path_join("godot")
	var cold_gen := cold_root.path_join("gen")
	var cold_proj_abs := ProjectSettings.globalize_path(cold_proj)
	var cold_gen_abs := ProjectSettings.globalize_path(cold_gen)
	_copy_cold_project_dir(ProjectSettings.globalize_path("res://"), cold_proj_abs)
	_check(not DirAccess.dir_exists_absolute(cold_proj_abs.path_join(".godot/imported")),
		"cold checkout mirror starts with no .godot/imported directory")
	var out: Array = []
	var args: Array = [
		"--headless", "--path", cold_proj_abs,
		"--script", "res://render/build_assets.gd",
		"--", "--shaders-only", "--gen", cold_gen_abs,
	]
	var rc := OS.execute(OS.get_executable_path(), args, out, true)
	var log_txt := "\n".join(out)
	var has_err := ("SCRIPT ERROR" in log_txt) or ("Parse Error" in log_txt) or ("ERROR:" in log_txt)
	if rc != 0 or has_err:
		printerr(log_txt)
	_check(rc == 0 and not has_err,
		"cold-checkout build_assets.gd --shaders-only exited 0 with zero SCRIPT/Parse ERRORs (rc=%d)" % rc)
	var idx_path := cold_gen_abs.path_join("shaders/index.json")
	_check(FileAccess.file_exists(idx_path), "cold-checkout build_assets.gd --shaders-only wrote shaders/index.json")
	if FileAccess.file_exists(idx_path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
		var cold_shaders: Dictionary = parsed.get("shaders", {}) if parsed is Dictionary else {}
		_check_manifest(cold_shaders, "cold-checkout build_assets.gd --shaders-only")
	_rm_tree(cold_root)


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


# Its paint is unbound first, as main.gd does, or the renderer reads a cold override that has already gone.
func _free_wreck(n: Node) -> void:
	MESH_RETIRE.detach_tree(n)
	n.free()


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

	# 5d. Freeing a staged hulk node mid-warm_wreck_hulks() yield finishes with 0 SCRIPT ERRORs (normal completion path).
	var board_free_node := BOARD.new()
	var cam_free_node := Camera3D.new()
	root.add_child(board_free_node)
	root.add_child(cam_free_node)
	if board_free_node.props == null:
		board_free_node.props = Node3D.new()
		board_free_node.add_child(board_free_node.props)
	board_free_node.stage_hulk_stock = true
	board_free_node.VW = board.VW
	var stocks_fn := {}
	for code in codes:
		var k := SHIP_VIEW.hull_asset_key(str(code))
		var st := {"scene": tiny_ps, "paint": {}, "drawn": false}
		board_free_node._hulk_stock[k] = st
		stocks_fn[str(code)] = st
	board_free_node.warm_wreck_hulks(cam_free_node, func() -> bool: return true)
	var victim_code := str(codes[0])
	var victim_v: Variant = board_free_node._warm_hulks.get(victim_code)
	_check(is_instance_valid(victim_v), "staged hulk %s exists before mid-yield free" % victim_code)
	if is_instance_valid(victim_v):
		_free_wreck(victim_v)
	for _f in 3:
		await process_frame
	_check(not bool(stocks_fn[victim_code].get("drawn", false)),
		"freed staged hulk %s was skipped safely and not marked drawn" % victim_code)
	_check(not board_free_node._warm_hulks.has(victim_code),
		"freed staged hulk %s removed from _warm_hulks" % victim_code)
	for i in range(1, codes.size()):
		var live_code := str(codes[i])
		var live_v: Variant = board_free_node._warm_hulks.get(live_code)
		_check(is_instance_valid(live_v) and not (live_v as Node3D).visible and bool(stocks_fn[live_code].get("drawn", false)),
			"surviving hulk %s finished batch warm cleanly alongside freed sibling" % live_code)
	board_free_node.free()
	cam_free_node.free()

	# 5e. Freeing the hulk root (props) mid-warm_wreck_hulks() yield finishes with 0 SCRIPT ERRORs (abort path).
	var board_free_root := BOARD.new()
	var cam_free_root := Camera3D.new()
	root.add_child(board_free_root)
	root.add_child(cam_free_root)
	if board_free_root.props == null:
		board_free_root.props = Node3D.new()
		board_free_root.add_child(board_free_root.props)
	board_free_root.stage_hulk_stock = true
	board_free_root.VW = board.VW
	for code in codes:
		var k := SHIP_VIEW.hull_asset_key(str(code))
		board_free_root._hulk_stock[k] = {"scene": tiny_ps, "paint": {}, "drawn": false}
	var keep_root := [true]
	board_free_root.warm_wreck_hulks(cam_free_root, func() -> bool: return bool(keep_root[0]))
	_check(board_free_root._warm_hulks.size() == codes.size(), "all hulks staged under props before mid-yield root free")
	_free_wreck(board_free_root.props)
	keep_root[0] = false
	for _f in 3:
		await process_frame
	_check(board_free_root._warm_hulks.is_empty(),
		"freeing props root mid-yield cleaned all stale _warm_hulks entries with 0 SCRIPT ERRORs")
	board_free_root.free()
	cam_free_root.free()

	# 5f. Freeing an already-staged hulk before keep_going aborts during staging loop finishes with 0 SCRIPT ERRORs.
	var board_early := BOARD.new()
	var cam_early := Camera3D.new()
	root.add_child(board_early)
	root.add_child(cam_early)
	if board_early.props == null:
		board_early.props = Node3D.new()
		board_early.add_child(board_early.props)
	board_early.stage_hulk_stock = true
	board_early.VW = board.VW
	for code in codes:
		var k := SHIP_VIEW.hull_asset_key(str(code))
		board_early._hulk_stock[k] = {"scene": tiny_ps, "paint": {}, "drawn": false}
	var stage_calls := [0]
	await board_early.warm_wreck_hulks(cam_early, func() -> bool:
		stage_calls[0] = int(stage_calls[0]) + 1
		if int(stage_calls[0]) == 2:
			var first_v: Variant = board_early._warm_hulks.get(str(codes[0]))
			if is_instance_valid(first_v):
				_free_wreck(first_v)
			return false
		return true
	)
	_check(not board_early._warm_hulks.has(str(codes[0])),
		"staging-loop abort after freeing staged hulk cleaned stale entry with 0 SCRIPT ERRORs")
	board_early.free()
	cam_early.free()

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
	# Issue 4234: runtime-loaded death plate and tether textures stay included in the exported .pck and load cleanly.
	for rel_tex in [
		"fx/atlases/death/sunward_torn_iron_surface.png",
		"fx/atlases/death/sunward_torn_iron_normal.png",
		"assets/fx/parting_loom.png",
	]:
		_check(not matches_exclude.call(rel_tex), "export_presets.cfg keeps %s in the exported .pck" % rel_tex)
		_check(FileAccess.file_exists("res://" + rel_tex), "runtime-loaded texture exists on disk: " + rel_tex)
	var slag_sun := DEATH._slag_material({"faction": "sunward"})
	_check(slag_sun.get_shader_parameter("plate_albedo") is Texture2D
		and slag_sun.get_shader_parameter("plate_normal") is Texture2D,
		"Sunward slag material loads sunward_torn_iron surface and normal textures at runtime")
	_check(DEATH_BEATS.loom_texture() is Texture2D,
		"fx_death_beats.loom_texture() loads parting_loom.png at runtime")
	STATIC_CACHES.clear_all()
	_check(DEATH._sunward_plate_albedo == null and DEATH._sunward_plate_normal == null and DEATH_BEATS._loom_tex == null,
		"StaticCaches.clear_all() releases cached sunward torn iron and parting loom textures")

	# Opus R1 regression: trail.gd kind_for() for torp and rockets must resolve via Stage 2 COMBAT_VFX
	# wpn_trail_exhaust_plume without relying on the excluded retired lw_trail_exhaust_* folders.
	_check(not matches_exclude.call("fx/atlases/combat/wpn_trail_exhaust_plume/wpn_trail_exhaust_plume_color.png"),
		"Stage 2 wpn_trail_exhaust_plume atlas is NOT excluded")
	_check(COMBAT_VFX.has_asset("wpn_trail_exhaust_plume"), "Stage 2 wpn_trail_exhaust_plume asset is present")
	_check(TRAIL_LAYER.kind_for("torp") == "lw_trail_exhaust_torp",
		"trail.kind_for('torp') returns baked wake kind via COMBAT_VFX")
	_check(TRAIL_LAYER.kind_for("rockets") == "lw_trail_exhaust_rockets",
		"trail.kind_for('rockets') returns baked wake kind via COMBAT_VFX")
	_check(TRAIL_LAYER.kind_for("star") == "lw_trail_wake_star",
		"trail.kind_for('star') returns active lw_trail_wake_star")
	_check(TRAIL_LAYER.kind_for("unknown_weapon") == "",
		"trail.kind_for() returns empty string for unknown look")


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

	# Test same-frame duplicate portrait snapshot request deduplication (single pending job / viewport) + tries >= 4 retention.
	var snap_tex := _make_solid_tex(Color(0.3, 0.6, 0.9, 1.0))
	for pair in [["ShipyardPortrait", YARD_PORTRAIT, true], ["FleetPortrait", FLEET_PORTRAIT, false]]:
		var mname := str(pair[0])
		var mod = pair[1]
		var has_diag := bool(pair[2])
		mod.clear_static()
		var vp := SubViewport.new()
		vp.size = Vector2i(32, 32)
		root.add_child(vp)
		var vtex: Texture2D = vp.get_texture()
		var r1 := TextureRect.new()
		var r2 := TextureRect.new()
		var r3 := TextureRect.new()
		r1.texture = vtex
		r2.texture = vtex
		r3.texture = vtex
		var d_target: Node = DIAGRAM.new() if has_diag else null
		if d_target != null:
			d_target._ship_tex = vtex
		var dup_key := "dedup|%s|V15_37|32x32" % mname
		var art1 := {"code": "V15_37", "installed": true, "texture": vtex, "viewport": vp, "cached": false}
		mod._schedule_snapshot(dup_key, vp, art1, r1)
		_check(mod.pending_count() == 1, "%s created 1 pending job for initial request" % mname)
		var art2: Dictionary = mod._reuse_cached_or_pending(dup_key, "V15_37", r2)
		var art3: Dictionary = mod._reuse_cached_or_pending(dup_key, "V15_37")
		mod.bind_target(art3, r3)
		if d_target != null:
			mod.bind_target(art2, d_target)
		_check(mod.pending_count() == 1, "%s deduplicated same-frame requests to 1 pending job (got %d)" % [mname, mod.pending_count()])
		_check(not art2.is_empty() and art2.get("texture") == vtex and art2.get("viewport") == vp and not bool(art2.get("cached", true)),
			"%s second same-frame caller reused existing pending viewport and texture" % mname)
		_check(not art3.is_empty() and art3.get("texture") == vtex and art3.get("viewport") == vp,
			"%s third same-frame caller reused existing pending viewport and texture" % mname)
		var job: Dictionary = mod._find_pending(dup_key)
		_check(not job.is_empty(), "%s _find_pending located live dedup job" % mname)
		if not job.is_empty():
			mod._complete_snapshot_job(job, vtex, snap_tex)
		_check(mod.get_cached(dup_key) == snap_tex, "%s cached completed snapshot ImageTexture" % mname)
		_check(bool(art1.get("cached", false)) and art1.get("texture") == snap_tex and art1.get("viewport") == null,
			"%s updated first caller art dict on completion" % mname)
		_check(bool(art2.get("cached", false)) and art2.get("texture") == snap_tex and art2.get("viewport") == null,
			"%s updated deduplicated second caller art dict on completion" % mname)
		_check(bool(art3.get("cached", false)) and art3.get("texture") == snap_tex and art3.get("viewport") == null,
			"%s updated deduplicated third caller art dict on completion" % mname)
		_check(r1.texture == snap_tex and r2.texture == snap_tex and r3.texture == snap_tex,
			"%s swapped all 3 deduplicated TextureRect targets to ImageTexture" % mname)
		if d_target != null:
			_check(d_target._ship_tex == snap_tex, "%s swapped deduplicated ShipyardDiagram target to ImageTexture" % mname)
			d_target.free()
		r1.free()
		r2.free()
		r3.free()
		vp.free()

		# Verify tries >= 4 drops the pending job while keeping the SubViewport attached (not queue_free'd).
		mod.clear_static()
		var vp_retry := SubViewport.new()
		vp_retry.size = Vector2i(16, 16)
		root.add_child(vp_retry)
		var retry_art := {"code": "V15_37", "installed": true, "texture": vp_retry.get_texture(), "viewport": vp_retry, "cached": false}
		mod._schedule_snapshot("retry|" + mname, vp_retry, retry_art)
		if DisplayServer.get_name() == "headless":
			for _try in 3:
				mod._on_frame_post_draw()
			_check(mod.pending_count() == 1, "%s kept pending job through try 3" % mname)
			mod._on_frame_post_draw()
			_check(mod.pending_count() == 0, "%s dropped pending job on tries >= 4" % mname)
			_check(is_instance_valid(vp_retry) and not vp_retry.is_queued_for_deletion(),
				"%s kept SubViewport attached on tries >= 4 drop so TextureRect never blanks out" % mname)
		vp_retry.free()

		# Verify queued-for-deletion viewport is never reused by same-frame dedup.
		mod.clear_static()
		var vp_dead := SubViewport.new()
		vp_dead.size = Vector2i(16, 16)
		root.add_child(vp_dead)
		var dead_art := {"code": "V15_37", "installed": true, "texture": vp_dead.get_texture(), "viewport": vp_dead, "cached": false}
		mod._schedule_snapshot("dead|" + mname, vp_dead, dead_art)
		vp_dead.queue_free()
		_check(mod._reuse_cached_or_pending("dead|" + mname, "V15_37").is_empty(),
			"%s refused to deduplicate onto a queued-for-deletion SubViewport" % mname)

		# Verify pending viewport whose parent page is queue_free()'d is ignored and dropped on post-draw.
		mod.clear_static()
		var page_host := Control.new()
		var vp_orphan := SubViewport.new()
		vp_orphan.size = Vector2i(16, 16)
		page_host.add_child(vp_orphan)
		root.add_child(page_host)
		var orphan_art := {"code": "V15_37", "installed": true, "texture": vp_orphan.get_texture(), "viewport": vp_orphan, "cached": false}
		var orphan_key := "orphan|" + mname
		mod._schedule_snapshot(orphan_key, vp_orphan, orphan_art)
		page_host.queue_free()
		_check(mod._find_pending(orphan_key).is_empty(),
			"%s _find_pending ignored pending viewport whose parent is queued for deletion" % mname)
		_check(mod._reuse_cached_or_pending(orphan_key, "V15_37").is_empty(),
			"%s _reuse_cached_or_pending ignored pending viewport whose parent is queued for deletion" % mname)
		mod._on_frame_post_draw()
		_check(mod.pending_count() == 0 and not mod._frame_hooked
			and not RenderingServer.frame_post_draw.is_connected(mod._on_frame_post_draw),
			"%s dropped pending viewport under queued-for-deletion parent and unhooked frame_post_draw" % mname)

		# Verify unmounted viewport job drops cleanly after 8 _on_frame_post_draw ticks without leaking _frame_hooked.
		mod.clear_static()
		var vp_unmounted := SubViewport.new()
		vp_unmounted.size = Vector2i(16, 16)
		var unmounted_art := {"code": "V15_37", "installed": true, "texture": vp_unmounted.get_texture(), "viewport": vp_unmounted, "cached": false}
		mod._schedule_snapshot("unmounted|" + mname, vp_unmounted, unmounted_art)
		_check(mod._frame_hooked and mod.pending_count() == 1,
			"%s hooked frame_post_draw for unmounted viewport job" % mname)
		for _tick in 7:
			mod._on_frame_post_draw()
		_check(mod.pending_count() == 1 and mod._frame_hooked,
			"%s kept unmounted viewport job pending through tick 7" % mname)
		mod._on_frame_post_draw()
		_check(mod.pending_count() == 0 and not mod._frame_hooked
			and not RenderingServer.frame_post_draw.is_connected(mod._on_frame_post_draw),
			"%s dropped unmounted viewport job on tick 8 and disconnected frame_post_draw" % mname)
		_check(is_instance_valid(vp_unmounted) and not vp_unmounted.is_queued_for_deletion(),
			"%s kept unmounted SubViewport alive (not queue_free'd) when dropping job" % mname)
		vp_unmounted.free()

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
	# Issue 4602: the title screen loads only the stock death pictures a live effect draws.
	var live_death := FX_ATLAS_STOCK.live_death_paths()
	var death_paths := common.filter(func(p: String) -> bool: return p.contains("/death"))
	_check(live_death.size() == 11 and death_paths == live_death
		and live_death.all(func(p: String) -> bool: return ResourceLoader.exists(p)),
		"FxAtlasStock.common_fx_paths() holds the 11 live death atlases and no other death picture (got %d)" % death_paths.size())
	var existing_common := 0
	for p in common:
		if ResourceLoader.exists(p):
			existing_common += 1
	_check(existing_common >= 50, "FxAtlasStock.common_fx_paths() resolves >= 50 existing atlases (got %d)" % existing_common)
	var queued := FX_ATLAS_STOCK.prefetch_common_fx()
	_check(queued == existing_common and FX_ATLAS_STOCK.pending_count() == queued,
		"FxAtlasStock.prefetch_common_fx() queued all %d existing common atlases (queued=%d, pending=%d)" % [existing_common, queued, FX_ATLAS_STOCK.pending_count()])
	_check(FX_ATLAS_STOCK.prefetch_common_fx() == 0,
		"second FxAtlasStock.prefetch_common_fx() deduplicates already-pending paths")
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
