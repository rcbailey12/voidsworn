extends SceneTree
## Issue 4747 (BURN7-LOCK-1, Q1 slice 3): impact voices, through the real sound node and its real voices.
##   metal   the three metal fleets ring at their own pitch on every hit and ricochet; glass, stone and flesh stay plain
##   strain  a shield hit climbs in pitch as the pool empties, never gets louder, and is plain when the pool is unknown
##   break   a shield break sits lower the bigger the ship, and the score steps back 4 dB while the guns stay up
##   ram     a ram sits lower the bigger the ship and louder the harder it hit, and dips the score by its own level
## Rows compare the "rate" a sound was asked for. The pitch that plays also carries its take and a random few percent.
## Wanted numbers are written out here, never read from the tables under test.
## Run: godot --headless --path godot --script res://audio/test/impact_voice_b7_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const Hulls := preload("res://render/hull_table.gd")

const SECTIONS := ["metal", "strain", "break", "ram"]
const FLEETS := {"sunward": 0.94, "hullbreakers": 0.99, "meridian": 1.06}
const PLAIN := ["glasswrights", "eclipse", "chorus"]
const FAMILIES := ["shell", "las", "lance", "plasma", "rail", "gauss", "ion", "torp"]
const TIERS := [Weight.Severity.SOLID, Weight.Severity.HEAVY, Weight.Severity.KILL]
const FAR := Vector3(80, 0, 0)

var fails := 0
var finished: Array = []
var heard: Array = []   # [cue, options]
var s: Node


func _init() -> void:
	GUARD.arm(self, "impact_voice_b7_check", 120.0)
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
		last_look = Time.get_ticks_msec() >= until
		await process_frame
		low.music = minf(low.music, _db("music_duck"))
		low.guns = minf(low.guns, _db("battle_sfx"))
	return low


func _fresh() -> void:
	s.stop_all()
	heard.clear()


func _at_once(_at: float, f: Callable) -> void:
	f.call()


# What each cue heard so far was asked to play at, as [[cue, rate], ...].
func _asked() -> Array:
	return heard.map(func(row: Array) -> Array: return [row[0], float(row[1].get("rate", 1.0))])


func _strike(fam: String, target: String, tier: Weight.Severity, wid := "battery") -> Array:
	_fresh()
	s.impact(fam, target, Vector3.ZERO, tier, _at_once, "sunward", wid)
	return _asked()


func _glance(target: String) -> Array:
	_fresh()
	s.armor_glance("shell", target, Vector3.ZERO, _at_once, "sunward", "battery")
	return _asked()


