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

	_check(not s.has_method("mix_level"), "A10: sfx.gd mix_level is gone")
	var names: Array = (Music as Script).get_script_property_list().map(func(p: Dictionary) -> String: return p.name)
	_check(names.has("_boss") and not names.has("_after_sting"), "A10: music_player.gd _after_sting is gone")
	finished.append("A10")


# A capital's whole death through the real observer: the slow beat, the core flash, then the near-silence. [beat, core, quiet]
func _capital_death(reduce := false) -> Array:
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
	for step in [[1.0, 0.4], [1.29, 0.0], [2.2, 0.0]]:
		fx.now = step[0]
		fx._death_slow_left = step[1]
		if step[1] > 0.0:
			# the break's own blast dips the score deeper than the beat, so end that dip: the beat is measured alone
			d._process(0.0)
			for channel in s._dips:
				s._dips[channel] = []
		d._process(0.0)
		lows.append((await _lowest()).music)
		if step[1] <= 0.0:
			await _lowest(DeathAudio.CORE_DUCK_S + Sfx.MIX_RELEASE + 0.1)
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
	_fresh()
	var was := AudioServer.is_bus_mute(0)
	AudioServer.set_bus_mute(0, true)   # what alt-tab does
	s.quiet(DeathAudio.QUIET_DB, 0.3)
	_check(is_equal_approx((await _lowest()).music, DeathAudio.QUIET_DB), "B14A: alt-tab's mute on Master does not cancel a dip")
	AudioServer.set_bus_mute(0, was)
	finished.append("B14A")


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


func _reduce_flashing() -> void:
	var runs: Array = []
	for reduce in [false, true]:
		_fresh()
		var lows: Array = await _capital_death(reduce)
		runs.append([lows, _names()])
		_check(_names().count("bass_drop") == 1, "B17A: the core flash has its bass with Reduce flashing %s" % ("on" if reduce else "off"))
		_check(is_equal_approx(lows[1], DeathAudio.CORE_DUCK_DB), "B17A: the mix ducks under the core flash with Reduce flashing %s (%.1f dB)" % ["on" if reduce else "off", lows[1]])
	_check(runs[0] == runs[1], "B17A: the whole death sounds the same either way")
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

	# three criticals hold every hit_heavy voice; a solid torpedo elsewhere leaves them alone and is still heard
	_fresh()
	for i in 3:
		s.impact("torp", "meridian", FAR * i, Weight.Severity.HEAVY, at_once, "sunward", "torp")
	var crits: Array = _voices("hit_heavy").duplicate()
	s.impact("torp", "meridian", FAR * 4.0, solid, at_once, "sunward", "torp")
	_check(crits.size() == 3 and _voices("hit_heavy") == crits, "B18A: a solid torpedo hit takes no voice from a critical")
	_check(_voices("hit").size() == 1, "B18A: with no heavy voice free it keeps the plain contact, never silence")
	_fresh()
	for i in 3:
		s.impact("torp", "meridian", FAR * i, solid, at_once, "sunward", "torp")
	s.impact("torp", "meridian", FAR * 4.0, Weight.Severity.HEAVY, at_once, "sunward", "torp")
	_check(_voices("hit_heavy").size() == 3 and _voices("hit_heavy").any(func(v: Dictionary) -> bool: return v.pos == FAR * 4.0),
		"B18A: a critical takes its voice from a solid torpedo hit")
	finished.append("B18A")
