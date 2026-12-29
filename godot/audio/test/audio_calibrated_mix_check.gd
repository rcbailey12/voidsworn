extends SceneTree
## Issue 5048 (Stage 2 Calibrated Audio Mix, Upgrades 1 and 2):
##   1. AudioStreamPlayer3D max_db lifted to 12.0 dB so shield_break and bass_drop never clip at +3.0 dB.
##   2. 3D stereo panning restored (project.godot general/3d_panning_strength=1.0 and p3.panning_strength=1.15)
##      with verified live flank stereo separation across a 45 deg FOV camera.
##   3. Zoom presence retuned (DIST_REF=190, DIST_CLOSE=30, DIST_CLOSE_MAX=1.32, DIST_FLOOR=0.45)
##      giving >= +2.0 dB cam26 vs cam170 contrast.
##   4. 24 Hz battle_sfx HPF, 22 Hz HPF + gentle -4 dB 2.0:1 safety compressor on death bus,
##      dry ui/weapons/impacts/engines/ambient buses, and open explosions space reverb.
##   5. Calibrated sfx and music gain staging (pow(vol, 1.6), EFFECTS_LIFT_DB=-2.5, MUSIC_LIFT_DB=0.9) at vol=0.8 and vol=1.0,
##      trimmed evt_boss_arrival layers (0.85/0.75) with Master limiter safety, and a 120-step seeded property sweep.
## Run: godot --headless --path godot --script res://audio/test/audio_calibrated_mix_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Music := preload("res://music/music_player.gd")
const Weight := preload("res://fx/weapon_weight.gd")

var fails: int = 0


