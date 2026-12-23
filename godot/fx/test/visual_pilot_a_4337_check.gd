extends SceneTree
# Issue 4337 (Post-Export-5 Visual Pilot A, Refs #4255):
# Verifies all 6 validated Visual Pilot A upgrades headless with zero GPU/Vulkan calls:
#   1. Weapon/blast/transit light_specular (~1.8-2.2, light_size == 0.0) + PERF6 _row_spec parity
#   2. HDR beam core/body/halo ladder (~8-12 / ~2-3 / ~1-2 under AgX, reduce_flashing clamp) + authored beam lens polish
#   3. Combat SSIL trigger on active beams & heavy blasts (quality == "max", SSIL_RAMP_S, reduce_flashing guard)
#   4. Studio-strip reflection cubemap (cubemap-only) & battle-only ~17% hero-shot sky dim (zero rebake)
#   5. Godot 4.7 shadowless AreaLight3D studio softbox in Flagship Podium bay & C37 podium (oriented -Z, clean exit, none in battle)
#   6. Steady Max-quality half-res 32-step SSR (no mid-battle flip on dead/fled) + selective 4.7 clearcoat faction guard
#   7. Zero late shaders (late_shader_count == 0) and zero Godot shader/runtime errors
# Run: godot --headless --path godot --script res://fx/test/visual_pilot_a_4337_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const LOOK := preload("res://render/look.gd")
const BUILD_ASSETS := preload("res://render/build_assets.gd")
const SKY := preload("res://world/world_sky.gd")
const PODIUM := preload("res://ui/campaign/flagship_podium.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

var failures := 0


class _ErrLog extends Logger:
	var errors: Array[String] = []
	var _lock := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_notify: bool, error_type: int, _traces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d) %s" % [rationale if rationale != "" else code, file.get_file(), line, function]
		_lock.lock()
		errors.append(msg)
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


var _log := _ErrLog.new()


func _init() -> void:
	GUARD.arm(self, "visual_pilot_a_4337_check", 90.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: " + msg)
	else:
		failures += 1
		printerr("  FAIL: " + msg)


func _compiles(label: String, code: String) -> void:
	var before := _log.errors.size()
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	_check(_log.errors.size() == before, "%s compiles cleanly" % label)


func _make_stage(calm := false, quality := "max", perf6_env := "") -> Dictionary:
	var prev_p6 := OS.get_environment("VS_LOSSLESS_PERF6")
	if perf6_env.is_empty():
		OS.unset_environment("VS_LOSSLESS_PERF6")
	else:
		OS.set_environment("VS_LOSSLESS_PERF6", perf6_env)
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "director": false, "seed": 4337})
	if prev_p6.is_empty():
		OS.unset_environment("VS_LOSSLESS_PERF6")
	else:
		OS.set_environment("VS_LOSSLESS_PERF6", prev_p6)
	return {"world": world, "cam": cam, "fx": fx}


func _add_ship(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3) -> void:
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16.0, 4.0, 5.0)
	bm.subdivide_width = 5
	bm.subdivide_depth = 3
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.9, "meshes": [mi], "shielded": false})


func _free_stage(st: Dictionary) -> void:
	(st["fx"] as FX).release(true)
	(st["world"] as Node3D).queue_free()
	await process_frame


