extends SceneTree
## Ready-to-drop headless Godot 4.7.2 check: Hollow Sun S3 finale edges.
## Drop-in target: res://world/test/finale_edges_ready_check.gd
## Covers:
##   1. World.playable_well_profile() across S1, S2, S3 (plus boundary stages 0 and 4).
##   2. World.dead_star() / build_hollow_sun_body() finale_crown gate (S3 battle vs remnant, map_stage, low quality, missing art).
##   3. World._finale_rim_caps() normal vs Reduce Flashing, high vs low, core_r <= 0, and live set_hollow_sun_accessibility() toggles.
##   4. Campaign Map (MapSystem.hollow_sun S1-S3), Flagship Podium (build_hollow_sun_backdrop), Effects Gallery (build_gallery),
##      and direct World.build() S2 vs S3 isolation + dawn ramp / accessibility interaction.
##   5. Campaign Sector 3 finale boss launch, retreat refusal, pre-claim victory reload, abandon protection,
##      unified victory payoff claim, retired pick compatibility, and _finale_paid double-claim rejection.
## Run (once dropped into godot/world/test/):
##   godot --headless --path godot --script res://world/test/finale_edges_ready_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const World := preload("res://world/world.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const Look := preload("res://render/look.gd")
const MapSystem := preload("res://ui/campaign/map3d_system.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails: int = 0
var passed: int = 0


func _init() -> void:
	GUARD.arm(self, "finale_edges_ready_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		passed += 1
		print("PASS: " + msg)
	else:
		fails += 1
		print("FAIL: " + msg)


func _mat_param(body: Dictionary, mat_key: String, param: String) -> Variant:
	var mats_v: Variant = body.get("materials", {})
	if not (mats_v is Dictionary):
		return null
	var mats: Dictionary = mats_v as Dictionary
	var m_v: Variant = mats.get(mat_key, null)
	if not (m_v is ShaderMaterial):
		return null
	return (m_v as ShaderMaterial).get_shader_parameter(param)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_check_playable_well_profile()
	_check_finale_rim_caps()
	await _check_dead_star_gate()
	await _check_scene_isolation()
	await _check_direct_world_s2_vs_s3()
	_check_finale_campaign_edges()
	StaticCaches.clear_all()
	print("finale_edges_ready_check: %s (%d passed, %d failed)" % [
		"PASS" if fails == 0 else "FAIL", passed, fails
	])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 1. playable_well_profile S1 / S2 / S3
func _check_playable_well_profile() -> void:
	var base_unit: float = 15.0 * float(HS.DEFAULT_SIZE_SCALE)
	for stage: int in [0, 1, 2, 3, 4]:
		var prof: Dictionary = World.playable_well_profile(stage)
		var is_s3: bool = stage >= 3
		var want_scale: float = 1.4 if is_s3 else 0.9
		var want_r: float = base_unit * want_scale
		var want_drop: float = 12.0 + 1.05 * want_r
		var got_scale: float = float(prof.get("scale", 0.0))
		var got_r: float = float(prof.get("core_r", 0.0))
		var got_drop: float = float(prof.get("drop", 0.0))
		var got_tilt: float = float(prof.get("tilt_deg", 0.0))
		var got_roll: float = float(prof.get("roll_deg", 0.0))
		var got_remnant: bool = bool(prof.get("remnant", false))
		var got_floor: float = float(prof.get("hull_floor", 0.0))
		var got_crown: bool = bool(prof.get("finale_crown", false))
		_check(
			is_equal_approx(got_scale, want_scale)
			and is_equal_approx(got_r, want_r)
			and is_equal_approx(got_drop, want_drop)
			and is_equal_approx(got_tilt, -12.0)
			and is_equal_approx(got_roll, 6.0)
			and got_remnant == (not is_s3)
			and is_equal_approx(got_floor, -10.0)
			and got_crown == is_s3,
			"playable_well_profile(%d): scale=%.2f core_r=%.1f drop=%.2f remnant=%s crown=%s" % [
				stage, got_scale, got_r, got_drop, str(got_remnant), str(got_crown)
			]
		)
	var p2: Dictionary = World.playable_well_profile(2)
	var p3: Dictionary = World.playable_well_profile(3)
	_check(
		float(p3.get("core_r", 0.0)) > float(p2.get("core_r", 0.0))
		and float(p3.get("drop", 0.0)) > float(p2.get("drop", 0.0)),
		"playable_well_profile: S3 Hollow Sun core_r and drop exceed S2 remnant"
	)


# ---------------------------------------------------------------- 2. _finale_rim_caps normal vs Reduce Flashing
func _check_finale_rim_caps() -> void:
	for bad_r: float in [0.0, -5.0]:
		var zcaps: Array[Vector4] = World._finale_rim_caps(bad_r, false, false)
		var zcaps_rf: Array[Vector4] = World._finale_rim_caps(bad_r, true, true)
		_check(
			zcaps.size() == 2 and zcaps[0] == Vector4.ZERO and zcaps[1] == Vector4.ZERO
			and zcaps_rf.size() == 2 and zcaps_rf[0] == Vector4.ZERO and zcaps_rf[1] == Vector4.ZERO,
			"_finale_rim_caps(%.1f): returns [ZERO, ZERO] for non-positive core_r" % bad_r
		)

	var core_r: float = 42.0
	var r0: float = core_r * 1.48
	var r1: float = core_r * 2.02
	var hi_norm: Array[Vector4] = World._finale_rim_caps(core_r, false, false)
	var hi_rf: Array[Vector4] = World._finale_rim_caps(core_r, true, false)
	var lo_norm: Array[Vector4] = World._finale_rim_caps(core_r, false, true)
	var lo_rf: Array[Vector4] = World._finale_rim_caps(core_r, true, true)

	_check(
		hi_norm[0].is_equal_approx(Vector4(r0, r1, 1.65 * 0.70, 0.65 * 0.70))
		and hi_norm[1].is_equal_approx(Vector4(r0, r1, 1.65 * 0.15, 0.65 * 0.15)),
		"_finale_rim_caps(42, normal, high): exact disc (0.70) and haze (0.15) caps"
	)
	_check(
		hi_rf[0].is_equal_approx(Vector4(r0, r1, 1.05 * 0.70, 0.53 * 0.70))
		and hi_rf[1].is_equal_approx(Vector4(r0, r1, 1.05 * 0.15, 0.53 * 0.15)),
		"_finale_rim_caps(42, reduce_flashing, high): tighter disc and haze caps"
	)
	_check(
		hi_rf[0].z < hi_norm[0].z and hi_rf[0].w < hi_norm[0].w
		and hi_rf[1].z < hi_norm[1].z and hi_rf[1].w < hi_norm[1].w,
		"_finale_rim_caps: Reduce Flashing strictly tightens inner and outer rim caps"
	)
	_check(
		lo_norm[0].is_equal_approx(Vector4(r0, r1, 1.65, 0.65))
		and lo_norm[1].is_equal_approx(Vector4(r0, r1, 0.0, 0.0))
		and lo_rf[0].is_equal_approx(Vector4(r0, r1, 1.05, 0.53))
		and lo_rf[1].is_equal_approx(Vector4(r0, r1, 0.0, 0.0)),
		"_finale_rim_caps(42, low): full disc share (1.0) and zero haze share (0.0)"
	)


# ---------------------------------------------------------------- 3. dead_star gate & live comfort toggles
func _check_dead_star_gate() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var compat: bool = RenderingServer.get_current_rendering_method() == "gl_compatibility"

	# 3a. Valid S3 finale gate: finale_crown=true, map_stage=0, remnant=false.
	var fin: Dictionary = World.build_hollow_sun_body(holder, Vector3.ZERO, 42.0, {
		"quality": "high",
		"finale_crown": true,
		"remnant": false,
		"map_stage": 0,
	})
	var fin_mats: Dictionary = fin.get("materials", {}) as Dictionary
	var exp_fin_caps: Array[Vector4] = World._finale_rim_caps(42.0, false, compat)
	var fin_rc_v: Variant = _mat_param(fin, "disc", "rim_cap")
	var fin_rc2_v: Variant = _mat_param(fin, "disc_soft", "rim_cap")
	var fin_dt_v: Variant = _mat_param(fin, "disc", "has_disc_tex")
	var fin_tex_v: Variant = _mat_param(fin, "disc", "disc_tex")
	_check(
		bool(fin_mats.get("finale_crown", false))
		and fin_rc_v is Vector4 and (fin_rc_v as Vector4).is_equal_approx(exp_fin_caps[0])
		and fin_rc2_v is Vector4 and (fin_rc2_v as Vector4).is_equal_approx(exp_fin_caps[0])
		and (is_zero_approx(float(fin_dt_v)) if compat else (is_equal_approx(float(fin_dt_v), 1.0) and fin_tex_v is Texture2D)),
		"dead_star gate: S3 finale enables finale_crown, rim_cap, and disc detail texture (compat=%s)" % str(compat)
	)
	if not compat:
		var lens_crown_v: Variant = _mat_param(fin, "lens", "crown_arch")
		var lens_caps_v: Variant = _mat_param(fin, "lens", "crown_caps")
		var lens_stage_v: Variant = _mat_param(fin, "lens", "map_stage")
		_check(
			bool(lens_crown_v)
			and int(lens_stage_v) == 0
			and lens_caps_v is Vector2 and (lens_caps_v as Vector2).is_equal_approx(Vector2(1.65, 2.15)),
			"dead_star gate: S3 finale lens sets crown_arch=true, map_stage=0, crown_caps=(1.65, 2.15)"
		)

	# 3b. Gate rejections: remnant=true, map_stage in [1,2,3], default finale_crown=false.
	var blocked_cases: Array = [
		["remnant=true", 27.0, {"quality": "high", "finale_crown": true, "remnant": true, "map_stage": 0}, 0],
		["map_stage=1", 11.0, {"quality": "high", "finale_crown": true, "remnant": false, "map_stage": 1}, 1],
		["map_stage=2", 11.0, {"quality": "high", "finale_crown": true, "remnant": false, "map_stage": 2}, 2],
		["map_stage=3", 11.0, {"quality": "high", "finale_crown": true, "remnant": false, "map_stage": 3}, 3],
		["default off", 42.0, {"quality": "high"}, 0],
	]
	for item_v: Variant in blocked_cases:
		var item: Array = item_v as Array
		var label: String = str(item[0])
		var radius: float = float(item[1])
		var opts: Dictionary = item[2] as Dictionary
		var want_ms: int = int(item[3])
		var b: Dictionary = World.build_hollow_sun_body(holder, Vector3.ZERO, radius, opts)
		var bm: Dictionary = b.get("materials", {}) as Dictionary
		var rc_v: Variant = _mat_param(b, "disc", "rim_cap")
		var dt_v: Variant = _mat_param(b, "disc", "has_disc_tex")
		var lens_ok: bool = true
		if not compat:
			lens_ok = (not bool(_mat_param(b, "lens", "crown_arch"))) and int(_mat_param(b, "lens", "map_stage")) == want_ms
		_check(
			not bool(bm.get("finale_crown", false))
			and rc_v is Vector4 and (rc_v as Vector4).is_equal_approx(Vector4.ZERO)
			and is_zero_approx(float(dt_v))
			and lens_ok,
			"dead_star gate rejects finale_crown when %s" % label
		)

	# 3c. Low quality and missing disc_detail_tex fallbacks keep finale_crown safe and procedural.
	var lo: Dictionary = World.build_hollow_sun_body(holder, Vector3.ZERO, 42.0, {
		"quality": "low",
		"finale_crown": true,
	})
	var lo_rc_v: Variant = _mat_param(lo, "disc", "rim_cap")
	var lo_mats: Dictionary = lo.get("materials", {}) as Dictionary
	var lo_haze: Array = lo_mats.get("haze", []) as Array
	_check(
		lo.get("lens", null) == null
		and lo_haze.is_empty()
		and bool(lo_mats.get("finale_crown", false))
		and is_zero_approx(float(_mat_param(lo, "disc", "has_disc_tex")))
		and _mat_param(lo, "disc", "disc_tex") == null
		and lo_rc_v is Vector4 and (lo_rc_v as Vector4).is_equal_approx(World._finale_rim_caps(42.0, false, true)[0]),
		"dead_star low quality: omits lens/haze, keeps procedural disc and low rim_cap"
	)

	var miss: Dictionary = World.build_hollow_sun_body(holder, Vector3.ZERO, 42.0, {
		"quality": "high",
		"finale_crown": true,
		"disc_detail_tex": null,
	})
	var miss_mats: Dictionary = miss.get("materials", {}) as Dictionary
	var miss_rc_v: Variant = _mat_param(miss, "disc", "rim_cap")
	_check(
		bool(miss_mats.get("finale_crown", false))
		and is_zero_approx(float(_mat_param(miss, "disc", "has_disc_tex")))
		and _mat_param(miss, "disc", "disc_tex") == null
		and miss_rc_v is Vector4 and (miss_rc_v as Vector4).is_equal_approx(exp_fin_caps[0]),
		"dead_star missing disc_detail_tex: falls back cleanly to procedural disc with rim_cap intact"
	)

	# 3d. Live set_hollow_sun_accessibility across all 4 (reduce_motion, reduce_flashing) states.
	var comfort_states: Array = [
		[false, false, 1.0, 1.0],
		[true, false, 3.0, 1.35],
		[false, true, 5.0, 1.70],
		[true, true, 7.0, 1.70],
		[false, false, 9.0, 1.0],
	]
	var toggle_ok: bool = true
	for st_v: Variant in comfort_states:
		var st: Array = st_v as Array
		var rm: bool = bool(st[0])
		var rf: bool = bool(st[1])
		var t_now: float = float(st[2])
		var dawn_k: float = float(st[3])
		World.set_hollow_sun_accessibility(fin, rm, rf, t_now, dawn_k)
		var ec: Array[Vector4] = World._finale_rim_caps(42.0, rf, compat)
		var d_rc_v: Variant = _mat_param(fin, "disc", "rim_cap")
		var d2_rc_v: Variant = _mat_param(fin, "disc_soft", "rim_cap")
		var d_spin: float = float(_mat_param(fin, "disc", "spin"))
		var d_ph: float = float(_mat_param(fin, "disc", "spin_phase"))
		var d2_ph: float = float(_mat_param(fin, "disc_soft", "spin_phase"))
		var want_spin: float = 0.0 if rm else float(fin_mats.get("base_spin", 0.35))
		toggle_ok = toggle_ok and d_rc_v is Vector4 and (d_rc_v as Vector4).is_equal_approx(ec[0]) \
			and d2_rc_v is Vector4 and (d2_rc_v as Vector4).is_equal_approx(ec[0]) \
			and is_equal_approx(d_spin, want_spin) and is_equal_approx(d_ph, d2_ph)
		if not compat:
			var haze_arr: Array = fin_mats.get("haze", []) as Array
			for hm_v: Variant in haze_arr:
				var hm: ShaderMaterial = hm_v as ShaderMaterial
				var h_rc_v: Variant = hm.get_shader_parameter("rim_cap")
				toggle_ok = toggle_ok and h_rc_v is Vector4 and (h_rc_v as Vector4).is_equal_approx(ec[1])
			var want_cc := Vector2(1.05, 1.35) if rf else Vector2(1.65, 2.15)
			var got_cc_v: Variant = _mat_param(fin, "lens", "crown_caps")
			var got_calm: float = float(_mat_param(fin, "lens", "calm"))
			var got_ag: float = float(_mat_param(fin, "lens", "arc_gain"))
			var want_ag: float = World._effective_arc_gain(float(fin_mats.get("base_arc_gain", 1.15)), rf, dawn_k)
			toggle_ok = toggle_ok and got_cc_v is Vector2 and (got_cc_v as Vector2).is_equal_approx(want_cc) \
				and is_equal_approx(got_calm, 1.0 if (rm or rf) else 0.0) \
				and is_equal_approx(got_ag, want_ag)
	_check(toggle_ok, "set_hollow_sun_accessibility: live toggles update rim_cap, crown_caps, calm, arc_gain, and synced spin_phase")

	holder.queue_free()
	await process_frame


# ---------------------------------------------------------------- 4. Campaign Map / Podium / Gallery isolation
func _check_scene_isolation() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var compat: bool = RenderingServer.get_current_rendering_method() == "gl_compatibility"

	# 4a. Campaign Map (MapSystem.hollow_sun across S1, S2, S3): never enables finale_crown or rim_cap.
	var sys := MapSystem.new()
	sys.rng = RandomNumberGenerator.new()
	sys.rng.seed = 5160
	sys.q = 1.0
	for stage: int in [1, 2, 3]:
		sys.set_sector(stage)
		var hs: Dictionary = sys.hollow_sun(holder, 5.0, {"stage": stage, "quality": "high"})
		var body: Dictionary = hs.get("body", {}) as Dictionary
		var bm: Dictionary = body.get("materials", {}) as Dictionary
		var rc_v: Variant = _mat_param(body, "disc", "rim_cap")
		var dt_v: Variant = _mat_param(body, "disc", "has_disc_tex")
		var oc_v: Variant = _mat_param(body, "disc", "outer_cap")
		var want_oc := Vector3.ZERO
		if stage == 3:
			want_oc = Vector3(28.0, 33.5, 0.30) if compat else Vector3(28.0, 33.5, 0.30 * 0.6)
		var lens_ok: bool = true
		if not compat:
			lens_ok = (not bool(_mat_param(body, "lens", "crown_arch"))) and int(_mat_param(body, "lens", "map_stage")) == stage
		_check(
			not bool(bm.get("finale_crown", false))
			and rc_v is Vector4 and (rc_v as Vector4).is_equal_approx(Vector4.ZERO)
			and is_zero_approx(float(dt_v))
			and oc_v is Vector3 and (oc_v as Vector3).is_equal_approx(want_oc)
			and lens_ok,
			"Campaign Map isolation S%d: finale_crown=false, rim_cap=ZERO, map_stage=%d, S3-only outer_cap" % [stage, stage]
		)

	# 4b. Flagship Podium (World.build_hollow_sun_backdrop): stays isolated from finale_crown.
	var wp := World.new()
	holder.add_child(wp)
	var penv := Environment.new()
	wp.build_hollow_sun_backdrop(penv, Vector3(0.0, 0.0, -80.0), 1.0, "high")
	var pbody: Dictionary = wp._dead_star_body
	var pmats: Dictionary = pbody.get("materials", {}) as Dictionary
	var prc_v: Variant = _mat_param(pbody, "disc", "rim_cap")
	var plens_ok: bool = true if compat else (not bool(_mat_param(pbody, "lens", "crown_arch")))
	_check(
		not pbody.is_empty()
		and not bool(pmats.get("finale_crown", false))
		and prc_v is Vector4 and (prc_v as Vector4).is_equal_approx(Vector4.ZERO)
		and is_zero_approx(float(_mat_param(pbody, "disc", "has_disc_tex")))
		and plens_ok,
		"Flagship Podium isolation: build_hollow_sun_backdrop keeps finale_crown=false and rim_cap=ZERO"
	)

	# 4c. Effects Gallery (World.build_gallery): stays isolated even across live accessibility toggles.
	var wg := World.new()
	holder.add_child(wg)
	var genv := Environment.new()
	var gcam := Camera3D.new()
	holder.add_child(gcam)
	wg.build_gallery(genv, gcam, {"quality": "high", "reduce_motion": false, "reduce_flashing": false})
	var gbody: Dictionary = wg._dead_star_body
	var gmats: Dictionary = gbody.get("materials", {}) as Dictionary
	World.set_hollow_sun_accessibility(gbody, true, true, 4.0)
	var grc_v: Variant = _mat_param(gbody, "disc", "rim_cap")
	var glens_ok: bool = true if compat else (not bool(_mat_param(gbody, "lens", "crown_arch")))
	_check(
		not gbody.is_empty()
		and not bool(gmats.get("finale_crown", false))
		and grc_v is Vector4 and (grc_v as Vector4).is_equal_approx(Vector4.ZERO)
		and is_zero_approx(float(_mat_param(gbody, "disc", "has_disc_tex")))
		and is_zero_approx(float(_mat_param(gbody, "disc", "spin")))
		and glens_ok,
		"Effects Gallery isolation: build_gallery keeps finale_crown=false and rim_cap=ZERO after comfort toggle"
	)

	holder.queue_free()
	await process_frame


# ---------------------------------------------------------------- 4d. Direct World.build S2 vs S3 + dawn ramp
func _check_direct_world_s2_vs_s3() -> void:
	var compat: bool = RenderingServer.get_current_rendering_method() == "gl_compatibility"
	var hw: Callable = func(q: int, r: int) -> Vector3:
		return Vector3(float(q) * 17.3205 + float(r) * 8.66025, 0.0, float(r) * 15.0)
	for stage: int in [2, 3]:
		var rig := Node3D.new()
		root.add_child(rig)
		var key := DirectionalLight3D.new()
		var fill := DirectionalLight3D.new()
		rig.add_child(key)
		rig.add_child(fill)
		var env := Environment.new()
		Look.apply(env, key, fill)
		var fog := DirectionalLight3D.new()
		fog.name = "LookFogKey"
		rig.add_child(fog)
		var w := World.new()
		rig.add_child(w)
		var view: Dictionary = {"map": {"deadstar": {"q": 1, "r": 0}}, "terrain": {}}
		var opts: Dictionary = {
			"hex_world": hw,
			"environment": env,
			"key_light": key,
			"seed": 5160,
			"sky_stage": stage,
			"quality": "high",
			"finale": stage == 3,
		}
		await w.build(view, opts)
		var is_s3: bool = stage == 3
		var want_r: float = 42.0 if is_s3 else 27.0
		var body: Dictionary = w._dead_star_body
		var mats: Dictionary = body.get("materials", {}) as Dictionary
		var rc_v: Variant = _mat_param(body, "disc", "rim_cap")
		var exp_rc: Vector4 = World._finale_rim_caps(42.0, false, compat)[0] if is_s3 else Vector4.ZERO
		var hs_en: float = float(w._sky_mat.get_shader_parameter("hs_enabled"))
		_check(
			w.has_player_sky()
			and is_equal_approx(w.well_radius(), want_r)
			and bool(mats.get("finale_crown", false)) == is_s3
			and rc_v is Vector4 and (rc_v as Vector4).is_equal_approx(exp_rc)
			and is_equal_approx(hs_en, 0.0 if is_s3 else 1.0),
			"World.build S%d deadstar: radius=%.1f finale_crown=%s hs_enabled=%.1f" % [
				stage, w.well_radius(), str(bool(mats.get("finale_crown", false))), hs_en
			]
		)
		if is_s3:
			w._build_dawn(env)
			w.finale_for_round(4)
			w.set_sky_accessibility(true, true, 5.0)
			var rf_rc: Vector4 = _mat_param(body, "disc", "rim_cap") as Vector4
			var want_rf: Vector4 = World._finale_rim_caps(42.0, true, compat)[0]
			var arc_ok: bool = true
			if not compat:
				var got_ag: float = float(_mat_param(body, "lens", "arc_gain"))
				var want_ag: float = World._effective_arc_gain(float(mats.get("base_arc_gain", 1.15)), true, World._dawn_gain_scale(3))
				arc_ok = is_equal_approx(got_ag, want_ag)
			_check(
				w._finale_stage == 3 and rf_rc.is_equal_approx(want_rf) and arc_ok,
				"World.build S3 dawn + set_sky_accessibility(true, true): tightens rim_cap and scales arc_gain with dawn"
			)
		rig.queue_free()
		await process_frame


# ---------------------------------------------------------------- 5. Finale boss victory / retreat / reload edges
func _new_campaign(seed_val: int) -> Variant:
	var c: Variant = Campaign.new()
	var err: String = str(c.load_tables())
	_check(err == "", "campaign tables loaded cleanly (%s)" % err)
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.arcs_on = false
	c.rng.rnd_seed(seed_val)
	return c


func _check_finale_campaign_edges() -> void:
	var api := BattleAPI.new()
	var r_err: String = api.load_rules()
	_check(r_err == "", "BattleAPI.load_rules() succeeds (%s)" % r_err)
	if r_err != "":
		return

	var c: Variant = _new_campaign(5160)
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 3
	c.RUN["stats"]["battles"] = 12.0
	c.RUN["eatCoreSeen"] = true
	var beat3_row: Dictionary = (c.TB.STORY_BEAT3 as Dictionary)[str(c.RUN["fac"])] as Dictionary
	(c.RUN["flags"] as Dictionary)[str(beat3_row["id"])] = "skip"
	c.RUN["map"] = c.genSector(3)
	var cols: Array = c.RUN["map"]["cols"] as Array
	var last_col: Array = cols.back() as Array
	var boss: Dictionary = last_col[0] as Dictionary
	var prev_col: Array = cols[cols.size() - 2] as Array
	var pred: Dictionary = prev_col[0] as Dictionary
	pred["done"] = true
	c.RUN["pos"] = pred["id"]
	boss["map"] = "planet"
	boss["shape"] = "ring"

	_check(
		c.is_sector3_finale_stop(boss)
		and str(View.stop(c, boss).get("place", "")) == "Hollow Sun",
		"S3 boss stop is recognized as finale stop with Hollow Sun place preview"
	)

	c.battle_mode = "external"
	c.battle_setup = func(run: Dictionary, cfg: Dictionary) -> Variant:
		api.new_battle(run, cfg)
		return api.R.B

	var boss_id: String = str(boss.get("id", ""))
	c.ACT_enterNode(boss_id)
	var b_cfg: Dictionary = (c.B.get("cfg", {}) as Dictionary) if c.B is Dictionary else {}
	_check(
		c.B is Dictionary
		and bool(b_cfg.get("finaleWell", false))
		and str(b_cfg.get("shape", "")) == "deadstar"
		and str(b_cfg.get("arena", "")) == "round"
		and str(b_cfg.get("map", "")) in ["graveyard", "storm"],
		"S3 finale battleScreen forces finaleWell=true, deadstar, round arena, and valid finale map"
	)

	# 5a. Boss retreat refusal on Campaign and BattleAPI.
	_check(not c.can_retreat(), "finale boss: Campaign.can_retreat() is false")
	c.ACT_c3retreat()
	_check(c.modal_d == null, "finale boss: ACT_c3retreat() opens no retreat confirmation modal")
	c.finish_battle("retreat")
	_check(
		c.B is Dictionary and not c.jt(c.B.get("finished")) and c.RUN is Dictionary,
		"finale boss: finish_battle('retreat') is rejected without ending or fleeing the fight"
	)
	var settled_boss_loss: String = BattleAPI.settled_result("loss", c.B as Dictionary)
	_check(
		settled_boss_loss == "loss",
		"finale boss: BattleAPI.settled_result('loss', boss) never downgrades boss loss to retreat"
	)

	# 5b. Finale victory enters stage='finale', skips wrecks/captain XP, and saves a pre-claim checkpoint.
	c.finish_battle("win")
	var rw_v: Variant = c.RUN.get("reward", null) if c.RUN is Dictionary else null
	var rw: Dictionary = rw_v as Dictionary if rw_v is Dictionary else {}
	var modal_kind: String = str(c.modal_d.get("kind", "")) if c.modal_d is Dictionary else ""
	var modal_data: Dictionary = (c.modal_d.get("data", {}) as Dictionary) if c.modal_d is Dictionary else {}
	var modal_wrecks: Array = modal_data.get("wrecks", []) as Array
	_check(
		Campaign._is_finale(c.RUN)
		and str(rw.get("stage", "")) == "finale"
		and modal_kind == "victory"
		and bool(modal_data.get("finale", false))
		and modal_wrecks.is_empty(),
		"finale victory: sets reward.stage='finale', opens finale victory modal with zero wrecks"
	)

	# Save pre-claim checkpoint and reload into c2.
	var pre_claim_txt: String = str(c.save_text())
	var c2: Variant = _new_campaign(5161)
	c2.load_save_text(pre_claim_txt)
	_check(
		c2.SAVED_RUN is Dictionary
		and Campaign._is_finale(c2.SAVED_RUN)
		and not Campaign._finale_paid(c2.SAVED_RUN, c2.META),
		"finale pre-claim reload: SAVED_RUN preserves unpaid finale checkpoint"
	)

	# Trying New Run opens the waiting victory payoff instead of abandon modal (issue 4477).
	c2.titleScreen()
	c2.ACT_newRunScreen()
	var c2_mk: String = str(c2.modal_d.get("kind", "")) if c2.modal_d is Dictionary else ""
	var c2_md: Dictionary = (c2.modal_d.get("data", {}) as Dictionary) if c2.modal_d is Dictionary else {}
	_check(
		c2_mk == "victory" and bool(c2_md.get("finale", false)) and c2.RUN is Dictionary,
		"finale pre-claim reload: ACT_newRunScreen() routes straight to waiting victory payoff"
	)

	# Refusal of empty prize and bogus pick id.
	var ren_before: float = float(c2.z0(c2.META.get("renown")))
	var wins_before: float = float(c2.z0((c2.META.get("stats", {}) as Dictionary).get("wins")))
	c2.endRun(true, false, "")
	c2.ACT_rewardNext("not_a_real_pick")
	_check(
		c2.RUN is Dictionary and not c2.jt(c2.RUN.get("over"))
		and is_equal_approx(float(c2.z0(c2.META.get("renown"))), ren_before),
		"finale victory: empty prize and unknown pick id refuse without paying or ending run"
	)

	# Claim unified victory payoff.
	var run_id: String = str(c2._run_identity(c2.RUN))
	c2.ACT_rewardNext(Campaign.VICTORY_REWARD_ID)
	var ren_after: float = float(c2.z0(c2.META.get("renown")))
	var wins_after: float = float(c2.z0((c2.META.get("stats", {}) as Dictionary).get("wins")))
	var pay_bonus: int = int((Campaign.VICTORY_REWARDS[Campaign.VICTORY_REWARD_ID] as Dictionary).get("ren", 0))
	_check(
		c2.RUN == null and c2.SAVED_RUN == null and c2.ended
		and str(c2.page.get("kind", "")) == "end"
		and bool((c2.page.get("data", {}) as Dictionary).get("victory", false))
		and str(c2.META.get("lastVictoryReward", "")) == run_id
		and wins_after == wins_before + 1.0
		and ren_after >= ren_before + float(pay_bonus),
		"finale claim: pays unified victory reward (+%d Renown), records lastVictoryReward, clears SAVED_RUN" % pay_bonus
	)

	# 5c. Double-claim / stale-checkpoint reload protection (_finale_paid drops already-paid finale).
	var paid_meta: Dictionary = (c2.META as Dictionary).duplicate(true)
	var pre_parsed: Variant = JSON.parse_string(pre_claim_txt)
	_check(pre_parsed is Dictionary, "pre-claim save text parses as JSON Dictionary")
	if pre_parsed is Dictionary:
		var hybrid: Dictionary = (pre_parsed as Dictionary).duplicate(true)
		hybrid["meta"] = c2._enc(paid_meta)
		var hybrid_txt: String = JSON.stringify(hybrid)
		var c3: Variant = _new_campaign(5162)
		c3.load_save_text(hybrid_txt)
		_check(
			Campaign._finale_paid(c.RUN, paid_meta) and c3.SAVED_RUN == null,
			"finale double-claim guard: _finale_paid drops stale unpaid checkpoint paired with paid META"
		)

	# 5d. Retired legacy pick id (e.g. 'renown') still claims unified payoff cleanly on unpaid reload.
	var c4: Variant = _new_campaign(5163)
	c4.load_save_text(pre_claim_txt)
	c4.ACT_continueRun()
	var ren4_before: float = float(c4.z0(c4.META.get("renown")))
	c4.ACT_rewardNext("renown")
	_check(
		c4.RUN == null and c4.SAVED_RUN == null and float(c4.z0(c4.META.get("renown"))) >= ren4_before + float(pay_bonus),
		"finale legacy pick compatibility: retired pick 'renown' still claims unified payoff cleanly"
	)
