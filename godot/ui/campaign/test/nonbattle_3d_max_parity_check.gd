extends SceneTree
# Issue 5009 (STAGE2-NONBATTLE-3D): verify Max vs Low quality parity across Fleet Portraits,
# Flagship Podium, Shipyard Bay, Title Screen 3D backdrop, and Campaign Map3D with zero script/shader errors.
# Run: godot --headless --path godot --script res://ui/campaign/test/nonbattle_3d_max_parity_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FLEET := preload("res://ui/campaign/fleet_portrait.gd")
const PODIUM := preload("res://ui/campaign/flagship_podium.gd")
const WORLD := preload("res://world/world.gd")
const BAKER := preload("res://world/world_bake.gd")
const MAIN := preload("res://main/main.gd")
const MAP3D := preload("res://ui/campaign/map3d.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const CAMPAIGN_UI := preload("res://ui/campaign/campaign_ui.gd")
const SHIP := preload("res://render/ship_view.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const UI_SCALE := preload("res://ui/ui_scale.gd")

const HULL_FIXTURE := "res://ui/campaign/test/fixtures/nonbattle_parity_hull.tscn"
const SHOWCASE_FAC := "hullbreakers"
const SHOWCASE_SEED := 5009


class SettingsHost extends Node:
	var settings := {}


class MockCampaign extends RefCounted:
	var HULLS := {"lead": {"cls": "Cruiser", "cp": 4}}
	func factionOfTpl(_tpl) -> String: return "meridian"


class StubTitle extends CanvasLayer:
	var revealed := 0
	var covered := 0
	func reveal_showcase() -> void: revealed += 1
	func cover_showcase() -> void: covered += 1


class MockCampaignHost extends Node:
	var ui: Node
	var C
	var ai_name := "standard"
	func ai_level() -> String: return ai_name


class MockPauseMenu extends CanvasLayer:
	signal closed
	func close() -> void:
		if is_queued_for_deletion(): return
		visible = false
		queue_free()
		closed.emit()


class MockPodiumHold extends RefCounted:
	var podium: Control
	func _init(p: Control) -> void: podium = p


class TestMain extends MAIN:
	var allow_showcase := false
	var rebuilds := 0
	var max_prefetch_pending := 0
	func _ready() -> void: pass
	func _showcase_wanted() -> bool:
		return allow_showcase and str(settings.get("quality", "max")) != "low"
	func _arm_rebuild(_gen: int) -> void:
		rebuilds += 1
	func _showcase_in_flight(pending: Array[String]) -> int:
		max_prefetch_pending = maxi(max_prefetch_pending, pending.size())
		return super._showcase_in_flight(pending)
	func _instantiate_battle(backdrop := false) -> Node:
		var sc := super._instantiate_battle(backdrop)
		if sc != null and backdrop:
			var facs := showcase_factions()
			_showcase_i = facs.find(SHOWCASE_FAC) + facs.size() - 1
			seed(SHOWCASE_SEED)
			sc.args["seed"] = SHOWCASE_SEED
		return sc


class ErrSpy extends Logger:
	var errors: Array[String] = []
	var _lock := Mutex.new()
	func _log_error(fn: String, file: String, line: int, code: String, why: String, _notify: bool,
			kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == Logger.ERROR_TYPE_SCRIPT or kind == Logger.ERROR_TYPE_SHADER:
			_lock.lock()
			errors.append("%s (%s:%d) %s" % [why if why != "" else code, file.get_file(), line, fn])
			_lock.unlock()
	func _log_message(_message: String, _error: bool) -> void:
		pass


var failures := 0
var _spy := ErrSpy.new()
var _compat := false
var _hull_fixture: PackedScene
var _had_world_preview := false
var _saved_world_preview := ""


static func _param_b(m: ShaderMaterial, k: String) -> bool:
	if m == null:
		return false
	var v: Variant = m.get_shader_parameter(k)
	return v != null and bool(v)


static func _param_i(m: ShaderMaterial, k: String, def_v := -1) -> int:
	if m == null:
		return def_v
	var v: Variant = m.get_shader_parameter(k)
	return def_v if v == null else int(v)


static func _param_f(m: ShaderMaterial, k: String, def_v := -1.0) -> float:
	if m == null:
		return def_v
	var v: Variant = m.get_shader_parameter(k)
	return def_v if v == null else float(v)


func _init() -> void:
	GUARD.arm(self, "nonbattle_3d_max_parity_check", 120.0)
	_had_world_preview = OS.has_environment("VS_WORLD_PREVIEW")
	_saved_world_preview = OS.get_environment("VS_WORLD_PREVIEW")
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_compat = RenderingServer.get_current_rendering_method() == "gl_compatibility"
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: " + msg)
	else:
		failures += 1
		printerr("  FAIL: " + msg)


func _install_hull_fixture() -> Dictionary:
	var saved: Dictionary = SHIP.manifest().duplicate(true)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.2, 0.3, 0.4)
	var model := MeshInstance3D.new()
	model.mesh = mesh
	var fixture := PackedScene.new()
	fixture.pack(model)
	model.free()
	fixture.take_over_path(HULL_FIXTURE)
	_hull_fixture = fixture
	SHIP._manifest = {"ships": {"lead": {"res": HULL_FIXTURE}}}
	return saved


func _check_fleet_portraits(settings_host: SettingsHost) -> void:
	var c := MockCampaign.new()
	var host := Control.new()
	root.add_child(host)
	var ship := {"uid": "lead", "tpl": "lead"}
	var tiers: Array = [
		["max", Viewport.MSAA_4X],
		["high", Viewport.MSAA_4X],
		["medium", Viewport.MSAA_2X],
		["low", Viewport.MSAA_DISABLED],
	]
	for row in tiers:
		var q := str(row[0])
		var want_msaa: int = Viewport.MSAA_DISABLED if _compat else int(row[1])
		settings_host.settings["quality"] = q
		var art: Dictionary = FLEET.make(host, c, ship, Vector2i(320, 180), true)
		var vp: SubViewport = art.get("viewport") as SubViewport
		_check(bool(art.get("installed", false)) and vp != null and vp.msaa_3d == want_msaa,
			"fleet portrait %s uses expected MSAA (%d == %d)" % [q, vp.msaa_3d if vp != null else -1, want_msaa])
		if vp != null:
			vp.free()
	# Off-tree parent still reads /root/Main via Engine.get_main_loop().
	var off := Node.new()
	settings_host.settings["quality"] = "max"
	var off_max: Dictionary = FLEET.make(off, c, ship, Vector2i(240, 120), true)
	var vp_max: SubViewport = off_max.get("viewport") as SubViewport
	var want_max: int = Viewport.MSAA_DISABLED if _compat else Viewport.MSAA_4X
	settings_host.settings["quality"] = "low"
	var off_low: Dictionary = FLEET.make(off, c, ship, Vector2i(240, 120), true)
	var vp_low: SubViewport = off_low.get("viewport") as SubViewport
	_check(vp_max != null and vp_max.msaa_3d == want_max and vp_low != null and vp_low.msaa_3d == Viewport.MSAA_DISABLED,
		"off-tree fleet portrait honors Max (4x) and Low (0x) MSAA")
	# Blocker 3: MSAA-aware fleet portrait cache keys prevent Low 0x snapshots from poisoning Max 4x reads.
	var k_low := FLEET.fleet_cache_key("lead", "lead", Vector2i(320, 180), Viewport.MSAA_DISABLED)
	var k_med := FLEET.fleet_cache_key("lead", "lead", Vector2i(320, 180), Viewport.MSAA_2X)
	var k_hi := FLEET.fleet_cache_key("lead", "lead", Vector2i(320, 180), Viewport.MSAA_4X)
	var k_base := FLEET.cache_key("fleet", "lead", "lead", Vector2i(320, 180))
	_check(k_low != k_med and k_med != k_hi and k_low != k_hi and k_hi == k_base,
		"fleet portrait cache keys separate 0x/2x/4x MSAA while keeping 4x compatible with default cache_key")
	FLEET.clear_static()
	var low_tex := ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	FLEET.put_cached(k_low, low_tex)
	settings_host.settings["quality"] = "low"
	var hit_low: Dictionary = FLEET.make(host, c, ship, Vector2i(320, 180), false)
	settings_host.settings["quality"] = "max"
	var miss_max: Dictionary = FLEET.make(host, c, ship, Vector2i(320, 180), false)
	var vp_miss: SubViewport = miss_max.get("viewport") as SubViewport
	_check(bool(hit_low.get("cached", false)) and hit_low.get("texture") == low_tex
		and (true if _compat else (not bool(miss_max.get("cached", false)) and miss_max.get("texture") != low_tex and vp_miss != null and vp_miss.msaa_3d == Viewport.MSAA_4X)),
		"switching from Low to Max never reuses a cached 0x MSAA fleet portrait")
	if vp_miss != null:
		vp_miss.free()
	off.free()
	host.free()
	FLEET.clear_static()


func _check_flagship_podium(settings_host: SettingsHost) -> void:
	var c := MockCampaign.new()
	var ship := {"uid": "lead", "tpl": "lead"}
	var build_podium := func(q: String, calm: bool) -> PODIUM:
		settings_host.settings["quality"] = q
		settings_host.settings["reduce_flashing"] = calm
		var p := PODIUM.new()
		p.size = Vector2(1920, 1080)
		root.add_child(p)
		p.setup(c, ship, Color.ORANGE, true, false)
		return p

	var p_max: PODIUM = build_podium.call("max", false)
	var k_max: DirectionalLight3D = p_max._vp.find_child("ThreeQuarterKey", true, false) as DirectionalLight3D
	var sb_max: AreaLight3D = p_max.softbox_light()
	var want_max_rad: int = Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512
	_check(p_max._env != null and p_max._env.sky != null and p_max._env.sky.radiance_size == want_max_rad
		and p_max._env.glow_enabled == (not _compat)
		and k_max != null and k_max.shadow_enabled == (not _compat)
		and p_max._vp.msaa_3d == (Viewport.MSAA_DISABLED if _compat else Viewport.MSAA_4X)
		and sb_max != null and sb_max.visible == (not _compat) and not sb_max.shadow_enabled,
		"C37 Flagship Podium Max enables glow, directional shadows, 4x MSAA, softbox and 512 sky radiance")
	var normal_glow_i := float(p_max._env.glow_intensity)
	var normal_glow_t := float(p_max._env.glow_hdr_threshold)

	# Resolution-aware C37 sky pixel size at 4K (not hardcoded to 1080p).
	p_max.size = Vector2(3840, 2160)
	p_max._vp.size = Vector2i(3840, 2160)
	p_max._fit_camera()
	var p_smat: ShaderMaterial = p_max._env.sky.sky_material as ShaderMaterial
	var expect_4k_px := deg_to_rad(p_max._camera.fov) / 2160.0
	_check(p_max.installed and p_smat != null and is_equal_approx(_param_f(p_smat, "px"), expect_4k_px),
		"C37 Flagship Podium sky px tracks 4K viewport height instead of 1080p")

	var p_calm: PODIUM = build_podium.call("max", true)
	_check(p_calm._env.glow_enabled == (not _compat)
		and (true if _compat else (p_calm._env.glow_intensity < normal_glow_i and p_calm._env.glow_hdr_threshold > normal_glow_t)),
		"C37 Flagship Podium Reduce Flashing softens glow intensity and raises threshold cleanly")

	var p_hi: PODIUM = build_podium.call("high", false)
	var k_hi: DirectionalLight3D = p_hi._vp.find_child("ThreeQuarterKey", true, false) as DirectionalLight3D
	var want_hi_rad: int = Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256
	_check(p_hi._env.sky.radiance_size == want_hi_rad and p_hi._env.glow_enabled == (not _compat)
		and k_hi != null and k_hi.shadow_enabled == (not _compat),
		"C37 Flagship Podium High keeps glow, directional shadows and 256 sky radiance")

	var p_low: PODIUM = build_podium.call("low", false)
	var k_low: DirectionalLight3D = p_low._vp.find_child("ThreeQuarterKey", true, false) as DirectionalLight3D
	var sb_low: AreaLight3D = p_low.softbox_light()
	_check(p_low._env.sky.radiance_size == Sky.RADIANCE_SIZE_128 and not p_low._env.glow_enabled
		and k_low != null and not k_low.shadow_enabled
		and p_low._vp.msaa_3d == Viewport.MSAA_DISABLED and sb_low != null and not sb_low.visible,
		"C37 Flagship Podium Low disables glow, shadows, MSAA, softbox and drops sky radiance to 128")

	for node: Node in [p_max, p_calm, p_hi, p_low]:
		node.free()
	settings_host.settings["reduce_flashing"] = false


func _spot_shadows(bay: PODIUM) -> Array[bool]:
	var out: Array[bool] = []
	for idx in 4:
		var lamp := bay._bay_root.get_node_or_null("BaySpot_%d" % idx) as SpotLight3D
		out.append(lamp != null and lamp.shadow_enabled)
	return out


func _check_shipyard_bay() -> void:
	var run := {"sector": 1, "map": {"fac": "sunward", "biome": {"rock": "stone", "planet": 4}, "cols": []}}
	var bay := PODIUM.new()
	bay.size = Vector2(960, 720)
	root.add_child(bay)
	bay._init_bay(run, "max")
	bay._bounds = AABB(Vector3(-2.6, -0.8, -1.2), Vector3(5.2, 1.6, 2.4))
	bay._build_gantry(bay._bay_world)
	var sky0: Sky = bay._env.sky
	var smat: ShaderMaterial = sky0.sky_material as ShaderMaterial if sky0 != null else null
	var want_max_rad: int = Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512
	var spots_max := _spot_shadows(bay)
	_check(sky0 != null and sky0.radiance_size == want_max_rad
		and bay._vp.msaa_3d == (Viewport.MSAA_DISABLED if _compat else Viewport.MSAA_4X)
		and bay._vp.positional_shadow_atlas_size == (0 if _compat else 4096)
		and spots_max.all(func(on: bool) -> bool: return on == (not _compat))
		and smat != null and _param_i(smat, "gas_detail_octs") == (1 if _compat else 2)
		and not _param_b(smat, "studio_enabled"),
		"Shipyard Bay Max uses 512 sky radiance, 4096 shadow atlas, spotlight shadows and 2-octave gas detail")

	# Blocker 1: BaySpot_0..3 shadow_caster_mask keeps layer 1 (docked ship) and excludes every bay kit mesh across all kits.
	var kit_occluders := 0
	var kit_parts_checked := 0
	var mask_ok := true
	for fac: String in ["sunward", "chorus", "eclipse", "glasswrights"]:
		bay.set_bay_faction(fac)
		bay._build_gantry(bay._bay_world)
		var bay_node := bay._bay_root.get_node_or_null("ShipyardBay") as Node3D
		var spot_mask := 0
		for idx in 4:
			var lamp := bay._bay_root.get_node_or_null("BaySpot_%d" % idx) as SpotLight3D
			if lamp == null or lamp.shadow_caster_mask != 1:
				mask_ok = false
			else:
				spot_mask |= lamp.shadow_caster_mask
		if bay_node != null:
			for child in bay_node.find_children("*", "VisualInstance3D", true, false):
				var vi := child as VisualInstance3D
				if vi == null: continue
				kit_parts_checked += 1
				if (vi.layers & spot_mask) != 0:
					kit_occluders += 1
	_check(mask_ok and kit_parts_checked > 0 and kit_occluders == 0,
		"BaySpot_0..3 shadow_caster_mask includes layer-1 ships and excludes all bay kit parts (checked=%d occluders=%d)" % [kit_parts_checked, kit_occluders])

	bay._apply_bay_quality("high")
	var spots_hi := _spot_shadows(bay)
	_check(bay._env.sky == sky0 and sky0.radiance_size == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256)
		and bay._vp.positional_shadow_atlas_size == (0 if _compat else 2048)
		and spots_hi.all(func(on: bool) -> bool: return not on)
		and _param_i(smat, "gas_detail_octs") == 1,
		"Shipyard Bay High keeps same Sky instance, 256 radiance, 2048 atlas and disables spotlight shadows")

	bay._apply_bay_quality("low")
	var spots_low := _spot_shadows(bay)
	_check(bay._env.sky == sky0 and sky0.radiance_size == Sky.RADIANCE_SIZE_128
		and bay._vp.msaa_3d == Viewport.MSAA_DISABLED and bay._vp.positional_shadow_atlas_size == 0
		and spots_low.all(func(on: bool) -> bool: return not on)
		and is_zero_approx(_param_f(smat, "gas_detail_k")),
		"Shipyard Bay Low keeps same Sky instance, 128 radiance, 0x MSAA and disables shadows and gas detail")
	bay.queue_free()

	# Legacy 4-argument build_bay_sky caller preserves default High 256 radiance (cinema_wave_a_4125_check contract).
	var w_leg := WORLD.new()
	root.add_child(w_leg)
	var e_leg := Environment.new()
	w_leg.build_bay_sky(e_leg, run, Vector3(0.2, 0.1, -0.9).normalized(), 1080.0)
	_check(e_leg.sky != null and e_leg.sky.radiance_size == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256),
		"4-argument build_bay_sky preserves default 256 sky radiance")
	w_leg.queue_free()
	await process_frame

	# R2 Blocker 3 (Codex #2): Shipyard Bay opened on Low and switched live to Max upgrades full sky state to match a fresh Max bay.
	var bay_from_low := PODIUM.new()
	bay_from_low.size = Vector2(960, 720)
	root.add_child(bay_from_low)
	bay_from_low._init_bay(run, "low")
	if bay_from_low._bay_world != null:
		await bay_from_low._bay_world.wait_ready()
	var sky_low: Sky = bay_from_low._env.sky
	var smat_low: ShaderMaterial = sky_low.sky_material as ShaderMaterial if sky_low != null else null
	var disc_low: Variant = smat_low.get_shader_parameter("hs_disc_tex") if smat_low != null else null
	var gal_low: Variant = smat_low.get_shader_parameter("gal_tex") if smat_low != null else null
	var low_bake_key := str(bay_from_low._bay_world.sky_bake_key)
	bay_from_low._apply_bay_quality("max")
	if bay_from_low._bay_world != null:
		await bay_from_low._bay_world.wait_ready()

	var bay_fresh := PODIUM.new()
	bay_fresh.size = Vector2(960, 720)
	root.add_child(bay_fresh)
	bay_fresh._init_bay(run, "max")
	if bay_fresh._bay_world != null:
		await bay_fresh._bay_world.wait_ready()

	var smat_up: ShaderMaterial = bay_from_low._env.sky.sky_material as ShaderMaterial if bay_from_low._env.sky != null else null
	var smat_fr: ShaderMaterial = bay_fresh._env.sky.sky_material as ShaderMaterial if bay_fresh._env.sky != null else null
	var disc_up: Variant = smat_up.get_shader_parameter("hs_disc_tex") if smat_up != null else null
	var disc_fr: Variant = smat_fr.get_shader_parameter("hs_disc_tex") if smat_fr != null else null
	var gal_up: Variant = smat_up.get_shader_parameter("gal_tex") if smat_up != null else null
	var gal_fr: Variant = smat_fr.get_shader_parameter("gal_tex") if smat_fr != null else null
	var up_bake_key := str(bay_from_low._bay_world.sky_bake_key)
	var fr_bake_key := str(bay_fresh._bay_world.sky_bake_key)
	var up_rad: int = bay_from_low._env.sky.radiance_size if bay_from_low._env.sky != null else -1
	var fr_rad: int = bay_fresh._env.sky.radiance_size if bay_fresh._env.sky != null else -1
	_check(bay_from_low._env.sky == sky_low
		and up_rad == fr_rad
		and _param_i(smat_up, "hs_quality") == _param_i(smat_fr, "hs_quality")
		and (_compat or (disc_low == null and disc_up != null and disc_up == disc_fr))
		and gal_up != null and gal_up == gal_fr and (_compat or gal_up != gal_low)
		and is_equal_approx(_param_f(smat_up, "hs_spin_speed"), _param_f(smat_fr, "hs_spin_speed"))
		and is_equal_approx(_param_f(smat_up, "gas_detail_k"), _param_f(smat_fr, "gas_detail_k"))
		and _param_i(smat_up, "gas_detail_octs") == _param_i(smat_fr, "gas_detail_octs")
		and up_bake_key == fr_bake_key and (_compat or up_bake_key != low_bake_key),
		"Shipyard Bay opened on Low and switched live to Max matches fresh Max bay sky (rad=%d==%d disc=%s gal=%s spin=%.3f==%.3f bake=%s)" % [
			up_rad, fr_rad, str(disc_up != null and disc_up == disc_fr), str(gal_up == gal_fr),
			_param_f(smat_up, "hs_spin_speed"), _param_f(smat_fr, "hs_spin_speed"), str(up_bake_key == fr_bake_key)])
	bay_from_low.queue_free()
	bay_fresh.queue_free()
	await process_frame


