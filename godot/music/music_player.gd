extends Node
# Adaptive music for Voidsworn (owner: music and portraits helper; R37 direction, R40 free licensed tracks).
# Brass and tactical percussion in battle, a synth drone on the map, organ and machine sounds only as faction flavour.
#
# How G2 uses it (one node for the whole game, e.g. a child of Main):
#   var music = preload("res://music/music_player.gd").new(); add_child(music)
#   music.set_volume(settings.music_volume); music.set_on(settings.music)    # settings screen hooks
#   music.play_title()                                # title screen
#   music.play_map(sector)                            # campaign map (sector 1..3)
#   music.play_yard(sector)                           # shipyard / dry dock (falls back to map bed if unconfigured)
#   music.play_end()                                  # run-end bed (silent fade-out fallback if unconfigured)
#   music.play_battle(player_fac, enemy_fac, boss)    # battle start: calm layer, intense layer muted, faction flavour
#   music.set_intensity(x)                            # 0..1, any time in battle (or music.feed(stats) once per activation)
#   music.victory() / music.defeat()                  # stings; the battle layers fade out under them
#   music.stop(2.0)
# music.json and stem_pairs.json select tracks and gains. Audio files live in godot/music/tracks/.
# Missing files are skipped quietly, so the game runs with no music at all.

signal sting_finished(kind: String)

const MANIFEST := "res://music/music.json"
const STEM_MANIFEST := "res://music/stem_pairs.json"
const BUS := "music"
# Issue 5048 (Round 4): raises active music +0.9 dB (keeping all 34 tracks including map_s2_2485 at -1.91 dBFS below
# -1.0 dBTP even at max sliders; paired with EFFECTS_LIFT_DB = -2.5 dB targets ~5.3 LU Effects-over-Music). Never applied
# when muted or at/below 0.001.
const MUSIC_LIFT_DB := 0.9
const SMOOTH := 1.6          # seconds, time constant of the intensity follower
const FADE_IN := 2.5
const RESULT_FADE_OUT: float = 0.35
const XFADE := 3.0           # seconds for a map or title change
const YARD_XFADE := 2.0      # issue 3525: seconds for shipyard / dry dock crossfade
const END_FADE_IN := 3.0     # issue 3525: seconds for run-end bed fade-in
const TRANSITION_FADE_S := 0.4
const BOSS_INTENSITY_FLOOR := 0.3
const LO := 0.38             # intensity band where the calm layer hands over to the intense one
const HI := 0.62
const URGENCY_LIFT := 0.3    # issue 2034: most the objective's urgency adds to the battle intensity
const ACCENTS := {"breach": [0.68, 2.0], "shield_break": [0.76, 2.5], "capital_death": [1.0, 4.5]}

const FactionIds := preload("res://rules/faction_ids.gd")   # R590: music.json and stem_pairs.json keep the old faction ids (stems)
var man := {}
var vol := 0.7
var master := 1.0            # issue 3118: the settings' master Volume (main.gd "volume"); it scales the music too
var on := true
var intensity := 0.0         # target, set by the game
var _ival := 0.0             # smoothed
var _streams := {}           # track id -> AudioStream (cache)
var _mode := ""              # "", title, map, yard, end, battle, sting, preview
var _single: AudioStreamPlayer      # title / map / yard / end loop (current)
var _old: Array = []                # players fading out: [{p, from, t, dur}]
var _calm: AudioStreamPlayer
var _hot: AudioStreamPlayer
var _bed: AudioStreamPlayer
var _sting: AudioStreamPlayer
var _carry_sting := false
var _bed_db := -14.0
var _battle_gain := 0.0             # 0..1 master fade for the battle group
var _battle_target := 0.0
var _battle_fade_dur: float = FADE_IN
var _min_hot_gain := 0.0            # belongs to the playing stems, including their fade under a sting
var _single_gain := 0.0
var _single_target := 0.0
var _single_fade_dur := XFADE
var _single_base := 0.0             # P5-08: recovered normalized linear gain [0..1] when reclaiming a live title/preview tail
var _preview_chain := false         # P5-08: true only across uninterrupted title/preview single requests
var _single_pos := 0.0              # tracked single-track playback position (s) for parked map resume
var _single_db := 0.0
var _calm_db := 0.0
var _hot_db := 0.0
var _boss := false
var _stem_pair := false
var _stem_pairs := {}
var _title_loop := ""
var _map_loops := {}
var _yard_loop = ""                 # String track id, pair dict/array, or list of pairs from stem_pairs.json
var _end_loop = ""                  # String track id or pair entry from stem_pairs.json
var _last_map_sector := 1
var _map_sector := 0
var _yard_sector := 0
var _parked_map_id := ""
var _parked_map_pos := 0.0
var _last_pair := {}                # faction/role key -> last played track IDs
var _gain_overrides := {}
var _accents := {}
var _ending := false
var _retreat_calm := false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	name = "Music"
	process_mode = Node.PROCESS_MODE_ALWAYS     # keeps playing under a paused menu
	_rng.randomize()
	_bus()
	if FileAccess.file_exists(MANIFEST):
		var m = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
		if m is Dictionary:
			man = m
	if FileAccess.file_exists(STEM_MANIFEST):
		var stems = JSON.parse_string(FileAccess.get_file_as_string(STEM_MANIFEST))
		if stems is Dictionary:
			_stem_pairs = stems.get("pairs", {})
			_title_loop = str(stems.get("title_loop", ""))
			_map_loops = stems.get("map_loops", {})
			_yard_loop = stems.get("yard_loop", stems.get("yard", ""))
			_end_loop = stems.get("end_loop", stems.get("end", ""))
			_gain_overrides = stems.get("gain_overrides_db", {})
			var tracks: Dictionary = man.get("tracks", {})
			tracks.merge(stems.get("tracks", {}))
			man["tracks"] = tracks
	_calm = _player()
	_hot = _player()
	_bed = _player()
	_sting = _player()
	_sting.finished.connect(_on_sting_done)
	set_volume(vol)


