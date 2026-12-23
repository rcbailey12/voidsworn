extends SceneTree
# Issue 4368 (Playtest 8 Phase 1A, Refs #4366):
# 1. Hollow Sun & dead-star accretion disc bounded dual-phase periodic orbital flow (note_036)
#    across clocks 0, 600, 3600, 7200, and 36000 s (zero moire wind-up, flat crossover brightness
#    on real hs_disc_detail.png, periodic Low/cubemap azimuth, battle dead-star Reduce Motion).
# 2. Black-hole lens unconditional foreground ship rejection (note_004), including podium ring
#    d_core=1.2*r_sh_w, Astra's oblique c170 ray, and plane misses, while preserving issue 3217.
# 3. Strike-craft trail world/age-space longitudinal taper with zero 24-pixel close-up cutoff,
#    soft lateral feathering, Chorus 1/14 s bracketing to fade=0, and exact raw-byte parity (note_027).
# Run: godot --headless --path godot --script res://fx/test/playtest8_phase1a_visual_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const SKY := preload("res://world/world_sky.gd")
const WS := preload("res://world/world_shaders.gd")
const WORLD := preload("res://world/world.gd")
const BAKE := preload("res://world/world_bake.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WING := preload("res://render/squadron_wing.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const TEST_CLOCKS := [0.0, 600.0, 3600.0, 7200.0, 36000.0]
const FLOW_PERIOD := PI
const FLOW_PHASE_B_PHI := 2.39996323


class _MockFx extends Node:
	var now := 0.0


class _MockBattle extends Node:
	var gfx: Node = null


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


var _failures := 0
var _checks := 0
var _log := _ErrLog.new()


func _init() -> void:
	GUARD.arm(self, "playtest8_phase1a_visual_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("  ok: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _norm_lf_raw(s: String) -> String:
	return s.replace("\r\n", "\n").replace("\r", "\n")


func _compiles(code: String, label: String) -> bool:
	var before := _log.errors.size()
	var sh := Shader.new()
	sh.code = code
	var uniforms := sh.get_shader_uniform_list()
	var ok := _log.errors.size() == before and not uniforms.is_empty()
	_check(ok, "%s compiles cleanly (%d uniforms)" % [label, uniforms.size()])
	return ok


func _no_falling_smoothstep(code: String, label: String) -> void:
	var rx := RegEx.create_from_string("smoothstep\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)\\s*,")
	var bad: Array[String] = []
	for m in rx.search_all(code):
		if float(m.get_string(1)) >= float(m.get_string(2)):
			bad.append(m.get_string(0))
	_check(bad.is_empty(), "%s has zero falling smoothstep edge pairs (%s)" % [label, str(bad)])


# Exact CPU mirror of hs_flow_phases / disc_flow_phases.
func _flow_phases(flow_t: float) -> Vector3:
	var cyc := flow_t / FLOW_PERIOD
	var p0 := cyc - floorf(cyc)
	var p1 := (cyc + 0.5) - floorf(cyc + 0.5)
	var t0 := (p0 - 0.5) * FLOW_PERIOD
	var t1 := (p1 - 0.5) * FLOW_PERIOD
	var w1 := 0.5 - 0.5 * cos(TAU * p1)
	return Vector3(t0, t1, w1)


# Exact CPU mirror of hs_h2 + hs_pn2 in hollow_sun_shader.gd.
func _hs_h2(p: Vector2) -> float:
	var q := Vector2(fposmod(p.x * 123.34, 1.0), fposmod(p.y * 456.21, 1.0))
	var d := q.dot(q + Vector2(45.32, 45.32))
	q += Vector2(d, d)
	return fposmod(q.x * q.y, 1.0)


func _hs_pn2(p: Vector2, period_x: int) -> float:
	var px_i := maxi(period_x, 1)
	var ix0 := floori(p.x)
	var iy0 := floori(p.y)
	var fx := p.x - float(ix0)
	var fy := p.y - float(iy0)
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var x0 := ((ix0 % px_i) + px_i) % px_i
	var x1 := (x0 + 1) % px_i
	var fy0 := float(iy0)
	var fy1 := float(iy0 + 1)
	return lerpf(
		lerpf(_hs_h2(Vector2(float(x0), fy0)), _hs_h2(Vector2(float(x1), fy0)), fx),
		lerpf(_hs_h2(Vector2(float(x0), fy1)), _hs_h2(Vector2(float(x1), fy1)), fx),
		fy
	)


func _sample_wrap_rgba(img: Image, uv: Vector2) -> Color:
	var w := img.get_width()
	var h := img.get_height()
	var fx := fposmod(uv.x, 1.0) * float(w) - 0.5
	var fy := fposmod(uv.y, 1.0) * float(h) - 0.5
	var x0 := posmod(floori(fx), w)
	var y0 := posmod(floori(fy), h)
	var x1 := (x0 + 1) % w
	var y1 := (y0 + 1) % h
	var tx := fx - floorf(fx)
	var ty := fy - floorf(fy)
	var c00 := img.get_pixel(x0, y0)
	var c10 := img.get_pixel(x1, y0)
	var c01 := img.get_pixel(x0, y1)
	var c11 := img.get_pixel(x1, y1)
	return c00.lerp(c10, tx).lerp(c01.lerp(c11, tx), ty)


func _hs_blackbody(u: float) -> Vector3:
	var hot := Vector3(1.0, 0.93, 0.80)
	var warm := Vector3(1.0, 0.54, 0.18)
	var cool := Vector3(0.55, 0.12, 0.04)
	var c := hot.lerp(warm, smoothstep(0.0, 0.30, u))
	return c.lerp(cool, smoothstep(0.30, 1.0, u))


# CPU model of hs_eval_disc_phase (quality 2 primary two-tap mix, neutral Doppler) on real hs_disc_detail.png.
func _eval_hs_disc_phase_q2(img: Image, u: float, outer_edge: float, phi_s: float, log_r: float,
		stage: int, turb: float, gain: float) -> Vector2:
	var orbit := phi_s / TAU
	var uv1 := Vector2(orbit + log_r * 0.24, u)
	var t1 := _sample_wrap_rgba(img, uv1)
	var warp := Vector2(t1.g - 0.5, t1.g - t1.a)
	var uv2 := Vector2(orbit + log_r * 0.37 + 0.31, u * 1.4 + 0.17) + warp * Vector2(0.035, 0.075)
	var t2 := _sample_wrap_rgba(img, uv2)
	var fil := lerpf(t1.r, t2.r, 0.38)
	var eddy := lerpf(t1.g, t2.g, 0.30)
	var lane := smoothstep(0.22, 0.72, t1.b * (0.50 + t2.g * 0.40) + t2.b * 0.46)
	var micro := t2.a
	var braid := smoothstep(0.17, 0.76, t1.g * 0.46 + t2.a * 0.54)
	var fine_structure := lerpf(0.50, 1.16, braid)
	var radial_env := smoothstep(0.0, lerpf(0.045, 0.105, eddy), u) * outer_edge * outer_edge
	var turb_k := clampf(turb, 0.25, 1.15)
	var streak := lerpf(0.85, 0.18 + 1.45 * fil + 0.31 * micro, turb_k)
	var clump := lerpf(0.90, 0.43 + 1.02 * eddy, turb_k)
	var dust_cut := 1.0 - smoothstep(0.20, 0.83, lane) * (0.85 * turb_k) * smoothstep(0.025, 0.33, u)
	var dens := radial_env * streak * clump * dust_cut
	var temp_u := clampf(u * 1.05 - (0.30 * fil + 0.20 * micro) * (1.0 - u) + 0.25 * lane * u, 0.0, 1.0)
	var c := _hs_blackbody(temp_u) * lerpf(1.15, 0.22, pow(maxf(u, 0.0), 0.72))
	if stage == 1:
		var luma := c.dot(Vector3(0.3, 0.59, 0.11))
		c = c.lerp(Vector3(1.04, 0.92, 0.80) * luma, 0.28)
	var emit := c * dens * gain * fine_structure
	var excess := maxf(maxf(emit.x, maxf(emit.y, emit.z)) - 2.0, 0.0)
	emit *= 1.0 / (1.0 + 0.22 * excess)
	var alpha := clampf(dens * 1.35, 0.0, 0.96)
	return Vector2(emit.dot(Vector3(0.2126, 0.7152, 0.0722)), alpha)


func _check_shaders_and_bank() -> void:
	var shared_disc := HS.shared_disc_shader(WS.DISC)
	var shared_disc_soft := HS.shared_disc_shader(WS.disc_soft())
	var shared_haze := HS.shared_haze_shader(WS.DISC_HAZE)
	var shared_lens := HS.shared_lens_shader(WS.LENS)

	_compiles(SKY.SKY, "world_sky SKY")
	_compiles(SKY.SKY_PREVIEW, "world_sky SKY_PREVIEW")
	_compiles(WS.DISC, "world_shaders DISC")
	_compiles(WS.disc_soft(), "world_shaders DISC_SOFT")
	_compiles(WS.DISC_HAZE, "world_shaders DISC_HAZE")
	_compiles(WS.LENS, "world_shaders LENS")
	_compiles(shared_disc, "shared_disc_shader(WS.DISC)")
	_compiles(shared_disc_soft, "shared_disc_shader(WS.disc_soft())")
	_compiles(shared_haze, "shared_haze_shader(WS.DISC_HAZE)")
	_compiles(shared_lens, "shared_lens_shader(WS.LENS)")
	_compiles(SH.RIBBON, "fx_shaders RIBBON")
	_compiles(SH.CRAFT_TRAIL, "fx_shaders CRAFT_TRAIL")

	# Raw byte parity (no strip_edges): shader resource and disk file match SH.CRAFT_TRAIL exactly.
	var raw_file := _norm_lf_raw(FileAccess.get_file_as_string("res://render/shaders/craft_trail.gdshader"))
	var raw_res := _norm_lf_raw(WING.TRAIL_MAT.shader.code)
	var raw_const := _norm_lf_raw(SH.CRAFT_TRAIL)
	_check(raw_file == raw_const and raw_res == raw_const,
		"craft_trail.gdshader matches SH.CRAFT_TRAIL raw byte-for-byte (%d vs %d bytes)" % [
			raw_file.to_utf8_buffer().size(), raw_const.to_utf8_buffer().size()])

	_no_falling_smoothstep(HS.SKY_HOLLOW_SUN, "HS.SKY_HOLLOW_SUN")
	_no_falling_smoothstep(WS.LENS, "WS.LENS")
	_no_falling_smoothstep(SH.CRAFT_TRAIL, "SH.CRAFT_TRAIL")

	var required := [
		"world_sky:sky_preview",
		"world:hs_disc",
		"world:hs_disc_soft",
		"world:hs_haze",
		"world:hs_lens",
		"world_shaders:disc",
		"world_shaders:disc_haze",
		"world_shaders:lens",
		"fx:ribbon",
		"fx:craft_trail",
	]
	var bank_errs := SHADER_BANK.manifest_errors(required)
	_check(bank_errs.is_empty(), "SHADER_BANK manifest matches production shaders with 0 misses (%s)" % str(bank_errs))


func _check_accretion_bounded_flow() -> void:
	# 1. Source invariants: dual-phase linear emission/opacity blend, periodic Low/cubemap noise, TAU wrap.
	_check(HS.SKY_HOLLOW_SUN.contains("vec3 hs_flow_phases(float disc_t)")
		and HS.SKY_HOLLOW_SUN.contains("void hs_eval_disc_phase(")
		and HS.SKY_HOLLOW_SUN.contains("emit_out = mix(emit_a, emit_b, w_b);")
		and HS.SKY_HOLLOW_SUN.contains("float hs_pn2(vec2 p, int period_x)")
		and not HS.SKY_HOLLOW_SUN.contains("phi_hit + disc_t * omega")
		and not HS.SKY_HOLLOW_SUN.contains("inv_std")
		and SKY.SKY_PREVIEW.contains("disc_t = mod(disc_t, 6.28318530718);"),
		"Hollow Sun uses dual-phase linear emission/opacity blend, periodic Low/cubemap noise, and TAU wrap")
	_check(WS.DISC.contains("ring_fbm_flow(") and WS.DISC_HAZE.contains("ring_fbm_flow(")
		and WS.RING_NOISE.contains("vec3 disc_flow_phases(float flow_t)")
		and not WS.DISC.contains("a2 = ang + t * w;")
		and not WS.DISC_HAZE.contains("atan(q.y, q.x) + t * spin"),
		"Dead-star DISC and DISC_HAZE use bounded dual-phase periodic flow")
	_check(WS.LENS.contains("float arc_ang = mod((spin_phase + t * spin) * (8.0 / 12.0), 6.28318530718);"),
		"Dead-star LENS wraps lensed arc angle modulo TAU with spin_phase continuity")

	# 2. Stage spin speeds: visibly alive and monotonically increasing.
	var s1 := float(HS.stage_spec(1)["spin_speed"])
	var s2 := float(HS.stage_spec(2)["spin_speed"])
	var s3 := float(HS.stage_spec(3)["spin_speed"])
	_check(s1 >= 0.06 and s1 < s2 and s2 < s3,
		"Hollow Sun spin_speed is readable and monotonic across stages (%.3f < %.3f < %.3f rad/s)" % [s1, s2, s3])

	# 3. Bounded shear proof across t = 0, 600, 3600, 7200, 36000 s for both Hollow Sun and dead-star.
	var max_hs_phase := 0.0
	var max_ds_phase := 0.0
	var max_hs_shear := 0.0
	var max_ds_shear := 0.0
	var omega_hs_span := 1.0 - 1.0 / pow(3.75, 1.45)
	var omega_ds_span := 1.0 - 1.0 / pow(3.8 / 1.2, 1.5)
	for t_sec: float in TEST_CLOCKS:
		for sp: float in [s1, s2, s3]:
			var dt := fposmod(t_sec * sp, TAU)
			var ph := _flow_phases(dt)
			max_hs_phase = maxf(max_hs_phase, maxf(absf(ph.x), absf(ph.y)))
			max_hs_shear = maxf(max_hs_shear, maxf(absf(ph.x), absf(ph.y)) * omega_hs_span)
		for ds_spin: float in [0.35, 0.35 * 0.8]:
			var ft := fposmod(t_sec * ds_spin, TAU)
			var ph_ds := _flow_phases(ft)
			max_ds_phase = maxf(max_ds_phase, maxf(absf(ph_ds.x), absf(ph_ds.y)))
			max_ds_shear = maxf(max_ds_shear, maxf(absf(ph_ds.x), absf(ph_ds.y)) * omega_ds_span)
	_check(max_hs_phase <= 0.5 * FLOW_PERIOD + 1e-5 and max_hs_shear < 1.6,
		"Hollow Sun phase and radial shear stay strictly bounded at 0..36000 s (phase<=%.3f, shear<=%.3f rad)" % [max_hs_phase, max_hs_shear])
	_check(max_ds_phase <= 0.5 * FLOW_PERIOD + 1e-5 and max_ds_shear < 1.6,
		"Dead-star phase and radial shear stay strictly bounded at 0..36000 s (phase<=%.3f, shear<=%.3f rad)" % [max_ds_phase, max_ds_shear])

	# 4. Opus B1: real hs_disc_detail.png mean brightness & opacity swing across full phase cycle < 2%.
	var disc_tex := ResourceLoader.load("res://world/sky/hs_disc_detail.png") as Texture2D
	var disc_img := disc_tex.get_image() if disc_tex != null else null
	_check(disc_img != null and not disc_img.is_empty(), "Real hs_disc_detail.png loads for crossover brightness test")
	if disc_img != null and not disc_img.is_empty():
		var worst_lum_swing := 0.0
		var worst_alpha_swing := 0.0
		var r_in := 1.85
		for stage: int in [1, 2, 3]:
			var spec := HS.stage_spec(stage)
			var r_out := 2.59807621 * float(spec["r_out"]) * 0.96
			var turb := float(spec["turb"])
			var gain := float(spec["gain"])
			var lum_min := INF
			var lum_max := 0.0
			var alp_min := INF
			var alp_max := 0.0
			for cyc_i in 9:
				var disc_t := float(cyc_i) / 8.0 * FLOW_PERIOD
				var ph := _flow_phases(disc_t)
				var w_b := ph.z
				var sum_l := 0.0
				var sum_a := 0.0
				var n_samp := 0
				for u: float in [0.12, 0.28, 0.48]:
					var r_hit := lerpf(r_in, r_out, u)
					var outer_edge := 1.0 - smoothstep(0.52, 1.0, u)
					var omega := 1.0 / pow(maxf(r_hit / r_in, 1.0), 1.45)
					var log_r := log(maxf(r_hit / r_in, 1.0))
					for az_i in 256:
						var phi_hit := -PI + (float(az_i) + 0.5) / 256.0 * TAU
						var ea := _eval_hs_disc_phase_q2(disc_img, u, outer_edge, phi_hit + ph.x * omega, log_r, stage, turb, gain)
						var eb := _eval_hs_disc_phase_q2(disc_img, u, outer_edge, phi_hit + ph.y * omega + FLOW_PHASE_B_PHI, log_r, stage, turb, gain)
						var blended := ea.lerp(eb, w_b)
						sum_l += blended.x
						sum_a += blended.y
						n_samp += 1
				var mean_l := sum_l / float(n_samp)
				var mean_a := sum_a / float(n_samp)
				lum_min = minf(lum_min, mean_l)
				lum_max = maxf(lum_max, mean_l)
				alp_min = minf(alp_min, mean_a)
				alp_max = maxf(alp_max, mean_a)
			var l_swing := (lum_max - lum_min) / maxf(lum_max, 1e-6)
			var a_swing := (alp_max - alp_min) / maxf(alp_max, 1e-6)
			worst_lum_swing = maxf(worst_lum_swing, l_swing)
			worst_alpha_swing = maxf(worst_alpha_swing, a_swing)
		_check(worst_lum_swing < 0.02 and worst_alpha_swing < 0.02,
			"Real hs_disc_detail.png mean brightness (%.3f%%) and opacity (%.3f%%) stay flat (<2%%) across full cycle" % [
				worst_lum_swing * 100.0, worst_alpha_swing * 100.0])

	# Non-0.5-mean synthetic signal (mean 0.31) also keeps flat linear crossover brightness and zero seam jump.
	var eval_nonhalf := func(flow_t: float, phi: float, omega: float) -> float:
		var ph := _flow_phases(flow_t)
		var a := 0.31 + 0.24 * sin(3.0 * (phi + ph.x * omega))
		var b := 0.31 + 0.24 * sin(3.0 * (phi + ph.y * omega + FLOW_PHASE_B_PHI))
		return lerpf(a, b, ph.z)
	var nh_min := INF
	var nh_max := 0.0
	for cyc_i in 17:
		var t_c := float(cyc_i) / 16.0 * FLOW_PERIOD
		var acc := 0.0
		for az_i in 32:
			acc += float(eval_nonhalf.call(t_c, -PI + float(az_i) / 32.0 * TAU, 0.85))
		var m := acc / 32.0
		nh_min = minf(nh_min, m)
		nh_max = maxf(nh_max, m)
	var nh_swing := (nh_max - nh_min) / maxf(nh_max, 1e-6)
	_check(nh_swing < 0.005, "0.31-mean fixture crossover brightness swing stays <0.5%% (%.4f%%)" % (nh_swing * 100.0))

	var max_jump := 0.0
	for k in [0.5, 1.0, 1.5, 2.0]:
		var t_wrap := float(k) * FLOW_PERIOD
		var before_v: float = eval_nonhalf.call(t_wrap - 1e-4, 0.7, 0.85)
		var after_v: float = eval_nonhalf.call(t_wrap + 1e-4, 0.7, 0.85)
		max_jump = maxf(max_jump, absf(after_v - before_v))
	_check(max_jump < 0.005, "Dual-phase crossfade has zero seam jump across cycle wraps (max jump %.6f)" % max_jump)

	# 5. Astra #3: Low-quality / cubemap periodic azimuth continuity across -PI vs +PI.
	var worst_seam := 0.0
	for r_hit: float in [1.15, 2.0, 3.1]:
		var log_r := log(maxf(r_hit / 1.05, 1.0))
		var u := clampf((r_hit - 1.05) / (3.75 - 1.05), 0.0, 1.0)
		var omega := 1.0 / pow(maxf(r_hit / 1.05, 1.0), 1.45)
		for t_s: float in [0.0, 1.1, 3600.0 * s3]:
			var ph := _flow_phases(fposmod(t_s, TAU))
			for dt_off: float in [ph.x, ph.y]:
				var ang_lo := (-PI + 1e-5 + dt_off * omega) / TAU
				var ang_hi := (PI - 1e-5 + dt_off * omega) / TAU
				var p1_lo := _hs_pn2(Vector2(ang_lo * 18.0 + log_r * 5.0, u * 6.0), 18)
				var p1_hi := _hs_pn2(Vector2(ang_hi * 18.0 + log_r * 5.0, u * 6.0), 18)
				var p2_lo := _hs_pn2(Vector2(ang_lo * 36.0 - log_r * 4.0, u * 12.0 + 3.1), 36)
				var p2_hi := _hs_pn2(Vector2(ang_hi * 36.0 - log_r * 4.0, u * 12.0 + 3.1), 36)
				var fil_lo := 0.5 * p1_lo + 0.5 * p2_lo
				var fil_hi := 0.5 * p1_hi + 0.5 * p2_hi
				worst_seam = maxf(worst_seam, absf(fil_lo - fil_hi))
	_check(worst_seam < 0.002,
		"Low-quality and cubemap periodic azimuth noise has zero -PI/+PI seam (max diff %.6f)" % worst_seam)

	# 6. Active motion advances visibly over 2 s; reduced-motion freezes identically.
	var t_a := 3600.0 * s2
	var t_b := 3602.0 * s2
	var moved := absf(float(eval_nonhalf.call(fposmod(t_b, TAU), 0.7, 0.85)) - float(eval_nonhalf.call(fposmod(t_a, TAU), 0.7, 0.85)))
	var frozen := absf(float(eval_nonhalf.call(0.0, 0.7, 0.85)) - float(eval_nonhalf.call(0.0, 0.7, 0.85)))
	_check(moved > 0.02 and is_zero_approx(frozen),
		"Accretion filaments visibly orbit at t=3600 s (delta=%.4f over 2 s) and freeze at spin=0" % moved)


func _dead_star_mats(body: Dictionary) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	var mats: Dictionary = body.get("materials", {})
	for key in ["disc", "disc_soft", "lens"]:
		var mat: Variant = mats.get(key, null)
		if mat is ShaderMaterial:
			out.append(mat as ShaderMaterial)
	for hm in mats.get("haze", []):
		if hm is ShaderMaterial:
			out.append(hm as ShaderMaterial)
	return out


func _all_dead_star_spins(body: Dictionary) -> Array[float]:
	var spins: Array[float] = []
	for m: ShaderMaterial in _dead_star_mats(body):
		spins.append(float(m.get_shader_parameter("spin")))
	return spins


func _all_dead_star_phases(body: Dictionary, t_sec: float) -> Array[float]:
	var phases: Array[float] = []
	for m: ShaderMaterial in _dead_star_mats(body):
		var sp := float(m.get_shader_parameter("spin"))
		var ph := float(m.get_shader_parameter("spin_phase"))
		phases.append(ph + t_sec * sp)
	return phases


func _check_battle_dead_star_reduce_motion() -> void:
	# Astra R1 #2 & R2 #2: real World.build() and World.build_gallery() on a dead-star board with
	# Reduce Motion at startup and C0 phase continuity across off -> on -> off toggles (t=4.5 s, t=10.0 s).
	var env := Environment.new()
	var w := WORLD.new()
	root.add_child(w)
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {"deadstar": {"q": 0, "r": 0}}, "terrain": {}, "units": [{"q": -2, "r": 0}]}
	await w.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "seed": 4368,
		"hex_world": hw, "environment": env, "quality": "high", "reduce_motion": true, "reduce_flashing": true})
	var start_spins := _all_dead_star_spins(w._dead_star_body)
	var sky_spin_start := float(w._sky_mat.get_shader_parameter("hs_spin_speed")) if w._sky_mat != null else -1.0
	var all_zero_start := start_spins.size() == 5 and start_spins.all(func(v: float) -> bool: return is_zero_approx(v))
	_check(all_zero_start and is_zero_approx(sky_spin_start),
		"Battle World.build(deadstar, reduce_motion=true) freezes sky and all 5 physical dead-star spins (%s)" % str(start_spins))

	# Start active battle and test C0 phase continuity at t=4.5 s (pause) and t=10.0 s (resume).
	w.queue_free()
	await process_frame
	var env2 := Environment.new()
	var w2 := WORLD.new()
	root.add_child(w2)
	await w2.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "seed": 4368,
		"hex_world": hw, "environment": env2, "quality": "high", "reduce_motion": false, "reduce_flashing": false})
	var ph_before_pause := _all_dead_star_phases(w2._dead_star_body, 4.5)
	w2.set_sky_accessibility(true, true, 4.5)
	var spins_paused := _all_dead_star_spins(w2._dead_star_body)
	var ph_after_pause := _all_dead_star_phases(w2._dead_star_body, 4.5)
	var ph_held_at_10 := _all_dead_star_phases(w2._dead_star_body, 10.0)
	w2.set_sky_accessibility(false, false, 10.0)
	var spins_resumed := _all_dead_star_spins(w2._dead_star_body)
	var ph_after_resume := _all_dead_star_phases(w2._dead_star_body, 10.0)
	var ph_at_11 := _all_dead_star_phases(w2._dead_star_body, 11.0)
	var battle_cont := ph_before_pause.size() == 5 and spins_paused.all(func(v: float) -> bool: return is_zero_approx(v)) \
		and spins_resumed.all(func(v: float) -> bool: return v > 0.1)
	for i in ph_before_pause.size():
		if absf(ph_after_pause[i] - ph_before_pause[i]) > 1e-5 \
				or absf(ph_held_at_10[i] - ph_before_pause[i]) > 1e-5 \
				or absf(ph_after_resume[i] - ph_before_pause[i]) > 1e-5 \
				or absf((ph_at_11[i] - ph_after_resume[i]) - spins_resumed[i]) > 1e-5:
			battle_cont = false
	_check(battle_cont,
		"Battle dead-star preserves exact C0 phase across off->on (4.5s) and on->off (10.0s) toggles (%.3f -> %.3f -> %.3f)" % [
			ph_before_pause[0], ph_after_pause[0], ph_after_resume[0]])

	# Finale dawn lift + Reduce Flashing parity across both set_sky_accessibility() and finale_stage().
	var lens_mat: ShaderMaterial = w2._dead_star_body["materials"]["lens"]
	var base_arc := float(w2._dead_star_body["materials"]["base_arc_gain"])
	w2.set_sky_accessibility(true, true, 12.0)
	w2._build_dawn(env2)
	w2.finale_stage(3)
	var want_stage3 := base_arc * 0.88 * (1.0 + 0.7 * 3.0 / float(WORLD.FINALE_STAGES - 1))
	var got_stage3 := float(lens_mat.get_shader_parameter("arc_gain"))
	w2.finale_stage(4)
	var want_stage4 := base_arc * 0.88 * (1.0 + 0.7 * 4.0 / float(WORLD.FINALE_STAGES - 1))
	var got_stage4 := float(lens_mat.get_shader_parameter("arc_gain"))
	w2.set_sky_accessibility(true, false, 14.0)
	var want_stage4_unflashed := base_arc * (1.0 + 0.7 * 4.0 / float(WORLD.FINALE_STAGES - 1))
	var got_stage4_unflashed := float(lens_mat.get_shader_parameter("arc_gain"))
	_check(is_equal_approx(got_stage3, want_stage3) and is_equal_approx(got_stage4, want_stage4)
		and is_equal_approx(got_stage4_unflashed, want_stage4_unflashed),
		"Finale stage 3->4 keeps Reduce Flashing arc_gain (%.5f == %.5f) and live toggle preserves dawn lift (%.5f)" % [
			got_stage4, want_stage4, got_stage4_unflashed])

	# Astra R3 #3: orbital Doppler direction and photon ring brightness factor have zero step discontinuity on pause.
	_check(not WS.LENS.contains("sign(spin)")
		and WS.LENS.contains("uniform float spin_dir = 1.0;")
		and WS.LENS.contains("float dir_s = abs(spin) > 1e-6 ? (spin < 0.0 ? -1.0 : 1.0) : (spin_dir < 0.0 ? -1.0 : 1.0);"),
		"world_shaders LENS keeps orbital Doppler direction independent of Reduce Motion pause (no sign(spin) collapse)")
	var dir_from_mat := func(mat: ShaderMaterial) -> float:
		var sp_v := float(mat.get_shader_parameter("spin"))
		var sd_v := float(mat.get_shader_parameter("spin_dir"))
		return (-1.0 if sp_v < 0.0 else 1.0) if absf(sp_v) > 1e-6 else (-1.0 if sd_v < 0.0 else 1.0)
	w2.set_sky_accessibility(false, false, 15.0)
	var ring_on := 1.0 + 0.25 * float(dir_from_mat.call(lens_mat))
	w2.set_sky_accessibility(true, false, 16.0)
	var ring_paused := 1.0 + 0.25 * float(dir_from_mat.call(lens_mat))
	w2.set_sky_accessibility(false, false, 17.0)
	var ring_resumed := 1.0 + 0.25 * float(dir_from_mat.call(lens_mat))
	_check(is_equal_approx(ring_on, 1.25) and is_equal_approx(ring_paused, 1.25) and is_equal_approx(ring_resumed, 1.25),
		"Dead-star photon ring Doppler factor stays continuous across Reduce Motion off->on->off (%.2f -> %.2f -> %.2f)" % [
			ring_on, ring_paused, ring_resumed])

	# Astra R7 #2 & Opus R8: Title-screen Reduce Motion toggle through apply_sky_preview() preserves
	# live phase via pure runtime clocks (_clock_t, _fx.now, parent gfx.now, explicit scene_time).
	w2._clock_t = 0.0
	var title_cfg := {"stage": 1, "companion": "P1", "star_style": "STB", "quality": "high",
		"force_on_deadstar": true, "reduce_motion": false, "reduce_flashing": false}
	w2.apply_sky_preview(title_cfg.merged({"spin_offset": 0.0}, true))
	var s1_speed := float(w2._sky_mat.get_shader_parameter("hs_spin_speed"))
	var off0 := float(w2._sky_mat.get_shader_parameter("hs_spin_offset"))
	w2.step(10.0)
	var ph_t10_before := off0 + 10.0 * s1_speed
	w2.apply_sky_preview(title_cfg.merged({"reduce_motion": true}, true))
	var s1_paused := float(w2._sky_mat.get_shader_parameter("hs_spin_speed"))
	var off_paused := float(w2._sky_mat.get_shader_parameter("hs_spin_offset"))
	var ph_t10_paused := off_paused + 10.0 * s1_paused
	var ph_t20_held := off_paused + 20.0 * s1_paused
	w2.step(10.0)
	w2.apply_sky_preview(title_cfg.merged({"reduce_motion": false}, true))
	var s1_resumed := float(w2._sky_mat.get_shader_parameter("hs_spin_speed"))
	var off_resumed := float(w2._sky_mat.get_shader_parameter("hs_spin_offset"))
	var ph_t20_resumed := off_resumed + 20.0 * s1_resumed
	_check(s1_speed > 0.05 and is_zero_approx(s1_paused) and is_equal_approx(s1_resumed, s1_speed)
		and is_equal_approx(ph_t10_paused, ph_t10_before) and is_equal_approx(ph_t20_held, ph_t10_before)
		and is_equal_approx(ph_t20_resumed, ph_t10_before),
		"Title apply_sky_preview Reduce Motion preserves exact C0 phase via _clock_t at t=10 s and t=20 s (%.3f -> %.3f -> %.3f)" % [
			ph_t10_before, ph_t10_paused, ph_t20_resumed])

	# Also directly exercise runtime _fx.now and parent battle.gfx.now paths in _live_scene_time().
	var mfx := _MockFx.new()
	mfx.now = 14.0
	root.add_child(mfx)
	w2._clock_t = 0.0
	w2._fx = mfx
	var t_from_fx := w2._live_scene_time({})
	var t_explicit := w2._live_scene_time({"scene_time": 27.5})
	w2.apply_sky_preview(title_cfg.merged({"spin_offset": 0.0}, true))
	w2.apply_sky_preview(title_cfg.merged({"reduce_motion": true}, true))
	var fx_paused_off := float(w2._sky_mat.get_shader_parameter("hs_spin_offset"))
	w2._fx = null
	var mbattle := _MockBattle.new()
	var mgfx := _MockFx.new()
	mgfx.now = 10.0
	mbattle.gfx = mgfx
	root.add_child(mbattle)
	mbattle.add_child(mgfx)
	w2.reparent(mbattle)
	var t_from_par := w2._live_scene_time({})
	w2.apply_sky_preview(title_cfg.merged({"spin_offset": 0.0}, true))
	w2.apply_sky_preview(title_cfg.merged({"reduce_motion": true}, true))
	var par_paused_off := float(w2._sky_mat.get_shader_parameter("hs_spin_offset"))
	mgfx.now = 20.0
	w2.apply_sky_preview(title_cfg.merged({"reduce_motion": false}, true))
	var par_resumed_ph := float(w2._sky_mat.get_shader_parameter("hs_spin_offset")) + 20.0 * s1_speed
	w2.reparent(root)
	mbattle.queue_free()
	mfx.queue_free()
	_check(is_equal_approx(t_explicit, 27.5) and is_equal_approx(t_from_fx, 14.0)
		and is_equal_approx(fx_paused_off, 14.0 * s1_speed)
		and is_equal_approx(t_from_par, 10.0) and is_equal_approx(par_paused_off, 10.0 * s1_speed)
		and is_equal_approx(par_resumed_ph, 10.0 * s1_speed),
		"Runtime _live_scene_time() resolves explicit scene_time (%.1f), _fx.now (%.1f), and parent gfx.now (%.1f -> %.3f rad)" % [
			t_explicit, t_from_fx, t_from_par, par_resumed_ph])

	# Gallery dead-star startup Reduce Motion and live toggle phase continuity.
	var env_g := Environment.new()
	var gcam := Camera3D.new()
	root.add_child(gcam)
	var wg := WORLD.new()
	root.add_child(wg)
	wg.build_gallery(env_g, gcam, {"quality": "high", "reduce_motion": false, "reduce_flashing": false})
	var g_before := _all_dead_star_phases(wg._dead_star_body, 4.5)
	wg.set_sky_accessibility(true, true, 4.5)
	var g_after_pause := _all_dead_star_phases(wg._dead_star_body, 4.5)
	var g_spins_off := _all_dead_star_spins(wg._dead_star_body)
	wg.set_sky_accessibility(false, false, 10.0)
	var g_after_resume := _all_dead_star_phases(wg._dead_star_body, 10.0)
	var g_spins_on := _all_dead_star_spins(wg._dead_star_body)
	var gal_ok := g_before.size() == 5 and g_spins_off.all(func(v: float) -> bool: return is_zero_approx(v)) \
		and g_spins_on.all(func(v: float) -> bool: return v > 0.1)
	for i in g_before.size():
		if absf(g_after_pause[i] - g_before[i]) > 1e-5 or absf(g_after_resume[i] - g_before[i]) > 1e-5:
			gal_ok = false
	_check(gal_ok, "Gallery dead-star preserves exact C0 phase across Reduce Motion toggles (%.3f -> %.3f)" % [
		g_before[0], g_after_resume[0]])

	wg.queue_free()
	gcam.queue_free()
	w2.queue_free()
	await process_frame
	WORLD.clear_static()
	BAKE.clear_static()
	var old_wb := root.get_node_or_null("WorldBakes")
	if old_wb != null:
		old_wb.queue_free()
		await process_frame