func _check_title_backdrop() -> void:
	# Direct world.build title_backdrop Max vs High sky parity + preserved half-size planet map.
	var hw := func(q: int, r: int) -> Vector3: return Vector3(q * 17.32, 0.0, r * 15.0)
	var vb := {"map": {}, "terrain": {}, "units": [], "round": 1}
	var base_opts := {"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "hex_world": hw,
		"title_backdrop": true, "seed": 5009, "sky_preview": {"stage": 1, "reduce_motion": false, "reduce_flashing": false}}
	var w_max := WORLD.new()
	w_max.slice_yield = false
	root.add_child(w_max)
	var env_max := Environment.new()
	var opts_max := base_opts.duplicate(true)
	opts_max["environment"] = env_max
	opts_max["quality"] = "max"
	w_max.build(vb, opts_max)
	var w_hi := WORLD.new()
	w_hi.slice_yield = false
	root.add_child(w_hi)
	var env_hi := Environment.new()
	var opts_hi := base_opts.duplicate(true)
	opts_hi["environment"] = env_hi
	opts_hi["quality"] = "high"
	w_hi.build(vb, opts_hi)
	OS.unset_environment("VS_WORLD_PREVIEW")
	var planet_sz: Vector2i = w_max._planet_size()
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	var max_rad: int = env_max.sky.radiance_size if env_max.sky != null else -1
	var max_studio := _param_b(w_max._sky_mat, "studio_enabled")
	var max_octs := _param_i(w_max._sky_mat, "gas_detail_octs")
	_check(env_max.sky != null and max_rad == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512)
		and max_studio == (not _compat)
		and max_octs == (1 if _compat else 2)
		and planet_sz * 2 == BAKER.PLANET_SIZE,
		"Title world.build Max uses 512 sky radiance, studio reflections and 2-octave gas detail while keeping planet map size contract (rad=%d studio=%s octs=%d planet=%s)" % [max_rad, str(max_studio), max_octs, str(planet_sz)])
	var hi_rad: int = env_hi.sky.radiance_size if env_hi.sky != null else -1
	var hi_studio := _param_b(w_hi._sky_mat, "studio_enabled")
	var hi_octs := _param_i(w_hi._sky_mat, "gas_detail_octs")
	_check(env_hi.sky != null and hi_rad == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256)
		and not hi_studio
		and hi_octs == 1,
		"Title world.build High preserves 256 sky radiance and non-studio High path (rad=%d studio=%s octs=%d)" % [hi_rad, str(hi_studio), hi_octs])
	w_max.queue_free()
	w_hi.queue_free()
	await process_frame

	# Max title prefetch includes uncached kit files so battle.gd keeps full ship textures instead of 1024px downscales.
	var kit_tmp := "user://nonbattle_5009_kit_%d.tscn" % OS.get_process_id()
	var km := MeshInstance3D.new()
	km.mesh = BoxMesh.new()
	var kpack := PackedScene.new()
	kpack.pack(km)
	km.free()
	ResourceSaver.save(kpack, kit_tmp)
	kpack = null
	var prev_man: Dictionary = SHIP._manifest
	SHIP._manifest = {"ships": {"kit_lead": {"res": kit_tmp}}}
	var kit_view := {"units": [{"id": "u0", "fac": "sunward", "cls": "Cruiser", "code": "kit_lead"}]}
	var hi_paths := MAIN._showcase_non_kit_paths(kit_view, false)
	var max_paths := MAIN._showcase_non_kit_paths(kit_view, true)
	_check(not hi_paths.has(kit_tmp) and max_paths.has(kit_tmp),
		"Title showcase prefetch excludes uncached kit on High (1024px path) and caches full-res kit on Max")
	SHIP._manifest = prev_man
	DirAccess.remove_absolute(ProjectSettings.globalize_path(kit_tmp))

	# Staged TestMain showcase under Max restores Max quality, SSAO, 512 radiance and handles restart_showcase transitions.
	var tm := TestMain.new()
	root.add_child(tm)
	tm.title = StubTitle.new()
	tm.add_child(tm.title)
	tm.allow_showcase = true
	tm.settings["quality"] = "max"
	await tm._start_showcase()
	var sc = tm.showcase
	_check(sc != null and is_instance_valid(sc) and bool(sc.showcase_ready)
		and str(sc.args.get("quality", "")) == ("low" if _compat else "max")
		and sc.env != null and sc.env.ssao_enabled == (not _compat)
		and sc.world != null and sc.world.quality == ("low" if _compat else "max")
		and sc.env.sky != null and sc.env.sky.radiance_size == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512),
		"TestMain staged Max title backdrop runs at Max quality, SSAO and 512 sky radiance")
	var rb0 := tm.rebuilds
	tm.restart_showcase()
	_check(tm.rebuilds == rb0 and tm.showcase == sc,
		"restart_showcase keeps active Max backdrop when quality stays Max")
	tm.settings["quality"] = "high"
	tm.restart_showcase()
	_check(tm.rebuilds == rb0 + 1 and tm.showcase == null,
		"restart_showcase rebuilds backdrop when switching from Max to High")
	tm.settings["quality"] = "low"
	tm.restart_showcase()
	_check(tm.rebuilds == rb0 + 1 and tm.showcase == null,
		"restart_showcase tears down backdrop cleanly on Low without arming rebuild")

	# Blocker 4: _prefetch_showcase_resources respects ShipView.prefetch_cap() and cleans up on cancel.
	var prev_cap: int = SHIP._prefetch_cap_override
	SHIP._prefetch_cap_override = 1
	var pf0 := "user://nonbattle_5009_pf0_%d.tres" % OS.get_process_id()
	var pf1 := "user://nonbattle_5009_pf1_%d.tres" % OS.get_process_id()
	var pf2 := "user://nonbattle_5009_pf2_%d.tres" % OS.get_process_id()
	ResourceSaver.save(Resource.new(), pf0)
	ResourceSaver.save(Resource.new(), pf1)
	ResourceSaver.save(Resource.new(), pf2)
	tm.settings["quality"] = "max"
	tm.max_prefetch_pending = 0
	var pf_paths: Array[String] = [pf0, pf1, pf2]
	var pf_ok := await tm._prefetch_showcase_resources(pf_paths, tm._showcase_gen, tm.title.get_instance_id())
	_check(pf_ok and tm._showcase_prefetch_cap() == 1 and tm.max_prefetch_pending == 1
		and tm._showcase_prefetches.is_empty() and SHIP.prefetch_in_flight_count() == 0,
		"showcase prefetch paces threaded loads within ShipView.prefetch_cap() (cap=%d max_pending=%d)" % [tm._showcase_prefetch_cap(), tm.max_prefetch_pending])
	# Early cancel mid-queue leaves zero active or leaked retired prefetches.
	tm._showcase_kept.clear()
	var stale_gen := tm._showcase_gen - 1
	var cancel_ok := not await tm._prefetch_showcase_resources(pf_paths, stale_gen, tm.title.get_instance_id())
	_check(cancel_ok and tm._showcase_prefetches.is_empty() and tm.retired_prefetch_count() == 0,
		"cancelled showcase prefetch aborts queued loads cleanly with zero leaked prefetches")
	SHIP._prefetch_cap_override = prev_cap
	DirAccess.remove_absolute(ProjectSettings.globalize_path(pf0))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(pf1))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(pf2))

	tm._clear()
	tm.queue_free()
	await process_frame
	await process_frame


