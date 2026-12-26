extends SceneTree
## Issue 4746 (Burn-7 Q1 slice 2): the core flash of a big death has its own blast, through the real sound node and the real
## death observer. The effect clock is stepped by hand and each sound is noted when it is asked for, so a busy PC moves nothing.
##   ONSET     Hullbreakers, Eclipse, Meridian and Glasswrights: one small blast of their own on the core, never before it.
##   COVERED   Sunward, Chorus and a hull that ruptures play none: their core sits on the split's own blast.
##   TOGETHER  hulls whose cores flash on one tick are all heard on that tick: this part listens for the mixer's real starts.
##   HOLDS     a flagship holds the core dip and the near-silence longer and drops lower; the depths never change.
##   ACCENT    the score swells once per capital, on the core, and never for a smaller hull.
##   FLASHING  B17A: Reduce flashing changes nothing that is heard.
##   MUTED     B14A: with the death bus silent the score and the guns stay where they are.
##   TAIL      a destroyer gets one quiet tail of its own, never at the cost of a big hull's; a frigate stays short.
##   BATTLE    the real battle, effects and observer together lift the score once per capital: on the core of a staged death, at
##             the start of one with no core (a burnt-out hulk, no effects), and never both.
## Run: godot --headless --path godot --script res://audio/test/death_core_b7_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const FXDeath := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const Rig := preload("res://render/camera_rig.gd")
const Hud := preload("res://ui/battle/hud.gd")
const API := preload("res://rules/battle_api.gd")

const DT := 1.0 / 60.0
const SECTIONS := ["ONSET", "COVERED", "TOGETHER", "HOLDS", "ACCENT", "FLASHING", "MUTED", "TAIL", "BATTLE"]
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
# The approved figures (BURN7-LOCK-1, Q1), written out here so that a changed constant fails: [rate, gain, the faction's own clip]
const ONSET := {"hullbreakers": [0.76, 0.80, "boom_s_hullbreaker_waveh"], "eclipse": [0.80, 0.80, "boom_s_eclipse_waveh"],
	"meridian": [0.84, 0.80, "boom_s_directorate_waveh"], "glasswrights": [0.88, 0.70, "boom_s_ithar_j1"]}
const TAIL_CLIP := {"sunward": "death_tail_sunward_waveh", "hullbreakers": "death_tail_hullbreaker_waveh", "glasswrights": "death_tail_ithar_j1",
	"eclipse": "death_tail_eclipse_waveh", "chorus": "death_tail_chorus_j1", "meridian": "death_tail_directorate_waveh"}
# What dies: [class tier, flagship, onset rate share, bass rate, core dip seconds, near-silence seconds (0 = none)]
const KINDS := {"cruiser": ["cruiser", false, 1.0, 1.0, 0.6, 0.0], "capital": ["capital", false, 0.94, 1.0, 0.6, 0.35],
	"flagship": ["capital", true, 0.88, 0.86, 0.9, 0.55], "cruiser flagship": ["cruiser", true, 0.88, 0.86, 0.9, 0.55]}
const CORE_DB := -9.0
const QUIET_DB := -26.0
const FRAME_MS := 16.0   # voices that belong together start inside one frame; the cue's own gap parts them by about 50 ms or more


class FakeShip extends RefCounted:
	var id := "dead"
	var root := Node3D.new()
	var death_big := true
	var faction := ""
	var death_tier := ""
	var flagship := false


class FakeFX extends Node:
	var now := 0.0
	var ships := {}
	var _death_slow_left := 0.0
	var reduce_flashing := false


# The real sound node, noting what it is asked for on the effect clock.
class Ear extends "res://audio/sfx.gd":
	var fx: FakeFX
	var asked: Array = []   # {cue, o, t}
	var dips: Array = []    # {kind, db, least, most, t}: how deep, and the bounds of how long the mixer will hold it

	func play(cue: String, o := {}) -> void:
		asked.append({"cue": cue, "o": o, "t": fx.now if fx != null else -1.0})
		super(cue, o)

	func mix_duck(db: float, seconds: float, bus := "death") -> void:
		var from := _now()
		super(db, seconds, bus)
		if db < 0.0:
			_note("duck", from)

	func quiet(db: float, seconds: float) -> void:
		var from := _now()
		super(db, seconds)
		_note("quiet", from)

	func _note(kind: String, from: float) -> void:
		var list: Array = _dips.get(kind, [])
		if not list.is_empty():
			dips.append({"kind": kind, "db": float(list[-1][0]), "least": float(list[-1][1]) - _now(), "most": float(list[-1][1]) - from, "t": fx.now})


