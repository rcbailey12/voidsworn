extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Headless check of the music player and its tracks (PC):
#   godot --headless --path godot --script res://music/test/music_check.gd
# Loads music.json, opens every track, then walks title -> map -> battle (intensity ramp up and down) -> victory,
# checking the layer volumes move the right way. Prints MUSIC CHECK PASS or FAIL with the reasons.

const Player := preload("res://music/music_player.gd")
const TITLE_LOOP := "title_hollow_sun_3525"
const FactionIds := preload("res://rules/faction_ids.gd")   # R590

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
	# Issue 3118: the master Volume scales the music on the same curve as the sound; 0 mutes it; 1.0 is the old level.
	var mb := AudioServer.get_bus_index("music")
	m.call("set_volume", 0.7)
	m.call("set_master", 0.8)
	_ok(absf(AudioServer.get_bus_volume_db(mb) - linear_to_db(pow(0.7, 1.6) * pow(0.8, 1.6))) < 0.05, "master Volume 0.8 turns the music down with the sound")
	m.call("set_master", 0.0)
	_ok(AudioServer.is_bus_mute(mb), "master Volume 0 mutes the music")
	m.call("set_master", 1.0)
	_ok(absf(AudioServer.get_bus_volume_db(mb) - linear_to_db(pow(0.7, 1.6))) < 0.05 and not AudioServer.is_bus_mute(mb), "master Volume 1.0 leaves the music as tuned")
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
			_check_pair(m, tracks, stem)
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
	var boss_pair: Array = (m.get("_stem_pairs") as Dictionary).get("boss", [])
	_ok(boss_pair == ["boss_2485_calm", "boss_2485_full"], "the picked boss pair is wired")
	m.call("play_battle", "sunward", "chorus", true)
	_step(m, 3.0)
	if boss_pair.size() == 2:
		_check_pair(m, tracks, String(boss_pair[0]).trim_suffix("_calm"))   # issue 2485: the boss pair is the whole score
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
	m.call("play_map", 2)
	_step(m, 4.0)
	_ok(String(m.call("state")["mode"]) == "map", "back to the map after a sting")
	var sting: AudioStreamPlayer = m.get("_sting")
	_ok(not sting.playing, "map hand-off ends the reward outro")
	m.call("victory", true)
	_ok(sting.playing and sting.stream != null, "victory outro plays while the result is open")
	m.call("play_title")
	_ok(not sting.playing and sting.stream == null, "quick exit to title stops the victory outro")
	m.call("defeat")
	_ok(sting.playing and sting.stream != null, "defeat outro plays while the result is open")
	m.call("play_battle", "sunward", "hullbreakers")
	_ok(not sting.playing and sting.stream == null, "new battle stops the defeat outro")
	m.call("victory")
	m.call("stop")
	_ok(not sting.playing and sting.stream == null, "stop releases the outro")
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


func _check_pair(m: Node, tracks: Dictionary, stem: String) -> void:
	_ok(bool(m.get("_stem_pair")), stem + " is the active battle pair")
	var bed: AudioStreamPlayer = m.get("_bed")
	_ok(bed.stream == null and not bed.playing, stem + " plays without a separate faction bed")
	for layer in [["_calm", "_calm"], ["_hot", "_full"]]:
		var p: AudioStreamPlayer = m.get(layer[0])
		var id: String = stem + layer[1]
		var stream := p.stream as AudioStreamOggVorbis
		_ok(stream != null and stream == m.call("_stream", id, true) and p.playing, id + " is playing")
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
	pairs["boss"] = [String(pairs["boss"][0]), "boss_gone_full"]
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