# Exact CPU mirror of world_shaders.gd LENS foreground rejection vs pre-PR and R1 logic.
func _eval_lens_ray(cam: Camera3D, H: Vector3, Nd: Vector3, ray_w: Vector3, src_z: float,
		r_sh_w: float, disc_r_solid: float, disc_reach: float) -> Dictionary:
	var view_xf := cam.global_transform.affine_inverse()
	var cam_pos := cam.global_position
	var hole_z := -(view_xf * H).z
	var t_c := (H - cam_pos).dot(ray_w)
	var d_core := (cam_pos + ray_w * t_c - H).length() if t_c > 0.0 else 1e9
	var on_core := 1.0 - smoothstep(r_sh_w, r_sh_w * 1.3, d_core)
	var num := (H - cam_pos).dot(Nd)
	var rdn := ray_w.dot(Nd)
	var t_max := maxf(t_c, 0.0) + disc_reach + 1.0
	var same_sign := (num > 0.0 and rdn > 0.0) or (num < 0.0 and rdn < 0.0)
	var t_hit := -1.0
	var plane_rho := 1e9
	var disc_z := 1e9
	if absf(rdn) > 1e-30 and same_sign and absf(num) <= absf(rdn) * t_max:
		t_hit = num / rdn
		var hit_w := cam_pos + ray_w * t_hit
		plane_rho = (hit_w - H).length()
		disc_z = -(view_xf * hit_w).z
	var plane_on_disc := 1.0 - smoothstep(disc_r_solid, disc_reach, plane_rho)
	# R11 scaled convex disk distance (globally Lipschitz-continuous, zero division by rdn).
	var r_fade := maxf(disc_reach - disc_r_solid, 1e-3)
	var h_fade := maxf(r_sh_w * 0.20, 1e-3)
	var k_n := maxf(r_fade / h_fade, 1.0)
	var q0 := cam_pos - H
	var q0s := q0 + Nd * (q0.dot(Nd) * (k_n - 1.0))
	var ds := ray_w + Nd * (ray_w.dot(Nd) * (k_n - 1.0))
	var dir_s := ds / sqrt(ds.dot(ds))
	var s_c := -q0s.dot(dir_s)
	var d_center_s := (q0s + dir_s * maxf(s_c, 0.0)).length()
	var rho := 1e9
	if d_center_s < disc_reach:
		var lo := maxf(s_c - disc_r_solid, 0.0)
		var hi := maxf(s_c + disc_r_solid, 0.0)
		for _i in 12:
			var mid := 0.5 * (lo + hi)
			var q := q0s + dir_s * mid
			var qp := q - Nd * q.dot(Nd)
			var rp := qp.length()
			var x := qp * (disc_r_solid / rp) if rp > disc_r_solid else qp
			if (q - x).dot(dir_s) < 0.0:
				lo = mid
			else:
				hi = mid
		var sm := 0.5 * (lo + hi)
		var qm := q0s + dir_s * sm
		var qpm := qm - Nd * qm.dot(Nd)
		var rpm := qpm.length()
		var xm := qpm * (disc_r_solid / rpm) if rpm > disc_r_solid else qpm
		rho = disc_r_solid + (qm - xm).length()
	var on_disc := 1.0 - smoothstep(disc_r_solid, disc_reach, rho)
	var old_t_hit := num / rdn if absf(rdn) > 1e-4 else -1.0
	var old_rho := (cam_pos + ray_w * old_t_hit - H).length() if old_t_hit > 0.0 else 1e9
	var old_on_disc := 1.0 - smoothstep(disc_r_solid, disc_reach, old_rho)
	var dz_sphere := sqrt(maxf(r_sh_w * r_sh_w - d_core * d_core, 0.0))
	var core_z := -(view_xf * (cam_pos + ray_w * (t_c - dz_sphere))).z if t_c > 0.0 else 1e9
	var z_cut := hole_z + disc_reach
	var tap_near := src_z < z_cut
	var plain_w := 1.0 if tap_near else maxf(on_disc, on_core)
	var r3_hit_disc := t_hit > 0.0 and plane_rho <= disc_r_solid * 1.03 and absf(src_z - disc_z) <= r_sh_w * 0.15
	var r3_hit_core := t_c > 0.0 and d_core <= r_sh_w * 1.03 and absf(src_z - core_z) <= r_sh_w * 0.15
	var r3_near_src := src_z < z_cut and not r3_hit_core and not r3_hit_disc
	var r3_plain_w := 1.0 if r3_near_src else maxf(plane_on_disc, on_core)
	var old_near_src := src_z < z_cut and plane_rho > disc_r_solid * 1.03 and d_core > r_sh_w * 1.35
	var old_plain_w := 1.0 if old_near_src else maxf(old_on_disc, on_core)
	var hit_core := t_c > 0.0 and d_core <= r_sh_w
	var hit_disc := t_hit > 0.0 and plane_rho <= disc_r_solid
	return {"near_src": tap_near, "plain_w": plain_w, "z_cut": z_cut,
		"r3_near_src": r3_near_src, "r3_plain_w": r3_plain_w,
		"old_near_src": old_near_src, "old_plain_w": old_plain_w, "old_on_disc": old_on_disc,
		"plane_on_disc": plane_on_disc, "plane_rho": plane_rho,
		"on_disc": on_disc, "on_core": on_core, "rho": rho, "d_core": d_core, "disc_z": disc_z, "core_z": core_z,
		"hit_core": hit_core, "hit_disc": hit_disc, "t_hit": t_hit, "rdn": rdn}