# The score, noting each lift on the effect clock.
class Score extends Node:
	var stage: Node
	var lifts: Array = []

	func accent(kind: String) -> void:
		lifts.append([kind, stage.gfx.now if stage.gfx != null else -1.0])


# The real battle, with no picture of its own. _stage() wires it and the check steps its clocks.
class Stage extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)
		cine = "off"

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass


var fails := 0
var finished: Array = []
var accents: Array = []   # [kind, effect clock]
var s: Ear


func _init() -> void:
	GUARD.arm(self, "death_core_b7_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _run() -> void:
	s = Ear.new()
	root.add_child(s)
	await process_frame
	s.battle_accent.connect(func(kind: String) -> void: accents.append([kind, s.fx.now if s.fx != null else -1.0]))
	await _onset()
	await _covered()
	await _together()
	await _holds()
	await _accent()
	await _flashing()
	await _muted()
	await _tail()
	await _battle()
	_check(finished == SECTIONS, "all nine parts ran to their end (%s)" % ", ".join(finished))
	# let the fading voices end and the audio server release them before shutdown
	s.stop_all()
	await _wait(Sfx.STEAL_FADE_S + 0.2)
	s.free()
	await _wait(0.2)
	print("DEATH CORE B7 CHECK ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)


func _wait(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	await process_frame


# One whole big death, stepped at 60 frames a second. Options: slow (seconds of slow beat after the split), late (seconds the
# fracture is late), wet (a metal hull that ruptures), delay (this core delay instead of the class's), reduce (Reduce flashing).
# Returns {split, core, asked, dips, accents, onset (the boom_s voice's bus and clip names)}, all times on the effect clock.
func _death(fac: String, kind: String, o := {}) -> Dictionary:
	s.stop_all()
	s.asked.clear()
	s.dips.clear()
	accents.clear()
	var fx := FakeFX.new()
	fx.reduce_flashing = bool(o.get("reduce", false))
	root.add_child(fx)
	s.fx = fx
	var d := DeathAudio.new()
	d.sfx = s
	d.fx = fx
	d.set_process(false)
	root.add_child(d)
	var ship := FakeShip.new()
	ship.faction = fac
	ship.death_tier = KINDS[kind][0]
	ship.flagship = KINDS[kind][1]
	fx.ships[ship.id] = ship
	root.add_child(ship.root)
	# the timeline as fx_death.gd builds it: a Chorus hull ruptures, and so does a metal one dissolved from inside; the Sunward
	# core fires on the split
	var wet: bool = fac == "chorus" or bool(o.get("wet", false))
	var tl = FXDeath.DeathTimeline.new(true, 2 if ship.death_tier == "capital" else 1, ship.death_tier, "rupture" if wet else "blast", wet, fac == "sunward" and not wet)
	if o.has("delay"):
		tl.core_delay = float(o.delay)
	ship.set_meta("death_timeline", tl)
	ship.set_meta("death_organic", wet)
	ship.set_meta("death_start", 0.0)
	d.watch(ship.id, Vector3.ZERO)
	var out := {"split": -1.0, "core": -1.0, "onset": {}}
	var splits_at: float = float(tl.cut) + float(o.get("late", 0.0))
	var frame := 0
	while out.split < 0.0 or fx.now < out.split + 3.0:
		frame += 1
		fx.now = frame * DT
		if out.split < 0.0 and fx.now >= splits_at:
			ship.set_meta("death_hidden", true)
			out.split = fx.now
			out.core = fx.now + float(tl.core_delay)
		fx._death_slow_left = maxf(0.0, out.split + float(o.get("slow", 0.0)) - fx.now) if out.split >= 0.0 else 0.0
		d._process(DT)
		if out.onset.is_empty():
			out.onset = _voice("boom_s")
	out["asked"] = s.asked.duplicate()
	out["dips"] = s.dips.duplicate()
	out["accents"] = accents.duplicate()
	d.free()
	s.fx = null
	fx.free()
	ship.root.free()
	await process_frame
	return out


# The newest voice of a cue: the buses its players feed and the clip sets they came from.
func _voice(cue: String) -> Dictionary:
	var list: Array = s.by_cue.get(cue, [])
	if list.is_empty():
		return {}
	var buses: Array = []
	var from: Array = []
	for p in list[-1].players:
		buses.append(str(p.bus))
		for key in s.clips:
			if (s.clips[key] as Array).has(p.stream) and not from.has(key):
				from.append(key)
	return {"buses": buses, "clips": from}


func _cue(run: Dictionary, cue: String) -> Array:
	return run.asked.filter(func(row: Dictionary) -> bool: return row.cue == cue)


# On the core means: on the first frame that reaches it, never before.
func _on_core(run: Dictionary, t: float) -> bool:
	return t >= run.core and t < run.core + DT + 0.0001


func _onset() -> void:
	for fac: String in ONSET:
		var want: Array = ONSET[fac]
		for kind: String in KINDS:
			var run: Dictionary = await _death(fac, kind, {"slow": 0.5})
			var on := _cue(run, "boom_s")
			var tag := "ONSET: %s %s" % [fac, kind]
			_check(on.size() == 1 and _on_core(run, on[0].t) and run.core - run.split > 0.2,
				"%s plays one core blast on the core, not on the split (split %.3f, core %.3f, played %s)" % [tag, run.split, run.core, str(on.map(func(r): return snappedf(r.t, 0.001)))])
			if on.is_empty():
				continue
			var o: Dictionary = on[0].o
			var rate := float(want[0]) * float(KINDS[kind][2])
			_check(is_equal_approx(float(o.get("rate", 1.0)), rate) and is_equal_approx(float(o.get("gain", 1.0)), float(want[1])),
				"%s asks for rate %.3f and gain %.2f (%.3f, %.2f)" % [tag, rate, want[1], o.get("rate", 1.0), o.get("gain", 1.0)])
			_check(run.onset.get("clips", []) == [want[2]] and run.onset.get("buses", []) == ["death"],
				"%s sounds its own clip on the death bus (%s)" % [tag, str(run.onset)])
			var bass := _cue(run, "bass_drop")
			_check(bass.size() == 1 and bass[0].t >= run.split + 0.5 and bass[0].t < run.split + 0.5 + DT * 1.5,
				"%s: the bass still waits for the slow beat to end (%s)" % [tag, str(bass.map(func(r): return snappedf(r.t, 0.001)))])
	# a fracture that is late takes the blast with it
	var late: Dictionary = await _death("eclipse", "cruiser", {"late": 0.7})
	var on := _cue(late, "boom_s")
	_check(on.size() == 1 and _on_core(late, on[0].t), "ONSET: a late split moves the core blast with it (core %.3f)" % late.core)
	finished.append("ONSET")


func _covered() -> void:
	var rows: Array = []
	for kind: String in KINDS:
		rows.append_array([["sunward", kind, {}], ["chorus", kind, {}]])
	rows.append_array([["meridian", "cruiser", {"wet": true}], ["glasswrights", "capital", {"wet": true}], ["eclipse", "cruiser", {"delay": 0.19}]])
	for row in rows:
		var run: Dictionary = await _death(row[0], row[1], row[2])
		var gap: float = run.core - run.split
		_check(_cue(run, "boom_s").is_empty() and _cue(run, "boom_l").size() == 1 and _cue(run, "bass_drop").size() == 1 and gap < 0.2,
			"COVERED: %s %s, core %.2f s behind the split, plays its break and its bass and no second blast" % [row[0], row[1], gap])
	var edge: Dictionary = await _death("eclipse", "cruiser", {"delay": 0.2})
	_check(_cue(edge, "boom_s").size() == 1, "COVERED: a core exactly 0.2 s behind the split has its own blast")
	finished.append("COVERED")


# Hulls that die before one observer and one mixer, which is never cleared between them. Every big one splits on the same tick;
# a "small" one breaks on the tick of their cores. Listens for what the mixer starts, on both clocks, and goes on listening long
# enough to hear a start that was put off. Returns {core, starts (one row per boom_s voice), clips (of the voices on the core)}.
func _flash_together(hulls: Array) -> Dictionary:
	s.stop_all()
	var fx := FakeFX.new()
	root.add_child(fx)
	s.fx = fx
	var d := DeathAudio.new()
	d.sfx = s
	d.fx = fx
	d.set_process(false)
	root.add_child(d)
	var ships: Array = []
	var out := {"core": 0.0, "starts": [], "clips": []}
	var splits_at := 0.0
	for i in hulls.size():
		var ship := FakeShip.new()
		ship.id = "hull %d" % i
		ship.faction = hulls[i][0]
		ship.death_big = hulls[i][1] != "small"
		ship.death_tier = KINDS[hulls[i][1]][0] if ship.death_big else "small"
		ship.flagship = ship.death_big and KINDS[hulls[i][1]][1]
		ship.set_meta("death_start", 0.0)
		if ship.death_big:
			var tl = FXDeath.DeathTimeline.new(true, 2 if ship.death_tier == "capital" else 1, ship.death_tier, "blast", false, false)
			ship.set_meta("death_timeline", tl)
			splits_at = maxf(splits_at, float(tl.cut))
			out.core = maxf(out.core, float(tl.core_delay))
		ships.append(ship)
		fx.ships[ship.id] = ship
		root.add_child(ship.root)
		d.watch(ship.id, Vector3(i, 0, 0))   # its place tells its voice from the others
	var note := func(cue: String, o: Dictionary) -> void:
		if cue == "boom_s":
			out.starts.append({"hull": int(o.pos.x), "t": fx.now, "ms": Time.get_ticks_usec() / 1000.0})
	s.cue_started.connect(note)
	fx.now = splits_at
	out.core += splits_at
	for ship: FakeShip in ships:
		if ship.death_big:
			ship.set_meta("death_hidden", true)
	d._process(DT)
	fx.now = out.core
	for ship: FakeShip in ships:
		ship.set_meta("death_hidden", true)
	d._process(DT)
	for v in s.by_cue.get("boom_s", []):
		for p in v.players:
			for key in s.clips:
				if (s.clips[key] as Array).has(p.stream):
					out.clips.append(key)
	var until := Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < until:
		await process_frame
		fx.now += DT
		d._process(DT)
	s.cue_started.disconnect(note)
	d.free()
	s.fx = null
	fx.free()
	for ship: FakeShip in ships:
		ship.root.free()
	return out


func _together() -> void:
	# [what, the hulls in the order they were hit, the clips that must sound]
	var rows := [["an Eclipse capital and a Meridian cruiser", [["eclipse", "capital"], ["meridian", "cruiser"]], [ONSET.eclipse[2], ONSET.meridian[2]]],
		["two Eclipse cruisers", [["eclipse", "cruiser"], ["eclipse", "cruiser"]], [ONSET.eclipse[2], ONSET.eclipse[2]]],
		["three big hulls", [["hullbreakers", "flagship"], ["glasswrights", "cruiser"], ["meridian", "capital"]], [ONSET.hullbreakers[2], ONSET.glasswrights[2], ONSET.meridian[2]]],
		["a frigate's burst and a Meridian cruiser's core", [["sunward", "small"], ["meridian", "cruiser"]], ["boom_s_sunward_waveh", ONSET.meridian[2]]]]
	for row in rows:
		var run := {}
		var apart := INF
		# A stalled PC can part two starts that belong together, so the closest of three tries counts. The cue's gap parts them every time.
		for attempt in 3:
			run = await _flash_together(row[1])
			var at: Array = run.starts.map(func(r: Dictionary) -> float: return r.ms)
			apart = minf(apart, at.max() - at.min() if at.size() == row[1].size() else INF)
			if apart < FRAME_MS:
				break
		var hulls: Array = run.starts.map(func(r: Dictionary) -> int: return r.hull)
		var got := "core %.3f, started %s" % [run.core, str(run.starts.map(func(r: Dictionary) -> String: return "hull %d at %.3f" % [r.hull, r.t]))]
		_check(hulls.size() == row[1].size() and range(row[1].size()).all(func(i: int) -> bool: return hulls.count(i) == 1) and run.starts.all(func(r: Dictionary) -> bool: return _on_core(run, r.t)),
			"TOGETHER: %s are each heard once, on the core (%s)" % [row[0], got])
		_check(apart < FRAME_MS, "TOGETHER: %s start inside one frame of real time (%.2f ms apart)" % [row[0], apart])
		run.clips.sort()
		var want: Array = row[2].duplicate()
		want.sort()
		_check(run.clips == want, "TOGETHER: %s each sound their own clip at that moment (%s)" % [row[0], str(run.clips)])
	# The slot is the death's own, not a free pass: the same death asking again at once still waits out the cue's gap.
	var one: Dictionary = await _death("eclipse", "cruiser")
	var asks := _cue(one, "boom_s")
	_check(asks.size() == 1, "TOGETHER: one death asks for one core blast (%d)" % asks.size())
	if not asks.is_empty():
		s.stop_all()
		s.play("boom_s", asks[0].o)
		var first: bool = s._last_play_admitted
		s.play("boom_s", asks[0].o)
		_check(first and not s._last_play_admitted and s.by_cue["boom_s"].size() == 1, "TOGETHER: a second blast from the same death does not start on top of the first")
	finished.append("TOGETHER")


func _dip(run: Dictionary, kind: String) -> Array:
	return run.dips.filter(func(row: Dictionary) -> bool: return row.kind == kind)


func _lasts(dip: Dictionary, seconds: float) -> bool:
	return dip.least <= seconds + 0.0001 and dip.most >= seconds - 0.0001


func _holds() -> void:
	for fac: String in ["meridian", "sunward"]:
		for kind: String in KINDS:
			var want: Array = KINDS[kind]
			var run: Dictionary = await _death(fac, kind)
			var tag := "HOLDS: %s %s" % [fac, kind]
			var core := _dip(run, "duck")
			_check(core.size() == 1 and _on_core(run, core[0].t) and is_equal_approx(core[0].db, CORE_DB) and _lasts(core[0], want[4]),
				"%s dips the mix by 9 dB for %.2f s on the core (%s)" % [tag, want[4], str(core)])
			var hush := _dip(run, "quiet")
			if float(want[5]) > 0.0:
				_check(hush.size() == 1 and is_equal_approx(hush[0].db, QUIET_DB) and _lasts(hush[0], want[5]) and hush[0].t >= run.core + 0.9 and hush[0].t < run.core + 0.9 + DT * 1.5,
					"%s holds 26 dB of near-silence for %.2f s, 0.9 s after the core (%s)" % [tag, want[5], str(hush)])
			else:
				_check(hush.is_empty(), "%s has no near-silence" % tag)
			var bass := _cue(run, "bass_drop")
			_check(bass.size() == 1 and _on_core(run, bass[0].t) and is_equal_approx(float(bass[0].o.get("rate", 1.0)), want[3]),
				"%s drops its bass on the core at rate %.2f (%s)" % [tag, want[3], str(bass.map(func(r): return r.o.get("rate", 1.0)))])
	finished.append("HOLDS")


func _accent() -> void:
	for fac: String in FACTIONS:
		for kind: String in KINDS:
			var run: Dictionary = await _death(fac, kind)
			var got: Array = run.accents
			if kind == "cruiser":
				_check(got.is_empty(), "ACCENT: a %s cruiser leaves the score alone (%s)" % [fac, str(got)])
			else:
				_check(got.size() == 1 and got[0][0] == "capital_death" and _on_core(run, got[0][1]),
					"ACCENT: a %s %s lifts the score once, on the core (core %.3f, %s)" % [fac, kind, run.core, str(got)])
	finished.append("ACCENT")


# Everything a death asks for, with its time, rate, gain and bus choice, and each dip's depth.
func _heard(run: Dictionary) -> Array:
	return [run.asked.map(func(r): return [r.cue, r.t, r.o.get("rate", 1.0), r.o.get("gain", 1.0), r.o.get("death", false), r.o.get("variant", "")]),
		run.dips.map(func(r): return [r.kind, r.db, r.t]), run.accents]


func _flashing() -> void:
	for fac: String in FACTIONS:
		for kind: String in ["cruiser", "flagship"]:
			var plain: Dictionary = await _death(fac, kind, {"slow": 0.5})
			var soft: Dictionary = await _death(fac, kind, {"slow": 0.5, "reduce": true})
			_check(_heard(plain) == _heard(soft) and _cue(soft, "boom_s").size() == (1 if ONSET.has(fac) else 0) and _cue(soft, "bass_drop").size() == 1 and _dip(soft, "duck").size() == 1,
				"FLASHING: a %s %s sounds the same with Reduce flashing on, blast, bass and dip (%s)" % [fac, kind, str(soft.asked.map(func(r): return r.cue))])
	finished.append("FLASHING")


func _db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


# The furthest the score or the guns (from this level) move in the next moment.
func _lowest(guns: float) -> float:
	var low := 0.0
	var until := Time.get_ticks_msec() + 80
	while Time.get_ticks_msec() < until:
		await process_frame
		low = minf(low, minf(_db("music_duck"), _db("battle_sfx") - guns))
	return low


func _muted() -> void:
	var death := AudioServer.get_bus_index("death")
	var quiet_ways := {
		"the death bus muted": func(v: bool) -> void: AudioServer.set_bus_mute(death, v),
		"Effects at 0": func(v: bool) -> void: s.set_effects_volume(0.0 if v else 1.0),
		"Sound off": func(v: bool) -> void: s.set_on(not v),
	}
	for fac: String in ONSET:
		for way: String in quiet_ways:
			s.stop_all()
			quiet_ways[way].call(true)
			await process_frame
			var guns := _db("battle_sfx")
			var run: Dictionary = await _death(fac, "flagship")
			# the dips asked for in the death are still running here, if any was let through
			var let_in: Array = ["duck", "music", "quiet"].filter(func(k: String) -> bool: return not (Sfx._dips.get(k, []) as Array).is_empty())
			var low := await _lowest(guns)
			quiet_ways[way].call(false)
			_check(_cue(run, "boom_s").size() == 1 and let_in.is_empty() and is_zero_approx(low),
				"MUTED: with %s a %s flagship moves neither the score nor the guns (%.1f dB, dips %s)" % [way, fac, low, str(let_in)])
			_check(run.accents.size() == 1, "MUTED: with %s the score still hears a %s flagship die" % [way, fac])
	await process_frame
	var level := _db("battle_sfx")
	var loud: Dictionary = await _death("meridian", "flagship")
	var deep := await _lowest(level)
	_check(_dip(loud, "duck").size() == 1 and deep < -5.0, "MUTED: with the sound back on the same death dips the score again (%.1f dB)" % deep)
	finished.append("MUTED")


# A small hull's break. Its tail waits on a real timer, so the check reads the wait that was asked for and then listens for it.
func _small(fac: String, tier: String) -> Dictionary:
	s.stop_all()
	s.asked.clear()
	accents.clear()
	var fx := FakeFX.new()
	root.add_child(fx)
	s.fx = fx
	var d := DeathAudio.new()
	d.sfx = s
	d.fx = fx
	d.set_process(false)
	root.add_child(d)
	var ship := FakeShip.new()
	ship.faction = fac
	ship.death_big = false
	ship.death_tier = tier
	fx.ships[ship.id] = ship
	root.add_child(ship.root)
	ship.set_meta("death_start", 0.0)
	d.watch(ship.id, Vector3.ZERO)
	fx.now = 1.0
	d._process(DT)
	var early := _cue({"asked": s.asked}, "death_tail").size()
	ship.set_meta("death_hidden", true)
	d._process(DT)
	fx.now = 2.0
	d._process(DT)
	var out := {"asked": s.asked.duplicate(), "early": early, "tail": {}, "accents": accents.duplicate(), "at_once": not _voice("death_tail").is_empty()}
	var until := Time.get_ticks_msec() + 3000
	while tier == "destroyer" and out.tail.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
		out.tail = _voice("death_tail")
	d.free()
	s.fx = null
	fx.free()
	ship.root.free()
	return out


func _tail() -> void:
	for fac: String in FACTIONS:
		var run: Dictionary = await _small(fac, "destroyer")
		var names: Array = run.asked.map(func(r): return r.cue)
		var tail := _cue(run, "death_tail")
		_check(names == ["death_run", "boom_m", "chunk_cool", "death_tail"] and run.early == 0 and run.accents.is_empty(), "TAIL: a %s destroyer runs, breaks, cools and gets one tail (%s)" % [fac, str(names)])
		if tail.is_empty():
			continue
		var o: Dictionary = tail[0].o
		_check(is_equal_approx(float(o.get("delay", 0.0)), 0.35) and is_equal_approx(float(o.get("gain", 1.0)), 0.45) and not run.at_once,
			"TAIL: the %s destroyer's tail waits 0.35 s after the break at gain 0.45 (%s, %s)" % [fac, o.get("delay", 0.0), o.get("gain", 1.0)])
		_check(bool(o.get("death", false)) and run.tail.get("clips", []) == [TAIL_CLIP[fac]] and run.tail.get("buses", []) == ["death"],
			"TAIL: the %s destroyer's tail is its own clip on the death bus (%s)" % [fac, str(run.tail)])
		run = await _small(fac, "small")
		names = run.asked.map(func(r): return r.cue)
		_check(names == ["death_run", "boom_s", "chunk_cool"] and is_equal_approx(float(run.asked[1].o.get("rate", 1.0)), 1.0) and run.accents.is_empty(),
			"TAIL: a %s frigate stays short, with its burst at its own pitch (%s)" % [fac, str(names)])
	# The destroyer's tail is booked 0.35 s ahead. A big hull whose own tail falls due inside that wait still gets it at once.
	var small: Dictionary = await _small("meridian", "destroyer")
	var asks := _cue(small, "death_tail")
	if not asks.is_empty():
		var o: Dictionary = asks[0].o
		s.stop_all()
		s.play("death_tail", o)
		s.death_tail(Vector3.ZERO, "eclipse")
		_check(_voice("death_tail").get("clips", []) == [TAIL_CLIP["eclipse"]], "TAIL: a big hull's tail starts on time beside a destroyer's waiting one (%s)" % str(_voice("death_tail")))
		s.stop_all()
		for fac: String in ["eclipse", "chorus"]:
			s.death_tail(Vector3.ZERO, fac)
			s.last.clear()   # both voices of the cue, without waiting out its gap
		var held: Array = s.by_cue["death_tail"].duplicate()
		var due := o.duplicate()
		due.erase("delay")
		s.play("death_tail", due)
		_check(held.size() == 2 and s.by_cue["death_tail"] == held, "TAIL: a destroyer's tail takes no voice from two big hulls' tails")
	finished.append("TAIL")


# The battle's death parts, wired as its _ready wires them: real effects, sound node (silent) and observer, and a noted score.
# Built out here because inside Stage these names would mean the battle's own.
func _stage() -> Stage:
	var b := Stage.new()
	b.V = {"round": 1, "units": []}
	var api := API.new()
	_check(api.load_rules() == "", "BATTLE: the rules load, for the battle's own pace table")
	b.PACE = api.R.TB.PACE
	root.add_child(b)
	b.cam = Rig.new()
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.sfx.silent = true
	b.sfx.battle_accent.connect(b._music_accent)
	b.death_audio = DeathAudio.new()
	b.death_audio.sfx = b.sfx
	var score := Score.new()
	score.stage = b
	b.music = score
	b.gfx = FX.new()
	b.gfx.manual = true
	for part: Node in [b.cam, b.hud, b.sfx, b.death_audio, score, b.gfx]:
		b.add_child(part)
	b.cam.set_process(false)
	b.death_audio.set_process(false)
	b.gfx.setup({"quality": "low"})
	return b


# One ship dies in the real battle. Options: flag (it is a flagship), ghost (the effects never knew it), no_fx (no effects at all).
# Returns {start (lifts on the killing frame), lifts, split, core (-1 with no core), hulk}.
func _killed(b: Stage, fac: String, cls: String, cause: String, o := {}) -> Dictionary:
	var id := "%s %s %s %s" % [fac, cls, cause, "".join(o.keys())]
	var flag := bool(o.get("flag", false))
	var sv := SV.new()
	b.add_child(sv)
	sv.set_process(false)
	sv.L = 12.0
	sv._ring()
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 3, 4)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mesh.mesh = box
	mesh.material_override = StandardMaterial3D.new()
	sv.hull.add_child(mesh)
	sv.meshes = [mesh]
	sv._remember_live_hull()
	b.views[id] = sv
	b.VU[id] = {"id": id, "name": id, "side": "enemy", "fac": fac, "cls": cls, "size": 1.0, "squadron": false,
		"flagship": flag, "hp": 10.0, "maxHp": 100.0, "dead": false}
	var fx: Node = b.gfx
	var s = null
	if o.has("no_fx"):
		b.gfx = null
	elif not o.has("ghost"):
		fx.add_ship(id, sv, {"faction": fac, "cls": cls, "size": 1.0, "flagship": flag, "meshes": [mesh]})
		s = fx.ship(id)
		# the wreck's cut comes back from its worker before the kill, as it does in play
		FXDeath.precompute(fx, s)
		var limit := Time.get_ticks_msec() + 30000
		while not FXDeath.finish_precompute(fx, s) and Time.get_ticks_msec() < limit:
			await process_frame
	b.music.lifts.clear()
	var born: float = fx.now
	b._start_death({"unit": id, "cause": cause}, {}, true)
	var out := {"start": b.music.lifts.duplicate(true), "split": -1.0, "core": -1.0, "hulk": s != null and bool(s.get_meta("death_hulk", false))}
	b.gfx = fx
	var tl = s.get_meta("death_timeline") if s != null and s.has_meta("death_timeline") else null   # none on a hulk
	var staged: bool = tl != null
	while fx.now < (out.core + 0.5 if out.core >= 0.0 else born + (8.0 if staged else 3.0)):
		fx.step(DT)
		if staged and out.split < 0.0 and s.has_meta("death_hidden"):
			out.split = fx.now
			out.core = fx.now + float(tl.core_delay)
		b.death_audio._process(DT)
		await process_frame
	out["lifts"] = b.music.lifts.duplicate(true)
	b.death_audio.deaths.clear()
	return out


func _battle() -> void:
	# The core's lift reaches the score by this one line of the battle's own _ready.
	_check((Stage as GDScript).get_base_script().source_code.contains("sfx.battle_accent.connect(_music_accent)"), "BATTLE: the battle wires the sound node's lifts to the score")
	var b := _stage()
	await process_frame
	# [faction, class, cause, options, where the one lift lands: "core", "start" or "" for none]
	var rows := [["eclipse", "Battleship", "blast", {}, "core"], ["meridian", "Cruiser", "cut", {"flag": true}, "core"],
		["sunward", "Battleship", "big", {}, "core"], ["chorus", "Battleship", "blast", {}, "core"],
		["eclipse", "Battleship", "dark", {}, "start"], ["hullbreakers", "Battleship", "hulk", {}, "start"], ["glasswrights", "Cruiser", "dark", {"flag": true}, "start"],
		["chorus", "Battleship", "dark", {}, "core"],   # a Chorus hull that burns out ruptures all the same
		["meridian", "Cruiser", "blast", {}, ""], ["meridian", "Cruiser", "dark", {}, ""],
		["eclipse", "Battleship", "blast", {"no_fx": true}, "start"], ["eclipse", "Battleship", "dark", {"no_fx": true}, "start"],
		["eclipse", "Battleship", "blast", {"flag": true, "ghost": true}, "start"]]
	for row in rows:
		var run: Dictionary = await _killed(b, row[0], row[1], row[2], row[3])
		var tag := "BATTLE: %s %s (%s%s)" % [row[0], row[1], row[2], "".join(row[3].keys().map(func(k): return ", " + k))]
		var got: String = "score %s, core %.3f" % [str(run.lifts), run.core]
		var lift: bool = run.lifts.size() == 1 and run.lifts[0][0] == "capital_death"
		if row[4] == "core":
			_check(lift and run.start.is_empty() and not run.hulk and run.core >= 0.0 and _on_core(run, run.lifts[0][1]), "%s lifts the score once, on its core and not at its start (%s)" % [tag, got])
		elif row[4] == "start":
			_check(lift and run.start == run.lifts and run.core < 0.0, "%s has no core, so it lifts the score once, at its start (%s)" % [tag, got])
		else:
			_check(run.lifts.is_empty(), "%s leaves the score alone (%s)" % [tag, got])
	b._gen += 1
	b.free()
	await process_frame
	finished.append("BATTLE")