func _wait_map(chart: MAP3D) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while (chart.loading or chart._building or chart.sector_world == null) and Time.get_ticks_msec() < deadline:
		await process_frame
	if chart.sector_world != null and chart.sector_world.has_method("wait_ready"):
		await chart.sector_world.wait_ready()
	await process_frame
	return not chart.loading and not chart._building and chart.sector_world != null


func _check_map3d(settings_host: SettingsHost) -> void:
	var c := CAMPAIGN.new()
	var err := c.load_tables()
	_check(err.is_empty(), "campaign tables load for Map3D parity check")
	if not err.is_empty():
		return
	c.fixed_clock = true
	c.seed_rng(5009)
	c.newRun("vex", "sunward")
	c.RUN["map"]["region"] = "frontier"

	var saved_root_size: Vector2i = root.size
	root.size = Vector2i(1920, 1080)
	settings_host.settings["quality"] = "high"
	var ui := CAMPAIGN_UI.new()
	root.add_child(ui)
	ui.map_quality = "high"
	ui.bind(c)
	if ui.teaching != null: ui.teaching.disabled = true
	var chart: MAP3D = ui.map3d
	chart.set_quality("high")
	await process_frame
	chart.sync()
	var ok_hi := await _wait_map(chart)
	var smat_hi: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
	_check(ok_hi and chart._effective_quality() == ("low" if _compat else "high")
		and chart.env.sky.radiance_size == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256)
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled
		and smat_hi != null and _param_i(smat_hi, "gas_detail_octs") == 1,
		"Map3D High preserves 256 radiance, no SSAO, no mini key shadow and 1-octave gas detail")

	# Explicit set_quality("max") stays Max even when ui.map_quality is "high".
	chart.set_quality("max")
	await process_frame
	chart.sync()
	var ok_max := await _wait_map(chart)
	var smat_max: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
	_check(ok_max and chart._effective_quality() == ("low" if _compat else "max")
		and chart.env.sky.radiance_size == (Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512)
		and chart.env.ssao_enabled == (not _compat)
		and chart._mini_key.shadow_enabled == (not _compat)
		and chart.vp.msaa_3d == (Viewport.MSAA_2X if _compat else Viewport.MSAA_4X)
		and chart.vp.positional_shadow_atlas_size == (0 if _compat else 4096)
		and smat_max != null and _param_i(smat_max, "gas_detail_octs") == (1 if _compat else 2),
		"Map3D Max enables 512 radiance, SSAO, directional mini key shadows, 4x MSAA, 4096 shadow atlas and 2-octave gas detail")

	# Blocker 2: Max Map3D directional_shadow_max_distance covers the farthest fitted and zoomed-out stop across sectors 1..3.
	var shadow_cover_ok := true
	var worst_stop_dist := 0.0
	var worst_shadow_dist := INF
	for sec in [1, 2, 3]:
		c.RUN["sector"] = sec
		c.mapScreen()
		chart.set_quality("max")
		await process_frame
		chart.sync()
		var ok_sec := await _wait_map(chart)
		chart._fit(chart._free_rect())
		var cam_pos: Vector3 = chart.cam.global_position
		var zoom_cam: Vector3 = chart._fit_target + MAP3D.CAM_DIR * (chart._fit_dist * MAP3D.ZOOM_MAX)
		var sec_far := 0.0
		for nid in chart._nodes:
			var sp: Vector3 = chart._nodes[nid]["pos"]
			sec_far = maxf(sec_far, maxf(cam_pos.distance_to(sp), zoom_cam.distance_to(sp)))
		worst_stop_dist = maxf(worst_stop_dist, sec_far)
		var sdist: float = chart._mini_key.directional_shadow_max_distance
		worst_shadow_dist = minf(worst_shadow_dist, sdist)
		if not ok_sec or (not _compat and (sdist <= sec_far or sdist < MAP3D.MINI_SHADOW_DIST_MIN)):
			shadow_cover_ok = false
	_check(shadow_cover_ok and worst_stop_dist > 100.0,
		"Map3D Max directional_shadow_max_distance exceeds farthest fitted/zoomed stop across sectors 1..3 (shadow=%.1f > far=%.1f)" % [worst_shadow_dist, worst_stop_dist])

	# 4K viewport resize updates star_px_scale cleanly so stars do not stay locked to 1080p.
	root.size = Vector2i(3840, 2160)
	for _f in 3:
		await process_frame
	var smat_cur: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
	var map_4k_scale := _param_f(smat_cur, "star_px_scale")
	_check(smat_cur != null and is_equal_approx(map_4k_scale, 0.5),
		"Map3D sky star_px_scale scales to 0.5 on 4K viewport (vp=%s scale=%.3f)" % [str(chart.vp.size), map_4k_scale])
	root.size = saved_root_size

	# Main settings quality = "max" promotes ui.map_quality = "high" to effective "max".
	settings_host.settings["quality"] = "max"
	chart.quality = "high"
	_check(chart._effective_quality() == ("low" if _compat else "max"),
		"Map3D promotes High ui.map_quality to Max when /root/Main settings quality is Max")

	# Low disables shadows, SSAO, gas detail and drops radiance to 128.
	chart.set_quality("low")
	await process_frame
	chart.sync()
	var ok_low := await _wait_map(chart)
	var smat_low: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
	_check(ok_low and chart._effective_quality() == "low"
		and chart.env.sky.radiance_size == Sky.RADIANCE_SIZE_128
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled
		and chart.vp.positional_shadow_atlas_size == 0
		and smat_low != null and is_zero_approx(_param_f(smat_low, "gas_detail_k")),
		"Map3D Low drops to 128 radiance, disables SSAO, shadows and gas detail")

	ui.queue_free()
	await process_frame
	await process_frame


