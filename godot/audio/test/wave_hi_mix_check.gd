extends SceneTree

# Issue 3549: headless verification of Wave H/I (Sound J1), Issue 3125, 6-faction engine loops,
# weapon body families, #2485 music stems, #3115 stings, and bus priority / ducking under fire.
# Complements gate3_check.gd without duplicating or weakening its Gate 3 / Wave H walk.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Music := preload("res://music/music_player.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")
const FactionIds := preload("res://rules/faction_ids.gd")

const WAVE_H_LIVE := "../contrib/opus/sound/wiring_waveh_live.json"
const WAVE_H_1201 := "../contrib/opus/sound/waveh_picks_ryan_1201.json"
const WAVE_H_1202 := "../contrib/opus/sound/waveh_picks_ryan_1202.json"
const WAVE_I_WIRING := "../contrib/opus/sound/wiring_wavei.json"
const KEEPERS_J1 := "../contrib/opus/sound/keepers_j1.json"
const KEEPERS_3125 := "../contrib/opus/sound/keepers_3125_r3.json"

const FACTIONS := ["voidsworn", "hegemony", "corsair", "ithar", "chorus", "deathless"]
const BODY_SETS := {
	"voidsworn": WeaponMix.BODY_SET,
	"hegemony": WeaponMix.BODY_SET,
	"corsair": WeaponMix.BODY_SET,
	"chorus": "weapon_body_organic_waveh",
	"ithar": "weapon_body_crystal_waveh",
	"deathless": "weapon_body_obsidian_waveh",
}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "wave_hi_mix_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _repo_path(rel: String) -> String:
	return ProjectSettings.globalize_path("res://").path_join(rel).simplify_path()


func _has_layer(branch: Dictionary, key: String) -> bool:
	for layer in branch.get("layers", []):
		if layer is Dictionary and str(layer.get("s", "")) == key:
			return true
	return false


# Issue 4153: a dip slides in. Wait on the sound clock's own time: a timer's first step also counts the slow frame before it.
func _settle(seconds := 0.1) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	await process_frame