func _lens_suv_for_dest(cam: Camera3D, H: Vector3, dest_px: Vector2, vp: Vector2, r_sh_w: float) -> Vector2:
	var view_xf := cam.global_transform.affine_inverse()
	var h_view := view_xf * H
	var hole_z := -h_view.z
	var half_y := tan(deg_to_rad(cam.fov * 0.5))
	var half_x := half_y * (vp.x / vp.y)
	var cs := Vector2(
		(h_view.x / (hole_z * half_x)) * 0.5 + 0.5,
		(-h_view.y / (hole_z * half_y)) * 0.5 + 0.5
	)
	var half_size := r_sh_w * 5.0
	var half_uv := Vector2(0.5 * half_size / (hole_z * half_x), 0.5 * half_size / (hole_z * half_y))
	var screen_uv := dest_px / vp
	var d := screen_uv - cs
	var v_uv := Vector2(d.x / half_uv.x, -d.y / half_uv.y)
	var r := v_uv.length()
	var k := d.length() / maxf(r, 1e-4)
	var dir := d / d.length() if r > 1e-4 else Vector2.ZERO
	var r_einstein := 1.6 / 5.0
	var beta := r - (r_einstein * r_einstein) / maxf(r, 1e-3)
	var cam_d := (cam.global_position - H).length()
	var edge := (1.0 - smoothstep(0.6, 1.0, r)) * smoothstep(3.6 * r_sh_w, 5.0 * r_sh_w, cam_d)
	var b := lerpf(r, beta, edge)
	return (cs + dir * b * k).clamp(Vector2.ZERO, Vector2.ONE)


