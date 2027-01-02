extends SceneTree
## Issue 5390 (Wave A Audio Polish 4B-4):
##   1. PANNING_STRENGTH_3D = 1.0 matches project.godot general/3d_panning_strength=1.0 and gives
##      wider flank stereo separation than the old 1.15 fold-back setting.
##   2. Stacked heavy/capital/boss death headroom attenuation/limiting in death_audio.gd + sfx.gd
##      prevents Master HardLimiter slam when multiple heavy deaths or boss arrival overlap, while
##      leaving single deaths unattenuated and audible.
##   3. Engine and terrain_bed loops start with collision-free golden-ratio staggered offsets from a
##      local deterministic audio RNG (never touching global/rules RNG; safe on zero-length and
##      non-seeking streams; stream.loop_offset stays 0.0).
##   4. Seeded property sweep over stack scaling, headroom bounds, and loop start-offset safety.
## Run: godot --headless --path godot --script res://audio/test/audio_4b4_polish_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const Music := preload("res://music/music_player.gd")
const FXDeath := preload("res://fx/fx_death.gd")
const Rules := preload("res://rules/rules.gd")

var fails: int = 0


class FakeShip extends RefCounted:
	var id := "ship"
	var root := Node3D.new()
	var death_big := true
	var faction := "meridian"
	var death_tier := "capital"
	var flagship := false


class FakeFX extends Node:
	var now := 0.0
	var ships := {}
	var _death_slow_left := 0.0
	var reduce_flashing := false


class SpySfx extends "res://audio/sfx.gd":
	var asked: Array = []

	func play(cue: String, o := {}) -> void:
		asked.append({"cue": cue, "o": o.duplicate(true)})
		super(cue, o)


func _init() -> void:
	GUARD.arm(self, "audio_4b4_polish_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _bus_db(bus_name: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus_name))


func _peak(samples: PackedVector2Array) -> float:
	var peak := 0.0
	for frame: Vector2 in samples:
		if not frame.is_finite():
			return INF
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	return peak


func _capture_peaks(pre_cap: AudioEffectCapture, post_cap: AudioEffectCapture, death_cap: AudioEffectCapture, seconds: float) -> Vector3:
	var pre_peak := 0.0
	var post_peak := 0.0
	var death_peak := 0.0
	var elapsed := 0.0
	while elapsed + 1e-4 < seconds:
		var step := minf(0.15, seconds - elapsed)
		await create_timer(step).timeout
		elapsed += step
		pre_peak = maxf(pre_peak, _peak(pre_cap.get_buffer(pre_cap.get_frames_available())))
		post_peak = maxf(post_peak, _peak(post_cap.get_buffer(post_cap.get_frames_available())))
		death_peak = maxf(death_peak, _peak(death_cap.get_buffer(death_cap.get_frames_available())))
	return Vector3(pre_peak, post_peak, death_peak)


func _run() -> void:
	await process_frame
	var orphans0: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var m := Music.new()
	root.add_child(m)
	m.set_volume(0.7)
	m.set_master(0.8)
	m.set_on(true)

	var s := Sfx.new()
	root.add_child(s)
	await process_frame

	await _check_panning_strength(s)
	await _check_stacked_death_logic_and_observer()
	await _check_stacked_death_live_headroom(s, m)
	await _check_loop_start_offsets(s)
	_check_property_sweep(s)

	s.stop_all(true)
	s.ambient_stop()
	m.release()
	await create_timer(0.15).timeout
	s.free()
	m.free()
	await process_frame
	await process_frame
	var orphans1: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans1 <= orphans0, "teardown leaves zero orphan nodes (%d -> %d)" % [orphans0, orphans1])
	print("audio_4b4_polish_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _measure_flank_sep_db(s: Sfx, cam: Camera3D, cap: AudioEffectCapture, strength: float) -> float:
	s.stop_all(true)
	await process_frame
	var hull := Node3D.new()
	root.add_child(hull)
	hull.position = Vector3(-62.0, 0.0, 0.0)
	s.move_engine("pan_4b4", hull.get_position, "meridian", 0.75, false)
	var voices: Array = s.by_cue.get("engine", [])
	for v in voices:
		for p in v["players"]:
			if p is AudioStreamPlayer3D:
				(p as AudioStreamPlayer3D).panning_strength = strength
	await create_timer(0.32).timeout
	var sep_sum := 0.0
	for side: int in [-1, 1]:
		hull.position = Vector3(62.0 * float(side), 0.0, 0.0)
		await create_timer(0.16).timeout
		cap.clear_buffer()
		await create_timer(0.20).timeout
		var stereo := Vector2.ZERO
		for frame: Vector2 in cap.get_buffer(cap.get_frames_available()):
			stereo += frame * frame
		var loud := stereo.x if side < 0 else stereo.y
		var quiet := stereo.y if side < 0 else stereo.x
		sep_sum += 10.0 * log(maxf(loud / maxf(quiet, 1e-12), 1e-12)) / log(10.0)
	s.stop_all(true)
	hull.free()
	return sep_sum * 0.5


func _check_panning_strength(s: Sfx) -> void:
	var proj_pan := float(ProjectSettings.get_setting("audio/general/3d_panning_strength", 0.5))
	_check(is_equal_approx(proj_pan, 1.0), "project.godot general/3d_panning_strength stays 1.0 (got %.2f)" % proj_pan)
	_check(is_equal_approx(Sfx.PANNING_STRENGTH_3D, 1.0), "Sfx.PANNING_STRENGTH_3D is 1.0 (got %.2f)" % Sfx.PANNING_STRENGTH_3D)

	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 0.0, 170.0)
	cam.make_current()
	s.cam = cam
	await process_frame

	s.stop_all(true)
	s.play("gun_shell", {"pos": Vector3(-30.0, 0.0, 0.0)})
	s.play("boom_l", {"pos": Vector3(30.0, 0.0, 0.0), "death": true})
	s.play("bass_drop", {"pos": Vector3(0.0, 0.0, 0.0), "death": true})
	var p3_count := 0
	var p3_pan_ok := true
	for v in s.active:
		for p in v["players"]:
			if p is AudioStreamPlayer3D:
				p3_count += 1
				if not is_equal_approx((p as AudioStreamPlayer3D).panning_strength, 1.0):
					p3_pan_ok = false
	_check(p3_count >= 3 and p3_pan_ok, "all %d positional 3D players use panning_strength=1.0" % p3_count)

	var eng_bus := AudioServer.get_bus_index("engines")
	var cap := AudioEffectCapture.new()
	cap.buffer_length = 1.0
	AudioServer.add_bus_effect(eng_bus, cap)
	var sep_100 := await _measure_flank_sep_db(s, cam, cap, 1.0)
	var sep_115 := await _measure_flank_sep_db(s, cam, cap, 1.15)
	AudioServer.remove_bus_effect(eng_bus, AudioServer.get_bus_effect_count(eng_bus) - 1)
	_check(sep_100 > 3.0 and sep_100 > sep_115 + 0.05,
		"panning_strength=1.0 (%.3f dB) yields wider stereo staging than legacy 1.15 fold-back (%.3f dB)" % [sep_100, sep_115])

	s.stop_all(true)
	s.cam = null
	cam.free()