func _check_weapon_light_specular_and_perf6() -> void:
	# 1a. Role table range check (~1.8-2.2)
	for lk in ["auto", "junk", "scatter", "las", "prism", "spine", "macro", "plasma", "gauss",
			"needle", "pulsar", "lance", "ion", "nlance", "doom", "rockets", "torp", "star"]:
		var s0 := WEAP.weapon_light_specular(lk, false)
		var s1 := WEAP.weapon_light_specular(lk, true)
		_check(s0 >= 1.80 and s0 <= 2.20 and s1 >= s0 and s1 <= 2.20,
			"weapon_light_specular(%s) sits in 1.80..2.20 (%.2f / %.2f)" % [lk, s0, s1])

	# 1b. PERF6=0 vs PERF6=1 parity across event lights, persistent light_source, and transit lights
	var st_old := _make_stage(false, "max", "0")
	var st_new := _make_stage(false, "max", "")
	var fx_old: FX = st_old["fx"]
	var fx_new: FX = st_new["fx"]
	_check(not fx_old.perf6 and fx_new.perf6, "VS_LOSSLESS_PERF6=0 disables perf6 while default enables it")

	for st in [st_old, st_new]:
		var fx: FX = st["fx"]
		var w: Node3D = st["world"]
		_add_ship(w, fx, "A", "sunward", Vector3(-30, 0, 0))
		_add_ship(w, fx, "B", "meridian", Vector3(30, 0, 0))
		_add_ship(w, fx, "C", "eclipse", Vector3(0, 0, 4))
		fx.light_source(w, Vector3(0, 2, 0), Color(0.9, 0.5, 0.2), 1.2, 0.0, 12.0, 0.0, true)
		fx.volley("A", "battery", "B", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
		fx.volley("A", "lance", "B", {"weapon_id": "lance", "shots": [true], "hits": [{"shield": 0, "hull": 12, "section": "mid"}]})

	var saw_weapon_spec := false
	var saw_transit_spec := false
	var saw_base_spec := false
	var all_zero_size := true
	var parity_ok := true
	for _step in 24:
		fx_old.step(0.03)
		fx_new.step(0.03)
		for pool_idx in 2:
			var p_old: Array = fx_old._lpool if pool_idx == 0 else fx_old._tpool
			var p_new: Array = fx_new._lpool if pool_idx == 0 else fx_new._tpool
			if p_old.size() != p_new.size():
				parity_ok = false
				continue
			for k in p_old.size():
				var lo: OmniLight3D = p_old[k]
				var ln: OmniLight3D = p_new[k]
				if lo.light_size != 0.0 or ln.light_size != 0.0:
					all_zero_size = false
				if lo.visible != ln.visible or not is_equal_approx(lo.light_specular, ln.light_specular) \
						or not is_equal_approx(lo.light_energy, ln.light_energy):
					parity_ok = false
				if ln.visible:
					if pool_idx == 0 and ln.light_specular >= 1.80 and ln.light_specular <= 2.25:
						saw_weapon_spec = true
					elif pool_idx == 0 and is_equal_approx(ln.light_specular, FX.LIGHT_SPEC_BASE):
						saw_base_spec = true
					elif pool_idx == 1 and ln.light_specular >= 1.80 and ln.light_specular <= 2.25:
						saw_transit_spec = true

	_check(all_zero_size, "every weapon and transit OmniLight3D keeps light_size == 0.0 (zero PCSS overhead)")
	_check(saw_weapon_spec, "weapon/blast event lights lift light_specular into 1.8..2.2")
	_check(saw_transit_spec, "transit round/beam lights lift light_specular into 1.8..2.2")
	_check(saw_base_spec, "persistent cavity/wreck light_source preserves base 0.5 specular")
	_check(parity_ok, "VS_LOSSLESS_PERF6=0 vs 1 preserves exact light_specular, visibility, and energy across _lpool and _tpool")
	# Battle lances must NOT spawn AreaLight3D nodes in Pilot A
	_check(fx_new.find_children("*", "AreaLight3D", true, false).is_empty(),
		"battle FX spawns zero AreaLight3D nodes in Pilot A (podium only)")
	await _free_stage(st_old)
	await _free_stage(st_new)

	# 1c. reduce_flashing caps weapon light_specular <= 1.0
	var st_calm := _make_stage(true, "max", "")
	var fxc: FX = st_calm["fx"]
	fxc.light(Vector3.ZERO, fxc.now, 0.5, 7.5, Color(1.0, 0.8, 0.5), 0, 22.0, false, false, 2.2)
	fxc.step(0.05)
	var calm_lit := fxc._lpool.filter(func(l): return (l as OmniLight3D).visible)
	_check(not calm_lit.is_empty() and (calm_lit[0] as OmniLight3D).light_specular <= FX.LIGHT_SPEC_CALM_CAP + 0.001,
		"reduce_flashing caps weapon light_specular at <= 1.0")
	await _free_stage(st_calm)


func _check_beam_hdr_ladder_and_lenses() -> void:
	for kind in [SH.RIB_NEEDLE, SH.RIB_PULSAR, SH.RIB_LANCE, SH.RIB_ION, SH.RIB_NULL_LANCE, 10]:
		var norm := WEAP.beam_hdr_ladder(kind, false)
		var calm := WEAP.beam_hdr_ladder(kind, true)
		_check(float(norm["core"]) >= 8.0 and float(norm["core"]) <= 12.0
			and float(norm["body"]) >= 2.0 and float(norm["body"]) <= 3.0
			and float(norm["halo"]) >= 1.0 and float(norm["halo"]) <= 2.0,
			"beam_hdr_ladder(%d) normal fits AgX ladder (core=%.2f, body=%.2f, halo=%.2f)" % [
				kind, float(norm["core"]), float(norm["body"]), float(norm["halo"])])
		# Quantitative baseline check against main (1.0x): calm output must never exceed main on core, body, or halo.
		_check(float(calm["core"]) > 0.0 and float(calm["core"]) <= 0.92
			and float(calm["body"]) > 0.0 and float(calm["body"]) <= 0.90
			and float(calm["halo"]) > 0.0 and float(calm["halo"]) <= 0.90,
			"beam_hdr_ladder(%d) reduce_flashing stays strictly <= main 1.0x baseline (core=%.2f, body=%.2f, halo=%.2f)" % [
				kind, float(calm["core"]), float(calm["body"]), float(calm["halo"])])

	var st := _make_stage(false, "max", "")
	var fx: FX = st["fx"]
	var tube_code := WEAP._w2_beam_tube_code(fx)
	_compiles("patched W2_BEAM_TUBE", tube_code)
	_check(tube_code == WEAP.w2_beam_tube_shader_code(),
		"live _w2_beam_tube_code matches static w2_beam_tube_shader_code()")
	_check(tube_code.contains("uniform float core_hdr") and tube_code.contains("uniform float body_hdr")
		and tube_code.contains("uniform float halo_hdr")
		and tube_code.contains("mix(14.0, 0.92, fx_calm)")
		and tube_code.contains("mix(3.6, 0.90, fx_calm)")
		and tube_code.contains("mix(2.4, 0.90, fx_calm)"),
		"patched W2_BEAM_TUBE exposes core_hdr/body_hdr/halo_hdr and live <= main fx_calm caps")
	var raw_pow := RegEx.create_from_string("\\bpow\\s*\\(")
	_check(raw_pow.search(tube_code.get_slice("void vertex()", 1)) == null,
		"patched W2_BEAM_TUBE has zero raw pow() calls")

	# Shader bank parity check (Opus B1): live beam material shader must hit build_assets.collect_production_shaders().
	var bank: Dictionary = BUILD_ASSETS.collect_production_shaders()
	var live_mat := WEAP._w2_beam_tube_mat(fx)
	var live_code: String = (live_mat.shader as Shader).code
	var bank_tag: String = str(bank.get(live_code, ""))
	_check(bank_tag == "fx:w2_beam_tube" and not bank.has(SH.W2_BEAM_TUBE),
		"build_assets.collect_production_shaders() banks the exact live fx:w2_beam_tube shader (tag=%s, total=%d)" % [
			bank_tag, bank.size()])

	fx.volley_at(Vector3(-30, 0, 0), "lance", Vector3(30, 0, 0), {"weapon_id": "lance", "faction": "sunward", "shots": [true]})
	fx.step(0.016)
	var beams: Array = fx.dstate.get("w2_beams", [])
	_check(not beams.is_empty(), "lance spawns 3D HDR beam tube")
	if not beams.is_empty():
		var mat := (beams.back()["mi"] as MeshInstance3D).material_override as ShaderMaterial
		_check(float(mat.get_shader_parameter("core_hdr")) >= 8.0 and float(mat.get_shader_parameter("body_hdr")) >= 2.0
			and float(mat.get_shader_parameter("halo_hdr")) >= 1.0,
			"live lance beam tube binds HDR ladder uniforms (core=%.2f, body=%.2f, halo=%.2f)" % [
				float(mat.get_shader_parameter("core_hdr")),
				float(mat.get_shader_parameter("body_hdr")),
				float(mat.get_shader_parameter("halo_hdr"))])
	var pose: Dictionary = fx.dstate["beam_poses"].back()
	var lens_parts: Array = pose["particles"].filter(func(p): return p["role"] == "lens" and float(p["fraction"]) >= 0.0)
	_check(lens_parts.size() == 3 and absf(float((lens_parts[0]["data"] as PackedFloat32Array)[19]) - 0.36) < 0.001,
		"authored lance beam lenses stay at 3 parts with enriched distortion strength 0.36 (zero random lines)")
	await _free_stage(st)

	var st_calm := _make_stage(true, "max", "")
	var fxc: FX = st_calm["fx"]
	fxc.volley_at(Vector3(-30, 0, 0), "lance", Vector3(30, 0, 0), {"weapon_id": "lance", "faction": "sunward", "shots": [true]})
	fxc.step(0.016)
	var cbeams: Array = fxc.dstate.get("w2_beams", [])
	if not cbeams.is_empty():
		var cmat := (cbeams.back()["mi"] as MeshInstance3D).material_override as ShaderMaterial
		_check(float(cmat.get_shader_parameter("core_hdr")) <= 0.92
			and float(cmat.get_shader_parameter("body_hdr")) <= 0.90
			and float(cmat.get_shader_parameter("halo_hdr")) <= 0.90,
			"reduce_flashing clamps live beam tube core/body/halo <= main baseline (%.2f / %.2f / %.2f)" % [
				float(cmat.get_shader_parameter("core_hdr")),
				float(cmat.get_shader_parameter("body_hdr")),
				float(cmat.get_shader_parameter("halo_hdr"))])
	else:
		_check(false, "reduce_flashing lance spawned a 3D beam tube")
	await _free_stage(st_calm)


func _check_combat_ssil() -> void:
	var st := _make_stage(false, "max", "")
	var fx: FX = st["fx"]
	var world: Node3D = st["world"]
	_add_ship(world, fx, "S1", "sunward", Vector3(-30, 0, 0))
	_add_ship(world, fx, "S2", "meridian", Vector3(30, 0, 0))
	_check(not fx.has_combat_ssil() and not fx.has_hot_fracture(), "calm battle has no active combat SSIL source")

	# Negative test (Opus B2): ordinary autocannon / single battery / heavy muzzle lights MUST NOT trigger combat SSIL.
	fx.volley("S1", "battery", "S2", {"weapon_id": "autocannon", "shots": [true], "hits": [{"shield": 0, "hull": 4, "section": "mid"}]})
	fx.volley("S1", "battery", "S2", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 8, "section": "mid"}]})
	var ordinary_triggered := false
	for _i in 45:
		fx.step(1.0 / 30.0)
		if fx.has_heavy_blast() or fx.has_combat_ssil():
			ordinary_triggered = true
	_check(not ordinary_triggered, "ordinary autocannon and single heavy battery volleys never trigger combat SSIL")

	# Direct light threshold check: HULL_LIGHT (7.9) and ordinary muzzle (7.8 / reach 22) do not trigger; FLASH_LIGHT (8.0),
	# blast_shadow deaths, and wide-reach torpedoes (reach >= 26, peak >= 1.5) do trigger.
	fx.light(Vector3.ZERO, fx.now, 0.25, WEAP.HULL_LIGHT, Color(1.0, 0.8, 0.5), 0, 0.0)
	fx.light(Vector3.ZERO, fx.now, 0.25, 7.8, Color(1.0, 0.8, 0.5), 0, 22.0)
	fx.step(0.02)
	_check(not fx.has_heavy_blast() and not fx.has_combat_ssil(),
		"HULL_LIGHT (7.9) and reach-22 muzzle (7.8) stay below combat SSIL blast gate")

	# Active beam triggers combat SSIL while firing, holds briefly, then clears after expiry
	var res := fx.volley_at(Vector3(-30, 0, 0), "lance", Vector3(30, 0, 0), {"weapon_id": "lance", "faction": "sunward", "shots": [true]})
	var fire_t: float = fx.now + float(res["fires"][0])
	fx.now = fire_t + 0.05
	fx.step(0.016)
	_check(fx.has_active_beam() and fx.has_combat_ssil() and fx.has_hot_fracture(),
		"active lance beam triggers combat SSIL (has_active_beam + has_hot_fracture)")
	fx.reduce_flashing = true
	_check(not fx.has_combat_ssil(), "reduce_flashing suppresses transient beam SSIL trigger and hold")
	fx.reduce_flashing = false
	fx.now += 2.5
	fx.step(0.016)
	_check(not fx.has_active_beam() and not fx.has_combat_ssil(), "expired beam releases combat SSIL trigger after hold")

	# Wide-reach torpedo blast (layered peak 1.8, reach 36) triggers combat SSIL and releases cleanly after hold
	fx.light(Vector3.ZERO, fx.now, 0.15, 1.8, Color(1.0, 0.7, 0.3), 0, 36.0, false, false, 2.2)
	fx.step(0.02)
	_check(fx.has_heavy_blast() and fx.has_combat_ssil() and fx.has_hot_fracture(),
		"wide-reach torpedo blast triggers combat SSIL")
	fx.now += 0.25
	fx.step(0.02)
	_check(not fx.has_heavy_blast() and fx.has_combat_ssil(),
		"combat SSIL hold hysteresis prevents flicker right after a heavy blast")
	fx.now += 0.6
	fx.step(0.02)
	_check(not fx.has_combat_ssil(), "expired heavy blast releases combat SSIL after hold window")

	# blast_shadow capital death light and FLASH_LIGHT (>= 8.0) trigger combat SSIL
	fx.light(Vector3.ZERO, fx.now, 0.25, 5.4, Color(1.0, 0.6, 0.2), 0, 30.0, true, true, 2.2)
	fx.step(0.02)
	_check(fx.has_heavy_blast() and fx.has_combat_ssil(), "blast_shadow death light triggers combat SSIL")
	fx.now += 1.0
	fx.step(0.02)
	_check(not fx.has_combat_ssil(), "expired blast_shadow death releases combat SSIL")

	# Hot wreck + reduce_flashing live toggle test (Astra B1): wreck keeps SSIL active but drops to calm intensity/ramp
	var dummy_mat := StandardMaterial3D.new()
	fx.dstate["wrecks"] = [{"cold": false, "mats": [dummy_mat]}]
	fx.reduce_flashing = false
	var env := Environment.new()
	LOOK.apply(env, null, null, {"quality": "max", "cinema": false})
	var fwd := func() -> String: return "forward_plus"
	var w_full := LOOK.step_battle_ssil(env, "max", false, fx.has_hot_fracture(), 0.0, LOOK.SSIL_RAMP_S, fx.reduce_flashing, fwd)
	_check(is_equal_approx(w_full, 1.0) and env.ssil_enabled and is_equal_approx(env.ssil_intensity, LOOK.SSIL_INTENSITY),
		"hot wreck ramps SSIL to full intensity (1.1) when reduce_flashing is off")
	fx.reduce_flashing = true
	_check(fx.has_hot_fracture(), "hot wreck remains an SSIL source when reduce_flashing toggles on")
	var w_toggled := LOOK.step_battle_ssil(env, "max", false, fx.has_hot_fracture(), w_full, 0.016, fx.reduce_flashing, fwd)
	_check(is_equal_approx(w_toggled, 1.0) and env.ssil_enabled and is_equal_approx(env.ssil_intensity, LOOK.SSIL_CALM_INTENSITY),
		"toggling reduce_flashing on with a hot wreck immediately clamps SSIL intensity to 0.55")
	var w_calm := LOOK.step_battle_ssil(env, "max", false, true, 0.0, LOOK.SSIL_CALM_RAMP_S * 0.5, true, fwd)
	_check(is_equal_approx(w_calm, 0.5) and is_equal_approx(env.ssil_intensity, LOOK.SSIL_CALM_INTENSITY * 0.5),
		"step_battle_ssil uses gentler 0.35s ramp and halved 0.55 peak intensity under reduce_flashing")
	var w_high := LOOK.step_battle_ssil(env, "high", false, true, 0.5, 0.1, false, fwd)
	_check(is_equal_approx(w_high, 0.0) and not env.ssil_enabled,
		"step_battle_ssil stays off on High quality")

	# Verify live callers battle.gd and look_bench.gd pass reduce_flashing into LOOK.step_battle_ssil
	var battle_src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var bench_src := FileAccess.get_file_as_string("res://bench/look_bench.gd")
	_check(battle_src.contains("LOOK.step_battle_ssil(env, \"max\", cinema_on, hot_fracture, _ssil_weight, dt, reduce_flashing)"),
		"battle.gd passes live reduce_flashing into LOOK.step_battle_ssil")
	_check(bench_src.contains("LOOK.step_battle_ssil(env, \"max\", cinema_on, hot_fracture, _ssil_weight, dt, calm_ssil)"),
		"look_bench.gd passes live fx.reduce_flashing into LOOK.step_battle_ssil")
	fx.dstate.erase("wrecks")
	await _free_stage(st)