func _init() -> void:
	GUARD.arm(self, "audio_calibrated_mix_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _bus_db(bus_name: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus_name))


func _net_bus_db(bus_name: String) -> float:
	var total: float = 0.0
	var cur: String = bus_name
	for _step in 8:
		var idx: int = AudioServer.get_bus_index(cur)
		if idx <= 0:
			break
		total += AudioServer.get_bus_volume_db(idx)
		cur = str(AudioServer.get_bus_send(idx))
	return total


func _peak(samples: PackedVector2Array) -> float:
	var peak: float = 0.0
	for frame: Vector2 in samples:
		if not frame.is_finite():
			return INF
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	return peak


func _capture_peaks(pre_cap: AudioEffectCapture, post_cap: AudioEffectCapture, seconds: float) -> Vector2:
	var pre_peak: float = 0.0
	var post_peak: float = 0.0
	var elapsed: float = 0.0
	while elapsed + 1e-4 < seconds:
		var step: float = minf(0.30, seconds - elapsed)
		await create_timer(step).timeout
		elapsed += step
		pre_peak = maxf(pre_peak, _peak(pre_cap.get_buffer(pre_cap.get_frames_available())))
		post_peak = maxf(post_peak, _peak(post_cap.get_buffer(post_cap.get_frames_available())))
	return Vector2(pre_peak, post_peak)


func _first_p3(s: Sfx, cue_name: String) -> AudioStreamPlayer3D:
	var voices: Array = s.by_cue.get(cue_name, []) as Array
	if voices.is_empty():
		return null
	var voice: Dictionary = voices[0] as Dictionary
	var players: Array = voice.get("players", []) as Array
	if players.is_empty():
		return null
	return players[0] as AudioStreamPlayer3D


func _run() -> void:
	await process_frame
	var orphans0: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var m: Music = Music.new()
	root.add_child(m)
	m.set_volume(0.7)
	m.set_master(0.8)
	m.set_on(true)

	var s: Sfx = Sfx.new()
	root.add_child(s)
	await process_frame

	await _check_3d_panning_and_max_db(s)
	_check_zoom_presence(s)
	_check_bus_dsp_and_reverb()
	await _check_gain_staging_and_boss_headroom(s, m)
	_check_calibrated_property_sweep(s, m)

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
	print("audio_calibrated_mix_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _check_3d_panning_and_max_db(s: Sfx) -> void:
	var pan_setting: float = float(ProjectSettings.get_setting("audio/general/3d_panning_strength", 0.5))
	_check(is_equal_approx(pan_setting, 1.0), "project.godot sets audio/general/3d_panning_strength=1.0 (got %.2f)" % pan_setting)
	_check(is_equal_approx(Sfx.MAX_DB_3D, 12.0), "Sfx.MAX_DB_3D is 12.0 dB")
	_check(is_equal_approx(Sfx.PANNING_STRENGTH_3D, 1.15), "Sfx.PANNING_STRENGTH_3D is 1.15")

	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 0.0, 26.0)
	cam.make_current()
	s.cam = cam
	await process_frame

	s.stop_all(true)
	s.play("shield_break", {"pos": Vector3.ZERO, "weight": Weight.hit(Weight.fire("doom"), Weight.Severity.HEAVY)})
	s.play("bass_drop", {"pos": Vector3.ZERO, "death": true})
	s.play("boom_l", {"pos": Vector3.ZERO, "death": true})
	s.play("gun_shell", {"pos": Vector3(12.0, 0.0, 0.0)})

	var checked_3d: int = 0
	var all_3d_ok: bool = true
	for v_item: Variant in s.active:
		var v: Dictionary = v_item as Dictionary
		for p_item: Variant in (v["players"] as Array):
			if p_item is AudioStreamPlayer3D:
				var p3: AudioStreamPlayer3D = p_item as AudioStreamPlayer3D
				checked_3d += 1
				var ok_one: bool = p3.attenuation_model == AudioStreamPlayer3D.ATTENUATION_DISABLED \
					and is_zero_approx(p3.attenuation_filter_db) \
					and is_equal_approx(p3.max_db, 12.0) \
					and is_equal_approx(p3.panning_strength, 1.15)
				if not ok_one:
					all_3d_ok = false
	_check(checked_3d >= 4 and all_3d_ok, "all %d positional 3D players carry max_db=12.0, panning_strength=1.15, attenuation_filter_db=0.0" % checked_3d)

	var sb_p3: AudioStreamPlayer3D = _first_p3(s, "shield_break")
	var bd_p3: AudioStreamPlayer3D = _first_p3(s, "bass_drop")
	_check(sb_p3 != null and sb_p3.volume_db > 3.0 and sb_p3.volume_db < sb_p3.max_db,
		"cam26 Band-5 shield_break clears old +3.0 dB clamp without hitting max_db (vol=%.2f max=%.1f dB)" % [
			sb_p3.volume_db if sb_p3 != null else -99.0, sb_p3.max_db if sb_p3 != null else 0.0])
	_check(bd_p3 != null and bd_p3.volume_db > 3.0 and bd_p3.volume_db < bd_p3.max_db,
		"cam26 capital bass_drop clears old +3.0 dB clamp without hitting max_db (vol=%.2f max=%.1f dB)" % [
			bd_p3.volume_db if bd_p3 != null else -99.0, bd_p3.max_db if bd_p3 != null else 0.0])

	# Live stereo flank separation at cam170 (~50% screen width under 45 deg FOV, x = +/-62, z = 0).
	s.stop_all(true)
	cam.global_position = Vector3(0.0, 0.0, 170.0)
	await process_frame
	var eng_bus: int = AudioServer.get_bus_index("engines")
	var cap := AudioEffectCapture.new()
	cap.buffer_length = 1.0
	AudioServer.add_bus_effect(eng_bus, cap)
	var hull := Node3D.new()
	root.add_child(hull)
	hull.position = Vector3(-62.0, 0.0, 0.0)
	s.move_engine("pan_check", hull.get_position, "meridian", 0.75, false)
	await create_timer(0.32).timeout
	for side: int in [-1, 1]:
		hull.position = Vector3(62.0 * float(side), 0.0, 0.0)
		await create_timer(0.18).timeout
		cap.clear_buffer()
		await create_timer(0.22).timeout
		var stereo := Vector2.ZERO
		for frame: Vector2 in cap.get_buffer(cap.get_frames_available()):
			stereo += frame * frame
		var loud: float = stereo.x if side < 0 else stereo.y
		var quiet: float = stereo.y if side < 0 else stereo.x
		var ratio: float = loud / maxf(quiet, 1e-12)
		_check(loud > 1e-6 and ratio > 1.75,
			"flank hull at 50%% screen width (side=%d) holds wide stereo separation (ratio=%.2f > 1.75)" % [side, ratio])
	AudioServer.remove_bus_effect(eng_bus, AudioServer.get_bus_effect_count(eng_bus) - 1)
	s.stop_all(true)
	s.cam = null
	hull.free()
	cam.free()


func _check_zoom_presence(s: Sfx) -> void:
	_check(is_equal_approx(Sfx.DIST_REF, 190.0) and is_equal_approx(Sfx.DIST_CLOSE, 30.0)
		and is_equal_approx(Sfx.DIST_CLOSE_MAX, 1.32) and is_equal_approx(Sfx.DIST_FLOOR, 0.45),
		"distance constants match Upgrade 1 (ref=%.1f close=%.1f max=%.2f floor=%.2f)" % [
			Sfx.DIST_REF, Sfx.DIST_CLOSE, Sfx.DIST_CLOSE_MAX, Sfx.DIST_FLOOR])
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3.ZERO
	s.cam = cam
	var dk_26: float = s._near_factor(Vector3(26.0, 0.0, 0.0))
	var dk_30: float = s._near_factor(Vector3(30.0, 0.0, 0.0))
	var dk_51: float = s._near_factor(Vector3(51.0, 0.0, 0.0))
	var dk_170: float = s._near_factor(Vector3(170.0, 0.0, 0.0))
	var dk_190: float = s._near_factor(Vector3(190.0, 0.0, 0.0))
	var dk_380: float = s._near_factor(Vector3(380.0, 0.0, 0.0))
	var dk_1500: float = s._near_factor(Vector3(1500.0, 0.0, 0.0))
	var zoom_db: float = linear_to_db(dk_26 / dk_170)
	var kill_db: float = linear_to_db(dk_51 / dk_170)
	_check(is_equal_approx(dk_26, 1.32) and is_equal_approx(dk_30, 1.32) and is_equal_approx(dk_190, 1.0)
		and is_equal_approx(dk_380, sqrt(0.5)) and is_equal_approx(dk_1500, 0.45),
		"zoom distance curve anchors hold (26=%.3f 170=%.3f 190=%.3f 380=%.3f 1500=%.3f)" % [dk_26, dk_170, dk_190, dk_380, dk_1500])
	_check(zoom_db >= 2.0 and kill_db >= 1.7,
		"cam26 (+%.2f dB) and cam51 kill cut (+%.2f dB) lift clearly over cam170" % [zoom_db, kill_db])

	# Live player volume_db reflects the full cam26 vs cam170 delta on bass_drop (no +3 dB clamp).
	s.stop_all(true)
	s.play("bass_drop", {"pos": Vector3(170.0, 0.0, 0.0), "death": true})
	var p_170: AudioStreamPlayer3D = _first_p3(s, "bass_drop")
	var db_170: float = p_170.volume_db if p_170 != null else -99.0
	s.stop_all(true)
	s.play("bass_drop", {"pos": Vector3(26.0, 0.0, 0.0), "death": true})
	var p_26: AudioStreamPlayer3D = _first_p3(s, "bass_drop")
	var db_26: float = p_26.volume_db if p_26 != null else -99.0
	_check(p_170 != null and p_26 != null and is_equal_approx(db_26 - db_170, zoom_db) and db_26 - db_170 >= 2.0,
		"live bass_drop preserves full +%.2f dB zoom lift (%.2f -> %.2f dB)" % [db_26 - db_170, db_170, db_26])
	s.stop_all(true)
	s.cam = null
	cam.free()


func _check_bus_dsp_and_reverb() -> void:
	# Master limiter & music isolation untouched.
	var lim: AudioEffectHardLimiter = AudioServer.get_bus_effect(0, 0) as AudioEffectHardLimiter
	_check(AudioServer.get_bus_effect_count(0) == 1 and lim != null and is_equal_approx(lim.ceiling_db, -1.0),
		"Master keeps sole -1.0 dB AudioEffectHardLimiter")
	_check(str(AudioServer.get_bus_send(AudioServer.get_bus_index("music"))) == "music_duck"
		and str(AudioServer.get_bus_send(AudioServer.get_bus_index("music_duck"))) == "Master",
		"music -> music_duck -> Master routing stays intact")

	# battle_sfx: 24 Hz HPF + unchanged punchy compressor.
	var bidx: int = AudioServer.get_bus_index("battle_sfx")
	var bhpf: AudioEffectHighPassFilter = AudioServer.get_bus_effect(bidx, 0) as AudioEffectHighPassFilter
	var bcomp: AudioEffectCompressor = AudioServer.get_bus_effect(bidx, 1) as AudioEffectCompressor
	_check(is_equal_approx(Sfx.BATTLE_HPF_HZ, 24.0) and AudioServer.get_bus_effect_count(bidx) == 2
		and bhpf != null and is_equal_approx(bhpf.cutoff_hz, 24.0),
		"battle_sfx effect 0 is 24.0 Hz HPF (got %.1f Hz)" % (bhpf.cutoff_hz if bhpf != null else -1.0))
	_check(bcomp != null and is_equal_approx(bcomp.threshold, -10.0) and is_equal_approx(bcomp.ratio, 2.2)
		and is_equal_approx(bcomp.attack_us, 25000.0) and is_equal_approx(bcomp.release_ms, 90.0),
		"battle_sfx effect 1 preserves -10 dB / 2.2:1 / 25 ms / 90 ms compressor")

	# death: 22 Hz subsonic HPF + gentle -4 dB 2.0:1 safety compressor.
	var didx: int = AudioServer.get_bus_index("death")
	var dhpf: AudioEffectHighPassFilter = AudioServer.get_bus_effect(didx, 0) as AudioEffectHighPassFilter
	var dcomp: AudioEffectCompressor = AudioServer.get_bus_effect(didx, 1) as AudioEffectCompressor
	_check(is_equal_approx(Sfx.DEATH_HPF_HZ, 22.0) and AudioServer.get_bus_effect_count(didx) == 2
		and dhpf != null and is_equal_approx(dhpf.cutoff_hz, 22.0),
		"death bus effect 0 is 22.0 Hz subsonic HPF (got %.1f Hz)" % (dhpf.cutoff_hz if dhpf != null else -1.0))
	_check(dcomp != null and is_equal_approx(dcomp.threshold, -4.0) and is_equal_approx(dcomp.ratio, 2.0)
		and is_equal_approx(dcomp.attack_us, 15000.0) and is_equal_approx(dcomp.release_ms, 120.0),
		"death bus effect 1 is -4.0 dB / 2.0:1 / 15 ms / 120 ms safety compressor")

	# Dry combat + ui buses (0 effects); explosions open space hull-tail reverb.
	for dry_bus: String in ["weapons", "impacts", "engines", "ambient", "ui"]:
		var bi: int = AudioServer.get_bus_index(dry_bus)
		_check(bi > 0 and AudioServer.get_bus_effect_count(bi) == 0, "%s bus stays 100%% dry (0 effects)" % dry_bus)
	_check(Sfx.SENDS.size() == 1 and Sfx.SENDS.has("explosions") and is_equal_approx(float(Sfx.SENDS["explosions"]), 0.16),
		"SENDS maps only explosions -> 0.16 (%s)" % str(Sfx.SENDS))
	var eidx: int = AudioServer.get_bus_index("explosions")
	var rv: AudioEffectReverb = AudioServer.get_bus_effect(eidx, 0) as AudioEffectReverb
	_check(AudioServer.get_bus_effect_count(eidx) == 1 and rv != null
		and is_equal_approx(rv.room_size, 0.65) and is_equal_approx(rv.damping, 0.82)
		and is_equal_approx(rv.wet, 0.16) and is_equal_approx(rv.dry, 1.0)
		and is_equal_approx(rv.predelay_msec, 18.0),
		"explosions reverb uses space hull-tail settings (room=0.65 damp=0.82 wet=0.16 dry=1.0 predelay=18 ms)")


func _check_gain_staging_and_boss_headroom(s: Sfx, m: Music) -> void:
	_check(is_equal_approx(Sfx.EFFECTS_LIFT_DB, -2.5), "EFFECTS_LIFT_DB calibrated to -2.5 dB (Round 4)")
	_check(is_equal_approx(Music.MUSIC_LIFT_DB, 0.9), "Music.MUSIC_LIFT_DB calibrated to +0.9 dB (Round 4)")
	var dry_sfx_gain_08: float = pow(0.8, 1.6) * db_to_linear(Sfx.EFFECTS_LIFT_DB)
	_check(dry_sfx_gain_08 <= 0.5462,
		"vol=0.8 live sfxGain stays at or below weapon_loudness.js dry baseline ceiling 0.5462 (got %.4f)" % dry_sfx_gain_08)
	_check(Music.MUSIC_LIFT_DB <= 0.901,
		"Music.MUSIC_LIFT_DB stays <= +0.901 dB so all 34 tracks clear -1.0 dBTP at max sliders (got %+.2f dB)" % Music.MUSIC_LIFT_DB)
	var music_idx: int = AudioServer.get_bus_index("music")
	s.set_on(true)
	s.set_effects_volume(1.0)
	s.set_tactical_volume(1.0)
	m.set_on(true)
	m.set_volume(0.7)

	# Default player mix (vol=0.8, music vol=0.7, master=0.8).
	s.set_volume(0.8)
	m.set_master(0.8)
	var want_sfx_08: float = linear_to_db(pow(0.8, 1.6))
	var want_music_07_08: float = linear_to_db(pow(0.7, 1.6) * pow(0.8, 1.6)) + 0.9
	_check(absf(_bus_db("sfx") - want_sfx_08) < 0.02, "vol=0.8 sfx bus sits at %.2f dB (got %.2f dB)" % [want_sfx_08, _bus_db("sfx")])
	_check(absf(_net_bus_db("battle_sfx") - (want_sfx_08 - 2.5)) < 0.02
		and absf(_net_bus_db("death") - (want_sfx_08 - 2.5)) < 0.02
		and absf(_net_bus_db("ui") - want_sfx_08) < 0.02,
		"vol=0.8 net bus gains calibrated (battle=%.2f death=%.2f ui=%.2f dB)" % [
			_net_bus_db("battle_sfx"), _net_bus_db("death"), _net_bus_db("ui")])
	_check(absf(_bus_db("music") - want_music_07_08) < 0.02 and not AudioServer.is_bus_mute(music_idx),
		"vol=0.7 master=0.8 music bus sits at %.2f dB unmuted (got %.2f dB)" % [want_music_07_08, _bus_db("music")])
	var net_music_08: float = _net_bus_db("music")
	_check(_net_bus_db("weapons") - net_music_08 >= 1.5 and _net_bus_db("engines") - net_music_08 >= -0.5,
		"vol=0.8 Round 4 effects-to-music bus balance holds (weapons=%+.2f engines=%+.2f dB vs music)" % [
			_net_bus_db("weapons") - net_music_08, _net_bus_db("engines") - net_music_08])

	# Max volume headroom (vol=1.0, music vol=1.0, master=1.0).
	s.set_volume(1.0)
	m.set_volume(1.0)
	m.set_master(1.0)
	_check(absf(_bus_db("sfx")) < 0.01 and absf(_net_bus_db("battle_sfx") + 2.5) < 0.01
		and absf(_net_bus_db("death") + 2.5) < 0.01 and absf(_net_bus_db("ui")) < 0.01,
		"vol=1.0 net gains hold sfx=0.0, battle/death=-2.5, ui=0.0 dB (got %.2f, %.2f, %.2f, %.2f)" % [
			_bus_db("sfx"), _net_bus_db("battle_sfx"), _net_bus_db("death"), _net_bus_db("ui")])
	_check(absf(_bus_db("music") - 0.9) < 0.01 and not AudioServer.is_bus_mute(music_idx),
		"vol=1.0 master=1.0 music bus sits at +0.90 dB unmuted (got %.2f dB)" % _bus_db("music"))

	# Zero and muted silence on music bus: never lifted when muted or at/below 0.001.
	var floor_db: float = linear_to_db(1e-5)
	var silence_cases: Array = [
		[true, 0.0, 1.0, "vol=0.0"],
		[true, 0.7, 0.0, "master=0.0"],
		[false, 0.7, 0.8, "on=false"],
		[true, 0.001, 0.8, "vol=0.001"],
	]
	for row_item: Variant in silence_cases:
		var row: Array = row_item as Array
		m.set_on(bool(row[0]))
		m.set_volume(float(row[1]))
		m.set_master(float(row[2]))
		_check(AudioServer.is_bus_mute(music_idx) and is_equal_approx(_bus_db("music"), floor_db),
			"music silence (%s) stays muted at floor %.1f dB without lift (got %.1f dB)" % [
				str(row[3]), floor_db, _bus_db("music")])
	m.set_on(true)
	m.set_volume(0.7)
	m.set_master(0.8)

	# Trimmed evt_boss_arrival layers and live pre/post-limiter Master headroom at vol=0.8 and vol=1.0.
	var boss_cue: Dictionary = s.cues["evt_boss_arrival"] as Dictionary
	var boss_g: float = float(boss_cue["g"])
	var boss_layers: Array = boss_cue["layers"] as Array
	var g0: float = float((boss_layers[0] as Dictionary)["g"])
	var g1: float = float((boss_layers[1] as Dictionary)["g"])
	var ui_boss_cue: Dictionary = s.cues["ui_boss"] as Dictionary
	var ui_boss_g: float = float(ui_boss_cue["g"]) * float(((ui_boss_cue["layers"] as Array)[0] as Dictionary)["g"])
	_check(is_equal_approx(boss_g, 1.0) and is_equal_approx(g0, 0.85) and is_equal_approx(g1, 0.75) and boss_g * g0 > ui_boss_g,
		"evt_boss_arrival keeps g=1.0 and trims layers to 0.85/0.75 while layer 0 stays above ui_boss (%.3f > %.3f)" % [boss_g * g0, ui_boss_g])

	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 0.0, 170.0)
	cam.make_current()
	s.cam = cam
	await process_frame
	var pre_cap := AudioEffectCapture.new()
	pre_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(0, pre_cap, 0)
	var post_cap := AudioEffectCapture.new()
	post_cap.buffer_length = 1.0
	AudioServer.add_bus_effect(0, post_cap)
	_check(AudioServer.get_bus_effect_count(0) == 3
		and AudioServer.get_bus_effect(0, 0) == pre_cap
		and AudioServer.get_bus_effect(0, 1) is AudioEffectHardLimiter
		and AudioServer.get_bus_effect(0, 2) == post_cap,
		"Master capture chain places pre_cap before HardLimiter and post_cap after it")
	var limiter_ceil: float = db_to_linear(-1.0)
	var output_ceil: float = db_to_linear(-0.99)
	for v: float in [0.8, 1.0]:
		s.stop_all(true)
		s.set_volume(v)
		await create_timer(0.05).timeout
		pre_cap.clear_buffer()
		post_cap.clear_buffer()
		s.play("evt_boss_arrival")
		var boss_peaks: Vector2 = await _capture_peaks(pre_cap, post_cap, 3.6)
		_check(boss_peaks.x > 0.01 and boss_peaks.x <= limiter_ceil,
			"isolated evt_boss_arrival at vol=%.1f holds pre-limiter headroom <= -1.0 dBFS over full cue (pre=%.2f dBFS)" % [
				v, linear_to_db(maxf(boss_peaks.x, 1e-6))])
		_check(boss_peaks.y > 0.01 and boss_peaks.y <= output_ceil,
			"isolated evt_boss_arrival at vol=%.1f stays audible and <= -1.0 dBFS post-limiter (post=%.2f dBFS)" % [
				v, linear_to_db(maxf(boss_peaks.y, 1e-6))])
		s.stop_all(true)
		await create_timer(0.05).timeout
		pre_cap.clear_buffer()
		post_cap.clear_buffer()
		s.play("bass_drop", {"pos": Vector3.ZERO, "death": true})
		s.play("boom_l", {"pos": Vector3.ZERO, "death": true})
		var death_peaks: Vector2 = await _capture_peaks(pre_cap, post_cap, 0.45)
		_check(death_peaks.x > 0.01 and death_peaks.x < 1.5,
			"capital bass_drop + boom_l at vol=%.1f keep bounded pre-limiter input (pre=%.2f dBFS)" % [
				v, linear_to_db(maxf(death_peaks.x, 1e-6))])
		_check(death_peaks.y > 0.01 and death_peaks.y <= output_ceil,
			"capital bass_drop + boom_l at vol=%.1f stay audible and <= -1.0 dBFS post-limiter (post=%.2f dBFS)" % [
				v, linear_to_db(maxf(death_peaks.y, 1e-6))])
	# Negative guard: injecting excess gain on evt_boss_arrival must trip the pre-limiter meter while HardLimiter caps output.
	s.stop_all(true)
	s.set_volume(1.0)
	await create_timer(0.05).timeout
	pre_cap.clear_buffer()
	post_cap.clear_buffer()
	s.play("evt_boss_arrival", {"gain": 2.5})
	var over_peaks: Vector2 = await _capture_peaks(pre_cap, post_cap, 0.45)
	_check(over_peaks.x > limiter_ceil,
		"excess gain on evt_boss_arrival trips the pre-limiter meter above -1.0 dBFS (pre=%.2f dBFS)" % linear_to_db(maxf(over_peaks.x, 1e-6)))
	_check(over_peaks.y > 0.01 and over_peaks.y <= output_ceil,
		"Master HardLimiter still caps overdriven evt_boss_arrival output <= -1.0 dBFS (post=%.2f dBFS)" % linear_to_db(maxf(over_peaks.y, 1e-6)))
	s.stop_all(true)
	AudioServer.remove_bus_effect(0, 2)
	AudioServer.remove_bus_effect(0, 0)
	_check(AudioServer.get_bus_effect_count(0) == 1 and AudioServer.get_bus_effect(0, 0) is AudioEffectHardLimiter,
		"Master bus restores to sole AudioEffectHardLimiter after capture teardown")
	s.set_volume(0.8)
	m.set_master(0.8)
	s.cam = null
	cam.free()


