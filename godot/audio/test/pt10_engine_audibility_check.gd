extends SceneTree
# Issue 4863: measure a real burn at battle distance, including pitch jitter and 3D panning.
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
# Wave H asset name, faction rate, ship and craft layer gains before the PT10 mix.
const DRIVES := {
	"sunward": ["sunward", 0.90, 1.216, 1.228],
	"meridian": ["directorate", 1.05, 1.209, 1.216],
	"hullbreakers": ["hullbreaker", 0.96, 1.215, 1.209],
	"glasswrights": ["glasswright", 1.12, 1.207, 1.223],
	"eclipse": ["eclipse", 0.83, 1.208, 1.214],
	"chorus": ["chorus", 0.93, 1.206, 1.209],
}
const ACCENT_RATES := {"glasswrights": 0.875, "eclipse": 0.90, "chorus": 1.22}
# A halved Glasswrights accent costs 1.6% of the combined gain.
const GAIN_TOLERANCE := 0.01
var failures := 0
var sound := Sfx.new()
var hull := Node3D.new()
var dry := AudioEffectCapture.new()


func _init() -> void:
	GUARD.arm(self, "pt10_engine_audibility_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	root.add_child(hull)
	sound.cam = Camera3D.new()
	root.add_child(sound.cam)
	sound.cam.position.z = Sfx.DIST_REF
	sound.cam.make_current()
	root.add_child(sound)
	await process_frame
	var bus := AudioServer.get_bus_index("engines")
	_check(is_equal_approx(AudioServer.get_bus_volume_linear(bus), 0.8), "shared engine level")
	# Sweep both gain clamps, interpolated sizes and the full fleet at random playback pitches.
	for size in [0.1, 0.34, 0.6, 0.75, 1.0, 1.3]:
		for fac in DRIVES:
			for craft in [false, true]:
				_start(fac, craft, size)
				sound.stop_all(true)
		await process_frame

	dry.buffer_length = 1.0
	AudioServer.add_bus_effect(bus, dry)
	for fac in DRIVES:
		var ready := sound.clips
		sound.clips = ready.duplicate()
		sound.clips.erase("ship_engine_%s_waveh" % DRIVES[fac][0])
		var stem := FactionIds.stem(fac)
		_check(sound._layers("engine", sound.cues.engine, stem).is_empty(), fac + " waits for its ship loop")
		sound.clips = ready
		await _burn(fac)
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	sound.cam.free()
	sound.free()
	hull.free()
	print("PT10 ENGINE AUDIBILITY ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(int(failures > 0))


func _start(fac: String, craft: bool, size := 0.75) -> Array:
	hull.position = Vector3.ZERO
	sound.move_engine(fac, hull.get_position, fac, size, false, craft)
	var voices: Array = sound.by_cue.get("engine", [])
	_check(voices.size() == 1 and voices[0].tag == fac, fac + " starts one tagged engine")
	if voices.is_empty():
		return []
	var voice: Dictionary = voices[0]
	var spec: Array = DRIVES[fac]
	var key := ("craft" if craft else "ship") + "_engine_%s_waveh" % spec[0]
	var lead: AudioStreamPlayer3D = voice.players[0]
	_check(lead.stream == sound._loop_copies.get(sound.clips[key][0]) and lead.stream.loop, key + " leads")
	_check(is_equal_approx(Sfx.ENGINE_RATES[FactionIds.stem(fac)], spec[1])
		and absf(lead.pitch_scale / spec[1] - 1.0) <= 0.071, key + " faction pitch")
	_check(is_equal_approx(voice.dk, 1.0), key + " full gain at DIST_REF")
	var expected := 0.4 * clampf(0.65 + size * 0.4, 0.72, 1.08) * float(spec[3 if craft else 2])
	if craft or fac not in ACCENT_RATES:
		_check(voice.players.size() == 1 and is_equal_approx(voice.base[0], expected)
			and lead.bus == &"engines", key + " unchanged")
	else:
		var accent: AudioStream = sound.clips["craft_engine_%s_waveh" % spec[0]][0]
		_check(voice.players.size() == 2 and voice.players[1].stream == sound._loop_copies.get(accent)
			and absf(Vector2(voice.base[0], voice.base[1]).length() / expected - 1.0) < GAIN_TOLERANCE
			and voice.players[1].stream.loop and voice.base[1] < voice.base[0]
			and is_equal_approx(voice.players[1].pitch_scale / lead.pitch_scale, ACCENT_RATES[fac]),
			key + " keeps its own quieter midrange layer")
	return voice.players


# Goertzel power in the 300 to 2400 Hz bins of the centered burn. A Hann window
# keeps the loud bass out of those bins. Its mean square is 3/8.
func _mid_db(frames: PackedVector2Array) -> float:
	const N := 2048
	var bin_hz := AudioServer.get_mix_rate() / float(N)
	var samples := PackedFloat64Array()
	samples.resize(N)
	var power := 0.0
	var blocks := 0
	for start in range(0, frames.size() - N + 1, N):
		blocks += 1
		for i in N:
			var frame := frames[start + i]
			samples[i] = (frame.x + frame.y) * 0.25 * (1.0 - cos(TAU * i / N))
		for k in range(ceili(300.0 / bin_hz), floori(2400.0 / bin_hz) + 1):
			var coefficient := 2.0 * cos(TAU * k / N)
			var a := 0.0
			var b := 0.0
			for sample in samples:
				var next := sample + coefficient * a - b
				b = a
				a = next
			power += a * a + b * b - coefficient * a * b
	return linear_to_db(sqrt(2.0 * power / (maxi(1, blocks) * N * N * 0.375)))


func _burn(fac: String) -> void:
	var players := _start(fac, false)
	if players.is_empty():
		return
	await create_timer(0.35).timeout
	var levels := []
	var power := 0.0
	for p: AudioStreamPlayer3D in players:
		_check(p.playing and p.bus == &"engines", fac + " playing on engines")
		levels.append(p.volume_db)
		power += db_to_linear(p.volume_db) ** 2
	_check(absf(sqrt(power) / (0.38 * DRIVES[fac][2]) - 1.0) < GAIN_TOLERANCE, fac + " keeps its gain budget")
	dry.clear_buffer()
	await create_timer(0.42).timeout
	var samples := dry.get_buffer(dry.get_frames_available())
	var peak := 0.0
	for frame in samples:
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	var db := _mid_db(samples)
	print("%s battle burn: %.1f dBFS mids, %.1f dBFS peak" % [fac, db, linear_to_db(peak)])
	# Allow about 6 dB below a typical Meridian or Hullbreaker burn for pitch and take variation.
	_check(peak > 0.001 and peak < 1.0 and db > -55.0, fac + " audible mids without clipping")
	# Both positions are 80 units from the camera. Let the pan settle before measuring each side.
	for side in [-1, 1]:
		hull.position = Vector3(48.0 * side, 0.0, Sfx.DIST_REF - 64.0)
		await create_timer(0.18).timeout
		dry.clear_buffer()
		await create_timer(0.20).timeout
		var stereo := Vector2.ZERO
		for frame in dry.get_buffer(dry.get_frames_available()):
			stereo += frame * frame
		_check(stereo.x > stereo.y * 1.2 if side < 0 else stereo.y > stereo.x * 1.2,
			fac + " pans toward the hull at x=%d" % hull.position.x)
	# Allow _follow_camera (FOLLOW_RATE = 0.3/s) to finish settling at the calibrated close-zoom factor.
	await create_timer(0.30).timeout
	var want_dk: float = sound._near_factor(hull.position)
	_check(want_dk > 1.0, fac + " approaching hull lifts above 1.0 (dk=%.3f)" % want_dk)
	for i in players.size():
		_check(players[i].global_position.is_equal_approx(hull.position) and is_equal_approx(players[i].volume_db,
			levels[i] + linear_to_db(want_dk)), fac + " follows the approaching hull")
	sound.stop_tag(fac, false)
	await create_timer(0.12).timeout
	for i in players.size():
		_check(is_instance_valid(players[i]) and players[i].playing and players[i].volume_db < levels[i],
			fac + " fades on stop")
	await create_timer(0.35).timeout
	_check(sound.by_cue.engine.is_empty() and players.all(func(p): return not is_instance_valid(p)),
		fac + " retires all layers")
