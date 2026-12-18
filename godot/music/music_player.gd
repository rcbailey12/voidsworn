extends Node
# Adaptive music for Voidsworn (owner: music and portraits helper; R37 direction, R40 free licensed tracks).
# Brass and tactical percussion in battle, a synth drone on the map, organ and machine sounds only as faction flavour.
#
# How G2 uses it (one node for the whole game, e.g. a child of Main):
#   var music = preload("res://music/music_player.gd").new(); add_child(music)
#   music.set_volume(settings.music_volume); music.set_on(settings.music)    # settings screen hooks
#   music.play_title()                                # title screen
#   music.play_map(sector)                            # campaign map (sector 1..3)
#   music.play_battle(player_fac, enemy_fac)          # battle start: calm layer, intense layer muted, faction flavour
#   music.set_intensity(x)                            # 0..1, any time in battle (or music.feed(stats) once per activation)
#   music.victory() / music.defeat()                  # stings; the battle layers fade out under them
#   music.stop(2.0)
# music.json and stem_pairs.json select tracks and gains. Audio files live in godot/music/tracks/.
# Missing files are skipped quietly, so the game runs with no music at all.

signal sting_finished(kind: String)

const MANIFEST := "res://music/music.json"
const STEM_MANIFEST := "res://music/stem_pairs.json"
const BUS := "music"
const SMOOTH := 1.6          # seconds, time constant of the intensity follower
const FADE_IN := 2.5
const XFADE := 3.0           # seconds for a map or title change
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
var _mode := ""              # "", title, map, battle, sting
var _single: AudioStreamPlayer      # title / map loop (current)
var _old: Array = []                # players fading out: [{p, from, t, dur}]
var _calm: AudioStreamPlayer
var _hot: AudioStreamPlayer
var _bed: AudioStreamPlayer
var _sting: AudioStreamPlayer
var _carry_sting := false
var _bed_db := -14.0
var _battle_gain := 0.0             # 0..1 master fade for the battle group
var _battle_target := 0.0
var _single_gain := 0.0
var _single_target := 0.0
var _single_db := 0.0
var _calm_db := 0.0
var _hot_db := 0.0
var _after_sting := ""
var _boss := false
var _stem_pair := false
var _stem_pairs := {}
var _title_loop := ""
var _map_loops := {}
var _gain_overrides := {}
var _accents := {}
var _ending := false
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
	var g := pow(vol, 1.6) * pow(master, 1.6) if on else 0.0
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(g, 1e-5)))
	AudioServer.set_bus_mute(i, not on or vol <= 0.001 or master <= 0.001)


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


# ---------- title and map ----------

func play_title() -> void:
	var id := _title_loop
	if id == "" or _stream(id, true) == null:
		id = _slot(["title"])
	_play_single(id, "title")


func play_map(sector := 1) -> void:
	# Issue 2485: stem_pairs.json "map_loops" holds the new map loop per sector; a missing file keeps the legacy track.
	var id := str(_map_loops.get(str(sector), ""))
	if id == "" or _stream(id, true) == null:
		id = _slot(["map", str(sector)])
	if id == "":
		id = _slot(["map", "default"])
	_play_single(id, "map")


# The Faction Desk previews the full mix, or the only stem in a single-track entry.
# Only factions without a pair use fac_* themes. An unavailable preview returns to the title loop.
func faction_preview_id(fac: String) -> String:
	fac = FactionIds.stem(fac)   # R590: music.json and stem_pairs.json keep the old faction ids
	var pair = _stem_pairs.get(fac)
	if pair is Array and not pair.is_empty():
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
	var id := faction_preview_id(fac)
	if id == "":
		play_title()
		return
	_play_single(id, "preview")


func _play_single(id: String, mode: String) -> void:
	# Only the Continue hand-off lets the current sting finish over one title or map fade-in.
	if _carry_sting and mode != "preview":
		_carry_sting = false
	else:
		_stop_sting()
	if _single != null and _single.playing and _single.get_meta("id", "") == id:
		_mode = mode
		_single_target = 1.0
		_battle_target = 0.0
		return
	_fade_out_single(XFADE)
	_battle_target = 0.0
	_mode = mode
	var s := _stream(id, true)
	if s == null:
		return
	_single = _player()
	_single.stream = s
	_single.set_meta("id", id)
	_single_db = _gain(id)
	_single_gain = 0.0
	_single_target = 1.0
	_single.play()


func _fade_out_single(dur: float) -> void:
	if _single != null:
		_old.append({"p": _single, "from": _single.volume_db, "t": 0.0, "dur": dur})
		_single = null


# ---------- battle ----------

