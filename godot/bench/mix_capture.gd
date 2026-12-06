# Issue 3118: a repeatable battle sound capture, to measure how loud the effects sit against the music.
# It plays one real battle from a real campaign start (the bot harness, fixed seed, both sides on the game's AI) at normal
# speed, with the game's music player and default sound settings (Volume 0.8, Music volume 0.7, Effects 1.0), and records
# what the player hears: a record effect after the Master limiter, in real time (headless needs no window or GPU).
#   godot --headless --path godot --script res://bench/mix_capture.gd -- --out DIR --part full|music|effects
#         [--seed 359] [--secs 60]
# --part music mutes the effects (sfx bus); --part effects mutes the music; full is the mix. It writes DIR/<part>.wav,
# from the first shot for --secs seconds, and DIR/<part>_cues.txt: every sound that started (time from the first shot, cue,
# variant, camera distance, cue gain). The same seed plays the same battle, so the three parts line up closely (the game
# runs in real time, so a few frames of drift). tools/audio/mix_loudness.js measures the WAVs. (Godot's --write-movie
# would lock the clock, but it crashes headless and takes over 20 minutes a minute under a software renderer.)
extends "res://tools/ci/bot_battle.gd"

const Music := preload("res://music/music_player.gd")

var part := "full"
var secs := 60.0
var out_dir := "user://mix_capture"
var _rec: AudioEffectRecord
var _lines: PackedStringArray = []
var _first_shot := -1.0
var _t_start := 0.0
var _rec_t := 0.0


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--part")
	if i >= 0 and i + 1 < a.size(): part = a[i + 1]
	i = a.find("--secs")
	if i >= 0 and i + 1 < a.size(): secs = float(a[i + 1])
	i = a.find("--out")
	if i >= 0 and i + 1 < a.size(): out_dir = a[i + 1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	# An old WAV must never pass for this run's: remove it before the battle starts (Artoo, PR 3144).
	for f in [part + ".wav", part + "_cues.txt"]:
		if FileAccess.file_exists(out_dir.path_join(f)):
			DirAccess.remove_absolute(out_dir.path_join(f))
	print("mix capture: part %s, %.0f s after the first shot" % [part, secs])
	await super._run()


func _clock() -> float:
	return Time.get_ticks_msec() / 1000.0


func _play_scene(b, label := "the battle") -> Dictionary:
	# Normal speed (the bot harness runs at 40x), the game's music player, the defaults of main.gd settings.
	var m: Node = Music.new()
	m.name = "Music"
	root.add_child(m)
	m.set_volume(0.7)
	if m.has_method("set_master"):
		m.set_master(0.8)   # issue 3118: main.gd gives the music the master Volume as well (absent before the fix)
	m.set_on(true)
	b.music = m
	b.external = true
	b.bot = true
	b.can_retreat = false
	Engine.time_scale = 1.0
	root.add_child(b)
	_t_start = _clock()
	b.sfx.set_volume(0.8)
	b.sfx.set_effects_volume(1.0)
	b.sfx.set_tactical_volume(1.0)
	b.sfx.cue_started.connect(func(n: String, o: Dictionary):
		var d := -1.0
		if o.get("pos") is Vector3 and b.sfx.cam != null:
			d = b.sfx.cam.global_position.distance_to(o["pos"])
		var t := _clock() - _t_start
		if _first_shot < 0.0 and (n.begins_with("gun_") or n.begins_with("lance") or n.begins_with("torp") or n == "launch"):
			_first_shot = t
		_lines.append("%.3f\t%s\t%s\t%.1f\t%.3f" % [t, n, str(o.get("variant", "")), d, float(o.get("gain", 1.0)) * float(b.sfx.cues[n]["g"])]))
	var out := {}
	var done := [false]
	b.finished.connect(func(r): out.merge(r); done[0] = true)
	_rec = AudioEffectRecord.new()
	_rec.format = AudioStreamWAV.FORMAT_16_BITS
	AudioServer.add_bus_effect(0, _rec)   # last on Master, after the limiter: what the speakers get
	b.begin_with(api)
	_mute()
	var full := false
	while not done[0]:
		await process_frame
		_mute()
		if ended: return {}
		if _first_shot >= 0.0 and not _rec.is_recording_active():
			_rec.set_recording_active(true)
			_rec_t = _clock() - _t_start
		if _first_shot >= 0.0 and _clock() - _t_start > _rec_t + secs:
			full = true
			break
	if not full:
		# The battle ended (or never fired) before the capture was long enough: no WAV, a failing exit.
		ended = true
		printerr("mix capture: FAIL: the battle ended %.1f s after the first shot, before the %.0f s capture" % [maxf(0.0, _clock() - _t_start - _rec_t), secs])
		quit(1)
		return {}
	var ok := _save()
	ended = true
	print("mix capture: first shot at %.2f s, stopped at %.2f s, %d cues" % [_first_shot, _clock() - _t_start, _lines.size()])
	quit(0 if ok else 1)
	return {}


func _mute() -> void:
	# Bus mutes, so the other part plays exactly as in the full mix and only this part is silent.
	for bus in (["music_duck"] if part == "effects" else (["sfx"] if part == "music" else [])):
		var i := AudioServer.get_bus_index(bus)
		if i >= 0:
			AudioServer.set_bus_mute(i, true)


func _save() -> bool:
	var ok := false
	if _rec != null and _rec.is_recording_active():
		_rec.set_recording_active(false)
		var w := _rec.get_recording()
		var wav := out_dir.path_join(part + ".wav")
		var err := w.save_to_wav(wav) if w != null else ERR_CANT_CREATE
		ok = err == OK and FileAccess.file_exists(wav)
		if ok:
			print("mix capture: wrote %s (%.1f s)" % [wav, w.get_length()])
		else:
			printerr("mix capture: FAIL: could not write %s (error %d)" % [wav, err])
	var f := FileAccess.open(out_dir.path_join(part + "_cues.txt"), FileAccess.WRITE)
	if f == null:
		return ok
	f.store_line("# time from the recording start (s), cue, variant, camera distance (-1 = no place), cue gain x call gain")
	for l in _lines:
		var c := l.split("\t")
		var t := float(c[0]) - _rec_t
		if t >= 0.0:
			c[0] = "%.3f" % t
			f.store_line("\t".join(c))
	return ok
