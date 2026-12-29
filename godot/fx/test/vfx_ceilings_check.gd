extends SceneTree
# Issue 5036 (STAGE3-VFX-CEILINGS): headless regression checks for the four desktop VFX ceiling lifts:
#   1. battle_lens.gd: 4K shift_scale, full-res scratch, MAX_SHOCKS=4 multi-slot shockwaves + backward compatibility.
#   2. fx_fragments.gd: 16 Forward+ fragment finish slots (COMPAT_FINISH_SLOTS=3 untouched) + pinning/eviction/shader.
#   3. fx_atlas_stock.gd: 6 simultaneous resident factions / 1024 MiB default cap + byte-budget eviction & reset.
#   4. fx_shaders.gd: mipmap-safe cell-clamped textureGrad flipbooks for mipmapped color atlases only + clean compiles.

const GUARD := preload("res://tools/ci/check_guard.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const LENS := preload("res://fx/battle_lens.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const GAS_BATCH := preload("res://fx/fx_gas_batch.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")


class ErrorLog extends Logger:
	var rows: Array[String] = []
	var lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_notify: bool, type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if type == Logger.ERROR_TYPE_WARNING:
			return
		lock.lock()
		rows.append(rationale if not rationale.is_empty() else code)
		lock.unlock()


var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "vfx_ceilings_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _swatch(color: Color) -> ImageTexture:
	var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return ImageTexture.create_from_image(img)


func _compiles(code: String, defines: String, label: String, errors: ErrorLog) -> bool:
	var before := errors.rows.size()
	var sh := Shader.new()
	sh.code = code if defines.is_empty() else code.replace("shader_type spatial;", "shader_type spatial;\n" + defines)
	var uniforms := sh.get_shader_uniform_list()
	var ok := not uniforms.is_empty() and errors.rows.size() == before
	_check(ok, "%s compiles cleanly (%d uniforms, %d new errors)" % [label, uniforms.size(), errors.rows.size() - before])
	return ok


func _test_battle_lens() -> void:
	_check(LENS.MAX_SHOCKS == 4, "battle_lens MAX_SHOCKS is 4")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(1920, 1080)), 1.0), "shift_scale(1080p) == 1.0")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(3840, 2160)), 2.0), "shift_scale(2160p) == 2.0")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(1280, 720)), 1.0), "shift_scale(<1080p) clamps to 1.0")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(0, 0)), 1.0), "shift_scale(0,0) clamps to 1.0")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(7680, 4320)), 4.0), "shift_scale(4320p) == 4.0")
	_check(is_equal_approx(LENS.shift_scale(Vector2i(15360, 8640)), 4.0), "shift_scale(>4320p) clamps to 4.0")

	var lens := LENS.new()
	_check(not lens.enabled and lens.active_shock_count() == 0 and lens.shock_slots().is_empty(),
		"fresh battle_lens starts disabled with zero shocks")

	# Backward-compatible 3-arg set_lenses.
	var s_single := Vector4(0.5, 0.5, 0.25, 0.1)
	lens.set_lenses(Vector4.ZERO, 0.0, s_single)
	_check(lens.enabled and lens.active_shock_count() == 1 and lens.shock_slots() == [s_single],
		"3-arg set_lenses stores one active shock and enables compositor")
	lens.set_lenses(Vector4.ZERO, 0.0, Vector4.ZERO)
	_check(not lens.enabled and lens.active_shock_count() == 0,
		"3-arg set_lenses clears active shock and disables compositor")
	lens.set_lenses(Vector4(0.4, 0.6, 0.15, -1.0), 0.5, Vector4.ZERO)
	_check(lens.enabled and lens.active_shock_count() == 0,
		"well alone enables compositor without shock slots")
	lens.set_lenses(Vector4(0.4, 0.6, NAN, -1.0), NAN, Vector4(0.5, 0.5, NAN, 0.0))
	_check(not lens.enabled and lens.active_shock_count() == 0,
		"non-finite well and shock are rejected cleanly")

	# Multi-slot set_lenses_multi filtering, ordering, defensive copy, and MAX_SHOCKS cap.
	var s0 := Vector4(0.1, 0.2, 0.15, 0.05)
	var s1 := Vector4(0.3, 0.4, 0.20, 0.15)
	var s2 := Vector4(0.5, 0.6, 0.25, 0.25)
	var s3 := Vector4(0.7, 0.8, 0.30, 0.35)
	var s4 := Vector4(0.8, 0.2, 0.35, 0.45)
	var s5 := Vector4(0.2, 0.8, 0.40, 0.55)
	var mixed := [null, "bad", Vector4.ZERO, Vector4(0.5, 0.5, -0.2, 0.1), Vector4(0.5, 0.5, NAN, 0.1),
		s0, s1, s2, s3, s4, s5]
	lens.set_lenses_multi(Vector4.ZERO, 0.0, mixed)
	var slots := lens.shock_slots()
	_check(lens.enabled and lens.active_shock_count() == LENS.MAX_SHOCKS and slots == [s0, s1, s2, s3],
		"set_lenses_multi filters invalid entries and caps active shocks at MAX_SHOCKS=4")
	slots.clear()
	_check(lens.active_shock_count() == LENS.MAX_SHOCKS,
		"shock_slots() returns a defensive copy")

	# Warm state stays enabled across empty set_lenses_multi and clears when warm ends.
	lens._arm_warm(true)
	lens.set_lenses_multi(Vector4.ZERO, 0.0, [])
	_check(lens.enabled and lens.active_shock_count() == 0,
		"empty set_lenses_multi clears shocks while preserving active warm state")
	lens._arm_warm(false)
	_check(not lens.enabled, "disabling warm turns idle compositor off")

	# Compute shader, full-res scratch, and 4K push-constant dispatch contract.
	_check(LENS.SHADER.contains("float shift = min((well ? 3.0 : 4.0) * max(p.state.z, 1.0), radius * 0.07) * wave;"),
		"battle_lens compute shader scales pixel shift by max(p.state.z, 1.0)")
	var sz4k := Vector2i(3840, 2160)
	var scratch4k := LENS.scratch_size_for(sz4k)
	_check(scratch4k == sz4k, "scratch_size_for(4K) allocates full-resolution scratch")
	var c4k := LENS.dispatch_constants(sz4k, scratch4k, Vector4(0.5, 0.5, 0.6, 0.1), 0.0)
	_check(c4k.size() == 12 and is_equal_approx(c4k[10], 2.0)
		and is_equal_approx(c4k[6], 0.6 * float(sz4k.y))
		and c4k[2] > 0.0 and c4k[2] <= float(scratch4k.x)
		and is_equal_approx(c4k[3], float(sz4k.y)),
		"4K large shockwave dispatches full height with shift_scale=2.0 in constants[10] without half-res clamping")
	var sz1080 := Vector2i(1920, 1080)
	var c1080 := LENS.dispatch_constants(sz1080, LENS.scratch_size_for(sz1080), Vector4(0.5, 0.5, 0.2, 0.1), 0.0)
	_check(c1080.size() == 12 and is_equal_approx(c1080[10], 1.0),
		"1080p shockwave dispatches shift_scale=1.0 in constants[10]")
	_check(LENS.dispatch_constants(sz4k, scratch4k, Vector4.ZERO, 0.0).is_empty()
		and LENS.dispatch_constants(sz4k, scratch4k, Vector4(5.0, 5.0, 0.2, 0.1), 0.0).is_empty(),
		"zero-radius and off-screen lenses skip compute dispatch")


