extends Node
# Observe the FX clock and its actual break-up result without changing visuals.
# A late fracture worker can delay the split. Never let its boom go off early.
# Issue 771: a big death carries a bed for the length of its picture, a tail, the sub-bass under the
# core flash, a mix duck under that flash, and (capital or flagship) a short beat of near-silence.
# Issue 1238 (F5.1, F5.4): every death cue carries the dying ship's faction, so a cue with a faction variant in
# cues.json plays that faction's own sound (Chorus wet and breathing, Glasswright glass and tone) instead of steel.
# A Chorus hull's skin tears just before it ruptures, not at a fixed .4 s. Issue 1385: the bed and the sub-drop carry
# the faction too (no variants yet; a later faction sound lands in cues.json alone).
# Issue 4489: the bed carries the death's tag and outlasts its picture, so a finished big death stays in `deaths` with a
# null ship (battle.gd then sees nothing pending) until its hull rises, which stops the bed, or is retired for good.
# Issue 4746: the core flash of the four factions that burst after the split has its own blast, a flagship falls lower and
# holds its dips longer (never deeper), the score swells on a capital's core, and a destroyer gets a short tail.
var sfx: Node
var fx: Node
var deaths: Array = []
var serial := 0
var _death_beat_on := false
const CORE_DUCK_DB := -9.0
const CORE_DUCK_S := 0.6
const QUIET_DB := -26.0
const QUIET_S := 0.35
# The blast that belongs to the core flash: the ship's own small explosion, slowed. [rate, gain]
const CORE_ONSET := {"hullbreakers": [0.76, 0.80], "eclipse": [0.80, 0.80], "meridian": [0.84, 0.80], "glasswrights": [0.88, 0.70]}
const CORE_ONSET_GAP := 0.2   # a core this close behind the split is already covered by the split's own blast
const FLAG_BASS_RATE := 0.86
const FLAG_DUCK_S := 0.9
const FLAG_QUIET_S := 0.55
# Issue 5390 (Wave A Audio Polish 4B-4): overlapping big/capital/flagship deaths within STACK_WINDOW_S
# on the FX clock report their concurrent stack rank to sfx.gd for headroom limiting; single deaths pass 0.
const STACK_WINDOW_S := 1.4


func _heavy_stack_count(current: Dictionary, stage: String) -> int:
	var count := 0
	var now: float = fx.now
	for other in deaths:
		if other == current:
			continue
		var other_split := float(other.get("split", -1.0))
		if other_split < 0.0 or now - other_split > STACK_WINDOW_S:
			continue
		if not (bool(other.get("big", false)) or bool(other.get("capital", false)) or bool(other.get("flag", false))):
			continue
		if stage == "split" or bool(other.get(stage, false)):
			count += 1
	return count


func watch(id: String, pos: Vector3) -> void:
	if fx == null or not fx.ships.has(id):
		return
	var ship = fx.ships[id]
	serial += 1
	var fac := str(ship.faction)
	var d := {"ship": ship, "pos": pos, "tag": "death_run_%d" % serial, "fac": fac, "crack_at": 0.4,
		"vent": false, "crack": false, "split": -1.0, "bass": false,
		"core": -1.0, "core_delay": 0.28, "tail": false, "wreck": false,
		"duck": false, "quiet": false, "quiet_at": -1.0, "big": bool(ship.death_big), "capital": false, "cleanup": -1.0,
		"flag": ship.get("flagship") == true}   # bool() has no form for the null a ship without the field gives
	if bool(ship.get_meta("death_hulk", false)):
		sfx.play("hulk_vent", {"pos": pos, "variant": fac})
		return
	# A wing hides on contact. One pop covers all its craft, with no hull run or debris tail.
	if ship.get("death_tier") == "wing":
		sfx.play("pop", {"pos": pos, "variant": fac})
		return
	if ship.death_big:
		sfx.play("death_powerdown", {"pos": pos, "variant": fac})
		var span := 0.0
		var capital := str(ship.get("death_tier")) == "capital"
		if ship.get("flagship"):
			capital = true
		if ship.has_meta("death_timeline"):
			var tl = ship.get_meta("death_timeline")
			span = float(tl.cut) + float(tl.cool)
			d.core_delay = float(tl.core_delay)
			capital = capital or str(tl.tier) == "capital"
			if bool(ship.get_meta("death_organic", false)):
				d.crack_at = maxf(0.4, float(tl.cut) - 0.3)
				span = float(tl.cut) + 3.0   # a Chorus wreck has no hot faces to cool: the bed ends with the spill
		if span <= 0.0:
			span = 3.0 if str(ship.faction) == "chorus" else (16.0 if capital else 10.0)
		d.capital = capital
		sfx.death_bed(span, pos, fac, d.tag)
	else:
		sfx.play("death_run", {"pos": pos, "tag": d.tag, "variant": fac})
	deaths.append(d)


