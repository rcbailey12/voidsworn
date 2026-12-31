extends SceneTree
## Issue 5040 (Stage 3 Audio Upgrade 4): smooth music fades, calm retreat, breach accent gate,
## transition-gated death_beat, non-ducking burn_tick routing, and seeded transition property fuzz.
## Run: godot --headless --path godot --script res://audio/test/audio_music_smooth_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Music := preload("res://music/music_player.gd")
const Sfx := preload("res://audio/sfx.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const Battle := preload("res://scenes/battle/battle.gd")

var fails := 0


class BeatSpy extends Node:
	var calls: Array = []
	var stopped_tags: Array = []

	func death_beat(enabled: bool) -> void:
		calls.append(enabled)

	func stop_tag(tag: String, _cancel := true) -> void:
		stopped_tags.append(tag)


class FakeFX extends Node:
	var now := 0.0
	var ships := {}
	var _death_slow_left := 0.0


class EndApi extends RefCounted:
	var outcome := "retreat"

	func battle_result() -> String:
		return outcome


class EndHud extends CanvasLayer:
	var menu: Node = null
	var end_brief := false

	func set_panel(_d: Dictionary) -> void:
		pass

	func set_target(_d: Dictionary) -> void:
		pass

	func banner(_t, _c = null, _d = 0.0) -> void:
		pass

	func set_phase(_a, _b) -> void:
		pass

	func show_end(_h: String, _b: String, _w: bool, _e: bool, _l: String) -> void:
		pass

	func hide_end() -> void:
		pass

	func hide_menu() -> void:
		menu = null


class EndBattle extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)

	func wait(_ms: float, _skippable_cut := false) -> void:
		_gen += 1


class TrackMusic extends "res://music/music_player.gd":
	var end_calls: Array = []

	func calm_retreat() -> void:
		end_calls.append("calm_retreat")
		super.calm_retreat()

	func hold_intensity() -> void:
		end_calls.append("hold_intensity")
		super.hold_intensity()