func play_battle(player_fac := "", enemy_fac := "", boss := false) -> void:
	_stop_sting()
	_fade_out_single(FADE_IN)
	_mode = "battle"
	intensity = 0.0
	_ival = 0.0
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
	# Issue 2485: a boss fight plays the "boss" pair when one is wired; until then it keeps the legacy boss theme.
	var pair: Array = _stem_pairs.get("boss" if boss else fac, [])
	if pair.size() == 2 and _stream(pair[0], true) != null and _stream(pair[1], true) != null:
		calm_id = pair[0]
		hot_id = pair[1]
		_stem_pair = true
	_boss = boss
	# A matched pair is the whole score. Keep the legacy bed for the preview, boss and missing-pair fallback.
	var bed_id := "" if _stem_pair else _pick(fl.get("bed"))
	_bed_db = float(fl.get("bed_db", -14.0))
	_start(_calm, calm_id)
	_start(_hot, hot_id)
	_start(_bed, bed_id)
	_calm_db = _gain(calm_id)
	_hot_db = _gain(hot_id)
	_bed_db += _gain(bed_id)
	_battle_gain = 0.0
	_battle_target = 1.0


func _flavour(fac: String) -> Dictionary:
	if fac == "":
		return {}
	var all: Dictionary = man.get("factions", {})
	var f = all.get(FactionIds.stem(fac), {})
	return f if f is Dictionary else {}


func _start(p: AudioStreamPlayer, id: String) -> void:
	p.stop()
	p.stream = _stream(id, true)
	p.volume_db = -80.0
	if p.stream != null:
		p.play()


func set_intensity(x: float) -> void:
	intensity = clampf(x, 0.0, 1.0)


func accent(kind: String) -> void:
	if _mode == "battle" and ACCENTS.has(kind):
		_accents[kind] = float(ACCENTS[kind][1])
		if _ending:
			intensity = maxf(intensity, float(ACCENTS[kind][0]))


func _intensity_target() -> float:
	var target := intensity
	for kind in _accents:
		target = maxf(target, float(ACCENTS[kind][0]))
	return target


func hold_intensity() -> void:
	# The result can be known before the last shot or explosion has finished.
	_ending = true
	intensity = maxf(_ival, _intensity_target())


# One call per activation or round with whatever the battle knows; returns the intensity it set.
# d keys (all optional): mine, enemy (ships alive), mine0, enemy0 (ships at start), hull (your fleet hull left, 0..1),
# flagship (your flagship hull left, 0..1), shots (hits this round), close (enemy ships within 3 hexes of yours), boss (bool),
# urgency (0..1, objective_urgency below: a relay one tick from changing hands, a transport one move from escape)
func feed(d: Dictionary) -> float:
	if _ending:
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
	_fade_out_single(1.2)
	_mode = "sting"
	if not on or vol <= 0.001:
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


func _stop_sting() -> void:
	_carry_sting = false
	_sting.stop()
	_sting.stream = null
	if _sting.has_meta("kind"):
		_sting.remove_meta("kind")


func stop(dur := 2.0) -> void:
	_stop_sting()
	_fade_out_single(dur)
	_battle_target = 0.0
	_mode = ""


# Issue 1457: quit_clean calls this before the tree quits. A player still playing at exit keeps its
# AudioStreamPlayback, so the title track was reported as a resource in use at exit.
func release() -> void:
	set_process(false)
	# every player child, including faded ones already queued for freeing
	for p in get_children():
		if p is AudioStreamPlayer:
			p.stop()
			p.stream = null
	_old.clear()
	_streams.clear()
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
	_battle_gain = _approach(_battle_gain, _battle_target, dt / FADE_IN)
	var hot := smoothstep(LO, HI, _ival)
	# Paired mixes carry the same music. At full intensity, only the full mix should be audible.
	var calm := 1.0 - hot if _stem_pair else 1.0 - 0.85 * hot
	_calm.volume_db = _db(calm * _battle_gain) + _calm_db
	_hot.volume_db = _db(hot * _battle_gain) + _hot_db
	_bed.volume_db = _db(_battle_gain * (1.0 - 0.4 * hot)) + _bed_db
	if _battle_gain <= 0.0 and _battle_target <= 0.0:
		for p in [_calm, _hot, _bed]:
			if p.playing:
				p.stop()
	_single_gain = _approach(_single_gain, _single_target, dt / XFADE)
	if _single != null:
		_single.volume_db = _db(_single_gain) + _single_db
	for i in range(_old.size() - 1, -1, -1):
		var o: Dictionary = _old[i]
		o["t"] = float(o["t"]) + dt
		var f := 1.0 - clampf(float(o["t"]) / float(o["dur"]), 0.0, 1.0)
		var p: AudioStreamPlayer = o["p"]
		p.volume_db = float(o["from"]) + _db(f)
		if f <= 0.0:
			p.queue_free()
			_old.remove_at(i)


static func _approach(v: float, target: float, step: float) -> float:
	return minf(v + step, target) if v < target else maxf(v - step, target)


static func _db(g: float) -> float:
	return linear_to_db(maxf(g, 1e-4)) if g > 1e-4 else -80.0


# for tests and the settings screen
func state() -> Dictionary:
	return {"mode": _mode, "intensity": intensity, "smoothed": _ival, "calm_db": _calm.volume_db, "hot_db": _hot.volume_db,
		"bed_db": _bed.volume_db, "single": _single.get_meta("id", "") if _single != null else "", "tracks": (man.get("tracks", {}) as Dictionary).size()}