func _check_studio_strip_sky_and_hero_dim() -> void:
	_check(SKY.FLEET_REFLECTIONS.contains("uniform float studio_strip_gain = 1.0;")
		and SKY.FLEET_REFLECTIONS.contains("float st_key_y")
		and SKY.FLEET_REFLECTIONS.contains("float st_rim_y"),
		"world_sky declares cubemap-only studio_strip_gain with warm key strip and cool rim strip")
	_check(SKY.SKY_BODY.contains("uniform float hero_sky_dim = 0.83;")
		and SKY.SKY_BODY.contains("if (!AT_CUBEMAP_PASS && space_gain < 0.999) {\n\t\tcol *= hero_sky_dim;\n\t}"),
		"world_sky applies ~17% battle-only visible hero_sky_dim without touching cubemap, map, or bay")
	_check(SKY.SKY_BODY.contains("COLOR = col * (AT_CUBEMAP_PASS ? 1.0 : visible_gain);"),
		"world_sky preserves #4282 visible_gain contract verbatim")
	var rx := RegEx.create_from_string("smoothstep\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)\\s*,")
	var bad_edges := []
	for mt in rx.search_all(SKY.FLEET_REFLECTIONS):
		if float(mt.get_string(1)) >= float(mt.get_string(2)):
			bad_edges.append(mt.get_string(0))
	_check(bad_edges.is_empty(), "FLEET_REFLECTIONS smoothstep edges are strictly ascending (%s)" % str(bad_edges))
	_compiles("SKY.SKY", SKY.SKY)
	_compiles("SKY.SKY_PREVIEW", SKY.SKY_PREVIEW)
	_compiles("SKY.PANORAMA_SKY", SKY.PANORAMA_SKY)


