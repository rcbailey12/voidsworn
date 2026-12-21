extends SceneTree
# Issue 3114 (Refs #3539, Refs #1502): verifies that the 3D campaign sector map (map3d.gd)
# uses world.gd's live SKY-C battle sky (RGBA16F default-on on Forward+/Mobile, safe RGBA8
# fallback on gl_compatibility and VS_SKY_HDR_BAKE=0, R517 P1 spiral galaxy framed inside
# the map camera cone, ST-B pinpoint stars scaled to the 36-degree map lens, SKY-C stage
# 1/2/3 matching sector, and zero duplicate sky bakes between map and battle in the same
# sector), dims the visible sky by BACKDROP_K with full reflections (issue 4282), keeps _tier_lights, _debris and
# shares world.gd's lensed Hollow Sun core/disc/haze/lens shaders at map scale (SUN_R).
# Run: godot --headless --path godot --script res://ui/test/campaign_map_sky_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const MapSystem := preload("res://ui/campaign/map3d_system.gd")
const MapShaders := preload("res://ui/campaign/map3d_shaders.gd")
const World := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const PL := preload("res://world/world_planet.gd")
const WS := preload("res://world/world_shaders.gd")
const WR := preload("res://world/world_rocks.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const BAKE := preload("res://world/world_bake.gd")
const SKEEP := preload("res://render/shader_keep.gd")


class ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(method: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		var msg := "%s (%s:%d): %s %s" % [method, file, line, code, rationale]
		# Headless checkouts without godot/gen log placeholder hull notices, and MockRendererBake triggers
		# one expected compute-to-raster fallback warning; pre-import checkouts fall back to Image.load_from_file.
		if error_type == Logger.ERROR_TYPE_SCRIPT or error_type == Logger.ERROR_TYPE_SHADER:
			lines.append(msg)
			return
		if msg.contains("placeholder hull:") or msg.contains("World bake compute failed, trying raster:"):
			return
		if msg.contains(".godot/imported/") or msg.contains("res://world/sky/"):
			return
		lines.append(msg)


class MockRendererBake extends BAKE:
	var renderer := "forward_plus"
	var raster_calls := 0
	var sky_raster_calls := 0
	var last_raster_half := false

	func _display_renderer() -> String:
		return renderer

	func _create_local_device() -> RenderingDevice:
		return null

	func _canvas(_code: String, _params: Dictionary, size: Vector2i, job: Dictionary = {}) -> Image:
		raster_calls += 1
		var use_half: bool = bool(job.get("half_float", false)) and _display_renderer() != "gl_compatibility"
		last_raster_half = use_half
		if use_half or size.x == 4096 or size.x == 2048 or size.x == 768:
			if _code.contains("galaxy_band"):
				sky_raster_calls += 1
		await get_tree().process_frame
		# Keep headless mock images compact while preserving format, mipmaps and cache-key parity.
		var w := mini(size.x, 32)
		var h := mini(size.y, 16)
		var img := Image.create_empty(w, h, false, Image.FORMAT_RGBAH if use_half else Image.FORMAT_RGBA8)
		img.fill(Color(0.145, 0.213, 0.317, 0.72) if use_half else Color(0.25, 0.4, 0.55, 0.8))
		return img


var _failures := 0


func _init() -> void:
	GUARD.arm(self, "campaign_map_sky_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: " + what)
	else:
		_failures += 1
		printerr("  FAIL: " + what)


func _wait_map(chart: Control) -> bool:
	var deadline := Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	for _i in 3:
		await process_frame
	return not chart.loading


func _extract_func_body(src: String, sig: String) -> String:
	var start := src.find(sig)
	if start < 0:
		return ""
	var lines := src.substr(start).split("\n")
	var kept: Array[String] = []
	for li in lines.size():
		var ln := lines[li]
		if li > 0 and not ln.is_empty() and not ln.begins_with("\t") and not ln.begins_with(" "):
			break
		kept.append(ln)
	return "\n".join(kept)


func _shader_param_same(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	if a is float:
		return is_equal_approx(a as float, b as float)
	if a is Vector2:
		return (a as Vector2).is_equal_approx(b as Vector2)
	if a is Vector3:
		return (a as Vector3).is_equal_approx(b as Vector3)
	if a is Vector4:
		return (a as Vector4).is_equal_approx(b as Vector4)
	if a is Basis:
		return (a as Basis).is_equal_approx(b as Basis)
	if a is Color:
		return (a as Color).is_equal_approx(b as Color)
	return a == b


func _check_moving_camera_pan(chart: Control, label: String) -> void:
	var smat: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
	_check(smat != null and smat == chart.sector_world._sky_mat,
		"%s moving-camera pan test has live sky ShaderMaterial" % label)
	if smat == null:
		return
	var initial_sun_dir: Vector3 = smat.get_shader_parameter("map_sun_dir")
	chart._fit(chart._free_rect())
	var framed_sun_dir: Vector3 = (chart.sys.sun_pos - chart.cam.global_position).normalized()
	_check(initial_sun_dir.distance_to(framed_sun_dir) < 0.01,
		"%s map_sun_dir is set once at sector build pointing toward sys.sun_pos (err=%.4f)" % [
			label, initial_sun_dir.distance_to(framed_sun_dir)])

	var sentinel_dir := Vector3(0.28, 0.96, 0.0).normalized()
	if sentinel_dir.distance_to(initial_sun_dir) < 0.25:
		sentinel_dir = Vector3(-0.6, 0.8, 0.0).normalized()
	var sentinel_t := 42.25
	smat.set_shader_parameter("map_sun_dir", sentinel_dir)
	smat.set_shader_parameter("local_t", sentinel_t)
	var before_params := {}
	for u in smat.shader.get_shader_uniform_list():
		var uname := String(u.get("name", ""))
		if not uname.is_empty():
			before_params[uname] = smat.get_shader_parameter(uname)

	var dt := 1.0 / 60.0
	var sun_mats: Dictionary = chart._sun_body.get("materials", {})
	var disc_mat: ShaderMaterial = sun_mats.get("disc", null) as ShaderMaterial
	var sun_t0 := float(disc_mat.get_shader_parameter("local_t")) if disc_mat != null else 0.0
	chart._live_frame(dt)
	var cam_start: Vector3 = chart.cam.global_position
	var dir_start: Vector3 = (chart.sys.sun_pos - cam_start).normalized()
	var max_cam_travel := 0.0
	var max_dir_delta := 0.0
	for step in 60:
		chart.pan_by(Vector3(-1.0, 0.0, 0.0) * dt * 45.0 * chart._uz_t)
		if step == 20:
			chart.zoom_by(0.88)
		elif step == 45:
			chart.zoom_by(1.0 / 0.88)
		chart._live_frame(dt)
		max_cam_travel = maxf(max_cam_travel, chart.cam.global_position.distance_to(cam_start))
		var live_dir: Vector3 = (chart.sys.sun_pos - chart.cam.global_position).normalized()
		max_dir_delta = maxf(max_dir_delta, live_dir.distance_to(dir_start))

	var saved_pos: Variant = chart._C().RUN.get("pos")
	var first_node: Variant = chart._nodes.keys()[0] if not chart._nodes.is_empty() else null
	if first_node != null:
		chart._C().RUN["pos"] = first_node
	chart._arrive(false)
	chart._live_frame(dt)
	chart._cancel_arrival_tween()
	chart.reset_view()
	chart._live_frame(dt)
	chart._C().RUN["pos"] = saved_pos
	chart._fit_key = ""

	var changed_params: Array[String] = []
	for uname in before_params:
		var after_val: Variant = smat.get_shader_parameter(uname)
		if not _shader_param_same(before_params[uname], after_val):
			changed_params.append(uname)
	var after_dir: Vector3 = smat.get_shader_parameter("map_sun_dir")
	var after_t := float(smat.get_shader_parameter("local_t"))
	var sun_t_after := float(disc_mat.get_shader_parameter("local_t")) if disc_mat != null else 0.0

	smat.set_shader_parameter("map_sun_dir", initial_sun_dir)
	smat.set_shader_parameter("local_t", 0.0)

	_check(max_cam_travel > 10.0 and max_dir_delta > 0.04,
		"%s camera pan moves across 60 _live_frame steps (travel=%.2f, sun_dir_delta=%.4f)" % [
			label, max_cam_travel, max_dir_delta])
	_check(after_dir.is_equal_approx(sentinel_dir)
		and is_equal_approx(after_t, sentinel_t)
		and changed_params.is_empty(),
		"%s 60-frame pan, zoom, refit and arrival never write map_sun_dir, local_t or any sky shader uniform (changed=%s)" % [
			label, str(changed_params)])
	_check(disc_mat != null and absf(sun_t_after - (sun_t0 + 63.0 * dt)) < 0.001,
		"%s 3D Hollow Sun local_t keeps animating during 60-frame camera pan (delta=%.3f)" % [
			label, sun_t_after - sun_t0])


func _make_campaign(sector: int) -> RefCounted:
	var c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, "campaign tables load: " + err)
		return null
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.rng.rnd_seed(3114 + sector * 17)
	c.newRun("vex", "sunward")
	c.RUN["sector"] = sector
	c.RUN["map"]["biome"] = {"rock": "stone", "planet": sector}   # Pin distinct sector biomes independent of map width rolls.
	c.mapScreen()
	return c


func _battle_world_for(run: Dictionary, sector: int, quality_mode: String) -> Node3D:
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "rock"}, "units": [{"q": 0, "r": 0}]}
	var benv := Environment.new()
	var bw = World.new()
	root.add_child(bw)
	await bw.build(view, {
		"sector_setting": World.sector_setting(run),
		"sky_stage": sector,
		"fac": str(run["map"].get("fac", "sunward")),
		"seed": 3114 + sector,
		"hex_world": hw,
		"environment": benv,
		"quality": quality_mode,
	})
	await bw.wait_ready()
	return bw