func _bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	var i := AudioServer.bus_count
	AudioServer.add_bus(i)
	AudioServer.set_bus_name(i, BUS)
	AudioServer.set_bus_send(i, "music_duck" if AudioServer.get_bus_index("music_duck") >= 0 else "Master")


func _player() -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = BUS
	p.volume_db = -80.0
	add_child(p)
	return p


# ---------- settings ----------

func set_volume(v: float) -> void:
	vol = clampf(v, 0.0, 1.0)
	_apply_bus()


func set_on(v: bool) -> void:
	on = v
	_apply_bus()


# Issue 3118: the master Volume slider turns the music down with everything else, on the same curve as the sound.
func set_master(v: float) -> void:
	if not is_finite(v):
		return
	master = clampf(v, 0.0, 1.0)
	_apply_bus()


func _apply_bus() -> void:
	var i := AudioServer.get_bus_index(BUS)
	if i < 0:
		return
	var muted := not on or vol <= 0.001 or master <= 0.001
	var g := 0.0 if muted else pow(vol, 1.6) * pow(master, 1.6)
	var db := linear_to_db(maxf(g, 1e-5)) + (MUSIC_LIFT_DB if on and g > 0.0 else 0.0)
	AudioServer.set_bus_volume_db(i, db)
	AudioServer.set_bus_mute(i, muted)


# ---------- tracks ----------

func _track(id: String) -> Dictionary:
	var all: Dictionary = man.get("tracks", {})
	var t = all.get(id, {})
	return t if t is Dictionary else {}


func _stream(id: String, loop: bool) -> AudioStream:
	if id == "":
		return null
	if _streams.has(id):
		return _streams[id]
	var t := _track(id)
	if t.is_empty():
		return null
	var p := "res://music/tracks/" + String(t.get("file", ""))
	var s: AudioStream = null
	if _imported_ok(p):
		var r = load(p)
		if r is AudioStream:
			s = r
	if s == null and FileAccess.file_exists(p):
		s = AudioStreamOggVorbis.load_from_file(p)
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = loop
		(s as AudioStreamOggVorbis).loop_offset = float(t.get("loop_from", 0.0))
	_streams[id] = s
	return s


static func _imported_ok(p: String) -> bool:
	var ip := p + ".import"
	if not FileAccess.file_exists(ip):
		return false
	for line in FileAccess.get_file_as_string(ip).split("\n"):
		if line.begins_with("path=") or line.begins_with("path."):
			var q := line.substr(line.find("\"") + 1)
			q = q.substr(0, q.find("\""))
			return q != "" and FileAccess.file_exists(q)
	return false


func _gain(id: String) -> float:
	return float(_gain_overrides.get(id, _track(id).get("gain_db", 0.0)))


func _pick(key) -> String:
	# a manifest slot is a track id or a list of ids (one is picked at random)
	if key is Array:
		var a: Array = key
		return String(a[_rng.randi() % a.size()]) if not a.is_empty() else ""
	return String(key) if key != null else ""


func _slot(path: Array) -> String:
	var v = man
	for k in path:
		if not (v is Dictionary) or not v.has(k):
			return ""
		v = v[k]
	return _pick(v)