func _test_fragment_slots(errors: ErrorLog) -> void:
	_check(FRAGMENTS.FINISH_SLOTS == 16 and FRAGMENTS.COMPAT_FINISH_SLOTS == 3,
		"FRAGMENTS.FINISH_SLOTS == 16 and COMPAT_FINISH_SLOTS == 3")

	var code16 := SH.hit_fragment_code(FRAGMENTS.FINISH_SLOTS)
	var code3 := SH.hit_fragment_code(FRAGMENTS.COMPAT_FINISH_SLOTS)
	var all_decls := true
	for i in 16:
		for prefix in ["hull_color", "hull_orm", "hull_normal"]:
			if not code16.contains("uniform sampler2D %s_%d :" % [prefix, i]):
				all_decls = false
		if not code16.contains("if (slot == %d)" % i) or not code16.contains("textureGrad(hull_color_%d," % i):
			all_decls = false
	_check(all_decls and not code16.contains("hull_color_16"),
		"hit_fragment_code(16) declares and samples hull_color/orm/normal_0..15 with no 16th slot")
	_check(code3.contains("hull_color_2") and not code3.contains("hull_color_3"),
		"hit_fragment_code(3) keeps compat slot count 0..2")
	_compiles(code16, "", "hit_fragment_code(16)", errors)
	_compiles(code3, "", "hit_fragment_code(3)", errors)

	var holder := Node3D.new()
	root.add_child(holder)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = code16
	FRAGMENTS.bind_interiors(mat)
	var pool := FRAGMENTS.Pool.new(32, mat, FRAGMENTS.FINISH_SLOTS, holder, FRAGMENTS.templates()[0], FRAGMENTS.atlas())
	var finishes: Array[Dictionary] = []
	var bound_ok := true
	for i in 16:
		var c := float(i + 1) / 17.0
		var maps := [_swatch(Color(c, 0.2, 0.3)), _swatch(Color(0.2, c, 0.4)), _swatch(Color(0.5, 0.5, 1.0))]
		var fin := {"maps": maps, "slot": -1}
		pool.bind_finish(fin, 1.0, 5.0)
		finishes.append(fin)
		if int(fin["slot"]) != i:
			bound_ok = false
		if mat.get_shader_parameter("hull_color_%d" % i) != maps[0] \
				or mat.get_shader_parameter("hull_orm_%d" % i) != maps[1] \
				or mat.get_shader_parameter("hull_normal_%d" % i) != maps[2]:
			bound_ok = false
	_check(bound_ok, "FRAGMENTS.Pool binds 16 distinct hull finishes to slots 0..15")

	var fin17 := {"maps": [_swatch(Color.WHITE), _swatch(Color.GRAY), _swatch(Color.BLUE)], "slot": -1}
	pool.bind_finish(fin17, 2.0, 6.0)
	_check(int(fin17["slot"]) == -1, "17th distinct finish is rejected while all 16 slots are pinned")

	var fin7_dup := {"maps": finishes[7]["maps"], "slot": -1}
	pool.bind_finish(fin7_dup, 2.5, 7.0)
	_check(int(fin7_dup["slot"]) == 7, "re-binding an already pinned finish reuses slot 7 and extends lifetime")

	pool.bind_finish(fin17, 5.5, 9.0)
	_check(int(fin17["slot"]) == 0 and mat.get_shader_parameter("hull_color_7") == finishes[7]["maps"][0],
		"after expiry at t=5.0, 17th finish takes expired slot 0 while slot 7 stays pinned")
	holder.free()