func _check_live_sectors(svc: MockRendererBake) -> void:
	OS.unset_environment("VS_SKY_HDR_BAKE")
	svc.renderer = "forward_plus"
	var shared_disc_sh: Shader = SKEEP.of(HS.shared_disc_shader(WS.DISC))
	var shared_soft_sh: Shader = SKEEP.of(HS.shared_disc_shader(WS.disc_soft()))
	var shared_haze_sh: Shader = SKEEP.of(HS.shared_haze_shader(WS.DISC_HAZE))
	var shared_lens_sh: Shader = SKEEP.of(HS.shared_lens_shader(WS.LENS))
	var prev_disc_gain := 0.0
	var prev_arc_gain := 0.0
	var prev_sun_glow := 0.0
	var sector_skies := {}

	for sector in [1, 2, 3]:
		var c = _make_campaign(sector)
		if c == null:
			return
		c.RUN["map"]["region"] = "world"
		var ui = UI.new()
		ui.map_quality = "high"
		root.add_child(ui)
		ui.bind(c)
		var chart = ui.map3d
		chart.set_quality("high")
		await process_frame
		chart.sync()
		var loaded := await _wait_map(chart)
		_check(loaded and chart.sector_world != null and chart.root3 != null,
			"sector %d live map3d loads cleanly" % sector)
		if not loaded or chart.sector_world == null:
			ui.queue_free()
			await process_frame
			continue

		var sw = chart.sector_world
		var smat: ShaderMaterial = chart.env.sky.sky_material as ShaderMaterial if chart.env.sky != null else null
		_check(chart.env.background_mode == Environment.BG_SKY
			and _dims_visible_sky(chart.env, Map3D.BACKDROP_K),
			"sector %d keeps BG_SKY, dims the visible sky to BACKDROP_K and keeps reflections whole (energy %.3f)" % [sector, chart.env.background_energy_multiplier])
		_check(sw.has_player_sky() and smat != null and smat == sw._sky_mat
			and smat.shader == SKEEP.of(SKY.SKY_PREVIEW),
			"sector %d binds shared SKY-C battle sky shader via world.gd" % sector)
		var gal_enabled := float(smat.get_shader_parameter("gal_enabled"))
		var expect_gal: bool = int(sector) != 2
		_check(int(smat.get_shader_parameter("hs_stage")) == World.sky_stage(sector)
			and float(smat.get_shader_parameter("hs_enabled")) > 0.5
			and ((gal_enabled > 0.5 and smat.get_shader_parameter("gal_tex") is Texture2D) if expect_gal else is_zero_approx(gal_enabled))
			and float(smat.get_shader_parameter("star_style")) >= 0.5,
			"sector %d wires SKY-C stage %d, ST-B stars and curated galaxy presence (gal_enabled=%.1f)" % [sector, sector, gal_enabled])
		var expected_px := deg_to_rad(chart.cam.fov) / 1080.0
		_check(is_equal_approx(float(smat.get_shader_parameter("px")), expected_px),
			"sector %d scales sky pixel angle to the 36-degree map lens (px=%.6f)" % [sector, float(smat.get_shader_parameter("px"))])
		_check(float(smat.get_shader_parameter("has_neb")) > 0.5
			and sw.sky_bake_format == Image.FORMAT_RGBAH and sw._sky_hdr_enabled(),
			"sector %d defaults to RGBA16F HDR sky bake on Forward+" % sector)

		# Verify Run 3 per-sector sky orientation (map_neb_rot, map_plane_n) and curated galaxy framing.
		var fwd := -Map3D.CAM_DIR.normalized()
		var right := fwd.cross(Vector3.UP).normalized()
		var up := right.cross(fwd).normalized()
		var tan_y := tan(deg_to_rad(chart.cam.fov * 0.5))
		var tan_x := tan_y * (16.0 / 9.0)
		var neb_rot: Basis = smat.get_shader_parameter("map_neb_rot")
		var plane_n: Vector4 = smat.get_shader_parameter("map_plane_n")
		var plane_w := float(smat.get_shader_parameter("map_plane_width"))
		var plane_axis := Vector3(plane_n.x, plane_n.y, plane_n.z)
		var b_up: Vector3 = (smat.get_shader_parameter("band_n") as Vector3).normalized()
		var expected_plane_n: Vector3 = (neb_rot.transposed() * b_up).normalized()
		var plane_align_err := plane_axis.distance_to(expected_plane_n)
		var max_frustum_plane_err := 0.0
		for gx: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
			for gy: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
				var ray: Vector3 = (fwd + right * (gx * tan_x) + up * (gy * tan_y)).normalized()
				var d_plane := absf(ray.dot(plane_axis) - plane_n.w)
				var d_bake := absf((neb_rot * ray).dot(b_up))
				max_frustum_plane_err = maxf(max_frustum_plane_err, absf(d_plane - d_bake))
		_check(absf(neb_rot.determinant() - 1.0) < 0.01
			and not neb_rot.is_equal_approx(Basis.IDENTITY)
			and absf(plane_axis.length() - 1.0) < 0.01
			and absf(plane_n.w) < 1e-5
			and plane_align_err < 1e-4
			and max_frustum_plane_err < 1e-5
			and plane_w >= 0.08 and plane_w <= 0.25,
			"sector %d binds proper orthonormal map_neb_rot and exact great-circle map_plane_n (det=%.3f, off=%.6f, align_err=%.6f, frustum_err=%.6f, w=%.2f)" % [
				sector, neb_rot.determinant(), plane_n.w, plane_align_err, max_frustum_plane_err, plane_w])
		var gal_dir: Vector3 = smat.get_shader_parameter("gal_dir")
		var gal_z := gal_dir.dot(fwd)
		var gal_nx := (gal_dir.dot(right) / maxf(absf(gal_z), 0.001)) / tan_x
		var gal_ny := (gal_dir.dot(up) / maxf(absf(gal_z), 0.001)) / tan_y
		var raw_hw: Variant = smat.get_shader_parameter("gal_half_w")
		var raw_hh: Variant = smat.get_shader_parameter("gal_half_h")
		var raw_gg: Variant = smat.get_shader_parameter("gal_gain")
		var gal_half_w := float(raw_hw) if raw_hw != null else 0.0
		var gal_half_h := float(raw_hh) if raw_hh != null else 0.0
		var gal_width_deg := rad_to_deg(gal_half_w * 2.0)
		var gal_aspect := gal_half_h / maxf(gal_half_w, 0.0001)
		var gal_gain := float(raw_gg) if raw_gg != null else 0.0
		var map_cohesion := float(smat.get_shader_parameter("map_cohesion"))
		var map_sun_glow := float(smat.get_shader_parameter("map_sun_glow"))
		var map_gal_soft := float(smat.get_shader_parameter("map_gal_soft"))
		if gal_enabled > 0.5:
			_check(gal_z > 0.75 and gal_nx >= -0.34 and gal_nx <= 0.62 and gal_ny >= -0.70 and gal_ny <= 0.80,
				"sector %d P1 galaxy sits in curated deep-space slot clear of briefing rail, HUD and Hollow Sun (nx=%.2f, ny=%.2f)" % [sector, gal_nx, gal_ny])
			_check(gal_width_deg >= 10.5 and gal_width_deg <= 20.0
				and gal_aspect >= 0.28 and gal_aspect <= 0.82
				and gal_gain > 0.15 and gal_gain <= 0.65
				and map_gal_soft >= 0.70 and map_cohesion >= 0.90
				and map_sun_glow > prev_sun_glow,
				"sector %d applies Run 3 deep-space cohesion (gal_w=%.1fdeg, aspect=%.2f, gal_gain=%.2f, soft=%.2f, cohesion=%.2f, sun_glow=%.2f)" % [
					sector, gal_width_deg, gal_aspect, gal_gain, map_gal_soft, map_cohesion, map_sun_glow])
		else:
			_check(gal_z < 0.0 and map_cohesion >= 0.90 and map_sun_glow > prev_sun_glow,
				"sector %d cleanly omits P1 galaxy with parked veil bearing behind camera (gal_z=%.2f, sun_glow=%.2f)" % [sector, gal_z, map_sun_glow])
		sector_skies[sector] = {
			"neb_rot": neb_rot,
			"plane_axis": plane_axis,
			"plane_off": plane_n.w,
			"gal_enabled": gal_enabled,
			"gal_nx": gal_nx,
			"gal_ny": gal_ny,
			"gal_aspect": gal_aspect,
			"gal_width_deg": gal_width_deg,
		}
		prev_sun_glow = map_sun_glow
		chart._fit(chart._free_rect())
		var expected_sun_dir: Vector3 = (chart.sys.sun_pos - chart.cam.global_position).normalized()
		var bound_sun_dir: Vector3 = smat.get_shader_parameter("map_sun_dir")
		_check(bound_sun_dir.distance_to(expected_sun_dir) < 0.01,
			"sector %d sky map_sun_dir aligns with 3D Hollow Sun direction (err=%.4f)" % [sector, bound_sun_dir.distance_to(expected_sun_dir)])
		var hs_dir: Vector3 = smat.get_shader_parameter("hs_dir")
		var hs_cos_cone := float(smat.get_shader_parameter("hs_cos_cone"))
		var max_corner_dot := -1.0
		for sx: float in [-1.0, 1.0]:
			for sy: float in [-1.0, 1.0]:
				var corner: Vector3 = (fwd + right * (sx * tan_x) + up * (sy * tan_y)).normalized()
				max_corner_dot = maxf(max_corner_dot, corner.dot(hs_dir))
		_check(max_corner_dot < hs_cos_cone and hs_dir.y > 0.5,
			"sector %d skybox Hollow Sun stays in upper reflection hemisphere with zero duplicate 2D sun on screen (max_dot=%.2f < %.2f)" % [
				sector, max_corner_dot, hs_cos_cone])

		# Run 2 planet cohesion: smaller recessed planet, clear of jump graph and HUD, lit strictly from Hollow Sun.
		var lm_node := chart.region_scenery.get_node_or_null("Landmark") as Node3D
		var pl_body := lm_node.get_node_or_null("body") as Node3D if lm_node != null else null
		var pl_spin := pl_body.get_node_or_null("spin") as MeshInstance3D if pl_body != null else null
		var pl_clouds := pl_spin.get_node_or_null("clouds") as MeshInstance3D if pl_spin != null else null
		var pl_atmo := pl_body.get_node_or_null("atmo") as MeshInstance3D if pl_body != null else null
		_check(lm_node != null and pl_spin != null and pl_clouds != null and pl_atmo != null,
			"sector %d builds world planet body, spin, clouds and atmo meshes" % sector)
		if lm_node != null and pl_spin != null and pl_clouds != null and pl_atmo != null:
			var pl_sphere := pl_spin.mesh as SphereMesh
			var pl_cam: Camera3D = chart.cam
			var pl_pos: Vector3 = lm_node.global_position
			var pl_sc: Vector2 = pl_cam.unproject_position(pl_pos)
			var pl_diam: float = absf(pl_cam.unproject_position(pl_pos + pl_cam.global_basis.x * pl_sphere.radius).x - pl_sc.x) * 2.0
			var run1_pos: Vector3 = (chart._region_point(0.53, 1, 14) as Vector3) + Vector3(22.0, 0.0, -2.0)
			var run1_sc: Vector2 = pl_cam.unproject_position(run1_pos)
			var run1_diam: float = absf(pl_cam.unproject_position(run1_pos + pl_cam.global_basis.x * 10.5).x - run1_sc.x) * 2.0
			var diam_ratio: float = pl_diam / maxf(run1_diam, 1.0)
			var max_node_y := -INF
			for nid in chart._nodes:
				max_node_y = maxf(max_node_y, pl_cam.unproject_position(chart._nodes[nid]["pos"]).y)
			var pl_top: float = pl_sc.y - pl_diam * 0.5
			var pl_bot: float = pl_sc.y + pl_diam * 0.5
			var sun_world_pos: Vector3 = chart.sys.sun_pos
			var to_sun: Vector3 = (sun_world_pos - pl_pos).normalized()
			var to_cam: Vector3 = (pl_cam.global_position - pl_pos).normalized()
			var phase_deg: float = rad_to_deg(acos(clampf(to_sun.dot(to_cam), -1.0, 1.0)))
			_check(is_equal_approx(pl_sphere.radius, Map3D.WORLD_PLANET_RADIUS)
				and pl_pos.y < -20.0
				and diam_ratio >= 0.44 and diam_ratio <= 0.60
				and pl_top > max_node_y + 16.0 and pl_bot < 960.0
				and phase_deg >= 75.0 and phase_deg <= 115.0,
				"sector %d planet scales to %.1f%% of Run 1 (%.0fpx), sits recessed below nodes (top=%.0f > %.0f) and above HUD (bot=%.0f) with %.1fdeg crescent phase" % [
					sector, diam_ratio * 100.0, pl_diam, pl_top, max_node_y, pl_bot, phase_deg])
			var surf_mat := pl_spin.material_override as ShaderMaterial
			var cld_mat := pl_clouds.material_override as ShaderMaterial
			var atm_mat := pl_atmo.material_override as ShaderMaterial
			var surf_cloud_seed := float(surf_mat.get_shader_parameter("cloud_seed")) if surf_mat != null else -1.0
			var cld_seed := float(cld_mat.get_shader_parameter("seed")) if cld_mat != null else -2.0
			_check(surf_mat != null and surf_mat.shader != null and surf_mat.shader.code.contains("render_mode unshaded")
				and surf_mat.shader.code.contains("shadow_melt") and not surf_mat.shader.code.contains("abs(p.y)")
				and not surf_mat.shader.code.contains("step(0.74, mn3(")
				and surf_mat.shader.code.contains("city_halo")
				and surf_mat.shader.code.contains("city_limb")
				and surf_mat.shader.code.contains("clear_sky")
				and surf_mat.shader.code.contains("under_cloud")
				and is_equal_approx(surf_cloud_seed, cld_seed)
				and is_equal_approx(float(surf_mat.get_shader_parameter("kind")), 1.0)
				and (surf_mat.get_shader_parameter("sun_pos") as Vector3).is_equal_approx(chart.sys.sun_pos)
				and cld_mat != null and cld_mat.shader != null and cld_mat.shader.code.contains("render_mode unshaded")
				and cld_mat.shader.code.contains("night_col")
				and (cld_mat.get_shader_parameter("sun_pos") as Vector3).is_equal_approx(chart.sys.sun_pos)
				and atm_mat != null and atm_mat.shader != null and atm_mat.shader.code.contains("render_mode unshaded")
				and float(atm_mat.get_shader_parameter("sun_ground")) > 0.5
				and (atm_mat.get_shader_parameter("sun_pos") as Vector3).is_equal_approx(chart.sys.sun_pos),
				"sector %d planet surface, clouds and atmo use unshaded Hollow-Sun-grounded shaders with cloud-masked integrated night glow (no static specks)" % sector)

		# Switching from campaign map to battle in the same sector MUST share world_bake key with ZERO duplicate sky bake
		# and ZERO bleed of campaign-map cohesion uniforms into the battle sky.
		var sky_bakes_before := svc.sky_raster_calls
		var bw := await _battle_world_for(c.RUN, sector, "max")
		var bmat: ShaderMaterial = bw._sky_mat
		_check(bw.sky_bake_key == sw.sky_bake_key and svc.sky_raster_calls == sky_bakes_before
			and bw.sky_bake_source == "memory" and bw.sky_bake_format == Image.FORMAT_RGBAH,
			"sector %d map -> battle reuses the exact RGBA16F world_bake cache key with 0 duplicate sky bakes (source=%s)" % [
				sector, bw.sky_bake_source])
		_check(bmat != null
			and is_zero_approx(float(bmat.get_shader_parameter("map_cohesion")))
			and is_zero_approx(float(bmat.get_shader_parameter("map_sun_glow")))
			and is_zero_approx(float(bmat.get_shader_parameter("map_gal_soft")))
			and (bmat.get_shader_parameter("map_neb_rot") as Basis).is_equal_approx(Basis.IDENTITY)
			and (bmat.get_shader_parameter("map_plane_n") as Vector4).is_equal_approx(Vector4.ZERO)
			and is_zero_approx(float(bmat.get_shader_parameter("use_local_t")))
			and is_equal_approx(float(bmat.get_shader_parameter("gal_gain")), 1.38)
			and rad_to_deg(float(bmat.get_shader_parameter("gal_half_w")) * 2.0) <= SKY.GALAXY_WIDTH_MAX_DEG + 0.001,
			"sector %d battle sky keeps map cohesion, sky rotation and use_local_t at neutral defaults and battle gal_gain/width untouched" % sector)
		bw.queue_free()
		await process_frame

		# Verify shared 3D lensed Hollow Sun at SUN_R * sun_scale, shared shaders with world.gd, _tier_lights and _debris.
		var hs_root := chart.root3.get_node_or_null("HollowSun") as Node3D
		_check(hs_root != null, "sector %d creates HollowSun root under map root3" % sector)
		if hs_root != null:
			var core_mi := hs_root.get_child(0) as MeshInstance3D
			var core_sphere := core_mi.mesh as SphereMesh if core_mi != null else null
			var expected_r := Map3D.SUN_R * float(chart.sys.approach["sun_scale"])
			_check(core_sphere != null and is_equal_approx(core_sphere.radius, expected_r),
				"sector %d Hollow Sun black core scales to SUN_R * sun_scale (%.2f)" % [sector, expected_r])
			var has_disc := false
			var has_soft := false
			var haze_count := 0
			var has_lens := false
			var disc_gain := 0.0
			var arc_gain := 0.0
			for child in hs_root.find_children("*", "MeshInstance3D", true, false):
				var mi := child as MeshInstance3D
				if mi.material_override is ShaderMaterial:
					var mat := mi.material_override as ShaderMaterial
					if mat.shader == shared_disc_sh:
						has_disc = true
						disc_gain = float(mat.get_shader_parameter("gain"))
					elif mat.shader == shared_soft_sh:
						has_soft = true
					elif mat.shader == shared_haze_sh:
						haze_count += 1
					elif mat.shader == shared_lens_sh:
						has_lens = true
						arc_gain = float(mat.get_shader_parameter("arc_gain"))
			_check(has_disc and has_soft and haze_count == 2 and has_lens,
				"sector %d Hollow Sun shares world.gd disc, disc_soft, 2x haze and lens shaders" % sector)
			_check(disc_gain > prev_disc_gain and arc_gain > prev_arc_gain,
				"sector %d Hollow Sun disc/lens gains progress with stage (disc=%.3f, arc=%.3f)" % [sector, disc_gain, arc_gain])
			prev_disc_gain = disc_gain
			prev_arc_gain = arc_gain

			# _tier_lights: 4 OmniLight3D nodes (primary + ahead + behind + scenery).
			var lights := hs_root.find_children("*", "OmniLight3D", false, false)
			var primary_mask := 0xFFFFF & ~(Map3D.LAYER_AHEAD | Map3D.LAYER_BEHIND | Map3D.LAYER_SCENERY)
			var by_mask := {}
			for node in lights:
				var ol := node as OmniLight3D
				by_mask[ol.light_cull_mask] = ol
			var base_e := float(chart.sys.approach["sun_energy"])
			_check(lights.size() == 4
				and by_mask.has(primary_mask)
				and by_mask.has(Map3D.LAYER_AHEAD)
				and by_mask.has(Map3D.LAYER_BEHIND)
				and by_mask.has(Map3D.LAYER_SCENERY)
				and is_equal_approx((by_mask[primary_mask] as OmniLight3D).light_energy, base_e)
				and is_equal_approx((by_mask[Map3D.LAYER_AHEAD] as OmniLight3D).light_energy, base_e * Map3D.TIER_LIGHT[1])
				and is_equal_approx((by_mask[Map3D.LAYER_BEHIND] as OmniLight3D).light_energy, base_e * Map3D.TIER_LIGHT[2])
				and is_equal_approx((by_mask[Map3D.LAYER_SCENERY] as OmniLight3D).light_energy, base_e * 0.5),
				"sector %d preserves _tier_lights 4-layer omni lighting and ratios" % sector)

			# _debris anchor stays compatible for reduce_motion animation, with zero asteroid-belt ring meshes (issue 3614).
			_check(chart._debris != null and chart._debris.get_parent() == hs_root,
				"sector %d preserves _debris anchor on HollowSun" % sector)
			if chart._debris != null:
				var belt_meshes: Array = chart._debris.find_children("*", "MeshInstance3D", true, false)
				var belt_mm: Array = chart._debris.find_children("*", "MultiMeshInstance3D", true, false)
				_check(chart._debris.get_child_count() == 0 and belt_meshes.is_empty() and belt_mm.is_empty(),
					"sector %d HollowSun has zero asteroid-belt debris ring meshes (children=%d, mi=%d, mm=%d)" % [
						sector, chart._debris.get_child_count(), belt_meshes.size(), belt_mm.size()])
				var rot0: float = chart._debris.rotation.y
				chart._live_frame(0.5)
				_check(not is_equal_approx(chart._debris.rotation.y, rot0),
					"sector %d _debris anchor rotates in _live_frame" % sector)

		ui.queue_free()
		await process_frame
		await process_frame

	# Cross-sector Run 3 composition variety: Sector 1 vs 2 vs 3 must have genuinely distinct baked sky
	# orientations, distinct galactic plane angles/offsets, and non-cloned galaxy placement/visibility.
	if sector_skies.size() == 3:
		var fwd_v := -Map3D.CAM_DIR.normalized()
		for pair in [[1, 2], [2, 3], [1, 3]]:
			var a: Dictionary = sector_skies[pair[0]]
			var b: Dictionary = sector_skies[pair[1]]
			var dir_a: Vector3 = (a["neb_rot"] as Basis) * fwd_v
			var dir_b: Vector3 = (b["neb_rot"] as Basis) * fwd_v
			var neb_sep_deg := rad_to_deg(dir_a.angle_to(dir_b))
			var pa: Vector3 = a["plane_axis"]
			var pb: Vector3 = b["plane_axis"]
			var plane_sep_deg := rad_to_deg(acos(clampf(absf(pa.dot(pb)), 0.0, 1.0)))
			_check(neb_sep_deg > 35.0 and plane_sep_deg > 22.0,
				"sector %d vs %d have distinct baked panorama orientation (%.1fdeg) and galactic plane angle (%.1fdeg)" % [
					pair[0], pair[1], neb_sep_deg, plane_sep_deg])
		var s1: Dictionary = sector_skies[1]
		var s2: Dictionary = sector_skies[2]
		var s3: Dictionary = sector_skies[3]
		var s1_to_s3_gal := Vector2(float(s1["gal_nx"]) - float(s3["gal_nx"]), float(s1["gal_ny"]) - float(s3["gal_ny"])).length()
		_check(float(s1["gal_enabled"]) > 0.5 and is_zero_approx(float(s2["gal_enabled"])) and float(s3["gal_enabled"]) > 0.5
			and s1_to_s3_gal > 0.30 and absf(float(s1["gal_aspect"]) - float(s3["gal_aspect"])) > 0.02,
			"sectors 1/2/3 vary galaxy presence, screen slot (s1-s3 dist=%.2f) and aspect (%.2f vs %.2f)" % [
				s1_to_s3_gal, float(s1["gal_aspect"]), float(s3["gal_aspect"])])

	# Standard rollout (Sector I boneyard vs Sector II world vs Sector III frontier) + per-seed variation.
	var rollout_setting := SKY.setting({"rock": "stone", "planet": 3}, "meridian", "open", false, 0)
	var rollout_b_up: Vector3 = (rollout_setting["band_n"] as Vector3).normalized()
	var r1 := SKY.campaign_map_sky_composition(int(rollout_setting["seed"]), 1, "boneyard", 101, rollout_setting, Map3D.CAM_DIR, 36.0)
	var r2 := SKY.campaign_map_sky_composition(int(rollout_setting["seed"]), 2, "world", 202, rollout_setting, Map3D.CAM_DIR, 36.0)
	var r3 := SKY.campaign_map_sky_composition(int(rollout_setting["seed"]), 3, "frontier", 303, rollout_setting, Map3D.CAM_DIR, 36.0)
	var r1_alt := SKY.campaign_map_sky_composition(int(rollout_setting["seed"]), 1, "frontier", 9991, rollout_setting, Map3D.CAM_DIR, 36.0)
	var r1_alt2 := SKY.campaign_map_sky_composition(int(rollout_setting["seed"]), 1, "frontier", 4242, rollout_setting, Map3D.CAM_DIR, 36.0)
	var rollout_planes_aligned := true
	for r_comp: Dictionary in [r1, r2, r3, r1_alt, r1_alt2]:
		var r_rot: Basis = r_comp["map_neb_rot"]
		var r_pn: Vector4 = r_comp["map_plane_n"]
		var r_axis := Vector3(r_pn.x, r_pn.y, r_pn.z)
		var r_exp: Vector3 = (r_rot.transposed() * rollout_b_up).normalized()
		if absf(r_pn.w) >= 1e-5 or r_axis.distance_to(r_exp) >= 1e-4:
			rollout_planes_aligned = false
	_check(r1["companion"] == "P1" and r2["companion"] == "" and r3["companion"] == "P1"
		and rollout_planes_aligned
		and r1["slot_id"] != r3["slot_id"]
		and absf(float(r1["plane_roll_deg"]) - float(r2["plane_roll_deg"])) > 35.0
		and absf(float(r2["plane_roll_deg"]) - float(r3["plane_roll_deg"])) > 35.0
		and absf(float(r1["neb_yaw_deg"]) - float(r2["neb_yaw_deg"])) > 65.0
		and absf(float(r2["neb_yaw_deg"]) - float(r3["neb_yaw_deg"])) > 55.0
		and not (r1_alt["map_neb_rot"] as Basis).is_equal_approx(r1_alt2["map_neb_rot"] as Basis),
		"standard rollout (boneyard -> world -> frontier) and run seeds produce unmistakable sky/galaxy variety with exact great-circle plane alignment")