# Normalize a stem_pairs.json entry into a list of pair arrays ([calm, full] or [single]).
# Supports legacy flat string arrays (["a_calm", "a_full"]), flat objects ({"calm": ..., "full": ...}),
# and lists of pair objects or arrays ([{"calm": ..., "full": ...}, ...]).
static func _normalize_pairs(entry) -> Array:
	if entry is String:
		var s := String(entry)
		return [[s]] if s != "" else []
	if entry is Dictionary:
		var d: Dictionary = entry
		var calm := str(d.get("calm", ""))
		var full := str(d.get("full", d.get("intense", "")))
		if calm != "" and full != "":
			return [[calm, full]]
		if full != "":
			return [[full]]
		if calm != "":
			return [[calm]]
		return []
	if entry is Array:
		var arr: Array = entry
		if arr.is_empty():
			return []
		var all_strings := true
		for item in arr:
			if not (item is String):
				all_strings = false
				break
		if all_strings:
			var flat: Array = []
			for item in arr:
				var s := String(item)
				if s != "":
					flat.append(s)
			return [flat] if not flat.is_empty() else []
		var out: Array = []
		for item in arr:
			for p in _normalize_pairs(item):
				out.append(p)
		return out
	return []


# The pairs whose files are there. Nothing is decoded here: a battle plays one pair, so only that one is loaded
# (issue 4325, _pick_battle_pair).
func _playable_pairs(entry) -> Array:
	var out: Array = []
	for pair in _normalize_pairs(entry):
		if pair is Array and (pair as Array).size() == 2:
			var calm_id := String(pair[0])
			var full_id := String(pair[1])
			if _has_file(calm_id) and _has_file(full_id):
				out.append([calm_id, full_id])
	return out


# Whether _stream could play this track. A track tried before keeps the answer it gave.
func _has_file(id: String) -> bool:
	if _streams.has(id):
		return _streams[id] != null
	var t := _track(id)
	if t.is_empty():
		return false
	var p := "res://music/tracks/" + String(t.get("file", ""))
	return _imported_ok(p) or FileAccess.file_exists(p)


# This battle's pair with both stems loaded, or [] when none plays. A pair whose file is there but does not load leaves
# the pool, and the pair the last battle really played stays the one to avoid.
func _pick_battle_pair(key: String, entry) -> Array:
	var candidates := _playable_pairs(entry)
	while not candidates.is_empty():
		var before = _last_pair.get(key)
		var picked := _pick_pair_non_repeating(key, candidates)
		if _stream(String(picked[0]), true) != null and _stream(String(picked[1]), true) != null:
			return picked
		candidates.erase(picked)
		if before == null:
			_last_pair.erase(key)
		else:
			_last_pair[key] = before
	return []


func _pick_pair_non_repeating(key: String, candidates: Array) -> Array:
	if candidates.is_empty():
		return []
	# Filtering missing stems or reordering the manifest can move a loop to another index.
	var prev: Array = _last_pair.get(key, [])
	var pool: Array = []
	for pair in candidates:
		if pair != prev:
			pool.append(pair)
	var chosen: Array = candidates[0] if pool.is_empty() else pool[_rng.randi_range(0, pool.size() - 1)]
	_last_pair[key] = chosen
	return chosen


# Normalize a single-track manifest slot (yard_loop, end_loop) into a list of candidate track IDs.
# A plain array of strings ["a", "b"] is a pool of single tracks, never a calm/full battle pair.
static func _normalize_single_ids(entry) -> Array:
	if entry is String:
		var s := String(entry)
		return [s] if s != "" else []
	if entry is Dictionary:
		var d: Dictionary = entry
		var id := str(d.get("id", d.get("calm", d.get("full", d.get("intense", "")))))
		return [id] if id != "" else []
	if entry is Array:
		var out: Array = []
		for item in (entry as Array):
			for id in _normalize_single_ids(item):
				out.append(id)
		return out
	return []


func _first_playable_id(entry, pick_key := "") -> String:
	var playable: Array = []
	for raw_id in _normalize_single_ids(entry):
		var id := String(raw_id)
		if id != "" and _stream(id, true) != null:
			playable.append([id])
	if playable.is_empty():
		return ""
	if pick_key != "" and playable.size() >= 2:
		var picked := _pick_pair_non_repeating(pick_key, playable)
		return String(picked[0]) if not picked.is_empty() else ""
	return String(playable[0][0])


func _resolve_yard_id() -> String:
	var id := _first_playable_id(_yard_loop, "yard")
	if id != "":
		return id
	for key in ["yard", "shipyard"]:
		id = _first_playable_id(_stem_pairs.get(key), "yard")
		if id != "":
			return id
	var slot_id := _slot(["yard"])
	if slot_id != "" and _stream(slot_id, true) != null:
		return slot_id
	return ""


func _resolve_end_id() -> String:
	var id := _first_playable_id(_end_loop)
	if id != "":
		return id
	id = _first_playable_id(_stem_pairs.get("end"))
	if id != "":
		return id
	var slot_id := _slot(["end"])
	if slot_id != "" and _stream(slot_id, true) != null:
		return slot_id
	return ""


