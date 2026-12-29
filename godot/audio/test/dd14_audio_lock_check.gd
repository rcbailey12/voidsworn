extends SceneTree
## Issue 4641 (DD14-DESIGN-LOCK audio: A10, B14A, B16A, B17A, B18A), through the real sound node and the real death observer.
##   A10   a cue whose bus is muted never dips the score or the guns; the musical accents still go out; two dead names are gone.
##   B14A  with Sound off, Effects at 0 or Volume at 0 a dying capital never dips the score, and a running dip lets go.
##   B16A  each hull has its own damage cooldown inside the cue's voice limit, and a quiet vent never hides a breach.
##   B17A  Reduce flashing leaves the death bass and the core duck alone.
##   B18A  a solid torpedo hit on metal lands heavier than a shell, at a solid hit's level.
## Every row runs on the code before the issue too, so a planted fault shows as a FAIL line and not as a script that will not load.
## Run: godot --headless --path godot --script res://audio/test/dd14_audio_lock_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Music := preload("res://music/music_player.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const DeathFx := preload("res://fx/fx_death.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")
const Hulls := preload("res://render/hull_table.gd")

const DAMAGE := {"dmg_breach_vent": 2, "dmg_breach_shear": 2, "dmg_turret_knockout": 2, "dmg_engine_fail": 2, "dmg_shield_burnout": 1}
const SECTIONS := ["A10", "B14A", "B16A", "B17A", "B18A"]
const FAR := Vector3(80, 0, 0)
const VENT := 0.28      # fx_weapons.gd: a penetrating hit's small vent
const SPUTTER := 0.35   # fx_ship.gd: a dead generator's repeats

class FakeShip extends RefCounted:
	var id := "capital"
	var root := Node3D.new()
	var death_big := true
	var death_tier := "capital"
	var flagship := true
	var faction := "meridian"

class FakeFX extends Node:
	var now := 0.0
	var ships := {}
	var _death_slow_left := 0.0
	var reduce_flashing := false
	var _sfx: Node = null
	func sound() -> Node:
		return _sfx

var fails := 0
var finished: Array = []
var heard: Array = []   # [cue, options, msec]
var s: Node


