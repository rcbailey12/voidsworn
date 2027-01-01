extends SceneTree

const GUARD = preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const Mix := preload("res://audio/weapon_mix.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: cues.json and BODY_BY_FACTION keep the old stems
const ROOT_WIRING := "../contrib/opus/sound/wiring_gate3.json"
const WAVE_H_WIRING := "../contrib/opus/sound/wiring_waveh_live.json"
var failures := 0


func _init() -> void:
	GUARD.arm(self, "gate3_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	var wiring_path := ProjectSettings.globalize_path("res://").path_join(ROOT_WIRING).simplify_path()
	var plan = JSON.parse_string(FileAccess.get_file_as_string(wiring_path))
	if not plan is Dictionary or not plan.get("wires") is Array:
		printerr("FAIL: missing Gate 3 wiring plan")
		quit(1)
		return
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/clips/index.json"))
	var s := Sfx.new()
	root.add_child(s)
	var ui := Sfx.new()
	ui.only = "ui_"
	root.add_child(ui)
	await process_frame
	var heard := []
	s.cue_started.connect(func(name, opts): heard.append([name, str(opts.get("variant", ""))]))
	var staged := 0
	for row in plan["wires"]:
		var id: String = row["id"]
		if id == "ord_board_grapple":
			_check(not index.has(id) and not s.cues.has(row["cue"]), "retired grapple is not live")
			continue
		if id == "evt_asteroid_scrape":
			# Wave 4A (#4260, #4211): superseded by evt_asteroid_scrape_r3 (Issue 3125); dead Gate 3 takes pruned.
			_check(not index.has(id) and _has_layer(s.cues.get("evt_asteroid_scrape", {}), "evt_asteroid_scrape_r3"),
				"superseded evt_asteroid_scrape pruned in favor of evt_asteroid_scrape_r3")
			staged += 1
			continue
		var key: String = row.get("append", id)
		var takes: Array = index.get(key, [])
		var expected_new := int(row["takes"])
		_check(s.clips.get(key, []).size() == takes.size(), key + " loads every indexed take")
		for i in expected_new:
			_check("%s_%d.ogg" % [id, i] in takes, id + " loads approved take %d" % (i + 1))
		if row.has("hold"):
			staged += 1
			continue
		var routes := []
		if row.has("append"):
			_check(takes.size() > expected_new, id + " kept the original take(s)")
			for cue in s.cues:
				var c: Dictionary = s.cues[cue]
				if _has_layer(c, key):
					routes.append([cue, ""])
				for v in c.get("variants", {}):
					if _has_layer(c["variants"][v], key):
						routes.append([cue, v])
		else:
			for v in row.get("variants", [""]):
				routes.append([row["cue"], v])
		_check(not routes.is_empty(), id + " has a cue route")
		for route in routes:
			var cue: String = route[0]
			var variant: String = route[1]
			var c: Dictionary = s.cues.get(cue, {})
			var branch: Dictionary = c if variant == "" else c.get("variants", {}).get(variant, {})
			if key == "wep_hullbreaker_rockets_b" and cue == "torp_rocket" and variant == "corsair.htorp":
				# Issue #5333 (Pack A Slice 2): heavy Ashfall torp salvo split onto dedicated wep_hullbreaker_htorp_2c;
				# torp_rocket:corsair.torp keeps locked wep_hullbreaker_rockets_b live.
				_check(_has_layer(branch, "wep_hullbreaker_htorp_2c"), "corsair.htorp upgraded to wep_hullbreaker_htorp_2c (#5333)")
				continue
			_check(_has_layer(branch, key), id + " is on " + cue + ":" + variant)
			if cue.begins_with("ui_"):
				_check(ui.cues.has(cue) and ui.clips.has(key), cue + " loads in the UI-only player")
			if row.get("bed", false):
				s.terrain_bed(cue)
				s.terrain_bed(cue)
				var bed: AudioStreamPlayer = s._terrain_beds.get(cue)
				_check(bed != null and bed.playing and bed.bus == "ambient" and bed.stream.loop, cue + " starts a loop on the ambient bus")
				_check(s._terrain_beds.size() == 1, cue + " does not stack copies")
				s.stop_all()
				_check(s._terrain_beds.is_empty(), cue + " is retired with battle audio")
				continue
			if branch.is_empty():
				continue
			var played := {}
			var previous: AudioStream = null
			var repeated := false
			for i in 128:
				var layers := s._layers(cue, c, variant)
				var set_takes: Array = s.clips.get(key, [])
				for layer in layers:
					if layer.st in set_takes:
						played[layer.st] = true
						repeated = repeated or layer.st == previous
						previous = layer.st
			_check(played.size() == takes.size() and (takes.size() == 1 or not repeated),
				cue + ":" + variant + " uses all takes and never repeats a take back to back")
			heard.clear()
			s.play(cue, {"variant": variant, "duration": 0.3} if cue == "engine" else {"variant": variant})
			_check([cue, variant] in heard, cue + ":" + variant + " starts an actual voice")
			if cue == "engine":
				_check(s.by_cue[cue][0].players[0].stream.loop, "ship engine plays a bounded loop")
			s.stop_all()
	_check(_has_layer(s.cues["wreck"], "wreck_metal_waveh") and not _has_layer(s.cues["wreck"], "wreckSettle"),
		"the wreck uses the approved Wave H recording, not the old pack layers")
	_check(Kit.press_cue("purchase") == "ui_purchase" and Kit.press_cue("install") == "ui_module_install"
		and Kit.press_cue("relic") == "ui_relic_socket", "shared UI hook owns the new one-shot cues")
	_check(plan["wires"].size() == 80 and staged == 2, "all 80 keeper IDs are accounted for, including two design holds and the retired grapple")
	_wave_h(s, index)
	s.free()
	ui.free()
	print("GATE 3 CHECK ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _has_layer(c: Dictionary, key: String) -> bool:
	return c.get("layers", []).any(func(layer): return layer.get("s") == key)


func _wave_h(s: Sfx, index: Dictionary) -> void:
	var path := ProjectSettings.globalize_path("res://").path_join(WAVE_H_WIRING).simplify_path()
	var plan = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not plan is Dictionary or not plan.get("wires") is Array:
		_check(false, "Wave H wiring record loads")
		return
	var superseded_waveh := {
		"shield_hit_sunward_waveh": "shield_hit_sunward_w4b_t3.ogg",
		"shield_hit_glasswright_waveh": "shield_hit_glasswright_w4b_t4.ogg",
	}
	var taken := {}
	for row in plan.wires:
		var key: String = row.set
		var files: Array = index.get(key, [])
		_check(not files.is_empty() and s.clips.get(key, []).size() == files.size(), key + " loads its take set")
		var is_superseded := superseded_waveh.has(key)
		for source in row.sources:
			if is_superseded:
				# Wave 4B (#3549, #4255, #4211): misplaced Chorus-named shield hits replaced by dedicated Wave 4B picks.
				var rep := str(superseded_waveh[key])
				_check(not (source.file in files) and not FileAccess.file_exists("res://audio/clips/" + str(source.file))
					and rep in files and not taken.has(rep),
					source.file + " superseded by " + rep)
				taken[rep] = true
			else:
				_check(source.file in files and not taken.has(source.file), source.file + " is indexed exactly once in Wave H")
				taken[source.file] = true
		if row.action == "body":
			_check(Mix.body_set("hit", "", row.faction) == key, key + " belongs to its struck faction")
			continue
		var name: String = row.cue
		var c: Dictionary = s.cues.get(name, {})
		if c.is_empty():
			_check(false, name + " exists")
			continue
		var variants: Array = row.get("variants", [""])
		if row.get("also_base", false):
			variants = [""] + variants
		for v in variants:
			var branch: Dictionary = c if v == "" else c.get("variants", {}).get(v, {})
			if key == "wep_hullbreaker_rockets_b" and name == "torp_rocket" and v == "corsair.htorp":
				# Issue #5333 (Pack A Slice 2): corsair.htorp split onto wep_hullbreaker_htorp_2c; corsair.torp keeps Wave H.
				_check(_has_layer(branch, "wep_hullbreaker_htorp_2c"), "corsair.htorp upgraded to wep_hullbreaker_htorp_2c (#5333)")
				continue
			_check(_has_layer(branch, key), key + " is heard on " + name + ":" + v)
			if row.action in ["replace", "swap"]:
				_check(branch.get("synth", []).is_empty() and (v == "" or branch.get("replace", false)),
					name + ":" + v + " does not stack the replacement under old layers")
			if name == "ambient_bed" or branch.is_empty():
				continue
			var played := {}
			for i in files.size():
				for layer in s._layers(name, c, v, i):
					played[layer.st] = true
			if is_superseded:
				var rep_stream: AudioStream = Sfx._load("res://audio/clips/" + str(superseded_waveh[key]))
				_check(rep_stream != null and played.has(rep_stream), str(superseded_waveh[key]) + " resolves at the live route")
			else:
				for source in row.sources:
					var stream: AudioStream = Sfx._load("res://audio/clips/" + source.file)
					_check(stream != null and played.has(stream), source.file + " resolves at the live route")
			s.play(name, {"variant": v})
			_check(not s.by_cue.get(name, []).is_empty(), name + ":" + v + " starts")
			s.stop_all()
	_check(taken.size() == 91, "all 91 approved recordings, including the fourth re-roll and both shield reassignments")
	_check(_has_layer(s.cues.chunk_cool.variants.get(FactionIds.stem("eclipse"), {}), "chunk_cool_eclipse_waveh")
		and _has_layer(s.cues.death_powerdown.variants.get(FactionIds.stem("hullbreakers"), {}), "death_powerdown_hullbreaker_waveh"),
		"the Eclipse wreck and Hullbreaker reactor use their approved replacement sets")
	_check(not _has_layer(s.cues.shield_break, "shieldShimmer") and not _has_layer(s.cues.shield_break, "debris")
		and _has_layer(s.cues.shield_break.variants.ithar, "shd_break_prismatic"), "only the base shield break loses old layers")
	_check(not s.cues.shield.variants.has("chorus") and not s.cues.shield.variants.has("eclipse"),
		"reused shield recordings do not grant Chorus or Eclipse shield routes")
	s.ambient_start()
	s.ambient_start()
	var bed: AudioStreamPlayer = s._terrain_beds.get("ambient_bed")
	_check(bed != null and bed.playing and bed.bus == "ambient" and bed.stream.loop
		and is_zero_approx(bed.stream.loop_offset) and s._terrain_beds.size() == 1,
		"one indexed battle bed loops over its full length")
	_check(s._amb != null and s._amb.playing and s._amb.bus == "ambient"
		and not Sfx._streams.has("res://audio/synth/ambient_bed.ogg"), "the bridge stays and the old synth is not loaded")
	s.stop_all()
	_check(s._terrain_beds.is_empty() and (bed == null or bed.is_queued_for_deletion()), "stop_all retires the battle bed")
	_wave_h_engines(s)
	_wave_h_bodies(s)


func _wave_h_engines(s: Sfx) -> void:
	var pos := func() -> Vector3: return Vector3.ZERO
	for fact in ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]:
		for craft in [true, false]:
			var variant: String = ("craft." if craft else "") + FactionIds.stem(fact)
			var key: String = s.cues.engine.variants[variant].layers[0].s
			var tag := "wave_h_" + variant
			s.move_engine(tag, pos, fact, 0.34 if craft else 0.6, false, craft)
			var voices: Array = s.by_cue.get("engine", [])
			if not voices.is_empty():
				var stream: AudioStream = voices[0].players[0].stream
				_check(stream.loop and s._loop_copies.get(s.clips[key][0]) == stream, variant + " starts its own engine loop")
			else:
				_check(false, variant + " starts an engine voice")
			s.stop_tag(tag)
			_check(s.by_cue.get("engine", []).is_empty(), variant + " stops on its tag")
	s.move_engine("wave_h_jets", pos, "glasswrights", 0.34, true, true)
	_check(not s.by_cue.get("puff", []).is_empty() and s.by_cue.get("engine", []).is_empty(), "craft jets still play only a puff")
	s.stop_all()


func _wave_h_bodies(s: Sfx) -> void:
	var now := func(_delay: float, callback: Callable) -> void: callback.call()
	for row in [["chorus", "gun_spine", "tendril", "spine"], ["glasswrights", "gun_needle", "shard", "needle"],
			["eclipse", "gun_rail", "nlance", "rail"]]:
		var faction: String = row[0]
		var key := str(Mix.BODY_BY_FACTION[FactionIds.stem(faction)])
		if faction == "glasswrights":
			# Prism Lance's fire profile has a body, unlike the light Shard.
			s.lance(false, faction, Vector3.ZERO, 0.0, now, [], "pulsar")
			_check(_voice_has_set(s, "lance_choir", key), faction + " fire uses crystal rather than metal")
		else:
			s.gun("battery", false, row[3], Vector3.ZERO, 0.0, faction, row[2])
			_check(_voice_has_set(s, row[1], key), faction + " fire uses its own body rather than metal")
		s.impact("shell", faction, Vector3.ZERO, Weight.Severity.HEAVY, now, "sunward", "lance")
		_check(_voice_has_set(s, str(Sfx.HIT_BY_TARGET[faction]), key), faction + " hit uses the struck faction, not the shooter")
		s.stop_all()
	s.shield(Vector3.ZERO, false, "glasswrights", Weight.fire("lance"))
	_check(_voice_has_set(s, "shield", Mix.BODY_BY_FACTION.ithar), "Glasswright shield uses its crystal body")
	s.stop_all()


func _voice_has_set(s: Sfx, cue: String, key: String) -> bool:
	var voices: Array = s.by_cue.get(cue, [])
	if voices.is_empty():
		return false
	var streams: Array = voices[0].players.map(func(p): return p.stream)
	return streams.any(func(st): return st in s.clips.get(key, [])) and not streams.any(func(st): return st in s.clips[Mix.BODY_SET])