func _clear_parked_map() -> void:
	_parked_map_id = ""
	_parked_map_pos = 0.0


# ---------- title, map, yard and end ----------

func play_title() -> void:
	_clear_parked_map()
	var id := _title_loop
	if id == "" or _stream(id, true) == null:
		id = _slot(["title"])
	_play_single(id, "title", XFADE)


func play_map(sector := 1) -> void:
	# Issue 2485: stem_pairs.json "map_loops" holds the new map loop per sector; a missing file keeps the legacy track.
	_last_map_sector = sector
	_map_sector = sector
	var id := str(_map_loops.get(str(sector), ""))
	if id == "" or _stream(id, true) == null:
		id = _slot(["map", str(sector)])
	if id == "":
		id = _slot(["map", "default"])
	var from_yard := _mode == "yard"
	var resume_pos := 0.0
	if _parked_map_id != "" and _parked_map_id == id and _parked_map_pos > 0.0:
		resume_pos = _parked_map_pos
	_clear_parked_map()
	_play_single(id, "map", YARD_XFADE if from_yard else XFADE, resume_pos)


# Issue 3525: Shipyard / Dry Dock state. Crossfades in over 2.0 s when configured in stem_pairs.json,
# parks the map playback position for seamless resume, and falls back cleanly to the map bed when absent.
func play_yard(sector := 0) -> void:
	var target_sector := sector if sector > 0 else _last_map_sector
	if _mode == "yard" and _single != null and _single.playing and _yard_sector == target_sector:
		_single_target = 1.0
		_battle_target = 0.0
		return
	var id := _resolve_yard_id()
	if id == "":
		if _mode == "map" and _single != null and _single.playing and _map_sector == target_sector:
			_last_map_sector = target_sector
			return
		play_map(target_sector)
		return
	_last_map_sector = target_sector
	_yard_sector = target_sector
	if _mode == "map" and _single != null and _single.playing:
		var map_id := String(_single.get_meta("id", ""))
		if map_id != "":
			var real_pos := _single.get_playback_position()
			var pos := _single_pos if AudioServer.get_driver_name() == "Dummy" or (real_pos < 0.05 and _single_pos >= 0.05) else real_pos
			_parked_map_id = map_id
			_parked_map_pos = pos
	_play_single(id, "yard", YARD_XFADE)


# Issue 3525: Run-end bed. Fades in over 3.0 s when configured; fades out cleanly to silence when absent.
func play_end() -> void:
	_clear_parked_map()
	var id := _resolve_end_id()
	_play_single(id, "end", END_FADE_IN)


# The Faction Desk previews the full mix, or the only stem in a single-track entry.
# Only factions without a pair use fac_* themes. An unavailable preview returns to the title loop.
func faction_preview_id(fac: String) -> String:
	fac = FactionIds.stem(fac)   # R590: music.json and stem_pairs.json keep the old faction ids
	var pairs := _normalize_pairs(_stem_pairs.get(fac))
	if not pairs.is_empty():
		var pair: Array = pairs[0]
		var id := str(pair[1] if pair.size() >= 2 else pair[0])
		return id if not _track(id).is_empty() and _stream(id, true) != null else ""
	var fl := _flavour(fac)
	for slot in ["intense", "calm", "bed"]:
		if fl.has(slot):
			var v = fl[slot]
			var id := str(v[0]) if v is Array and not (v as Array).is_empty() else str(v)
			if id.begins_with("fac_") and not _track(id).is_empty():
				return id
	return ""


func play_faction_preview(fac: String) -> void:
	_clear_parked_map()
	var id := faction_preview_id(fac)
	if id == "":
		play_title()
		return
	_play_single(id, "preview", XFADE)


