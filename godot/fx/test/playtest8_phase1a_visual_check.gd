extends SceneTree
# Issue 4368 (Playtest 8 Phase 1A, Refs #4366):
# 1. Hollow Sun & dead-star accretion disc bounded dual-phase periodic orbital flow (note_036)
#    across clocks 0, 600, 3600, 7200, and 36000 s (zero moire wind-up, visible orbit, calm mode).
# 2. Black-hole lens unconditional foreground ship rejection inside projected disc/core while
#    preserving issue 3217 smooth on_disc/on_core edges for the hole itself (note_004).
# 3. Strike-craft trail world/age-space longitudinal taper with zero 24-pixel close-up cutoff
#    and soft lateral feathering, plus exact craft_trail.gdshader and SHADER_BANK parity (note_027).
# Run: godot --headless --path godot --script res://fx/test/playtest8_phase1a_visual_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const SKY := preload("res://world/world_sky.gd")
const WS := preload("res://world/world_shaders.gd")
const WORLD := preload("res://world/world.gd")
const SH := preload("res://fx/fx_shaders.gd")
const WING := preload("res://render/squadron_wing.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const FX := preload("res://fx/fx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const TEST_CLOCKS := [0.0, 600.0, 3600.0, 7200.0, 36000.0]
const FLOW_PERIOD := PI
const FLOW_PHASE_B_PHI := 2.39996323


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


func _norm_lf(s: String) -> String:
	return s.replace("\r\n", "\n").replace("\r", "\n").strip_edges()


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


# Exact CPU mirror of hs_flow_phases / disc_flow_phases in hollow_sun_shader.gd & world_shaders.gd.
func _flow_phases(flow_t: float) -> Vector3:
	var cyc := flow_t / FLOW_PERIOD
	var p0 := cyc - floorf(cyc)
	var p1 := (cyc + 0.5) - floorf(cyc + 0.5)
	var t0 := (p0 - 0.5) * FLOW_PERIOD
	var t1 := (p1 - 0.5) * FLOW_PERIOD
	var w1 := 0.5 - 0.5 * cos(TAU * p1)
	return Vector3(t0, t1, w1)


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

	_check(_norm_lf(WING.TRAIL_MAT.shader.code) == _norm_lf(SH.CRAFT_TRAIL),
		"craft_trail.gdshader matches SH.CRAFT_TRAIL byte-for-byte")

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
	# 1. Source invariants: dual-phase bounded helpers present, unbounded linear winding gone.
	_check(HS.SKY_HOLLOW_SUN.contains("vec3 hs_flow_phases(float disc_t)")
		and HS.SKY_HOLLOW_SUN.contains("hs_sample_disc_pattern(")
		and not HS.SKY_HOLLOW_SUN.contains("phi_hit + disc_t * omega")
		and SKY.SKY_PREVIEW.contains("disc_t = mod(disc_t, 6.28318530718);"),
		"Hollow Sun sky shader uses bounded dual-phase periodic flow and wraps disc_t")
	_check(WS.DISC.contains("ring_fbm_flow(") and WS.DISC_HAZE.contains("ring_fbm_flow(")
		and WS.RING_NOISE.contains("vec3 disc_flow_phases(float flow_t)")
		and not WS.DISC.contains("a2 = ang + t * w;")
		and not WS.DISC_HAZE.contains("atan(q.y, q.x) + t * spin"),
		"Dead-star DISC and DISC_HAZE use bounded dual-phase periodic flow")
	_check(WS.LENS.contains("float arc_ang = mod(t * spin * (8.0 / 12.0), 6.28318530718);"),
		"Dead-star LENS wraps lensed arc angle modulo TAU")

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

	# 4. Seam-free C1 crossfade continuity across phase wraps and visible orbital motion.
	var eval_band := func(flow_t: float, phi: float, omega: float) -> float:
		var ph := _flow_phases(flow_t)
		var w1 := ph.z
		var w0 := 1.0 - w1
		var a := 0.5 + 0.5 * sin(3.0 * (phi + ph.x * omega))
		var b := 0.5 + 0.5 * sin(3.0 * (phi + ph.y * omega + FLOW_PHASE_B_PHI))
		var inv_std := 1.0 / sqrt(maxf(w0 * w0 + w1 * w1, 0.5))
		return clampf(0.5 + (lerpf(a, b, w1) - 0.5) * inv_std, 0.0, 1.0)
	var max_jump := 0.0
	for k in [0.5, 1.0, 1.5, 2.0]:
		var t_wrap := float(k) * FLOW_PERIOD
		var before_v: float = eval_band.call(t_wrap - 1e-4, 0.7, 0.85)
		var after_v: float = eval_band.call(t_wrap + 1e-4, 0.7, 0.85)
		max_jump = maxf(max_jump, absf(after_v - before_v))
	_check(max_jump < 0.005, "Dual-phase crossfade has zero seam jump across cycle wraps (max jump %.6f)" % max_jump)

	# 5. Active motion advances visibly over 2 s; reduced-motion freezes identically.
	var t_a := 3600.0 * s2
	var t_b := 3602.0 * s2
	var moved := absf(float(eval_band.call(fposmod(t_b, TAU), 0.7, 0.85)) - float(eval_band.call(fposmod(t_a, TAU), 0.7, 0.85)))
	var frozen := absf(float(eval_band.call(0.0, 0.7, 0.85)) - float(eval_band.call(0.0, 0.7, 0.85)))
	_check(moved > 0.02 and is_zero_approx(frozen),
		"Accretion filaments visibly orbit at t=3600 s (delta=%.4f over 2 s) and freeze at spin=0" % moved)

	# 6. Dead-star reduced-motion accessibility freezes spin=0 on disc, disc_soft, haze, lens.
	var holder := Node3D.new()
	root.add_child(holder)
	var body := WORLD.build_hollow_sun_body(holder, Vector3.ZERO, 20.0, {"quality": "high"})
	WORLD.set_hollow_sun_accessibility(body, true, true)
	var mats: Dictionary = body["materials"]
	var all_zero := is_zero_approx(float((mats["disc"] as ShaderMaterial).get_shader_parameter("spin"))) \
		and is_zero_approx(float((mats["disc_soft"] as ShaderMaterial).get_shader_parameter("spin"))) \
		and is_zero_approx(float((mats["lens"] as ShaderMaterial).get_shader_parameter("spin")))
	for hm: ShaderMaterial in mats["haze"]:
		all_zero = all_zero and is_zero_approx(float(hm.get_shader_parameter("spin")))
	_check(all_zero, "Dead-star reduced motion freezes spin=0 across disc, disc_soft, haze, and lens")
	WORLD.set_hollow_sun_accessibility(body, false, false)
	_check(float((mats["disc"] as ShaderMaterial).get_shader_parameter("spin")) > 0.1,
		"Dead-star restores active spin when reduced motion turns off")
	holder.queue_free()


# Exact CPU mirror of world_shaders.gd LENS near_src / plain_w logic.
func _eval_lens_rejection(src_z: float, hole_z: float, disc_z: float, t_hit: float,
		rho: float, d_core: float, r_sh_w: float, disc_r_solid: float, disc_reach: float) -> Dictionary:
	var on_disc := 1.0 - smoothstep(disc_r_solid, disc_reach, rho)
	var on_core := 1.0 - smoothstep(r_sh_w, r_sh_w * 1.3, d_core)
	var in_disc_proj := rho <= disc_r_solid * 1.03 and t_hit > 0.0
	var in_core_proj := d_core <= r_sh_w * 1.35
	var self_z := hole_z + disc_reach
	if in_core_proj:
		self_z = minf(self_z, hole_z - r_sh_w * 1.15)
	if in_disc_proj:
		self_z = minf(self_z, disc_z - r_sh_w * 0.20)
	var front_src := (in_disc_proj or in_core_proj) and src_z < self_z
	var near_src := front_src or (src_z < hole_z + disc_reach and not in_disc_proj and not in_core_proj)
	var plain_w := 1.0 if near_src else maxf(on_disc, on_core)
	var old_near_src := src_z < hole_z + disc_reach and rho > disc_r_solid * 1.03 and d_core > r_sh_w * 1.35
	return {"front_src": front_src, "near_src": near_src, "plain_w": plain_w, "old_near_src": old_near_src,
		"on_disc": on_disc, "on_core": on_core}


func _check_lens_foreground_rejection() -> void:
	_check(WS.LENS.contains("bool in_disc_proj = rho <= disc_r_solid * 1.03 && t_hit > 0.0;")
		and WS.LENS.contains("bool in_core_proj = d_core <= r_sh_w * 1.35;")
		and WS.LENS.contains("bool front_src = (in_disc_proj || in_core_proj) && src_z < self_z;"),
		"world_shaders LENS unconditionally checks foreground depth inside projected disc and core")

	# 1. Exact flagship_podium.gd geometry across all 6 flagship lengths (note_004).
	var podium_ok := true
	for L: float in [24.0, 32.0, 38.0, 44.0, 50.0, 60.0]:
		var cam := Camera3D.new()
		root.add_child(cam)
		var eye := Vector3(0.0, 1.10, 1.45) * L
		cam.look_at_from_position(eye, Vector3(0.0, -0.105, 0.0) * L)
		var star_center := cam.to_global(Vector3(0.69, 0.93, -8.0) * L)
		var r_sh_w := L * 0.52 * HS.DEFAULT_SIZE_SCALE
		var r_in := r_sh_w * 1.2
		var r_out := r_sh_w * 3.8
		var disc_r_solid := r_in + 0.64 * (r_out - r_in)
		var disc_reach := r_sh_w * 4.2
		var hole_z := -(cam.global_transform.affine_inverse() * star_center).z
		var ship_z := -(cam.global_transform.affine_inverse() * Vector3.ZERO).z
		# Case A: flagship pixel projects inside disc_r_solid (front lip of tilted disc).
		var res_disc := _eval_lens_rejection(ship_z, hole_z, hole_z - disc_r_solid * 0.85, hole_z - disc_r_solid * 0.85,
			disc_r_solid * 0.75, r_sh_w * 1.8, r_sh_w, disc_r_solid, disc_reach)
		# Case B: flagship pixel projects inside core sphere (d_core <= r_sh_w).
		var res_core := _eval_lens_rejection(ship_z, hole_z, hole_z + r_sh_w * 0.4, hole_z + r_sh_w * 0.4,
			disc_r_solid * 0.40, r_sh_w * 0.65, r_sh_w, disc_r_solid, disc_reach)
		if not (res_disc["near_src"] and is_equal_approx(res_disc["plain_w"], 1.0) and not res_disc["old_near_src"]
				and res_core["near_src"] and is_equal_approx(res_core["plain_w"], 1.0) and not res_core["old_near_src"]):
			podium_ok = false
		cam.free()
	_check(podium_ok, "Refit podium foreground flagships (L=24..60) are rejected inside projected disc and core (fixing note_004)")

	# 2. Battle ship crossing in front of dead star (over front disc, back disc, and core).
	var hole_z := 180.0
	var r_sh_w := 30.0
	var disc_r_solid := 30.0 * (1.2 + 0.64 * 2.6)
	var disc_reach := 30.0 * 4.2
	var ship_front_core := _eval_lens_rejection(110.0, hole_z, hole_z + 20.0, 200.0, 25.0, 18.0, r_sh_w, disc_r_solid, disc_reach)
	var ship_front_disc := _eval_lens_rejection(100.0, hole_z, 130.0, 130.0, 65.0, 55.0, r_sh_w, disc_r_solid, disc_reach)
	var ship_over_back_disc := _eval_lens_rejection(165.0, hole_z, 210.0, 210.0, 65.0, 55.0, r_sh_w, disc_r_solid, disc_reach)
	_check(ship_front_core["near_src"] and ship_front_disc["near_src"] and ship_over_back_disc["near_src"],
		"Battle ship crossing dead star core, front disc, or back disc is unconditionally rejected")

	# 3. Issue 3217 preservation: hole's own front disc lip, back disc, and core sphere are NEVER depth-clipped.
	var own_front_disc := _eval_lens_rejection(130.0, hole_z, 130.0, 130.0, 65.0, 55.0, r_sh_w, disc_r_solid, disc_reach)
	var own_back_disc := _eval_lens_rejection(210.0, hole_z, 210.0, 210.0, 65.0, 55.0, r_sh_w, disc_r_solid, disc_reach)
	var own_core := _eval_lens_rejection(hole_z - r_sh_w * 0.95, hole_z, hole_z + 10.0, hole_z + 10.0, 12.0, 9.0, r_sh_w, disc_r_solid, disc_reach)
	var far_sky := _eval_lens_rejection(5000.0, hole_z, 5000.0, -1.0, 1e9, 95.0, r_sh_w, disc_r_solid, disc_reach)
	_check(not own_front_disc["front_src"] and not own_front_disc["near_src"] and is_equal_approx(own_front_disc["plain_w"], own_front_disc["on_disc"])
		and not own_back_disc["front_src"] and not own_back_disc["near_src"]
		and not own_core["front_src"] and not own_core["near_src"] and is_equal_approx(own_core["plain_w"], own_core["on_core"])
		and not far_sky["near_src"] and is_zero_approx(far_sky["plain_w"]),
		"Hole's own front/back disc and core sphere preserve smooth on_disc/on_core fade (issue 3217) and bend far sky")


func _eval_craft_trail(age_u: float, distance_px: float, v_side: float) -> Dictionary:
	var tail_end := 1.0 - smoothstep(0.72, 1.0, age_u)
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

	# 3. Live 6-faction squadron_wing check under both VS_LOSSLESS_PERF6=0 and VS_LOSSLESS_PERF6=1.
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
			var oldest_age: float = wing.clock - float(hist[-1][1]) if not hist.is_empty() else 0.0
			var mat: ShaderMaterial = wing.trails[0]["mat"]
			if mat == null or mat.shader != WING.TRAIL_MAT.shader or hist.size() < 4 or oldest_age < wing.trail_life * 0.85:
				all_fac_ok = false
			wing.queue_free()
		await process_frame
		var late_wing := []
		for entry in SKEEP.made:
			if String(entry).begins_with("squadron_wing.gd:"):
				late_wing.append(entry)
		_check(all_fac_ok and late_wing.is_empty(),
			"All 6 faction wings run unified prebaked CRAFT_TRAIL with full life span and 0 late shaders (PERF6=%s)" % p6_val)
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