func _check_modes_and_compatibility(svc: MockRendererBake) -> void:
	# 1. VS_SKY_HDR_BAKE=0 forces RGBA8 cleanly and still shares cache key with battles.
	OS.set_environment("VS_SKY_HDR_BAKE", "0")
	svc.renderer = "forward_plus"
	var c8 = _make_campaign(2)
	var ui8 = UI.new()
	ui8.map_quality = "high"
	root.add_child(ui8)
	ui8.bind(c8)
	var chart8 = ui8.map3d
	chart8.set_quality("high")
	await process_frame
	chart8.sync()
	await _wait_map(chart8)
	var sky_bakes_8 := svc.sky_raster_calls
	var bw8 := await _battle_world_for(c8.RUN, 2, "max")
	_check(not chart8.sector_world._sky_hdr_enabled()
		and chart8.sector_world.sky_bake_format == Image.FORMAT_RGBA8
		and bw8.sky_bake_key == chart8.sector_world.sky_bake_key
		and svc.sky_raster_calls == sky_bakes_8,
		"VS_SKY_HDR_BAKE=0 forces RGBA8 and shares battle cache key with 0 duplicate bakes")
	bw8.queue_free()

	# 2. reduce_flashing and reduce_motion modes + map-local clock isolation on High quality.
	var smat8: ShaderMaterial = chart8.sector_world._sky_mat
	var peak_normal := float(smat8.get_shader_parameter("hs_ring_peak"))
	var mats8: Dictionary = chart8._sun_body["materials"]
	var disc_mat: ShaderMaterial = mats8["disc"]
	var soft_mat: ShaderMaterial = mats8["disc_soft"]
	var haze_mats: Array = mats8["haze"]
	var lens_mat: ShaderMaterial = mats8["lens"]
	var arc_normal := float(lens_mat.get_shader_parameter("arc_gain"))
	var photon_normal := float(lens_mat.get_shader_parameter("photon"))
	var sun_body_mats: Array[ShaderMaterial] = [disc_mat, soft_mat, lens_mat]
	for hm in haze_mats:
		sun_body_mats.append(hm as ShaderMaterial)
	_check(is_equal_approx(float(smat8.get_shader_parameter("use_local_t")), 1.0)
		and is_zero_approx(float(smat8.get_shader_parameter("local_t")))
		and haze_mats.size() == 2
		and sun_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("use_local_t")), 1.0)),
		"High quality campaign map sky (local_t=0.0) and 3D Hollow Sun enable map-local clock (use_local_t=1.0)")
	var saved_scene_t: Variant = RenderingServer.global_shader_parameter_get(&"scene_t")
	RenderingServer.global_shader_parameter_set(&"scene_t", 123.45)
	var t_before := float(lens_mat.get_shader_parameter("local_t"))
	chart8._live_frame(0.5)
	chart8._live_frame(0.25)
	chart8._live_frame(0.4)
	var scene_t_after_normal: Variant = RenderingServer.global_shader_parameter_get(&"scene_t")
	var global_unchanged_normal := scene_t_after_normal == null or is_equal_approx(float(scene_t_after_normal), 123.45)
	_check(global_unchanged_normal
		and sun_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), t_before + 1.15))
		and is_zero_approx(float(smat8.get_shader_parameter("local_t"))),
		"multiple normal-motion _live_frame steps advance 3D Hollow Sun local_t while sky local_t stays fixed at 0.0 and global scene_t is untouched")
	smat8.set_shader_parameter("local_t", 42.25)
	chart8._sync_map_shader_time()
	chart8._live_frame(0.25)
	var sky_local_sentinel_preserved := is_equal_approx(float(smat8.get_shader_parameter("local_t")), 42.25)
	smat8.set_shader_parameter("local_t", 0.0)
	_check(not chart8.sector_world.has_method("set_sky_local_time")
		and sky_local_sentinel_preserved
		and sun_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), t_before + 1.40)),
		"_sync_map_shader_time and _live_frame never write _sky_mat local_t or dirty the sky radiance cubemap")
	_check_moving_camera_pan(chart8, "High quality")
	smat8.set_shader_parameter("hs_spin_offset", 9.5)
	smat8.set_shader_parameter("hs_ring_peak", 7.25)
	chart8._sync_accessibility()
	var acc_noop_preserved := is_equal_approx(float(smat8.get_shader_parameter("hs_spin_offset")), 9.5) \
		and is_equal_approx(float(smat8.get_shader_parameter("hs_ring_peak")), 7.25)
	smat8.set_shader_parameter("hs_spin_offset", 0.0)
	smat8.set_shader_parameter("hs_ring_peak", peak_normal)
	_check(acc_noop_preserved,
		"unchanged _sync_accessibility leaves _sky_mat uniforms untouched without dirtying the sky")
	chart8.set_accessibility(true, true)
	_check(is_equal_approx(float(smat8.get_shader_parameter("hs_spin_speed")), 0.0)
		and is_zero_approx(float(smat8.get_shader_parameter("hs_spin_offset")))
		and is_equal_approx(float(smat8.get_shader_parameter("hs_ring_peak")), peak_normal * 0.88)
		and is_equal_approx(float(lens_mat.get_shader_parameter("spin")), 0.0)
		and is_equal_approx(float(lens_mat.get_shader_parameter("arc_gain")), arc_normal * 0.88)
		and is_equal_approx(float(lens_mat.get_shader_parameter("photon")), photon_normal * 0.88),
		"reduce_motion + reduce_flashing stop spin and dim photon/arc peaks by 0.88 on sky and 3D Hollow Sun")
	var rot_frozen: float = chart8._debris.rotation.y
	var frozen_local_t := float(lens_mat.get_shader_parameter("local_t"))
	# Simulate flagship_podium.gd / fx.step(dt) advancing global scene_t while the map stays live behind the shipyard.
	RenderingServer.global_shader_parameter_set(&"scene_t", 777.25)
	chart8._live_frame(0.5)
	chart8._live_frame(0.75)
	var scene_t_after_rm: Variant = RenderingServer.global_shader_parameter_get(&"scene_t")
	var global_unchanged_rm := scene_t_after_rm == null or is_equal_approx(float(scene_t_after_rm), 777.25)
	_check(is_equal_approx(chart8._debris.rotation.y, rot_frozen)
		and global_unchanged_rm
		and is_zero_approx(float(smat8.get_shader_parameter("local_t")))
		and sun_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), frozen_local_t)),
		"reduce_motion freezes _debris, sky local_t and 3D Hollow Sun local_t even when external FX mutates global scene_t")
	chart8.set_accessibility(false, false)
	_check(float(smat8.get_shader_parameter("hs_spin_speed")) > 0.0
		and is_zero_approx(float(smat8.get_shader_parameter("hs_spin_offset")))
		and is_equal_approx(float(smat8.get_shader_parameter("hs_ring_peak")), peak_normal)
		and is_equal_approx(float(lens_mat.get_shader_parameter("arc_gain")), arc_normal),
		"clearing reduce_motion + reduce_flashing restores spin and peak levels cleanly")

	# 3. Low quality mode on live Map3D (skips screen-space lens & haze, keeps core + shared disc + BH_LENSED fallback).
	OS.unset_environment("VS_SKY_HDR_BAKE")
	ui8.map_quality = "low"
	chart8.set_quality("low")
	chart8.sync()
	await _wait_map(chart8)
	var low_smat: ShaderMaterial = chart8.sector_world._sky_mat
	var low_mats: Dictionary = chart8._sun_body.get("materials", {})
	var low_disc: ShaderMaterial = low_mats.get("disc", null) as ShaderMaterial
	var low_soft: ShaderMaterial = low_mats.get("disc_soft", null) as ShaderMaterial
	var low_lens: ShaderMaterial = low_mats.get("low_lens", null) as ShaderMaterial
	var low_body_mats: Array[ShaderMaterial] = []
	if low_disc != null: low_body_mats.append(low_disc)
	if low_soft != null: low_body_mats.append(low_soft)
	if low_lens != null: low_body_mats.append(low_lens)
	_check(int(low_smat.get_shader_parameter("hs_quality")) == 0
		and is_equal_approx(float(low_smat.get_shader_parameter("gas_detail_k")), 0.0)
		and chart8.vp.positional_shadow_atlas_size == 0
		and chart8._sun_body.get("lens") == null
		and low_body_mats.size() == 3
		and low_lens != null and low_lens.shader != null and low_lens.shader.code == MapShaders.BH_LENSED
		and is_equal_approx((chart8._sun_body["core"].mesh as SphereMesh).radius, Map3D.SUN_R * float(chart8.sys.approach["sun_scale"])),
		"low quality disables gas detail, shadows and screen-copy lens while keeping shared core, disc and BH_LENSED fallback")
	var low_t0 := float(low_lens.get_shader_parameter("local_t"))
	chart8._live_frame(0.5)
	chart8._live_frame(0.25)
	_check(is_equal_approx(float(low_smat.get_shader_parameter("use_local_t")), 1.0)
		and is_zero_approx(float(low_smat.get_shader_parameter("local_t")))
		and low_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("use_local_t")), 1.0))
		and low_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), low_t0 + 0.75)),
		"low quality normal-motion _live_frame advances disc, disc_soft and low_lens local_t while sky local_t stays fixed at 0.0")
	low_smat.set_shader_parameter("local_t", 19.75)
	chart8._sync_map_shader_time()
	chart8._live_frame(0.25)
	var low_sky_sentinel_preserved := is_equal_approx(float(low_smat.get_shader_parameter("local_t")), 19.75)
	low_smat.set_shader_parameter("local_t", 0.0)
	_check(low_sky_sentinel_preserved
		and low_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), low_t0 + 1.0)),
		"low quality _sync_map_shader_time and _live_frame never write _sky_mat local_t")
	_check_moving_camera_pan(chart8, "Low quality")
	chart8.set_accessibility(true, true)
	var low_base_gain := float(low_lens.get_meta("base_gain", 1.0))
	var low_frozen_t := float(low_lens.get_shader_parameter("local_t"))
	RenderingServer.global_shader_parameter_set(&"scene_t", 912.5)
	chart8._live_frame(0.5)
	chart8._live_frame(0.4)
	var scene_t_after_low: Variant = RenderingServer.global_shader_parameter_get(&"scene_t")
	var global_unchanged_low := scene_t_after_low == null or is_equal_approx(float(scene_t_after_low), 912.5)
	_check(is_equal_approx(float(low_lens.get_shader_parameter("spin")), 0.0)
		and is_equal_approx(float(low_lens.get_shader_parameter("gain")), low_base_gain * 0.88)
		and is_equal_approx(float(low_smat.get_shader_parameter("use_local_t")), 1.0)
		and is_zero_approx(float(low_smat.get_shader_parameter("local_t")))
		and low_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("use_local_t")), 1.0))
		and low_body_mats.all(func(m: ShaderMaterial) -> bool: return is_equal_approx(float(m.get_shader_parameter("local_t")), low_frozen_t))
		and global_unchanged_low,
		"low quality fallback respects reduce_motion, reduce_flashing and isolated local_t across sky, disc, disc_soft and low_lens")
	RenderingServer.global_shader_parameter_set(&"scene_t", float(saved_scene_t) if saved_scene_t != null else 0.0)
	ui8.queue_free()
	await process_frame
	await process_frame

	# 4. gl_compatibility renderer fallback: RGBA8 bake key parity between map and battle, zero duplicate bakes.
	OS.unset_environment("VS_SKY_HDR_BAKE")
	svc.renderer = "gl_compatibility"
	var run_compat := {"sector": 3, "map": {"fac": "eclipse", "biome": {"rock": "carbon", "planet": 6}, "cols": []}}
	var env_c := Environment.new()
	var map_w = World.new()
	root.add_child(map_w)
	map_w.build_campaign_map_sky(env_c, run_compat, {"bake_quality": "low", "quality": "low", "fov": 36.0, "backdrop_k": Map3D.BACKDROP_K})
	await map_w.wait_ready()
	var compat_bakes_before := svc.sky_raster_calls
	var bat_w := await _battle_world_for(run_compat, 3, "low")
	_check(map_w.sky_bake_format == Image.FORMAT_RGBA8
		and bat_w.sky_bake_format == Image.FORMAT_RGBA8
		and map_w.sky_bake_key == bat_w.sky_bake_key
		and svc.sky_raster_calls == compat_bakes_before
		and _dims_visible_sky(env_c, Map3D.BACKDROP_K),
		"gl_compatibility falls back to RGBA8 and shares cache key between map and battle with 0 duplicate bakes")
	_check(bat_w._sky_mat != null and bat_w._sky_mat.get_shader_parameter("visible_gain") == null,
		"a battle never sets visible_gain, so its sky keeps the shader's 1.0")
	map_w.queue_free()
	bat_w.queue_free()
	await process_frame

	# 5. Deep space region keeps neb_gain = 0.0, gas_detail_k = 0.0 and map_cohesion = 0.0 while sharing the sector bake cache key.
	svc.renderer = "forward_plus"
	var run_deep := {"sector": 2, "map": {"fac": "glasswrights", "region": "deep", "biome": {"rock": "ice", "planet": 4}, "cols": []}}
	var env_d := Environment.new()
	var map_wd = World.new()
	root.add_child(map_wd)
	map_wd.build_campaign_map_sky(env_d, run_deep, {"bake_quality": "max", "quality": "high", "fov": 36.0, "backdrop_k": Map3D.BACKDROP_K})
	await map_wd.wait_ready()
	var dmat: ShaderMaterial = env_d.sky.sky_material as ShaderMaterial
	_check(dmat != null and is_zero_approx(float(dmat.get_shader_parameter("neb_gain")))
		and is_zero_approx(float(dmat.get_shader_parameter("gas_detail_k")))
		and is_zero_approx(float(dmat.get_shader_parameter("map_cohesion")))
		and float(dmat.get_shader_parameter("map_sun_glow")) > 0.0
		and float(dmat.get_shader_parameter("gal_enabled")) > 0.5,
		"deep region sets neb_gain=0, gas_detail_k=0 and map_cohesion=0 while keeping subtle sun glow, P1 galaxy and ST-B stars")
	map_wd.queue_free()
	await process_frame

	# 6. Defensive guards from PR #3574 review: non-Vector3 cam_dir, freed camera in sky_direction, shell without settings.
	var env_guard := Environment.new()
	var map_wg = World.new()
	root.add_child(map_wg)
	var lm_guard: Dictionary = map_wg.build_campaign_map_sky(env_guard, run_deep, {
		"bake": false,
		"prime_planet": false,
		"cam_dir": "not_a_vector",
	})
	_check(not lm_guard.is_empty() and env_guard.sky != null,
		"build_campaign_map_sky safely falls back when cam_dir is not a Vector3")
	var sys_guard := MapSystem.new()
	sys_guard.sky_direction(null, env_guard)
	_check(true, "MapSystem.sky_direction safely ignores null Camera3D instances")
	var fake_main := Node.new()
	fake_main.name = "Main"
	root.add_child(fake_main)
	var c_shell = _make_campaign(1)
	var ui_shell = UI.new()
	ui_shell.map_quality = "high"
	root.add_child(ui_shell)
	ui_shell.bind(c_shell)
	var chart_shell = ui_shell.map3d
	chart_shell.set_quality("high")
	await process_frame
	chart_shell.sync()
	var loaded_shell := await _wait_map(chart_shell)
	var saved_cam = chart_shell.cam
	var dead_cam := Camera3D.new()
	chart_shell.cam = dead_cam
	dead_cam.free()
	chart_shell._sync_sky_direction()
	chart_shell.cam = saved_cam
	_check(loaded_shell and not chart_shell._reduce_motion() and not chart_shell._reduce_flashing(),
		"Map3D safely handles a Main shell node lacking settings and a freed Camera3D in _sync_sky_direction")
	ui_shell.queue_free()
	fake_main.queue_free()
	map_wg.queue_free()
	await process_frame
	await process_frame

	# 7. Codex sol PR #3574 technical review invariants:
	# (a) map3d.gd never mutates global scene_t, never writes _sky_mat per frame, and default battle Hollow Sun keeps use_local_t = 0.0.
	var map3d_src := FileAccess.get_file_as_string("res://ui/campaign/map3d.gd")
	var map_sys_src := FileAccess.get_file_as_string("res://ui/campaign/map3d_system.gd")
	var world_src := FileAccess.get_file_as_string("res://world/world.gd")
	_check(not map3d_src.is_empty() and not map_sys_src.is_empty() and not world_src.is_empty()
		and not map3d_src.contains("scene_t")
		and not map3d_src.contains("global_shader_parameter_set")
		and not map_sys_src.contains("global_shader_parameter_set"),
		"map3d.gd and map3d_system.gd never reference or mutate global shader parameter scene_t")
	var sync_time_body := _extract_func_body(map3d_src, "func _sync_map_shader_time(")
	_check(not sync_time_body.is_empty()
		and sync_time_body.contains("World.set_hollow_sun_time(")
		and not sync_time_body.contains("sector_world")
		and not sync_time_body.contains("_sky_mat")
		and not sync_time_body.contains("sky_material")
		and not sync_time_body.contains("set_sky_local_time")
		and not map3d_src.contains("set_sky_local_time")
		and not map_sys_src.contains("set_sky_local_time")
		and not world_src.contains("set_sky_local_time"),
		"_sync_map_shader_time updates only the 3D Hollow Sun body and never calls set_sky_local_time or dirties _sky_mat")
	var live_frame_body := _extract_func_body(map3d_src, "func _live_frame(")
	var fit_body := _extract_func_body(map3d_src, "func _fit(")
	var build_body := _extract_func_body(map3d_src, "func _build(")
	_check(not live_frame_body.is_empty()
		and not live_frame_body.contains("_sync_sky_direction")
		and not live_frame_body.contains("sky_direction")
		and not live_frame_body.contains("sky_material")
		and not live_frame_body.contains("_sky_mat")
		and not live_frame_body.contains("map_sun_dir")
		and not fit_body.is_empty()
		and not fit_body.contains("_sync_sky_direction")
		and not fit_body.contains("sky_direction")
		and not build_body.is_empty()
		and build_body.contains("_sync_sky_direction()"),
		"_live_frame and _fit never call _sync_sky_direction or touch sky_material; _build locks map_sun_dir once per sector")
	var shared_lens_code := HS.shared_lens_shader(WS.LENS)
	_check(shared_lens_code.contains("uniform float use_local_t = 0.0;")
		and shared_lens_code.contains("float t = use_local_t > 0.5 ? local_t : scene_t;")
		and shared_lens_code.contains("sin(t * 0.7)")
		and not shared_lens_code.contains("sin(scene_t * 0.7)"),
		"shared Hollow Sun lens shader routes pulse and arc flow through map-local clock override")
	var battle_holder := Node3D.new()
	root.add_child(battle_holder)
	var battle_hs := World.build_hollow_sun_body(battle_holder, Vector3.ZERO, 15.0, {"quality": "high"})
	var battle_lens: ShaderMaterial = battle_hs["materials"]["lens"]
	var battle_disc: ShaderMaterial = battle_hs["materials"]["disc"]
	var battle_lens_local: Variant = battle_lens.get_shader_parameter("use_local_t") if battle_lens != null else null
	var battle_disc_local: Variant = battle_disc.get_shader_parameter("use_local_t") if battle_disc != null else null
	_check(battle_lens != null and battle_disc != null
		and (battle_lens_local == null or is_zero_approx(float(battle_lens_local)))
		and (battle_disc_local == null or is_zero_approx(float(battle_disc_local))),
		"default battle/podium Hollow Sun keeps use_local_t=0.0 so battles stay on global scene_t")
	battle_holder.queue_free()
	await process_frame

	# (c) world_sky.gd map_sky_atmosphere() uses baked neb_tex texture sampling and zero procedural noise calls.
	var sky_code: String = SKY.SKY_PREVIEW
	var fn_start := sky_code.find("void map_sky_atmosphere(")
	var fn_body := ""
	if fn_start >= 0:
		var brace_start := sky_code.find("{", fn_start)
		var depth := 0
		for idx in range(brace_start, sky_code.length()):
			var ch := sky_code.substr(idx, 1)
			if ch == "{":
				depth += 1
			elif ch == "}":
				depth -= 1
				if depth == 0:
					fn_body = sky_code.substr(fn_start, idx - fn_start + 1)
					break
	_check(not fn_body.is_empty()
		and sky_code.contains("textureLod(neb_tex,")
		and fn_body.contains("sample_neb_blur(")
		and fn_body.contains("has_neb <= 0.5")
		and not fn_body.contains("preview_veil_field")
		and not fn_body.contains("gas_vn3")
		and not fn_body.contains("sh31")
		and not fn_body.contains("sh33"),
		"world_sky.gd map_sky_atmosphere() drives bridge and scatter from baked neb_tex with zero procedural noise")
	var prod_sky := Shader.new()
	prod_sky.code = SKY.SKY
	var prod_uniform_names: Array[String] = []
	for u in prod_sky.get_shader_uniform_list():
		prod_uniform_names.append(String(u.get("name", "")))
	_check(SKY.SKY == SKY.SKY_HEADER + SKY.SKY_BODY
		and not SKY.SKY.contains("d_neb")
		and not SKY.SKY.contains("map_cohesion")
		and not SKY.SKY.contains("map_sun_glow")
		and not SKY.SKY.contains("map_gal_soft")
		and not SKY.SKY.contains("map_neb_rot")
		and not SKY.SKY.contains("map_plane_n")
		and not SKY.SKY.contains("map_plane_width")
		and not SKY.SKY.contains("map_sky_atmosphere")
		and not SKY.SKY.contains("use_local_t")
		and not SKY.SKY.contains("local_t")
		and SKY.SKY.contains("vec2 uv = vec2(atan(d_sample.x, -d_sample.z) / 6.28318530718 + 0.5, atan(length(d_sample.xz), d_sample.y) / 3.14159265359);")
		and SKY.SKY.contains("float y = dot(d_sample, band_n);")
		and SKY.SKY_PREVIEW.contains("d_neb = normalize(map_neb_rot * d_sample);")
		and SKY.SKY_PREVIEW.contains("vec2 uv = vec2(atan(d_neb.x, -d_neb.z) / 6.28318530718 + 0.5, atan(length(d_neb.xz), d_neb.y) / 3.14159265359);")
		and SKY.SKY_PREVIEW.contains("float y = dot(d_neb, band_n);")
		and not prod_uniform_names.has("map_cohesion")
		and not prod_uniform_names.has("map_sun_glow")
		and not prod_uniform_names.has("map_gal_soft")
		and not prod_uniform_names.has("map_neb_rot")
		and not prod_uniform_names.has("map_plane_n")
		and not prod_uniform_names.has("map_plane_width")
		and not prod_uniform_names.has("use_local_t")
		and not prod_uniform_names.has("local_t"),
		"production SKY source and uniforms remain literally untouched while map orientation and cohesion are isolated to SKY_PREVIEW")

	# (d) Contested world & battle map planet night lights: zero pinpoint/quantized static dots, integrated cloud-masked glow.
	_check(not MapShaders.PLANET.contains("step(0.74, mn3(")
		and not MapShaders.briefing_world().contains("step(0.74, mn3(")
		and MapShaders.briefing_world().contains("city_halo")
		and MapShaders.briefing_world().contains("city_limb")
		and MapShaders.briefing_world().contains("under_cloud")
		and MapShaders.briefing_clouds().contains("mix(0.55, 0.74, day)"),
		"campaign map planet shaders replace binary pinpoint specks with integrated cloud-masked night glow")
	_check(not PL.BAKE_BODY.contains("hh(floor(d * 900.0))")
		and PL.BAKE_BODY.contains("artery_ridge")
		and PL.BOARD_SURFACE.contains("city_blur")
		and PL.BOARD_SURFACE.contains("city_limb")
		and PL.BOARD_SURFACE.contains("cloud_diff")
		and PL.SPHERE.contains("city_blur")
		and PL.SPHERE.contains("city_limb")
		and PL.SPHERE.contains("cloud_diff"),
		"battle map planet shaders (BAKE_BODY, BOARD_SURFACE, SPHERE) replace quantized dot static with integrated scatter and cloud occlusion")

	_check_graphics_guards_4282()