func _run() -> void:
	# Mirror main.gd startup order: Music enters the tree and sets volume before Sfx builds music_duck.
	var m := Music.new()
	root.add_child(m)
	m.set_volume(0.7)
	m.set_master(0.8)
	m.set_on(true)
	var pre_music_db := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music"))

	var s := Sfx.new()
	root.add_child(s)
	await process_frame

	var index: Dictionary = _read_json("res://audio/clips/index.json")
	_check(not index.is_empty(), "clips/index.json parses")

	_check_decoded_takes(s, index)
	_check_late_beds(s, index)
	_check_late_replace_variants(s, index)
	_check_wave_h_baseline(s, index)
	_check_disk_staged_coverage(s, index)
	_check_wave_i_and_3125(s, index)
	_check_order_and_ui_takes(s)
	_check_take_gain_coverage(s)
	_check_dsp_punch_invariants(s)
	await _check_wave4a_parity_and_prune(s, index)
	_check_wave4b_picks(s, index)
	_check_prism_lance_4399(s, index)
	await _check_engines_and_bodies(s, index)
	_check_music_2485_and_bus(m, pre_music_db)
	await _check_bus_priority_and_ducking(s, m)
	await process_frame
	await create_timer(Sfx.ENGINE_RELEASE_S + 0.08).timeout
	_check(s.get_children().all(func(p): return not p is AudioStreamPlayer3D),
		"battle stop frees every engine and one-shot player after the fade")
	await _check_live_mix(s, m)

	s.stop_all()
	s.ambient_stop()
	m.release()
	await create_timer(0.15).timeout
	s.free()
	m.free()
	await process_frame
	print("WAVE HI MIX CHECK ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _peak(samples: PackedVector2Array) -> float:
	var peak := 0.0
	for frame in samples:
		if not frame.is_finite():
			return INF
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	return peak


func _check_signal(st: AudioStream, label: String) -> void:
	# A valid Ogg header and duration do not guarantee audible samples. Read in small blocks
	# so a long leading pause is fine and a long music bed never needs a full PCM copy.
	var playback := st.instantiate_playback()
	playback.start()
	var peak := 0.0
	var remaining := ceili(st.get_length() * AudioServer.get_mix_rate())
	while remaining > 0 and peak < 0.0001:
		var frames := mini(8192, remaining)
		peak = _peak(playback.mix_audio(1.0, frames))
		remaining -= frames
	playback.stop()
	_check(is_finite(peak) and peak >= 0.0001, label + " decodes above -80 dBFS")


func _check_decoded_takes(s: Sfx, index: Dictionary) -> void:
	var count := 0
	for key in index:
		var streams: Array = s.clips.get(key, [])
		_check(not streams.is_empty() and streams.size() == index[key].size(), key + " loads every take")
		for i in streams.size():
			_check_signal(streams[i], index[key][i])
			count += 1
	print("Decoded ", count, " takes across ", index.size(), " clip sets")


func _check_late_beds(s: Sfx, index: Dictionary) -> void:
	# Recreate the per-node catalog while prefetch still owns the opening beds. The
	# streams are already cached so _collect_late can finish without a real worker.
	var ready := s.clips
	var beds := ["ambient_bed", "evt_nebula_bed", "evt_gravity_well"]
	for cancel in ["", "stop_all", "ambient_stop"]:
		s.clips = ready.duplicate()
		for key in ["ambient", "battle_ambient_bed_waveh", "evt_nebula_bed_f2", "evt_gravity_well"]:
			s.clips.erase(key)
			for file in index[key]:
				s._late.append(["res://audio/clips/" + file, "clips", key])
		s.ambient_start()
		s.terrain_bed("evt_nebula_bed")
		s.terrain_bed("evt_gravity_well")
		_check(s._amb == null and s._terrain_beds.is_empty(), "pending beds do not use other recordings")
		if cancel == "stop_all":
			s.stop_all()
		elif cancel == "ambient_stop":
			s.ambient_stop()
		s._collect_late()
		if cancel != "":
			_check(s._amb == null and s._terrain_beds.is_empty(), "late beds cannot restart after " + cancel)
		else:
			_check(s._amb != null and s._amb.playing and beds.all(func(k):
				return s._terrain_beds.has(k) and s._terrain_beds[k].playing),
				"opening bed, bridge and terrain start when their reads complete")
		s.stop_all()
		s.ambient_stop()
	s.clips = ready


func _check_late_replace_variants(s: Sfx, index: Dictionary) -> void:
	# While a replace variant's recording is still being read on a worker, it must stay quiet
	# rather than leaking the base cue's generic engine or steel layers.
	var ready := s.clips
	var cases := [
		["engine", "chorus", "ship_engine_chorus_waveh", 0.0, false],
		["engine", "craft.ithar", "craft_engine_glasswright_waveh", 0.0, true],
		["boom_l", "chorus", "death_chorus_rupture", 0.0, false],
		["hit_heavy", "ithar", "hit_heavy_glass_waveh", Weight.hit(Weight.fire("lance"), Weight.Severity.HEAVY), false],
		["shield_break", "voidsworn", "shield_break_sunward", Weight.fire("lance"), false],
	]
	var anchor := func() -> Vector3: return Vector3.ZERO
	for row in cases:
		var cname: String = row[0]
		var variant: String = row[1]
		var set_key: String = row[2]
		var force: float = float(row[3])
		var is_craft: bool = bool(row[4])
		var cue: Dictionary = s.cues[cname]
		var files: Array = index.get(set_key, [])
		var saved_streams := {}
		s.stop_all()
		s.clips = ready.duplicate()
		s.clips.erase(set_key)
		for file in files:
			var p := "res://audio/clips/" + str(file)
			saved_streams[p] = Sfx._streams.get(p)
			Sfx._streams.erase(p)
			s._late.append([p, "clips", set_key])
		_check(s._layers(cname, cue, variant).is_empty(),
			"%s:%s stays quiet instead of leaking base cue while %s is pending" % [cname, variant, set_key])
		_check(s._mixed_layers(cname, cue, variant, force).is_empty(),
			"%s:%s calibrated mix stays quiet instead of leaking base cue while %s is pending" % [cname, variant, set_key])
		if cname == "engine":
			var fac := variant.trim_prefix("craft.")
			s.move_engine("late_eng_" + variant, anchor, fac, 0.34 if is_craft else 0.75, false, is_craft)
		else:
			s.play(cname, {"variant": variant, "weight": force})
		_check((s.by_cue.get(cname, []) as Array).is_empty() and not s.last.has(cname),
			"%s:%s starts no fallback voice and returns cooldown while %s is pending" % [cname, variant, set_key])
		for p in saved_streams:
			if saved_streams[p] != null:
				Sfx._streams[p] = saved_streams[p]
		s._collect_late()
		_check(s.clips.get(set_key, []).size() == files.size(), set_key + " joins clips after late read completes")
		if cname == "engine":
			var fac := variant.trim_prefix("craft.")
			s.move_engine("late_eng_ok_" + variant, anchor, fac, 0.34 if is_craft else 0.75, false, is_craft)
		else:
			s.play(cname, {"variant": variant, "weight": force})
		var voices: Array = s.by_cue.get(cname, [])
		var expected_streams: Array = s.clips.get(set_key, [])
		var valid := not voices.is_empty()
		if valid:
			var playing_streams: Array = voices[0]["players"].map(func(p): return p.stream)
			if cname == "engine":
				var loops: Array = expected_streams.map(func(st): return s._loop_copies.get(st))
				valid = playing_streams.any(func(st): return st in loops)
			else:
				valid = playing_streams.any(func(st): return st in expected_streams)
		_check(valid, "%s:%s plays its approved %s take once late read finishes" % [cname, variant, set_key])
		s.stop_all()
	s.clips = ready


func _check_wave_h_baseline(s: Sfx, index: Dictionary) -> void:
	var live := _read_json(_repo_path(WAVE_H_LIVE))
	_check(live.get("wires") is Array, "wiring_waveh_live.json loads")
	if not (live.get("wires") is Array):
		return

	var superseded_waveh := {
		"shield_hit_sunward_waveh": "shield_hit_sunward_w4b_t3.ogg",
		"shield_hit_glasswright_waveh": "shield_hit_glasswright_w4b_t4.ogg",
	}
	var superseded_files := {}
	var live_files := {}
	for row in live["wires"]:
		var key := str(row.get("set", ""))
		var indexed: Array = index.get(key, [])
		var is_superseded := superseded_waveh.has(key)
		for src in row.get("sources", []):
			var fname := str(src.get("file", ""))
			var path := "res://audio/clips/" + fname
			if is_superseded:
				# Wave 4B (#3549, #4255, #4211): replaced misplaced Chorus-named shield hits with dedicated takes.
				_check(not FileAccess.file_exists(path) and not (fname in indexed),
					"Superseded Wave H shield file removed cleanly: " + fname)
				var rep := str(superseded_waveh[key])
				var rep_path := "res://audio/clips/" + rep
				_check(FileAccess.file_exists(rep_path) and rep in indexed,
					"Wave 4B shield replacement live under %s: %s" % [key, rep])
				var rep_st: AudioStream = Sfx._load(rep_path)
				_check(rep_st != null and rep_st.get_length() > 0.05, "Wave 4B shield stream loads: " + rep)
				superseded_files[fname] = rep
				live_files[rep] = true
			else:
				_check(FileAccess.file_exists(path), "Wave H file exists on disk: " + fname)
				_check(fname in indexed, "Wave H file indexed under %s: %s" % [key, fname])
				var st: AudioStream = Sfx._load(path)
				_check(st != null and st.get_length() > 0.05, "Wave H stream loads with positive length: " + fname)
				live_files[fname] = true
	_check(live_files.size() == 91, "wiring_waveh_live.json accounts for all 91 approved files (%d)" % live_files.size())

	# Later rounds fill the gaps left by the first round.
	for path in [WAVE_H_1201, WAVE_H_1202]:
		var picks: Dictionary = _read_json(_repo_path(path)).get("picks", {})
		var approved := 0
		for id in picks:
			var pick := str(picks[id].get("pick", "none"))
			if pick != "none":
				approved += 1
				var pick_file := "%s_%s.ogg" % [id, pick]
				var expected_live: String = str(superseded_files.get(pick_file, pick_file))
				_check(live_files.has(expected_live), "approved take stays live: " + id)
		_check(approved == (63 if path == WAVE_H_1201 else 25), "all approved picks checked in " + path)

	var critical := {
		"ship_engine_chorus_waveh": "ship_engine_chorus_waveh_reroll_t4.ogg",
		"craft_engine_chorus_waveh": "craft_engine_chorus_waveh_reroll_t4.ogg",
		"chunk_cool_eclipse_waveh": "chunk_cool_eclipse_waveh_reroll4_t4.ogg",
		"death_powerdown_hullbreaker_waveh": "death_powerdown_hullbreaker_waveh_reroll4_t3.ogg",
		"shield_hit_sunward_waveh": "shield_hit_sunward_w4b_t3.ogg",
		"shield_hit_glasswright_waveh": "shield_hit_glasswright_w4b_t4.ogg",
	}
	for set_key in critical:
		var fname: String = critical[set_key]
		var files: Array = index.get(set_key, [])
		_check(fname in files, "approved baseline take stays wired: %s -> %s" % [set_key, fname])
	var shield_vars: Dictionary = s.cues["shield"].get("variants", {})
	_check(_has_layer(shield_vars.get("voidsworn", {}), "shield_hit_sunward_waveh")
		and _has_layer(shield_vars.get("ithar", {}), "shield_hit_glasswright_waveh")
		and not shield_vars.has("chorus") and not shield_vars.has("deathless"),
		"Wave H shield reassignments wire Sunward and Glasswright without giving Chorus or Eclipse shields")

	# A loaded sample normally masks the old synth fallback. Check the table as well as playback.
	for cname in s.cues:
		var cue: Dictionary = s.cues[cname]
		for variant in [""] + cue.get("variants", {}).keys():
			var branch: Dictionary = cue if variant == "" else cue.variants[variant]
			var key: String = cname if variant == "" else cname + ":" + variant
			_check(branch.get("synth", []).is_empty() and s.synth.get(key, []).is_empty(),
				key + " cannot fall back to synth during prefetch")
			var layers := s._layers(cname, cue, variant)
			_check(not layers.is_empty(), key + " resolves live layers")
			for layer in layers:
				_check(layer.st != null and layer.st.get_length() > 0.01 and layer.g > 0.0,
					key + " plays a positive-length stream at nonzero gain")
	_check(not Sfx._streams.has("res://audio/synth/ambient_bed.ogg"), "retired bed stays unloaded")


func _check_disk_staged_coverage(s: Sfx, index: Dictionary) -> void:
	# Every staged Wave H, Wave I, J1, or 3125 recording on disk must be indexed and live on a
	# real cue, variant, or WeaponMix body set (no picked takes left stranded on disk).
	var wired_sets := {"ambient": true, WeaponMix.BODY_SET: true}
	for bset in WeaponMix.BODY_BY_FACTION.values():
		wired_sets[str(bset)] = true
	for cname in s.cues:
		var cue: Dictionary = s.cues[cname]
		for layer in cue.get("layers", []):
			if layer is Dictionary and layer.has("s"):
				wired_sets[str(layer["s"])] = true
		for vd in cue.get("variants", {}).values():
			for layer in vd.get("layers", []):
				if layer is Dictionary and layer.has("s"):
					wired_sets[str(layer["s"])] = true
	var file_to_sets := {}
	for set_key in index:
		for fname in index[set_key]:
			var fn := str(fname)
			if not file_to_sets.has(fn):
				file_to_sets[fn] = []
			(file_to_sets[fn] as Array).append(str(set_key))
	var dir := DirAccess.open("res://audio/clips")
	_check(dir != null, "res://audio/clips directory opens")
	if dir == null:
		return
	var staged_live := 0
	var staged_unwired := []
	for fname in dir.get_files():
		if not fname.ends_with(".ogg"):
			continue
		var low := fname.to_lower()
		if not (low.contains("waveh") or low.contains("wavei") or low.contains("_j1") or low.contains("3125") or low.contains("_w4b")):
			continue
		var sets: Array = file_to_sets.get(fname, [])
		if sets.any(func(k): return wired_sets.has(k)):
			staged_live += 1
		else:
			staged_unwired.append(fname)
	_check(staged_live >= 153 and staged_unwired.is_empty(),
		"all %d Wave H/I/J1/3125/4B clips on disk are indexed and wired live (unwired: %s)" % [staged_live, str(staged_unwired)])
	var raw_cues := FileAccess.get_file_as_string("res://audio/cues.json")
	var raw_index := FileAccess.get_file_as_string("res://audio/clips/index.json")
	_check(not raw_cues.contains("ambient_bed.ogg") and not raw_index.contains("ambient_bed.ogg"),
		"retired synth ambient_bed.ogg has zero references in cues.json and clips/index.json")


func _check_wave_i_and_3125(s: Sfx, index: Dictionary) -> void:
	var wave_i := _read_json(_repo_path(WAVE_I_WIRING))
	_check(wave_i.get("wires") is Array and (wave_i["wires"] as Array).size() == 23,
		"wiring_wavei.json loads all 23 Wave I / J1 routes")
	if not (wave_i.get("wires") is Array):
		return

	# The staging plan asked for four per route. Ryan's final list selects the actual files.
	var approved := {}
	var count := 0
	for keeper in _read_json(_repo_path(KEEPERS_J1)).get("keepers", []):
		var key := str(keeper.set)
		if key == "hit_heavy_debris_j1_r3_fallback":
			continue # Superseded by r4 t2.
		if not approved.has(key):
			approved[key] = []
		approved[key].append(str(keeper.out) + ".ogg")
		count += 1
	_check(count == 27 and approved.size() == 23, "all 27 final J1 picks across 23 sets")

	for row in wave_i["wires"]:
		var wid := str(row.get("id", ""))
		var cue_name := str(row.get("cue", ""))
		var mode := str(row.get("mode", ""))
		var set_key := wid.replace("_wavei", "_j1")
		_check(approved.has(set_key), "unique approved J1 set for " + wid)
		if cue_name == "board_grapple":
			_check(not index.has(set_key) and not s.cues.has(cue_name), "retired grapple is not live")
			approved.erase(set_key)
			continue
		var files: Array = index.get(set_key, [])
		var expected: Array = approved.get(set_key, [])
		var extras := files.filter(func(f): return not (f in expected))
		_check(files.size() >= expected.size() and expected.all(func(f): return files.count(f) == 1)
			and extras.all(func(f): return str(f).contains("_w4b_")),
			set_key + " keeps all approved J1 files " + str(expected) + " plus any Wave 4B top-ups")
		approved.erase(set_key)
		var loaded: Array = s.clips.get(set_key, [])
		_check(loaded.size() == files.size(), set_key + " loads every indexed file")
		for fname in files:
			var path := "res://audio/clips/" + str(fname)
			_check(FileAccess.file_exists(path), "Wave I / J1 clip exists: " + str(fname))
			var st: AudioStream = Sfx._load(path)
			_check(st != null and st.get_length() > 0.05, "Wave I / J1 stream opens cleanly: " + str(fname))

		var cue: Dictionary = s.cues.get(cue_name, {})
		_check(not cue.is_empty(), "cue exists for Wave I / J1 route: " + cue_name)
		if cue.is_empty():
			continue

		var variants: Array = row.get("variants", [""])
		for v in variants:
			var vstr := str(v)
			var branch: Dictionary = cue if vstr == "" else cue.get("variants", {}).get(vstr, {})
			_check(not branch.is_empty(), "branch exists for %s:%s" % [cue_name, vstr])
			_check(_has_layer(branch, set_key), "%s:%s wires %s" % [cue_name, vstr, set_key])
			for i in files.size():
				var stream := Sfx._load("res://audio/clips/" + str(files[i]))
				var layers := s._layers(cue_name, cue, vstr, i)
				_check(layers.any(func(l): return l.st == stream and l.g > 0.0),
					"%s:%s resolves %s at positive gain" % [cue_name, vstr, files[i]])
			_check((branch.get("synth", []) as Array).is_empty(), "%s:%s has empty synth array" % [cue_name, vstr])
			for old_set in row.get("replaces", {}).get("layers", []):
				_check(not _has_layer(branch, str(old_set)),
					"%s:%s removed retired layer %s" % [cue_name, vstr, str(old_set)])

			if mode == "replace_additive_overlay":
				_check(not bool(branch.get("replace", false)), "%s:%s stays additive overlay" % [cue_name, vstr])
			elif vstr != "":
				_check(bool(branch.get("replace", false)), "%s:%s replaces base fallback cleanly" % [cue_name, vstr])

			var timing: Dictionary = row.get("timing", {})
			if timing.has("duration"):
				var actual_dur := float(branch.get("duration", cue.get("duration", -1.0)))
				_check(is_equal_approx(actual_dur, float(timing["duration"])),
					"%s:%s keeps duration %.2f (got %.2f)" % [cue_name, vstr, float(timing["duration"]), actual_dur])
			if timing.has("lead"):
				var actual_lead := s._charge_lead(cue_name, vstr)
				_check(is_equal_approx(actual_lead, float(timing["lead"])),
					"%s:%s keeps lead %.2f (got %.2f)" % [cue_name, vstr, float(timing["lead"]), actual_lead])
			if timing.has("delay"):
				var found_delay := -1.0
				for layer in branch.get("layers", []):
					if str(layer.get("s", "")) == set_key:
						found_delay = float(layer.get("d", -1.0))
				_check(is_equal_approx(found_delay, float(timing["delay"])),
					"%s:%s keeps layer delay %.2f (got %.2f)" % [cue_name, vstr, float(timing["delay"]), found_delay])

			s.stop_all()
			s.play(cue_name, {"variant": vstr})
			var voices: Array = s.by_cue.get(cue_name, [])
			_check(not voices.is_empty(), "%s:%s starts a live voice" % [cue_name, vstr])
			if not voices.is_empty():
				var streams: Array = voices[0]["players"].map(func(p): return p.stream)
				_check(streams.any(func(st): return st in loaded),
					"%s:%s plays an approved %s stream" % [cue_name, vstr, set_key])
			s.stop_all()

	_check(approved.is_empty(), "no orphan J1 picks: " + str(approved.keys()))

	# Issue 3125 routes: Sunward/Meridian/Hullbreaker shield breaks, Hullbreaker death_vent, and asteroid scrape.
	var k3125 := _read_json(_repo_path(KEEPERS_3125))
	_check(k3125.get("keepers") is Array and (k3125["keepers"] as Array).size() == 3,
		"keepers_3125_r3.json loads all 3 picks")
	var routes_3125 := [
		["shield_break", "voidsworn", "shield_break_sunward"],
		["shield_break", "hegemony", "shield_break_meridian"],
		["shield_break", "corsair", "shd_break_energy"],
		["death_vent", "corsair", "death_vent_hullbreaker_cut"],
		["evt_asteroid_scrape", "", "evt_asteroid_scrape_r3"],
	]
	for spec in routes_3125:
		var cname: String = spec[0]
		var vname: String = spec[1]
		var skey: String = spec[2]
		var cue: Dictionary = s.cues.get(cname, {})
		var branch: Dictionary = cue if vname == "" else cue.get("variants", {}).get(vname, {})
		_check(_has_layer(branch, skey), "3125 route %s:%s uses %s" % [cname, vname, skey])
		var loaded: Array = s.clips.get(skey, [])
		_check(not loaded.is_empty() and (loaded[0] as AudioStream).get_length() > 0.05,
			"3125 set %s loads with positive length" % skey)
		s.stop_all()
		s.play(cname, {"variant": vname, "weight": Weight.fire("lance")})
		var voices: Array = s.by_cue.get(cname, [])
		_check(not voices.is_empty(), "3125 route %s:%s starts a live voice" % [cname, vname])
		if not voices.is_empty():
			var streams: Array = voices[0]["players"].map(func(p): return p.stream)
			_check(streams.any(func(st): return st in loaded),
				"3125 route %s:%s plays its approved stream" % [cname, vname])
		s.stop_all()


func _check_order_and_ui_takes(s: Sfx) -> void:
	var short := []
	for name in s.cues:
		var cue: Dictionary = s.cues[name]
		if not str(name).begins_with("ui_") and not cue.layers.any(func(l): return str(l.get("s", "")).begins_with("ord_")):
			continue
		var takes: Array = s.clips.get(cue.layers[0].s, [])
		if takes.size() < 4:
			short.append("%s=%d" % [name, takes.size()])
		if takes.size() < 2:
			continue
		# A suppressed press must not advance the rotation between two audible presses.
		for reason in ["cooldown", "cancelled"]:
			s.stop_all()
			s.play(name)
			var first: AudioStream = s.by_cue[name][0].players[0].stream
			if reason == "cancelled":
				s.stop_tag("cancelled")
				s.last.clear()
			else:
				s.last[name] = s._now() + 1.0
			s.play(name, {"tag": reason})
			_check(s.by_cue[name].size() == 1, "%s suppresses press during %s" % [name, reason])
			s.last.clear()
			s.play(name)
			var voices: Array = s.by_cue[name]
			_check(voices.back().players[0].stream != first, "%s rotates after %s" % [name, reason])
		s.stop_all()
	print("UI/order base recordings below four: ", ", ".join(short))


func _check_take_gain_coverage(s: Sfx) -> void:
	# Every cue in WeaponMix (fire, hit, block, break, follow) must have calibrated take_gain_db trims
	# for base ("") AND every declared variant so no variant silently falls back to uncalibrated gain.
	var checked := 0
	for cname in s.cues:
		var cue_str := str(cname)
		if WeaponMix.group(cue_str) == "":
			continue
		var cue: Dictionary = s.cues[cname]
		var mix: Dictionary = cue.get("take_gain_db", {})
		_check(not mix.is_empty(), cue_str + " has take_gain_db calibration table")
		var all_variants: Array = [""] + cue.get("variants", {}).keys()
		for v in all_variants:
			var vstr := str(v)
			_check(mix.has(vstr), "%s:%s is calibrated in take_gain_db (no silent fallback)" % [cue_str, vstr])
			if not mix.has(vstr):
				continue
			var band_table: Dictionary = mix[vstr]
			for band in WeaponMix.bands(cue_str, vstr):
				var bkey := str(band)
				_check(band_table.has(bkey), "%s:%s has take_gain_db for band %s" % [cue_str, vstr, bkey])
				if not band_table.has(bkey):
					continue
				var shape := WeaponMix.profile(cue_str, int(band))
				var entry = band_table[bkey]
				if float(shape["body"]) > 0.0:
					_check(entry is Dictionary, "%s:%s band %s maps body sets" % [cue_str, vstr, bkey])
					if entry is Dictionary:
						for bset in WeaponMix.body_sets(cue_str, vstr):
							var trims: Array = entry.get(bset, [])
							_check(trims.size() >= 4, "%s:%s band %s %s keeps 4-take floor (%d)" % [cue_str, vstr, bkey, bset, trims.size()])
				else:
					_check(entry is Array and (entry as Array).size() >= 4,
						"%s:%s band %s keeps 4-take floor" % [cue_str, vstr, bkey])
			checked += 1
	_check(checked >= 80, "all calibrated weapon/contact/shield routes checked (%d)" % checked)


func _bus_max_reverb_wet(bus_name: String) -> float:
	var bi := AudioServer.get_bus_index(bus_name)
	var max_wet := 0.0
	if bi < 0:
		return max_wet
	for i in AudioServer.get_bus_effect_count(bi):
		var fx := AudioServer.get_bus_effect(bi, i)
		if fx is AudioEffectReverb:
			max_wet = maxf(max_wet, (fx as AudioEffectReverb).wet)
	return max_wet


func _check_dsp_punch_invariants(s: Sfx) -> void:
	# Playtest 6 (#013) + Issue 3549 DSP invariants: dry weapons/impacts, fused sub-bass body on all bands,
	# tactical battle-zoom rolloff, punchy compressor release, and immediate same-volley impact/shield sync.
	_check(_bus_max_reverb_wet("weapons") <= 0.03 and AudioServer.get_bus_effect_count(AudioServer.get_bus_index("weapons")) == 0,
		"weapons bus stays dry (max reverb wet %.3f <= 0.03)" % _bus_max_reverb_wet("weapons"))
	_check(_bus_max_reverb_wet("impacts") <= 0.03 and AudioServer.get_bus_effect_count(AudioServer.get_bus_index("impacts")) == 0,
		"impacts bus stays dry (max reverb wet %.3f <= 0.03)" % _bus_max_reverb_wet("impacts"))

	_check(is_zero_approx(WeaponMix.BODY_DELAY),
		"WeaponMix BODY_DELAY is 0.0 s to match _start_voice() immediate execution (got %.4f s)" % WeaponMix.BODY_DELAY)
	_check(Sfx.IMPACT_VOLLEY_RADIUS <= 12.0,
		"IMPACT_VOLLEY_RADIUS stays strictly under one hex (%.1f <= 12.0)" % Sfx.IMPACT_VOLLEY_RADIUS)
	_check(float(WeaponMix.BODY_GAIN[0]) > 0.0 and float(WeaponMix.BODY_GAIN[1]) > float(WeaponMix.BODY_GAIN[0])
		and float(WeaponMix.BODY_GAIN[2]) > float(WeaponMix.BODY_GAIN[1]),
		"Bands 0 to 2 carry graduated low-end body weight (%s)" % str(WeaponMix.BODY_GAIN.slice(0, 3)))
	for b in range(1, WeaponMix.BODY_GAIN.size()):
		_check(float(WeaponMix.BODY_GAIN[b]) > float(WeaponMix.BODY_GAIN[b - 1]),
			"BODY_GAIN escalates strictly from band %d to %d" % [b - 1, b])
		_check(float(WeaponMix.FIRE_RMS_DB[b]) > float(WeaponMix.FIRE_RMS_DB[b - 1]),
			"FIRE_RMS_DB escalates strictly from band %d to %d" % [b - 1, b])
	for b in WeaponMix.BODY_TIME.size():
		_check(float(WeaponMix.BODY_TIME[b]) > WeaponMix.BODY_FADE,
			"BODY_TIME[%d] (%.2f s) exceeds BODY_FADE (%.2f s)" % [b, float(WeaponMix.BODY_TIME[b]), WeaponMix.BODY_FADE])

	# Issue 5048: calibrated 3D distance curve (DIST_REF = 190, DIST_CLOSE = 30, DIST_CLOSE_MAX = 1.32, DIST_FLOOR = 0.45)
	# gives perceptible cam170 vs cam26 zoom presence while keeping r = 220 punchy and far edges clean.
	var prev_cam := s.cam
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3.ZERO
	s.cam = cam
	var dk_26 := s._near_factor(Vector3(26.0, 0.0, 0.0))
	var dk_170 := s._near_factor(Vector3(170.0, 0.0, 0.0))
	var dk_ref := s._near_factor(Vector3(Sfx.DIST_REF, 0.0, 0.0))
	var dk_220 := s._near_factor(Vector3(220.0, 0.0, 0.0))
	var dk_far := s._near_factor(Vector3(1500.0, 0.0, 0.0))
	_check(dk_220 >= 0.75, "battle-zoom dist=220 rolloff stays punchy (dk=%.3f >= 0.75)" % dk_220)
	_check(is_equal_approx(dk_ref, 1.0), "tactical reference DIST_REF=%.0f sits at full level (dk=%.3f)" % [Sfx.DIST_REF, dk_ref])
	_check(is_equal_approx(dk_26, Sfx.DIST_CLOSE_MAX) and linear_to_db(dk_26 / dk_170) >= 2.0,
		"close zoom cam26 lifts cleanly over cam170 (dk26=%.3f dk170=%.3f delta=+%.2f dB)" % [dk_26, dk_170, linear_to_db(dk_26 / dk_170)])
	_check(is_equal_approx(dk_far, Sfx.DIST_FLOOR) and dk_far < dk_ref, "extreme far edge attenuates cleanly (dk=%.3f)" % dk_far)
	s.cam = prev_cam
	cam.free()

	# Same-volley impact() and shield() sync: rapid salvo hits play immediately with zero 50-120 ms deferral or
	# silent drops even across hull scatter under a live battle camera, while staying bounded by per-cue max voices
	# and smoothly scaling overlap gain.
	s.stop_all()
	var sync_cam := Camera3D.new()
	root.add_child(sync_cam)
	sync_cam.global_position = Vector3(0.0, 220.0, 0.0)
	s.cam = sync_cam
	var noop := func(_at: float, _fn: Callable) -> void: pass
	var heard_impacts := []
	var on_cue := func(cname: String, _o: Dictionary) -> void:
		if cname == "hit" or cname == "shield":
			heard_impacts.append(cname)
	s.cue_started.connect(on_cue)
	var target_pos := Vector3(40.0, 0.0, 0.0)
	for i in 5:
		s.impact("shell", "meridian", target_pos + Vector3(float(i) * 2.0, 0.0, 0.0), Weight.Severity.SOLID, noop, "sunward", "autocannon")
	_check(heard_impacts.count("hit") == 5,
		"five rapid same-volley impacts start immediately without deferral or silent drops (got %d)" % heard_impacts.count("hit"))
	_check(s._pend.get("hit", []).is_empty(), "same-volley impacts leave zero deferred pending reservations")
	_check((s.by_cue.get("hit", []) as Array).size() <= int(s.cues["hit"]["max"]),
		"same-volley impacts respect per-cue max voice cap")
	_check(int(s._impact_volleys.get("hit", [{}])[0].get("n", 0)) == 5
		and Sfx.impact_volley_scale(1) == 1.0 and Sfx.impact_volley_scale(5) < Sfx.impact_volley_scale(2)
		and Sfx.impact_volley_scale(2) < Sfx.impact_volley_scale(1),
		"overlapping same-volley impacts track volley count and scale gain cleanly")

	s.stop_all()
	heard_impacts.clear()
	for i in 5:
		s.shield(target_pos + Vector3(float(i) * 2.0, 0.0, 0.0), false, "sunward", Weight.fire("autocannon"))
	_check(heard_impacts.count("shield") == 5,
		"five rapid same-volley shield hits start immediately without deferral or silent drops (got %d)" % heard_impacts.count("shield"))
	_check(s._pend.get("shield", []).is_empty(), "same-volley shield hits leave zero deferred pending reservations")
	_check((s.by_cue.get("shield", []) as Array).size() <= int(s.cues["shield"]["max"]),
		"same-volley shield hits respect per-cue max voice cap")
	_check(int(s._impact_volleys.get("shield", [{}])[0].get("n", 0)) == 5,
		"overlapping same-volley shield hits track volley count cleanly")

	# Verify live player base gain actually scales down by impact_volley_scale on consecutive hits
	# and that a distant ship's separate impact volley cannot steal a near ship's full cue.
	s.stop_all()
	s.legacy = true
	var live_bases := []
	var on_base := func(cname: String, _o: Dictionary) -> void:
		if cname == "hit":
			var vs: Array = s.by_cue.get("hit", [])
			if not vs.is_empty():
				live_bases.append(float(vs.back()["base"][0]))
	s.cue_started.connect(on_base)
	for i in int(s.cues["hit"]["max"]):
		s.impact("shell", "meridian", target_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
	_check(live_bases.size() == int(s.cues["hit"]["max"])
		and is_equal_approx(live_bases[1] / live_bases[0], Sfx.impact_volley_scale(2)),
		"live impact voice base gain scales by impact_volley_scale on consecutive volley hits")
	var held_near: Array = s.by_cue.get("hit", []).duplicate()
	s.last.clear()
	s.impact("shell", "meridian", Vector3(900.0, 0.0, 900.0), Weight.Severity.SOLID, noop, "sunward", "autocannon")
	_check(s.by_cue.get("hit", []) == held_near,
		"a distant ship's separate impact volley cannot steal slots from a near ship's full hit cue")
	s.cue_started.disconnect(on_base)

	# Blocker 1 regressions: killing blows, higher-band hits, spaced hits (>= gap), and adjacent-hex ships
	# (20 units apart, > 17.33 hex pitch) must play at full 1.0 gain (0.0 dB cut) across all material families.
	var ship_a_pos := Vector3(10.0, 0.0, 0.0)
	var adj_pos := Vector3(-10.0, 0.0, 0.0)
	for fac in ["chorus", "glasswrights", "eclipse", "meridian"]:
		var kill_cue := s.impact_cue("shell", fac, Weight.Severity.KILL, "sunward")
		var solid_cue := s.impact_cue("shell", fac, Weight.Severity.SOLID, "sunward")
		s.stop_all()
		s.impact("shell", fac, ship_a_pos, Weight.Severity.KILL, noop, "sunward", "autocannon")
		var kill_ref := float((s.by_cue.get(kill_cue, []) as Array).back()["base"][0])
		s.stop_all()
		for i in 7:
			s.impact("shell", fac, ship_a_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
		s.impact("shell", fac, ship_a_pos, Weight.Severity.KILL, noop, "sunward", "autocannon")
		var kill_after := float((s.by_cue.get(kill_cue, []) as Array).back()["base"][0])
		_check(is_equal_approx(kill_after, kill_ref),
			"%s killing blow ending an 8-hit volley plays at full 1.0 gain (got %.4f vs %.4f)" % [fac, kill_after, kill_ref])

		s.stop_all()
		s.impact("shell", fac, ship_a_pos, Weight.Severity.SOLID, noop, "sunward", "lance")
		var heavy_ref := float((s.by_cue.get(solid_cue, []) as Array).back()["base"][0])
		s.stop_all()
		for i in 5:
			s.impact("shell", fac, ship_a_pos, Weight.Severity.SOLID, noop, "sunward", "flak")
		s.impact("shell", fac, ship_a_pos, Weight.Severity.SOLID, noop, "sunward", "lance")
		var heavy_after := float((s.by_cue.get(solid_cue, []) as Array).back()["base"][0])
		_check(is_equal_approx(heavy_after, heavy_ref),
			"%s higher-band hit after light hits plays at full 1.0 gain (got %.4f vs %.4f)" % [fac, heavy_after, heavy_ref])

		s.stop_all()
		s.impact("shell", fac, adj_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
		var adj_ref := float((s.by_cue.get(solid_cue, []) as Array).back()["base"][0])
		s.stop_all()
		for i in 5:
			s.impact("shell", fac, ship_a_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
		s.impact("shell", fac, adj_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
		var adj_voice: Dictionary = (s.by_cue.get(solid_cue, []) as Array).back()
		var adj_after := float(adj_voice["base"][0])
		_check(adj_voice["pos"] == adj_pos and is_equal_approx(adj_after, adj_ref),
			"%s adjacent ship at 20 units (next hex) is not thinned by neighbor volley (got %.4f vs %.4f)" % [fac, adj_after, adj_ref])

	# Hits spaced >= cue gap do not accumulate overlap thinning.
	s.stop_all()
	s.impact("shell", "meridian", target_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
	var spaced_first := float((s.by_cue.get("hit", []) as Array).back()["base"][0])
	var hit_entries: Array = s._impact_volleys.get("hit", [])
	if not hit_entries.is_empty():
		hit_entries[0]["last_start"] = float(hit_entries[0]["last_start"]) - float(s.cues["hit"]["gap"]) - 0.01
	s.impact("shell", "meridian", target_pos, Weight.Severity.SOLID, noop, "sunward", "autocannon")
	var spaced_second := float((s.by_cue.get("hit", []) as Array).back()["base"][0])
	_check(is_equal_approx(spaced_second, spaced_first),
		"hits spaced >= cue gap are not thinned (got %.4f vs %.4f)" % [spaced_second, spaced_first])

	s.legacy = false

	# Blocker 3 regression: interleaved multi-target impacts and shields (positions 0, 80, 1, 2, 3)
	# preserve Target A's same-volley sync without dropping or delaying contacts.
	s.stop_all()
	heard_impacts.clear()
	for x in [0.0, 80.0, 1.0, 2.0, 3.0]:
		s.impact("shell", "meridian", Vector3(x, 0.0, 0.0), Weight.Severity.SOLID, noop, "sunward", "autocannon")
	_check(heard_impacts.count("hit") == 5 and s._pend.get("hit", []).is_empty() and s._impact_pend.is_empty(),
		"interleaved multi-target impacts (0, 80, 1, 2, 3) drop/delay zero contacts (got %d)" % heard_impacts.count("hit"))

	s.stop_all()
	heard_impacts.clear()
	for x in [0.0, 80.0, 1.0, 2.0, 3.0]:
		s.shield(Vector3(x, 0.0, 0.0), false, "sunward", Weight.fire("autocannon"))
	_check(heard_impacts.count("shield") == 5 and s._pend.get("shield", []).is_empty() and s._impact_pend.is_empty(),
		"interleaved multi-target shields (0, 80, 1, 2, 3) drop/delay zero contacts (got %d)" % heard_impacts.count("shield"))

	# Direct play("hit") without an impact_volley token still respects the normal cue gap.
	s.stop_all()
	heard_impacts.clear()
	s.play("hit", {"pos": target_pos})
	s.play("hit", {"pos": target_pos})
	_check(heard_impacts.count("hit") == 1 and not s._pend.get("hit", []).is_empty(),
		"direct play('hit') outside a volley still respects cue gap deferral")
	s.cue_started.disconnect(on_cue)
	s.cam = prev_cam
	sync_cam.free()
	s.stop_all()


func _check_wave4a_parity_and_prune(s: Sfx, index: Dictionary) -> void:
	# Wave 4A (#4260, #3549, #4211): Eclipse/Hullbreakers death_crack replace:true, non-metal weapon body
	# parity scaling, material-appropriate hit follow-ups, and 46 dead clip sets + 3 orphans pruned.
	var crack_cue: Dictionary = s.cues["death_crack"]
	var metal_crack: Array = s.clips["death_metal_crack_f3"]
	for spec in [["deathless", "death_eclipse_shear"], ["corsair", "death_hullbreaker_snap"]]:
		var stem: String = spec[0]
		var own_set: String = spec[1]
		var vd: Dictionary = crack_cue["variants"][stem]
		_check(bool(vd.get("replace", false)), "death_crack:%s sets replace:true" % stem)
		var layers := s._layers("death_crack", crack_cue, stem)
		_check(not layers.is_empty() and layers.any(func(l): return l["st"] in s.clips[own_set])
			and not layers.any(func(l): return l["st"] in metal_crack),
			"death_crack:%s plays %s without metal steel crack leak" % [stem, own_set])

	# Non-metal weapon body parity scaling in WeaponMix and runtime _mixed_layers().
	for band in Weight.BAND_COUNT:
		_check(is_equal_approx(WeaponMix.body_gain_scale(WeaponMix.BODY_SET, band), 1.0),
			"metal weapon body scale stays 1.0 at band %d" % band)
		for bset in ["weapon_body_organic_waveh", "weapon_body_crystal_waveh", "weapon_body_obsidian_waveh"]:
			_check(WeaponMix.body_gain_scale(bset, band) > 0.0,
				"%s body scale stays positive at band %d" % [bset, band])
	var org_b5 := WeaponMix.body_gain_scale("weapon_body_organic_waveh", 5)
	var cry_b5 := WeaponMix.body_gain_scale("weapon_body_crystal_waveh", 5)
	var obs_b5 := WeaponMix.body_gain_scale("weapon_body_obsidian_waveh", 5)
	_check(org_b5 > 1.0 and cry_b5 > org_b5 and obs_b5 > cry_b5,
		"band-5 capital non-metal body scales lift organic < crystal < obsidian (%.2f, %.2f, %.2f)" % [org_b5, cry_b5, obs_b5])
	for row in [
		["gun_spine", "chorus.bioplasma", "chorus", "weapon_body_organic_waveh"],
		["lance_choir", "ithar.pulsar", "glasswrights", "weapon_body_crystal_waveh"],
		["lance_dark", "deathless.doom", "eclipse", "weapon_body_obsidian_waveh"],
	]:
		var cname: String = row[0]
		var vkey: String = row[1]
		var fac: String = row[2]
		var bset: String = row[3]
		var cue: Dictionary = s.cues[cname]
		var band := WeaponMix.reference_band(cname, vkey)
		var shape := WeaponMix.profile(cname, band)
		var played := s._mixed_layers(cname, cue, vkey, 0.0, fac)
		var top_g := 0.0
		for i in range(played.size() - 1):
			top_g = maxf(top_g, float(played[i]["g"]))
		var body_g := float(played[-1]["g"])
		var expected_g := top_g * float(shape.body) * WeaponMix.body_gain_scale(bset, band)
		_check(played[-1]["st"] in s.clips[bset] and is_equal_approx(body_g, expected_g),
			"%s:%s applies %s band-%d body parity gain (%.4f vs %.4f)" % [cname, vkey, bset, band, body_g, expected_g])

	# Material-appropriate non-metal hit follow-ups: dedicated hit_debris_settle (never occupying chunk_cool),
	# kill guard (a non-metal kill never double-triggers debris), and Glasswrights shield_break shimmer.
	var debris_cue: Dictionary = s.cues.get("hit_debris_settle", {})
	_check(not debris_cue.is_empty() and str(debris_cue.get("bus", "")) == "impacts",
		"dedicated hit_debris_settle cue exists on impacts bus")
	var fired := []
	var on_started := func(cname: String, opts: Dictionary) -> void:
		fired.append({"cue": cname, "variant": str(opts.get("variant", ""))})
	s.cue_started.connect(on_started)
	for fac in ["glasswrights", "chorus", "eclipse"]:
		var expected_stem := FactionIds.stem(fac)
		s.stop_all()
		s.last.clear()
		fired.clear()
		var sched_calls := []
		var sched := func(at: float, fn: Callable) -> void: sched_calls.append([at, fn])
		s.armor_glance("gauss", fac, Vector3.ZERO, sched, "meridian", "laser")
		for item in sched_calls:
			(item[1] as Callable).call()
		_check(fired.any(func(e): return e["cue"] == "hit_debris_settle" and e["variant"] == expected_stem)
			and not fired.any(func(e): return e["cue"] == "patter_hull")
			and (s.by_cue.get("chunk_cool", []) as Array).is_empty(),
			"%s armor_glance fires hit_debris_settle without patter_hull or chunk_cool" % fac)

		s.stop_all()
		s.last.clear()
		fired.clear()
		sched_calls.clear()
		s.impact("shell", fac, Vector3.ZERO, Weight.Severity.HEAVY, sched, "sunward", "hbattery")
		for item in sched_calls:
			(item[1] as Callable).call()
		var debris_voices: Array = s.by_cue.get("hit_debris_settle", [])
		_check(fired.any(func(e): return e["cue"] == "hit_heavy" and e["variant"] == expected_stem)
			and fired.any(func(e): return e["cue"] == "hit_debris_settle" and e["variant"] == expected_stem)
			and not debris_voices.is_empty()
			and (debris_voices[0]["players"][0] as AudioStreamPlayer3D).bus == &"impacts"
			and (s.by_cue.get("chunk_cool", []) as Array).is_empty(),
			"%s heavy impact fires hit_heavy and impacts-bus hit_debris_settle without occupying by_cue[chunk_cool]" % fac)

		# Killing blow on non-metal ship skips hit_debris_settle so death_audio's chunk_cool is the sole debris sound.
		s.stop_all()
		s.last.clear()
		fired.clear()
		sched_calls.clear()
		s.impact("shell", fac, Vector3.ZERO, Weight.Severity.KILL, sched, "sunward", "hbattery")
		for item in sched_calls:
			(item[1] as Callable).call()
		s.play("chunk_cool", {"pos": Vector3.ZERO, "variant": fac})
		var kill_debris_count: int = fired.filter(func(e): return e["cue"] in ["hit_debris_settle", "chunk_cool"]).size()
		_check(not fired.any(func(e): return e["cue"] == "hit_debris_settle") and kill_debris_count == 1,
			"%s killing blow skips hit_debris_settle so death plays only one debris sound (%d)" % [fac, kill_debris_count])

	s.stop_all()
	s.last.clear()
	fired.clear()
	var ithar_break_layers := s._layers("shield_break", s.cues["shield_break"], "ithar")
	_check(ithar_break_layers.any(func(l): return l["st"] in s.clips["shd_break_prismatic"])
		and ithar_break_layers.any(func(l): return l["st"] in s.clips["imp_glass_armor"] and is_equal_approx(float(l["d"]), Sfx.CRIT_BEAT)),
		"shield_break:ithar layers shd_break_prismatic with delayed crystalline shimmer at CRIT_BEAT")
	s.shield(Vector3.ZERO, true, "glasswrights", Weight.fire("lance"))
	await create_timer(Sfx.CRIT_BEAT + 0.05).timeout
	_check(fired.any(func(e): return e["cue"] == "shield_break")
		and not fired.any(func(e): return e["cue"] in ["hit_glass", "patter_shield"]),
		"glasswrights shield_break plays its layered shimmer without emitting hit_glass or patter_shield")
	s.cue_started.disconnect(on_started)
	s.stop_all()

	# Pruned 46 dead clip sets absent from index.json, 7 dynamic sets kept, and 0 unindexed orphan .ogg files.
	var pruned_keys := [
		"boomBig", "boomSmall", "debris", "bassDrop", "hullHit", "hullHitBig", "shieldHit", "shieldBig",
		"launch", "scrape", "uiClick", "uiConfirm", "uiDeny", "uiSelect", "uiPanel", "yourTurn", "reward",
		"impactChord", "boomCrunch", "cough", "crackGlass", "crackSettle", "deathRun", "engineLoop",
		"grappleWet", "hitGlass", "hitWet", "hullTick", "ionZap", "lasSear", "patterHull", "patterShield",
		"plasmaHit", "puff", "railHit", "salvoBoom", "shieldShatter", "shieldShimmer", "torpRocket",
		"uiRound", "wreckSettle", "wep_ithar_pulsar", "wep_hullbreaker_rockets", "ui_boss_arrival",
		"dmg_engine_fail", "evt_asteroid_scrape",
	]
	for dead_key in pruned_keys:
		_check(not index.has(dead_key), "pruned dead clip set %s is absent from clips/index.json" % dead_key)
	for dynamic_key in ["ambient", "evt_pass_by_slug", "acid_sizzle_j1", "shield_sputter_j1",
			"weapon_body_organic_waveh", "weapon_body_crystal_waveh", "weapon_body_obsidian_waveh"]:
		_check(index.has(dynamic_key) and not s.clips.get(dynamic_key, []).is_empty(),
			"dynamic runtime clip set %s stays indexed and loaded" % dynamic_key)
	for orphan in ["ambient_0.ogg", "ord_board_grapple_0.ogg", "board_grapple_chorus_wavei_t4.ogg"]:
		_check(not FileAccess.file_exists("res://audio/clips/" + orphan),
			"orphan clip %s removed from res://audio/clips/" % orphan)
	var indexed_files := {}
	for key in index:
		for fname in index[key]:
			indexed_files[str(fname)] = true
	var clips_dir := DirAccess.open("res://audio/clips")
	var unindexed := []
	if clips_dir != null:
		for fname in clips_dir.get_files():
			if fname.ends_with(".ogg") and not indexed_files.has(fname):
				unindexed.append(fname)
	_check(unindexed.is_empty(), "zero unindexed orphan .ogg files remain in res://audio/clips (%s)" % str(unindexed))


func _check_wave4b_picks(s: Sfx, index: Dictionary) -> void:
	# Wave 4B (#3549, #4255, #4211): verify Ryan's 34 approved picks (36 mastered takes), 3 new dedicated sets,
	# 2 replaced shield sets (misplaced Chorus-named clips deleted), and 13 preserved keep_current sets untouched.
	var new_routes := [
		["boom_m", "ithar", "boom_m_ithar_w4b", ["boom_m_ithar_w4b_t1.ogg"], 1.0],
		["boom_m", "chorus", "boom_m_chorus_w4b", ["boom_m_chorus_w4b_t1.ogg"], 1.0],
		["gun_tracer", "corsair.turret", "wep_hullbreaker_turret_w4b",
			["wep_hullbreaker_turret_w4b_t3.ogg", "wep_hullbreaker_turret_w4b_t4.ogg"], 1.0],
	]
	for spec in new_routes:
		var cname: String = spec[0]
		var vname: String = spec[1]
		var skey: String = spec[2]
		var want_files: Array = spec[3]
		var want_rate: float = float(spec[4])
		var branch: Dictionary = s.cues[cname]["variants"].get(vname, {})
		_check(bool(branch.get("replace", false)) and _has_layer(branch, skey),
			"Wave 4B %s:%s wires dedicated set %s" % [cname, vname, skey])
		if not branch.get("layers", []).is_empty():
			_check(is_equal_approx(float(branch["layers"][0].get("r", 0.0)), want_rate),
				"Wave 4B %s:%s plays at native rate %.2f" % [cname, vname, want_rate])
		_check(index.get(skey, []) == want_files, "Wave 4B set %s indexes exact approved takes" % skey)
	_check(_has_layer(s.cues["gun_tracer"]["variants"]["corsair.autocannon"], "wep_hullbreaker_junk_gun"),
		"Wave 4B keeps corsair.autocannon on wep_hullbreaker_junk_gun while corsair.turret uses its own set")

	# Replaced shield sets removed misplaced Chorus-named takes cleanly.
	for old_file in ["shield_hit_chorus_waveh_t1.ogg", "shield_hit_chorus_waveh_t4.ogg"]:
		_check(not FileAccess.file_exists("res://audio/clips/" + old_file),
			"Wave 4B removed misplaced shield file " + old_file)
	_check(index.get("shield_hit_sunward_waveh", []) == ["shield_hit_sunward_w4b_t3.ogg"],
		"Wave 4B shield_hit_sunward_waveh uses shield_hit_sunward_w4b_t3.ogg")
	_check(index.get("shield_hit_glasswright_waveh", []) == ["shield_hit_glasswright_w4b_t4.ogg"],
		"Wave 4B shield_hit_glasswright_waveh uses shield_hit_glasswright_w4b_t4.ogg")

	# All 29 multi-take top-up rows append approved Wave 4B take(s) alongside existing live keeper(s).
	var topups := {
		"weapon_body_organic_waveh": "weapon_body_organic_w4b_t1.ogg",
		"weapon_body_crystal_waveh": "weapon_body_crystal_w4b_t1.ogg",
		"weapon_body_obsidian_waveh": "weapon_body_obsidian_w4b_t1.ogg",
		"boom_s_ithar_j1": "boom_s_ithar_w4b_t2.ogg",
		"boom_s_chorus_j1": "boom_s_chorus_w4b_t1.ogg",
		"boom_s_sunward_waveh": "boom_s_sunward_w4b_t1.ogg",
		"boom_s_directorate_waveh": "boom_s_directorate_w4b_t1.ogg",
		"boom_s_hullbreaker_waveh": "boom_s_hullbreaker_w4b_t2.ogg",
		"boom_l_ithar_j1": "boom_l_ithar_w4b_t1.ogg",
		"death_chorus_rupture": "boom_l_chorus_w4b_t1.ogg",
		"boom_l_sunward_waveh": "boom_l_sunward_w4b_t1.ogg",
		"boom_l_hullbreaker_waveh": "boom_l_hullbreaker_w4b_t3.ogg",
		"boom_l_eclipse_waveh": "boom_l_eclipse_w4b_t1.ogg",
		"wep_ithar_pulsar_waveh_more": "wep_ithar_pulsar_w4b_t2.ogg",
		"wep_eclipse_gsentry": "wep_eclipse_gsentry_w4b_t1.ogg",
		"wep_eclipse_gsentry_more_f3": "wep_eclipse_gsentry_w4b_t2.ogg",
		"hit_heavy_bio_waveh": "hit_heavy_bio_w4b_t2.ogg",
		"hit_heavy_glass_waveh": "hit_heavy_glass_w4b_t1.ogg",
		"imp_patter_hull": "imp_patter_hull_w4b_t1.ogg",
		"imp_patter_shield": "imp_patter_shield_w4b_t1.ogg",
		"shield_hit_directorate_waveh": "shield_hit_directorate_w4b_t1.ogg",
		"shield_hit_hullbreaker_waveh": "shield_hit_hullbreaker_w4b_t2.ogg",
		"salvo_tail_waveh": "salvo_tail_w4b_t1.ogg",
		"torp_charge_heavy_rocket_waveh": "torp_charge_heavy_rocket_w4b_t2.ogg",
		"torp_charge_star_waveh": "torp_charge_star_w4b_t3.ogg",
		"hit_glance_metal_waveh": "hit_glance_metal_w4b_t3.ogg",
		"hit_glance_bio_waveh": "hit_glance_bio_w4b_t2.ogg",
		"hit_glance_obsidian_waveh": "hit_glance_obsidian_w4b_t3.ogg",
		"dmg_turret_knockout": "dmg_turret_knockout_w4b_t1.ogg",
		"dmg_shield_burnout": "dmg_shield_burnout_w4b_t2.ogg",
	}
	for skey in topups:
		var added: String = topups[skey]
		var files: Array = index.get(skey, [])
		_check(files.size() >= 2 and added in files and not str(files[0]).contains("_w4b_"),
			"Wave 4B top-up %s keeps original keeper and appends %s" % [skey, added])

	# All 13 keep_current / omitted rows remain untouched with zero Wave 4B files.
	for kept_set in [
		"hit_heavy_deathless_j1", "ionCharge", "lance_charge_directorate_waveh",
		"lance_charge_glasswright_waveh", "lance_charge_deathless_nlance_j1", "whoosh",
		"wep_torp_eject", "torp_charge_rocket_waveh", "wep_eclipse_gauss_charge",
		"hit_glance_glass_waveh", "dmg_breach_vent", "dmg_breach_shear_metal", "dmg_engine_fail_long",
	]:
		var files: Array = index.get(kept_set, [])
		_check(not files.is_empty() and files.all(func(f): return not str(f).contains("_w4b_")),
			"Wave 4B preserved keep_current set %s stays untouched" % kept_set)


# Mono samples of the first `seconds` of a clip, at the mixer's rate.
func _decode(st: AudioStream, seconds: float) -> PackedFloat32Array:
	var playback := st.instantiate_playback()
	playback.start()
	var out := PackedFloat32Array()
	for frame in playback.mix_audio(1.0, int(seconds * AudioServer.get_mix_rate())):
		out.append((frame.x + frame.y) * 0.5)
	playback.stop()
	return out


# Mean square of each 10 ms.
func _blocks(samples: PackedFloat32Array) -> Array:
	var size := int(AudioServer.get_mix_rate() * 0.01)
	var out := []
	for start in range(0, samples.size() - size + 1, size):
		var sum := 0.0
		for i in size:
			sum += samples[start + i] * samples[start + i]
		out.append(sum / size)
	return out


# Issue 4399 (playtest 8, note_028): the Prism lance was one held chord that hummed 1.3 s over its own hit. A crystal strike now
# leads, and the chord under it ends with the 0.45 s beam.
func _check_prism_lance_4399(s: Sfx, index: Dictionary) -> void:
	var cue: Dictionary = s.cues["lance_choir"]
	var layers: Array = cue["variants"]["ithar.pulsar"]["layers"]
	_check(layers.size() == 2 and str(layers[0]["s"]) == "wep_ithar_shard" and str(layers[1]["s"]) == "wep_ithar_pulsar_waveh_more",
		"the Prism lance layers a crystal strike over its chord")
	if layers.size() != 2:
		return
	var span := float(layers[1].get("span", 0.0))
	_check(span > 0.0 and span <= 0.45 and not layers[0].has("span"), "the chord ends with the beam (%.2f s) and the strike keeps its own tail" % span)
	_check(float(layers[0]["g"]) > float(layers[1]["g"]), "the strike is louder than the chord")
	for spec in [["wep_ithar_shard", true], ["wep_ithar_pulsar_waveh_more", false]]:
		for i in s.clips[spec[0]].size():
			var blocks := _blocks(_decode(s.clips[spec[0]][i], 1.5))
			var top: float = blocks.max()
			var last := 0
			for b in blocks.size():
				if blocks[b] > top * 0.01:
					last = b
			# A blow is 20 dB down within the beam. A held chord is not, which is why it needs the span.
			_check((last * 0.01 <= 0.45) == spec[1], "%s take %d is %s (20 dB down after %.2f s)" % [spec[0], i, "a blow" if spec[1] else "a held chord", last * 0.01])
	for take in 4:
		var spans := s._layers("lance_choir", cue, "ithar.pulsar", take).map(func(l): return float(l.get("span", 0.0)))
		_check(spans == [0.0, span], "Prism lance take %d carries the span on the chord only (%s)" % [take, str(spans)])
	s.stop_all()
	s.lance(false, "glasswrights", Vector3.ZERO, 0.0, func(_t: float, f: Callable) -> void: f.call(), [], "pulsar")
	var voices: Array = s.by_cue.get("lance_choir", [])
	_check(voices.size() == 1, "the Prism lance fires one voice")
	if voices.size() == 1:
		var fades: Array = voices[0]["layer_fade_at"]
		_check(fades[0] == INF and is_equal_approx(float(fades[1]) - float(voices[0]["start"]), span - WeaponMix.BODY_FADE),
			"the playing chord starts its fade in time to end with the beam")
		var life := float(voices[0]["end"]) - float(voices[0]["start"])
		_check(life < 1.1, "the voice is freed with the strike's tail, not held for the 1.6 s chord (%.2f s)" % life)
	s.stop_all()

	# The charge has no trim table, so its takes must match in the files, over the part the game plays.
	var charge := "lance_charge_glasswright_waveh"
	_check(index.get(charge, []) == range(1, 5).map(func(n): return "%s_t%d.ogg" % [charge, n]), "the Glasswright lance charge has its four approved takes")
	var played := float(s.cues["lance_charge"]["variants"]["ithar.pulsar"]["duration"])
	var levels := []
	for st in s.clips[charge]:
		var blocks := _blocks(_decode(st, played))
		levels.append(10.0 * log(blocks.reduce(func(a, b): return a + b, 0.0) / blocks.size()) / log(10.0))
	_check(levels.max() - levels.min() <= 1.0, "the four charge takes play within 1 dB of each other (%s)" % str(levels))


# Decode through the live looping stream, including the resampler's few frames of latency.
func _terrain_seam(st: AudioStreamOggVorbis, label: String) -> void:
	var frames := roundi(st.get_length() * AudioServer.get_mix_rate())
	var playback := st.instantiate_playback()
	playback.start()
	var pcm := playback.mix_audio(1.0, frames + 16)
	playback.stop()
	var seam := 0.0
	var internal := 0.0
	for i in range(16, pcm.size()):
		var step := (pcm[i] - pcm[i - 1]).abs()
		if absi(i - frames) <= 8:
			seam = maxf(seam, maxf(step.x, step.y))
		elif i < frames:
			internal = maxf(internal, maxf(step.x, step.y))
	_check(pcm.size() == frames + 16 and seam < internal and seam < db_to_linear(-45.0) and _peak(pcm) < db_to_linear(-0.5),
		"%s wrap %.1f dBFS below internal steps %.1f dBFS" % [label, linear_to_db(seam), linear_to_db(internal)])


func _check_engines_and_bodies(s: Sfx, index: Dictionary) -> void:
	var anchor := func() -> Vector3: return Vector3(10.0, 0.0, 0.0)
	var fingerprints := {}
	var starts := []
	for fac in FACTIONS:
		for is_craft in [false, true]:
			var vname: String = ("craft." if is_craft else "") + fac
			var vdict: Dictionary = s.cues["engine"]["variants"].get(vname, {})
			_check(not vdict.is_empty() and bool(vdict.get("replace", false)), "engine:%s replace variant exists" % vname)
			var skey := str(vdict["layers"][0]["s"])
			var files: Array = index.get(skey, [])
			_check(not files.is_empty(), "engine:%s has indexed files" % vname)
			var raw_stream: AudioStream = s.clips[skey][0]
			_check(raw_stream is AudioStreamOggVorbis and raw_stream.get_length() > 0.5,
				"engine:%s opens valid Ogg with length %.2f s" % [vname, raw_stream.get_length() if raw_stream != null else 0.0])

			var tag := "hi_eng_" + vname
			s.move_engine(tag, anchor, fac, 0.34 if is_craft else 0.75, false, is_craft)
			var voices: Array = s.by_cue.get("engine", []).filter(func(v): return v.tag == tag)
			_check(voices.size() == 1, "engine:%s starts one voice" % vname)
			if voices.size() == 1:
				var p: AudioStreamPlayer3D = voices[0]["players"][0]
				var st := p.stream as AudioStreamOggVorbis
				_check(p.playing and p.bus == &"engines", "engine:%s plays on engines bus" % vname)
				_check(st != null and st.loop and is_zero_approx(st.loop_offset) and st.get_length() > 0.5,
					"engine:%s loops cleanly over positive length" % vname)
				_check(st == s._loop_copies.get(raw_stream), vname + " plays its own approved recording")
				var playback := st.instantiate_playback()
				playback.start()
				var samples := playback.mix_audio(1.0, roundi(st.get_length() * AudioServer.get_mix_rate()))
				playback.stop()
				var peak := _peak(samples)
				_check(peak > 0.001 and peak < 1.0, "%s engine peak %.4f" % [vname, peak])
				var fingerprint := hash(samples)
				_check(not fingerprints.has(fingerprint), vname + " has a distinct decoded loop")
				fingerprints[fingerprint] = vname
				starts.append([p, p.volume_db, tag, linear_to_db(voices[0].base[0])])
				var base_rate := float(Sfx.ENGINE_RATES[fac])
				var lo := base_rate * (1.0 - float(s.cues["engine"]["spj"]) - 0.01)
				var hi := base_rate * (1.0 + float(s.cues["engine"]["spj"]) + 0.01)
				_check(p.pitch_scale >= lo and p.pitch_scale <= hi,
					"engine:%s applies faction rate %.2f (got %.3f)" % [vname, base_rate, p.pitch_scale])
	await process_frame
	await create_timer(0.10).timeout
	for start in starts:
		var player: AudioStreamPlayer3D = start[0]
		_check(player.playing and player.volume_db > start[1] + 0.5 and player.volume_db < start[3] - 0.5,
			start[2] + " ramps smoothly during 0.25 s engine attack")
	await create_timer(Sfx.ENGINE_ATTACK_S).timeout
	for start in starts:
		var player: AudioStreamPlayer3D = start[0]
		_check(player.playing and is_equal_approx(player.volume_db, start[3])
			and is_equal_approx(player.volume_db - start[1], 24.0), start[2] + " fades to its gain once")
		s.stop_tag(start[2], false) # battle._play_move releases a burn with a fade
		_check(player.playing and not player.is_queued_for_deletion(), start[2] + " avoids a hard cut")
	await create_timer(0.14).timeout
	_check(starts.all(func(row): return is_instance_valid(row[0]) and row[0].playing),
		"all 12 engine fades stay active mid-release during 0.35 s fade")
	await create_timer(Sfx.ENGINE_RELEASE_S).timeout
	_check(starts.size() == 12 and starts.all(func(row): return not is_instance_valid(row[0]))
		and s.by_cue.get("engine", []).is_empty(), "all 12 fades retire their players")

	# All 4 weapon body sets open non-null positive-length streams and resolve per faction on heavy bands.
	var unique_bodies := {}
	for fac in FACTIONS:
		var bset: String = BODY_SETS[fac]
		unique_bodies[bset] = true
		_check(WeaponMix.body_set("hit", "", fac) == bset, "WeaponMix maps %s to body %s" % [fac, bset])
		var heavy_layers := s._mixed_layers("hit", s.cues["hit"], "", Weight.hit(Weight.fire("lance"), Weight.Severity.HEAVY), fac)
		_check(heavy_layers.any(func(l): return l["st"] in s.clips[bset]),
			"heavy hit on %s attaches body set %s" % [fac, bset])
	for bset in unique_bodies:
		var files: Array = index.get(bset, [])
		_check(not files.is_empty(), "body set %s is indexed" % bset)
		for fname in files:
			var st: AudioStream = Sfx._load("res://audio/clips/" + str(fname))
			_check(st != null and st.get_length() > 0.2, "body clip %s loads with positive length" % str(fname))

	# First-turn ambient battle bed, bridge bed, and terrain beds all open non-null looping streams.
	s.ambient_start()
	s.terrain_bed("evt_gravity_well")
	s.terrain_bed("evt_nebula_bed")
	for bed_key in ["ambient_bed", "evt_gravity_well", "evt_nebula_bed"]:
		var bed: AudioStreamPlayer = s._terrain_beds.get(bed_key)
		var st := bed.stream as AudioStreamOggVorbis if bed != null else null
		_check(bed != null and bed.playing and bed.bus == &"ambient" and st != null and st.loop and st.get_length() > 1.0,
			bed_key + " starts a looping stream on ambient bus")
		if st != null and bed_key != "ambient_bed":
			_terrain_seam(st, bed_key)
	var bridge_st := s._amb.stream as AudioStreamOggVorbis if s._amb != null else null
	_check(s._amb != null and s._amb.playing and s._amb.bus == &"ambient" and bridge_st != null and bridge_st.loop and bridge_st.get_length() > 1.0,
		"bridge layer (amb_bridge_bed_0.ogg) loops on ambient bus")
	var active_beds := []
	for bed_key in ["ambient_bed", "evt_gravity_well", "evt_nebula_bed"]:
		active_beds.append(s._terrain_beds.get(bed_key))
	s.stop_all()
	_check(s._terrain_beds.is_empty() and s._late_beds.is_empty()
		and active_beds.all(func(p): return p != null and not p.playing and p.is_queued_for_deletion()),
		"stop_all stops and retires all terrain and opening beds immediately")
	s.ambient_stop()


func _check_music_2485_and_bus(m: Music, pre_music_db: float) -> void:
	var stems := _read_json("res://music/stem_pairs.json")
	var pairs: Dictionary = stems.get("pairs", {})
	var map_loops: Dictionary = stems.get("map_loops", {})
	var overrides: Dictionary = stems.get("gain_overrides_db", {})
	var tracks: Dictionary = m.man.get("tracks", {})

	# Bus routing survives main.gd init order (Music first, Sfx second).
	var mb := AudioServer.get_bus_index("music")
	var md := AudioServer.get_bus_index("music_duck")
	_check(mb > md and md > 0, "music bus (%d) sits after music_duck (%d) after Master (0)" % [mb, md])
	_check(AudioServer.get_bus_send(mb) == &"music_duck", "music bus sends to music_duck even when Music starts before Sfx")
	_check(AudioServer.get_bus_send(md) == &"Master", "music_duck sends to Master")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(mb), pre_music_db),
		"inserting music_duck preserves Music volume (%.2f vs %.2f dB)" % [AudioServer.get_bus_volume_db(mb), pre_music_db])
	for p in [m._calm, m._hot, m._bed, m._sting]:
		_check(p.bus == &"music", "music player node routes to music bus")

	# All 6 faction pairs (Loop A + Loop B) + boss pair.
	for key in FACTIONS + ["boss"]:
		var norm_pairs: Array = Music._normalize_pairs(pairs.get(key))
		var expected_pairs := 1 if key == "boss" else 2
		_check(norm_pairs.size() == expected_pairs,
			"%s stem pairs present (expected %d, got %d)" % [key, expected_pairs, norm_pairs.size()])
		var pair_streams: Array = []
		for pair in norm_pairs:
			_check(pair is Array and (pair as Array).size() == 2, "stem pair entry valid for " + key)
			if not (pair is Array) or (pair as Array).size() != 2:
				continue
			var calm_id := str(pair[0])
			var full_id := str(pair[1])
			var calm_st := m._stream(calm_id, true) as AudioStreamOggVorbis
			var full_st := m._stream(full_id, true) as AudioStreamOggVorbis
			_check(calm_st != null and calm_st.loop and is_zero_approx(calm_st.loop_offset) and calm_st.get_length() > 10.0,
				calm_id + " loads valid looping calm stem")
			_check(full_st != null and full_st.loop and is_zero_approx(full_st.loop_offset) and full_st.get_length() > 10.0,
				full_id + " loads valid looping full stem")
			if calm_st != null and full_st != null:
				_check_signal(calm_st, calm_id)
				_check_signal(full_st, full_id)
				_check(absf(calm_st.get_length() - full_st.get_length()) < 0.01,
					calm_id + " and " + full_id + " share exact loop length")
				pair_streams.append([calm_st, full_st])

		m.play_battle("voidsworn", "chorus" if key == "boss" else key, key == "boss")
		var matched_pair := pair_streams.any(func(ps): return m._calm.stream == ps[0] and m._hot.stream == ps[1])
		_check(m._stem_pair and m._calm.playing and m._hot.playing and matched_pair
			and m._calm.bus == &"music" and m._hot.bus == &"music",
			key + " starts aligned calm+full stem pair on music bus")
		_check(m._bed.stream == null and not m._bed.playing, key + " suppresses legacy faction bed")

	# All 3 sector map loops.
	for sector in [1, 2, 3]:
		var lid := str(map_loops.get(str(sector), ""))
		_check(lid != "" and tracks.has(lid), "2485 map loop wired for sector %d (%s)" % [sector, lid])
		var st := m._stream(lid, true) as AudioStreamOggVorbis
		_check(st != null and st.loop and is_zero_approx(st.loop_offset) and st.get_length() > 10.0,
			lid + " loads valid looping map stem")
		if st != null:
			_check_signal(st, lid)
		m.play_map(sector)
		_check(m._single != null and m._single.playing and m._single.bus == &"music"
			and str(m._single.get_meta("id", "")) == lid, "sector %d plays %s on music bus" % [sector, lid])

	# All 3 Issue 3115 battle end stings + -5.0 dB gain overrides.
	for sid in ["sting_victory", "sting_champion", "sting_lose"]:
		var st := m._stream(sid, false) as AudioStreamOggVorbis
		_check(st != null and not st.loop and st.get_length() > 5.0, sid + " loads valid one-shot sting")
		if st != null:
			_check_signal(st, sid)
		_check(is_equal_approx(float(overrides.get(sid, 0.0)), -5.0), sid + " keeps -5.0 dB gain override")


func _check_bus_priority_and_ducking(s: Sfx, m: Music) -> void:
	# Verify full programmatic 12-bus graph and strictly descending send order.
	var expected_sends := {
		"music_duck": "Master",
		"music": "music_duck",
		"sfx": "Master",
		"battle_sfx": "sfx",
		"death": "sfx",
		"ui": "sfx",
		"weapons": "battle_sfx",
		"impacts": "battle_sfx",
		"explosions": "battle_sfx",
		"ambient": "battle_sfx",
		"engines": "battle_sfx",
	}
	for bus_name in expected_sends:
		var bi := AudioServer.get_bus_index(bus_name)
		var target := str(expected_sends[bus_name])
		var ti := AudioServer.get_bus_index(target)
		_check(bi > 0 and ti >= 0 and bi > ti, "bus %s (%d) sends down-graph to %s (%d)" % [bus_name, bi, target, ti])
		_check(str(AudioServer.get_bus_send(bi)) == target, "bus %s routes to %s" % [bus_name, target])

	# Effects chain: Master hard limiter only; battle_sfx HPF + compressor; engines and ambient dry (no reverb).
	_check(AudioServer.get_bus_effect_count(0) == 1 and AudioServer.get_bus_effect(0, 0) is AudioEffectHardLimiter,
		"Master carries only the safety hard limiter")
	var lim := AudioServer.get_bus_effect(0, 0) as AudioEffectHardLimiter
	_check(lim != null and is_equal_approx(lim.ceiling_db, -1.0), "Master limiter ceiling is -1.0 dB")
	var bidx := AudioServer.get_bus_index("battle_sfx")
	var hpf := AudioServer.get_bus_effect(bidx, 0) as AudioEffectHighPassFilter
	var comp := AudioServer.get_bus_effect(bidx, 1) as AudioEffectCompressor
	_check(hpf != null and is_equal_approx(hpf.cutoff_hz, Sfx.BATTLE_HPF_HZ), "battle_sfx HPF cuts at 24 Hz")
	_check(comp != null and is_equal_approx(comp.threshold, -10.0) and is_equal_approx(comp.ratio, 2.2)
		and comp.attack_us >= 20000.0 and comp.release_ms <= 120.0,
		"battle_sfx compressor keeps punchy -10 dB / 2.2:1 / >=20 ms attack / <=120 ms release settings")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("weapons")) == 0, "weapons bus stays dry (no hall reverb)")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("impacts")) == 0, "impacts bus stays dry (no hall reverb)")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("engines")) == 0, "engines bus stays dry (no reverb mud)")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("ambient")) == 0, "ambient bus stays dry")

	# Default player gain staging: weapons, impacts, and engines sit cleanly above music and ambient.
	s.set_on(true)
	s.set_volume(0.8)
	s.set_effects_volume(1.0)
	s.set_tactical_volume(1.0)
	m.set_on(true)
	m.set_volume(0.7)
	m.set_master(0.8)
	s._process(0.016)
	var net_weapons := _net_bus_db("weapons")
	var net_impacts := _net_bus_db("impacts")
	var net_engines := _net_bus_db("engines")
	var net_ambient := _net_bus_db("ambient")
	var net_music := _net_bus_db("music")
	var net_death := _net_bus_db("death")
	_check(is_equal_approx(net_weapons, net_impacts) and net_weapons >= net_engines,
		"weapons and impacts match and sit at or above engines (w=%.2f i=%.2f e=%.2f dB)" % [net_weapons, net_impacts, net_engines])
	# Issue 5048 (Card 2A): calibrated sfx (-3.10 dB) + EFFECTS_LIFT_DB (+0.5 dB) puts weapons/impacts at -2.60 dB
	# (+0.96 dB over -3.56 dB music with MUSIC_LIFT_DB +4.5 dB) and engines at -4.54 dB (-0.98 dB vs music bus gain)
	# so live combat effects land ~4.7 LU over music (center of the 3 to 6 LU window).
	_check(net_weapons - net_music >= 0.9, "weapons bus sits above music bus at Card 2A defaults (%.2f vs %.2f dB)" % [net_weapons, net_music])
	_check(net_impacts - net_music >= 0.9, "impacts bus sits above music bus at Card 2A defaults (%.2f vs %.2f dB)" % [net_impacts, net_music])
	_check(net_engines - net_music >= -1.1 and is_equal_approx(net_engines, net_weapons + linear_to_db(float(Sfx.BUSES["engines"]))),
		"engines bus holds calibrated Card 2A balance beside music at defaults (%.2f vs %.2f dB)" % [net_engines, net_music])
	_check(net_weapons - net_ambient >= 10.0, "weapons and engines clear ambient bed by >= 10 dB (%.2f vs %.2f dB)" % [net_weapons, net_ambient])
	_check(net_death >= net_weapons, "death bus sits at or above weapons bus (%.2f vs %.2f dB)" % [net_death, net_weapons])
	# The same master change must reach each path exactly once, including music during a handoff.
	s.set_volume(0.4)
	m.set_master(0.4)
	var delta_db := linear_to_db(pow(0.5, 1.6))
	var before_map := {"weapons": net_weapons, "impacts": net_impacts, "engines": net_engines, "death": net_death, "music": net_music}
	for bus in ["weapons", "impacts", "engines", "death", "music"]:
		var before: float = before_map[bus]
		_check(is_equal_approx(_net_bus_db(bus) - before, delta_db), bus + " applies master gain once")
	s.set_volume(0.8)
	m.set_master(0.8)

	# Explosion ducking lowers ambient bed without ducking weapons or engines, and stop_all() restores it.
	var amb_before := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ambient"))
	var wep_before := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("weapons"))
	var eng_before := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("engines"))
	_check(is_equal_approx(amb_before, linear_to_db(float(Sfx.BUSES["ambient"]))),
		"ambient bus starts unducked at %.2f dB (got %.2f dB)" % [linear_to_db(float(Sfx.BUSES["ambient"])), amb_before])
	s.play("boom_l", {"pos": Vector3.ZERO})
	s._process(0.016)
	var amb_after := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ambient"))
	_check(amb_after <= amb_before - 10.0, "boom_l ducks ambient bus by >= 10 dB (%.2f -> %.2f dB)" % [amb_before, amb_after])
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("weapons")), wep_before),
		"explosion ambient duck leaves weapons bus alone")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("engines")), eng_before),
		"explosion ambient duck leaves engines bus alone")
	s.stop_all()
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ambient")), amb_before),
		"stop_all restores ambient bus after explosion duck")

	# Core-flash ducking lowers battle_sfx and music_duck while keeping death and ui buses clear;
	# capital quiet hold lowers battle_sfx, death, and music_duck while leaving sfx and ui unattenuated.
	var battle_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx"))
	var death_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death"))
	var ui_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ui"))
	var sfx_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("sfx"))
	s.mix_duck(-9.0, 0.5)
	await _settle()
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx")), battle_base - 9.0),
		"core-flash duck lowers battle_sfx by 9 dB")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck")), -9.0),
		"core-flash duck lowers music_duck by 9 dB")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death")), death_base)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ui")), ui_base),
		"core-flash duck leaves death and ui buses clear")
	s.quiet(-26.0, 0.35)
	await _settle()
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx")), battle_base - 26.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death")), death_base - 26.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck")), -26.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("sfx")), sfx_base)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ui")), ui_base),
		"capital quiet hold ducks battle_sfx, death, and music_duck by 26 dB while leaving sfx and ui clear")
	s.stop_all()

	# Heavy fire saturation: all 12 faction+craft engine loops survive a full 64-voice gun/explosion storm,
	# and higher-priority combat cues outrank pri-0 cooling tails in the one-shot pool.
	_check(s.max_voices == 64, "5030 desktop one-shot voice pool is 64 (got %d)" % s.max_voices)
	var anchor := func() -> Vector3: return Vector3.ZERO
	for fac in FACTIONS:
		s.move_engine("storm_ship_" + fac, anchor, fac, 0.75, false, false)
		s.move_engine("storm_craft_" + fac, anchor, fac, 0.34, false, true)
	_check((s.by_cue.get("engine", []) as Array).size() == 12, "all 12 faction and craft engine loops start together")

	# Fill the 64-voice one-shot pool starting with low-priority pri=0 cues, then flood with guns, lances, torps, and breaks.
	for cue_name in ["chunk_cool", "patter_hull", "patter_shield", "hit_debris_settle", "shot_pass_by", "acid_sizzle"]:
		for i in int(s.cues[cue_name]["max"]):
			s.last.clear()
			s.play(cue_name, {"pos": Vector3(200.0 + float(i) * 10.0, 0.0, 0.0), "duration": 2.0})
	var pri0_before: int = s.active.filter(func(v): return int(v["pri"]) == 0).size()
	_check(pri0_before > 0, "pri-0 voices enter the one-shot pool (%d)" % pri0_before)

	for cue_name in ["gun_shell", "gun_las", "gun_plasma", "gun_rail", "gun_needle", "gun_spine",
			"gun_flak", "gun_tracer", "lance", "torp", "hit", "hit_heavy", "shield", "shield_break", "boom_l", "boom_m", "boom_s"]:
		for i in int(s.cues[cue_name]["max"]):
			s.last.clear()
			s.play(cue_name, {"pos": Vector3(float(i) * 5.0, 0.0, 0.0), "duration": 2.0})
	_check(s.active.size() == s.max_voices, "heavy fire saturates all 64 one-shot voice slots (%d)" % s.active.size())
	var pri0_after: int = s.active.filter(func(v): return int(v["pri"]) == 0).size()
	var hi_pri_alive: int = s.active.filter(func(v): return int(v["pri"]) >= 2).size()
	_check(pri0_after == 0, "guns and explosions evict all pri-0 voices under full saturation (%d -> %d)" % [pri0_before, pri0_after])
	_check(hi_pri_alive >= 6, "high-priority shield breaks and explosions stay alive under saturation (%d)" % hi_pri_alive)

	# Before prefetch completes an alert can win admission but have no playable recording.
	var ready := s.clips
	s.clips = ready.duplicate()
	s.clips.erase("ui_alert_bell")
	s.play("ui_alert")
	_check(s.active.size() == s.max_voices and not s.last.has("ui_alert"),
		"an unavailable alert cannot steal a combat voice or block its own retry")
	s.clips = ready

	var alerts := ["evt_hull_alarm", "ui_alert", "ui_command_issue", "ui_your", "ui_enemy", "ui_round",
		"ui_ship_lost", "shield_break", "death_run", "death_vent", "death_crack", "wreck"]
	for key in alerts:
		s.last.clear()
		s.play(key, {"duration": 2.0, "tag": "alert"})
	for key in ["gun_shell", "hit", "gun_las", "gun_tracer", "gun_rail", "gun_flak", "hit_heavy"]:
		for i in int(s.cues[key].max):
			s.last.clear()
			s.play(key, {"duration": 2.0})
	for key in alerts:
		_check(s.cues[key].pri > s.cues.gun_shell.pri and s.active.any(func(v): return v.name == key and v.tag == "alert"),
			key + " enters a full pool and survives sustained fire")
	_check(s.active.size() == s.max_voices, "alerts replace voices within the cap")

	# A new pri-0 request cannot evict guns or explosions once the pool is saturated by pri >= 1 voices.
	s.last.clear()
	s.play("chunk_cool", {"pos": Vector3.ZERO, "duration": 2.0})
	_check((s.by_cue.get("chunk_cool", []) as Array).is_empty(),
		"a pri-0 cooling voice cannot steal a slot from active guns/explosions")

	var engines_alive: Array = s.by_cue.get("engine", [])
	_check(engines_alive.size() == 12 and engines_alive.all(func(v): return v["players"][0].playing),
		"all 12 faction and craft engine loops stay playing under full 64-voice heavy fire")
	s.stop_all()

	# Issue 5030: priority stratification 0..4, looped death_bed 0.35 s steal fade, and hero ceilings under 64-voice load.
	_check(s.cues.values().all(func(c): return int(c["pri"]) >= 0 and int(c["pri"]) <= 4),
		"5030 every cue priority is stratified in 0..4")
	_check(int(s.cues["patter_hull"]["pri"]) == 0 and int(s.cues["gun_shell"]["pri"]) == 1
		and int(s.cues["lance"]["pri"]) == 2 and int(s.cues["torp"]["pri"]) == 2 and int(s.cues["hit_heavy"]["pri"]) == 2
		and int(s.cues["boom_m"]["pri"]) == 3 and int(s.cues["evt_ram_impact"]["pri"]) == 3
		and int(s.cues["boom_l"]["pri"]) == 4 and int(s.cues["bass_drop"]["pri"]) == 4 and int(s.cues["shield_break"]["pri"]) == 4,
		"5030 stratified priority tiers 0..4 match spec")
	_check(is_equal_approx(Sfx.DEATH_BED_STEAL_FADE_S, 0.35) and is_equal_approx(Sfx.STEAL_FADE_S, 0.06),
		"5030 looped death_bed steal fade is 0.35 s while one-shots keep 0.06 s")
	s.play("death_bed", {"pos": Vector3.ZERO, "duration": 4.0, "death": true})
	s.play("death_bed", {"pos": Vector3(10.0, 0.0, 0.0), "duration": 4.0, "death": true})
	var stolen_bed: AudioStreamPlayer3D = s.by_cue["death_bed"][0]["players"][0]
	s.play("death_bed", {"pos": Vector3(20.0, 0.0, 0.0), "duration": 4.0, "death": true})
	await create_timer(0.14).timeout
	_check(is_instance_valid(stolen_bed) and stolen_bed.playing, "5030 stolen looped death_bed stays active mid-fade at 140 ms")
	await create_timer(0.28).timeout
	_check(not is_instance_valid(stolen_bed), "5030 stolen looped death_bed frees after 0.35 s fade")
	s.stop_all()

	var bass_heard: Array = []
	var count_bass := func(cname: String, _o: Dictionary) -> void:
		if cname == "bass_drop":
			bass_heard.append(cname)
	s.cue_started.connect(count_bass)
	s.play("bass_drop", {"pos": Vector3.ZERO, "death": true})
	s.play("bass_drop", {"pos": Vector3(30.0, 0.0, 0.0), "death": true})
	await create_timer(float(s.cues["bass_drop"]["defer"]) + 0.1).timeout
	s.cue_started.disconnect(count_bass)
	_check(bass_heard.size() == 2, "5030 two rapid capital bass_drop calls stagger and both fire (%d)" % bass_heard.size())
	s.stop_all()

	var noop_sched := func(_at: float, _fn: Callable) -> void: pass
	for i in 6:
		s.impact("torp", "meridian", Vector3(float(i) * 40.0, 0.0, 0.0), Weight.Severity.HEAVY, noop_sched, "sunward", "torp")
	_check((s.by_cue.get("hit_heavy", []) as Array).size() == 6,
		"5030 six simultaneous hit_heavy impacts fire cleanly without drop (%d)" % (s.by_cue.get("hit_heavy", []) as Array).size())
	s.stop_all()

	for cue_name in ["patter_hull", "patter_shield", "hit_debris_settle", "chunk_cool",
			"gun_shell", "gun_las", "gun_plasma", "gun_needle", "gun_spine", "gun_flak", "gun_tracer", "gun_glob",
			"hit", "hit_las", "hit_plasma", "hit_rail", "hit_wet", "hit_glass", "shield"]:
		for i in int(s.cues[cue_name]["max"]):
			if s.active.size() >= s.max_voices:
				break
			s.last.clear()
			s.play(cue_name, {"pos": Vector3.ZERO, "duration": 2.0})
	_check(s.active.size() == 64, "5030 pri 0/1 pool fills all 64 slots (%d)" % s.active.size())
	for spec in [["bass_drop", 2], ["shield_break", 4], ["lance", 2], ["torp", 2]]:
		for i in int(spec[1]):
			s.last.clear()
			s.play(str(spec[0]), {"pos": Vector3(float(i) * 15.0, 0.0, 0.0), "duration": 2.0, "tag": "hero_5030"})
	for cue_name in ["patter_hull", "chunk_cool", "gun_shell", "gun_las", "hit"]:
		for i in int(s.cues[cue_name]["max"]):
			s.last.clear()
			s.play(cue_name, {"pos": Vector3.ZERO, "duration": 2.0})
	for spec in [["bass_drop", 2], ["shield_break", 4], ["lance", 2], ["torp", 2]]:
		var kept: int = (s.by_cue.get(str(spec[0]), []) as Array).filter(func(v): return v.tag == "hero_5030").size()
		_check(kept == int(spec[1]), "5030 %s never starved or evicted by pri 0/1 chatter (%d/%d)" % [spec[0], kept, int(spec[1])])
	s.stop_all()