func _play_single(id: String, mode: String, fade_dur := XFADE, start_pos := 0.0) -> void:
	# Only the Continue hand-off lets the current sting finish over one title, map or end fade-in.
	if _carry_sting and mode != "preview":
		_carry_sting = false
	else:
		_stop_sting()
	if _mode != "sting":
		_battle_fade_dur = FADE_IN
	var menu_mode: bool = mode == "title" or mode == "preview"
	if id != "" and _single != null and _single.playing and _single.get_meta("id", "") == id:
		_mode = mode
		_preview_chain = menu_mode
		_retreat_calm = false
		_single_target = 1.0
		_battle_target = 0.0
		return
	var can_reclaim: bool = _preview_chain and menu_mode
	var dur := maxf(fade_dur, 1e-4)
	_fade_out_single(dur)
	_battle_target = 0.0
	_boss = false
	_retreat_calm = false
	_mode = mode
	_preview_chain = menu_mode
	_single_fade_dur = dur
	_single_pos = 0.0
	_single_base = 0.0
	var s := _stream(id, true)
	if s == null:
		return
	var reclaimed: Dictionary = _take_reusable_tail(id, mode, s) if can_reclaim else {}
	_retire_old_same(id, s)
	if not reclaimed.is_empty():
		var rp: AudioStreamPlayer = reclaimed["p"]
		_single = rp
		_single_db = _gain(id)
		_single_base = clampf(db_to_linear(rp.volume_db - _single_db), 0.0, 1.0)
		_single_gain = 0.0
		_single_target = 1.0
		var rlen: float = s.get_length()
		var adv: float = float(reclaimed.get("pos", 0.0)) + float(reclaimed.get("t", 0.0))
		_single_pos = fposmod(adv, rlen) if rlen > 0.0 else adv
		return
	var pos := start_pos
	var slen := s.get_length()
	if pos > 0.0 and slen > 0.0:
		pos = fposmod(pos, slen)
	else:
		pos = 0.0
	_single = _player()
	_single.stream = s
	_single.set_meta("id", id)
	_single_db = _gain(id)
	_single_gain = 0.0
	_single_target = 1.0
	_single_pos = pos
	_single.play(pos)


func _fade_out_single(dur: float) -> void:
	if _single != null:
		_old.append({"p": _single, "from": _single.volume_db, "t": 0.0, "dur": dur, "mode": _mode, "pos": _single_pos})
		_single = null


func _clear_old() -> void:
	for o in _old:
		var p: AudioStreamPlayer = o["p"]
		if is_instance_valid(p):
			p.stop()
			p.stream = null
			p.queue_free()
	_old.clear()


func _handoff_player(p: AudioStreamPlayer, dur: float, reconnect_sting := false) -> AudioStreamPlayer:
	if p != null and p.playing and p.stream != null and p.volume_db > -79.0:
		if p.finished.is_connected(_on_sting_done):
			p.finished.disconnect(_on_sting_done)
		if p.has_meta("kind"):
			p.remove_meta("kind")
		_old.append({"p": p, "from": p.volume_db, "t": 0.0, "dur": maxf(dur, 1e-4)})
		var fresh := _player()
		if reconnect_sting:
			fresh.finished.connect(_on_sting_done)
		return fresh
	if p != null:
		p.stop()
		p.stream = null
		p.volume_db = -80.0
		if p.has_meta("kind"):
			p.remove_meta("kind")
	return p


func _fade_out_battle(dur: float) -> void:
	_calm = _handoff_player(_calm, dur)
	_hot = _handoff_player(_hot, dur)
	_bed = _handoff_player(_bed, dur)


func _take_reusable_tail(id: String, mode: String, s: AudioStream) -> Dictionary:
	if id == "" or s == null or (mode != "title" and mode != "preview"):
		return {}
	if s is AudioStreamOggVorbis and not (s as AudioStreamOggVorbis).loop:
		return {}
	for i in range(_old.size() - 1, -1, -1):
		var o: Dictionary = _old[i]
		if str(o.get("mode", "")) != mode:
			continue
		var raw_p: Variant = o.get("p")
		if not is_instance_valid(raw_p) or not (raw_p is AudioStreamPlayer):
			continue
		var p: AudioStreamPlayer = raw_p as AudioStreamPlayer
		if not p.is_queued_for_deletion() and p.playing and String(p.get_meta("id", "")) == id and p.stream == s:
			_old.remove_at(i)
			return o
	return {}


func _retire_old_same(id: String, s: AudioStream) -> void:
	for i in range(_old.size() - 1, -1, -1):
		var o: Dictionary = _old[i]
		var p: AudioStreamPlayer = o["p"]
		if (id != "" and String(p.get_meta("id", "")) == id) or (s != null and p.stream == s):
			p.stop()
			p.stream = null
			p.queue_free()
			_old.remove_at(i)


# ---------- battle ----------