func _check_calibrated_property_sweep(s: Sfx, m: Music) -> void:
	# 120-step seeded differential sweep comparing live Sfx/Music mixer & distance curve against an independent closed-form model.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5048
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3.ZERO
	s.cam = cam
	var music_idx: int = AudioServer.get_bus_index("music")
	var floor_db: float = linear_to_db(1e-5)
	var all_ok: bool = true
	var prev_dk: float = 2.0
	for dist_step: float in [10.0, 26.0, 30.0, 51.0, 80.0, 120.0, 170.0, 190.0, 220.0, 300.0, 500.0, 900.0, 1500.0]:
		var dk: float = s._near_factor(Vector3(dist_step, 0.0, 0.0))
		if dk > prev_dk + 1e-6:
			all_ok = false
		prev_dk = dk
	for _i: int in 120:
		var v: float = 0.0 if rng.randi() % 8 == 0 else rng.randf_range(0.05, 1.0)
		var eff: float = 0.0 if rng.randi() % 8 == 0 else rng.randf_range(0.05, 1.0)
		var tac: float = 0.0 if rng.randi() % 8 == 0 else rng.randf_range(0.05, 1.0)
		var m_on: bool = rng.randi() % 8 != 0
		var m_vol: float = 0.0 if rng.randi() % 8 == 0 else (0.001 if rng.randi() % 12 == 0 else rng.randf_range(0.05, 1.0))
		var m_master: float = 0.0 if rng.randi() % 8 == 0 else rng.randf_range(0.05, 1.0)
		var dist: float = rng.randf_range(5.0, 1600.0)
		s.set_on(true)
		s.set_volume(v)
		s.set_effects_volume(eff)
		s.set_tactical_volume(tac)
		m.set_on(m_on)
		m.set_volume(m_vol)
		m.set_master(m_master)
		var want_sfx_mute: bool = v <= 0.001
		var want_eff_mute: bool = eff <= 0.001
		var want_tac_mute: bool = tac <= 0.001
		var want_music_mute: bool = not m_on or m_vol <= 0.001 or m_master <= 0.001
		if AudioServer.is_bus_mute(AudioServer.get_bus_index("sfx")) != want_sfx_mute:
			all_ok = false
		if AudioServer.is_bus_mute(AudioServer.get_bus_index("battle_sfx")) != want_eff_mute:
			all_ok = false
		if AudioServer.is_bus_mute(AudioServer.get_bus_index("death")) != want_eff_mute:
			all_ok = false
		if AudioServer.is_bus_mute(AudioServer.get_bus_index("ui")) != want_tac_mute:
			all_ok = false
		if AudioServer.is_bus_mute(music_idx) != want_music_mute:
			all_ok = false
		var want_sfx_db: float = linear_to_db(maxf(pow(v, 1.6), 1e-5))
		var want_eff_db: float = linear_to_db(maxf(pow(eff, 1.6), 1e-5)) - 2.5
		var want_tac_db: float = linear_to_db(maxf(pow(tac, 1.6), 1e-5))
		var want_music_db: float = floor_db if want_music_mute else linear_to_db(maxf(pow(m_vol, 1.6) * pow(m_master, 1.6), 1e-5)) + 0.9
		if absf(_bus_db("sfx") - want_sfx_db) > 0.02:
			all_ok = false
		if absf(_bus_db("battle_sfx") - want_eff_db) > 0.02 or absf(_bus_db("death") - want_eff_db) > 0.02:
			all_ok = false
		if absf(_bus_db("ui") - want_tac_db) > 0.02:
			all_ok = false
		if absf(_bus_db("music") - want_music_db) > 0.02:
			all_ok = false
		var want_dk: float = lerpf(1.0, 1.32, clampf((190.0 - dist) / 160.0, 0.0, 1.0)) if dist <= 190.0 else maxf(0.45, sqrt(190.0 / dist))
		if absf(s._near_factor(Vector3(dist, 0.0, 0.0)) - want_dk) > 1e-5:
			all_ok = false
	_check(all_ok, "120-step seeded differential sweep matches calibrated gain, mute and zoom curve model")
	s.set_volume(0.8)
	s.set_effects_volume(1.0)
	s.set_tactical_volume(1.0)
	m.set_on(true)
	m.set_volume(0.7)
	m.set_master(0.8)
	s.cam = null
	cam.free()