func _run() -> void:
	s = Sfx.new()
	root.add_child(s)
	await process_frame
	s.cue_started.connect(func(cue: String, o: Dictionary) -> void: heard.append([cue, o]))
	_metal()
	_strain()
	await _breaks()
	await _rams()
	_check(finished == SECTIONS, "all four parts ran to their end (%s)" % ", ".join(finished))
	# let the fading voices end and the audio server release them before shutdown
	s.stop_all()
	await _lowest(Sfx.STEAL_FADE_S + 0.2)
	s.free()
	await _lowest(0.3)
	print("IMPACT VOICE B7 CHECK ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)


func _metal() -> void:
	for fleet: String in FLEETS:
		var want: float = FLEETS[fleet]
		var off: Array = []
		for fam: String in FAMILIES:
			for tier: Weight.Severity in TIERS:
				var got: Array = _strike(fam, fleet, tier)
				# the hit itself comes first; a shell's late patter of debris is no part of the fleet's voice
				if got.is_empty() or not is_equal_approx(got[0][1], want):
					off.append([fam, tier, got])
		_check(off.is_empty(), "metal: every hit on %s is asked for at %.2f (%s)" % [fleet, want, str(off)])

		# a Chorus shot eats into the plate, so the plate's pitch holds. The Acid Thorn's bite is a clip of its own.
		_fresh()
		s.impact("glob", fleet, Vector3.ZERO, Weight.Severity.SOLID, _at_once, "chorus", "bioplasma")
		var acid: Array = _asked()
		_fresh()
		s.impact("spine", fleet, Vector3.ZERO, Weight.Severity.SOLID, _at_once, "chorus", "tendril")
		var thorn: Array = _asked()
		_check(acid.size() == 1 and acid[0][0] == "hit_acid" and is_equal_approx(acid[0][1], want) and thorn == [["hit_acid", 1.0]],
			"metal: acid on %s takes the plate's pitch and an Acid Thorn keeps its own (%s, %s)" % [fleet, str(acid), str(thorn)])

		var glance: Array = _glance(fleet)
		_check(glance.size() == 2 and glance[0][0] == "hit_glance" and is_equal_approx(glance[0][1], want),
			"metal: so is a ricochet (%s)" % str(glance))
		var all_clips: Dictionary = s.clips   # shared and read-only, so the node gets a copy without that clip
		s.clips = all_clips.duplicate()
		s.clips.erase("hit_glance_metal_waveh")
		glance = _glance(fleet)
		s.clips = all_clips
		_check(glance.size() == 2 and glance[0][0] == "hit" and is_equal_approx(glance[0][1], want),
			"metal: and the plain contact a ricochet falls back on (%s)" % str(glance))

		# B18A: a solid torpedo hit borrows hit_heavy. With every hit_heavy voice held by a critical it falls back on "hit".
		var borrowed: Array = _strike("torp", fleet, Weight.Severity.SOLID, "torp")
		_fresh()
		for i in int(s.cues["hit_heavy"]["max"]):
			s.impact("torp", fleet, FAR * i, Weight.Severity.HEAVY, _at_once, "sunward", "torp")
		var crits: Array = (s.by_cue["hit_heavy"] as Array).duplicate()
		heard.clear()
		s.impact("torp", fleet, FAR * 6.0, Weight.Severity.SOLID, _at_once, "sunward", "torp")
		var plain: Array = _asked()
		_check(borrowed.size() == 1 and borrowed[0][0] == "hit_heavy" and plain.size() == 1 and plain[0][0] == "hit"
			and is_equal_approx(borrowed[0][1], want) and is_equal_approx(plain[0][1], want),
			"metal: a solid torpedo on %s asks for one pitch, borrowed or fallen back (%s, %s)" % [fleet, str(borrowed), str(plain)])
		_check(crits.size() == int(s.cues["hit_heavy"]["max"]) and s.by_cue["hit_heavy"] == crits and not heard.is_empty() and int(heard[0][1].get("pri", -1)) == Sfx.BORROWED_PRI
			and not heard[0][1].has("gain"), "metal: that fallback cuts off no critical and keeps its rank and level")

	for stem in {"voidsworn": 0.94, "corsair": 0.99, "hegemony": 1.06}:   # R590: the old ids still name the same fleets
		var got: Array = _strike("shell", stem, Weight.Severity.SOLID)
		_check(got.size() == 1 and is_equal_approx(got[0][1], {"voidsworn": 0.94, "corsair": 0.99, "hegemony": 1.06}[stem]),
			"metal: the old id %s finds its fleet's pitch (%s)" % [stem, str(got)])

	for target: String in PLAIN:
		var off: Array = []
		var count := 0
		for fam: String in FAMILIES:
			for tier: Weight.Severity in TIERS:
				for row: Array in _strike(fam, target, tier):
					count += 1
					if row[1] != 1.0:
						off.append([fam, tier, row])
		var glance: Array = _glance(target)
		_check(count >= FAMILIES.size() * TIERS.size() and off.is_empty() and glance.size() == 2 and glance.all(func(row: Array) -> bool: return row[1] == 1.0),
			"metal: all %d sounds of a hit on %s stay at 1.0, and its ricochet too (%s, %s)" % [count, target, str(off), str(glance)])
	finished.append("metal")


func _strain() -> void:
	# the pool after each of four hits, and the pitch each must ask for
	var pools := [1.0, 0.66, 0.33, 0.0]
	var want := [0.95, 1.001, 1.0505, 1.10]
	for door in ["shield", "impact"]:
		var rates: Array = []
		var level_kept := true
		for left: float in pools:
			_fresh()
			if door == "shield":
				s.shield(Vector3.ZERO, false, "meridian", 20.0, left)
			else:
				s.impact("shell", "meridian", Vector3.ZERO, Weight.Severity.SOLID, _at_once, "sunward", "battery", true, left)
			var got: Array = _asked()
			rates.append(got[0][1] if got.size() == 1 and got[0][0] == "shield" else NAN)
			level_kept = level_kept and heard.size() == 1 and not heard[0][1].has("gain")
		var rises := true
		var exact := true
		for i in pools.size():
			rises = rises and (i == 0 or rates[i] > rates[i - 1])
			exact = exact and is_equal_approx(rates[i], want[i])
		_check(rises, "strain: through %s() the pitch rises strictly as the pool goes 1.0, 0.66, 0.33, 0.0 (%s)" % [door, str(rates)])
		_check(exact, "strain: from 0.95 with a full pool to 1.10 with an empty one (%s)" % str(rates))
		_check(level_kept, "strain: and no hit asks for more level")
	for case in [["no pool share", func() -> void: s.shield(Vector3.ZERO, false, "meridian", 20.0)],
			["a share of -1", func() -> void: s.shield(Vector3.ZERO, false, "meridian", 20.0, -1.0)],
			["no pool share through impact()", func() -> void: s.impact("shell", "meridian", Vector3.ZERO, Weight.Severity.SOLID, _at_once, "sunward", "battery", true)]]:
		_fresh()
		case[1].call()
		var got: Array = _asked()
		_check(got == [["shield", 1.0]], "strain: %s asks for exactly 1.0 (%s)" % [case[0], str(got)])
	_fresh()
	s.shield(Vector3.ZERO, false, "meridian", 20.0, 1.4)
	_check(is_equal_approx(_asked()[0][1], 0.95), "strain: an overfull pool sounds full (%s)" % str(_asked()))
	finished.append("strain")


# Plays one sound on a quiet mix: how far the score and the guns moved, the dips it left on the score as [dB, end, bus], and the
# clock just before and just after it.
func _dip_of(sound: Callable) -> Dictionary:
	_fresh()
	await _lowest(Sfx.MIX_RELEASE + 0.1)
	var guns := _db("battle_sfx")
	var t0: float = Sfx._now()
	sound.call()
	var t1: float = Sfx._now()
	var dips: Array = (s._dips.get("music", []) as Array).duplicate(true)
	var low: Dictionary = await _lowest()
	return {"music": low.music, "guns": low.guns - guns, "dips": dips, "t0": t0, "t1": t1}


func _held(run: Dictionary, seconds: float) -> bool:
	return run.dips.size() == 1 and run.dips[0][1] >= run.t0 + seconds - 0.001 and run.dips[0][1] <= run.t1 + seconds + 0.001


func _breaks() -> void:
	var rates := {}
	for row in [["Frigate", 1.06], ["Destroyer", 1.06], ["Cruiser", 0.95], ["Battleship", 0.87], ["Dreadnought", 0.87]]:
		_fresh()
		s.shield(Vector3.ZERO, true, "meridian", 20.0, 0.0, Hulls.fx_band(row[0]))
		var got: Array = _asked()
		rates[row[0]] = got[0][1] if not got.is_empty() and got[0][0] == "shield_break" else NAN
		_check(is_equal_approx(rates[row[0]], row[1]), "break: a %s's shield breaks at %.2f (%s)" % [row[0], row[1], str(got)])
	_check(rates["Frigate"] > rates["Cruiser"] and rates["Cruiser"] > rates["Battleship"],
		"break: small, cruiser and capital ask for three falling pitches (%s)" % str(rates))
	_fresh()
	s.shield(Vector3.ZERO, true, "meridian")
	_check(_asked() == [["shield_break", 1.0]], "break: with no class given it stays at 1.0 (%s)" % str(_asked()))

	var one: Dictionary = await _dip_of(func() -> void: s.shield(Vector3.ZERO, true, "sunward", 20.0, 0.0, "capital"))
	_check(is_equal_approx(one.music, -4.0), "break: the score steps back 4 dB (%.1f dB)" % one.music)
	_check(is_zero_approx(one.guns), "break: the guns do not move (%.1f dB)" % one.guns)
	_check(_held(one, 0.35), "break: for 0.35 s (%s, played between %.3f and %.3f)" % [str(one.dips), one.t0, one.t1])
	var hit: Dictionary = await _dip_of(func() -> void: s.shield(Vector3.ZERO, false, "sunward", 20.0, 0.0))
	_check(is_zero_approx(hit.music) and is_zero_approx(hit.guns), "break: a hit the shield holds dips nothing (%.1f, %.1f dB)" % [hit.music, hit.guns])
	var inside: Dictionary = await _dip_of(func() -> void:
		s.play("boom_l")
		s.shield(Vector3.ZERO, true, "sunward", 20.0, 0.0, "capital"))
	_check(is_equal_approx(inside.music, -8.0) and is_zero_approx(inside.guns), "break: inside a big blast it changes nothing, the deeper dip holds (%.1f dB)" % inside.music)
	finished.append("break")


func _rams() -> void:
	var rates: Array = []
	for row in [["small", 1.06], ["cruiser", 0.96], ["capital", 0.86]]:
		_fresh()
		s.ram(Vector3.ZERO, row[0], 0.2)
		var got: Array = _asked()
		rates.append(got[0][1] if got.size() == 1 and got[0][0] == "evt_ram_impact" else NAN)
		_check(is_equal_approx(rates[-1], row[1]), "ram: %s rams at %.2f (%s)" % [row[0], row[1], str(got)])
	_check(rates[0] > rates[1] and rates[1] > rates[2], "ram: small, cruiser and capital ask for three falling pitches (%s)" % str(rates))
	for row in [[-0.2, 0.8], [0.0, 0.8], [0.25, 0.9], [0.5, 1.0], [1.0, 1.0]]:
		_fresh()
		s.ram(Vector3.ZERO, "cruiser", row[0])
		_check(heard.size() == 1 and is_equal_approx(float(heard[0][1].get("gain", -1.0)), row[1]) and heard[0][1].get("pos") == Vector3.ZERO,
			"ram: one that costs %.2f of the hull plays at %.1f (%s)" % [row[0], row[1], str(heard)])
	_fresh()
	s.ram(Vector3.ZERO)
	_check(heard.size() == 1 and is_equal_approx(float(heard[0][1].get("gain", -1.0)), 0.8), "ram: with nothing known it keeps the level it always had")

	var full: Dictionary = await _dip_of(func() -> void: s.ram(Vector3.ZERO, "capital", 1.0))
	_check(is_equal_approx(full.music, -6.0), "ram: a full one steps the score back 6 dB (%.1f dB)" % full.music)
	_check(is_zero_approx(full.guns), "ram: the guns do not move (%.1f dB)" % full.guns)
	_check(_held(full, 0.5), "ram: for 0.5 s (%s, played between %.3f and %.3f)" % [str(full.dips), full.t0, full.t1])
	var light: Dictionary = await _dip_of(func() -> void: s.ram(Vector3.ZERO, "small", 0.0))
	_check(is_equal_approx(light.music, -4.8) and is_zero_approx(light.guns), "ram: a scrape steps it back 4.8 dB (%.1f dB)" % light.music)
	finished.append("ram")