func _init() -> void:
	GUARD.arm(self, "dd14_audio_lock_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


# The lowest levels of the score and of the guns over this long, by the wall clock the dips run on.
func _lowest(seconds := 0.1) -> Dictionary:
	var low := {"music": 0.0, "guns": INF}
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	var last_look := false
	while not last_look:
		# process_frame comes before the mixer's own turn, so look once more after the time is up
		last_look = Time.get_ticks_msec() >= until
		await process_frame
		low.music = minf(low.music, _db("music_duck"))
		low.guns = minf(low.guns, _db("battle_sfx"))
	return low


# A queued sound waits on a scene timer, and a timer's first step counts the whole frame it was made in. After a slow frame it
# would start early by that much, so the rows that measure a wait begin on a short frame.
func _short_frame() -> void:
	var until := Time.get_ticks_msec() + 2000
	await process_frame
	while root.get_process_delta_time() > 0.008 and Time.get_ticks_msec() < until:
		await process_frame


# Every bus on the way from a sound that dips to the player, silenced both ways. An alarm goes ui, sfx, Master; a death goes
# death, sfx, Master.
const HUSHES := [["Master", "mute"], ["Master", "zero"], ["sfx", "mute"], ["sfx", "zero"], ["ui", "mute"], ["ui", "zero"], ["death", "mute"], ["death", "zero"]]


# Silences one bus behind the game's back, not through a setting, and returns the way back.
func _hush(bus: String, how: String) -> Callable:
	var i := AudioServer.get_bus_index(bus)
	if how == "mute":
		AudioServer.set_bus_mute(i, true)
		return func() -> void: AudioServer.set_bus_mute(i, false)
	var level := AudioServer.get_bus_volume_db(i)
	AudioServer.set_bus_volume_linear(i, 0.0)
	return func() -> void: AudioServer.set_bus_volume_db(i, level)


func _hushed(bus: String) -> bool:
	var i := AudioServer.get_bus_index(bus)
	return AudioServer.is_bus_mute(i) or AudioServer.get_bus_volume_linear(i) <= 0.0


func _settings(sound := true, volume := 0.8, effects := 1.0, tactical := 1.0) -> void:
	s.set_on(sound)
	s.set_volume(volume)
	s.set_effects_volume(effects)
	s.set_tactical_volume(tactical)


func _fresh() -> void:
	s.stop_all()
	_settings()
	heard.clear()


func _names() -> Array:
	return heard.map(func(row: Array) -> String: return row[0])


func _run() -> void:
	s = Sfx.new()
	root.add_child(s)
	await process_frame
	s.cue_started.connect(func(cue: String, o: Dictionary) -> void: heard.append([cue, o, Time.get_ticks_msec()]))
	await _muted_cues()
	await _muted_deaths()
	await _hull_cooldowns()
	await _reduce_flashing()
	await _torpedo_hits()
	_check(finished == SECTIONS, "all five parts ran to their end (%s)" % ", ".join(finished))
	# let the fading voices end and the audio server release them before shutdown
	s.stop_all()
	await _lowest(Sfx.STEAL_FADE_S + 0.2)
	s.free()
	await _lowest(0.3)
	print("DD14 AUDIO LOCK CHECK ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)


func _muted_cues() -> void:
	for cue in Sfx.CUE_DUCKS:
		var want := float(Sfx.CUE_DUCKS[cue][0])
		var tactical: bool = s.cues[cue]["bus"] == "ui"
		var slider := "Tactical cues" if tactical else "Effects"
		_fresh()
		s.play(cue)
		var low: Dictionary = await _lowest()
		_check(_names().has(cue) and is_equal_approx(low.music, want), "A10: %s dips the score while it can be heard (%.1f dB)" % [cue, low.music])
		_fresh()
		_settings(true, 0.8, 1.0 if tactical else 0.0, 0.0 if tactical else 1.0)
		var guns := _db("battle_sfx")
		s.play(cue)
		low = await _lowest()
		_check(is_zero_approx(low.music) and is_equal_approx(low.guns, guns),
			"A10: %s dips nothing with %s at 0 (score %.1f dB, guns moved %.1f dB)" % [cue, slider, low.music, low.guns - guns])
		_fresh()
		_settings(true, 0.8, 0.0 if tactical else 1.0, 1.0 if tactical else 0.0)
		s.play(cue)
		low = await _lowest()
		_check(is_equal_approx(low.music, want), "A10: %s still dips the score with only the other slider at 0 (%.1f dB)" % [cue, low.music])
	_fresh()
	s.set_effects_volume(0.0)
	s.play("boom_l", {"death": true})
	var low: Dictionary = await _lowest()
	_check(is_zero_approx(low.music), "A10: a blast on the death bus dips nothing with Effects at 0 (%.1f dB)" % low.music)
	s.set_effects_volume(1.0)
	s.play("boom_l", {"death": true})
	low = await _lowest()
	_check(is_equal_approx(low.music, float(Sfx.CUE_DUCKS["boom_l"][0])), "A10: Effects back up, the next blast dips the score again (%.1f dB)" % low.music)
	s.set_effects_volume(0.0)
	await _lowest(Sfx.MIX_RELEASE + 0.1)
	_check(is_zero_approx(_db("music_duck")), "A10: muting Effects lets go of a blast's running dip (%.1f dB)" % _db("music_duck"))

	var accents: Array = []
	var hear := func(kind: String) -> void: accents.append(kind)
	s.battle_accent.connect(hear)
	for mute in [[false, 1.0], [true, 0.0]]:
		_fresh()
		_settings(mute[0], 0.8, mute[1])
		accents.clear()
		s.play("dmg_breach_vent")
		s.play("shield_break")
		_check(accents == ["breach", "shield_break"], "A10: the score still hears a breach and a shield break (Sound %s, Effects %.0f)" % ["on" if mute[0] else "off", mute[1]])
	s.battle_accent.disconnect(hear)

	# Reviews of PR 4654: silence set on a bus itself, not through a setting. The mixer passes every frame and must leave it be.
	for hush in HUSHES:
		var cut: bool = hush[0] != "death"
		var label := "%s at zero gain" % hush[0] if hush[1] == "zero" else "%s muted" % hush[0]
		for wait in [0, 3]:
			_fresh()
			var open_guns := _db("battle_sfx")
			var undo := _hush(hush[0], hush[1])
			for i in wait:
				await process_frame
			s.play("evt_hull_alarm")
			low = await _lowest()
			var stayed := _hushed(hush[0])
			undo.call()
			_check(_names().has("evt_hull_alarm") and stayed and is_equal_approx(low.music, 0.0 if cut else -8.0) and is_equal_approx(low.guns - open_guns, 0.0 if cut else -4.0),
				"A10: with %s for %d frames an alarm %s (score %.1f dB, guns moved %.1f dB)" % [label, wait, "dips nothing" if cut else "still dips both", low.music, low.guns - open_guns])
		_fresh()
		var level := _db(hush[0])
		s.play("evt_hull_alarm")
		var before: Dictionary = await _lowest()
		var undo := _hush(hush[0], hush[1])
		await _lowest(Sfx.MIX_RELEASE + 0.1)
		_check(before.music < -7.0 and _hushed(hush[0]) and is_equal_approx(_db("music_duck"), 0.0 if cut else -8.0),
			"A10: %s %s the alarm's running dip (%.1f to %.1f dB)" % [label, "lets go of" if cut else "leaves", before.music, _db("music_duck")])
		undo.call()
		await _lowest(0.05)
		_check(not _hushed(hush[0]) and is_equal_approx(_db(hush[0]), level), "A10: %s and back again, the bus is at its own level" % label)
	_check(s.has_method("_bus_audible") and not s.call("_bus_audible", "no_such_bus"), "A10: a bus that does not exist is not audible")

	# a setting that goes to 0 and back opens only what it closed itself
	for row in [["sfx", func(v: bool) -> void: s.set_on(v)], ["sfx", func(v: bool) -> void: s.set_volume(0.8 if v else 0.0)],
			["ui", func(v: bool) -> void: s.set_tactical_volume(1.0 if v else 0.0)], ["death", func(v: bool) -> void: s.set_effects_volume(1.0 if v else 0.0)],
			["battle_sfx", func(v: bool) -> void: s.set_effects_volume(1.0 if v else 0.0)]]:
		_fresh()
		row[1].call(false)
		var closed := _hushed(row[0])
		row[1].call(true)
		_check(closed and not _hushed(row[0]), "A10: a setting at 0 mutes %s, and turning it up opens it" % row[0])
		for how in ["mute", "zero"]:
			var undo := _hush(row[0], how)
			row[1].call(false)
			row[1].call(true)
			await process_frame
			_check(_hushed(row[0]), "A10: a setting turned down and up does not open %s for somebody who silenced it (%s)" % [row[0], how])
			undo.call()
			await process_frame
	# the ambient bus is written every frame as well, and a cue may duck it all the way
	_fresh()
	var ambient := _db("ambient")
	var restore := _hush("ambient", "zero")
	await _lowest()
	s.stop_all()
	_check(_hushed("ambient"), "A10: an ambient bus somebody turned to zero stays there")
	restore.call()
	s._ambient_duck = 1.0
	s._ambient_duck_until = Sfx._now() + 0.1
	await process_frame
	await process_frame
	var ducked := _db("ambient")
	await _lowest(Sfx.MIX_RELEASE + 0.3)
	_check(ducked < ambient - 6.0 and is_equal_approx(_db("ambient"), ambient), "A10: a full duck of the ambient bus is the mixer's own, and it comes back (%.1f, then %.1f dB)" % [ducked, _db("ambient")])

	_check(not s.has_method("mix_level"), "A10: sfx.gd mix_level is gone")
	var names: Array = (Music as Script).get_script_property_list().map(func(p: Dictionary) -> String: return p.name)
	_check(names.has("_boss") and not names.has("_after_sting"), "A10: music_player.gd _after_sting is gone")
	finished.append("A10")


# A capital's whole death through the real observer: the slow beat, the core flash, then the near-silence. [beat, core, quiet]
# With `hush` one bus is silenced right before the ship splits, the blast's own dip counts too, and each step is [score, guns].
func _capital_death(reduce := false, hush := []) -> Array:
	var fx := FakeFX.new()
	fx.reduce_flashing = reduce
	root.add_child(fx)
	var d := DeathAudio.new()
	d.sfx = s
	d.fx = fx
	d.set_process(false)
	root.add_child(d)
	var ship := FakeShip.new()
	fx.ships[ship.id] = ship
	root.add_child(ship.root)
	ship.set_meta("death_start", 0.0)
	d.watch(ship.id, Vector3.ZERO)
	ship.set_meta("death_hidden", true)
	var lows: Array = []
	var guns := _db("battle_sfx")
	var undo := Callable()
	if not hush.is_empty():
		undo = _hush(hush[0], hush[1])
	for step in [[1.0, 0.4], [1.29, 0.0], [2.2, 0.0]]:
		fx.now = step[0]
		fx._death_slow_left = step[1]
		if not hush.is_empty():
			d._process(0.0)
			var low: Dictionary = await _lowest()
			lows.append_array([low.music, low.guns - guns])
			continue
		if step[1] > 0.0:
			# the break's own blast dips the score deeper than the beat, so end that dip: the beat is measured alone
			d._process(0.0)
			for channel in s._dips:
				s._dips[channel] = []
		d._process(0.0)
		lows.append((await _lowest()).music)
		if step[1] <= 0.0:
			await _lowest(DeathAudio.CORE_DUCK_S + Sfx.MIX_RELEASE + 0.1)
	if undo.is_valid():
		undo.call()
	d.free()
	fx.free()
	ship.root.free()
	return lows


func _muted_deaths() -> void:
	_fresh()
	var lows: Array = await _capital_death()
	_check(is_equal_approx(lows[0], -6.0) and is_equal_approx(lows[1], DeathAudio.CORE_DUCK_DB) and is_equal_approx(lows[2], DeathAudio.QUIET_DB),
		"B14A: a capital's beat, core flash and near-silence dip the score with Sound on (%s)" % str(lows))
	for mute in [["Sound off", false, 0.8, 1.0], ["Effects at 0", true, 0.8, 0.0], ["Volume at 0", true, 0.0, 1.0]]:
		_fresh()
		_settings(mute[1], mute[2], mute[3])
		lows = await _capital_death()
		_check(lows.all(is_zero_approx), "B14A: with %s the same death leaves the score alone (%s)" % [mute[0], str(lows)])

	# dips already running when the player mutes, held far longer than a real death holds them
	var running := {
		"the beat": func() -> void: s.death_beat(true),
		"the core duck": func() -> void: s.mix_duck(DeathAudio.CORE_DUCK_DB, 3.0),
		"the near-silence": func() -> void: s.quiet(DeathAudio.QUIET_DB, 3.0),
	}
	for dip in running:
		for mute in [["Sound", func(v: bool) -> void: s.set_on(v)], ["Effects", func(v: bool) -> void: s.set_effects_volume(1.0 if v else 0.0)]]:
			_fresh()
			running[dip].call()
			var low: Dictionary = await _lowest()
			mute[1].call(false)
			await _lowest(Sfx.MIX_RELEASE + 0.1)
			_check(low.music < -5.0 and is_zero_approx(_db("music_duck")), "B14A: turning %s off lets go of %s (%.1f to %.1f dB)" % [mute[0], dip, low.music, _db("music_duck")])
			if dip != "the beat":
				mute[1].call(true)
				_check(is_zero_approx((await _lowest()).music), "B14A: %s does not come back when %s does" % [dip, mute[0]])
	_fresh()
	s.set_tactical_volume(0.0)
	s.quiet(DeathAudio.QUIET_DB, 0.3)
	_check(is_equal_approx((await _lowest()).music, DeathAudio.QUIET_DB), "B14A: Tactical cues at 0 leaves the capital's near-silence in place")

	# Reviews of PR 4654: a bus silenced directly. Tactical cues is not on a death's way out.
	for hush in HUSHES:
		var cut: bool = hush[0] != "ui"
		var want := 0.0 if cut else DeathAudio.QUIET_DB
		var label := "%s at zero gain" % hush[0] if hush[1] == "zero" else "%s muted" % hush[0]
		_fresh()
		var undo := _hush(hush[0], hush[1])
		await process_frame
		s.quiet(DeathAudio.QUIET_DB, 2.5)
		var low: Dictionary = await _lowest()
		undo.call()
		_check(is_equal_approx(low.music, want), "B14A: with %s the near-silence %s (%.1f dB)" % [label, "never starts" if cut else "still comes", low.music])
		_fresh()
		s.quiet(DeathAudio.QUIET_DB, 2.5)
		low = await _lowest()
		undo = _hush(hush[0], hush[1])
		await _lowest(Sfx.MIX_RELEASE + 0.1)
		var after := _db("music_duck")
		undo.call()
		var back: Dictionary = await _lowest()
		_check(is_equal_approx(low.music, DeathAudio.QUIET_DB) and is_equal_approx(after, want) and is_equal_approx(back.music, want),
			"B14A: %s %s a running near-silence, for good (%.1f, %.1f, then %.1f dB)" % [label, "lets go of" if cut else "leaves", low.music, after, back.music])
		if cut:
			_fresh()
			lows = await _capital_death(false, hush)
			_check(lows.size() == 6 and lows.all(is_zero_approx), "B14A: %s right before a capital splits, its death moves neither the score nor the guns (%s)" % [label, str(lows)])
	# the same bus silenced while the observer is already holding the beat over the blast's dip, frame after frame
	for hush in [["sfx", "mute"], ["sfx", "zero"], ["death", "mute"], ["death", "zero"]]:
		_fresh()
		var guns := _db("battle_sfx")
		var fx := FakeFX.new()
		fx._death_slow_left = 0.4
		root.add_child(fx)
		var d := DeathAudio.new()
		d.sfx = s
		d.fx = fx
		root.add_child(d)
		s.play("boom_l", {"death": true})
		var low: Dictionary = await _lowest()
		var undo := _hush(hush[0], hush[1])
		await _lowest(Sfx.MIX_RELEASE + 0.1)
		_check(is_equal_approx(low.music, -8.0) and is_equal_approx(low.guns - guns, -6.0) and is_zero_approx(_db("music_duck")) and is_equal_approx(_db("battle_sfx"), guns),
			"B14A: %s (%s) in the middle of a death lets go of the blast and the beat (score %.1f, guns %.1f dB)" % [hush[0], hush[1], _db("music_duck"), _db("battle_sfx") - guns])
		undo.call()
		d.free()
		fx.free()
	# The death bus drops with its own near-silence. At a very low Effects setting that must not read as a muted bus.
	_fresh()
	s.set_effects_volume(0.01)
	s.quiet(DeathAudio.QUIET_DB, 2.5)
	await _lowest(0.4)
	_check(is_equal_approx(_db("music_duck"), DeathAudio.QUIET_DB), "B14A: with Effects at 1%% the near-silence does not cancel itself (%.1f dB, death bus at %.0f dB)" % [_db("music_duck"), _db("death")])
	_fresh()
	s.death_beat(true)
	await _lowest()
	var unmute := _hush("Master", "mute")
	await _lowest(Sfx.MIX_RELEASE + 0.1)
	var held := _db("music_duck")
	unmute.call()
	_check(is_zero_approx(held) and is_equal_approx((await _lowest()).music, -6.0), "B14A: a muted Master lets go of the beat, and the beat is back while the picture still holds it (%.1f dB)" % held)

	# Alt-tab mutes Master too, by the game's own hand. Its dips wait for the player to come back.
	_fresh()
	s.quiet(DeathAudio.QUIET_DB, 2.5)
	await _lowest()
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	var away := AudioServer.is_bus_mute(0)
	await _lowest(Sfx.MIX_RELEASE + 0.1)
	_check(away and is_equal_approx(_db("music_duck"), DeathAudio.QUIET_DB), "B14A: alt-tab keeps a running dip for the way back (%.1f dB)" % _db("music_duck"))
	s.stop_all()
	s.quiet(DeathAudio.QUIET_DB, 2.5)
	_check(is_equal_approx((await _lowest()).music, DeathAudio.QUIET_DB), "B14A: a capital that dies while the player is away still gets its near-silence")
	var undo_zero := _hush("Master", "zero")
	await _lowest(Sfx.MIX_RELEASE + 0.1)
	_check(is_zero_approx(_db("music_duck")), "B14A: a Master at zero gain is silent, alt-tab or not (%.1f dB)" % _db("music_duck"))
	undo_zero.call()
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(not AudioServer.is_bus_mute(0), "B14A: coming back opens Master again")
	_fresh()
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	lows = await _capital_death()
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(is_equal_approx(lows[0], -6.0) and is_equal_approx(lows[1], DeathAudio.CORE_DUCK_DB) and is_equal_approx(lows[2], DeathAudio.QUIET_DB),
		"B14A: a whole death behind alt-tab dips as it always does (%s)" % str(lows))
	# A Master the player muted before leaving is theirs: leaving does not turn it into alt-tab's mute.
	_fresh()
	unmute = _hush("Master", "mute")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	s.quiet(DeathAudio.QUIET_DB, 2.5)
	_check(is_zero_approx((await _lowest()).music), "B14A: a Master muted before alt-tab still takes no dip")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	unmute.call()
	var walk: Variant = await _silence_walk()
	_check(walk is String and walk == "", "B14A: in any order of settings, direct silences, alt-tab and dips the mix matches a plain model (%s)" % ("%d steps" % (WALKS.x * WALKS.y) if walk == "" else str(walk)))
	finished.append("B14A")


# Walks and steps in each.
const WALKS := Vector2i(80, 40)


# Every way to silence a bus and every way to ask for a dip, in random order, against a plain model of the rules:
#   a bus is silent when its setting, or somebody else, silenced it, and only the one who did it opens it again;
#   a dip is taken only while its way to the player is open, and it is gone for good once that way closes;
#   alt-tab's mute on Master is not silence.
# The clock is held, so no dip ends by itself, and the mixer is asked where it is heading, not where its slide has got to.
# Returns "" or the first step that went wrong.
func _silence_walk() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4641
	var ways := {"ui": ["ui", "sfx", "Master"], "death": ["death", "sfx", "Master"]}
	var buses := ["Master", "sfx", "ui", "death", "battle_sfx"]
	var seen := {"dipping": 0, "let go": 0, "refused": 0, "held shut": 0, "away": 0}
	var wrong := ""
	for walk in WALKS.x:
		_fresh()
		await process_frame
		Sfx._hold_clock(true)
		var set_to := {"sound": true, "volume": 0.8, "effects": 1.0, "tactical": 1.0}
		var muted := {}    # buses somebody else muted
		var zeroed := {}   # and those they turned to zero gain
		var away := false
		var beat := false
		var dips: Array = []   # [channel, dB, bus]
		var said: Array = []
		var shut := func(bus: String) -> bool:
			var by_setting := {"sfx": not set_to.sound or set_to.volume == 0.0, "ui": set_to.tactical == 0.0, "death": set_to.effects == 0.0, "battle_sfx": set_to.effects == 0.0}
			return by_setting.get(bus, false)
		var open := func(from: String) -> bool:
			return not ways[from].any(func(bus: String) -> bool: return shut.call(bus) or muted.has(bus) or zeroed.has(bus))
		for step in WALKS.y:
			var bus: String = buses[rng.randi() % buses.size()]
			var i := AudioServer.get_bus_index(bus)
			var asked: Array = []
			var op := rng.randi() % 13
			match op:
				0:
					set_to.sound = not set_to.sound
					s.set_on(set_to.sound)
				1:
					set_to.volume = [0.0, 0.8, 0.8][rng.randi() % 3]
					s.set_volume(set_to.volume)
				2:
					set_to.effects = [0.0, 0.01, 1.0][rng.randi() % 3]
					s.set_effects_volume(set_to.effects)
				3:
					set_to.tactical = [0.0, 1.0][rng.randi() % 2]
					s.set_tactical_volume(set_to.tactical)
				4, 5:
					if muted.erase(bus):
						AudioServer.set_bus_mute(i, false)
					elif not AudioServer.is_bus_mute(i):   # a mute on a bus that is muted already changes nothing
						muted[bus] = true
						AudioServer.set_bus_mute(i, true)
				6:
					if zeroed.erase(bus):
						AudioServer.set_bus_volume_db(i, 0.0)
					else:
						zeroed[bus] = true
						AudioServer.set_bus_volume_linear(i, 0.0)
				7:
					asked = [["quiet", DeathAudio.QUIET_DB, "death"]]
				8:
					asked = [["duck", DeathAudio.CORE_DUCK_DB, "death"]]
				9:
					asked = [["music", -5.0, "death"]]
				10:
					asked = [["music", -8.0, "ui"], ["duck", -4.0, "ui"]]
				11:
					beat = not beat
					s.death_beat(beat)
				12:
					root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN if away else Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
					away = not away and not muted.has("Master")
			said.append([op, bus])
			if not asked.is_empty() and dips.size() < 12:
				if op == 7:
					s.quiet(asked[0][1], 9.0)
				elif op == 8:
					s.mix_duck(asked[0][1], 9.0)
				elif op == 9:
					s.music_duck(asked[0][1], 9.0)
				else:
					s._start("evt_hull_alarm", {}, [])
				if open.call(asked[0][2]):
					dips.append_array(asked)
				else:
					seen["refused"] += 1
			s._apply_mix()
			var had := dips.size()
			dips = dips.filter(func(dip: Array) -> bool: return open.call(dip[2]))
			var low := {"quiet": 0.0, "duck": -6.0 if beat and open.call("death") else 0.0, "music": 0.0}
			for dip in dips:
				low[dip[0]] = minf(low[dip[0]], dip[1])
			var guns := minf(low.quiet, low.duck)
			seen["dipping"] += int(guns < 0.0)
			seen["let go"] += had - dips.size()
			seen["held shut"] += int(not muted.is_empty() or not zeroed.is_empty())
			seen["away"] += int(away and guns < 0.0)
			var heading := [float(s._ramps.get("music", [0.0, 0.0])[1]), float(s._ramps.get("battle", [0.0, 0.0])[1])]
			if not is_equal_approx(heading[0], minf(guns, low.music)) or not is_equal_approx(heading[1], guns):
				wrong = "score and guns head for %s, not %s" % [heading, [minf(guns, low.music), guns]]
			for b in buses:
				var at := AudioServer.get_bus_index(b)
				if AudioServer.is_bus_mute(at) != (muted.has(b) or shut.call(b) or (b == "Master" and away)):
					wrong = "%s is %s" % [b, "muted" if AudioServer.is_bus_mute(at) else "open"]
				if (AudioServer.get_bus_volume_linear(at) <= 0.0) != zeroed.has(b):
					wrong = "%s is at %.1f dB" % [b, AudioServer.get_bus_volume_db(at)]
			if wrong != "":
				break
		if away:
			root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		for b in muted:
			AudioServer.set_bus_mute(AudioServer.get_bus_index(b), false)
		for b in zeroed:
			AudioServer.set_bus_volume_db(AudioServer.get_bus_index(b), 0.0)
		Sfx._hold_clock(false)
		if wrong != "":
			return "walk %d: %s after %s" % [walk, wrong, str(said)]
	for what in seen:
		if seen[what] < 60:
			return "only %d steps of '%s', too few to mean anything" % [seen[what], what]
	return ""


func _ask(cue: String, pos: Vector3, gain := 1.0, hull := "") -> void:
	var o := {"pos": pos, "gain": gain}
	if hull != "":
		o["gap_key"] = hull
	s.play(cue, o)


func _voices(cue: String) -> Array:
	return s.by_cue.get(cue, [])


func _hull_cooldowns() -> void:
	for cue in DAMAGE:
		var row: Dictionary = s.cues[cue]
		var gap := float(row["gap"])
		var one_voice: bool = DAMAGE[cue] == 1
		_check(int(row["max"]) == DAMAGE[cue], "B16A: %s keeps its limit of %d for the whole fleet" % [cue, DAMAGE[cue]])
		_check(float(row["defer"]) >= gap * 1.6 + 0.004, "B16A: %s waits long enough for one repeat (gap %.2f, defer %.2f)" % [cue, gap, row["defer"]])

		_fresh()
		await _short_frame()
		_ask(cue, Vector3.ZERO)
		_ask(cue, FAR)
		_check(heard.size() == (1 if one_voice else 2), "B16A: two hulls lose the same part together, %s starts %s" % [cue, "one at a time" if one_voice else "for both at once"])
		await _lowest(float(row["defer"]) + 0.2)
		_check(heard.size() == 2 and heard.any(func(r: Array) -> bool: return r[1].pos == FAR), "B16A: %s is heard for both hulls (%d)" % [cue, heard.size()])
		if one_voice and heard.size() == 2:
			_check(heard[1][2] - heard[0][2] >= int(gap * 1000.0) - 20, "B16A: the second hull's %s waits its gap (%d ms)" % [cue, heard[1][2] - heard[0][2]])

		_fresh()
		await _short_frame()
		_ask(cue, Vector3.ZERO)
		_ask(cue, Vector3(3, 0, 1))
		_check(heard.size() == 1, "B16A: two of %s on one hull do not start together" % cue)
		await _lowest(float(row["defer"]) + 0.2)
		_check(heard.size() == 2 and heard[1][2] - heard[0][2] >= int(gap * 1000.0) - 20, "B16A: the hull's second %s lands after its gap (%d heard)" % [cue, heard.size()])

		# Six hulls in one blast. The first ones keep their voices while the rest wait or give up.
		_fresh()
		await _short_frame()
		for i in 6:
			_ask(cue, FAR * i)
		var first: Array = _voices(cue).duplicate()
		var most := 0
		var kept := true
		var begun := Time.get_ticks_msec()
		while Time.get_ticks_msec() - begun < int(float(row["defer"]) * 1000.0) + 200:
			await process_frame
			most = maxi(most, _voices(cue).size())
			if Time.get_ticks_msec() - begun < int(gap * 1000.0) - 30:
				kept = kept and first.all(func(v: Dictionary) -> bool: return _voices(cue).has(v))
		_check(first.size() == DAMAGE[cue] and most == DAMAGE[cue], "B16A: six hulls at once never pass the limit of %s (%d then %d of %d)" % [cue, first.size(), most, DAMAGE[cue]])
		_check(kept and heard.size() > DAMAGE[cue], "B16A: a later hull's %s waits for its turn and cuts nobody off early (%d heard)" % [cue, heard.size()])

	_fresh()
	_ask("dmg_breach_vent", Vector3.ZERO)
	_ask("dmg_breach_vent", Vector3(Hulls.HEX_ACROSS, 0, 0))
	_check(heard.size() == 2, "B16A: ships in neighbouring hexes are two hulls (%d)" % heard.size())
	_fresh()
	_ask("dmg_breach_vent", Vector3.ZERO, 1.0, "ship_a")
	_ask("dmg_breach_vent", FAR, 1.0, "ship_a")
	_check(heard.size() == 1, "B16A: one hull id is one hull, wherever it sounds from (%d)" % heard.size())
	_ask("dmg_breach_vent", Vector3.ZERO, 1.0, "ship_b")
	_check(heard.size() == 2, "B16A: two hull ids in one place are two hulls (%d)" % heard.size())

	# A failed most of a gap ago and B just now, so both voices are in use: C follows A's gap, not B's
	_fresh()
	var gap := float(s.cues["dmg_turret_knockout"]["gap"])
	_ask("dmg_turret_knockout", Vector3.ZERO)
	for key in s.last:
		s.last[key] -= gap * 0.8
	var began := float(s.last.values().min())
	_ask("dmg_turret_knockout", FAR)
	_ask("dmg_turret_knockout", FAR * 2.0)
	var due := -INF
	for times in s._pend.values():
		due = maxf(due, float(times.max()))
	_check(heard.size() == 2 and due >= began + gap and due <= began + gap * 1.6 + 0.001,
		"B16A: a third hull waits for the oldest of the two voices, not the newest (%.2f gaps)" % ((due - began) / gap))

	# a quiet vent, then the breach itself, on the same hull and in the same frame
	_fresh()
	_ask("dmg_breach_vent", Vector3.ZERO, VENT)
	_ask("dmg_breach_vent", Vector3.ZERO)
	_check(heard.size() == 2 and is_equal_approx(float(heard[-1][1].gain), 1.0), "B16A: a small vent does not hold back the breach on its own hull (%d)" % heard.size())
	_fresh()
	_ask("dmg_breach_vent", Vector3.ZERO)
	_ask("dmg_breach_vent", FAR)
	var breaches: Array = _voices("dmg_breach_vent").duplicate()
	_ask("dmg_breach_vent", FAR * 2.0, VENT)
	_check(breaches.size() == 2 and _voices("dmg_breach_vent") == breaches, "B16A: a small vent takes no voice from two breaches")
	_check(heard.size() == 2 and s._pend.is_empty(), "B16A: the refused vent leaves nothing waiting")
	_fresh()
	_ask("dmg_breach_vent", Vector3.ZERO, VENT)
	_ask("dmg_breach_vent", FAR, VENT)
	_ask("dmg_breach_vent", FAR * 2.0)
	_check(_voices("dmg_breach_vent").any(func(v: Dictionary) -> bool: return v.pos == FAR * 2.0), "B16A: a breach takes its voice from a small vent")
	_fresh()
	_ask("dmg_shield_burnout", Vector3.ZERO)
	await _lowest(0.35)
	var burnout: Array = _voices("dmg_shield_burnout").duplicate()
	_ask("dmg_shield_burnout", FAR, SPUTTER)
	_check(burnout.size() == 1 and _voices("dmg_shield_burnout") == burnout, "B16A: another ship's sputter does not cut off a shield burning out")

	# a long war: old hulls do not pile up in the cooldown table
	_fresh()
	for i in 20:
		_ask("dmg_breach_shear", FAR * i)
		for key in s.last:
			s.last[key] = -99.0
	_check(s.last.size() <= 2, "B16A: hulls whose gap is over are forgotten (%d kept)" % s.last.size())
	finished.append("B16A")


func _station_death(reduce := false, hush := [], first := true) -> Dictionary:
	var fx := FakeFX.new()
	fx.reduce_flashing = reduce
	fx._sfx = s
	root.add_child(fx)
	var guns := _db("battle_sfx")
	var undo := Callable()
	if not hush.is_empty():
		undo = _hush(hush[0], hush[1])
		await process_frame
	var t0 := Sfx._now()
	DeathFx._station_boom(fx, Vector3.ZERO, "sunward", first)
	var t1 := Sfx._now()
	var ducks: Array = (s._dips.get("duck", []) as Array).duplicate(true)
	var low: Dictionary = await _lowest()
	if undo.is_valid():
		undo.call()
	fx.free()
	return {"music": low.music, "guns": low.guns - guns, "ducks": ducks, "t0": t0, "t1": t1, "names": _names()}


func _reduce_flashing() -> void:
	var runs: Array = []
	for reduce in [false, true]:
		_fresh()
		var lows: Array = await _capital_death(reduce)
		runs.append([lows, _names()])
		_check(_names().count("bass_drop") == 1, "B17A: the core flash has its bass with Reduce flashing %s" % ("on" if reduce else "off"))
		_check(is_equal_approx(lows[1], DeathAudio.CORE_DUCK_DB), "B17A: the mix ducks under the core flash with Reduce flashing %s (%.1f dB)" % ["on" if reduce else "off", lows[1]])
	_check(runs[0] == runs[1], "B17A: the whole death sounds the same either way")

	# Issue 4728 (B17A station gap): Reduce flashing softens light only, so a station death keeps boom_l and mix_duck.
	var station_runs: Array = []
	for reduce in [false, true]:
		_fresh()
		var res: Dictionary = await _station_death(reduce)
		station_runs.append([res.music, res.guns, res.names])
		var tag := "on" if reduce else "off"
		_check(res.names == ["boom_l"], "B17A: station first blast plays boom_l with Reduce flashing %s (%s)" % [tag, str(res.names)])
		var duck_ok: bool = res.ducks.size() == 1 \
			and is_equal_approx(float(res.ducks[0][0]), DeathAudio.CORE_DUCK_DB) \
			and float(res.ducks[0][1]) >= float(res.t0) + DeathAudio.CORE_DUCK_S - 0.05 \
			and float(res.ducks[0][1]) <= float(res.t1) + DeathAudio.CORE_DUCK_S + 0.05
		_check(duck_ok and is_equal_approx(float(res.music), DeathAudio.CORE_DUCK_DB) and is_equal_approx(float(res.guns), DeathAudio.CORE_DUCK_DB),
			"B17A: station first blast calls mix_duck(CORE_DUCK_DB, CORE_DUCK_S) with Reduce flashing %s (music %.1f, guns %.1f dB, ducks %s)"
			% [tag, res.music, res.guns, str(res.ducks)])
	_check(station_runs[0] == station_runs[1], "B17A: station death sounds and ducks the same with Reduce flashing on or off")

	_fresh()
	var second: Dictionary = await _station_death(true, [], false)
	_check(second.names == ["boom_m"] and (second.ducks as Array).is_empty() and is_zero_approx(float(second.guns)),
		"B17A: station follow-up blast plays boom_m without a second mix_duck (names=%s, guns=%.1f dB)" % [str(second.names), second.guns])

	for mute in [["Sound off", false, 0.8, 1.0], ["Effects at 0", true, 0.8, 0.0], ["Volume at 0", true, 0.0, 1.0]]:
		_fresh()
		_settings(mute[1], mute[2], mute[3])
		var muted: Dictionary = await _station_death(true)
		_check((muted.ducks as Array).is_empty() and is_zero_approx(float(muted.music)) and is_zero_approx(float(muted.guns)),
			"B17A+B14A: station death under Reduce flashing with %s suppresses mix_duck (music %.1f, guns %.1f dB)" % [mute[0], muted.music, muted.guns])

	for hush in HUSHES:
		var cut: bool = hush[0] != "ui"
		var want := 0.0 if cut else DeathAudio.CORE_DUCK_DB
		var label := "%s at zero gain" % hush[0] if hush[1] == "zero" else "%s muted" % hush[0]
		_fresh()
		var res_h: Dictionary = await _station_death(true, hush)
		_check(((res_h.ducks as Array).is_empty() if cut else (res_h.ducks as Array).size() == 1)
			and is_equal_approx(float(res_h.music), want) and is_equal_approx(float(res_h.guns), want),
			"B17A+B14A: station death under Reduce flashing with %s %s (music %.1f, guns %.1f dB)"
			% [label, "suppresses mix_duck" if cut else "still ducks", res_h.music, res_h.guns])
	finished.append("B17A")


func _torpedo_hits() -> void:
	var at_once := func(_at: float, f: Callable) -> void: f.call()
	var strike := func(fam: String, target: String, tier: Weight.Severity, shooter := "meridian", wid := "torp", shield_only := false) -> Array:
		_fresh()
		s.impact(fam, target, Vector3.ZERO, tier, at_once, shooter, wid, shield_only)
		return _names()
	var solid := Weight.Severity.SOLID
	for target in ["sunward", "meridian", "hullbreakers"]:
		var got: Array = strike.call("torp", target, solid)
		_check(got == ["hit_heavy"], "B18A: a solid torpedo hit on %s takes the heavier contact (%s)" % [target, str(got)])
		_check(strike.call("shell", target, solid) == ["hit"], "B18A: a shell on %s keeps the plain one" % target)
		_check(strike.call("torp", target, solid, "chorus") == ["hit_acid"], "B18A: a Chorus shot on %s still eats in" % target)
		_check(strike.call("torp", target, solid, "meridian", "torp", true) == ["shield"], "B18A: on the shield of %s it is still a shield hit" % target)
		for tier in [Weight.Severity.HEAVY, Weight.Severity.KILL]:
			got = strike.call("torp", target, tier)
			_check(got == ["hit_heavy"] and is_equal_approx(float(heard[0][1].weight), Weight.hit(Weight.fire("torp"), tier)),
				"B18A: a critical on %s keeps hit_heavy at its own weight" % target)
		_fresh()
		s.armor_glance("torp", target, Vector3.ZERO, at_once, "meridian", "torp")
		_check(_names() == ["hit_glance", "patter_hull"], "B18A: a glance off %s stays light (%s)" % [target, str(_names())])
		_check(s.impact_cue("torp", target, Weight.Severity.GRAZE) == "hit", "B18A: so does its fallback on %s" % target)
	for target in Sfx.HIT_BY_TARGET:
		_check(strike.call("torp", target, solid) == [Sfx.HIT_BY_TARGET[target]], "B18A: %s keeps its own material" % target)

	# Matched level: weapon_loudness.js holds every hit_heavy and hit take to the target of its weight band, so the two agree
	# when the torpedo asks for its own solid weight and both cues aim that band at the same level.
	var trims: Dictionary = s.cues["hit_heavy"]["take_gain_db"][""]
	for wid in ["torp", "htorp", "startorp"]:
		strike.call("torp", "meridian", solid, "meridian", wid)
		var force := Weight.hit(Weight.fire(wid), solid)
		var band := Weight.band(force)
		_check(heard.size() == 1 and is_equal_approx(float(heard[0][1].weight), force) and not heard[0][1].has("gain") and trims.has(str(band))
			and WeaponMix.profile("hit_heavy", band) == WeaponMix.profile("hit", band), "B18A: %s lands at a solid hit's level (band %d)" % [wid, band])

	# criticals hold every hit_heavy voice; a solid torpedo elsewhere leaves them alone and is still heard
	var heavy_cap := int(s.cues["hit_heavy"]["max"])
	_fresh()
	for i in heavy_cap:
		s.impact("torp", "meridian", FAR * i, Weight.Severity.HEAVY, at_once, "sunward", "torp")
	var crits: Array = _voices("hit_heavy").duplicate()
	s.impact("torp", "meridian", FAR * float(heavy_cap + 1), solid, at_once, "sunward", "torp")
	_check(crits.size() == heavy_cap and _voices("hit_heavy") == crits, "B18A: a solid torpedo hit takes no voice from a critical")
	_check(_voices("hit").size() == 1, "B18A: with no heavy voice free it keeps the plain contact, never silence")
	# Review of PR 4654: the same with the whole mix full, at the normal limit and with room for the criticals alone
	var limit := int(s.max_voices)
	for voices in [limit, heavy_cap]:
		_fresh()
		s.max_voices = voices
		for i in heavy_cap:
			s.impact("torp", "meridian", FAR * i, Weight.Severity.HEAVY, at_once, "sunward", "torp")
		crits = _voices("hit_heavy").duplicate()
		for cue in s.cues:
			if cue == "hit_heavy":
				continue
			if int(s.cues[cue]["pri"]) > 1:
				for i in int(s.cues[cue]["max"]):
					if s.active.size() < voices:
						s._start(cue, {}, [])
		var full: Array = s.active.duplicate()
		s.impact("torp", "meridian", FAR * float(heavy_cap + 1), solid, at_once, "sunward", "torp")
		_check(crits.size() == heavy_cap and full.size() == voices and s.active == full,
			"B18A: with all %d voices in use a solid torpedo hit cuts off nobody (%d of %d criticals left)" % [voices, _voices("hit_heavy").size(), heavy_cap])
		s.max_voices = voices + 1
		s.impact("torp", "meridian", FAR * float(heavy_cap + 2), solid, at_once, "sunward", "torp")
		_check(_voices("hit_heavy") == crits and _voices("hit").size() == 1 and s.active.size() == voices + 1,
			"B18A: with one voice to spare after %d it is heard as the plain contact" % voices)
	s.max_voices = limit
	_fresh()
	for i in heavy_cap:
		s.impact("torp", "meridian", FAR * i, solid, at_once, "sunward", "torp")
	s.impact("torp", "meridian", FAR * float(heavy_cap + 1), Weight.Severity.HEAVY, at_once, "sunward", "torp")
	_check(_voices("hit_heavy").size() == heavy_cap and _voices("hit_heavy").any(func(v: Dictionary) -> bool: return v.pos == FAR * float(heavy_cap + 1)),
		"B18A: a critical takes its voice from a solid torpedo hit")
	finished.append("B18A")