func play_battle(player_fac := "", enemy_fac := "", boss := false) -> void:
	_stop_sting()
	_clear_parked_map()
	_fade_out_single(FADE_IN)
	_fade_out_battle(TRANSITION_FADE_S)
	_single_base = 0.0
	_preview_chain = false
	_mode = "battle"
	_boss = boss
	_retreat_calm = false
	intensity = _intensity_floor()
	_ival = intensity
	# 0.3 is below LO. Preserve the approved opening blend at 0.45 without inflating combat intensity.
	_min_hot_gain = smoothstep(LO, HI, 0.45) if boss else 0.0
	_accents.clear()
	_ending = false
	# faction flavour: the enemy's colour wins (you hear who you are fighting); your own faction is the fallback
	player_fac = FactionIds.stem(player_fac)   # R590: the stem pairs and flavours are keyed by the old faction ids
	enemy_fac = FactionIds.stem(enemy_fac)
	var fac := enemy_fac
	var fl := _flavour(enemy_fac)
	if fl.is_empty():
		fac = player_fac
		fl = _flavour(player_fac)
	var calm_id := _pick(fl.get("calm")) if fl.has("calm") else ""
	if calm_id == "":
		calm_id = _slot(["battle", "calm"])
	var hot_id := _pick(fl.get("intense")) if fl.has("intense") else ""
	if hot_id == "":
		hot_id = _slot(["battle", "intense"])
	if boss and _slot(["battle", "boss"]) != "":
		hot_id = _slot(["battle", "boss"])      # sector flagship and finale fights: the boss theme is the intense layer
	_stem_pair = false
	# Issue 2485 / 3525: pick a playable stem pair (supporting flat objects and non-repeating arrays for Loop B).
	var pair_key := "boss" if boss else fac
	var picked := _pick_battle_pair(pair_key, _stem_pairs.get(pair_key))
	if not picked.is_empty():
		calm_id = String(picked[0])
		hot_id = String(picked[1])
		_stem_pair = true
	# A matched pair is the whole score. Keep the legacy bed for the preview, boss and missing-pair fallback.
	var bed_id := "" if _stem_pair else _pick(fl.get("bed"))
	_bed_db = float(fl.get("bed_db", -14.0))
	var calm_st := _stream(calm_id, true)
	var hot_st := _stream(hot_id, true)
	var bed_st := _stream(bed_id, true)
	_prep(_calm, calm_st)
	_prep(_hot, hot_st)
	_prep(_bed, bed_st)
	if _calm.stream != null:
		_calm.play(0.0)
	if _hot.stream != null:
		_hot.play(0.0)
	if _bed.stream != null:
		_bed.play(0.0)
	_calm_db = _gain(calm_id)
	_hot_db = _gain(hot_id)
	_bed_db += _gain(bed_id)
	_battle_gain = 0.0
	_battle_target = 1.0
	_battle_fade_dur = FADE_IN


func _flavour(fac: String) -> Dictionary:
	if fac == "":
		return {}
	var all: Dictionary = man.get("factions", {})
	var f = all.get(FactionIds.stem(fac), {})
	return f if f is Dictionary else {}


func _prep(p: AudioStreamPlayer, st: AudioStream) -> void:
	p.stop()
	p.stream = st
	p.volume_db = -80.0


func _intensity_floor() -> float:
	return BOSS_INTENSITY_FLOOR if _mode == "battle" and _boss and not _retreat_calm else 0.0


func set_intensity(x: float) -> void:
	intensity = clampf(x, _intensity_floor(), 1.0)


func accent(kind: String) -> void:
	if _mode == "battle" and not _retreat_calm and ACCENTS.has(kind):
		_accents[kind] = float(ACCENTS[kind][1])
		if _ending:
			intensity = maxf(intensity, float(ACCENTS[kind][0]))


func _intensity_target() -> float:
	var target := maxf(intensity, _intensity_floor())
	for kind in _accents:
		target = maxf(target, float(ACCENTS[kind][0]))
	return target


func hold_intensity() -> void:
	# The result can be known before the last shot or explosion has finished.
	_retreat_calm = false
	_ending = true
	intensity = maxf(_ival, _intensity_target())


func calm_retreat() -> void:
	_retreat_calm = true
	_ending = false
	_min_hot_gain = 0.0
	_accents.clear()
	intensity = 0.0


# One call per activation or round with whatever the battle knows; returns the intensity it set.
# d keys (all optional): mine, enemy (ships alive), mine0, enemy0 (ships at start), hull (your fleet hull left, 0..1),
# flagship (your flagship hull left, 0..1), shots (hits this round), close (enemy ships within 3 hexes of yours), boss (bool),
# urgency (0..1, objective_urgency below: a relay one tick from changing hands, a transport one move from escape)
func feed(d: Dictionary) -> float:
	if _ending or _retreat_calm:
		return intensity
	var x := 0.15
	var close := float(d.get("close", 0))
	x += minf(close / 6.0, 1.0) * 0.35                               # contact
	x += minf(float(d.get("shots", 0)) / 12.0, 1.0) * 0.52           # a heavy ranged volley can reach the full mix on its own
	var hull := float(d.get("hull", 1.0))
	x += (1.0 - clampf(hull, 0.0, 1.0)) * 0.25                       # damage taken
	if float(d.get("flagship", 1.0)) < 0.5:
		x += 0.15                                                    # flagship in danger
	if bool(d.get("boss", false)):
		x += 0.15
	x += clampf(float(d.get("urgency", 0.0)), 0.0, 1.0) * URGENCY_LIFT   # issue 2034: the objective's last step lifts the music
	var mine := float(d.get("mine", 1))
	var enemy := float(d.get("enemy", 1))
	if enemy <= 0.0 or mine <= 0.0:
		# The roster excludes wings and can also recover a ship. Only a confirmed
		# battle result latches the hold, but a last volley must not drop the mix.
		x = maxf(x, maxf(_ival, _intensity_target()))
	set_intensity(x)
	return intensity