func _check_podium_area_light() -> void:
	var C := CAMPAIGN.new()
	var err := C.load_tables()
	_check(err.is_empty(), "campaign tables load for Flagship Podium check")
	if not err.is_empty():
		return
	C.fixed_clock = true
	C.seed_rng(4337)
	C.newRun("vex", "sunward")
	var flag: Dictionary = C.flagshipOf()

	# 5a. Shipyard Bay podium (_init_bay + _build_gantry)
	var host := Control.new()
	host.size = Vector2(960, 720)
	root.add_child(host)
	var bay_pod := PODIUM.new()
	bay_pod.size = Vector2(960, 720)
	host.add_child(bay_pod)
	bay_pod._init_bay(C.RUN, "max")
	bay_pod._apply_bay_lighting("sunward")
	var sb := bay_pod.softbox_light()
	_check(sb != null and sb is AreaLight3D, "Shipyard Bay podium creates a Godot 4.7 AreaLight3D studio softbox")
	if sb != null:
		_check(not sb.shadow_enabled and sb.area_normalize_energy
			and sb.area_size.x > 1.0 and sb.area_size.y > 0.5
			and sb.light_specular >= 1.4 and is_zero_approx(sb.light_volumetric_fog_energy),
			"Bay AreaLight3D is shadowless, area_normalize_energy=true, sized, specular-lifted, and fog-free")
		var aim_dir := -sb.transform.basis.z.normalized()
		var to_center := (Vector3.ZERO - sb.position).normalized()
		_check(aim_dir.dot(to_center) > 0.98,
			"Bay AreaLight3D local -Z aims directly toward the flagship (dot=%.4f)" % aim_dir.dot(to_center))
		var sun_col := sb.light_color
		bay_pod._apply_bay_lighting("eclipse")
		_check(not sb.light_color.is_equal_approx(sun_col),
			"Bay AreaLight3D color adapts cleanly to faction bay lighting presets")
		bay_pod._apply_bay_quality("low")
		_check(not sb.visible, "Bay AreaLight3D hides on Low quality")
		bay_pod._apply_bay_quality("max")
		_check(sb.visible, "Bay AreaLight3D restores on Max quality")
	# move_gantry reparenting preserves the live softbox
	var host2 := Control.new()
	host2.size = Vector2(960, 720)
	root.add_child(host2)
	bay_pod.move_gantry(host2)
	_check(bay_pod.softbox_light() != null and is_instance_valid(bay_pod.softbox_light()),
		"move_gantry preserves live AreaLight3D across reparenting")
	var sb_ref := weakref(bay_pod.softbox_light())
	bay_pod.queue_free()
	await process_frame
	await process_frame
	_check(sb_ref.get_ref() == null, "AreaLight3D cleans up cleanly on podium exit")

	# 5b. C37 Flagship Podium (_build)
	var c37 := PODIUM.new()
	c37.size = Vector2(960, 720)
	host2.add_child(c37)
	c37.setup(C, flag, Color(1.0, 0.65, 0.25), true, false)
	await process_frame
	var c37_sb := c37.softbox_light()
	_check(c37_sb != null and not c37_sb.shadow_enabled and c37_sb.area_normalize_energy,
		"C37 Flagship Podium creates shadowless normalized AreaLight3D studio softbox")
	var c37_ref := weakref(c37_sb)
	c37.queue_free()
	host.queue_free()
	host2.queue_free()
	await process_frame
	await process_frame
	_check(c37_ref.get_ref() == null, "C37 AreaLight3D cleans up cleanly on exit")