func _make_ship(fx: FakeFX, id: String, fac: String, big: bool, tier: String, flag := false) -> FakeShip:
	var ship := FakeShip.new()
	ship.id = id
	ship.faction = fac
	ship.death_big = big
	ship.death_tier = tier
	ship.flagship = flag
	ship.set_meta("death_start", fx.now)
	if big:
		var tl = FXDeath.DeathTimeline.new(true, 2 if tier == "capital" else 1, tier, "blast", false, false)
		ship.set_meta("death_timeline", tl)
	fx.ships[id] = ship
	root.add_child(ship.root)
	return ship


func _check_stacked_death_logic_and_observer() -> void:
	_check(is_equal_approx(Sfx.death_stack_scale(0), 1.0) and is_zero_approx(Sfx.death_headroom_db(0)),
		"zero stack excess applies 1.0x gain and 0.0 dB death headroom trim")
	var mono_ok := true
	var prev_scale := 1.0
	var prev_db := 0.0
	for n in range(1, 9):
		var sc := Sfx.death_stack_scale(n)
		var db := Sfx.death_headroom_db(n)
		if sc > prev_scale + 1e-6 or sc < Sfx.DEATH_STACK_FLOOR - 1e-6 or sc <= 0.0:
			mono_ok = false
		if db > prev_db + 1e-6 or db < Sfx.DEATH_HEADROOM_MAX_DB - 1e-6:
			mono_ok = false
		prev_scale = sc
		prev_db = db
	_check(mono_ok and Sfx.death_stack_scale(2) < 1.0 and Sfx.death_headroom_db(2) < 0.0,
		"stacked death scale and bus headroom trim descend monotonically and stay above audible floors")

	var spy := SpySfx.new()
	root.add_child(spy)
	await process_frame

	# Single capital death via DeathAudio: zero death_stack tag, zero headroom trim.
	var fx := FakeFX.new()
	root.add_child(fx)
	var da := DeathAudio.new()
	da.sfx = spy
	da.fx = fx
	da.set_process(false)
	root.add_child(da)

	var solo := _make_ship(fx, "solo_cap", "meridian", true, "capital", true)
	da.watch(solo.id, Vector3.ZERO)
	solo.set_meta("death_hidden", true)
	fx.now = 1.0
	da._process(0.016)
	fx.now = 1.35
	da._process(0.016)
	fx.now = 1.80
	da._process(0.016)
	var solo_tagged := spy.asked.any(func(r: Dictionary) -> bool: return (r["o"] as Dictionary).has("death_stack"))
	_check(not solo_tagged and is_zero_approx(spy._death_headroom_db),
		"single capital death leaves death_stack unset and applies 0.0 dB headroom trim")
	_check(is_equal_approx(_bus_db("death"), Sfx.EFFECTS_LIFT_DB),
		"single capital death keeps death bus fader at exact EFFECTS_LIFT_DB (%.2f dB)" % _bus_db("death"))

	# Small frigate + one capital dying together must not count frigate as heavy stack,
	# including when the capital advances through its own boom_s core onset, bass_drop, tail and wreck.
	spy.stop_all(true)
	spy.rr.clear()
	spy.asked.clear()
	da.deaths.clear()
	var ref_cap := _make_ship(fx, "ref_eclipse_cap", "eclipse", true, "capital", false)
	da.watch(ref_cap.id, Vector3(15, 0, 0))
	ref_cap.set_meta("death_hidden", true)
	fx.now = 3.0
	da._process(0.016)
	fx.now = 3.40
	da._process(0.016)
	var ref_boom_base := float((spy.by_cue["boom_l"][0]["base"] as Array)[0])
	var ref_bass_base := float((spy.by_cue["bass_drop"][0]["base"] as Array)[0])
	var ref_onset_base := float((spy.by_cue["boom_s"][0]["base"] as Array)[0])

	spy.stop_all(true)
	spy.rr.clear()
	spy.asked.clear()
	da.deaths.clear()
	var small := _make_ship(fx, "escort_s", "sunward", false, "small", false)
	var cap_pair_s := _make_ship(fx, "cap_with_s", "eclipse", true, "capital", false)
	da.watch(small.id, Vector3(-15, 0, 0))
	da.watch(cap_pair_s.id, Vector3(15, 0, 0))
	small.set_meta("death_hidden", true)
	cap_pair_s.set_meta("death_hidden", true)
	fx.now = 4.0
	da._process(0.016)
	fx.now = 4.40
	da._process(0.016)
	fx.now = 4.80
	da._process(0.016)
	var cap_burst_with_small := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_l")
	var pair_tagged := spy.asked.any(func(r: Dictionary) -> bool: return (r["o"] as Dictionary).has("death_stack"))
	var boom_s_voices: Array = spy.by_cue.get("boom_s", [])
	var cap_boom_base := float((spy.by_cue["boom_l"][0]["base"] as Array)[0])
	var cap_bass_base := float((spy.by_cue["bass_drop"][0]["base"] as Array)[0])
	var cap_onset_base := float((boom_s_voices[boom_s_voices.size() - 1]["base"] as Array)[0]) if boom_s_voices.size() >= 2 else -1.0
	_check(cap_burst_with_small.size() == 1 and not pair_tagged and is_zero_approx(spy._death_headroom_db)
		and is_equal_approx(_bus_db("death"), Sfx.EFFECTS_LIFT_DB)
		and is_equal_approx(cap_boom_base, ref_boom_base)
		and is_equal_approx(cap_bass_base, ref_bass_base)
		and is_equal_approx(cap_onset_base, ref_onset_base),
		"frigate + lone capital through core onset keeps 1.0x voice gain and 0.0 dB headroom trim (onset %.4f vs %.4f)" % [cap_onset_base, ref_onset_base])

	# Multiple small frigates and destroyers dying together must stay unattenuated (0.0 dB, no stack trim).
	spy.stop_all(true)
	spy.rr.clear()
	spy.asked.clear()
	da.deaths.clear()
	var small_ships: Array[FakeShip] = []
	for i in 3:
		var frig := _make_ship(fx, "frig_%d" % i, "sunward", false, "small", false)
		small_ships.append(frig)
		da.watch(frig.id, Vector3(float(i) * 6.0, 0, 0))
		frig.set_meta("death_hidden", true)
	for i in 2:
		var dest := _make_ship(fx, "dest_%d" % i, "meridian", false, "destroyer", false)
		small_ships.append(dest)
		da.watch(dest.id, Vector3(-float(i + 1) * 6.0, 0, 0))
		dest.set_meta("death_hidden", true)
	fx.now = 6.0
	da._process(0.016)
	var small_asked_s := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_s")
	var small_asked_m := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_m")
	var small_tagged := spy.asked.any(func(r: Dictionary) -> bool: return (r["o"] as Dictionary).has("death_stack"))
	var small_da_db := spy._death_headroom_db
	# Also start 3 concurrent boom_s + 2 concurrent boom_m on death bus (bypassing shared gap) and verify 1.0x gain.
	spy.stop_all(true)
	spy.rr.clear()
	spy.play("boom_s", {"pos": Vector3.ZERO, "death": true, "variant": "sunward", "gap_key": "fs_ref"})
	var ref_frig_base := float((spy.by_cue["boom_s"][0]["base"] as Array)[0])
	spy.stop_all(true)
	spy.rr.clear()
	spy.play("boom_m", {"pos": Vector3.ZERO, "death": true, "variant": "meridian", "gap_key": "dm_ref"})
	var ref_dest_base := float((spy.by_cue["boom_m"][0]["base"] as Array)[0])
	spy.stop_all(true)
	for i in 3:
		spy.rr.clear()
		spy.play("boom_s", {"pos": Vector3(float(i) * 6.0, 0, 0), "death": true, "variant": "sunward", "gap_key": "fs_%d" % i})
	for i in 2:
		spy.rr.clear()
		spy.play("boom_m", {"pos": Vector3(-float(i + 1) * 6.0, 0, 0), "death": true, "variant": "meridian", "gap_key": "dm_%d" % i})
	var frig_voices: Array = spy.by_cue.get("boom_s", [])
	var dest_voices: Array = spy.by_cue.get("boom_m", [])
	var small_gains_ok := frig_voices.size() == 3 and dest_voices.size() == 2
	for v in frig_voices:
		if not is_equal_approx(float((v["base"] as Array)[0]), ref_frig_base):
			small_gains_ok = false
	for v in dest_voices:
		if not is_equal_approx(float((v["base"] as Array)[0]), ref_dest_base):
			small_gains_ok = false
	_check(small_asked_s.size() == 3 and small_asked_m.size() == 2 and not small_tagged
		and is_zero_approx(small_da_db) and is_zero_approx(spy._death_headroom_db)
		and small_gains_ok and is_equal_approx(_bus_db("death"), Sfx.EFFECTS_LIFT_DB),
		"3 frigates + 2 destroyers dying together keep 1.0x voice gain and 0.0 dB headroom trim")

	# Single defense station sequence (boom_l + 2x boom_m with death: true, as in fx_death._station_boom)
	# and single direct capital sequence (boom_l + bass_drop) must never self-stack.
	spy.stop_all(true)
	spy.rr.clear()
	spy.play("boom_m", {"pos": Vector3(2, 0, 0), "death": true, "variant": "meridian", "gap_key": "st_r1"})
	var ref_station_m0 := float((spy.by_cue["boom_m"][0]["base"] as Array)[0])
	spy.stop_all(true)
	spy.play("boom_m", {"pos": Vector3(-2, 0, 0), "death": true, "variant": "meridian", "gap_key": "st_r2"})
	var ref_station_m1 := float((spy.by_cue["boom_m"][0]["base"] as Array)[0])
	spy.stop_all(true)
	spy.rr.clear()
	spy.play("boom_l", {"pos": Vector3.ZERO, "death": true, "variant": "meridian", "gap_key": "st0"})
	spy.play("boom_m", {"pos": Vector3(2, 0, 0), "death": true, "variant": "meridian", "gap_key": "st1"})
	spy.play("boom_m", {"pos": Vector3(-2, 0, 0), "death": true, "variant": "meridian", "gap_key": "st2"})
	var st_m_voices: Array = spy.by_cue.get("boom_m", [])
	var station_db := spy._death_headroom_db
	var st_m_ok := st_m_voices.size() == 2 \
		and is_equal_approx(float((st_m_voices[0]["base"] as Array)[0]), ref_station_m0) \
		and is_equal_approx(float((st_m_voices[1]["base"] as Array)[0]), ref_station_m1) \
		and is_zero_approx(station_db)
	spy.stop_all(true)
	spy.rr.clear()
	spy.play("boom_l", {"pos": Vector3.ZERO, "death": true, "variant": "meridian"})
	spy.play("bass_drop", {"pos": Vector3.ZERO, "death": true, "variant": "meridian"})
	var single_direct_db := spy._death_headroom_db
	var single_heavy_count := spy._active_heavy_death_count(spy._vnow())
	_check(st_m_ok and is_zero_approx(single_direct_db) and single_heavy_count == 1
		and is_equal_approx(_bus_db("death"), Sfx.EFFECTS_LIFT_DB),
		"single defense station (boom_l + 2x boom_m) and single capital (boom_l + bass_drop) stay at 0.0 dB (station=%.2f direct=%.2f heavy=%d)" % [
			station_db, single_direct_db, single_heavy_count])

	# Exact per-voice 1/sqrt(1+n) scaling (floored at DEATH_STACK_FLOOR) across 4+ stacked distinct boom_l voices.
	spy.stop_all(true)
	for i in 4:
		spy.rr.clear()
		spy.play("boom_l", {"pos": Vector3(float(i) * 4.0, 0, 0), "death": true, "variant": "meridian", "gap_key": "bl_%d" % i})
	var bl_voices: Array = spy.by_cue.get("boom_l", [])
	var bl_scale_ok := bl_voices.size() == 4
	var bl0 := float((bl_voices[0]["base"] as Array)[0]) if bl_scale_ok else 0.0
	if bl_scale_ok:
		for i in 4:
			var got_ratio := float((bl_voices[i]["base"] as Array)[0]) / maxf(bl0, 1e-6)
			if not is_equal_approx(got_ratio, Sfx.death_stack_scale(i)):
				bl_scale_ok = false
	var quad_hr_db := spy._death_headroom_db
	spy.rr.clear()
	spy.play("boom_l", {"pos": Vector3.ZERO, "death": true, "variant": "meridian", "gap_key": "bl_floor", "death_stack": 6})
	var floor_voices: Array = spy.by_cue.get("boom_l", [])
	var floor_ratio := float((floor_voices[floor_voices.size() - 1]["base"] as Array)[0]) / maxf(bl0, 1e-6)
	_check(bl_scale_ok and is_equal_approx(quad_hr_db, Sfx.death_headroom_db(3))
		and is_equal_approx(floor_ratio, Sfx.DEATH_STACK_FLOOR)
		and is_equal_approx(spy._death_headroom_db, Sfx.DEATH_HEADROOM_MAX_DB),
		"4+ distinct heavy deaths apply exact 1/sqrt(1+n) scaling, 0.40 floor (%.2f), and %.2f -> %.2f dB headroom trim" % [
			floor_ratio, quad_hr_db, spy._death_headroom_db])

	# Three simultaneous big/capital/flagship deaths: ship 0 stays unstacked; ships 1 and 2 carry stack 1 and 2.
	spy.stop_all(true)
	spy.asked.clear()
	da.deaths.clear()
	var c0 := _make_ship(fx, "cap_0", "meridian", true, "capital", true)
	var c1 := _make_ship(fx, "cap_1", "eclipse", true, "capital", false)
	var c2 := _make_ship(fx, "cap_2", "hullbreakers", true, "cruiser", false)
	da.watch(c0.id, Vector3(-20, 0, 0))
	da.watch(c1.id, Vector3(0, 0, 0))
	da.watch(c2.id, Vector3(20, 0, 0))
	for sh: FakeShip in [c0, c1, c2]:
		sh.set_meta("death_hidden", true)
	fx.now = 8.0
	da._process(0.016)
	fx.now = 8.40
	da._process(0.016)
	fx.now = 8.80
	da._process(0.016)
	var booms := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_l")
	var basses := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "bass_drop")
	var cores := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_s")
	_check(booms.size() == 3 and not (booms[0]["o"] as Dictionary).has("death_stack")
		and int((booms[1]["o"] as Dictionary).get("death_stack", 0)) == 1
		and int((booms[2]["o"] as Dictionary).get("death_stack", 0)) == 2,
		"3 simultaneous big splits assign death_stack 0, 1, 2 cleanly without dropping any hull")
	_check(basses.size() == 3 and not (basses[0]["o"] as Dictionary).has("death_stack")
		and int((basses[1]["o"] as Dictionary).get("death_stack", 0)) == 1
		and int((basses[2]["o"] as Dictionary).get("death_stack", 0)) == 2,
		"3 simultaneous capital bass_drops assign death_stack 0, 1, 2 cleanly")
	_check(cores.size() == 3 and not (cores[0]["o"] as Dictionary).has("death_stack")
		and int((cores[1]["o"] as Dictionary).get("death_stack", 0)) == 1
		and int((cores[2]["o"] as Dictionary).get("death_stack", 0)) == 2,
		"3 simultaneous core onsets assign death_stack 0, 1, 2 cleanly")
	_check(spy._death_headroom_db < 0.0 and spy._death_headroom_db >= Sfx.DEATH_HEADROOM_MAX_DB,
		"3 stacked deaths engage bounded death-bus headroom trim (%.2f dB)" % spy._death_headroom_db)

	# Pause freeze + release timing + stop_all reset on _death_headroom_now.
	var held_before := Sfx._clock_held
	var lost_before := Sfx._clock_lost
	Sfx._clock_lost = 0.0
	Sfx._clock_held = 500.0
	spy.stop_all(true)
	spy._apply_death_headroom(2, 500.0)
	var armed_db := spy._death_headroom_now(500.0)
	var held_db := spy._death_headroom_now(500.0 + Sfx.DEATH_HEADROOM_HOLD_S * 0.5)
	var mid_rel := spy._death_headroom_now(500.0 + Sfx.DEATH_HEADROOM_HOLD_S + Sfx.DEATH_HEADROOM_RELEASE_S * 0.5)
	var done_rel := spy._death_headroom_now(500.0 + Sfx.DEATH_HEADROOM_HOLD_S + Sfx.DEATH_HEADROOM_RELEASE_S + 0.01)
	_check(is_equal_approx(armed_db, Sfx.death_headroom_db(2)) and is_equal_approx(held_db, armed_db)
		and mid_rel > armed_db and mid_rel < 0.0 and is_zero_approx(done_rel),
		"headroom trim holds across hold window, releases linearly, and returns to 0.0 dB (%.2f -> %.2f -> %.2f)" % [armed_db, mid_rel, done_rel])
	spy._apply_death_headroom(3, 500.0)
	spy.stop_all(true)
	_check(is_zero_approx(spy._death_headroom_db) and is_zero_approx(spy._death_headroom_until),
		"stop_all clears stacked-death headroom trim immediately")

	# Legacy mode and muted death bus bypass headroom trim.
	spy.legacy = true
	spy._apply_death_headroom(3, 500.0)
	var legacy_zero := is_zero_approx(spy._death_headroom_db)
	spy.legacy = false
	spy.set_effects_volume(0.0)
	spy._apply_death_headroom(3, 500.0)
	var muted_zero := is_zero_approx(spy._death_headroom_db)
	spy.set_effects_volume(1.0)
	_check(legacy_zero and muted_zero, "legacy mode and muted death bus bypass stacked-death headroom trim")

	# Past STACK_WINDOW_S, a fresh single capital death resets back to stack 0.
	spy.stop_all(true)
	spy.asked.clear()
	fx.now = 12.0
	var late_cap := _make_ship(fx, "late_cap", "meridian", true, "capital", false)
	da.watch(late_cap.id, Vector3.ZERO)
	late_cap.set_meta("death_hidden", true)
	da._process(0.016)
	var late_booms := spy.asked.filter(func(r: Dictionary) -> bool: return r["cue"] == "boom_l")
	_check(late_booms.size() == 1 and not (late_booms[0]["o"] as Dictionary).has("death_stack"),
		"after STACK_WINDOW_S elapses, a new single capital death returns to full 1.0x unstacked gain")

	Sfx._clock_held = held_before
	Sfx._clock_lost = lost_before
	for sh: FakeShip in [solo, ref_cap, small, cap_pair_s, c0, c1, c2, late_cap] + small_ships:
		sh.root.free()
	da.free()
	fx.free()
	spy.stop_all(true)
	spy.free()
	await process_frame