func _init() -> void:
	GUARD.arm(self, "audio_music_smooth_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _step(m: Node, secs: float, dt := 0.05) -> void:
	var left := secs
	while left > 1e-6:
		var h := minf(dt, left)
		m.call("_process", h)
		left -= h


func _db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


func _settle(seconds := 0.12) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	await process_frame


func _run() -> void:
	await _check_music_handoff_and_fade_in()
	await _check_calm_retreat_and_end_flow()
	_check_death_beat_transitions()
	await _check_breach_accent_and_burn_tick()
	await _check_music_property_fuzz()
	await create_timer(0.15).timeout
	print("audio_music_smooth_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _check_music_handoff_and_fade_in() -> void:
	_check(is_equal_approx(Music.TRANSITION_FADE_S, 0.4), "TRANSITION_FADE_S is 0.4 s")
	await process_frame
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var m: Node = Music.new()
	m.set_process(false)
	root.add_child(m)
	await process_frame

	# 1. Equal-power battle fade-in matches outgoing single equal-power fade-out at midpoint.
	m.play_map(1)
	_step(m, Music.XFADE + 0.5)
	var map_from := float((m.get("_single") as AudioStreamPlayer).volume_db)
	m.play_battle("sunward", "meridian", false)
	_step(m, Music.FADE_IN * 0.5)
	var calm_mid := (m.get("_calm") as AudioStreamPlayer).volume_db - float(m.get("_calm_db"))
	var want_mid := linear_to_db(sqrt(0.5))
	_check(is_equal_approx(float(m.get("_battle_gain")), 0.5) and absf(calm_mid - want_mid) < 0.2,
		"battle fade-in midpoint uses equal_power_in (-3.01 dB, got %.2f dB)" % calm_mid)
	var old_map: Array = m.get("_old")
	if old_map.size() == 1:
		var out_rel := (old_map[0]["p"] as AudioStreamPlayer).volume_db - map_from
		_check(absf(out_rel - want_mid) < 0.2, "map handoff outgoing midpoint matches at -3.01 dB (got %.2f dB)" % out_rel)
	else:
		_check(false, "map handoff holds outgoing map player at midpoint (got %d)" % old_map.size())
	_step(m, Music.FADE_IN)
	_check((m.get("_old") as Array).is_empty(), "outgoing map track retires after FADE_IN")

	# 2. Interrupted live battle hands audible stems off to _old over TRANSITION_FADE_S.
	var prev_calm: AudioStreamPlayer = m.get("_calm")
	var prev_from := prev_calm.volume_db
	m.play_battle("sunward", "chorus", false)
	var new_calm: AudioStreamPlayer = m.get("_calm")
	var new_hot: AudioStreamPlayer = m.get("_hot")
	var battle_old: Array = m.get("_old")
	_check(new_calm != prev_calm and new_calm.playing and new_hot.playing and bool(m.get("_stem_pair")),
		"interrupted battle starts fresh phase-aligned calm and hot stem players")
	_check(battle_old.size() == 1 and battle_old[0]["p"] == prev_calm
		and is_equal_approx(float(battle_old[0]["dur"]), Music.TRANSITION_FADE_S) and prev_calm.playing,
		"interrupted battle hands audible stem to _old with TRANSITION_FADE_S")
	_step(m, Music.TRANSITION_FADE_S * 0.5)
	_check(prev_calm.playing and absf(prev_calm.volume_db - (prev_from + want_mid)) < 0.25,
		"handed-off battle stem fades smoothly along equal_power_out at midpoint")
	_step(m, Music.TRANSITION_FADE_S)
	_check((m.get("_old") as Array).is_empty() and not prev_calm.playing and prev_calm.stream == null
		and prev_calm.is_queued_for_deletion(),
		"handed-off battle stem stops, nulls stream and frees cleanly after TRANSITION_FADE_S")

	# 2b. Interrupting an active mid-intensity battle hands off BOTH audible calm and hot stems.
	_step(m, Music.FADE_IN)
	m.set("intensity", 0.5)
	m.set("_ival", 0.5)
	_step(m, 0.05)
	var mid_calm: AudioStreamPlayer = m.get("_calm")
	var mid_hot: AudioStreamPlayer = m.get("_hot")
	m.play_battle("sunward", "meridian", false)
	var both_old: Array = m.get("_old")
	_check(both_old.size() == 2 and both_old.any(func(o): return o["p"] == mid_calm)
		and both_old.any(func(o): return o["p"] == mid_hot),
		"interrupted hot battle hands off both audible calm and hot stems to _old")
	_step(m, Music.TRANSITION_FADE_S + 0.05)
	_check((m.get("_old") as Array).is_empty() and mid_calm.is_queued_for_deletion() and mid_hot.is_queued_for_deletion(),
		"both handed-off battle stems retire cleanly after TRANSITION_FADE_S")

	# 3. Interrupted sting hands off to _old without emitting stale sting_finished.
	var sting_done: Array = []
	m.sting_finished.connect(func(kind: String) -> void: sting_done.append(kind))
	m.victory(true)
	var old_sting: AudioStreamPlayer = m.get("_sting")
	_check(old_sting.playing and old_sting.stream != null, "victory sting starts playing")
	m.play_title()
	var fresh_sting: AudioStreamPlayer = m.get("_sting")
	var handed_sting := (m.get("_old") as Array).any(func(o): return o["p"] == old_sting and is_equal_approx(float(o["dur"]), Music.TRANSITION_FADE_S))
	_check(fresh_sting != old_sting and not fresh_sting.playing and fresh_sting.stream == null
		and handed_sting and not old_sting.finished.is_connected(Callable(m, "_on_sting_done")),
		"interrupted victory sting hands off to _old, disconnects finished, and leaves _sting idle")
	_step(m, Music.TRANSITION_FADE_S + 0.1)
	_check(not old_sting.playing and old_sting.stream == null and old_sting.is_queued_for_deletion()
		and sting_done.is_empty(),
		"faded victory sting retires cleanly with no spurious sting_finished")

	# 4. stop() clears all _old fading players cleanly without leaking orphans.
	m.defeat()
	var old_defeat: AudioStreamPlayer = m.get("_sting")
	m.play_battle("sunward", "hullbreakers", false)
	_check((m.get("_old") as Array).any(func(o): return o["p"] == old_defeat),
		"interrupted defeat sting hands off to _old on battle start")
	m.stop(0.0)
	_check((m.get("_old") as Array).is_empty() and not (m.get("_sting") as AudioStreamPlayer).playing
		and not (m.get("_calm") as AudioStreamPlayer).playing and not (m.get("_hot") as AudioStreamPlayer).playing
		and old_defeat.is_queued_for_deletion(),
		"stop(0.0) stops active players and clears all _old fading players immediately")
	await process_frame
	_check(m.get_child_count() == 4, "only the 4 persistent AudioStreamPlayer slots remain after stop(0.0) (%d)" % m.get_child_count())
	# 5. P5-02 Arm 1: result stings fade outgoing battle stems over 0.35 s; non-sting exits keep FADE_IN = 2.50 s.
	_check(is_equal_approx(Music.RESULT_FADE_OUT, 0.35) and is_equal_approx(Music.FADE_IN, 2.5), "RESULT_FADE_OUT is 0.35 s and FADE_IN stays 2.50 s")
	for row: Array in [["boss victory(true)", true, true], ["ordinary victory(false)", false, true], ["defeat()", false, false]]:
		m.play_battle("sunward", "chorus", bool(row[1])); m.set_intensity(1.0); m.set("_ival", 1.0); _step(m, Music.FADE_IN + 0.1)
		var ok_s: bool = bool(m.victory(bool(row[1])) if bool(row[2]) else m.defeat())
		_step(m, Music.RESULT_FADE_OUT * 0.5)
		var g_mid: float = float(m.get("_battle_gain"))
		var hot: AudioStreamPlayer = m.get("_hot")
		var mid_rel: float = hot.volume_db - float(m.get("_hot_db"))
		_step(m, Music.RESULT_FADE_OUT * 0.5)
		var g_35: float = float(m.get("_battle_gain"))
		_step(m, 0.05)
		_check(ok_s and (m.get("_sting") as AudioStreamPlayer).playing and is_equal_approx(g_mid, 0.5) and absf(mid_rel - want_mid) < 0.25
			and g_35 <= 1e-4 and not (m.get("_calm") as AudioStreamPlayer).playing and not hot.playing and not (m.get("_bed") as AudioStreamPlayer).playing,
			"%s fades battle stems over 0.35 s (mid=%.2f dB, end=%.4f)" % [str(row[0]), mid_rel, g_35])
	for dest: String in ["map", "yard"]:
		m.play_battle("sunward", "meridian", false); _step(m, Music.FADE_IN + 0.1)
		if dest == "map": m.play_map(1)
		else: m.play_yard(1)
		_step(m, Music.FADE_IN * 0.5)
		var g_non: float = float(m.get("_battle_gain"))
		_step(m, Music.FADE_IN * 0.5 + 0.1)
		_check(is_equal_approx(g_non, 0.5) and is_equal_approx(float(m.get("_battle_fade_dur")), Music.FADE_IN) and not (m.get("_calm") as AudioStreamPlayer).playing,
			"non-sting battle -> %s preserves FADE_IN = 2.50 s (mid=%.3f)" % [dest, g_non])
	m.play_battle("sunward", "chorus", true); _step(m, Music.FADE_IN + 0.1); m.victory(true); m.carry_sting_on_continue(); m.play_map(1); _step(m, 0.40)
	_check((m.get("_sting") as AudioStreamPlayer).playing and not (m.get("_calm") as AudioStreamPlayer).playing and not (m.get("_hot") as AudioStreamPlayer).playing,
		"carry_sting_on_continue keeps sting alive while battle clears in 0.35 s")
	sting_done.clear()
	m.set_on(false); _check(not bool(m.victory(false)), "music off victory returns false")
	m.set_on(true); m.set_master(0.0); _check(not bool(m.victory(true)), "muted master victory returns false")
	m.set_master(1.0); m.stop(2.0)
	_check(sting_done == ["victory", "victory"] and is_equal_approx(float(m.get("_battle_fade_dur")), Music.FADE_IN),
		"music off/muted emits sting_finished and stop() resets _battle_fade_dur")
	m.release()
	m.free()
	await process_frame
	await process_frame
	var orphans1 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans1 <= orphans0, "music handoff and teardown leave zero orphan nodes (%d -> %d)" % [orphans0, orphans1])


func _check_calm_retreat_and_end_flow() -> void:
	var m := TrackMusic.new()
	m.set_process(false)
	root.add_child(m)
	await process_frame
	m.play_battle("sunward", "chorus", true)
	m.feed({"close": 6, "shots": 14, "hull": 0.3, "flagship": 0.3, "mine": 3, "enemy": 5, "boss": true})
	m.accent("capital_death")
	m.hold_intensity()
	_step(m, 6.0)
	_check(bool(m.get("_ending")) and is_equal_approx(float(m.call("_intensity_floor")), Music.BOSS_INTENSITY_FLOOR)
		and float(m.get("_min_hot_gain")) > 0.0 and float(m.state()["hot_db"]) > -12.0,
		"boss battle locks high intensity before retreat")
	m.calm_retreat()
	_check(bool(m.get("_retreat_calm")) and not bool(m.get("_ending"))
		and is_zero_approx(float(m.get("_min_hot_gain")))
		and is_zero_approx(float(m.get("intensity")))
		and is_zero_approx(float(m.call("_intensity_floor")))
		and is_zero_approx(float(m.call("_intensity_target"))),
		"calm_retreat() clears _ending, boss floor, _min_hot_gain and intensity target to 0.0")
	m.feed({"close": 6, "shots": 14, "hull": 0.2, "boss": true})
	m.accent("capital_death")
	_check(is_zero_approx(float(m.call("_intensity_target"))),
		"late feed and accents do not re-spike music after calm_retreat()")
	_step(m, 22.0)
	var after_retreat: Dictionary = m.state()
	_check(float(after_retreat["smoothed"]) < 0.05 and float(after_retreat["hot_db"]) < -30.0
		and float(after_retreat["calm_db"]) > -20.0,
		"boss battle eases smoothly down to calm stem after calm_retreat() (hot=%.1f calm=%.1f)" % [
			float(after_retreat["hot_db"]), float(after_retreat["calm_db"])])

	# Battle._end_flow() routes retreat -> calm_retreat() and win/loss -> hold_intensity().
	for row in [["retreat", "calm_retreat"], ["win", "hold_intensity"], ["loss", "hold_intensity"]]:
		var b := EndBattle.new()
		var hud := EndHud.new()
		var api := EndApi.new()
		api.outcome = str(row[0])
		b.api = api
		b.hud = hud
		b.music = m
		b.V = {"round": 1, "units": []}
		b.add_child(hud)
		root.add_child(b)
		m.play_battle("sunward", "meridian", true)
		m.end_calls.clear()
		await b._end_flow()
		_check(m.end_calls == [str(row[1])],
			"battle._end_flow(%s) calls music.%s() (got %s)" % [row[0], row[1], str(m.end_calls)])
		b.free()
	m.release()
	m.free()
	await process_frame


func _check_death_beat_transitions() -> void:
	var spy := BeatSpy.new()
	var fx := FakeFX.new()
	var da := DeathAudio.new()
	da.sfx = spy
	da.fx = fx
	da.set_process(false)
	root.add_child(spy)
	root.add_child(fx)
	root.add_child(da)

	for _i in 10:
		da._process(0.016)
	_check(spy.calls.is_empty(), "death_audio makes zero death_beat calls while slowmo stays false")

	fx._death_slow_left = 0.4
	for _i in 10:
		da._process(0.016)
	_check(spy.calls == [true], "death_audio calls death_beat(true) exactly once on false -> true (%s)" % str(spy.calls))

	fx._death_slow_left = 0.0
	for _i in 10:
		da._process(0.016)
	_check(spy.calls == [true, false], "death_audio calls death_beat(false) exactly once on true -> false (%s)" % str(spy.calls))

	fx._death_slow_left = 0.25
	da._process(0.016)
	fx.free()
	for _i in 5:
		da._process(0.016)
	_check(spy.calls == [true, false, true, false] and not bool(da.get("_death_beat_on")),
		"fx invalidation while beat active resets _death_beat_on and calls death_beat(false) once (%s)" % str(spy.calls))

	# Seeded differential property walk against a plain transition model.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5040
	var fx2 := FakeFX.new()
	root.add_child(fx2)
	da.fx = fx2
	spy.calls.clear()
	var model_on := false
	var expected: Array = []
	for _step_i in 120:
		var action := rng.randi() % 12
		if action == 0 and is_instance_valid(fx2):
			fx2.free()
			if model_on:
				model_on = false
				expected.append(false)
		elif not is_instance_valid(fx2):
			if action <= 5:
				fx2 = FakeFX.new()
				root.add_child(fx2)
				da.fx = fx2
				fx2._death_slow_left = 0.3 if rng.randi() % 2 == 0 else 0.0
				var want_new := fx2._death_slow_left > 0.0
				if want_new != model_on:
					model_on = want_new
					expected.append(want_new)
		else:
			if action <= 4:
				fx2._death_slow_left = 0.4
			elif action <= 8:
				fx2._death_slow_left = 0.0
			var want_now := fx2._death_slow_left > 0.0
			if want_now != model_on:
				model_on = want_now
				expected.append(want_now)
		da._process(0.016)
	_check(spy.calls == expected and expected.size() >= 15,
		"120-step seeded death_beat walk matches transition model exactly (%d transitions)" % expected.size())

	if is_instance_valid(fx2):
		fx2.free()
	da.free()
	spy.free()


func _check_breach_accent_and_burn_tick() -> void:
	var s := Sfx.new()
	root.add_child(s)
	await process_frame
	var accents: Array = []
	var hear := func(kind: String) -> void: accents.append(kind)
	s.battle_accent.connect(hear)

	# Breach accent gate across gains below, at, and above LIGHT_DAMAGE_GAIN (on and off).
	var gate_ok := true
	for sound_on in [true, false]:
		s.set_on(sound_on)
		for gain in [0.0, 0.1, 0.28, 0.49, 0.499, Sfx.LIGHT_DAMAGE_GAIN, 0.51, 0.75, 1.0, 1.2]:
			accents.clear()
			s.play("dmg_breach_vent", {"pos": Vector3.ZERO, "gain": gain})
			var want_emit: bool = gain >= Sfx.LIGHT_DAMAGE_GAIN
			if (accents == ["breach"]) != want_emit:
				gate_ok = false
		accents.clear()
		s.play("dmg_breach_vent")
		if accents != ["breach"]:
			gate_ok = false
	s.set_on(true)
	_check(gate_ok, "breach accent suppressed strictly below LIGHT_DAMAGE_GAIN (%.2f) and emitted at/above it" % Sfx.LIGHT_DAMAGE_GAIN)
	accents.clear()
	s.play("shield_break")
	_check(accents == ["shield_break"], "shield_break accent still emits unconditionally")
	s.battle_accent.disconnect(hear)

	# burn_tick cue contract and EVENT_CUES routing.
	_check(s.cues.has("burn_tick"), "burn_tick cue exists in cues.json")
	if s.cues.has("burn_tick"):
		var bt: Dictionary = s.cues["burn_tick"]
		_check(int(bt["pri"]) == 0 and is_zero_approx(float(bt["duck"]))
			and not Sfx.CUE_DUCKS.has("burn_tick") and not Sfx.EXPLOSION_CUES.has("burn_tick")
			and not bt.has("synth") and not bt.has("pj") and not bt.has("tail"),
			"burn_tick is pri=0, duck=0, outside CUE_DUCKS/EXPLOSION_CUES and omits legacy debt fields")
	_check(Battle.event_cue({"t": "burning"}) == ["burn_tick", 0.3, 1.0]
		and Battle.event_cue({"t": "tick", "kind": "fire"}) == ["burn_tick", 0.3, 1.0]
		and Battle.event_cue({"t": "tick", "kind": "tidal"}) == ["burn_tick", 0.3, 0.75]
		and Battle.event_cue({"t": "tick"}) == ["burn_tick", 0.3, 1.0]
		and Battle.event_cue({"t": "tick", "kind": "acid"}) == ["acid_sizzle", 0.5, 1.0]
		and Battle.event_cue({"t": "tick", "kind": "storm"}) == ["hit_ion", 0.45, 1.0],
		"EVENT_CUES routes burning, fire, tidal and default ticks to burn_tick while preserving acid and storm")

	s.stop_all()
	var started: Array = []
	var on_start := func(cue_name: String, _o: Dictionary) -> void: started.append(cue_name)
	s.cue_started.connect(on_start)
	s.play("burn_tick", {"pos": Vector3.ZERO, "gain": 0.3})
	await _settle()
	_check(started == ["burn_tick"] and not s.explosion_pending()
		and is_zero_approx(_db("music_duck"))
		and is_equal_approx(_db("battle_sfx"), Sfx.EFFECTS_LIFT_DB)
		and is_zero_approx(float(s.get("_ambient_duck"))),
		"playing burn_tick starts cleanly without music ducking, ambient ducking, or explosion_pending")
	s.cue_started.disconnect(on_start)
	s.stop_all(true)
	s.free()
	await process_frame


func _check_music_property_fuzz() -> void:
	await process_frame
	var orphans0 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var m: Node = Music.new()
	m.set_process(false)
	root.add_child(m)
	await process_frame
	var rng := RandomNumberGenerator.new()
	rng.seed = 5040
	var factions := ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]
	var inv_ok := true
	for _i in 60:
		match rng.randi() % 10:
			0: m.play_title()
			1: m.play_map(1 + (rng.randi() % 3))
			2: m.play_yard(1 + (rng.randi() % 3))
			3, 4:
				var fac: String = factions[rng.randi() % factions.size()]
				m.play_battle("sunward", fac, rng.randi() % 3 == 0)
			5: m.victory(rng.randi() % 2 == 0)
			6: m.defeat()
			7: m.hold_intensity()
			8: m.calm_retreat()
			9: m.stop(0.0 if rng.randi() % 2 == 0 else 2.0)
		_step(m, rng.randf_range(0.05, 0.55))
		for slot in ["_calm", "_hot", "_bed", "_sting"]:
			var p = m.get(slot)
			if not (p is AudioStreamPlayer and is_instance_valid(p)):
				inv_ok = false
		for o in (m.get("_old") as Array):
			var op: AudioStreamPlayer = o["p"]
			if not is_instance_valid(op) or op.finished.is_connected(Callable(m, "_on_sting_done")):
				inv_ok = false
		if bool(m.get("_retreat_calm")):
			var retreat_clean := (is_zero_approx(float(m.call("_intensity_floor")))
				and is_zero_approx(float(m.call("_intensity_target")))
				and is_zero_approx(float(m.get("_min_hot_gain")))
				and not bool(m.get("_ending")))
			if not retreat_clean:
				inv_ok = false
		if bool(m.get("_stem_pair")) and String(m.get("_mode")) == "battle" and float(m.get("_battle_target")) > 0.0:
			if not (m.get("_calm") as AudioStreamPlayer).playing or not (m.get("_hot") as AudioStreamPlayer).playing:
				inv_ok = false
	_check(inv_ok, "60-step seeded music transition property fuzz preserved all player, _old and retreat invariants")
	m.stop(0.0)
	_check((m.get("_old") as Array).is_empty(), "post-fuzz stop(0.0) leaves _old empty")
	m.release()
	m.free()
	await process_frame
	await process_frame
	var orphans1 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans1 <= orphans0, "post-fuzz teardown leaves zero orphan nodes (%d -> %d)" % [orphans0, orphans1])