func _check_live_mix(s: Sfx, m: Music) -> void:
	# Measure the actual headless mixer, including the 3D listener, player gains and limiter.
	seed(3549)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(0, 0, 100)
	camera.make_current()
	m.play_map(1)
	m._process(Music.XFADE)
	var map := m._single
	m.play_battle("voidsworn", "chorus")
	m._process(Music.FADE_IN * 0.5)
	_check(map.playing and m._calm.playing and is_equal_approx(m._battle_gain, 0.5),
		"map and calm stem overlap through the handoff")
	m._process(Music.FADE_IN)
	_check(map.is_queued_for_deletion() and m._old.is_empty(), "the old map loop retires")
	var meters := {}
	for bus in ["engines", "weapons", "impacts", "death", "ui", "music", "Master"]:
		var meter := AudioEffectCapture.new()
		meter.buffer_length = 1.0
		AudioServer.add_bus_effect(AudioServer.get_bus_index(bus), meter)
		meters[bus] = meter
	for fac in FACTIONS:
		s.move_engine(fac, func(): return Vector3.ZERO, fac, 0.75, false)
	for cue in ["gun_shell", "gun_rail", "gun_las", "hit", "shield"]:
		s.play(cue, {"pos": Vector3.ZERO})
	s.play("ui_alert")
	var heavy: Dictionary = s.cues["boom_l"]
	_check(heavy.max == 4 and is_equal_approx(heavy.gap, 0.08) and float(heavy.defer) >= 0.4,
		"heavy breaks allow four simultaneous voices with an 80 ms gap and defer headroom")
	for i in 4:
		s.play("boom_l", {"pos": Vector3(i, 0, 0), "death": true})
	await create_timer(0.50).timeout
	_check(s.by_cue.get("boom_l", []).size() == 4, "four simultaneous death breaks overlap without dropping or stealing")
	for bus in meters:
		var meter: AudioEffectCapture = meters[bus]
		var bi := AudioServer.get_bus_index(bus)
		AudioServer.remove_bus_effect(bi, AudioServer.get_bus_effect_count(bi) - 1)
		var peak := _peak(meter.get_buffer(meter.get_frames_available()))
		print("Live ", bus, " peak %.2f dBFS" % linear_to_db(peak))
		if bus == "death":
			_check(peak > 0.0001 and peak < 4.0, "death bus carries live float signal without blowup under four breaks")
		else:
			_check(peak > 0.0001 and peak < 1.0, bus + " has live signal below full scale under fire")
		if bus == "Master":
			_check(peak <= db_to_linear(-0.99), "post-limiter mix stays below the -1 dB ceiling")
	# Issue 5048: ordinary hit + shield stayed strictly < 1.0 above; now bound the stacked hit + shield + shield_break
	# impacts peak tightly against the calibrated max_db lift over the old +3.0 dB clamp at unity distance.
	s.stop_all(true)
	await create_timer(0.05).timeout
	var sb_cue: Dictionary = s.cues["shield_break"]
	var sb_lead_db: float = linear_to_db(float(sb_cue["g"]) * float((sb_cue["layers"] as Array)[0]["g"]))
	var sb_band: String = str(WeaponMix.reference_band("shield_break", ""))
	var sb_trims: Array = sb_cue["take_gain_db"][""][sb_band]["boom_small_metal"] as Array
	var sb_max_trim_db: float = 0.0
	for trim_db in sb_trims:
		sb_max_trim_db = maxf(sb_max_trim_db, float(trim_db))
	var sb_lift_db: float = maxf(0.0, sb_lead_db + sb_max_trim_db - 3.0)
	var stack_cap: float = db_to_linear(sb_lift_db)
	var imp_meter := AudioEffectCapture.new()
	imp_meter.buffer_length = 1.0
	var imp_idx := AudioServer.get_bus_index("impacts")
	AudioServer.add_bus_effect(imp_idx, imp_meter)
	var master_meter := AudioEffectCapture.new()
	master_meter.buffer_length = 1.0
	AudioServer.add_bus_effect(0, master_meter)
	for cue in ["hit", "shield", "shield_break"]:
		s.play(cue, {"pos": Vector3.ZERO})
	await create_timer(0.35).timeout
	AudioServer.remove_bus_effect(imp_idx, AudioServer.get_bus_effect_count(imp_idx) - 1)
	AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)
	var imp_stack_peak := _peak(imp_meter.get_buffer(imp_meter.get_frames_available()))
	var master_stack_peak := _peak(master_meter.get_buffer(master_meter.get_frames_available()))
	print("Live impacts+shield_break peak %.2f dBFS (cap +%.2f dB)" % [linear_to_db(imp_stack_peak), sb_lift_db])
	_check(imp_stack_peak > 0.0001 and imp_stack_peak <= stack_cap,
		"impacts stack with unclipped shield_break stays within calibrated +%.2f dB lift (peak=%.3f <= %.3f)" % [
			sb_lift_db, imp_stack_peak, stack_cap])
	_check(master_stack_peak > 0.0001 and master_stack_peak <= db_to_linear(-0.99),
		"impacts stack post-limiter mix stays below the -1 dB ceiling")
	s.stop_all()
	camera.free()
	m.play_map(1)
	m._process(Music.XFADE)
	_check(not m._calm.playing and not m._hot.playing and m._single.playing,
		"campaign return stops both battle stems")


func _net_bus_db(bus_name: String) -> float:
	var total := 0.0
	var cur := bus_name
	for _step in 8:
		var idx := AudioServer.get_bus_index(cur)
		if idx <= 0:
			break
		total += AudioServer.get_bus_volume_db(idx)
		cur = str(AudioServer.get_bus_send(idx))
	return total