func _check_stacked_death_live_headroom(s: Sfx, m: Music) -> void:
	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.make_current()
	s.cam = cam
	await process_frame

	var pre_cap := AudioEffectCapture.new()
	pre_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(0, pre_cap, 0)
	var post_cap := AudioEffectCapture.new()
	post_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(0, post_cap)
	var d_idx := AudioServer.get_bus_index("death")
	var death_cap := AudioEffectCapture.new()
	death_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(d_idx, death_cap)

	var out_ceil := db_to_linear(-0.99)
	for cam_z: float in [170.0, 26.0]:
		cam.global_position = Vector3(0.0, 0.0, cam_z)
		for vol: float in [0.8, 1.0]:
			s.set_volume(vol)
			m.set_master(vol)
			# 1. Two overlapping capitals (audio_5050_paired_proof "pair" stress).
			s.stop_all(true)
			await create_timer(0.04).timeout
			pre_cap.clear_buffer()
			post_cap.clear_buffer()
			death_cap.clear_buffer()
			s.play("bass_drop", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "c1"})
			s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "c1"})
			s.play("bass_drop", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "c2"})
			s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "c2"})
			var pair_p := await _capture_peaks(pre_cap, post_cap, death_cap, 0.45)
			var pair_pre_db := linear_to_db(maxf(pair_p.x, 1e-6))
			var pair_red_db := pair_pre_db - linear_to_db(maxf(pair_p.y, 1e-6))
			_check(pair_p.x > 0.05 and pair_red_db <= 1.0 and pair_p.y <= out_ceil,
				"cam%d vol=%.1f 2-capital stack stays audible with <= 1.0 dB limiting (pre=%.2f dBFS red=%.2f dB)" % [
					int(cam_z), vol, pair_pre_db, pair_red_db])

			# 2. Four overlapping capital breaks + two bass drops + two core onsets.
			s.stop_all(true)
			await create_timer(0.04).timeout
			pre_cap.clear_buffer()
			post_cap.clear_buffer()
			death_cap.clear_buffer()
			for i in 4:
				s.play("boom_l", {"pos": Vector3(float(i) * 4.0 - 6.0, 0, 0), "death": true, "gap_key": "q%d" % i})
			for i in 2:
				s.play("bass_drop", {"pos": Vector3(float(i) * 8.0 - 4.0, 0, 0), "death": true, "gap_key": "q%d" % i})
				s.play("boom_s", {"pos": Vector3(float(i) * 8.0 - 4.0, 0, 0), "death": true, "gain": 0.8, "gap_key": "q%d" % i})
			var quad_p := await _capture_peaks(pre_cap, post_cap, death_cap, 0.45)
			var quad_pre_db := linear_to_db(maxf(quad_p.x, 1e-6))
			var quad_red_db := quad_pre_db - linear_to_db(maxf(quad_p.y, 1e-6))
			_check((s.by_cue.get("boom_l", []) as Array).size() == 4 and quad_p.x > 0.05 and quad_red_db <= 1.0 and quad_p.y <= out_ceil,
				"cam%d vol=%.1f 4-capital stack plays all 4 breaks with <= 1.0 dB limiting (pre=%.2f dBFS red=%.2f dB)" % [
					int(cam_z), vol, quad_pre_db, quad_red_db])

			# 3. Boss arrival + 2 capitals + live battle music (audio_5050_paired_proof "combined" stress).
			s.stop_all(true)
			await create_timer(0.04).timeout
			m.play_battle("voidsworn", "chorus")
			m._process(Music.FADE_IN)
			pre_cap.clear_buffer()
			post_cap.clear_buffer()
			death_cap.clear_buffer()
			s.play("evt_boss_arrival")
			s.play("bass_drop", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "b1"})
			s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "b1"})
			s.play("bass_drop", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "b2"})
			s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "b2"})
			var comb_p := await _capture_peaks(pre_cap, post_cap, death_cap, 0.55)
			var comb_pre_db := linear_to_db(maxf(comb_p.x, 1e-6))
			var comb_red_db := comb_pre_db - linear_to_db(maxf(comb_p.y, 1e-6))
			_check(comb_p.x > 0.05 and comb_red_db <= 1.5 and comb_p.y <= out_ceil,
				"cam%d vol=%.1f boss+2cap+music prevents 4.2-7.3 dB slam (pre=%.2f dBFS red=%.2f dB)" % [
					int(cam_z), vol, comb_pre_db, comb_red_db])
			m.stop(0.0)

	# 4. Issue 5409: deterministic 6-seed constructive-phase sweeps at worst-case cam26 vol=1.0
	#    for both 2-capital stack (<= 1.0 dB) and boss+2cap+music (<= 1.5 dB, covering both battle tracks).
	cam.global_position = Vector3(0.0, 0.0, 26.0)
	s.set_volume(1.0)
	m.set_master(1.0)
	var sweep_seeds: Array[int] = [202, 404, 5409, 29166, 84599, 147951]
	var pair_sweep_ok := true
	var pair_worst_pre := -INF
	var pair_worst_red := -INF
	for sd: int in sweep_seeds:
		seed(sd)
		m.stop(0.0)
		s.stop_all(true)
		await create_timer(0.04).timeout
		pre_cap.clear_buffer()
		post_cap.clear_buffer()
		death_cap.clear_buffer()
		s.play("bass_drop", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "sc1"})
		s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "sc1"})
		s.play("bass_drop", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "sc2"})
		s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "sc2"})
		var sp := await _capture_peaks(pre_cap, post_cap, death_cap, 0.45)
		var sp_pre := linear_to_db(maxf(sp.x, 1e-6))
		var sp_red := sp_pre - linear_to_db(maxf(sp.y, 1e-6))
		pair_worst_pre = maxf(pair_worst_pre, sp_pre)
		pair_worst_red = maxf(pair_worst_red, sp_red)
		if not (sp.x > 0.05 and sp_red <= 1.0 and sp.y <= out_ceil):
			pair_sweep_ok = false
	_check(pair_sweep_ok,
		"cam26 vol=1.0 2-capital 6-seed sweep holds <= 1.0 dB limiting across constructive phase alignments (worst pre=%.2f dBFS red=%.2f dB)" % [
			pair_worst_pre, pair_worst_red])

	var boss_sweep_ok := true
	var boss_worst_pre := -INF
	var boss_worst_red := -INF
	for sd: int in sweep_seeds:
		seed(sd)
		m.stop(0.0)
		s.stop_all(true)
		await create_timer(0.04).timeout
		m.play_battle("voidsworn", "chorus")
		m._process(Music.FADE_IN)
		pre_cap.clear_buffer()
		post_cap.clear_buffer()
		death_cap.clear_buffer()
		s.play("evt_boss_arrival")
		s.play("bass_drop", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "sb1"})
		s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "sb1"})
		s.play("bass_drop", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "sb2"})
		s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "sb2"})
		var bp := await _capture_peaks(pre_cap, post_cap, death_cap, 0.55)
		var bp_pre := linear_to_db(maxf(bp.x, 1e-6))
		var bp_red := bp_pre - linear_to_db(maxf(bp.y, 1e-6))
		boss_worst_pre = maxf(boss_worst_pre, bp_pre)
		boss_worst_red = maxf(boss_worst_red, bp_red)
		if not (bp.x > 0.05 and bp_red <= 1.5 and bp.y <= out_ceil):
			boss_sweep_ok = false
		m.stop(0.0)
	_check(boss_sweep_ok,
		"cam26 vol=1.0 boss+2cap+music 6-seed sweep holds <= 1.5 dB limiting across both tracks and phases (worst pre=%.2f dBFS red=%.2f dB)" % [
			boss_worst_pre, boss_worst_red])
	randomize()

	# Boss arrival stinger must not attenuate a single lone capital death (in either order),
	# and must deepen headroom trim and scale the overlapping boss stinger when 2+ heavy deaths actually stack.
	s.stop_all(true)
	s.set_volume(0.8)
	m.set_master(0.8)
	s.play("evt_boss_arrival")
	var solo_boss_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var solo_boss_db0: float = (solo_boss_v["players"][0] as AudioStreamPlayer).volume_db
	s.stop_all(true)
	s.play("boom_l", {"pos": Vector3.ZERO, "death": true})
	s.play("bass_drop", {"pos": Vector3.ZERO, "death": true})
	var solo_db := s._death_headroom_db
	s.play("evt_boss_arrival")
	var solo_after_boss_db := s._death_headroom_db
	var solo_boss_after_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var solo_boss_after_db0: float = (solo_boss_after_v["players"][0] as AudioStreamPlayer).volume_db
	s.stop_all(true)
	s.play("evt_boss_arrival")
	s.play("boom_l", {"pos": Vector3.ZERO, "death": true})
	s.play("bass_drop", {"pos": Vector3.ZERO, "death": true})
	var boss_then_solo_db := s._death_headroom_db
	var boss_then_solo_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var boss_then_solo_db0: float = (boss_then_solo_v["players"][0] as AudioStreamPlayer).volume_db
	_check(is_zero_approx(solo_db) and is_zero_approx(solo_after_boss_db) and is_zero_approx(boss_then_solo_db)
		and is_equal_approx(solo_boss_after_db0, solo_boss_db0) and is_equal_approx(boss_then_solo_db0, solo_boss_db0),
		"boss arrival overlapping a single capital death keeps 0.0 dB headroom trim and 1.0x stinger level in both orders (%.2f / %.2f / %.2f)" % [
			solo_db, solo_after_boss_db, boss_then_solo_db])

	var want_boss_db0: float = solo_boss_db0 + linear_to_db(Sfx.death_stack_scale(2))
	s.stop_all(true)
	s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "r1"})
	s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "r2"})
	var two_cap_db := s._death_headroom_db
	s.play("evt_boss_arrival")
	var two_cap_boss_db := s._death_headroom_db
	var two_cap_boss_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var two_cap_boss_p0: float = (two_cap_boss_v["players"][0] as AudioStreamPlayer).volume_db
	s.stop_all(true)
	s.play("evt_boss_arrival")
	s.play("bass_drop", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "rb1"})
	s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "rb1"})
	s.play("bass_drop", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "rb2"})
	s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "rb2"})
	var boss_first_db := s._death_headroom_db
	var boss_first_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var boss_first_p0: float = (boss_first_v["players"][0] as AudioStreamPlayer).volume_db
	_check(is_equal_approx(two_cap_db, Sfx.death_headroom_db(1))
		and is_equal_approx(two_cap_boss_db, Sfx.death_headroom_db(2))
		and is_equal_approx(boss_first_db, Sfx.death_headroom_db(2))
		and is_equal_approx(two_cap_boss_p0, want_boss_db0)
		and is_equal_approx(boss_first_p0, want_boss_db0),
		"boss arrival overlapping 2 stacked heavy deaths deepens headroom trim (%.2f -> %.2f dB) and scales stinger once in both orders (%.2f / %.2f vs %.2f dB)" % [
			two_cap_db, two_cap_boss_db, two_cap_boss_p0, boss_first_p0, want_boss_db0])

	# Muted death bus (effects_vol = 0.0) must never attenuate an overlapping boss arrival stinger on ui bus.
	s.stop_all(true)
	s.set_effects_volume(0.0)
	s.play("boom_l", {"pos": Vector3(-10, 0, 0), "death": true, "gap_key": "m1"})
	s.play("boom_l", {"pos": Vector3(10, 0, 0), "death": true, "gap_key": "m2"})
	s.play("evt_boss_arrival")
	var muted_boss_v: Dictionary = (s.by_cue["evt_boss_arrival"] as Array)[0]
	var muted_boss_p0: float = (muted_boss_v["players"][0] as AudioStreamPlayer).volume_db
	s.set_effects_volume(1.0)
	_check(is_zero_approx(s._death_headroom_db) and is_equal_approx(muted_boss_p0, solo_boss_db0),
		"muted death bus leaves overlapping boss stinger at full 1.0x level (%.2f vs %.2f dB)" % [muted_boss_p0, solo_boss_db0])

	s.stop_all(true)
	AudioServer.remove_bus_effect(d_idx, AudioServer.get_bus_effect_count(d_idx) - 1)
	AudioServer.remove_bus_effect(0, 2)
	AudioServer.remove_bus_effect(0, 0)
	s.cam = null
	cam.free()