# Issue 2034 (AAA item 8): how close the battle's objective is to turning, 0..1, from the battle view's obj and units
# (battle_api view: obj {type, score, escore | exitR, total, need, esc}; units {side, dead, fled, squadron, weapons, r, mp}).
# hold: the relay has 3 ticks to a side; one tick left for either side is 1.0, one tick taken 0.35.
# intercept: a live transport that can reach the exit edge with one move is 0.7, 1.0 when one more escape ends the fight.
# Every other objective is 0 (the fight's own pressure already moves the music).
func objective_urgency(obj, units: Array) -> float:
	if not (obj is Dictionary):
		return 0.0
	match str(obj.get("type", "")):
		"hold":
			var lead := maxi(int(obj.get("score", 0)), int(obj.get("escore", 0)))
			return 1.0 if lead >= 2 else 0.35 if lead == 1 else 0.0
		"intercept":
			var exit_r := int(obj.get("exitR", 0))
			var near := false
			for u in units:
				if str(u.get("side", "")) != "enemy" or bool(u.get("dead", false)) or bool(u.get("fled", false)) or bool(u.get("squadron", false)):
					continue
				if not (u.get("weapons", [1]) as Array).is_empty():
					continue   # a transport carries no guns (rules.gd: u["weapons"] = [])
				if int(u.get("r", 0)) + int(u.get("mp", 0)) >= exit_r:
					near = true
					break
			if not near:
				return 0.0
			return 1.0 if int(obj.get("esc", 0)) >= int(obj.get("total", 0)) - int(obj.get("need", 0)) else 0.7
	return 0.0


# ---------- stings ----------

func victory(boss := false) -> bool:
	# a boss win (or any win in a battle started with boss = true) gets the champion fanfare when one is listed
	# (sting_finished still reports "victory")
	return _sting_play("victory", "victory_boss" if (boss or _boss) and _slot(["stings", "victory_boss"]) != "" else "victory")


func defeat() -> bool:
	return _sting_play("defeat")


func carry_sting_on_continue() -> void:
	_carry_sting = _sting.playing


# Issue 1448: true when the player will hear this music sting (music on, volume up and the track found), so the battle
# plays its own synth sting only when the music cannot (two victory sounds at once before).
func _sting_play(kind: String, slot := "") -> bool:
	_stop_sting()
	_battle_target = 0.0
	_battle_fade_dur = RESULT_FADE_OUT
	_boss = false
	_retreat_calm = false
	_fade_out_single(1.2)
	_single_base = 0.0
	_preview_chain = false
	_mode = "sting"
	# issue 4212: a muted master is silence too (the music bus is muted), so the sting reports finished now
	if not on or vol <= 0.001 or master <= 0.001:
		sting_finished.emit(kind)
		return false
	var id := _slot(["stings", slot if slot != "" else kind])
	var s := _stream(id, false)
	if s == null:
		sting_finished.emit(kind)
		return false
	_sting.stream = s
	_sting.volume_db = _gain(id)
	_sting.set_meta("kind", kind)
	_sting.play()
	return true


func _on_sting_done() -> void:
	_carry_sting = false
	sting_finished.emit(String(_sting.get_meta("kind", "")))


func _stop_sting(fade := true) -> void:
	_carry_sting = false
	if fade:
		_sting = _handoff_player(_sting, TRANSITION_FADE_S, true)
	else:
		_sting.stop()
		_sting.stream = null
		_sting.volume_db = -80.0
		if _sting.has_meta("kind"):
			_sting.remove_meta("kind")


func stop(dur := 2.0) -> void:
	_stop_sting(false)
	_clear_old()
	_clear_parked_map()
	if dur <= 0.0:
		if _single != null:
			_single.stop()
			_single.stream = null
			_single.queue_free()
			_single = null
		for p in [_calm, _hot, _bed]:
			p.stop()
			p.stream = null
			p.volume_db = -80.0
		_battle_gain = 0.0
		_min_hot_gain = 0.0
	else:
		_fade_out_single(dur)
	_battle_target = 0.0
	_battle_fade_dur = FADE_IN
	_boss = false
	_retreat_calm = false
	_ending = false
	_accents.clear()
	_single_base = 0.0
	_preview_chain = false
	_mode = ""