func _check_campaign_settings_refresh() -> void:
	# Live Graphics / Reduce Flashing refresh for Map3D, Shipyard Bay and C37 Podium, including R2 blockers:
	# (1) hidden map in Shipyard and PauseMenu over Map never raise the layer-100 loading cover over Settings,
	# (2) explicit "Map detail: High" survives Graphics Low while inherited Low upgrades live to Max.
	var tm := TestMain.new()
	tm.name = "Main"
	tm.settings["quality"] = "max"
	tm.settings["reduce_flashing"] = false
	root.add_child(tm)
	var c := CAMPAIGN.new()
	if not c.load_tables().is_empty():
		tm.queue_free(); await process_frame; return
	var prev_prefs: String = CAMPAIGN_UI.prefs_path
	var map_prefs_tmp := "user://nonbattle_5009_map_prefs_%d.json" % OS.get_process_id()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(map_prefs_tmp))
	CAMPAIGN_UI.prefs_path = map_prefs_tmp
	c.persist_on = false; c.fixed_clock = true; c.seed_rng(5009); c.newRun("vex", "sunward")
	c.mapScreen()
	root.size = Vector2i(1920, 1080)
	var ui := CAMPAIGN_UI.new()
	root.add_child(ui)
	ui.map_quality = "high"
	ui.bind(c)
	# Keep ui.teaching enabled on this normal-size (1920x1080) first-run map Settings sequence (Artoo #8177369304).
	var chart: MAP3D = ui.map3d
	await process_frame
	chart.sync()
	await _wait_map(chart)
	var bay := PODIUM.new()
	bay.size = Vector2(960, 720)
	ui.page_box.add_child(bay)
	bay._init_bay(c.RUN, "max")
	bay._bounds = AABB(Vector3(-2.6, -0.8, -1.2), Vector3(5.2, 1.6, 2.4))
	bay._build_gantry(bay._bay_world)
	var c37 := PODIUM.new()
	c37.size = Vector2(1280, 720)
	ui.root.add_child(c37)
	c37.setup(MockCampaign.new(), {"uid": "lead", "tpl": "lead"}, Color.ORANGE, true, false)
	ui.podium = c37
	var host := MockCampaignHost.new()
	host.ui = ui; host.C = c
	root.add_child(host)
	tm.campaign = host
	var want_rad: int = Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_512

	# R2 Blocker 1A (Claude #1): in Shipyard (map3d hidden), changing Graphics under PauseMenu refreshes Bay & Podium
	# without starting a hidden map rebuild or spawning the layer-100 loading cover over Settings.
	chart.visible = false
	var pm_yard := MockPauseMenu.new()
	tm.add_child(pm_yard)
	tm.pause_menu = pm_yard
	tm.settings["quality"] = "low"
	tm._campaign_setting_changed("quality")
	_check(not chart.loading and not is_instance_valid(chart._cover)
		and ui.map_quality == "low" and chart._effective_quality() == "low"
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled
		and bay._bay_quality == "low" and bay._env.sky.radiance_size == Sky.RADIANCE_SIZE_128 and _spot_shadows(bay).all(func(on: bool) -> bool: return not on)
		and c37._env.sky.radiance_size == Sky.RADIANCE_SIZE_128 and not c37._env.glow_enabled and not c37._key.shadow_enabled,
		"Shipyard quality change to Low refreshes Bay and Podium without raising hidden map loading cover")
	pm_yard.close()
	tm.pause_menu = null
	await process_frame
	await process_frame
	_check(not chart.loading and not is_instance_valid(chart._cover),
		"closing Shipyard PauseMenu keeps hidden map idle until returning to the map")

	# Restore Max while map stays hidden (C37 + Bay immediate upgrade + reduce_flashing).
	tm.settings["quality"] = "max"
	tm._campaign_setting_changed("quality")
	_check(not chart.loading and not is_instance_valid(chart._cover)
		and bay._bay_quality == ("low" if _compat else "max") and bay._env.sky.radiance_size == want_rad and _spot_shadows(bay).all(func(on: bool) -> bool: return on == (not _compat))
		and c37._env.sky.radiance_size == want_rad and c37._env.glow_enabled == (not _compat) and c37._key.shadow_enabled == (not _compat),
		"Shipyard quality change back to Max immediately restores Bay and Flagship Podium")

	var norm_i := float(c37._env.glow_intensity)
	var norm_t := float(c37._env.glow_hdr_threshold)
	tm.settings["reduce_flashing"] = true
	tm._campaign_setting_changed("reduce_flashing")
	_check(true if _compat else (c37._env.glow_intensity < norm_i and c37._env.glow_hdr_threshold > norm_t),
		"Main reduce_flashing change immediately softens mounted Flagship Podium glow")

	# Move bay under _shipyard_podium_hold on ui.root so CampaignUI map redraws do not free the test bay fixture.
	bay.reparent(ui.root)
	var bay_hold := MockPodiumHold.new(bay)
	ui.set_meta(&"_shipyard_podium_hold", bay_hold)

	# Drop to Low while hidden, then return to the live Map page and verify the map catches up cleanly to Low once shown.
	tm.settings["quality"] = "low"
	tm._campaign_setting_changed("quality")
	_check(not chart.loading and not is_instance_valid(chart._cover),
		"second hidden-map quality change still raises no loading cover")
	c.mapScreen()
	await process_frame
	var catchup_low_ok := await _wait_map(chart)
	_check(catchup_low_ok and chart.visible and str(c.page.get("kind", "")) == "map"
		and chart._effective_quality() == "low"
		and chart.env.sky.radiance_size == Sky.RADIANCE_SIZE_128
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled,
		"returning from Shipyard to Map catches up cleanly to the new Low quality")

	# R2 Blocker 1B: open PauseMenu over visible Map defers map sync until PauseMenu closes (no layer-100 cover over Settings).
	var pm_map := MockPauseMenu.new()
	tm.add_child(pm_map)
	tm.pause_menu = pm_map
	tm.settings["quality"] = "max"
	tm._campaign_setting_changed("quality")
	_check(not chart.loading and not is_instance_valid(chart._cover)
		and chart.env.sky.radiance_size == Sky.RADIANCE_SIZE_128
		and ui.map_quality == "high" and chart._effective_quality() == ("low" if _compat else "max"),
		"Map quality change while PauseMenu is open defers map rebuild until menu closes")
	pm_map.close()
	tm.pause_menu = null
	await process_frame
	await process_frame
	var after_pause_ok := await _wait_map(chart)
	_check(after_pause_ok and chart.env.sky.radiance_size == want_rad
		and chart.env.ssao_enabled == (not _compat) and chart._mini_key.shadow_enabled == (not _compat)
		and bay._bay_quality == ("low" if _compat else "max"),
		"closing Map PauseMenu rebuilds visible Map3D once at Max and keeps Bay synced")

	# R2 Blocker 2A (Claude #2 & Codex #1): explicit "Map detail: High" survives switching Graphics to Low.
	ui.set_map_quality("high")
	await process_frame
	await _wait_map(chart)
	tm.settings["quality"] = "low"
	tm._campaign_setting_changed("quality")
	var keep_hi_ok := await _wait_map(chart)
	_check(keep_hi_ok and ui.map_quality == "high"
		and chart._effective_quality() == ("low" if _compat else "high")
		and chart.vp.msaa_3d == (Viewport.MSAA_2X if _compat else Viewport.MSAA_4X)
		and chart.vp.positional_shadow_atlas_size == (0 if _compat else 4096)
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled
		and bay._bay_quality == "low",
		"explicit Map detail High survives switching Graphics to Low while Shipyard Bay drops to Low")

	# R2 Blocker 2B (Claude #2 & Codex #1): campaign opened on inherited Low upgrades Map3D live to Max when Graphics switches to Max.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(map_prefs_tmp))
	tm.settings["quality"] = "low"
	ui.map_quality = "low"
	chart.set_quality("low")
	await _wait_map(chart)
	tm.settings["quality"] = "max"
	tm._campaign_setting_changed("quality")
	var up_map_ok := await _wait_map(chart)
	_check(up_map_ok and ui.map_quality == "high"
		and chart._effective_quality() == ("low" if _compat else "max")
		and chart.env.sky.radiance_size == want_rad
		and chart.env.ssao_enabled == (not _compat) and chart._mini_key.shadow_enabled == (not _compat),
		"campaign opened on inherited Low upgrades Map3D live to Max when Graphics switches to Max")

	# R3/R4 invariant (Codex #8175762112 & Claude #8175789816): on the live map page, changing Graphics then
	# Enemy AI, UI Scale, or Full Screen / viewport resize before closing Settings keeps chart.visible true,
	# runs CampaignUI redraws through map3d.sync() without spawning a layer-100 cover over PauseMenu,
	# and runs exactly one sector rebuild on pause_menu.closed.
	var prev_scale: float = UI_SCALE.player
	var prev_root_sz: Vector2i = Vector2i(1920, 1080)
	root.size = prev_root_sz
	var pm_combo := MockPauseMenu.new()
	tm.add_child(pm_combo)
	tm.pause_menu = pm_combo
	var gen_combo: int = chart._load_gen
	tm.settings["quality"] = "high"
	tm._campaign_setting_changed("quality")
	host.ai_name = "veteran"
	tm._campaign_setting_changed("ai")
	await process_frame
	await process_frame
	var no_cover_after_ai := chart.visible and str(c.page.get("kind", "")) == "map" and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == gen_combo
	UI_SCALE.set_player(1.2)
	await process_frame
	await process_frame
	var no_cover_after_scale := chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == gen_combo
	root.size = Vector2i(1600, 900)
	await process_frame
	await process_frame
	var no_cover_after_fs := chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == gen_combo
	_check(no_cover_after_ai and no_cover_after_scale and no_cover_after_fs,
		"Graphics followed by Enemy AI, UI Scale and Full Screen resize under PauseMenu keeps map visible and raises zero loading cover (ai=%s scale=%s fs=%s)" % [
			str(no_cover_after_ai), str(no_cover_after_scale), str(no_cover_after_fs)])
	pm_combo.close()
	tm.pause_menu = null
	await process_frame
	await process_frame
	var combo_ok := await _wait_map(chart)
	var want_combo_gen: int = gen_combo if _compat else gen_combo + 1
	var want_hi_rad: int = Sky.RADIANCE_SIZE_128 if _compat else Sky.RADIANCE_SIZE_256
	_check(combo_ok and chart.visible and chart._load_gen == want_combo_gen and chart.env.sky.radiance_size == want_hi_rad
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled,
		"closing PauseMenu after multi-setting sequence triggers exactly one rebuild to High (gen=%d==%d rad=%d)" % [
			chart._load_gen, want_combo_gen, chart.env.sky.radiance_size])

	# Separate pair sweep: each follow-up trigger (Enemy AI, UI Scale, Full Screen) paired individually with Graphics.
	var pair_steps: Array = [
		["ai", "max"],
		["ui_scale", "high"],
		["fullscreen", "max"],
	]
	var pairs_ok := true
	var pair_note := ""
	for step in pair_steps:
		var trig := str(step[0])
		var next_q := str(step[1])
		var pm_pair := MockPauseMenu.new()
		tm.add_child(pm_pair)
		tm.pause_menu = pm_pair
		var g0: int = chart._load_gen
		tm.settings["quality"] = next_q
		tm._campaign_setting_changed("quality")
		if trig == "ai":
			host.ai_name = "standard" if host.ai_name == "veteran" else "veteran"
			tm._campaign_setting_changed("ai")
		elif trig == "ui_scale":
			UI_SCALE.set_player(1.0 if not is_equal_approx(UI_SCALE.player, 1.0) else 1.2)
		else:
			root.size = prev_root_sz if root.size != prev_root_sz else Vector2i(1600, 900)
		await process_frame
		await process_frame
		var open_clean := chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == g0
		pm_pair.close()
		tm.pause_menu = null
		await process_frame
		await process_frame
		var done_ok := await _wait_map(chart)
		var want_g: int = g0 if _compat else g0 + 1
		if not open_clean or not done_ok or not chart.visible or chart._load_gen != want_g:
			pairs_ok = false
			pair_note += "%s(vis=%s open=%s done=%s gen=%d/%d) " % [trig, str(chart.visible), str(open_clean), str(done_ok), chart._load_gen, want_g]
	_check(pairs_ok, "Graphics + individual follow-up setting pairs keep PauseMenu uncovered and rebuild once on close (%s)" % (
		"all ok" if pair_note == "" else pair_note.strip_edges()))

	# Enemy AI alone (no Graphics change) under open PauseMenu still refreshes danger bands immediately with zero rebuild.
	var pm_ai := MockPauseMenu.new()
	tm.add_child(pm_ai)
	tm.pause_menu = pm_ai
	var g_ai: int = chart._load_gen
	var next_ai := "veteran" if host.ai_name != "veteran" else "standard"
	host.ai_name = next_ai
	tm._campaign_setting_changed("ai")
	await process_frame
	await process_frame
	_check(chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == g_ai
		and chart.intel != null and chart.intel.ai_level == next_ai
		and ui.teaching != null and not ui.teaching.disabled,
		"Enemy AI alone under open PauseMenu refreshes danger bands immediately with zero sector rebuild (teaching enabled)")
	pm_ai.close()
	tm.pause_menu = null
	UI_SCALE.set_player(prev_scale)
	root.size = prev_root_sz
	await process_frame

	# R4 invariant (Claude #8177930886): during a live campaign battle (released_for_battle() == true),
	# changing Graphics + UI scale / viewport resize and closing Settings must not call _load_sector()
	# or raise the layer-100 loading cover over the battle; returning after battle rebuilds cleanly once.
	ui.hide_on_battle = true
	var gen_battle: int = chart._load_gen
	chart.release_for_battle()
	c.show_page("battle", {"cfg": {"obj": "rout", "kind": "battle", "fac": str(c.RUN["map"].get("fac", "meridian"))}}, [])
	await process_frame
	var pm_battle := MockPauseMenu.new()
	tm.add_child(pm_battle)
	tm.pause_menu = pm_battle
	tm.settings["quality"] = "high"
	UI_SCALE.set_player(1.2)
	pm_battle.close()
	tm.pause_menu = null
	await process_frame
	await process_frame
	var battle_scale_clean := chart.released_for_battle() and chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == gen_battle
	root.size = Vector2i(1600, 900)
	await process_frame
	await process_frame
	var battle_fs_clean := chart.released_for_battle() and chart.visible and not chart.loading and not is_instance_valid(chart._cover) and chart._load_gen == gen_battle
	_check(battle_scale_clean and battle_fs_clean,
		"Graphics + UI scale / viewport resize during live campaign battle raises zero sector loading cover (scale=%s fs=%s gen=%d==%d)" % [
			str(battle_scale_clean), str(battle_fs_clean), chart._load_gen, gen_battle])
	UI_SCALE.set_player(prev_scale)
	root.size = prev_root_sz
	chart.restore_after_battle()
	c.mapScreen()
	await process_frame
	var post_battle_ok := await _wait_map(chart)
	var want_post_gen: int = gen_battle if _compat else gen_battle + 1
	_check(post_battle_ok and not chart.released_for_battle() and chart.visible and ui.root.visible
		and chart._load_gen == want_post_gen and chart.env.sky.radiance_size == want_hi_rad
		and not chart.env.ssao_enabled and not chart._mini_key.shadow_enabled,
		"returning from battle via restore_after_battle() + mapScreen() catches up cleanly with one rebuild to High (gen=%d==%d rad=%d)" % [
			chart._load_gen, want_post_gen, chart.env.sky.radiance_size])

	ui.remove_meta(&"_shipyard_podium_hold")
	CAMPAIGN_UI.prefs_path = prev_prefs
	DirAccess.remove_absolute(ProjectSettings.globalize_path(map_prefs_tmp))
	ui.queue_free(); host.queue_free(); tm.queue_free()
	await process_frame; await process_frame


func _run() -> void:
	OS.add_logger(_spy)
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	var saved_manifest := _install_hull_fixture()
	var settings_host := SettingsHost.new()
	settings_host.name = "Main"
	root.add_child(settings_host)

	_check_fleet_portraits(settings_host)
	_check_flagship_podium(settings_host)
	await _check_shipyard_bay()
	await _check_map3d(settings_host)
	settings_host.free()
	await _check_campaign_settings_refresh()
	await _check_title_backdrop()

	SHIP._manifest = saved_manifest
	_hull_fixture = null
	STATIC_CACHES.clear_all()
	BAKER.begin_shutdown(self)
	if _had_world_preview:
		OS.set_environment("VS_WORLD_PREVIEW", _saved_world_preview)
	else:
		OS.unset_environment("VS_WORLD_PREVIEW")
	OS.remove_logger(_spy)
	_check(_spy.errors.is_empty(), "zero script/shader errors (%s)" % str(_spy.errors))
	print("nonbattle_3d_max_parity_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