func _test_atlas_stock() -> void:
	STATIC_CACHES.clear_all()
	_check(ATLAS_STOCK.MAX_FACTION_BUCKETS == 6 and ATLAS_STOCK.MAX_FACTION_VRAM_BYTES == 1024 * 1024 * 1024,
		"ATLAS_STOCK default constants raised to 6 factions and 1024 MiB")
	_check(ATLAS_STOCK.max_faction_buckets == 6 and ATLAS_STOCK.max_faction_vram_bytes == 1024 * 1024 * 1024,
		"StaticCaches.clear_all restores 6-faction / 1024 MiB runtime caps")

	ATLAS_STOCK.set_active_factions([])
	var faction_paths := {
		"sunward": DEATH_VFX.tex_path("death_sunward_core", "color"),
		"hullbreakers": DEATH_VFX.tex_path("death_hullbreaker_core", "color"),
		"meridian": DEATH_VFX.tex_path("death_meridian_arc_blast", "color"),
		"glasswrights": DEATH_VFX.tex_path("death_glasswright_shatter", "color"),
		"eclipse": DEATH_VFX.tex_path("death_eclipse_void", "color"),
		"chorus": DEATH_VFX.tex_path("death_chorus_rupture", "color"),
	}
	var all_loaded := true
	for fac in faction_paths:
		var tex := ATLAS_STOCK.fetch(faction_paths[fac], fac)
		if tex == null:
			all_loaded = false
	var resident := ATLAS_STOCK.resident_factions()
	var all_cached := all_loaded and resident.size() == 6
	for fac in faction_paths:
		all_cached = all_cached and (fac in resident) and ATLAS_STOCK.has_cached(faction_paths[fac])
	_check(all_cached and int(ATLAS_STOCK.stats().get("evictions", 0)) == 0
		and ATLAS_STOCK.faction_vram_bytes() > 0
		and ATLAS_STOCK.faction_vram_bytes() <= ATLAS_STOCK.MAX_FACTION_VRAM_BYTES,
		"all 6 factions stay simultaneously resident under default 6-bucket / 1024 MiB caps (vram=%d bytes)" % ATLAS_STOCK.faction_vram_bytes())

	# Tightening byte cap still evicts oldest unprotected faction while keeping common bucket.
	STATIC_CACHES.clear_all()
	var common_p := "res://fx/atlases/death/small/flash_color.png"
	ATLAS_STOCK.max_faction_vram_bytes = 1
	ATLAS_STOCK.set_active_factions([])
	ATLAS_STOCK.fetch(common_p, ATLAS_STOCK.COMMON_BUCKET)
	ATLAS_STOCK.fetch(faction_paths["sunward"], "sunward")
	ATLAS_STOCK.fetch(faction_paths["chorus"], "chorus")
	_check(ATLAS_STOCK.resident_factions() == ["chorus"]
		and not ATLAS_STOCK.has_cached(faction_paths["sunward"])
		and ATLAS_STOCK.has_cached(common_p),
		"tight byte cap still evicts older faction buckets while preserving common bucket")

	STATIC_CACHES.clear_all()
	_check(ATLAS_STOCK.cached_count() == 0 and ATLAS_STOCK.resident_factions().is_empty()
		and ATLAS_STOCK.max_faction_buckets == 6
		and ATLAS_STOCK.max_faction_vram_bytes == 1024 * 1024 * 1024,
		"StaticCaches.clear_all empties stock and restores 6-faction / 1024 MiB defaults")