func _process(_delta: float) -> void:
	if not is_instance_valid(sfx):
		deaths.clear()
		_death_beat_on = false
		return
	if not is_instance_valid(fx):
		var had_deaths := not deaths.is_empty()
		if had_deaths:
			for d in deaths:
				sfx.stop_tag(d.tag)
			deaths.clear()
		if _death_beat_on or had_deaths:
			_death_beat_on = false
			sfx.death_beat(false)
		return
	# FX sets this only for class-qualified R73 deaths, and clears it on hurry.
	var want := float(fx.get("_death_slow_left")) > 0.0
	if want != _death_beat_on:
		_death_beat_on = want
		sfx.death_beat(want)
	for d in deaths.duplicate():
		var ship = d.ship
		if ship == null:
			var hull = fx.ships.get(d.hull.id)
			if hull != d.hull:
				if hull != null:
					sfx.stop_tag(d.tag)
				deaths.erase(d)
			continue
		if fx.ships.get(ship.id) != ship or not is_instance_valid(ship.root):
			sfx.stop_tag(d.tag)
			deaths.erase(d)
			continue
		var age: float = fx.now - float(ship.get_meta("death_start", fx.now))
		if ship.death_big:
			if age >= 0.25 and not d.vent:
				d.vent = true
				sfx.play("death_vent", {"pos": d.pos, "variant": d.fac})
			if age >= float(d.crack_at) and not d.crack and d.split < 0.0:
				d.crack = true
				sfx.play("death_crack", {"pos": d.pos, "variant": d.fac})
		if d.split < 0.0 and bool(ship.get_meta("death_hidden", false)):
			d.split = fx.now
			d.core = d.split + float(d.core_delay)
			d.quiet_at = d.core + 0.9
			d.cleanup = d.split + 2.6
			if not ship.death_big:
				sfx.stop_tag(d.tag)   # the run ends at the burst; a big hull's bed plays on through it
			var burst := "boom_m" if ship.get("death_tier") in ["destroyer", "cruiser"] else "boom_s"
			var split_stack := _heavy_stack_count(d, "split") if ship.death_big else 0
			var burst_opts := {"pos": d.pos, "death": true, "variant": d.fac}
			if split_stack > 0:
				burst_opts["death_stack"] = split_stack
			sfx.play("boom_l" if ship.death_big else burst, burst_opts)
			if not ship.death_big:
				sfx.play("chunk_cool", {"pos": d.pos, "delay": 0.12, "variant": d.fac})
				if ship.get("death_tier") == "destroyer":   # a frigate stays short
					# Its own gap slot and a lower rank: the wait it books must never cost a big hull's tail its start or its voice.
					sfx.play("death_tail", {"pos": d.pos, "death": true, "delay": 0.35, "gain": 0.45, "variant": d.fac, "gap_key": "destroyer", "pri": 1})
				deaths.erase(d)
		if ship.death_big and d.split >= 0.0:
			# The one capital core flash follows the actual split by .28 FX seconds.
			# Waiting for the beat to release also keeps the low end out of the dip.
			if not d.bass and fx.now >= d.core and float(fx.get("_death_slow_left")) <= 0.0:
				d.bass = true
				# Issue 4641 (B17A): Reduce flashing softens light only, so the bass and the core duck play with it on too.
				var bass_stack := _heavy_stack_count(d, "bass")
				var bass_opts := {"pos": d.pos, "death": true, "variant": d.fac, "rate": FLAG_BASS_RATE if d.flag else 1.0}
				if bass_stack > 0:
					bass_opts["death_stack"] = bass_stack
				sfx.play("bass_drop", bass_opts)
			# The rest of the mix ducks under the core flash; the death bus stays out of it.
			if not d.duck and fx.now >= d.core:
				d.duck = true
				sfx.mix_duck(CORE_DUCK_DB, FLAG_DUCK_S if d.flag else CORE_DUCK_S)
				# The flash's own blast plays on the flash, slow beat or not; the bass above still waits for the beat to end.
				# Like the bass and the dip it ignores Reduce flashing, which softens light only (B17A).
				if CORE_ONSET.has(d.fac) and float(d.core_delay) >= CORE_ONSET_GAP:
					var on: Array = CORE_ONSET[d.fac]
					var deep := 0.88 if d.flag else (0.94 if d.capital else 1.0)
					# Its own gap slot per death: in the cue's shared one, a hull whose core flashes on the same tick is late or lost.
					var core_stack := _heavy_stack_count(d, "duck")
					var onset_opts := {"pos": d.pos, "death": true, "variant": d.fac, "rate": float(on[0]) * deep, "gain": on[1], "gap_key": d.tag}
					if core_stack > 0:
						onset_opts["death_stack"] = core_stack
					sfx.play("boom_s", onset_opts)
				if d.capital:
					sfx.battle_accent.emit("capital_death")   # the score swells out of the near-silence
			if not d.tail and fx.now >= d.split + 0.35:
				d.tail = true
				var tail_stack := _heavy_stack_count(d, "tail")
				if tail_stack > 0:
					sfx.play("death_tail", {"pos": d.pos, "death": true, "variant": d.fac, "death_stack": tail_stack})
				else:
					sfx.death_tail(d.pos, d.fac)
			if not d.wreck and fx.now >= d.split + 0.7:
				d.wreck = true
				var wreck_stack := _heavy_stack_count(d, "wreck")
				var wreck_opts := {"pos": d.pos, "death": true, "variant": d.fac}
				if wreck_stack > 0:
					wreck_opts["death_stack"] = wreck_stack
				sfx.play("wreck", wreck_opts)
			if not d.quiet and d.capital and fx.now >= d.quiet_at:
				d.quiet = true
				sfx.quiet(QUIET_DB, FLAG_QUIET_S if d.flag else QUIET_S)
			if d.wreck and fx.now >= d.cleanup:
				d.hull = ship
				d.ship = null
				d.bass = true   # the result sound never waits on a finished death


func _exit_tree() -> void:
	_death_beat_on = false
	if is_instance_valid(sfx):
		sfx.death_beat(false)
