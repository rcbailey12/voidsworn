extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Headless check of the music player and its tracks (PC):
#   godot --headless --path godot --script res://music/test/music_check.gd
# Loads music.json, opens every track, then walks title -> map -> battle (intensity ramp up and down) -> victory,
# checking the layer volumes move the right way. Prints MUSIC CHECK PASS or FAIL with the reasons.

const Player := preload("res://music/music_player.gd")
const TITLE_LOOP := "title_hollow_sun_3525"
const YARD_LOOP := "yard_loop_3525"
const FactionIds := preload("res://rules/faction_ids.gd")   # R590

# A player whose `broken` tracks are there but do not load.
class BrokenPlayer extends "res://music/music_player.gd":
	var broken: Array = []
	func _stream(id: String, loop: bool) -> AudioStream:
		if id in broken:
			_streams[id] = null
			return null
		return super(id, loop)


var fails: Array = []


func _init() -> void:
	GUARD.arm(self, "music_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	call_deferred("_run")


func _ok(c: bool, msg: String) -> void:
	if not c:
		fails.append(msg)
		print("  FAIL ", msg)


func _step(m: Node, secs: float) -> void:
	var t := 0.0
	while t < secs:
		m.call("_process", 0.05)
		t += 0.05


func _run() -> void:
	var m: Node = Player.new()
	root.add_child(m)
	await process_frame
	var man: Dictionary = m.get("man")
	var tracks: Dictionary = man.get("tracks", {})
	_ok(tracks.size() > 0, "music.json has no tracks")
	var total := 0
	for id in tracks:
		var t: Dictionary = tracks[id]
		var p := "res://music/tracks/" + String(t.get("file", ""))
		_ok(FileAccess.file_exists(p), "missing file " + p)
		var s = m.call("_stream", id, true)
		_ok(s != null, "cannot open " + id)
		if s is AudioStream:
			var len := (s as AudioStream).get_length()
			_ok(len > 1.0, "%s is only %.1f s" % [id, len])
			print("  %-22s %6.1f s  %s" % [id, len, t.get("file", "")])
		if FileAccess.file_exists(p):
			total += FileAccess.get_file_as_bytes(p).size()
	print("  total music %.1f MB" % (total / 1048576.0))
	_ok(total < 150 * 1048576, "music over 150 MB")
	# Issue 3118 + Issue 5048 (Card 2A): master Volume scales music on the same curve as sound, with MUSIC_LIFT_DB
	# applied only when active; 0 mutes it at linear_to_db(1e-5) without lift.
	var mb := AudioServer.get_bus_index("music")
	m.call("set_volume", 0.7)
	m.call("set_master", 0.8)
	_ok(absf(AudioServer.get_bus_volume_db(mb) - (linear_to_db(pow(0.7, 1.6) * pow(0.8, 1.6)) + Player.MUSIC_LIFT_DB)) < 0.05, "master Volume 0.8 turns the music down with the sound")
	m.call("set_master", 0.0)
	_ok(AudioServer.is_bus_mute(mb) and is_equal_approx(AudioServer.get_bus_volume_db(mb), linear_to_db(1e-5)), "master Volume 0 mutes the music without lift")
	m.call("set_master", 1.0)
	_ok(absf(AudioServer.get_bus_volume_db(mb) - (linear_to_db(pow(0.7, 1.6)) + Player.MUSIC_LIFT_DB)) < 0.05 and not AudioServer.is_bus_mute(mb), "master Volume 1.0 leaves the music as tuned")
	m.call("play_title")
	_step(m, 4.0)
	_check_single(m, "title", TITLE_LOOP)
	var title := m.call("_stream", TITLE_LOOP, true) as AudioStreamOggVorbis
	_ok(title != null and title.loop_offset == 0.0 and absf(title.get_length() - 73.364) < 1.0 / 48000.0
		and m.get("_single_db") == 0.0, "Take A loops from zero at its mastered level")
	m.call("play_map", 1)
	_step(m, 4.0)
	var st: Dictionary = m.call("state")
	_ok(st["mode"] == "map" and st["single"] != "", "map loop playing")
	# issue 2485: each sector plays its new map loop, cut to its exact bar grid
	var loops: Dictionary = m.get("_map_loops")
	_ok(loops == {"1": "map_s1_2485", "2": "map_s2_2485", "3": "map_s3_2485"}, "the three picked map loops are wired")
	for sector in loops:
		m.call("play_map", int(sector))
		_ok(String(m.call("state")["single"]) == String(loops[sector]), "sector %s plays %s" % [sector, loops[sector]])
		var ms := m.call("_stream", String(loops[sector]), true) as AudioStreamOggVorbis
		var msec := float(tracks.get(String(loops[sector]), {}).get("sec", 0.0))
		_ok(ms != null and ms.loop and absf(ms.get_length() - msec) < 1.0 / 48000.0, String(loops[sector]) + " loops on its exact bar grid")
	var stem_by_faction := {"": "sunward_stemloop", "sunward": "sunward_stemloop",
		"chorus": "chorus_loop_a", "glasswrights": "glasswright_combo2", "meridian": "directorate_2485",
		"hullbreakers": "hullbreaker_2485", "eclipse": "eclipse_2485"}
	# R590: an old faction id (an old save, a bench row) still picks the same music as its game id
	for old in FactionIds.legacy_map():
		stem_by_faction[old] = stem_by_faction[FactionIds.canon(old)]
	for fac in stem_by_faction:
		if fac == "":
			continue
		var full: String = stem_by_faction[fac] + "_full"
		_ok(m.call("faction_preview_id", fac) == full, "%s previews %s" % [fac, full])
		m.call("play_faction_preview", fac)
		_check_single(m, "preview", full)
	_ok(m.call("faction_preview_id", "nobody") == "", "unknown faction has no preview")
	m.call("play_faction_preview", "nobody")
	_check_single(m, "title", TITLE_LOOP)
	for fac in ["", "sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse", "hegemony", "ithar"]:
		m.call("play_battle", "voidsworn" if fac == "ithar" else "sunward", fac)
		_step(m, 3.0)
		var a: Dictionary = m.call("state")
		_ok(float(a["calm_db"]) > -20.0, "calm layer audible at battle start (%s): %.1f dB" % [fac, a["calm_db"]])
		_ok(float(a["hot_db"]) < -30.0, "intense layer quiet at battle start (%s): %.1f dB" % [fac, a["hot_db"]])
		m.call("feed", {"close": 6, "shots": 14, "hull": 0.5, "flagship": 0.4, "mine": 5, "enemy": 6})
		_step(m, 8.0)
		var b: Dictionary = m.call("state")
		_ok(float(b["hot_db"]) > -12.0, "intense layer up under heavy fire (%s): %.1f dB" % [fac, b["hot_db"]])
		_ok(float(b["calm_db"]) < float(a["calm_db"]), "calm layer down under heavy fire (%s)" % fac)
		if stem_by_faction.has(fac):
			var stem: String = stem_by_faction[fac]
			_check_pair(m, tracks, FactionIds.stem(fac if fac != "" else "sunward"), stem)
			_ok(float(b["calm_db"]) <= -79.0, stem + " calm is fully out at full intensity")
		else:
			_ok(not bool(m.get("_stem_pair")), "other factions keep their original mix")
		m.call("set_intensity", 0.0)
		_step(m, 25.0)
		var c: Dictionary = m.call("state")
		_ok(float(c["hot_db"]) < -30.0, "intense layer back down when quiet (%s): %.1f dB" % [fac, c["hot_db"]])
		_ok(float(c["calm_db"]) > -20.0, "calm layer back up when quiet (%s): %.1f dB" % [fac, c["calm_db"]])
	m.call("victory")
	_step(m, 3.0)
	_ok(String(m.call("state")["mode"]) == "sting", "victory sting")
	# boss fight: the boss theme is the intense layer, and a boss win plays the champion sting
	var boss_id := String(man.get("battle", {}).get("boss", ""))
	var boss_pairs := Player._normalize_pairs(m.get("_stem_pairs").get("boss"))
	_ok(boss_pairs.has(["boss_2485_calm", "boss_2485_full"]), "the picked boss pair is wired")
	m.call("play_battle", "sunward", "chorus", true)
	_step(m, 3.0)
	if not boss_pairs.is_empty():
		_check_pair(m, tracks, "boss", "boss_2485")
	else:
		if boss_id != "":
			var hot: AudioStreamPlayer = m.get("_hot")
			_ok(hot.stream == m.call("_stream", boss_id, true), "boss battle uses the boss theme as the intense layer")
		_ok(not bool(m.get("_stem_pair")), "Chorus boss battle never layers Loop A underneath")
		var boss_bed: AudioStreamPlayer = m.get("_bed")
		_ok(boss_bed.stream != null and boss_bed.stream == m.call("_stream", "fac_chorus", true),
			"Chorus boss keeps the legacy faction bed")
	m.call("feed", {"close": 6, "shots": 14, "hull": 0.5, "flagship": 0.4, "mine": 5, "enemy": 6, "boss": true})
	_step(m, 8.0)
	_ok(float(m.call("state")["hot_db"]) > -12.0, "boss intense layer up under heavy fire")
	m.call("victory")
	_step(m, 1.0)
	var vb := String(man.get("stings", {}).get("victory_boss", ""))
	if vb != "":
		var sp: AudioStreamPlayer = m.get("_sting")
		_ok(sp.stream == m.call("_stream", vb, false), "boss victory plays the champion sting")
	_check_2485(m)
	_check_3525()
	_check_4321(m)
	_check_4325()
	_check_p5_08()
	_check_p5_02_arm1()
	m.call("play_map", 2)
	_step(m, 4.0)
	_ok(String(m.call("state")["mode"]) == "map", "back to the map after a sting")
	_ok(not (m.get("_sting") as AudioStreamPlayer).playing, "map hand-off ends the reward outro")
	m.call("victory", true)
	var v_sting: AudioStreamPlayer = m.get("_sting")
	_ok(v_sting.playing and v_sting.stream != null, "victory outro plays while the result is open")
	m.call("play_title")
	var after_title_sting: AudioStreamPlayer = m.get("_sting")
	_ok(not after_title_sting.playing and after_title_sting.stream == null and after_title_sting != v_sting
		and (m.get("_old") as Array).any(func(o): return o["p"] == v_sting),
		"quick exit to title hands the victory outro to _old for smooth fade-out")
	_step(m, Player.TRANSITION_FADE_S + 0.1)
	_ok(not v_sting.playing and v_sting.is_queued_for_deletion(), "faded victory outro retires cleanly")
	m.call("defeat")
	var d_sting: AudioStreamPlayer = m.get("_sting")
	_ok(d_sting.playing and d_sting.stream != null, "defeat outro plays while the result is open")
	m.call("play_battle", "sunward", "hullbreakers")
	var after_battle_sting: AudioStreamPlayer = m.get("_sting")
	_ok(not after_battle_sting.playing and after_battle_sting.stream == null and after_battle_sting != d_sting
		and (m.get("_old") as Array).any(func(o): return o["p"] == d_sting),
		"new battle hands the defeat outro to _old for smooth fade-out")
	m.call("victory")
	m.call("stop")
	var after_stop_sting: AudioStreamPlayer = m.get("_sting")
	_ok(not after_stop_sting.playing and after_stop_sting.stream == null and (m.get("_old") as Array).is_empty(),
		"stop releases the outro and clears fading players immediately")
	m.call("set_volume", 0.0)
	_ok(AudioServer.is_bus_mute(AudioServer.get_bus_index("music")), "volume 0 mutes the music bus")
	m.call("set_volume", 0.7)
	m.call("set_on", false)
	_ok(AudioServer.is_bus_mute(AudioServer.get_bus_index("music")), "music off mutes the bus")
	# issue 1457: quit_clean releases every track, so the title music is not a resource in use at exit
	m.call("play_title")
	m.call("release")
	var held := 0
	for p in m.find_children("*", "AudioStreamPlayer", true, false):
		if (p as AudioStreamPlayer).stream != null or (p as AudioStreamPlayer).playing:
			held += 1
	_ok(held == 0 and (m.get("_streams") as Dictionary).is_empty(), "release frees every track before quit")
	m.free()
	print("MUSIC CHECK ", "PASS" if fails.is_empty() else "FAIL (%d)" % fails.size())
	quit(0 if fails.is_empty() else 1)


func _check_single(m: Node, mode: String, id: String) -> void:
	var state: Dictionary = m.call("state")
	var p: AudioStreamPlayer = m.get("_single")
	_ok(state["mode"] == mode and state["single"] == id and p != null and p.playing
		and p.stream is AudioStreamOggVorbis and p.stream == m.call("_stream", id, true) and p.stream.loop,
		"%s loops %s (got %s)" % [mode, id, state["single"]])


func _check_pair(m: Node, tracks: Dictionary, key: String, stem: String) -> void:
	# A data-only Loop B addition can select either complete pair. Keep checking the approved A entry.
	var pairs := Player._normalize_pairs(m.get("_stem_pairs").get(key))
	_ok(pairs.has([stem + "_calm", stem + "_full"]), stem + " remains wired")
	var calm: AudioStreamPlayer = m.get("_calm")
	var hot: AudioStreamPlayer = m.get("_hot")
	var active: Array = []
	for pair in pairs:
		if pair.size() == 2 and calm.stream == m.call("_stream", pair[0], true) and hot.stream == m.call("_stream", pair[1], true):
			active = pair
			break
	_ok(bool(m.get("_stem_pair")) and not active.is_empty(), key + " plays both layers of one configured pair")
	var bed: AudioStreamPlayer = m.get("_bed")
	_ok(bed.stream == null and not bed.playing, key + " plays without a separate faction bed")
	for i in active.size():
		var p := calm if i == 0 else hot
		var id: String = active[i]
		var stream := p.stream as AudioStreamOggVorbis
		_ok(stream != null and p.playing, id + " is playing")
		if stream != null:
			var sec := float(tracks.get(id, {}).get("sec", 0.0))
			_ok(stream.loop and stream.loop_offset == 0.0 and absf(stream.get_length() - sec) < 1.0 / 48000.0,
				id + " wraps from zero on its exact bar grid")


# Issue 2485: the boss and map hooks, tested with an existing pair so they pass before the new music is wired.
# A boss fight plays the "boss" pair with no legacy bed; play_map prefers stem_pairs.json "map_loops" and falls back to
# music.json when the loop is missing.
func _check_2485(m: Node) -> void:
	var pairs: Dictionary = (m.get("_stem_pairs") as Dictionary).duplicate()
	var loops: Dictionary = (m.get("_map_loops") as Dictionary).duplicate()
	var test_pairs := pairs.duplicate()
	test_pairs["boss"] = ["chorus_loop_a_calm", "chorus_loop_a_full"]
	m.set("_stem_pairs", test_pairs)
	m.call("play_battle", "sunward", "meridian", true)
	_step(m, 3.0)
	_ok(bool(m.get("_stem_pair")), "boss fight plays the boss pair when one is wired")
	var calm: AudioStreamPlayer = m.get("_calm")
	var hot: AudioStreamPlayer = m.get("_hot")
	var bed: AudioStreamPlayer = m.get("_bed")
	_ok(calm.stream == m.call("_stream", "chorus_loop_a_calm", true) and hot.stream == m.call("_stream", "chorus_loop_a_full", true),
		"boss pair fills both layers")
	_ok(bed.stream == null, "boss pair plays without a legacy bed")
	m.set("_map_loops", {"3": "glasswright_combo2_calm"})
	m.call("play_map", 3)
	_step(m, 1.0)
	_ok(String(m.call("state")["single"]) == "glasswright_combo2_calm", "map plays its map_loops entry")
	m.set("_stem_pairs", pairs)
	m.set("_map_loops", loops)
	_check_2485_missing_files()


# Sol on PR 2517: the fallback with a real manifest entry whose OGG is absent, on a fresh player, so the shipped-pick
# assertions above cannot hide it. One boss stem missing keeps the legacy boss theme and bed; one map OGG missing keeps
# the legacy sector track.
func _check_2485_missing_files() -> void:
	var f: Node = Player.new()
	root.add_child(f)
	var man: Dictionary = f.get("man")
	var tracks: Dictionary = man["tracks"]
	var gone := {"file": "missing_2485_test.ogg", "gain_db": 0.0, "loop_from": 0.0, "sec": 10.0}
	tracks["boss_gone_full"] = gone
	tracks["map_gone"] = gone
	var pairs: Dictionary = f.get("_stem_pairs")
	pairs["boss"] = ["boss_2485_calm", "boss_gone_full"]
	(f.get("_map_loops") as Dictionary)["2"] = "map_gone"
	f.call("play_battle", "sunward", "chorus", true)
	_step(f, 3.0)
	var hot: AudioStreamPlayer = f.get("_hot")
	var bed: AudioStreamPlayer = f.get("_bed")
	var boss_id := String(man.get("battle", {}).get("boss", ""))
	_ok(not bool(f.get("_stem_pair")), "a boss pair with a missing file is not used")
	_ok(hot.playing and hot.stream != null and hot.stream == f.call("_stream", boss_id, true), "missing boss file: the legacy boss theme plays")
	_ok(bed.playing and bed.stream == f.call("_stream", "fac_chorus", true), "missing boss file: the Chorus legacy bed plays")
	f.call("play_map", 2)
	_step(f, 1.0)
	var single := String(f.call("state")["single"])
	var mp = f.get("_single")
	_ok((man["map"]["2"] as Array).has(single) and mp is AudioStreamPlayer and (mp as AudioStreamPlayer).playing
		and (mp as AudioStreamPlayer).stream == f.call("_stream", single, true),
		"missing map file: sector 2 plays its legacy track (%s)" % single)
	# Issue 3525: a broken preview returns to the title. Only an absent pair uses the legacy theme.
	pairs["chorus"] = ["chorus_loop_a_calm"]
	_ok(f.call("faction_preview_id", "chorus") == "chorus_loop_a_calm", "a single stem previews on its own")
	pairs["chorus"].append("boss_gone_full")
	_ok(f.call("faction_preview_id", "chorus") == "", "missing preview file skips the broken pair")
	f.call("play_faction_preview", "chorus")
	_check_single(f, "title", TITLE_LOOP)
	tracks["title_gone"] = gone
	for id in ["title_gone", ""]:
		f.set("_title_loop", id)
		f.call("play_title")
		_check_single(f, "title", "title_war")
	f.call("release")
	f.free()


# Issue 3525 part 2: YARD state + parked map resume + fallback, flat + array stem_pairs.json non-repeating
# Loop B selection across 10 battles, END bed 3.0 s fade-in + silent fallback, equal-power single crossfades
# vs linear paired stems, and boss arrival 0.3 intensity floor.
func _check_3525() -> void:
	# 1. Equal-power math identity: sin^2 + cos^2 == 1 across [0, 1]
	for t in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var gin := float(Player.equal_power_in(t))
		var gout := float(Player.equal_power_out(t))
		_ok(absf(gin * gin + gout * gout - 1.0) < 1e-5, "equal-power curve holds at t=%.2f (in=%.4f out=%.4f)" % [t, gin, gout])
	_ok(absf(float(Player.equal_power_in(0.5)) - sqrt(0.5)) < 1e-4, "equal-power midpoint is -3.01 dB (sqrt 0.5)")

	var f: Node = Player.new()
	root.add_child(f)

	# 2. Live equal-power crossfade between unrelated single tracks (title -> map over XFADE = 3.0 s)
	f.call("play_title")
	_step(f, 4.0)
	var title_from := float((f.get("_single") as AudioStreamPlayer).volume_db)
	f.call("play_map", 1)
	_step(f, 1.5) # exact midpoint of 3.0 s XFADE
	var inc: AudioStreamPlayer = f.get("_single")
	var old_list: Array = f.get("_old")
	var inc_rel := inc.volume_db - float(f.get("_single_db"))
	_ok(absf(inc_rel - linear_to_db(sqrt(0.5))) < 0.35, "single crossfade incoming midpoint near -3.01 dB (got %.2f dB)" % inc_rel)
	_ok(old_list.size() == 1, "outgoing track is fading out at crossfade midpoint")
	if old_list.size() == 1:
		var out_p: AudioStreamPlayer = old_list[0]["p"]
		var out_rel := out_p.volume_db - title_from
		_ok(absf(out_rel - linear_to_db(sqrt(0.5))) < 0.35, "single crossfade outgoing midpoint near -3.01 dB (got %.2f dB)" % out_rel)
	_step(f, 2.0)
	_ok((f.get("_old") as Array).is_empty(), "outgoing track freed after crossfade completes")

	# 3. YARD unconfigured fallback: same sector stays uninterrupted, different sector switches cleanly
	var map_player_before: AudioStreamPlayer = f.get("_single")
	var map_id_before := String(f.call("state")["single"])
	f.set("_yard_loop", "")
	f.call("play_yard", 1)
	_ok(String(f.call("state")["mode"]) == "map" and f.get("_single") == map_player_before
		and String(f.call("state")["single"]) == map_id_before and map_player_before.playing,
		"unconfigured YARD on same sector keeps the current map bed playing uninterrupted")
	f.call("play_yard", 2)
	_ok(String(f.call("state")["mode"]) == "map" and String(f.call("state")["single"]) == "map_s2_2485",
		"unconfigured YARD on different sector switches cleanly to sector 2 map track (got %s)" % String(f.call("state")["single"]))
	f.call("play_map", 1)
	_step(f, 3.5)
	map_id_before = String(f.call("state")["single"])

	# 4. YARD configured: 2.0 s equal-power crossfade + parked map playback position resume
	_step(f, 6.0)
	var map_pos_before := float(f.call("state")["single_pos"])
	_ok(map_pos_before >= 5.5, "map playback position advanced before entering YARD (%.2f s)" % map_pos_before)
	f.set("_yard_loop", "map_s2_2485")
	f.call("play_yard", 1)
	var st_yard: Dictionary = f.call("state")
	_ok(st_yard["mode"] == "yard" and st_yard["single"] == "map_s2_2485", "configured YARD switches to yard track")
	_ok(absf(float(f.get("_single_fade_dur")) - 2.0) < 1e-4, "YARD crossfade duration is 2.0 s")
	_ok(st_yard["parked_map_id"] == map_id_before and absf(float(st_yard["parked_map_pos"]) - map_pos_before) < 0.25,
		"YARD parks the map track id and playback position (%.2f s)" % float(st_yard["parked_map_pos"]))
	_step(f, 1.0) # midpoint of 2.0 s YARD crossfade
	var y_mid := (f.get("_single") as AudioStreamPlayer).volume_db - float(f.get("_single_db"))
	_ok(absf(y_mid - linear_to_db(sqrt(0.5))) < 0.35, "YARD 2.0 s midpoint reaches equal-power -3.01 dB (got %.2f dB)" % y_mid)
	_step(f, 1.5)
	f.call("play_map", 1)
	var st_resume: Dictionary = f.call("state")
	_ok(st_resume["mode"] == "map" and st_resume["single"] == map_id_before, "leaving YARD returns to the sector map track")
	_ok(absf(float(st_resume["single_pos"]) - map_pos_before) < 0.25,
		"returning from YARD resumes map at parked position (expected ~%.2f s, got %.2f s)" % [map_pos_before, float(st_resume["single_pos"])])
	_ok(st_resume["parked_map_id"] == "", "parked map state clears after resume")
	_ok(absf(float(f.get("_single_fade_dur")) - 2.0) < 1e-4, "YARD to MAP crossfade uses 2.0 s")

	# 4b. Rapid MAP -> YARD (0.2 s) -> MAP never plays two copies of the map stream simultaneously
	_step(f, 2.5)
	var map_stream: AudioStream = f.call("_stream", map_id_before, true)
	f.call("play_yard", 1)
	_step(f, 0.2)
	f.call("play_map", 1)
	var map_playing_count := 0
	for child in f.get_children():
		if child is AudioStreamPlayer:
			var ap := child as AudioStreamPlayer
			if ap.playing and ap.stream == map_stream:
				map_playing_count += 1
	_ok(map_playing_count == 1, "rapid YARD round-trip leaves exactly one map player playing (got %d)" % map_playing_count)
	_step(f, 2.5)

	# 4c. Multi-track yard_loop string array: parsed as single-track pool (not calm/full pair) and stays continuous mid-visit
	f.set("_yard_loop", ["map_s2_2485", "map_s3_2485"])
	f.call("play_yard", 1)
	var yard_p1: AudioStreamPlayer = f.get("_single")
	var yard_id1 := String(f.call("state")["single"])
	_ok(yard_id1 == "map_s2_2485" or yard_id1 == "map_s3_2485", "multi-track yard_loop plays a track from the array (got %s)" % yard_id1)
	f.call("play_yard", 1)
	_ok(f.get("_single") == yard_p1 and String(f.call("state")["single"]) == yard_id1,
		"re-entering YARD in the same sector does not restart or switch songs mid-visit")
	f.call("play_map", 1)
	f.call("play_yard", 1)
	var yard_id2 := String(f.call("state")["single"])
	_ok(yard_id2 != yard_id1 and (yard_id2 == "map_s2_2485" or yard_id2 == "map_s3_2485"),
		"2-track yard_loop array rotates to the second track on next visit (%s -> %s)" % [yard_id1, yard_id2])
	f.call("play_map", 1)

	# YARD configured via pairs["yard"] dictionary object
	f.set("_yard_loop", "")
	var pairs: Dictionary = f.get("_stem_pairs")
	pairs["yard"] = {"calm": "map_s3_2485", "full": "map_s2_2485"}
	f.call("play_yard", 1)
	_ok(String(f.call("state")["mode"]) == "yard" and String(f.call("state")["single"]) == "map_s3_2485",
		"YARD resolves pair dictionary entry from stem_pairs.json")
	pairs.erase("yard")

	# 5. Flat {calm, full} object and array [{calm, full}, ...] Loop B non-repeating selection across 10 battles
	pairs["chorus"] = {"calm": "chorus_loop_a_calm", "full": "chorus_loop_a_full"}
	_ok(f.call("faction_preview_id", "chorus") == "chorus_loop_a_full", "flat {calm, full} dict previews full stem")
	f.call("play_battle", "sunward", "chorus")
	_ok(bool(f.get("_stem_pair")) and (f.get("_calm") as AudioStreamPlayer).stream == f.call("_stream", "chorus_loop_a_calm", true)
		and (f.get("_hot") as AudioStreamPlayer).stream == f.call("_stream", "chorus_loop_a_full", true),
		"flat {calm, full} dict loads both paired stems in battle")

	pairs["chorus"] = [
		{"calm": "chorus_loop_a_calm", "full": "chorus_loop_a_full"},
		{"calm": "directorate_2485_calm", "full": "directorate_2485_full"},
	]
	_ok(f.call("faction_preview_id", "chorus") == "chorus_loop_a_full", "array of pair dicts previews first pair full stem")
	var prev_stream: AudioStream = null
	var seen_streams := {}
	var repeats := 0
	for _i in range(10):
		f.call("play_battle", "sunward", "chorus")
		var cur_stream: AudioStream = (f.get("_calm") as AudioStreamPlayer).stream
		_ok(bool(f.get("_stem_pair")) and cur_stream != null, "array pair battle plays valid stem pair")
		if prev_stream != null and cur_stream == prev_stream:
			repeats += 1
		prev_stream = cur_stream
		seen_streams[cur_stream] = true
	_ok(repeats == 0 and seen_streams.size() == 2,
		"2-pair array never repeats across 10 battles (repeats=%d unique=%d)" % [repeats, seen_streams.size()])
	pairs["chorus"].reverse()
	f.call("play_battle", "sunward", "chorus")
	_ok((f.get("_calm") as AudioStreamPlayer).stream != prev_stream,
		"reordering Loop A and B still skips the previous track IDs")

	pairs["voidsworn"] = [
		{"calm": "sunward_stemloop_calm", "full": "sunward_stemloop_full"},
		{"calm": "hullbreaker_2485_calm", "full": "hullbreaker_2485_full"},
		{"calm": "eclipse_2485_calm", "full": "eclipse_2485_full"},
	]
	prev_stream = null
	repeats = 0
	for _i in range(10):
		f.call("play_battle", "sunward", "sunward")
		var cur3: AudioStream = (f.get("_calm") as AudioStreamPlayer).stream
		if prev_stream != null and cur3 == prev_stream:
			repeats += 1
		prev_stream = cur3
	_ok(repeats == 0, "3-pair array never repeats consecutively across 10 battles (repeats=%d)" % repeats)

	# Paired calm/full stems keep sample-locked linear blend (sum of linear gains == 1.0 at midpoint)
	f.call("play_battle", "sunward", "chorus")
	_step(f, 3.0)
	f.set("intensity", 0.5)
	f.set("_ival", 0.5)
	f.call("_process", 0.001)
	var lin_calm := db_to_linear((f.get("_calm") as AudioStreamPlayer).volume_db - float(f.get("_calm_db")))
	var lin_hot := db_to_linear((f.get("_hot") as AudioStreamPlayer).volume_db - float(f.get("_hot_db")))
	_ok(absf(lin_calm + lin_hot - 1.0) < 0.05 and absf(lin_calm - 0.5) < 0.05,
		"paired calm/full stems keep linear blend at midpoint (calm=%.3f hot=%.3f)" % [lin_calm, lin_hot])

	# 6. Boss intensity starts below LO but the opening blend still includes the full stem.
	f.call("play_battle", "sunward", "chorus", true)
	var b0: Dictionary = f.call("state")
	_ok(is_equal_approx(b0["intensity"], 0.3) and is_equal_approx(b0["smoothed"], 0.3) and bool(b0["boss"]),
		"boss battle opens at intensity floor 0.3 (got %.2f / %.2f)" % [float(b0["intensity"]), float(b0["smoothed"])])
	_step(f, 3.0)
	var b_start: Dictionary = f.call("state")
	var opening_gain := db_to_linear(float(b_start["hot_db"]) - float(f.get("_hot_db")))
	_ok(is_equal_approx(opening_gain, smoothstep(Player.LO, Player.HI, 0.45)), "boss retains the approved opening mix")
	_ok(float(b_start["hot_db"]) > -30.0, "boss arrival intense stem is audible immediately (got %.1f dB)" % float(b_start["hot_db"]))
	_ok(float(b_start["calm_db"]) > -20.0, "boss arrival calm stem remains present (got %.1f dB)" % float(b_start["calm_db"]))
	f.call("set_intensity", 0.0)
	_step(f, 4.0)
	var b1: Dictionary = f.call("state")
	_ok(is_equal_approx(b1["intensity"], 0.3) and is_equal_approx(b1["smoothed"], 0.3),
		"boss battle holds intensity floor 0.3 when lowered (got %.2f / %.2f)" % [float(b1["intensity"]), float(b1["smoothed"])])
	f.call("feed", {"close": 0, "shots": 0, "hull": 1.0, "mine": 5, "enemy": 5})
	_ok(is_equal_approx(f.call("state")["intensity"], 0.3), "boss feed with zero pressure respects 0.3 floor")
	f.call("victory")
	_ok(not bool(f.call("state")["boss"]), "boss flag clears on victory sting")
	f.call("play_battle", "sunward", "chorus", false)
	_step(f, 3.0)
	var b_norm: Dictionary = f.call("state")
	_ok(absf(float(b_norm["intensity"])) < 1e-4 and float(b_norm["hot_db"]) < -30.0,
		"non-boss battle still opens at 0.0 intensity with quiet intense stem (got %.1f dB)" % float(b_norm["hot_db"]))

	# 7. END page bed: unconfigured silent fade-out fallback + configured 3.0 s fade-in
	f.set("_end_loop", "")
	f.call("play_end")
	_step(f, 3.5)
	for layer in ["_calm", "_hot", "_bed"]:
		_ok(not (f.get(layer) as AudioStreamPlayer).playing, "silent END stops battle layer " + layer)
	f.call("play_map", 1)
	_step(f, 4.0)
	f.call("play_end")
	var st_end_silent: Dictionary = f.call("state")
	_ok(st_end_silent["mode"] == "end" and st_end_silent["single"] == "" and f.get("_single") == null,
		"unconfigured END enters end mode with no active single player")
	_ok(absf(float(f.get("_single_fade_dur")) - 3.0) < 1e-4, "END fade duration is 3.0 s")
	_step(f, 3.5)
	_ok((f.get("_old") as Array).is_empty() and not (f.get("_calm") as AudioStreamPlayer).playing,
		"unconfigured END fades previous audio cleanly to silence")

	f.set("_end_loop", "map_s3_2485")
	f.call("play_end")
	var st_end_bed: Dictionary = f.call("state")
	_ok(st_end_bed["mode"] == "end" and st_end_bed["single"] == "map_s3_2485", "configured END plays end bed")
	_step(f, 1.5) # midpoint of 3.0 s END fade-in
	var end_mid := (f.get("_single") as AudioStreamPlayer).volume_db - float(f.get("_single_db"))
	_ok(absf(end_mid - linear_to_db(sqrt(0.5))) < 0.35, "END 3.0 s fade-in midpoint near -3.01 dB (got %.2f dB)" % end_mid)
	_step(f, 2.0)
	var end_full := (f.get("_single") as AudioStreamPlayer).volume_db - float(f.get("_single_db"))
	_ok(absf(end_full) < 0.1, "END bed reaches full target gain after 3.0 s (got %.2f dB)" % end_full)

	f.call("release")
	f.free()


# Issue 4321 (Wave 4C): verify Ryan's 7 approved tracks (1 Shipyard loop + 6 faction Loop B stem pairs = 13 OGGs),
# exact calm/full duration parity, non-repeating Loop A/B rotation on the live manifest, and clean Map/Shipyard/Battle
# transitions without stuck loops or duplicate players.
func _check_4321(m: Node) -> void:
	var man: Dictionary = m.get("man")
	var tracks: Dictionary = man.get("tracks", {})
	var stem_pairs: Dictionary = m.get("_stem_pairs")
	_ok(String(m.get("_yard_loop")) == YARD_LOOP, "yard_loop is wired to " + YARD_LOOP)

	var wave4c_ids := [
		YARD_LOOP,
		"voidsworn_loop_b_3525_calm", "voidsworn_loop_b_3525_full",
		"corsair_loop_b_3525_calm", "corsair_loop_b_3525_full",
		"ithar_loop_b_3525_calm", "ithar_loop_b_3525_full",
		"deathless_loop_b_3525_calm", "deathless_loop_b_3525_full",
		"chorus_loop_b_3525_calm", "chorus_loop_b_3525_full",
		"hegemony_loop_b_3525_calm", "hegemony_loop_b_3525_full",
	]
	for id in wave4c_ids:
		_ok(tracks.has(id), "Wave 4C track metadata present: " + id)
		var meta: Dictionary = tracks.get(id, {})
		var path := "res://music/tracks/" + String(meta.get("file", ""))
		_ok(FileAccess.file_exists(path), "Wave 4C file exists: " + path)
		var st := m.call("_stream", id, true) as AudioStreamOggVorbis
		var sec := float(meta.get("sec", 0.0))
		_ok(st != null and st.loop and is_zero_approx(st.loop_offset) and absf(st.get_length() - sec) < 1.0 / 48000.0,
			"Wave 4C stream loads and loops on exact sample grid: " + id)
		_ok(is_zero_approx(float(meta.get("gain_db", -99.0))), "Wave 4C track plays at mastered 0.0 dB gain: " + id)

	# All 6 factions have 2 valid pairs (Loop A + Loop B) with < 50 ms (exact sample) calm/full parity
	# and non-repeating Loop A/B rotation across consecutive battles.
	var expected_pairs := {
		"voidsworn": [["sunward_stemloop_calm", "sunward_stemloop_full"], ["voidsworn_loop_b_3525_calm", "voidsworn_loop_b_3525_full"]],
		"corsair": [["hullbreaker_2485_calm", "hullbreaker_2485_full"], ["corsair_loop_b_3525_calm", "corsair_loop_b_3525_full"]],
		"ithar": [["glasswright_combo2_calm", "glasswright_combo2_full"], ["ithar_loop_b_3525_calm", "ithar_loop_b_3525_full"]],
		"deathless": [["eclipse_2485_calm", "eclipse_2485_full"], ["deathless_loop_b_3525_calm", "deathless_loop_b_3525_full"]],
		"chorus": [["chorus_loop_a_calm", "chorus_loop_a_full"], ["chorus_loop_b_3525_calm", "chorus_loop_b_3525_full"]],
		"hegemony": [["directorate_2485_calm", "directorate_2485_full"], ["hegemony_loop_b_3525_calm", "hegemony_loop_b_3525_full"]],
	}
	var f: Node = Player.new()
	root.add_child(f)
	for fac in expected_pairs:
		var want: Array = expected_pairs[fac]
		var got := Player._normalize_pairs(stem_pairs.get(fac))
		_ok(got.size() == 2 and got[0] == want[0] and got[1] == want[1],
			fac + " has Loop A and Loop B wired in stem_pairs.json")
		for pair in got:
			var calm_st := f.call("_stream", String(pair[0]), true) as AudioStreamOggVorbis
			var full_st := f.call("_stream", String(pair[1]), true) as AudioStreamOggVorbis
			_ok(calm_st != null and full_st != null and absf(calm_st.get_length() - full_st.get_length()) < 0.05,
				fac + " pair calm/full duration matches within 50 ms: " + String(pair[0]))
		var prev_calm: AudioStream = null
		var seen := {}
		var repeats := 0
		for _i in range(8):
			f.call("play_battle", "sunward", fac)
			var cur_calm: AudioStream = (f.get("_calm") as AudioStreamPlayer).stream
			var cur_hot: AudioStream = (f.get("_hot") as AudioStreamPlayer).stream
			_ok(bool(f.get("_stem_pair")) and cur_calm != null and cur_hot != null,
				fac + " live battle plays a valid paired stem")
			if prev_calm != null and cur_calm == prev_calm:
				repeats += 1
			prev_calm = cur_calm
			seen[cur_calm] = true
		_ok(repeats == 0 and seen.size() == 2,
			"%s rotates cleanly between Loop A and Loop B with zero repeats (repeats=%d unique=%d)" % [fac, repeats, seen.size()])

	# Live Map -> Shipyard (yard_loop_3525) -> Map (parked resume) -> Battle (Loop A/B) -> Shipyard transitions.
	f.call("play_map", 1)
	_step(f, 5.0)
	var parked_pos := float(f.call("state")["single_pos"])
	f.call("play_yard", 1)
	_step(f, 2.5)
	_check_single(f, "yard", YARD_LOOP)
	_ok(is_zero_approx(float(f.get("_single_db"))), "yard_loop plays at mastered 0.0 dB gain")
	_ok((f.get("_old") as Array).is_empty(), "Map -> Shipyard crossfade retires the old map player")
	f.call("play_map", 1)
	_step(f, 2.5)
	_check_single(f, "map", "map_s1_2485")
	_ok(absf(float(f.call("state")["single_pos"]) - (parked_pos + 2.5)) < 0.35,
		"Shipyard -> Map resumes parked map position cleanly")
	_ok((f.get("_old") as Array).is_empty(), "Shipyard -> Map crossfade retires the yard player")
	f.call("play_yard", 2)
	_step(f, 2.5)
	_check_single(f, "yard", YARD_LOOP)
	f.call("play_battle", "sunward", "meridian")
	_step(f, 3.0)
	_ok(String(f.call("state")["mode"]) == "battle" and f.get("_single") == null and (f.get("_old") as Array).is_empty()
		and (f.get("_calm") as AudioStreamPlayer).playing and (f.get("_hot") as AudioStreamPlayer).playing,
		"Shipyard -> Battle fades out yard_loop cleanly and starts battle stems")
	f.call("play_yard", 2)
	_step(f, 3.0)
	_check_single(f, "yard", YARD_LOOP)
	_ok(not (f.get("_calm") as AudioStreamPlayer).playing and not (f.get("_hot") as AudioStreamPlayer).playing
		and (f.get("_old") as Array).is_empty(),
		"Battle -> Shipyard stops battle stems cleanly with no stuck loops")
	f.call("release")
	f.free()


# Issue 4325: a battle decodes only the pair it plays, falls back when that pair does not load, and still never repeats.
func _check_4325() -> void:
	for fac in ["sunward", "hullbreakers", "chorus"]:
		var f := BrokenPlayer.new()
		root.add_child(f)
		var key := FactionIds.stem(fac)
		var pairs := Player._normalize_pairs(f._stem_pairs.get(key))
		var stems := {}
		for entry in f._stem_pairs.values():
			for pair in Player._normalize_pairs(entry):
				for id in pair:
					stems[String(id)] = true
		f.play_battle("sunward", fac)
		var played: Array = f._last_pair[key]
		var decoded := stems.keys().filter(func(id: String) -> bool: return f._streams.has(id))
		_ok(decoded.size() == 2 and played[0] in decoded and played[1] in decoded,
			"%s battle decodes only its chosen pair (played %s, decoded %s)" % [fac, str(played), str(decoded)])
		_ok((f.get("_calm") as AudioStreamPlayer).stream == f._streams[played[0]]
			and (f.get("_hot") as AudioStreamPlayer).stream == f._streams[played[1]], fac + " battle plays the pair it decoded")

		# the other pair is due next, but one of its stems does not load: the first pair plays again and stays the last played
		var other: Array = pairs.filter(func(pair: Array) -> bool: return pair != played)[0]
		f.broken = [other[1]]
		f.play_battle("sunward", fac)
		_ok(bool(f.get("_stem_pair")) and f._last_pair[key] == played and (f.get("_calm") as AudioStreamPlayer).stream == f._streams[played[0]],
			"%s battle falls back to the pair that loads (last %s)" % [fac, str(f._last_pair.get(key))])
		_ok(f._playable_pairs(f._stem_pairs.get(key)) == [played], fac + " drops the pair that failed from later battles")

		# neither pair loads: no pair is remembered, and the battle takes the unpaired path it always had
		f.release()
		f.broken = [pairs[0][0], pairs[1][0]]
		f.play_battle("sunward", fac)
		_ok(not bool(f.get("_stem_pair")) and not f._last_pair.has(key), fac + " battle with no loadable pair plays unpaired")
		f.release()
		f.free()


func _p5_08_go(f: Node, act: Callable, steps: int) -> AudioStreamPlayer:
	act.call()
	for _i: int in range(steps): f.call("_process", 0.05)
	return f.get("_single")


func _p5_08_cnt(f: Node, s: AudioStream) -> int:
	return f.get_children().filter(func(c: Node) -> bool: return c is AudioStreamPlayer and (c as AudioStreamPlayer).playing and (c as AudioStreamPlayer).stream == s).size()


func _p5_08_rev(f: Node, label: String, a: Callable, b: Callable,
		a_db: float, b_db: float, delay: int, repeat_mid: bool = false, ret: Callable = Callable()) -> void:
	var back: Callable = ret if ret.is_valid() else a
	var pa: AudioStreamPlayer = _p5_08_go(f, a, 160)
	var pos0: float = float((f.call("state") as Dictionary)["single_pos"])
	var pb: AudioStreamPlayer = _p5_08_go(f, b, delay)
	var db0: float = pa.volume_db
	back.call()
	var pos1: float = float((f.call("state") as Dictionary)["single_pos"])
	var active: int = _p5_08_cnt(f, pa.stream)
	var jump: float = absf(pa.volume_db - db0)
	var err: float = 0.0
	for k: int in range(1, 61):
		f.call("_process", 0.05)
		if k == 1: jump = maxf(jump, absf(pa.volume_db - db0))
		if repeat_mid and k == 5:
			var base0: float = float(f.get("_single_base"))
			back.call()
			_ok(is_same(f.get("_single"), pa) and is_equal_approx(float(f.get("_single_base")), base0), label + " repeat keeps fade")
		var ga: float = db_to_linear(pa.volume_db - a_db)
		var gb: float = db_to_linear(pb.volume_db - b_db) if is_instance_valid(pb) and pb.playing else 0.0
		err = maxf(err, absf(linear_to_db(maxf(sqrt(ga * ga + gb * gb), 1e-6))))
	_step(f, 0.1)
	_ok(is_same(f.get("_single"), pa) and absf(pos1 - (pos0 + float(delay) * 0.05)) < 0.05 and active == 1
		and jump < 0.05 and err < 0.15 and absf(pa.volume_db - a_db) < 0.02 and (f.get("_old") as Array).is_empty(),
		"%s continuity (jump=%.3f err=%.3f trim=%.2f)" % [label, jump, err, pa.volume_db])


func _check_p5_08() -> void:
	var f: Node = Player.new()
	root.add_child(f)
	f.set_process(false)
	var hull: Callable = func() -> void: f.call("play_faction_preview", "hullbreakers")
	var ecl: Callable = func() -> void: f.call("play_faction_preview", "eclipse")
	var title: Callable = func() -> void: f.call("play_title")
	for steps: int in [10, 15, 20, 4]:
		_p5_08_rev(f, "P5-08 desk %.2fs" % [float(steps) * 0.05], hull, ecl, -0.9, -0.9, steps)
	_p5_08_rev(f, "P5-08 title->desk->title", title, hull, 0.0, -0.9, 20, true)
	_p5_08_rev(f, "P5-08 desk->title->desk", hull, title, -0.9, 0.0, 10)
	_p5_08_rev(f, "P5-08 missing preview", title, hull, 0.0, -0.9, 10, false, func() -> void: f.call("play_faction_preview", "nobody"))
	f.set("_title_loop", "title_gone")
	_p5_08_rev(f, "P5-08 title_war fallback", title, hull, 0.0, -0.9, 10)
	_ok(String((f.call("state") as Dictionary)["single"]) == "title_war", "P5-08 legacy title_war active")
	f.set("_title_loop", TITLE_LOOP)
	var pa: AudioStreamPlayer = _p5_08_go(f, hull, 160)
	var posa: float = float((f.call("state") as Dictionary)["single_pos"])
	var pb: AudioStreamPlayer = _p5_08_go(f, ecl, 8)
	var pc: AudioStreamPlayer = _p5_08_go(f, func() -> void: f.call("play_faction_preview", "chorus"), 8)
	var pa1: AudioStreamPlayer = _p5_08_go(f, hull, 0)
	var tab_ok: bool = is_same(pa1, pa) and absf(float((f.call("state") as Dictionary)["single_pos"]) - (posa + 0.80)) < 0.05 and _p5_08_cnt(f, pa.stream) == 1
	_step(f, 3.1)
	_ok(tab_ok and (f.get("_old") as Array).is_empty() and pb.is_queued_for_deletion() and pc.is_queued_for_deletion(), "P5-08 3-tab reclaims A and retires B, C")
	pb = _p5_08_go(f, ecl, 62)
	_ok(not is_same(_p5_08_go(f, hull, 0), pa) and is_zero_approx(float((f.call("state") as Dictionary)["single_pos"])) and is_zero_approx(float(f.get("_single_base"))), "P5-08 retired tail starts fresh")
	for act: Callable in [func() -> void: f.call("play_map", 1), func() -> void: f.call("play_battle", "sunward", "chorus"), func() -> void: f.call("victory"), func() -> void: f.call("stop", 2.0)]:
		var pt: AudioStreamPlayer = _p5_08_go(f, title, 160)
		pb = _p5_08_go(f, hull, 10); pt = _p5_08_go(f, title, 0); pb = _p5_08_go(f, act, 0)
		var cleared: bool = not bool(f.get("_preview_chain")) and is_zero_approx(float(f.get("_single_base")))
		_step(f, 0.5)
		_ok(cleared and not is_same(_p5_08_go(f, title, 0), pt) and is_zero_approx(float(f.get("_single_base"))), "P5-08 non-preview resets chain")
	var pm: AudioStreamPlayer = _p5_08_go(f, title, 160)
	f.call("set_volume", 0.0); f.call("set_on", false); paused = true
	pb = _p5_08_go(f, hull, 10)
	_ok(is_same(_p5_08_go(f, title, 0), pm) and float(f.get("_single_base")) > 0.5 and AudioServer.is_bus_mute(AudioServer.get_bus_index("music")) and f.process_mode == Node.PROCESS_MODE_ALWAYS, "P5-08 pause and mute keep reclaim")
	paused = false; f.call("set_on", true); f.call("set_volume", 0.7)
	_ok(is_equal_approx(float(f.call("_gain", "sting_victory")), -5.0) and is_equal_approx(float(f.call("_gain", "sting_champion")), -5.0) and is_equal_approx(float(f.call("_gain", "sting_lose")), -5.0), "P5-08 keeps #3115 sting trims")
	f.call("release")
	_ok(not bool(f.get("_preview_chain")) and is_zero_approx(float(f.get("_single_base"))) and (f.get("_old") as Array).is_empty() and (f.get("_streams") as Dictionary).is_empty(), "P5-08 release clears state")
	f.free()


func _check_p5_02_arm1() -> void:
	var f: Node = Player.new()
	root.add_child(f); f.set_process(false)
	_ok(is_equal_approx(Player.RESULT_FADE_OUT, 0.35) and is_equal_approx(Player.FADE_IN, 2.5) and is_equal_approx(Player.TRANSITION_FADE_S, 0.4), "P5-02 constants")
	for row: Array in [["boss_win", true, true, "sting_champion"], ["win", false, true, "sting_victory"], ["loss", false, false, "sting_lose"]]:
		f.call("play_battle", "sunward", "chorus", bool(row[1])); f.call("set_intensity", 1.0); f.set("_ival", 1.0); _step(f, 3.0)
		var started: bool = bool(f.call("victory", bool(row[1])) if bool(row[2]) else f.call("defeat"))
		var sp: AudioStreamPlayer = f.get("_sting")
		var hot: AudioStreamPlayer = f.get("_hot")
		f.call("_process", 0.175)
		var g_mid: float = float(f.get("_battle_gain"))
		var rel_mid: float = hot.volume_db - float(f.get("_hot_db")); f.call("_process", 0.175)
		var g_end: float = float(f.get("_battle_gain")); f.call("_process", 0.05)
		_ok(started and sp.playing and sp.stream == f.call("_stream", str(row[3]), false) and is_equal_approx(g_mid, 0.5) and absf(rel_mid - linear_to_db(sqrt(0.5))) < 0.25
			and g_end <= 1e-4 and not (f.get("_calm") as AudioStreamPlayer).playing and not hot.playing and not (f.get("_bed") as AudioStreamPlayer).playing,
			"P5-02 %s 0.35s fade (mid=%.2fdB end=%.4f)" % [str(row[0]), rel_mid, g_end])
	for dest: String in ["map", "yard"]:
		f.call("play_battle", "sunward", "meridian", false); _step(f, 3.0); f.call("play_" + dest, 1); f.call("_process", Player.FADE_IN * 0.5)
		var mid_g: float = float(f.get("_battle_gain")); _step(f, Player.FADE_IN * 0.5 + 0.1)
		_ok(is_equal_approx(mid_g, 0.5) and is_equal_approx(float(f.get("_battle_fade_dur")), Player.FADE_IN) and not (f.get("_calm") as AudioStreamPlayer).playing,
			"P5-02 battle->%s keeps 2.50s fade (mid=%.3f)" % [dest, mid_g])
	f.call("play_battle", "sunward", "chorus", true); _step(f, 3.0); f.call("victory", true); f.call("carry_sting_on_continue"); f.call("play_map", 1); f.call("_process", 0.40)
	_ok((f.get("_sting") as AudioStreamPlayer).playing and not (f.get("_calm") as AudioStreamPlayer).playing and not (f.get("_hot") as AudioStreamPlayer).playing, "P5-02 carry sting clears battle in 0.35s")
	f.call("set_on", false); _ok(not bool(f.call("victory", false)), "P5-02 music off returns false")
	f.call("set_on", true); f.call("set_master", 0.0); _ok(not bool(f.call("victory", true)), "P5-02 muted master returns false"); f.call("set_master", 1.0)
	var stings: Dictionary = (f.get("man") as Dictionary)["stings"]
	var sv: String = str(stings["victory"]); stings["victory"] = ""; _ok(not bool(f.call("victory", false)), "P5-02 missing sting returns false"); stings["victory"] = sv
	f.call("release"); _ok(is_equal_approx(float(f.get("_battle_fade_dur")), Player.FADE_IN), "P5-02 release resets _battle_fade_dur"); f.free()
