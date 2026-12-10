extends SceneTree

# Issue 3549: headless verification of Wave H/I (Sound J1), Issue 3125, 6-faction engine loops,
# weapon body families, #2485 music stems, #3115 stings, and bus priority / ducking under fire.
# Complements gate3_check.gd without duplicating or weakening its Gate 3 / Wave H walk.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const Music := preload("res://music/music_player.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")

const WAVE_H_LIVE := "../contrib/opus/sound/wiring_waveh_live.json"
const WAVE_H_1202 := "../contrib/opus/sound/waveh_picks_ryan_1202.json"
const WAVE_I_WIRING := "../contrib/opus/sound/wiring_wavei.json"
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

	_check_wave_h_baseline(s, index)
	_check_wave_i_and_3125(s, index)
	_check_take_gain_coverage(s)
	_check_engines_and_bodies(s, index)
	_check_music_2485_and_bus(m, pre_music_db)
	_check_bus_priority_and_ducking(s, m)

	s.stop_all()
	s.ambient_stop()
	m.release()
	await create_timer(0.15).timeout
	s.free()
	m.free()
	await process_frame
	print("WAVE HI MIX CHECK ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _check_wave_h_baseline(s: Sfx, index: Dictionary) -> void:
	var live := _read_json(_repo_path(WAVE_H_LIVE))
	var picks1202 := _read_json(_repo_path(WAVE_H_1202))
	_check(live.get("wires") is Array, "wiring_waveh_live.json loads")
	_check(picks1202.get("picks") is Dictionary, "waveh_picks_ryan_1202.json loads")
	if not (live.get("wires") is Array):
		return

	var live_files := {}
	for row in live["wires"]:
		var key := str(row.get("set", ""))
		var indexed: Array = index.get(key, [])
		for src in row.get("sources", []):
			var fname := str(src.get("file", ""))
			var path := "res://audio/clips/" + fname
			_check(FileAccess.file_exists(path), "Wave H file exists on disk: " + fname)
			_check(fname in indexed, "Wave H file indexed under %s: %s" % [key, fname])
			var st: AudioStream = Sfx._load(path)
			_check(st != null and st.get_length() > 0.05, "Wave H stream loads with positive length: " + fname)
			live_files[fname] = true
	_check(live_files.size() == 91, "wiring_waveh_live.json accounts for all 91 approved files (%d)" % live_files.size())

	# Lock in Dec 2 picks (all non-none rows) and PR #2744 reroll 4 picks so older Dec 1 snapshots cannot regress them.
	if picks1202.get("picks") is Dictionary:
		var picked_1202 := 0
		for id in picks1202["picks"]:
			var pick := str(picks1202["picks"][id].get("pick", "none"))
			if pick == "none":
				continue
			picked_1202 += 1
			var want := "%s_%s.ogg" % [str(id), pick]
			_check(live_files.has(want), "Dec 2 pick stays in live manifest: " + want)
		_check(picked_1202 == 25, "all 25 Dec 2 picks checked (%d)" % picked_1202)

	var critical := {
		"ship_engine_chorus_waveh": "ship_engine_chorus_waveh_reroll_t4.ogg",
		"craft_engine_chorus_waveh": "craft_engine_chorus_waveh_reroll_t4.ogg",
		"chunk_cool_eclipse_waveh": "chunk_cool_eclipse_waveh_reroll4_t4.ogg",
		"death_powerdown_hullbreaker_waveh": "death_powerdown_hullbreaker_waveh_reroll4_t3.ogg",
	}
	for set_key in critical:
		var fname: String = critical[set_key]
		var files: Array = index.get(set_key, [])
		_check(fname in files, "approved baseline take stays wired: %s -> %s" % [set_key, fname])

	# Retired ambient_bed.ogg must stay unreferenced and unloaded; zero cues should play synth fallback at runtime.
	var ambient_ref := false
	for cname in s.cues:
		var cue: Dictionary = s.cues[cname]
		if "ambient_bed.ogg" in cue.get("synth", []):
			ambient_ref = true
		var base_layers: Array = s._layers(str(cname), cue)
		_check(not base_layers.is_empty(), str(cname) + " resolves live layers")
		var synth_streams: Array = s.synth.get(str(cname), [])
		for layer in base_layers:
			_check(layer["st"] != null and (layer["st"] as AudioStream).get_length() > 0.01,
				str(cname) + " stream has positive length")
			_check(not (layer["st"] in synth_streams), str(cname) + " does not fall back to synth at runtime")
		for vname in cue.get("variants", {}):
			var vdict: Dictionary = cue["variants"][vname]
			if "ambient_bed.ogg" in vdict.get("synth", []):
				ambient_ref = true
			var vlayers: Array = s._layers(str(cname), cue, str(vname))
			_check(not vlayers.is_empty(), "%s:%s resolves live layers" % [str(cname), str(vname)])
			var vsynth: Array = s.synth.get(str(cname) + ":" + str(vname), [])
			for layer in vlayers:
				_check(layer["st"] != null and (layer["st"] as AudioStream).get_length() > 0.01,
					"%s:%s stream has positive length" % [str(cname), str(vname)])
				_check(not (layer["st"] in vsynth), "%s:%s does not fall back to synth at runtime" % [str(cname), str(vname)])
	_check(not ambient_ref and not Sfx._streams.has("res://audio/synth/ambient_bed.ogg"),
		"retired synth ambient_bed.ogg is neither referenced nor loaded")


func _check_wave_i_and_3125(s: Sfx, index: Dictionary) -> void:
	var wave_i := _read_json(_repo_path(WAVE_I_WIRING))
	_check(wave_i.get("wires") is Array and (wave_i["wires"] as Array).size() == 23,
		"wiring_wavei.json loads all 23 Wave I / J1 routes")
	if not (wave_i.get("wires") is Array):
		return

	# Expected J1 clip set per wiring_wavei.json id.
	var j1_sets := {
		"boom_s_chorus_wavei": "boom_s_chorus_j1",
		"death_tail_chorus_wavei": "death_tail_chorus_j1",
		"death_vent_chorus_wavei": "death_vent_chorus_j1",
		"death_run_chorus_wavei": "death_run_chorus_j1",
		"chunk_cool_chorus_wavei": "chunk_cool_chorus_j1",
		"hulk_vent_chorus_wavei": "hulk_vent_chorus_j1",
		"death_crack_chorus_wavei": "death_crack_chorus_j1",
		"death_powerdown_chorus_wavei": "death_powerdown_chorus_j1",
		"boom_s_ithar_wavei": "boom_s_ithar_j1",
		"boom_l_ithar_wavei": "boom_l_ithar_j1",
		"death_tail_ithar_wavei": "death_tail_ithar_j1",
		"death_vent_ithar_wavei": "death_vent_ithar_j1",
		"death_run_ithar_wavei": "death_run_ithar_j1",
		"chunk_cool_ithar_wavei": "chunk_cool_ithar_j1",
		"hulk_vent_ithar_wavei": "hulk_vent_ithar_j1",
		"death_powerdown_ithar_wavei": "death_powerdown_ithar_j1",
		"board_grapple_chorus_wavei": "board_grapple_chorus_j1",
		"hit_heavy_debris_wavei": "hit_heavy_debris_j1",
		"lance_charge_deathless_nlance_wavei": "lance_charge_deathless_nlance_j1",
		"wreck_deathless_wavei": "wreck_deathless_j1",
		"hit_heavy_deathless_j1": "hit_heavy_deathless_j1",
		"acid_sizzle_j1": "acid_sizzle_j1",
		"shield_sputter_j1": "shield_sputter_j1",
	}

	for row in wave_i["wires"]:
		var wid := str(row.get("id", ""))
		var cue_name := str(row.get("cue", ""))
		var mode := str(row.get("mode", ""))
		var set_key := str(j1_sets.get(wid, ""))
		_check(set_key != "", "mapped J1 set exists for " + wid)
		var files: Array = index.get(set_key, [])
		_check(not files.is_empty(), set_key + " is indexed in clips/index.json")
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
				if mode == "replace_additive_overlay":
					var base_streams: Array = s.clips.get("ord_board_grapple", [])
					_check(streams.any(func(st): return st in base_streams),
						"board_grapple:chorus keeps recorded base ord_board_grapple under bio overlay")
			s.stop_all()

	# Eclipse wreck carries all 4 approved takes; Chorus death_run carries both approved takes.
	_check((index.get("wreck_deathless_j1", []) as Array).size() == 4, "wreck_deathless_j1 has all 4 approved takes")
	_check((index.get("death_run_chorus_j1", []) as Array).size() == 2, "death_run_chorus_j1 has both approved takes")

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


func _check_engines_and_bodies(s: Sfx, index: Dictionary) -> void:
	var anchor := func() -> Vector3: return Vector3(10.0, 0.0, 0.0)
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
			var voices: Array = s.by_cue.get("engine", [])
			_check(voices.size() == 1, "engine:%s starts one voice" % vname)
			if voices.size() == 1:
				var p: AudioStreamPlayer3D = voices[0]["players"][0]
				var st := p.stream as AudioStreamOggVorbis
				_check(p.playing and p.bus == &"engines", "engine:%s plays on engines bus" % vname)
				_check(st != null and st.loop and is_zero_approx(st.loop_offset) and st.get_length() > 0.5,
					"engine:%s loops cleanly over positive length" % vname)
				var base_rate := float(Sfx.ENGINE_RATES[fac])
				var lo := base_rate * (1.0 - float(s.cues["engine"]["spj"]) - 0.01)
				var hi := base_rate * (1.0 + float(s.cues["engine"]["spj"]) + 0.01)
				_check(p.pitch_scale >= lo and p.pitch_scale <= hi,
					"engine:%s applies faction rate %.2f (got %.3f)" % [vname, base_rate, p.pitch_scale])
			s.stop_tag(tag)
			_check((s.by_cue.get("engine", []) as Array).is_empty(), "engine:%s stops cleanly" % vname)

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
	var bridge_st := s._amb.stream as AudioStreamOggVorbis if s._amb != null else null
	_check(s._amb != null and s._amb.playing and s._amb.bus == &"ambient" and bridge_st != null and bridge_st.loop and bridge_st.get_length() > 1.0,
		"bridge layer (amb_bridge_bed_0.ogg) loops on ambient bus")
	s.stop_all()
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

	# All 6 faction pairs + boss pair (14 stems).
	for key in FACTIONS + ["boss"]:
		var pair: Array = pairs.get(key, [])
		_check(pair.size() == 2, "2485 stem pair present for " + key)
		if pair.size() != 2:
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
			_check(absf(calm_st.get_length() - full_st.get_length()) < 0.01,
				key + " calm and full stems share exact loop length")

		m.play_battle("voidsworn", "chorus" if key == "boss" else key, key == "boss")
		_check(m._stem_pair and m._calm.playing and m._hot.playing and m._calm.bus == &"music" and m._hot.bus == &"music",
			key + " starts aligned calm+full stem pair on music bus")
		_check(m._bed.stream == null and not m._bed.playing, key + " suppresses legacy faction bed")

	# All 3 sector map loops.
	for sector in [1, 2, 3]:
		var lid := str(map_loops.get(str(sector), ""))
		_check(lid != "" and tracks.has(lid), "2485 map loop wired for sector %d (%s)" % [sector, lid])
		var st := m._stream(lid, true) as AudioStreamOggVorbis
		_check(st != null and st.loop and is_zero_approx(st.loop_offset) and st.get_length() > 10.0,
			lid + " loads valid looping map stem")
		m.play_map(sector)
		_check(m._single != null and m._single.playing and m._single.bus == &"music"
			and str(m._single.get_meta("id", "")) == lid, "sector %d plays %s on music bus" % [sector, lid])

	# All 3 Issue 3115 battle end stings + -5.0 dB gain overrides.
	for sid in ["sting_victory", "sting_champion", "sting_lose"]:
		var st := m._stream(sid, false) as AudioStreamOggVorbis
		_check(st != null and not st.loop and st.get_length() > 5.0, sid + " loads valid one-shot sting")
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
	_check(hpf != null and is_equal_approx(hpf.cutoff_hz, Sfx.BATTLE_HPF_HZ), "battle_sfx HPF cuts at 35 Hz")
	_check(comp != null and is_equal_approx(comp.threshold, -14.0) and is_equal_approx(comp.ratio, 2.6),
		"battle_sfx compressor keeps -14 dB / 2.6:1 settings")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("engines")) == 0, "engines bus stays dry (no reverb mud)")
	_check(AudioServer.get_bus_effect_count(AudioServer.get_bus_index("ambient")) == 0, "ambient bus stays dry")

	# Default player gain staging: weapons and engines sit cleanly above music and ambient.
	s.set_on(true)
	s.set_volume(0.8)
	s.set_effects_volume(1.0)
	s.set_tactical_volume(1.0)
	m.set_on(true)
	m.set_volume(0.7)
	m.set_master(0.8)
	s._process(0.016)
	var net_weapons := _net_bus_db("weapons")
	var net_engines := _net_bus_db("engines")
	var net_ambient := _net_bus_db("ambient")
	var net_music := _net_bus_db("music")
	var net_death := _net_bus_db("death")
	_check(is_equal_approx(net_weapons, net_engines), "engines and weapons share equal bus gain (%.2f vs %.2f dB)" % [net_engines, net_weapons])
	_check(net_weapons - net_music >= 6.0, "weapons bus sits well above music bus at defaults (%.2f vs %.2f dB)" % [net_weapons, net_music])
	_check(net_engines - net_music >= 6.0, "engines bus sits well above music bus at defaults (%.2f vs %.2f dB)" % [net_engines, net_music])
	_check(net_weapons - net_ambient >= 10.0, "weapons and engines clear ambient bed by >= 10 dB (%.2f vs %.2f dB)" % [net_weapons, net_ambient])
	_check(net_death >= net_weapons, "death bus sits at or above weapons bus (%.2f vs %.2f dB)" % [net_death, net_weapons])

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
	# capital quiet hold lowers both sfx and music_duck.
	var battle_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx"))
	var death_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death"))
	var ui_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ui"))
	var sfx_base := AudioServer.get_bus_volume_db(AudioServer.get_bus_index("sfx"))
	s.mix_duck(-9.0, 0.5)
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx")), battle_base - 9.0),
		"core-flash duck lowers battle_sfx by 9 dB")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck")), -9.0),
		"core-flash duck lowers music_duck by 9 dB")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death")), death_base)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("ui")), ui_base),
		"core-flash duck leaves death and ui buses clear")
	s.quiet(-26.0, 0.35)
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("sfx")), sfx_base - 26.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck")), -26.0),
		"capital quiet hold ducks both sfx and music_duck by 26 dB")
	s.stop_all()

	# Heavy fire saturation: all 12 faction+craft engine loops survive a full 34-voice gun/explosion storm,
	# and higher-priority combat cues outrank pri-0 cooling/vent tails in the one-shot pool.
	var anchor := func() -> Vector3: return Vector3.ZERO
	for fac in FACTIONS:
		s.move_engine("storm_ship_" + fac, anchor, fac, 0.75, false, false)
		s.move_engine("storm_craft_" + fac, anchor, fac, 0.34, false, true)
	_check((s.by_cue.get("engine", []) as Array).size() == 12, "all 12 faction and craft engine loops start together")

	# Fill the 34-voice one-shot pool starting with low-priority pri=0 cues, then flood with guns and shield breaks.
	for cue_name in ["chunk_cool", "death_vent", "hulk_vent", "shot_pass_by", "acid_sizzle"]:
		for i in int(s.cues[cue_name]["max"]):
			s.last.clear()
			s.play(cue_name, {"pos": Vector3(200.0 + float(i) * 10.0, 0.0, 0.0), "duration": 2.0})
	var pri0_before: int = s.active.filter(func(v): return int(v["pri"]) == 0).size()
	_check(pri0_before > 0, "pri-0 voices enter the one-shot pool (%d)" % pri0_before)

	for cue_name in ["gun_shell", "gun_las", "gun_plasma", "gun_rail", "gun_needle", "gun_spine",
			"gun_flak", "gun_tracer", "hit", "hit_heavy", "shield", "shield_break", "boom_l", "boom_m", "boom_s"]:
		for i in int(s.cues[cue_name]["max"]):
			s.last.clear()
			s.play(cue_name, {"pos": Vector3(float(i) * 5.0, 0.0, 0.0), "duration": 2.0})
	_check(s.active.size() == s.max_voices, "heavy fire saturates all 34 one-shot voice slots (%d)" % s.active.size())
	var pri0_after: int = s.active.filter(func(v): return int(v["pri"]) == 0).size()
	var hi_pri_alive: int = s.active.filter(func(v): return int(v["pri"]) >= 2).size()
	_check(pri0_after == 0, "guns and explosions evict all pri-0 voices under full saturation (%d -> %d)" % [pri0_before, pri0_after])
	_check(hi_pri_alive >= 6, "high-priority shield breaks and explosions stay alive under saturation (%d)" % hi_pri_alive)

	# A new pri-0 request cannot evict guns or explosions once the pool is saturated by pri >= 1 voices.
	s.last.clear()
	s.play("chunk_cool", {"pos": Vector3.ZERO, "duration": 2.0})
	_check((s.by_cue.get("chunk_cool", []) as Array).is_empty(),
		"a pri-0 cooling voice cannot steal a slot from active guns/explosions")

	var engines_alive: Array = s.by_cue.get("engine", [])
	_check(engines_alive.size() == 12 and engines_alive.all(func(v): return v["players"][0].playing),
		"all 12 faction and craft engine loops stay playing under full 34-voice heavy fire")
	s.stop_all()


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