# Issue 4282: the dim touches only the picture. background_energy_multiplier would take the reflections down twice over.
func _dims_visible_sky(env: Environment, gain: float) -> bool:
	var mat := env.sky.sky_material as ShaderMaterial if env.sky != null else null
	var set_gain: Variant = mat.get_shader_parameter("visible_gain") if mat != null else null
	return set_gain != null and is_equal_approx(float(set_gain), gain) and is_equal_approx(env.background_energy_multiplier, 1.0)


# A shader that does not compile lists no uniforms here, and its error also fails the logged error check at the end.
func _check_graphics_guards_4282() -> void:
	var skies := {"SKY": SKY.SKY, "SKY_PREVIEW": SKY.SKY_PREVIEW}
	for sky_name: String in skies:
		var code: String = skies[sky_name]
		_check(_uniform_names(code).has("visible_gain") and code.contains("uniform float visible_gain = 1.0;")
			and code.count("COLOR = ") == 1 and code.contains("COLOR = col * (AT_CUBEMAP_PASS ? 1.0 : visible_gain);"),
			"%s compiles and applies visible_gain to the picture, never the reflection cubemap" % sky_name)
	var guard := "return dot(v, v) > 1e-20 ? normalize(v) : n;"
	var bumps := {"world rock": WR.ROCK_SHADER, "backdrop rock": WS.ROCK, "map hull": MapShaders.HULL,
		"map radiator": MapShaders.RADIATOR, "map rock": MapShaders.ROCK_HI}
	for bump_name: String in bumps:
		var code: String = bumps[bump_name]
		_check(not _uniform_names(code).is_empty() and code.count("vec3 bump_normal(") == 1 and code.contains(guard),
			"%s shader compiles and an edge-on face keeps its normal instead of a NaN" % bump_name)
	for lens_code: String in [WS.LENS, HS.shared_lens_shader(WS.LENS)]:
		_check(_uniform_names(lens_code).has("disc_basis") and not lens_code.contains("normalize(cross(")
			and lens_code.contains("A = length(A) > 1e-4 ? normalize(A) : normalize(disc_basis[0]);"),
			"the dead star lens compiles and keeps a real axis when seen straight down the disc's axis")