func _circ_dist(a: float, b: float) -> float:
	var d := absf(a - b)
	return minf(d, 1.0 - d)


func _check_loop_start_offsets(s: Sfx) -> void:
	s.stop_all(true)
	var anchor := func() -> Vector3: return Vector3.ZERO

	# 1. Six identical Sunward engine loops must start at non-zero, non-colliding phases with loop_offset == 0.0.
	var phases: Array[float] = []
	var all_bounds_ok := true
	for i in 6:
		s.move_engine("eng_sun_%d" % i, anchor, "sunward", 0.75, false, false)
	var eng_voices: Array = s.by_cue.get("engine", [])
	_check(eng_voices.size() == 6, "six identical Sunward engine loops all start concurrently (%d)" % eng_voices.size())
	await process_frame
	for v in eng_voices:
		var p: AudioStreamPlayer3D = v["players"][0] as AudioStreamPlayer3D
		var st := p.stream as AudioStreamOggVorbis
		var off := float(p.get_meta("loop_start_offset", -1.0))
		var length := st.get_length()
		var live_pos := p.get_playback_position()
		if not (p.playing and st.loop and is_zero_approx(st.loop_offset) and off > 0.0 and off < length and live_pos > 0.0):
			all_bounds_ok = false
		phases.append(off / length)
	var min_sep := 1.0
	for i in phases.size():
		for j in range(i + 1, phases.size()):
			min_sep = minf(min_sep, _circ_dist(phases[i], phases[j]))
	_check(all_bounds_ok, "all 6 identical engine loops start at safe in-bounds non-zero offsets with loop_offset=0.0")
	_check(min_sep >= 0.04, "6 identical engine loops keep >= 4%% circular phase separation (min=%.3f)" % min_sep)
	s.stop_all(true)

	# 2. Multi-layer engine (Glasswrights: ship + craft accent) staggers both layers safely inside each stream's length.
	s.move_engine("eng_gla_0", anchor, "glasswrights", 0.75, false, false)
	s.move_engine("eng_gla_1", anchor, "glasswrights", 0.75, false, false)
	var gla_voices: Array = s.by_cue.get("engine", [])
	var multi_ok := gla_voices.size() == 2
	for v in gla_voices:
		var ps: Array = v["players"]
		multi_ok = multi_ok and ps.size() == 2
		for p_node in ps:
			var p3 := p_node as AudioStreamPlayer3D
			var off := float(p3.get_meta("loop_start_offset", -1.0))
			multi_ok = multi_ok and off > 0.0 and off < p3.stream.get_length()
	if multi_ok:
		var l0_a := float((gla_voices[0]["players"][0] as Node).get_meta("loop_start_offset", 0.0))
		var l0_b := float((gla_voices[1]["players"][0] as Node).get_meta("loop_start_offset", 0.0))
		var l1_a := float((gla_voices[0]["players"][1] as Node).get_meta("loop_start_offset", 0.0))
		var l1_b := float((gla_voices[1]["players"][1] as Node).get_meta("loop_start_offset", 0.0))
		multi_ok = not is_equal_approx(l0_a, l0_b) and not is_equal_approx(l1_a, l1_b)
	_check(multi_ok, "multi-layer Glasswrights engine staggers both layers distinctly within each stream's length")
	s.stop_all(true)

	# 3. Terrain beds randomize start offset by default (even when caller omits random_offset),
	#    while explicit random_offset=false stays at 0.0; bridge layer also uses safe local offset.
	s.ambient_start()
	s.terrain_bed("evt_gravity_well")
	s.terrain_bed("evt_nebula_bed")
	await process_frame
	for bed_name: String in ["ambient_bed", "evt_gravity_well", "evt_nebula_bed"]:
		var bed: AudioStreamPlayer = s._terrain_beds.get(bed_name)
		var off := float(bed.get_meta("loop_start_offset", -1.0)) if bed != null else -1.0
		var st := bed.stream as AudioStreamOggVorbis if bed != null else null
		_check(bed != null and bed.playing and st != null and st.loop and is_zero_approx(st.loop_offset)
			and off > 0.0 and off < st.get_length() and bed.get_playback_position() > 0.0,
			"%s starts with safe randomized offset (%.2f s / %.2f s) and loop_offset=0.0" % [
				bed_name, off, st.get_length() if st != null else 0.0])
	var amb_off := float(s._amb.get_meta("loop_start_offset", -1.0)) if s._amb != null else -1.0
	_check(s._amb != null and s._amb.playing and amb_off > 0.0 and amb_off <= s._amb.stream.get_length() * 0.5,
		"bridge ambient bed starts with safe local offset in first half (%.2f s)" % amb_off)
	s.stop_all(true)
	s.ambient_stop()
	s.terrain_bed("evt_gravity_well", false)
	var opt_out_bed: AudioStreamPlayer = s._terrain_beds.get("evt_gravity_well")
	_check(opt_out_bed != null and is_zero_approx(float(opt_out_bed.get_meta("loop_start_offset", -1.0))),
		"terrain_bed(name, false) preserves explicit 0.0 start opt-out")
	s.stop_all(true)

	# 4. Global RNG and gameplay Rules RNG isolation: loop offset draws never perturb global or rules RNG.
	seed(424242)
	var ref_global: Array[float] = []
	for _i in 6:
		ref_global.append(randf())
	seed(424242)
	s.ambient_start()
	s.terrain_bed("evt_gravity_well")
	s.terrain_bed("evt_nebula_bed")
	var sample_st: AudioStream = s._terrain_beds["evt_gravity_well"].stream
	for k in 20:
		s._loop_start_offset(sample_st, "iso_test_%d" % (k % 3))
	var after_global: Array[float] = []
	for _i in 6:
		after_global.append(randf())
	_check(ref_global == after_global, "terrain_bed, ambient_start and _loop_start_offset leave global RNG bit-exact")
	s.stop_all(true)
	s.ambient_stop()

	var r_a := Rules.new()
	var r_b := Rules.new()
	r_a.rng.rnd_seed(98765)
	r_b.rng.rnd_seed(98765)
	for _i in 10:
		s.move_engine("rng_eng_%d" % _i, anchor, "meridian", 0.75, false)
	s.terrain_bed("evt_nebula_bed")
	var rules_exact := true
	for _i in 16:
		if r_a.rnd() != r_b.rnd():
			rules_exact = false
	_check(rules_exact, "engine and terrain_bed loop offsets never perturb gameplay rules RNG")
	s.stop_all(true)

	# 5. Safe fallback to 0.0 for null, non-seeking, meta, zero-length, and sub-threshold short streams.
	var gen := AudioStreamGenerator.new()
	var mic := AudioStreamMicrophone.new()
	var poly := AudioStreamPolyphonic.new()
	var meta := AudioStreamRandomizer.new()
	var empty_ogg := AudioStreamOggVorbis.new()
	var empty_wav := AudioStreamWAV.new()
	var short_wav := AudioStreamWAV.new()
	short_wav.format = AudioStreamWAV.FORMAT_16_BITS
	short_wav.mix_rate = 44100
	var short_bytes := PackedByteArray()
	short_bytes.resize(3528)   # 0.04 s at 44100 Hz 16-bit mono (<= LOOP_OFFSET_MIN_LEN_S)
	short_wav.data = short_bytes
	var unsafe_streams: Array = [
		["null", null],
		["AudioStreamGenerator", gen],
		["AudioStreamMicrophone", mic],
		["AudioStreamPolyphonic", poly],
		["AudioStreamRandomizer", meta],
		["empty Ogg", empty_ogg],
		["empty WAV", empty_wav],
		["short 40ms WAV", short_wav],
	]
	var unsafe_ok := true
	for row: Array in unsafe_streams:
		var st: AudioStream = row[1] as AudioStream
		var can := Sfx._can_seek_loop_stream(st)
		var off := s._loop_start_offset(st, "unsafe_" + str(row[0]))
		if can or not is_zero_approx(off):
			unsafe_ok = false
	_check(unsafe_ok, "null, non-seeking, meta, zero-length and ultra-short streams safely return 0.0 offset")

	# Live _start_voice on engine cue with a non-seeking AudioStreamGenerator layer must not error.
	var started_gen := s._start_voice("engine", {"pos": Vector3.ZERO, "tag": "gen_test"}, [{"g": 1.0, "r": 1.0, "d": 0.0, "pj": 0.0, "st": gen}])
	var gen_voices: Array = s.by_cue.get("engine", [])
	var gen_off := float((gen_voices[0]["players"][0] as Node).get_meta("loop_start_offset", -1.0)) if not gen_voices.is_empty() else -1.0
	_check(started_gen and is_zero_approx(gen_off), "engine voice with non-seeking AudioStreamGenerator starts cleanly at 0.0 offset")
	s.stop_all(true)

	# 6. Deterministic reproducibility across two fresh Sfx instances.
	var s1 := Sfx.new()
	var s2 := Sfx.new()
	root.add_child(s1)
	root.add_child(s2)
	await process_frame
	var seq1: Array[float] = []
	var seq2: Array[float] = []
	for i in 8:
		seq1.append(s1._loop_start_offset(sample_st, "det_key"))
		seq2.append(s2._loop_start_offset(sample_st, "det_key"))
	_check(seq1 == seq2 and seq1[0] > 0.0, "fresh Sfx instances produce deterministic repeatable staggered loop offsets")
	s1.stop_all(true)
	s2.stop_all(true)
	s1.free()
	s2.free()
	await process_frame