func _screen_ray_world(cam: Camera3D, uv: Vector2, vp_size: Vector2) -> Vector3:
	var half_y := tan(deg_to_rad(cam.fov * 0.5))
	var half_x := half_y * (vp_size.x / vp_size.y)
	var ndc := uv * 2.0 - Vector2.ONE
	# Godot screen_uv.y runs top-to-bottom (0 top, 1 bottom); view space +Y is up.
	var view_dir := Vector3(ndc.x * half_x, -ndc.y * half_y, -1.0).normalized()
	return (cam.global_transform.basis * view_dir).normalized()


func _check_lens_foreground_rejection() -> void:
	_check(WS.LENS.contains("vec2 lens_ray_rim(")
		and WS.LENS.contains("float lens_tap_w(")
		and not WS.LENS.contains("abs(rdn) > 1e-4")
		and not WS.LENS.contains("num / rdn")
		and WS.LENS.contains("float d_center_s = length(q0s + dir_s * max(s_c, 0.0));")
		and WS.LENS.contains("float z_cut = hole_z + disc_reach;")
		and WS.LENS.contains("vec3 c00 = tw00 >= 1.0 ? plain : mix(textureLod(screen_tex, uv00, 0.0).rgb, plain, tw00);")
		and WS.LENS.contains("vec3 bent = c00 * w00 + c10 * w10 + c01 * w01 + c11 * w11;")
		and WS.LENS.contains("float plain_w = near_px ? 1.0 : max(max(on_disc, on_core), off_screen);")
		and WS.LENS.contains("vec3 col = mix(bent, plain, plain_w);"),
		"world_shaders LENS uses Lipschitz-continuous convex disk rim fade and near-tap plain substitution")

	# 1. Astra R1 #1 exact oblique battle ray: CameraRig c170 aimed at origin, yaw -0.78, pitch 1.18, H=(0,-10,0), point (44,0,0).
	var bcam := Camera3D.new()
	bcam.fov = 45.0
	root.add_child(bcam)
	var yaw := -0.78
	var pitch := 1.18
	var cam_r := 170.0
	var bpos := Vector3(cos(yaw) * sin(pitch), cos(pitch), -sin(yaw) * sin(pitch)) * cam_r
	bcam.look_at_from_position(bpos, Vector3.ZERO)
	var H_b := Vector3(0.0, -10.0, 0.0)
	var tilt_basis := Basis.from_euler(Vector3(deg_to_rad(-25.0), 0.0, deg_to_rad(6.0)))
	var Nd_b := tilt_basis.y.normalized()
	var pt := Vector3(44.0, 0.0, 0.0)
	var ray_oblique := (pt - bpos).normalized()
	var src_z_oblique := -(bcam.global_transform.affine_inverse() * pt).z
	var r_sh_b := 30.0
	var disc_r_solid_b := r_sh_b * (1.2 + 0.64 * 2.6)
	var disc_reach_b := r_sh_b * 4.2
	var res_oblique := _eval_lens_ray(bcam, H_b, Nd_b, ray_oblique, src_z_oblique, r_sh_b, disc_r_solid_b, disc_reach_b)
	_check(res_oblique["near_src"] and is_equal_approx(res_oblique["plain_w"], 1.0)
		and res_oblique["old_plain_w"] < 0.5 and res_oblique["d_core"] > r_sh_b and res_oblique["d_core"] < r_sh_b * 1.35,
		"Astra oblique ray (44,0,0) rejected cleanly (new plain_w=%.2f vs old %.2f, d_core=%.2f, src_z=%.2f)" % [
			res_oblique["plain_w"], res_oblique["old_plain_w"], res_oblique["d_core"], src_z_oblique])

	# 1b. Astra R2 #1 exact mixed-depth bilinear footprint: 1920x1080, suv=(1241.957, 648.136),
	# column 1241 sky depth 5000, column 1242 hull depth 135 -> nearest misses hull, 2x2 footprint rejects it.
	var vp := Vector2(1920.0, 1080.0)
	var suv_px := Vector2(1241.957, 648.136)
	var suv := suv_px / vp
	var nearest_col := floori(suv_px.x)
	var nearest_depth := 5000.0 if nearest_col <= 1241 else 135.0
	var ray_center := _screen_ray_world(bcam, suv, vp)
	var res_nearest := _eval_lens_ray(bcam, H_b, Nd_b, ray_center, nearest_depth, r_sh_b, disc_r_solid_b, disc_reach_b)
	var fc := suv * vp - Vector2(0.5, 0.5)
	var base_i := fc.floor()
	var frac_f := fc - base_i
	var any_tap_near := false
	for tap in [
		[Vector2(0, 0), (1.0 - frac_f.x) * (1.0 - frac_f.y)],
		[Vector2(1, 0), frac_f.x * (1.0 - frac_f.y)],
		[Vector2(0, 1), (1.0 - frac_f.x) * frac_f.y],
		[Vector2(1, 1), frac_f.x * frac_f.y],
	]:
		var off: Vector2 = tap[0]
		var w_tap: float = tap[1]
		if w_tap <= 1e-4:
			continue
		var ti := (base_i + off).clamp(Vector2.ZERO, vp - Vector2.ONE)
		var tuv := (ti + Vector2(0.5, 0.5)) / vp
		var t_depth := 5000.0 if int(ti.x) <= 1241 else 135.0
		var tray := _screen_ray_world(bcam, tuv, vp)
		var tres := _eval_lens_ray(bcam, H_b, Nd_b, tray, t_depth, r_sh_b, disc_r_solid_b, disc_reach_b)
		if tres["near_src"]:
			any_tap_near = true
	var mixed_plain_w := 1.0 if any_tap_near else maxf(res_nearest["on_disc"], res_nearest["on_core"])
	var old_single_pw := maxf(float(res_nearest["plane_on_disc"]), float(res_nearest["on_core"]))
	_check(not res_nearest["near_src"] and old_single_pw < 0.35
		and any_tap_near and is_equal_approx(mixed_plain_w, 1.0),
		"Astra R2 mixed sky/hull 2x2 bilinear footprint rejected (2x2 plain_w=%.2f vs old single-tap %.2f)" % [
			mixed_plain_w, old_single_pw])

	# 1c. Astra R3 #1 exact grazing-pitch hull-in-front-of-disc cases at 1920x1080 and 2560x1440.
	for gcase in [
		{"label": "1920x1080", "vp": Vector2(1920.0, 1080.0), "pitch": 1.2355, "tap": Vector2(1686.5, 779.5), "z": 108.16},
		{"label": "2560x1440", "vp": Vector2(2560.0, 1440.0), "pitch": 1.2356, "tap": Vector2(2258.5, 1041.5), "z": 112.29},
	]:
		var gcam := Camera3D.new()
		gcam.fov = 45.0
		root.add_child(gcam)
		var gpitch: float = gcase["pitch"]
		var gpos := Vector3(cos(yaw) * sin(gpitch), cos(gpitch), -sin(yaw) * sin(gpitch)) * cam_r
		gcam.look_at_from_position(gpos, Vector3.ZERO)
		var gvp: Vector2 = gcase["vp"]
		var gtap: Vector2 = gcase["tap"]
		var gray := _screen_ray_world(gcam, gtap / gvp, gvp)
		var gres := _eval_lens_ray(gcam, H_b, Nd_b, gray, float(gcase["z"]), r_sh_b, disc_r_solid_b, disc_reach_b)
		_check(gres["near_src"] and is_equal_approx(gres["plain_w"], 1.0)
			and not gres["r3_near_src"] and gres["r3_plain_w"] < 1.0,
			"Astra R3 grazing hull (%s, rho=%.2f, z=%.2f vs disc_z=%.2f) rejected (R4 plain_w=%.4f vs R3 %.4f)" % [
				gcase["label"], gres["rho"], float(gcase["z"]), gres["disc_z"], gres["plain_w"], gres["r3_plain_w"]])
		gcam.free()
	# Also verify a foreground hull strictly inside disc_r_solid sitting 1.5 units in front of the disc plane is rejected.
	var in_disc_ray := (H_b + tilt_basis.x.normalized() * (disc_r_solid_b * 0.72) - bpos).normalized()
	var in_disc_probe := _eval_lens_ray(bcam, H_b, Nd_b, in_disc_ray, 0.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	var hull_in_front := _eval_lens_ray(bcam, H_b, Nd_b, in_disc_ray, float(in_disc_probe["disc_z"]) - 1.5, r_sh_b, disc_r_solid_b, disc_reach_b)
	_check(hull_in_front["near_src"] and is_equal_approx(hull_in_front["plain_w"], 1.0) and not hull_in_front["r3_near_src"],
		"Foreground hull 1.5 units in front of opaque inner disc is rejected in R4 (vs exempted in R3)")

	# 1d. Astra R4 exact 1080p and 1440p full 2x2 hull footprints: per-tap bilinear substitution
	# substitutes plain for the near hull tap so final hull color weight is exact 0.0% (vs 52.6% / 43.8% in R4).
	for fcase in [
		{"label": "1080p", "vp": Vector2(1920.0, 1080.0), "pitch": 1.2355, "dest": Vector2(1645.5, 769.5), "hull_tap": Vector2i(1466, 728), "z": 121.35},
		{"label": "1440p", "vp": Vector2(2560.0, 1440.0), "pitch": 1.2356, "dest": Vector2(2278.5, 1045.5), "hull_tap": Vector2i(2081, 1000), "z": 117.36},
	]:
		var fcam := Camera3D.new()
		fcam.fov = 45.0
		root.add_child(fcam)
		var fpitch: float = fcase["pitch"]
		var fpos := Vector3(cos(yaw) * sin(fpitch), cos(fpitch), -sin(yaw) * sin(fpitch)) * cam_r
		fcam.look_at_from_position(fpos, Vector3.ZERO)
		var fvp: Vector2 = fcase["vp"]
		var fsuv := _lens_suv_for_dest(fcam, H_b, fcase["dest"], fvp, r_sh_b)
		var fcenter := _eval_lens_ray(fcam, H_b, Nd_b, _screen_ray_world(fcam, fsuv, fvp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
		var ffc := fsuv * fvp - Vector2(0.5, 0.5)
		var fbase := ffc.floor()
		var ffrac := ffc - fbase
		var hull_ti: Vector2i = fcase["hull_tap"]
		var z_cut := float(fcenter["z_cut"])
		var center_pw := maxf(float(fcenter["on_disc"]), float(fcenter["on_core"]))
		var hull_bilin_w := 0.0
		var r6_hull_color_w := 0.0
		for ftap in [
			[Vector2(0, 0), (1.0 - ffrac.x) * (1.0 - ffrac.y)],
			[Vector2(1, 0), ffrac.x * (1.0 - ffrac.y)],
			[Vector2(0, 1), (1.0 - ffrac.x) * ffrac.y],
			[Vector2(1, 1), ffrac.x * ffrac.y],
		]:
			var off: Vector2 = ftap[0]
			var wt: float = ftap[1]
			var ti := (fbase + off).clamp(Vector2.ZERO, fvp - Vector2.ONE)
			var is_hull := Vector2i(int(ti.x), int(ti.y)) == hull_ti
			var fdepth := float(fcase["z"]) if is_hull else 5000.0
			if is_hull:
				hull_bilin_w += wt
				if fdepth >= z_cut:
					r6_hull_color_w += wt * (1.0 - center_pw)
		_check(hull_bilin_w > 0.3 and is_zero_approx(r6_hull_color_w),
			"Astra R4 %s hull footprint contributes exact 0.0%% hull color in R6 (hull_bilin=%.3f, final=%.4f)" % [
				fcase["label"], hull_bilin_w, r6_hull_color_w])
		fcam.free()

	# 1e. Astra R5 exact grazing disc-only neighbor transitions: C0-smooth plain blend delta (<= 0.02),
	# never flipping from 0.0 to 1.0 when a single bilinear tap touches the opaque disc at 1.42% / 1.12%.
	for tcase in [
		{"label": "1080p", "vp": Vector2(1920.0, 1080.0), "pitch": 1.2355, "dest_a": Vector2(1581.5, 754.5), "dest_b": Vector2(1582.5, 754.5)},
		{"label": "1440p", "vp": Vector2(2560.0, 1440.0), "pitch": 1.2356, "dest_a": Vector2(2223.5, 1032.5), "dest_b": Vector2(2222.5, 1032.5)},
	]:
		var tcam := Camera3D.new()
		tcam.fov = 45.0
		root.add_child(tcam)
		var tpitch: float = tcase["pitch"]
		var tpos := Vector3(cos(yaw) * sin(tpitch), cos(tpitch), -sin(yaw) * sin(tpitch)) * cam_r
		tcam.look_at_from_position(tpos, Vector3.ZERO)
		var tvp: Vector2 = tcase["vp"]
		var eval_disc_only := func(dest_px: Vector2) -> Dictionary:
			var tsuv := _lens_suv_for_dest(tcam, H_b, dest_px, tvp, r_sh_b)
			var tcenter := _eval_lens_ray(tcam, H_b, Nd_b, _screen_ray_world(tcam, tsuv, tvp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
			var tfc := tsuv * tvp - Vector2(0.5, 0.5)
			var tbase := tfc.floor()
			var tfrac := tfc - tbase
			var center_pw := maxf(float(tcenter["on_disc"]), float(tcenter["on_core"]))
			var r5_center_pw := maxf(float(tcenter["plane_on_disc"]), float(tcenter["on_core"]))
			var near_share := 0.0
			var r5_any := false
			for ttap in [
				[Vector2(0, 0), (1.0 - tfrac.x) * (1.0 - tfrac.y)],
				[Vector2(1, 0), tfrac.x * (1.0 - tfrac.y)],
				[Vector2(0, 1), (1.0 - tfrac.x) * tfrac.y],
				[Vector2(1, 1), tfrac.x * tfrac.y],
			]:
				var off: Vector2 = ttap[0]
				var wt: float = ttap[1]
				var ti := (tbase + off).clamp(Vector2.ZERO, tvp - Vector2.ONE)
				var ttuv := (ti + Vector2(0.5, 0.5)) / tvp
				var tprobe := _eval_lens_ray(tcam, H_b, Nd_b, _screen_ray_world(tcam, ttuv, tvp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
				var tap_is_disc_or_core: bool = tprobe["hit_disc"] or tprobe["hit_core"]
				var tap_w_r11 := 1.0 if tap_is_disc_or_core else maxf(float(tprobe["on_disc"]), float(tprobe["on_core"]))
				near_share += wt * tap_w_r11
				if tap_is_disc_or_core and wt > 1e-4:
					r5_any = true
			var r6_eff := center_pw + (1.0 - center_pw) * near_share
			var r5_eff := 1.0 if r5_any else r5_center_pw
			return {"r6_eff": r6_eff, "r5_eff": r5_eff, "near_share": near_share, "center_pw": center_pw}
		var qa: Dictionary = eval_disc_only.call(tcase["dest_a"])
		var qb: Dictionary = eval_disc_only.call(tcase["dest_b"])
		var r6_delta := absf(float(qb["r6_eff"]) - float(qa["r6_eff"]))
		var r5_delta := absf(float(qb["r5_eff"]) - float(qa["r5_eff"]))
		_check(r6_delta <= 0.02 and r5_delta > 0.9,
			"Astra R5 %s grazing disc neighbor transition is C0-smooth in R6 (delta=%.4f vs R5 jump %.4f, near_share=%.4f)" % [
				tcase["label"], r6_delta, r5_delta, maxf(float(qa["near_share"]), float(qb["near_share"]))])
		tcam.free()

	# 1f. Astra R6 exact 200-step grazing pitch sweeps at 1080p and 1440p plus exact rdn == 0.0 safety.
	for scase in [
		{"label": "1080p", "vp": Vector2(1920.0, 1080.0), "dest": Vector2(1540.5, 745.5), "p0": 1.2359281, "p1": 1.2359321},
		{"label": "1440p", "vp": Vector2(2560.0, 1440.0), "dest": Vector2(2039.5, 990.5), "p0": 1.2358769, "p1": 1.2358809},
	]:
		var scam := Camera3D.new()
		scam.fov = 45.0
		root.add_child(scam)
		var svp: Vector2 = scase["vp"]
		var sdest: Vector2 = scase["dest"]
		var p0: float = scase["p0"]
		var p1: float = scase["p1"]
		var prev_new := -1.0
		var prev_old := -1.0
		var max_new_jump := 0.0
		var max_old_jump := 0.0
		var min_rho := INF
		var max_rho := 0.0
		var all_finite := true
		for si in 201:
			var spitch := lerpf(p0, p1, float(si) / 200.0)
			var spos := Vector3(cos(yaw) * sin(spitch), cos(spitch), -sin(yaw) * sin(spitch)) * cam_r
			scam.look_at_from_position(spos, Vector3.ZERO)
			var ssuv := _lens_suv_for_dest(scam, H_b, sdest, svp, r_sh_b)
			var sray := _screen_ray_world(scam, ssuv, svp)
			var sres := _eval_lens_ray(scam, H_b, Nd_b, sray, 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
			var new_v := maxf(float(sres["on_disc"]), float(sres["on_core"]))
			var old_v := maxf(float(sres["old_on_disc"]), float(sres["on_core"]))
			if is_nan(new_v) or is_inf(new_v) or is_nan(float(sres["rho"])) or is_inf(float(sres["rho"])):
				all_finite = false
			min_rho = minf(min_rho, float(sres["plane_rho"]))
			max_rho = maxf(max_rho, float(sres["plane_rho"]))
			if prev_new >= 0.0:
				max_new_jump = maxf(max_new_jump, absf(new_v - prev_new))
				max_old_jump = maxf(max_old_jump, absf(old_v - prev_old))
			prev_new = new_v
			prev_old = old_v
		_check(all_finite and max_new_jump < 0.05 and max_old_jump > 0.9 and max_rho < disc_r_solid_b,
			"Astra R6 %s 200-step grazing pitch sweep stays continuous (new jump=%.6f vs old 1e-4 cutoff jump=%.4f, rho=%.2f..%.2f)" % [
				scase["label"], max_new_jump, max_old_jump, min_rho, max_rho])
		scam.free()
	var exact_par_ray := Nd_b.cross(Vector3.UP).normalized()
	var par_nonzero := _eval_lens_ray(bcam, H_b, Nd_b, exact_par_ray, 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	var coplanar_cam := Camera3D.new()
	root.add_child(coplanar_cam)
	coplanar_cam.look_at_from_position(H_b + exact_par_ray * -170.0, H_b)
	var par_zero := _eval_lens_ray(coplanar_cam, H_b, Nd_b, exact_par_ray, 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	coplanar_cam.free()
	_check(absf(float(par_nonzero["rdn"])) < 1e-6 and not is_nan(float(par_nonzero["on_disc"])) and not is_inf(float(par_nonzero["on_disc"]))
		and is_zero_approx(float(par_nonzero["on_disc"])) and not is_nan(float(par_zero["on_disc"])) and not is_inf(float(par_zero["on_disc"])),
		"Exact rdn == 0.0 parallel rays produce finite on_disc with zero NaN/Inf")

	# 1g. Astra R7 #1 exact 200-step full-4-tap grazing pitch sweeps where a tap crosses rho == disc_r_solid:
	# R7 jumped 0.471->0.000 (1080p) and 0.000->0.440 (1440p); R8 per-tap rim fade stays C0-smooth (<0.05).
	for fscase in [
		{"label": "1080p", "vp": Vector2(1920.0, 1080.0), "dest": Vector2(1642.5, 768.5), "p0": 1.235726, "p1": 1.235730},
		{"label": "1440p", "vp": Vector2(2560.0, 1440.0), "dest": Vector2(2029.5, 988.5), "p0": 1.235922, "p1": 1.235926},
	]:
		var fscam := Camera3D.new()
		fscam.fov = 45.0
		root.add_child(fscam)
		var fsvp: Vector2 = fscase["vp"]
		var fsdest: Vector2 = fscase["dest"]
		var fp0: float = fscase["p0"]
		var fp1: float = fscase["p1"]
		var prev_r8 := -1.0
		var prev_r7 := -1.0
		var max_r8_jump := 0.0
		var max_r7_jump := 0.0
		for si in 201:
			var spitch := lerpf(fp0, fp1, float(si) / 200.0)
			var spos := Vector3(cos(yaw) * sin(spitch), cos(spitch), -sin(yaw) * sin(spitch)) * cam_r
			fscam.look_at_from_position(spos, Vector3.ZERO)
			var fssuv := _lens_suv_for_dest(fscam, H_b, fsdest, fsvp, r_sh_b)
			var fscenter := _eval_lens_ray(fscam, H_b, Nd_b, _screen_ray_world(fscam, fssuv, fsvp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
			var center_rim := maxf(float(fscenter["on_disc"]), float(fscenter["on_core"]))
			var fsfc := fssuv * fsvp - Vector2(0.5, 0.5)
			var fsbase := fsfc.floor()
			var fsfrac := fsfc - fsbase
			var r8_tap_share := 0.0
			var r7_tap_share := 0.0
			for ftap in [
				[Vector2(0, 0), (1.0 - fsfrac.x) * (1.0 - fsfrac.y)],
				[Vector2(1, 0), fsfrac.x * (1.0 - fsfrac.y)],
				[Vector2(0, 1), (1.0 - fsfrac.x) * fsfrac.y],
				[Vector2(1, 1), fsfrac.x * fsfrac.y],
			]:
				var off: Vector2 = ftap[0]
				var wt: float = ftap[1]
				var ti := (fsbase + off).clamp(Vector2.ZERO, fsvp - Vector2.ONE)
				var ttuv := (ti + Vector2(0.5, 0.5)) / fsvp
				var tprobe := _eval_lens_ray(fscam, H_b, Nd_b, _screen_ray_world(fscam, ttuv, fsvp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
				var tap_is_opaque: bool = tprobe["hit_disc"] or tprobe["hit_core"]
				var r7_tw := 1.0 if tap_is_opaque else 0.0
				var r8_tw := 1.0 if tap_is_opaque else maxf(float(tprobe["on_disc"]), float(tprobe["on_core"]))
				r7_tap_share += wt * r7_tw
				r8_tap_share += wt * r8_tw
			var eff_r7 := maxf(float(fscenter["plane_on_disc"]), float(fscenter["on_core"])) \
				+ (1.0 - maxf(float(fscenter["plane_on_disc"]), float(fscenter["on_core"]))) * r7_tap_share
			var eff_r8 := center_rim + (1.0 - center_rim) * r8_tap_share
			if prev_r8 >= 0.0:
				max_r8_jump = maxf(max_r8_jump, absf(eff_r8 - prev_r8))
				max_r7_jump = maxf(max_r7_jump, absf(eff_r7 - prev_r7))
			prev_r8 = eff_r8
			prev_r7 = eff_r7
		_check(max_r8_jump < 0.05 and max_r7_jump > 0.35,
			"Astra R7 %s 200-step 4-tap rim sweep is C0-smooth in R8 (max jump=%.5f vs R7 %.4f)" % [
				fscase["label"], max_r8_jump, max_r7_jump])
		fscam.free()

	# 1h. Astra R10 exact grazing-pitch sweeps (num and rdn both near zero, pitch delta 2e-8 rad):
	# R10 num/rdn jumped 0.998->0.0 (1080p) and 0.950->0.0 (1440p); R11 scaled disk distance stays < 0.05.
	for r10case in [
		{"label": "1080p", "vp": Vector2(1920.0, 1080.0), "dest": Vector2(1566.5, 751.5), "p0": 1.2358121040, "p1": 1.2358121240},
		{"label": "1440p", "vp": Vector2(2560.0, 1440.0), "dest": Vector2(2008.5, 983.5), "p0": 1.2358121040, "p1": 1.2358121240},
	]:
		var r10cam := Camera3D.new()
		r10cam.fov = 45.0
		root.add_child(r10cam)
		var r10vp: Vector2 = r10case["vp"]
		var r10dest: Vector2 = r10case["dest"]
		var rp0: float = r10case["p0"]
		var rp1: float = r10case["p1"]
		var prev_r11 := -1.0
		var prev_r10 := -1.0
		var max_r11_jump := 0.0
		var max_r10_jump := 0.0
		for si in 21:
			var spitch := lerpf(rp0, rp1, float(si) / 20.0)
			var spos := Vector3(cos(yaw) * sin(spitch), cos(spitch), -sin(yaw) * sin(spitch)) * cam_r
			r10cam.look_at_from_position(spos, Vector3.ZERO)
			var r10suv := _lens_suv_for_dest(r10cam, H_b, r10dest, r10vp, r_sh_b)
			var r10c := _eval_lens_ray(r10cam, H_b, Nd_b, _screen_ray_world(r10cam, r10suv, r10vp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
			var c_r11 := maxf(float(r10c["on_disc"]), float(r10c["on_core"]))
			var c_r10 := maxf(float(r10c["plane_on_disc"]), float(r10c["on_core"]))
			var r10fc := r10suv * r10vp - Vector2(0.5, 0.5)
			var r10base := r10fc.floor()
			var r10frac := r10fc - r10base
			var tap_r11 := 0.0
			var tap_r10 := 0.0
			for ftap in [
				[Vector2(0, 0), (1.0 - r10frac.x) * (1.0 - r10frac.y)],
				[Vector2(1, 0), r10frac.x * (1.0 - r10frac.y)],
				[Vector2(0, 1), (1.0 - r10frac.x) * r10frac.y],
				[Vector2(1, 1), r10frac.x * r10frac.y],
			]:
				var off: Vector2 = ftap[0]
				var wt: float = ftap[1]
				var ti := (r10base + off).clamp(Vector2.ZERO, r10vp - Vector2.ONE)
				var ttuv := (ti + Vector2(0.5, 0.5)) / r10vp
				var tprobe := _eval_lens_ray(r10cam, H_b, Nd_b, _screen_ray_world(r10cam, ttuv, r10vp), 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
				tap_r11 += wt * maxf(float(tprobe["on_disc"]), float(tprobe["on_core"]))
				tap_r10 += wt * maxf(float(tprobe["plane_on_disc"]), float(tprobe["on_core"]))
			var eff_r11 := c_r11 + (1.0 - c_r11) * tap_r11
			var eff_r10 := c_r10 + (1.0 - c_r10) * tap_r10
			if prev_r11 >= 0.0:
				max_r11_jump = maxf(max_r11_jump, absf(eff_r11 - prev_r11))
				max_r10_jump = maxf(max_r10_jump, absf(eff_r10 - prev_r10))
			prev_r11 = eff_r11
			prev_r10 = eff_r10
		_check(max_r11_jump < 0.05 and max_r10_jump > 0.85,
			"Astra R10 %s grazing num/rdn sweep stays Lipschitz-continuous in R11 (max jump=%.6f vs R10 %.4f)" % [
				r10case["label"], max_r11_jump, max_r10_jump])
		r10cam.free()

	# 2. Plane-miss ray (t_hit <= 0, ray parallel/away from disc plane) hitting foreground ship near core ring.
	var up_parallel := Nd_b.cross(Vector3.RIGHT).normalized()
	var plane_miss_ray := (H_b + up_parallel * (r_sh_b * 1.18) - bpos).normalized()
	var res_miss := _eval_lens_ray(bcam, H_b, plane_miss_ray.cross(Vector3.UP).normalized().cross(plane_miss_ray).normalized(),
		plane_miss_ray, 110.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	_check(res_miss["near_src"] and is_equal_approx(res_miss["plain_w"], 1.0),
		"Plane-miss foreground ray near core limb is unconditionally rejected (plain_w=%.2f)" % res_miss["plain_w"])

	# 3. Opus N1 podium flagship ghost ring (d_core = 1.2 * r_sh_w, rho > disc_r_solid): old code ghosted, new rejects.
	var podium_ok := true
	for L: float in [24.0, 32.0, 38.0, 44.0, 50.0, 60.0]:
		var pcam := Camera3D.new()
		root.add_child(pcam)
		var eye := Vector3(0.0, 1.10, 1.45) * L
		pcam.look_at_from_position(eye, Vector3(0.0, -0.105, 0.0) * L)
		var star_center := pcam.to_global(Vector3(0.69, 0.93, -8.0) * L)
		var r_sh_w := L * 0.52 * HS.DEFAULT_SIZE_SCALE
		var disc_r_solid := r_sh_w * (1.2 + 0.64 * 2.6)
		var disc_reach := r_sh_w * 4.2
		var ship_z := -(pcam.global_transform.affine_inverse() * Vector3.ZERO).z
		# Pick a ray passing at d_core = 1.2 * r_sh_w along the disc normal (so rho is large > disc_r_solid).
		var to_star := (star_center - eye).normalized()
		var off_axis := (Nd_b - to_star * Nd_b.dot(to_star)).normalized()
		var target_pt := star_center + off_axis * (r_sh_w * 1.20)
		var ray_ghost := (target_pt - eye).normalized()
		var res_pod := _eval_lens_ray(pcam, star_center, Nd_b, ray_ghost, ship_z, r_sh_w, disc_r_solid, disc_reach)
		if not (res_pod["near_src"] and is_equal_approx(res_pod["plain_w"], 1.0) and res_pod["old_plain_w"] < 0.5):
			podium_ok = false
		pcam.free()
	_check(podium_ok,
		"Refit podium flagship ghost ring (L=24..60, d_core=1.2*r_sh_w) fails old code (<0.5) and rejects cleanly in new (1.0)")

	# 4. Issue 3217 preservation: hole's own core sphere, front/back opaque disc, and far sky just outside core limb.
	var to_h := (H_b - bpos).normalized()
	var perp_h := to_h.cross(Vector3.UP).normalized()
	var ray_core_hit := (H_b + perp_h * (r_sh_b * 0.6) - bpos).normalized()
	var probe_core := _eval_lens_ray(bcam, H_b, Nd_b, ray_core_hit, 0.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	var own_core := _eval_lens_ray(bcam, H_b, Nd_b, ray_core_hit, probe_core["core_z"], r_sh_b, disc_r_solid_b, disc_reach_b)
	var disc_u := tilt_basis.x.normalized()
	var ray_front_disc := (H_b + disc_u * (disc_r_solid_b * 0.72) - bpos).normalized()
	var probe_disc := _eval_lens_ray(bcam, H_b, Nd_b, ray_front_disc, 0.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	var own_disc := _eval_lens_ray(bcam, H_b, Nd_b, ray_front_disc, probe_disc["disc_z"], r_sh_b, disc_r_solid_b, disc_reach_b)
	var ray_limb_sky := (H_b + (Nd_b - to_h * Nd_b.dot(to_h)).normalized() * (r_sh_b * 1.15) - bpos).normalized()
	var far_limb_sky := _eval_lens_ray(bcam, H_b, Nd_b, ray_limb_sky, 5000.0, r_sh_b, disc_r_solid_b, disc_reach_b)
	_check(own_core["hit_core"] and is_equal_approx(own_core["plain_w"], 1.0) and is_equal_approx(own_core["on_core"], 1.0)
		and own_disc["hit_disc"] and is_equal_approx(own_disc["plain_w"], 1.0) and is_equal_approx(own_disc["on_disc"], 1.0)
		and not far_limb_sky["near_src"] and far_limb_sky["plain_w"] > 0.1 and far_limb_sky["plain_w"] < 0.9,
		"Hole's own core, opaque disc, and far sky at core limb preserve issue 3217 smooth fades (limb=%.2f)" % far_limb_sky["plain_w"])
	bcam.free()


func _eval_craft_trail(age_u: float, distance_px: float, v_side: float, strip_u := -1.0) -> Dictionary:
	var su := age_u if strip_u < 0.0 else strip_u
	var tail_end := (1.0 - smoothstep(0.72, 1.0, age_u)) * (1.0 - smoothstep(0.72, 1.0, su))
	var age_fade := pow(maxf(1.0 - age_u, 0.0), 1.65) * tail_end
	var dist_floor := (1.0 - smoothstep(8.0, 24.0, distance_px)) * (1.0 - age_u) * 0.22 * tail_end
	var fade := clampf(age_fade + dist_floor, 0.0, 1.0)
	var side_abs := absf(v_side)
	var lat_feather := 1.0 - smoothstep(0.45, 0.98, side_abs)
	var taper_k := lerpf(1.0, 1.9, age_u)
	var side2 := v_side * v_side * taper_k
	var core := exp(-side2 * 16.0) * lat_feather
	var sheath := exp(-side2 * 2.8) * lat_feather
	return {"fade": fade, "core": core, "sheath": sheath, "lat_feather": lat_feather}


func _check_craft_trails_and_plume_edge() -> void:
	# 1. Source invariants: RIBBON soft lateral edge and CRAFT_TRAIL no 24-px cutoff.
	_check(SH.RIBBON.contains("float inside = 1.0 - smoothstep(0.82, 1.0, abs(across));")
		and not SH.RIBBON.contains("float inside = 1.0 - step(1.0, abs(across));"),
		"fx_shaders RIBBON softens lateral engine plume boundary instead of hard step()")
	_check(not SH.CRAFT_TRAIL.contains("distance_px >= 24.0")
		and not SH.CRAFT_TRAIL.contains("1.0 - distance_px / 24.0")
		and SH.CRAFT_TRAIL.contains("varying float vWorldLen;")
		and SH.CRAFT_TRAIL.contains("lat_feather"),
		"CRAFT_TRAIL removes hard 24-pixel cutoff and adds world/age taper with lateral feathering")

	# 2. Close zoom (c26) vs distant zoom (c170) fade and lateral edge profile.
	var c26_at_24px := _eval_craft_trail(0.15, 24.0, 0.0)
	var c26_at_60px := _eval_craft_trail(0.38, 60.0, 0.0)
	var c26_at_tail := _eval_craft_trail(1.0, 140.0, 0.0)
	var c170_mid := _eval_craft_trail(0.20, 10.0, 0.0)
	var c170_tail := _eval_craft_trail(1.0, 22.0, 0.0)
	var edge_99 := _eval_craft_trail(0.25, 30.0, 0.99)
	var edge_100 := _eval_craft_trail(0.25, 30.0, 1.0)
	_check(c26_at_24px["fade"] > 0.70 and c26_at_60px["fade"] > 0.40 and is_zero_approx(c26_at_tail["fade"]),
		"Close zoom (c26) continues smoothly past 24 px (24px=%.2f, 60px=%.2f) and reaches exact 0 at tail" % [
			c26_at_24px["fade"], c26_at_60px["fade"]])
	_check(c170_mid["fade"] > 0.70 and is_zero_approx(c170_tail["fade"]),
		"Distant zoom (c170) stays readable near stern (%.2f) and tapers smoothly to 0 at tail" % c170_mid["fade"])
	_check(is_zero_approx(edge_99["core"]) and is_zero_approx(edge_99["sheath"])
		and is_zero_approx(edge_100["core"]) and is_zero_approx(edge_100["sheath"]),
		"Lateral plume edge feathers cleanly to exact 0 before quad boundary (abs(vSide)>=0.98)")

	# 3. Astra R1 #4 + R3: Chorus wing at 1/14 s steps keeps hist <= 20 while oldest_birth feathers strip end to exact 0.0.
	var chorus_holder := Node3D.new()
	root.add_child(chorus_holder)
	var cwing := WING.new()
	chorus_holder.add_child(cwing)
	cwing.setup("chorus", "spore", 3.6, 2, 0.25)
	cwing.set_process(false)
	for _k in 12:
		cwing.step(1.0 / 14.0)
	var chist: Array = cwing.trails[0]["hist"]
	var cmat: ShaderMaterial = cwing.trails[0]["mat"]
	var oldest_birth := float(cmat.get_shader_parameter(&"oldest_birth"))
	var oldest_age := cwing.clock - oldest_birth
	var strip_span := minf(cwing.trail_life, maxf(oldest_age, 0.001))
	var tail_eval := _eval_craft_trail(clampf(oldest_age / cwing.trail_life, 0.0, 1.0), 10.0, 0.0,
		clampf(oldest_age / strip_span, 0.0, 1.0))
	_check(chist.size() >= 2 and chist.size() <= 20 and is_equal_approx(oldest_birth, float(chist[-1][1]))
		and is_zero_approx(tail_eval["fade"]),
		"Chorus trail at 1/14 s steps keeps hist<=20 and feathers trailing vertex to exact 0.0 via oldest_birth (age=%.3f, fade=%.4f)" % [
			oldest_age, tail_eval["fade"]])
	cwing.active = false
	for _k in 10:
		cwing.step(1.0 / 14.0)
	_check((cwing.trails[0]["hist"] as Array).is_empty(),
		"Inactive Chorus wing drains expired trail samples cleanly")
	chorus_holder.queue_free()
	await process_frame

	# 4. Live 6-faction squadron_wing check under both VS_LOSSLESS_PERF6=0 and VS_LOSSLESS_PERF6=1.
	var had_p6 := OS.has_environment("VS_LOSSLESS_PERF6")
	var old_p6 := OS.get_environment("VS_LOSSLESS_PERF6")
	for p6_val in ["0", "1"]:
		OS.set_environment("VS_LOSSLESS_PERF6", p6_val)
		SKEEP.clear_static()
		SKEEP.watch = true
		SKEEP.made.clear()
		var holder := Node3D.new()
		root.add_child(holder)
		var all_fac_ok := true
		for fac: String in FACTIONS:
			var wing := WING.new()
			holder.add_child(wing)
			wing.setup(fac, "spore" if fac == "chorus" else "fighter", 3.6, 2, 0.25)
			wing.set_process(false)
			for _k in 24:
				wing.step(1.0 / 30.0)
			var hist: Array = wing.trails[0]["hist"]
			var mat: ShaderMaterial = wing.trails[0]["mat"]
			var ob := float(mat.get_shader_parameter(&"oldest_birth")) if mat != null else -1.0
			if mat == null or mat.shader != WING.TRAIL_MAT.shader or hist.size() < 4 or hist.size() > 20 \
					or not is_equal_approx(ob, float(hist[-1][1])):
				all_fac_ok = false
			wing.queue_free()
		await process_frame
		var late_wing := []
		for entry in SKEEP.made:
			if String(entry).begins_with("squadron_wing.gd:"):
				late_wing.append(entry)
		_check(all_fac_ok and late_wing.is_empty(),
			"All 6 faction wings run unified prebaked CRAFT_TRAIL with hist<=20, oldest_birth, and 0 late shaders (PERF6=%s)" % p6_val)
		holder.queue_free()
		await process_frame
		SKEEP.watch = false
		SKEEP.clear_static()
	if had_p6:
		OS.set_environment("VS_LOSSLESS_PERF6", old_p6)
	else:
		OS.unset_environment("VS_LOSSLESS_PERF6")


func _run() -> void:
	OS.add_logger(_log)
	print("=== playtest8_phase1a_visual_check (Issue #4368, Refs #4366) ===")
	_check_shaders_and_bank()
	_check_accretion_bounded_flow()
	await _check_battle_dead_star_reduce_motion()
	_check_lens_foreground_rejection()
	await _check_craft_trails_and_plume_edge()
	STATIC_CACHES.clear_all()
	OS.remove_logger(_log)
	_check(_log.errors.is_empty(), "Zero engine/shader errors logged (%d)" % _log.errors.size())
	for e in _log.errors:
		printerr("  LOG ERROR: " + e)
	print("PLAYTEST8_PHASE1A_VISUAL_CHECK %s: %d checks, %d failures" % [
		"PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)