func _check_steady_ssr_and_zero_rebake_clearcoat() -> void:
	# 6a. Steady Max-quality half-res 32-step SSR (with Cinema Meridian close-focus exception retained per R2)
	var windowed := func() -> String: return "Windows"
	var forward_plus := func() -> String: return "forward_plus"
	var saved_ssr := OS.get_environment("VS_BATTLE_SSR")
	OS.unset_environment("VS_BATTLE_SSR")
	var env := Environment.new()
	LOOK.battle_ssr(env, "max", [{"fac": "glasswrights"}], false, false, windowed, forward_plus)
	_check(env.ssr_enabled and env.ssr_max_steps == 32, "Max SSR enables at 32 steps with live Glasswright hull")
	LOOK.battle_ssr(env, "max", [{"fac": "glasswrights", "dead": true}], false, false, windowed, forward_plus)
	_check(env.ssr_enabled and env.ssr_max_steps == 32,
		"Max SSR stays steady when the last Glasswright hull dies (no mid-battle look flip)")
	LOOK.battle_ssr(env, "max", [{"fac": "eclipse", "fled": true}], false, false, windowed, forward_plus)
	_check(env.ssr_enabled, "Max SSR stays steady when the last Eclipse hull flees")
	LOOK.battle_ssr(env, "max", [{"fac": "meridian"}], true, false, windowed, forward_plus)
	_check(not env.ssr_enabled, "Cinema overview keeps Meridian-only SSR off")
	LOOK.battle_ssr(env, "max", [{"fac": "meridian"}], true, true, windowed, forward_plus)
	_check(env.ssr_enabled, "Cinema close-focus retains Meridian SSR exception")
	LOOK.battle_ssr(env, "high", [{"fac": "eclipse"}], false, false, windowed, forward_plus)
	_check(not env.ssr_enabled, "High quality keeps SSR off")
	if saved_ssr.is_empty():
		OS.unset_environment("VS_BATTLE_SSR")
	else:
		OS.set_environment("VS_BATTLE_SSR", saved_ssr)

	# 6b. Zero-rebake clearcoat invariance (R2): V2["pbr"] stays bit-identical to main so ZERO Export 5 baked hulls go stale;
	# mask-driven selective clearcoat is deferred to Visual Pilot B.
	var pbr: Dictionary = LOOK.V2["pbr"]
	_check(is_equal_approx(float((pbr["ithar"] as Dictionary)["coat"]), 0.08)
		and is_equal_approx(float((pbr["ithar"] as Dictionary)["coat_rough"]), 0.42)
		and is_equal_approx(float((pbr["deathless"] as Dictionary)["coat"]), 0.25)
		and is_equal_approx(float((pbr["deathless"] as Dictionary)["coat_rough"]), 0.2)
		and not (pbr["hegemony"] as Dictionary).has("enamel_coat"),
		"LOOK.V2[pbr] stays identical to main so zero offline-baked Export 5 hulls go stale")

	var make_mat := func(nm: String, rough: float, extras: Dictionary) -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.resource_name = nm
		m.roughness = rough
		m.set_meta("extras", extras)
		return m

	var ec_zero := LOOK.hull(make_mat.call("ec_e15", 0.40, {"authored_look": 1, "coat": 0.0}), "eclipse", true) as BaseMaterial3D
	_check(not ec_zero.clearcoat_enabled and is_equal_approx(ec_zero.roughness, 0.40),
		"Eclipse explicit glTF coat == 0 override disables clearcoat while keeping authored roughness")

	for row in [["sunward", "sun_matte_armor", 0.78], ["hullbreakers", "hb_rust_plate", 0.84], ["meridian", "mer_hull_plate", 0.48], ["chorus", "cho_satin_shell", 0.56]]:
		var m := LOOK.hull(make_mat.call(row[1], float(row[2]), {"authored_look": 1}), row[0], true) as BaseMaterial3D
		_check(not m.clearcoat_enabled and is_equal_approx(m.roughness, float(row[2])),
			"%s keeps clearcoat OFF and authored roughness %.2f unchanged" % [row[0], float(row[2])])