# Issue 1457: quit_clean calls this before the tree quits. A player still playing at exit keeps its
# AudioStreamPlayback, so the title track was reported as a resource in use at exit.
func release() -> void:
	set_process(false)
	_clear_old()
	if _single != null:
		_single.stop()
		_single.stream = null
		_single.queue_free()
		_single = null
	# every player child, including faded ones already queued for freeing
	for p in get_children():
		if p is AudioStreamPlayer:
			p.stop()
			p.stream = null
	_streams.clear()
	_last_pair.clear()
	_clear_parked_map()
	_single_pos = 0.0
	_single_base = 0.0
	_preview_chain = false
	_map_sector = 0
	_yard_sector = 0
	_boss = false
	_retreat_calm = false
	_min_hot_gain = 0.0
	_battle_fade_dur = FADE_IN
	_ending = false
	_accents.clear()
	_mode = ""


# ---------- per frame: volumes ----------

func _process(dt: float) -> void:
	# intensity follower: rises faster than it falls, so a burst of fire lands quickly and the calm returns slowly
	var target := _intensity_target()
	for kind in _accents.keys():
		_accents[kind] -= dt
		if float(_accents[kind]) <= 0.0:
			_accents.erase(kind)
	var rise := SMOOTH if _accents.is_empty() else 0.55
	var k := dt / (rise if target > _ival else SMOOTH * 2.5)
	_ival += (target - _ival) * clampf(k, 0.0, 1.0)
	var battle_dur: float = _battle_fade_dur if _battle_target < _battle_gain else FADE_IN
	_battle_gain = _approach(_battle_gain, _battle_target, dt / maxf(battle_dur, 1e-4))
	var battle_env := equal_power_in(_battle_gain)
	var hot := maxf(_min_hot_gain, smoothstep(LO, HI, _ival))
	# Paired mixes carry the same music (phase-locked linear blend). At full intensity, only the full mix is audible.
	var calm := 1.0 - hot if _stem_pair else 1.0 - 0.85 * hot
	_calm.volume_db = _db(calm * battle_env) + _calm_db
	_hot.volume_db = _db(hot * battle_env) + _hot_db
	_bed.volume_db = _db(battle_env * (1.0 - 0.4 * hot)) + _bed_db
	if _battle_gain <= 0.0 and _battle_target <= 0.0:
		for p in [_calm, _hot, _bed]:
			if p.playing:
				p.stop()
	# Unrelated single tracks crossfade on equal-power (sin/cos) curves so the midpoint never dips by -6 dB.
	_single_gain = _approach(_single_gain, _single_target, dt / maxf(_single_fade_dur, 1e-4))
	if _single != null:
		var s_env: float = equal_power_in(_single_gain)
		if _single_base > 0.0:
			var c_env: float = equal_power_out(_single_gain)
			s_env = sqrt(s_env * s_env + _single_base * _single_base * c_env * c_env)
		_single.volume_db = _db(s_env) + _single_db
		if _single.playing:
			var slen := _single.stream.get_length() if _single.stream != null else 0.0
			_single_pos += dt
			if slen > 0.0:
				_single_pos = fposmod(_single_pos, slen)
	for i in range(_old.size() - 1, -1, -1):
		var o: Dictionary = _old[i]
		var p: AudioStreamPlayer = o["p"]
		if not is_instance_valid(p):
			_old.remove_at(i)
			continue
		o["t"] = float(o["t"]) + dt
		var p_out := clampf(float(o["t"]) / maxf(float(o["dur"]), 1e-4), 0.0, 1.0)
		var g_out := equal_power_out(p_out)
		p.volume_db = float(o["from"]) + _db(g_out)
		if p_out >= 1.0:
			p.stop()
			p.stream = null
			p.queue_free()
			_old.remove_at(i)


static func equal_power_in(t: float) -> float:
	return sin(clampf(t, 0.0, 1.0) * PI * 0.5)


static func equal_power_out(t: float) -> float:
	return cos(clampf(t, 0.0, 1.0) * PI * 0.5)


static func _approach(v: float, target: float, step: float) -> float:
	return minf(v + step, target) if v < target else maxf(v - step, target)


static func _db(g: float) -> float:
	return linear_to_db(maxf(g, 1e-4)) if g > 1e-4 else -80.0


# for tests and the settings screen
func state() -> Dictionary:
	return {"mode": _mode, "intensity": intensity, "smoothed": _ival, "calm_db": _calm.volume_db, "hot_db": _hot.volume_db,
		"bed_db": _bed.volume_db, "single": _single.get_meta("id", "") if _single != null else "",
		"single_pos": _single_pos, "parked_map_id": _parked_map_id, "parked_map_pos": _parked_map_pos,
		"boss": _boss, "tracks": (man.get("tracks", {}) as Dictionary).size()}