func _check_property_sweep(s: Sfx) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5390
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 1000
	var all_ok := true
	for _i in 80:
		var ex := rng.randi_range(-2, 10)
		var want_scale := 1.0 if ex <= 0 else maxf(Sfx.DEATH_STACK_FLOOR, 1.0 / sqrt(1.0 + float(ex)))
		var want_db := 0.0 if ex <= 0 else maxf(Sfx.DEATH_HEADROOM_MAX_DB, Sfx.DEATH_HEADROOM_STEP_DB - 1.0 * float(ex - 1))
		if not is_equal_approx(Sfx.death_stack_scale(ex), want_scale):
			all_ok = false
		if not is_equal_approx(Sfx.death_headroom_db(ex), want_db):
			all_ok = false
		var samples := rng.randi_range(0, 5000)
		var bytes := PackedByteArray()
		bytes.resize(samples * 2)
		wav.data = bytes
		var length := wav.get_length()
		var max_frac := rng.randf_range(0.1, 1.0)
		var off := s._loop_start_offset(wav, "sweep_%d" % (rng.randi() % 5), max_frac)
		if not is_finite(off) or off < 0.0:
			all_ok = false
		if length <= Sfx.LOOP_OFFSET_MIN_LEN_S:
			if not is_zero_approx(off):
				all_ok = false
		else:
			var margin := minf(Sfx.LOOP_OFFSET_END_MARGIN_S, length * 0.1)
			var span := (length - margin) * max_frac
			if off > span + 1e-5:
				all_ok = false
	_check(all_ok, "80-step seeded property sweep matches death stack, headroom, and loop offset invariants")