func _check_zero_late_shaders() -> void:
	var st := _make_stage(false, "max", "")
	var fx: FX = st["fx"]
	var cam: Camera3D = st["cam"]
	var world: Node3D = st["world"]
	_add_ship(world, fx, "W1", "sunward", Vector3(-28, 0, 0))
	_add_ship(world, fx, "W2", "eclipse", Vector3(28, 0, 0))
	await fx.warmup(cam, 0)
	fx.volley("W1", "lance", "W2", {"weapon_id": "lance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W1", "battery", "W2", {"weapon_id": "hbattery", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W2", "lance", "W1", {"weapon_id": "nlance", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	fx.volley("W2", "lance", "W1", {"weapon_id": "doom", "shots": [true], "hits": [{"shield": 0, "hull": 10, "section": "mid"}]})
	for _i in 35:
		fx.step(1.0 / 30.0)
	_check(fx.late_shader_count() == 0, "zero late shaders after Pilot A warmup and live beam/weapon volleys (got %d: %s)" % [
		fx.late_shader_count(), str(fx.late_shader_names())])
	await _free_stage(st)


func _run() -> void:
	OS.add_logger(_log)
	await _check_weapon_light_specular_and_perf6()
	await _check_beam_hdr_ladder_and_lenses()
	await _check_combat_ssil()
	_check_studio_strip_sky_and_hero_dim()
	await _check_podium_area_light()
	_check_steady_ssr_and_zero_rebake_clearcoat()
	await _check_zero_late_shaders()
	FX.drain_retired()
	FX.clear_static()
	PODIUM.clear_static()
	STATIC_CACHES.clear_all()
	OS.remove_logger(_log)
	_check(_log.errors.is_empty(), "zero Godot runtime or shader errors during Visual Pilot A check (got %d: %s)" % [
		_log.errors.size(), str(_log.errors)])
	print("VISUAL_PILOT_A_4337 failures=%d" % failures)
	quit(1 if failures else 0)