func _uniform_names(code: String) -> Array:
	var sh := Shader.new()
	sh.code = code
	return sh.get_shader_uniform_list().map(func(u: Dictionary) -> String: return str(u["name"]))


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var had_hdr := OS.has_environment("VS_SKY_HDR_BAKE")
	var old_hdr := OS.get_environment("VS_SKY_HDR_BAKE")
	var had_cache := OS.has_environment("VS_WORLD_CACHE")
	var old_cache := OS.get_environment("VS_WORLD_CACHE")
	var folder := OS.get_temp_dir().path_join("campaign_map_sky_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(folder)
	OS.set_environment("VS_WORLD_CACHE", folder)

	var errors := ErrorCapture.new()
	OS.add_logger(errors)

	var svc := MockRendererBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)

	print("=== campaign_map_sky_check (issues #3114, #3539, #1502) ===")
	var bay_setting := {}
	for fac in ["sunward", "glasswrights", "meridian", "eclipse", "chorus", "hullbreakers"]:
		var bay := World.new()
		root.add_child(bay)
		var env := Environment.new()
		bay.build_bay_sky(env, {"sector": 3, "map": {"fac": fac, "biome": {"rock": "iron"}}}, Vector3.UP, 1080)
		if bay_setting.is_empty():
			bay_setting = bay.setting.duplicate(true)
		_check(bay.setting == bay_setting and World.BAY_SKY_GAIN < 0.5 and _dims_visible_sky(env, World.BAY_SKY_GAIN)
			and int(bay._sky_mat.get_shader_parameter("hs_stage")) == 3, "dim bay sky with full reflections, independent of %s sector" % fac)
		bay.free()
	await _check_live_sectors(svc)
	await _check_modes_and_compatibility(svc)

	BAKE.clear_static()
	World.clear_static()
	svc.queue_free()
	await process_frame
	await process_frame

	OS.remove_logger(errors)
	_check(errors.lines.is_empty(), "zero Godot engine or runtime errors during campaign map sky checks (%d errors)" % errors.lines.size())
	for line in errors.lines:
		printerr("  LOGGED ERROR: " + line)

	if had_hdr: OS.set_environment("VS_SKY_HDR_BAKE", old_hdr)
	else: OS.unset_environment("VS_SKY_HDR_BAKE")
	if had_cache: OS.set_environment("VS_WORLD_CACHE", old_cache)
	else: OS.unset_environment("VS_WORLD_CACHE")
	for f in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(f))
	DirAccess.remove_absolute(folder)

	if _failures == 0:
		print("PASS: campaign_map_sky_check")
		quit(0)
	else:
		printerr("FAIL: campaign_map_sky_check (%d failures)" % _failures)
		quit(1)