func _import_has_mipmaps(path: String) -> bool:
	return FileAccess.get_file_as_string(path).contains("mipmaps/generate=true")


func _test_flipbook_mipmaps(errors: ErrorLog) -> void:
	# Verify on-disk .png.import mipmap generation flags match sampler choices.
	_check(_import_has_mipmaps("res://fx/atlases/death/small/flash_color.png.import")
		and _import_has_mipmaps("res://fx/atlases/death_vfx/damage_vent/damage_vent_color.png.import"),
		"color flipbook imports have mipmaps/generate=true")
	_check(not _import_has_mipmaps("res://fx/atlases/death/small/flash_flow.png.import")
		and not _import_has_mipmaps("res://fx/atlases/death/small/flash_thickness.png.import")
		and not _import_has_mipmaps("res://fx/atlases/death_vfx/damage_vent/damage_vent_thickness.png.import")
		and not _import_has_mipmaps("res://fx/atlases/shields/shield_ripple_atlas.png.import")
		and not _import_has_mipmaps("res://fx/atlases/shields/shield_events_atlas.png.import"),
		"flow, thickness, heat and shield_ripple/events data imports have mipmaps/generate=false")

	# DEATH_FLIPBOOK sampler and cell-clamped textureGrad contract.
	_check(SH.DEATH_FLIPBOOK.contains("uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;")
		and SH.DEATH_FLIPBOOK.contains("uniform sampler2D motion : filter_linear, repeat_disable;")
		and SH.DEATH_FLIPBOOK.contains("uniform sampler2D thickness : filter_linear, repeat_disable;"),
		"DEATH_FLIPBOOK uses filter_linear_mipmap on atlas and keeps motion/thickness on filter_linear")
	_check(SH.DEATH_FLIPBOOK.contains("clamp(pic_x * 0.25, vec2(-0.04), vec2(0.04))")
		and SH.DEATH_FLIPBOOK.contains("clamp(pic_y * 0.25, vec2(-0.04), vec2(0.04))")
		and SH.DEATH_FLIPBOOK.contains("textureGrad(")
		and SH.DEATH_FLIPBOOK.count("vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);") == 1,
		"DEATH_FLIPBOOK clamps cell-local derivatives for textureGrad while keeping pilot/burn5 patch anchor")

	# DAMAGE_PLUME sampler and cell-clamped textureGrad contract (separate colour and heat helpers).
	_check(SH.DAMAGE_PLUME.contains("uniform sampler2D colour_atlas : filter_linear_mipmap, repeat_disable;")
		and SH.DAMAGE_PLUME.contains("uniform sampler2D heat_atlas : filter_linear, repeat_disable;"),
		"DAMAGE_PLUME uses filter_linear_mipmap on colour_atlas and keeps heat_atlas on filter_linear")
	_check(SH.DAMAGE_PLUME.contains("clamp(dFdx(uv) * 0.25, vec2(-0.04), vec2(0.04))")
		and SH.DAMAGE_PLUME.contains("clamp(dFdy(uv) * 0.25, vec2(-0.04), vec2(0.04))")
		and SH.DAMAGE_PLUME.contains("textureGrad(sheet, (a + uv) * 0.25, dux, duy)")
		and SH.DAMAGE_PLUME.count("vec4 vent_cell(") == 1
		and SH.DAMAGE_PLUME.contains("vec4 vent_heat_cell(sampler2D sheet, vec2 uv, float frame)")
		and SH.DAMAGE_PLUME.contains("vent_heat_cell(heat_atlas,")
		and not SH.DAMAGE_PLUME.contains("vent_cell(heat_atlas,"),
		"DAMAGE_PLUME separates mipmapped vent_cell(colour_atlas) from linear vent_heat_cell(heat_atlas)")

	# SHIELD non-mipmapped 4x4 data atlases stay on filter_linear.
	_check(SH.SHIELD.contains("uniform sampler2D shield_ripple : filter_linear, repeat_disable;")
		and SH.SHIELD.contains("uniform sampler2D shield_events : filter_linear, repeat_disable;"),
		"SHIELD keeps non-mipmapped shield_ripple and shield_events on filter_linear")

	# Compile every shader variant and downstream patch with zero Godot shader errors.
	_compiles(SH.DEATH_FLIPBOOK, "", "DEATH_FLIPBOOK forward+", errors)
	_compiles(SH.DEATH_FLIPBOOK, "#define COMPAT\n", "DEATH_FLIPBOOK compat", errors)
	_compiles(SH.DEATH_FLIPBOOK, "#define ROUTE_BAKED\n", "DEATH_FLIPBOOK routed", errors)
	_compiles(SH.DEATH_PARTICLES, "", "DEATH_PARTICLES", errors)
	var pilot_code := PILOT._shader()
	_check(pilot_code.contains("sample_blend") and pilot_code.contains("textureGrad("),
		"pilot.gd patch keeps meridian_no_flow sample_blend and cell-clamped textureGrad")
	_compiles(pilot_code, "#define ROUTE_BAKED\n", "pilot.gd shader", errors)
	_compiles(PILOT._shader_add(), "#define ROUTE_BAKED\n", "pilot.gd additive shader", errors)
	_compiles(SH.DAMAGE_PLUME, "", "DAMAGE_PLUME forward+", errors)
	_compiles(SH.DAMAGE_PLUME, "#define COMPAT\n", "DAMAGE_PLUME compat", errors)
	var gas_batched := GAS_BATCH.batched_code(SH.DAMAGE_PLUME, false)
	_check(not gas_batched.is_empty(), "fx_gas_batch.batched_code(DAMAGE_PLUME) succeeds")
	_compiles(gas_batched, "", "DAMAGE_PLUME batched forward+", errors)
	_compiles(gas_batched, "#define COMPAT\n", "DAMAGE_PLUME batched compat", errors)
	_compiles(SH.SHIELD, "", "SHIELD", errors)

	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "seed": 5036})
	_check(fx.gas_batch != null and fx.gas_batch.ok, "FX setup initializes gas_batch cleanly")
	_check((fx.pools["plate"] as FRAGMENTS.Pool)._slots.size() == FRAGMENTS.FINISH_SLOTS,
		"FX max plate pool allocates 16 finish slots")
	var weapon_code := WEAP._weapon_shader_code(fx)
	var flip_code := FLIPS.batched_code(weapon_code, false)
	_check(not flip_code.is_empty(), "fx_flipbook_batch.batched_code(weapon_code) succeeds")
	_compiles(weapon_code, "", "weapon flipbook shader", errors)
	_compiles(flip_code, "", "weapon flipbook batch shader", errors)
	fx.release(false)
	fx.free()


func _run() -> void:
	await process_frame
	await process_frame
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var errors := ErrorLog.new()
	OS.add_logger(errors)

	_test_battle_lens()
	_test_fragment_slots(errors)
	_test_atlas_stock()
	_test_flipbook_mipmaps(errors)

	OS.remove_logger(errors)
	await process_frame
	await process_frame
	STATIC_CACHES.clear_all()
	var orphan_delta := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - orphans_before
	_check(orphan_delta <= 0, "clean teardown leaves zero orphan nodes (delta=%d)" % orphan_delta)
	_check(errors.rows.is_empty(), "zero Godot runtime/shader errors logged (%d: %s)" % [errors.rows.size(), errors.rows.slice(0, 3)])
	print("vfx_ceilings_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
