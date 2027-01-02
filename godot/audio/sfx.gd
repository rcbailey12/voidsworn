extends Node
signal cue_started(name: String, options: Dictionary)
signal battle_accent(kind: String)
const GSRes := preload("res://ui/theme/glass_shell.gd")   # issue 1518: _imported_ok from the light kit, not the battle HUD
const Weight := preload("res://fx/weapon_weight.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: cues.json and ENGINE_RATES keep the old faction ids (stems)
# The game plays the recordings in clips/ through cues.json. The code-synthesized takes (audio/synth/ and its
# render_synth.js) are retired (RULEBOOK 8.5a, issue 4084): nothing here reads a cue's legacy "synth" list, and the
# guard checks (gate3_check, wave_hi_mix_check, audio_check) keep those lists empty.
# Panning comes from the ship's place on screen (3D players heard from the camera).

const BUSES := {"weapons": 1.0, "impacts": 1.0, "explosions": 1.0, "ui": 1.0, "ambient": 0.25, "engines": 0.8}
# Issue 3118 + Issue 5048 (Round 4): calibrated battle effects offset against music. At default vol=0.8 (sfx -3.10 dB)
# and Effects 1.0, EFFECTS_LIFT_DB = -2.5 dB puts net battle_sfx/death at -5.60 dB (sfxGain 0.5247, 0.35 dB below the
# main -5.25 dB weapon_loudness.js baseline so all dry cues stay <= -1.0 dBTP and <= 3.0 dB target error). Paired with
# Music.MUSIC_LIFT_DB = +0.9 dB (-5.40 LU vs Block 1B's 10.7 LU), this targets ~5.3 LU Effects-over-Music (3 to 6 LU).
const EFFECTS_LIFT_DB := -2.5
const LEVEL_FLOOR_DB := -200.0   # issue 4641: the mixer never writes a true zero, so it can tell a bus somebody else silenced
const DIST_REF := 190.0         # camera distance at which a positional sound is at full 1.0 level (issue 5048)
const DIST_CLOSE := 30.0        # close-zoom distance where tactile lift reaches DIST_CLOSE_MAX
const DIST_CLOSE_MAX := 1.32    # +2.4 dB close-up / kill-cut presence lift over DIST_REF (+2.1 dB over cam170)
const DIST_FLOOR := 0.45        # clean attenuation floor only at extreme far edges
const MAX_DB_3D := 12.0         # issue 5048: lift Godot's silent +3.0 dB AudioStreamPlayer3D ceiling
const PANNING_STRENGTH_3D := 1.0    # paired with project.godot general/3d_panning_strength=1.0 (issue 5390: avoids 1.15 fold-back)
const FOCUS_RADIUS := 15.0      # world units (a hex is 10): a voice this close to the selected ship is kept when voices run out
const FOCUS_WEIGHT := 4.0
const SUSTAIN_MIN := 1.0        # seconds: a positional voice at least this long follows the camera while it plays
const FOLLOW_STEP := 0.1        # seconds between distance updates of a sustained voice
const FOLLOW_RATE := 0.3        # most a sustained voice's distance factor moves per second (a full swing takes 2 s)
const IMPACT_VOLLEY_WINDOW := 0.45   # seconds: rapid same-target salvo hits stay synced to visual contact
const IMPACT_VOLLEY_RADIUS := 12.0   # world units: stays strictly under one hex (17.33) so adjacent ships never cross-thin
# Issue 3549 (#013) + Issue 5048 + RULEBOOK 8.2: weapons, impacts, engines, ambient and ui stay dry (0% inline reverb).
const SENDS := {"explosions": 0.16}
const ENGINE_RATES := {"voidsworn": 0.90, "corsair": 0.96, "ithar": 1.12, "deathless": 0.83, "chorus": 0.93, "hegemony": 1.05}
const TAKE_REPRISE_RATES := [1.0, 0.96, 1.035, 0.91]
# P5-07 comparator knob (1.0 = stock default; listening trials test 0.30, 0.25, 0.20 on named surviving holds only).
var shield_strain_var_scale: float = 1.0
const BATTLE_HPF_HZ := 24.0
const DEATH_HPF_HZ := 22.0
const EXPLOSION_CUES := ["boom_s", "boom_m", "boom_l", "bass_drop"]
# Issue 4153: the buses slide to a dip and back instead of jumping. The attack is short enough to sit under the hit that
# asked for it; the release is long enough that the music is never heard to snap back.
const MIX_ATTACK := 0.04
const MIX_RELEASE := 0.25
const ENGINE_ATTACK_S := 0.25
const ENGINE_RELEASE_S := 0.35
const STEAL_FADE_S := 0.06
const DEATH_BED_STEAL_FADE_S := 0.35
# Issue 5390 (Wave A Audio Polish 4B-4): stacked heavy/capital/boss death headroom limiting.
# Single deaths and non-heavy frigate/destroyer/station sub-blasts stay at 1.0x (0.0 dB).
# Only concurrent distinct heavy deaths (boom_l/bass_drop on the death bus, or heavy cues
# tagged with death_stack by DeathAudio) within DEATH_STACK_WINDOW_S trigger per-voice scaling
# and dynamic death-bus headroom trim so Master stays clear of hard-limiting.
const DEATH_STACK_WINDOW_S := 1.4
const DEATH_STACK_CUES := ["boom_l", "bass_drop", "boom_s", "death_tail", "wreck"]
const DEATH_STACK_HEAVY := ["boom_l", "bass_drop"]
const DEATH_STACK_BOSS_CUES := ["evt_boss_arrival", "ui_boss"]
const DEATH_STACK_FLOOR := 0.40
const DEATH_HEADROOM_STEP_DB := -2.0
const DEATH_HEADROOM_MAX_DB := -3.5
const DEATH_HEADROOM_HOLD_S := 0.65
const DEATH_HEADROOM_RELEASE_S := 0.35
# Issue 5390: deterministic local audio RNG + golden-ratio phase stagger for engine and terrain loops.
const LOOP_RNG_SEED := 5390484
const LOOP_PHASE_STEP := 0.61803398875
const LOOP_PHASE_JITTER := 0.04
const LOOP_OFFSET_MIN_LEN_S := 0.1
const LOOP_OFFSET_END_MARGIN_S := 0.05
# Issue 4641 (B16A): a ship's own damage cues (dmg_*) asked for below this gain are the light ones: a penetrating hit's small
# vent, a dead generator's sputter. The failure itself is asked for at full gain.
const LIGHT_DAMAGE_GAIN := 0.5
# Issue 4153: cues that clear room for themselves, as [music dB, battle effects dB, hold seconds], scaled by the cue's gain.
# Every way a ship can die starts one of the first five, so every death dips the score, deeper for a heavier one, at the
# moment its own sound starts. Only the two warnings also lean on the battle effects: a small death never hides gunfire.
# Issue 4747: a shield break and a ram make room too (RULEBOOK 8.2), beside the small and the medium blast.
const CUE_DUCKS := {
	"pop": [-3.0, 0.0, 0.2], "hulk_vent": [-4.0, 0.0, 0.5], "boom_s": [-4.5, 0.0, 0.35], "boom_m": [-6.0, 0.0, 0.5],
	"boom_l": [-8.0, 0.0, 0.9], "shield_break": [-4.0, 0.0, 0.35], "evt_ram_impact": [-6.0, 0.0, 0.5],
	"evt_hull_alarm": [-8.0, -4.0, 1.0], "evt_boss_arrival": [-10.0, -4.0, 1.8], "ui_boss": [-10.0, 0.0, 2.6],
}

var cues := {}
var clips := {}            # clip key -> [AudioStream]
# Issue 4084: the synth takes are retired, so this is one shared, read-only empty table. It stays only because two guard
# checks (wave_hi_mix_check, battle_sfx_cache_check) read it to prove no synth take can load; drop it with those reads.
const NO_SYNTH := {}
var synth: Dictionary = NO_SYNTH
var last := {}             # cue -> time of last start
var active: Array = []     # [{name, players, end, pri}]
var by_cue := {}
var salvo := {}
var tail_t := -9.0
var rr := {}
var vol := 0.8
var on := true
# Issue 2034 (AAA item 8): two more volume channels under the master Volume. Effects scales every battle sound bus
# (weapons, impacts, explosions, ambient, deaths, engines); Tactical cues scales the ui bus (turn chimes, confirms, alerts, stings).
# 1.0 is the mix as it was before the sliders existed.
var effects_vol := 1.0
var tactical_vol := 1.0
var max_voices := 64
var _amb: AudioStreamPlayer
var _terrain_beds := {}
var _late_beds := {}   # one opening request per bed while its clip is still being prefetched
var cam: Camera3D
var focus_fn := Callable()     # issue 2034: returns the selected ship's world position (Vector3) or null; the battle sets it
var _follow_t := 0.0
var _was_dipping := false   # R10B Audit 1: per-bank falling-edge latch for UI-only release settle
var _pending_generation := 0
var _cancelled_tags := {}
var _loop_copies := {}   # issue 1237: source clip -> its looping copy
var _loop_rng: RandomNumberGenerator = null   # issue 5390: local audio-only RNG, isolated from rules/global RNG
var _loop_phase := {}   # loop key -> [base_phase, count] for collision-free phase stagger
var _death_headroom_db := 0.0
var _death_headroom_until := 0.0
var _beat := false
var _ambient_duck_until := 0.0
var _ambient_duck := 0.0
# Issue 771: the mix ducks under a core flash and can hold a beat of near-silence after a capital death.
# legacy = the old dry/unducked behavior, used only by the listening-page bake to render the before pass.
var legacy := false
# Issue 1217: main.gd's front-end sound node loads only the cues whose names start with this ("ui_"), and only their
# clips, so the title and setup screens get their sounds without loading the battle's.
var only := ""
# Issue 1434 (W4): the title's decorative battle sets this before the node enters the tree. A silent node loads no cues
# or clips, never creates or writes an AudioServer bus (the shared sfx bus belongs to the title's UI sound and
# the real battle), and plays nothing. Before this the showcase loaded the whole bank (about 435 ms) and pushed the
# shared bus from -21.42 to -5.25 dB at a 0.25 volume setting for a frame.
var silent := false
static var _catalogs := {}    # not GPU: cue data and AudioStreams, shared without playback state (issue 1995)
static var _cue_data: Dictionary    # not GPU: parsed cue table
static var _clip_index: Dictionary    # not GPU: clip names and paths
static var _streams := {}    # not GPU: path -> AudioStream (or null for a missing asset)
var _base_sfx_db := 0.0
# Issue 4153: the dips, their slides and the clock are shared by every sound node, like the buses they act on. The menu's
# node can start a dip (the boss chord on the jump) and the battle's node then carries it on instead of cutting it short.
static var _duck_db := 0.0
static var _duck_until := 0.0
static var _music_db := 0.0
static var _music_until := 0.0
static var _quiet_db := 0.0
static var _quiet_until := 0.0
static var _ramps := {}         # not GPU: "battle", "music", "quiet" -> [from dB, to dB, start, seconds]
# Issue 4212: every dip asked for, by channel, with its own end: "duck", "music", "quiet" -> [[dB, until, bus], ...]. The level
# is the deepest one still running, so a quiet hit that lands inside a loud dip no longer holds the loud depth for its own,
# longer time. Issue 4641: the bus is the one the dip makes room for; a dip whose bus is muted is dropped.
static var _dips := {}          # not GPU: plain numbers and bus names
const DIP_KEEP := 16            # dips one channel remembers at most (the shallowest ending soonest goes first)
static var _clock_lost := 0.0   # seconds the tree has spent paused
static var _clock_held := -1.0  # wall time the current pause began, -1 while running
static var _tree_pause_held := false   # issue 4988: tree pause owns the hold, distinct from manual _hold_clock()
static var _focus_muted := false
static var _setting_muted := {}   # not GPU: the buses a volume setting muted, so it opens only those again (issue 4641)
# Cues changed in issue 771, so the bake's legacy pass can render the old (main) sound:
# the late tail layers and the small death pitch variation are left out.
const PASS_BY_CUE := {
	"g": 0.17, "pri": 0, "max": 2, "gap": 0.12, "defer": 0.0, "bus": "weapons",
	"salvo": null, "duck": 0.0, "spj": 0.08,
	# Issue 1752 Gate 2: the mastered pass-by (evt_pass_by_slug), level-matched to the old whoosh
	"layers": [{"s": "evt_pass_by_slug", "d": 0.0, "g": 1.322, "r": 1.0, "pj": null}],
}
const ACID_SIZZLE := {
	"g": 0.14, "pri": 0, "max": 2, "gap": 0.45, "defer": 0.0, "bus": "impacts",
	"salvo": null, "duck": 0.0, "spj": 0.08,
	# Issue 3147 run 6: Ryan's pick (acid blend C, Dec 8 2026), level-matched to the old lasSear layer.
	"layers": [{"s": "acid_sizzle_j1", "d": 0.0, "g": 0.625, "r": 1.0, "pj": 0.08}],
}
const SHIELD_SPUTTER := {
	"g": 0.21, "pri": 1, "max": 2, "gap": 0.12, "defer": 0.0, "bus": "impacts",
	"salvo": null, "duck": 0.0, "spj": 0.07,
	# Issue 3147 run 4: Ryan's pick (shield_sputter r4 t2), level-matched to the old arc and patterShield pair.
	"layers": [{"s": "shield_sputter_j1", "d": 0.0, "g": 0.688, "r": 1.0, "pj": 0.05}],
}
const LEGACY_TAIL_CUES := ["hit_heavy", "shield_break"]
const LEGACY_PITCH_CUES := ["death_powerdown", "death_vent", "death_crack", "death_run", "chunk_cool", "hulk_vent"]


func _notification(what: int) -> void:
	match what:
		# Ask the tree: switching one node off (a parked stage) sends PAUSED too, and must not stop everyone's clock.
		NOTIFICATION_ENTER_TREE, NOTIFICATION_PAUSED, NOTIFICATION_UNPAUSED:
			_sync_tree_pause(get_tree().paused)
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			if not silent:
				_focus_mute(true)
		NOTIFICATION_APPLICATION_FOCUS_IN:
			if not silent:
				_focus_mute(false)


# Issue 4153: alt-tab silences the whole game (the score too) on Master, so no volume setting is touched and coming back
# restores the mix as it stands. A run that records its own sound keeps it, and a Master somebody else muted stays theirs.
static func _focus_mute(away: bool) -> void:
	if not away:
		if _focus_muted:
			AudioServer.set_bus_mute(0, false)
		_focus_muted = false
		return
	if AudioServer.is_bus_mute(0) or OS.has_feature("movie"):
		return
	for i in AudioServer.get_bus_effect_count(0):
		var fx := AudioServer.get_bus_effect(0, i)
		if fx is AudioEffectRecord or fx is AudioEffectCapture:
			return
	_focus_muted = true
	AudioServer.set_bus_mute(0, true)


func _ready() -> void:
	if silent:
		set_process(false)
		return
	# Issue 4988: the front-end UI sound bank keeps processing while the tree is paused; combat SFX stays pausable (issue 4153).
	if only == "ui_" and process_mode == Node.PROCESS_MODE_INHERIT:
		process_mode = Node.PROCESS_MODE_ALWAYS
	_buses()
	if only.is_empty():
		add_to_group("battle_mixers")
	# issue 1995: the cue table and the streams load once per run and are shared (read-only) by every sound node with the
	# same prefix. Issue 1518: a clip still being read on a worker is never waited for; it joins this node's own copy of
	# its set once read (_collect_late), and a catalog with late takes is not shared.
	var catalog: Array = _catalogs.get(only, [])
	if catalog.is_empty():
		var late: Array = []
		catalog = _load_catalog(only, late)
		if late.is_empty():
			for part in catalog:
				part.make_read_only()
			_catalogs[only] = catalog
		else:
			_late = late
	cues = catalog[0]
	clips = catalog[1]
	set_volume(vol)


static func _load_catalog(prefix: String, late: Array) -> Array:
	var t0 := Time.get_ticks_msec()
	_read_data()
	var catalog_cues := _cue_data.duplicate()
	var catalog_clips := {}
	var want := {}
	if prefix != "":
		for k in _cue_data:
			if not str(k).begins_with(prefix):
				catalog_cues.erase(k)
				continue
			for L in _cue_data[k]["layers"]:
				if L.has("s"):
					want[L["s"]] = true
			for variant in _cue_data[k].get("variants", {}).values():
				for layer in variant.get("layers", []):
					if layer.has("s"):
						want[layer["s"]] = true
			if WeaponMix.group(k) != "":
				for body_set in WeaponMix.body_sets(k, ""):
					want[body_set] = true
	for k in _clip_index:
		if prefix != "" and not want.has(k):
			continue
		var a := _load_takes("res://audio/clips/", _clip_index[k], "clips", k, late)
		if not a.is_empty():
			catalog_clips[k] = a
	print("[sfx] %d cues, %d clip sets, loaded in %d ms" % [catalog_cues.size(), catalog_clips.size(), Time.get_ticks_msec() - t0])
	return [catalog_cues, catalog_clips]


# issue 2161 (Artoo on PR 2010): cues.json and clips/index.json are parsed once, by whichever of prefetch() and
# _load_catalog() comes first; the other reuses the result
static var _json_reads := 0   # not GPU: how many catalog files were parsed (the check reads it)


static func _read_data() -> void:
	if not _cue_data.is_empty():
		return
	_cue_data = _read_catalog_json("res://audio/cues.json")
	_cue_data["shot_pass_by"] = PASS_BY_CUE
	_cue_data["acid_sizzle"] = ACID_SIZZLE
	_cue_data["shield_sputter"] = SHIELD_SPUTTER
	_clip_index = _read_catalog_json("res://audio/clips/index.json")


static func _read_catalog_json(path: String) -> Dictionary:
	_json_reads += 1
	var data = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}
	return data if data is Dictionary else {}


# a take still being read on a worker goes on `late` as [path, into, key] instead of being waited for
static func _load_takes(folder: String, files: Array, into: String, key: String, late: Array) -> Array:
	var takes: Array = []
	for file in files:
		var p: String = folder + file
		if _pending.has(p) and _clip_reading(p):
			late.append([p, into, key])
			continue
		var stream := _load(p)
		if stream != null:
			takes.append(stream)
	return takes


# issue 1518 (LOAD25 cold: a close during the battle's first frame waited on its 0.3 s of clip loads): the game starts
# reading the battle's clips on worker threads when it starts (main.gd), and a battle's sound only collects them.
# Paths only (path -> true); the streams stay in the ResourceLoader.
static var _pending := {}   # not GPU: paths only (path -> true), the streams stay in the ResourceLoader
static var _prefetch_calls := 0   # startup_close_check counts requests even after their clips are collected
static var hold_clip_read := ""   # prefetch_wait_check only: one imported clip counts as still reading


static func _clip_reading(p: String) -> bool:
	return p == hold_clip_read or ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS


static func prefetch() -> void:
	_prefetch_calls += 1
	var paths: Array = []
	_read_data()
	for k in _clip_index:
		for f in _clip_index[k]:
			paths.append("res://audio/clips/" + str(f))
	for p in paths:
		if _pending.has(p) or ResourceLoader.has_cached(p) or not GSRes._imported_ok(p):
			continue
		if ResourceLoader.load_threaded_request(p) == OK:
			_pending[p] = true


# true once every prefetched clip is read
static func prefetch_ready() -> bool:
	for p in _pending:
		if _clip_reading(p):
			return false
	return true


# Artoo on PR 1445: a clip still being read on a worker when this sound starts is never waited for. It joins its set
# once the read is done (_process looks each frame); until then that set plays the takes it has, or stays quiet.
var _late: Array = []   # [path, "clips", key]: every late take joins a clip set (issue 4084 retired the synth sets)


func _collect_late() -> void:
	var keep: Array = []
	for e in _late:
		var p: String = e[0]
		if _clip_reading(p):
			keep.append(e)
			continue
		var s := _load(p)   # read by now: collected at once
		if s == null:
			continue
		if not clips.has(e[2]):
			clips[e[2]] = []
		(clips[e[2]] as Array).append(s)
	var changed := keep.size() != _late.size()
	_late = keep
	if changed and not _late_beds.is_empty():
		# Battle requests these loops just once. Retry on read completion, never after stop_all.
		var requests := _late_beds
		_late_beds = {}
		for request in requests.values():
			if request.generation == _pending_generation:
				request.start.call()


# the game is closing: whatever finished is collected, the rest is left to the loader (main.gd quit_clean)
static func drop_pending() -> void:
	for p in _pending.keys():
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_LOADED:
			ResourceLoader.load_threaded_get(p)
	_pending.clear()


static func _load(p: String) -> AudioStream:
	if not _streams.has(p):
		_streams[p] = _read_stream(p)
	return _streams[p]


static func _read_stream(p: String) -> AudioStream:
	if _pending.has(p):
		_pending.erase(p)
		var got = ResourceLoader.load_threaded_get(p)   # waits only for what the worker has not read yet
		if got is AudioStream:
			return got
	# the imported stream when the project has been imported or exported, else the raw Ogg file
	if GSRes._imported_ok(p):
		var r = load(p)
		if r is AudioStream:
			return r
	if not FileAccess.file_exists(p):
		return null
	return AudioStreamOggVorbis.load_from_file(p)


func _buses() -> void:
	if AudioServer.get_bus_index("weapons") >= 0:
		return
	# Only the fast safety limiter sees the combined mix. Battle compression
	# must not turn the score down every time a gun fires.
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -1.0
	AudioServer.add_bus_effect(0, lim)
	# SFX volume must not change or mute the music on Master.
	AudioServer.add_bus(1)
	AudioServer.set_bus_name(1, "music_duck")
	AudioServer.set_bus_send(1, "Master")
	for k in ["sfx", "battle_sfx", "death"]:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, k)
		AudioServer.set_bus_send(i, "sfx" if k in ["battle_sfx", "death"] else "Master")
	var battle := AudioServer.get_bus_index("battle_sfx")
	var hpf := AudioEffectHighPassFilter.new()
	hpf.cutoff_hz = BATTLE_HPF_HZ
	AudioServer.add_bus_effect(battle, hpf)
	var comp := AudioEffectCompressor.new()
	comp.threshold = -10.0
	comp.ratio = 2.2
	comp.attack_us = 25000.0
	comp.release_ms = 90.0
	AudioServer.add_bus_effect(battle, comp)
	var death := AudioServer.get_bus_index("death")
	var death_hpf := AudioEffectHighPassFilter.new()
	death_hpf.cutoff_hz = DEATH_HPF_HZ
	AudioServer.add_bus_effect(death, death_hpf)
	var death_comp := AudioEffectCompressor.new()
	death_comp.threshold = -4.0
	death_comp.ratio = 2.0
	death_comp.attack_us = 15000.0
	death_comp.release_ms = 120.0
	AudioServer.add_bus_effect(death, death_comp)
	var music := AudioServer.get_bus_index("music")
	if music >= 0:
		AudioServer.set_bus_send(music, "music_duck")
	for k in BUSES:
		var i := AudioServer.bus_count
		AudioServer.add_bus(i)
		AudioServer.set_bus_name(i, k)
		AudioServer.set_bus_send(i, "sfx" if k == "ui" else "battle_sfx")
		AudioServer.set_bus_volume_db(i, linear_to_db(BUSES[k]))
		if SENDS.has(k):
			# Issue 5048: cavernous space hull-tail reverb on explosions only; ui stays dry.
			var rv := AudioEffectReverb.new()
			rv.room_size = 0.65
			rv.damping = 0.82
			rv.wet = float(SENDS[k])
			rv.dry = 1.0
			rv.predelay_msec = 18.0
			AudioServer.add_bus_effect(i, rv)


func set_volume(v: float) -> void:
	if not is_finite(v):
		return
	vol = clampf(v, 0.0, 1.0)
	if silent:
		return
	var g := pow(vol, 1.6) if on else 0.0
	_base_sfx_db = linear_to_db(maxf(g, 1e-5))
	_apply_mix()


func set_on(v: bool) -> void:
	on = v
	set_volume(vol)


# Issue 2034: the same curve as the master Volume, so the slider feels alike; 1.0 leaves the mix as it was.
static func channel_gain(v: float) -> float:
	return pow(clampf(v, 0.0, 1.0), 1.6)


func set_effects_volume(v: float) -> void:
	if not is_finite(v):
		return
	effects_vol = clampf(v, 0.0, 1.0)
	_apply_mix()


func set_tactical_volume(v: float) -> void:
	if not is_finite(v):
		return
	tactical_vol = clampf(v, 0.0, 1.0)
	_apply_mix()


# Issue 771 + Issue 4281. The beat, the core-flash duck and the near-silence hold are layers on the same buses,
# so the lowest one wins. Only death voices stay out of the beat and the core duck. The near-silence rides
# battle_sfx, death and music_duck (never sfx), so tactical UI clicks stay audible during capital deaths.
# All values are dB; zero means no duck.
func _apply_mix() -> void:
	if silent:
		return
	# A menu can apply settings on its own. During battle the full bank applies
	# those settings together with its current dips, regardless of tree order.
	if not only.is_empty() and is_inside_tree():
		for mixer in get_tree().get_nodes_in_group("battle_mixers"):
			if not _parked(mixer):
				return
	# Issue 4641: the mutes go first, so a dip for a sound that was just muted lets go in this same pass.
	for row in [["battle_sfx", effects_vol], ["death", effects_vol], ["ui", tactical_vol], ["sfx", vol if on else 0.0]]:
		_mute_by_setting(row[0], float(row[1]) <= 0.001)
	var now := _now()
	if now >= _duck_until:
		_duck_db = 0.0
	elif _dips.has("duck"):
		_duck_db = _dip_level("duck", now, _duck_db)   # issue 4212: a loud dip that has ended hands back to the quieter one
	if now >= _music_until:
		_music_db = 0.0
	elif _dips.has("music"):
		_music_db = _dip_level("music", now, _music_db)
	if now >= _quiet_until:
		_quiet_db = 0.0
	elif _dips.has("quiet"):
		_quiet_db = _dip_level("quiet", now, _quiet_db)
	var dip := minf(-6.0 if _beat and _bus_audible("death") else 0.0, _duck_db)
	var mix := _slide("battle", minf(dip, _quiet_db), now)
	var music_db := _slide("music", minf(minf(dip, _music_db), _quiet_db), now)
	var quiet_db := _slide("quiet", _quiet_db, now)
	var eg := channel_gain(effects_vol)
	var effects_db := linear_to_db(maxf(eg, 1e-5)) + EFFECTS_LIFT_DB
	# Issue 2034: the Effects volume rides battle_sfx (the weapons, impacts, explosions and ambient buses sit under it).
	_set_level("battle_sfx", mix + effects_db)
	# The near-silence hold must take the music too; the music bus is not under sfx.
	_set_level("music_duck", music_db)
	# The death bus bypasses battle_sfx and takes Effects, near-silence and stacked-death headroom directly.
	_set_level("death", effects_db + quiet_db + _death_headroom_now(now))
	# Tactical cues: the ui bus keeps its own base level (BUSES) under the slider
	_set_level("ui", linear_to_db(maxf(float(BUSES["ui"]) * channel_gain(tactical_vol), 1e-5)))
	_set_level("sfx", _base_sfx_db)
	if not only.is_empty():
		_was_dipping = _dipping(now)


# Issue 4641: the mix is written every frame, but a bus that somebody else silenced (a capture tool, a check) stays silent
# until they open it again, the same rule _focus_mute keeps for Master. Undoing it here brought the dips back under it.
# A mute is ours only when the bus was open before the setting closed it.
static func _mute_by_setting(bus: String, muted: bool) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		return
	if not muted:
		if _setting_muted.erase(bus):
			AudioServer.set_bus_mute(i, false)
	elif not AudioServer.is_bus_mute(i):
		_setting_muted[bus] = true
		AudioServer.set_bus_mute(i, true)


# The other half of the rule: every level written here has a floor above zero, so a bus at a true zero is somebody else's.
static func _set_level(bus: String, db: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i >= 0 and AudioServer.get_bus_volume_linear(i) > 0.0:
		AudioServer.set_bus_volume_db(i, maxf(db, LEVEL_FLOOR_DB))


# A parked stage (its process mode disabled) has given up the mix. A paused one has not: can_process() is false for both,
# so asking that let a settings change during an F9 note wipe the battle's dips.
static func _parked(n: Node) -> bool:
	while n != null and n.process_mode == Node.PROCESS_MODE_INHERIT:
		n = n.get_parent()
	return n != null and n.process_mode == Node.PROCESS_MODE_DISABLED


# The level of one dip now, on its way to `target`. A new target starts from wherever the last slide had got to.
static func _slide(key: String, target: float, now: float) -> float:
	var r: Array = _ramps.get(key, [0.0, 0.0, 0.0, 0.0])
	var level := float(r[1])
	if now < float(r[2]) + float(r[3]):
		level = lerpf(float(r[0]), float(r[1]), clampf((now - float(r[2])) / float(r[3]), 0.0, 1.0))
	if not is_equal_approx(target, float(r[1])):
		_ramps[key] = [level, target, now, MIX_ATTACK if target < level else MIX_RELEASE]
	return level


static func _dipping(now: float) -> bool:
	if now < maxf(_duck_until, maxf(_music_until, _quiet_until)):
		return true
	return _ramps.values().any(func(r: Array) -> bool: return float(r[1]) != 0.0 or now < float(r[2]) + float(r[3]) + 0.1)


# Issue 4641 (A10, B14A): whether a voice on this bus reaches the player: neither it nor a bus it feeds, Master included, is
# muted or at zero gain. Alt-tab's own mute on Master does not count: those dips must still be there on the way back.
# Only a true zero is silence. battle_sfx and death carry the dips, so a floor such as -80 dB would let a dip at a low Effects
# setting silence its own bus and cancel itself.
static func _bus_audible(bus: String) -> bool:
	var i := AudioServer.get_bus_index(bus)
	while i >= 0:
		if AudioServer.get_bus_volume_linear(i) <= 0.0 or (AudioServer.is_bus_mute(i) and not (i == 0 and _focus_muted)):
			return false
		if i == 0:
			return true
		var send := AudioServer.get_bus_index(AudioServer.get_bus_send(i))
		i = send if send >= 0 and send < i else 0   # like the engine, which plays a missing or later send into Master
	return false   # no such bus


func _cue_duck(cue: String, gain: float, bus: String) -> void:
	if not CUE_DUCKS.has(cue):
		return
	var d: Array = CUE_DUCKS[cue]
	var k := clampf(gain, 0.0, 1.0)
	music_duck(float(d[0]) * k, float(d[2]), bus)
	mix_duck(float(d[1]) * k, float(d[2]), bus)


# Issue 4153: the score alone steps back; mix_duck takes the battle effects with it.
# `bus` is where the sound that needs the room plays. The direct callers are all deaths (death_audio.gd, a falling station).
func music_duck(db: float, seconds: float, bus := "death") -> void:
	if silent or legacy or db >= 0.0 or not _bus_audible(bus):
		return
	var now := _now()
	_push_dip("music", db, now + seconds, now, bus)
	_music_db = _dip_level("music", now, db)
	_music_until = _dip_until("music", now + seconds)
	_apply_mix()


func mix_duck(db: float, seconds: float, bus := "death") -> void:
	if silent or legacy or db >= 0.0 or not _bus_audible(bus):
		return
	var now := _now()
	_push_dip("duck", db, now + seconds, now, bus)
	_duck_db = _dip_level("duck", now, db)
	_duck_until = _dip_until("duck", now + seconds)
	_apply_mix()


func quiet(db: float, seconds: float) -> void:
	if silent or legacy or db >= 0.0 or not _bus_audible("death"):
		return
	var now := _now()
	_push_dip("quiet", db, now + seconds, now, "death")
	_quiet_db = _dip_level("quiet", now, db)
	_quiet_until = _dip_until("quiet", now + seconds)
	_apply_mix()


# Issue 4212: one dip joins its channel's list; the ones that have run out leave it.
static func _push_dip(key: String, db: float, until: float, now: float, bus: String) -> void:
	var list: Array = (_dips.get(key, []) as Array).filter(func(d: Array) -> bool: return float(d[1]) > now)
	list.append([db, until, bus])
	if list.size() > DIP_KEEP:
		list.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]) or (float(a[0]) == float(b[0]) and float(a[1]) > float(b[1])))
		list.resize(DIP_KEEP)
	_dips[key] = list


# The deepest dip on this channel still running now, or `fallback` when no list has been kept (a level set straight on).
static func _dip_level(key: String, now: float, fallback: float) -> float:
	if not _dips.has(key):
		return fallback
	var level := 0.0
	var kept := []
	for d: Array in _dips[key]:
		if float(d[1]) > now and _bus_audible(str(d[2])):
			kept.append(d)
			level = minf(level, float(d[0]))
	_dips[key] = kept
	return level


static func _dip_until(key: String, fallback: float) -> float:
	var until := fallback
	for d: Array in _dips.get(key, []):
		until = maxf(until, float(d[1]))
	return until


func _pick(arr: Array, key: String):
	if arr.size() < 2:
		return arr[0]
	return arr[_roll(arr.size(), key)]


func _roll(count: int, key: String) -> int:
	var ix := randi() % count
	if rr.get(key, -1) == ix:
		ix = (ix + 1) % count
	rr[key] = ix
	return ix


# Use filenames rather than the order of loaded streams: a prefetched take can arrive late.
func _take_layer(files: Array, folder: String, take: int, layer: Dictionary) -> bool:
	if files.is_empty():
		return false
	var path := folder + str(files[take % files.size()])
	var st: AudioStream = _streams.get(path)
	if st == null:
		return false
	layer["st"] = st
	@warning_ignore("integer_division")
	var reprise := (take / files.size()) % TAKE_REPRISE_RATES.size()
	layer["r"] *= TAKE_REPRISE_RATES[reprise]
	return true


func _layers(name: String, cue: Dictionary, variant := "", take := -1) -> Array:
	var vd: Dictionary = cue.get("variants", {}).get(variant, {})
	var vl: Array = []
	if not vd.is_empty():
		var vc := cue.duplicate()
		vc.merge(vd, true)
		vc.erase("variants")
		vl = _layers(name + ":" + variant, vc, "", take)
		if take >= 0 and vl.is_empty():
			return []
		# A replace variant owns the whole sound; never fall back to base layers while its clip is still loading.
		if bool(vd.get("replace", false)):
			return vl
	var out: Array = []
	var base := name.split(":")[0]
	for L in cue["layers"]:
		if L.has("s"):
			var d := float(L["d"])
			if legacy and LEGACY_TAIL_CUES.has(base) and d > 0.02:
				continue
			var pj := float(L["pj"]) if L["pj"] != null else float(cue["spj"])
			if legacy and LEGACY_PITCH_CUES.has(base):
				pj = 0.0
			var layer := {"g": float(L["g"]), "r": float(L["r"]), "d": d, "pj": pj}
			if take >= 0:
				if not _take_layer(_clip_index.get(L["s"], []), "res://audio/clips/", take, layer):
					return []
			else:
				var a: Array = clips.get(L["s"], [])
				if a.is_empty():
					# PT10: the first engine layer owns the burn. Never play a craft accent
					# by itself while the ship recording is still loading.
					if base == "engine" and out.is_empty():
						return []
					continue
				layer["st"] = _pick(a, L["s"])
			if L.has("end_rate"):
				layer["end_rate"] = L["end_rate"]
			if L.has("span"):   # issue 4399: this layer alone fades out after this many seconds, the others keep their length
				layer["span"] = float(L["span"])
			out.append(layer)
	out.append_array(vl)
	return out


func _mix_band(name: String, variant: String, force: float) -> int:
	if force <= 0.0 or (WeaponMix.group(name) == "fire" and variant != ""):
		return WeaponMix.reference_band(name, variant)
	return Weight.band(force)


func _mixed_layers(name: String, cue: Dictionary, variant: String, force := 0.0, faction := "") -> Array:
	# Issue 2465: each measured take is a whole layered cue, not one trim applied to every random combination.
	var mix: Dictionary = cue.get("take_gain_db", {})
	var key := variant if cue.get("variants", {}).has(variant) else ""
	if not mix.has(key):
		return _layers(name, cue, variant)
	var band := _mix_band(name, key, force)
	if not mix[key].has(str(band)):
		band = WeaponMix.reference_band(name, key)
	var body_set := WeaponMix.body_set(name, key, faction)
	var profile = mix[key].get(str(band), [])
	var trims: Array = profile.get(body_set, []) if profile is Dictionary else profile
	if not legacy and not trims.is_empty():
		var roll_key := name + ":mix:" + key
		var previous := int(rr.get(roll_key, -1))
		var first := _roll(trims.size(), roll_key)
		for i in trims.size():
			var take := (first + i) % trims.size()
			if take == previous:
				continue
			var layers := _layers(name, cue, variant, take)
			if layers.is_empty():
				continue
			var shape := WeaponMix.profile(name, band)
			if float(shape.body) > 0.0:
				var top := 0.0
				for layer in layers:
					top = maxf(top, float(layer.g))
				var body := {"g": top * float(shape.body) * WeaponMix.body_gain_scale(body_set, band), "r": WeaponMix.BODY_RATE,
					"d": WeaponMix.BODY_DELAY, "pj": 0.0, "span": float(shape.duration)}
				if not _take_layer(_clip_index.get(body_set, []), "res://audio/clips/", take, body):
					continue
				layers.append(body)
			rr[roll_key] = take
			var trim := db_to_linear(float(trims[take]))
			for layer in layers:
				layer["g"] *= trim
			return layers
		if previous >= 0:
			rr[roll_key] = previous
		else:
			rr.erase(roll_key)
	# Do not wait on the audio loader. Play the ready layers without a trim for a different take.
	return _layers(name, cue, variant)


# Issue 4153 (P0): seconds the tree has been running, not wall time. A pause (an F9 playtest note) stops the players, their
# fades and the delayed starts, so the voice end times and the dips they are compared with must stop too. On wall time a
# long death bed was freed the moment the note closed and a dip had run out unheard.
static func _now() -> float:
	var wall := Time.get_ticks_usec() / 1000000.0
	return (wall if _clock_held < 0.0 else _clock_held) - _clock_lost


# Issue 4988: only the UI sound bank processes while paused (Main/UiSound); combat SFX stays frozen (issue 4153).
func _processes_while_paused() -> bool:
	if silent or only.is_empty():
		return false
	var n: Node = self
	while n != null and n.process_mode == Node.PROCESS_MODE_INHERIT:
		n = n.get_parent()
	return n != null and (n.process_mode == Node.PROCESS_MODE_ALWAYS or n.process_mode == Node.PROCESS_MODE_WHEN_PAUSED)


# Issue 4212: the menus' own sound node (only != "") keeps playing under an F9 note, so its voices start, end and are freed
# on wall time; on the held clock a click made during the note was never freed until the note closed.
func _vnow() -> float:
	return Time.get_ticks_usec() / 1000000.0 if _processes_while_paused() else _now()


static func _sync_tree_pause(paused: bool) -> void:
	if paused:
		if not _tree_pause_held:
			_tree_pause_held = true
			_hold_clock(true)
	elif _tree_pause_held:
		_tree_pause_held = false
		_hold_clock(false)


static func _hold_clock(paused: bool) -> void:
	if paused == (_clock_held >= 0.0):
		return
	var wall := Time.get_ticks_usec() / 1000000.0
	if paused:
		_clock_held = wall
	else:
		_clock_lost += wall - _clock_held
		_clock_held = -1.0


# Issue 2034 + Issue 3549 (#013): standard battle zoom (dist <= DIST_REF) stays at full level with gentle extra
# lift when zoomed close; far edges attenuate cleanly down to DIST_FLOOR.
func _near_factor(pos: Vector3) -> float:
	if cam == null:
		return 1.0
	var dist := maxf(1.0, cam.global_position.distance_to(pos))
	if dist <= DIST_REF:
		var t := clampf((DIST_REF - dist) / maxf(DIST_REF - DIST_CLOSE, 1e-4), 0.0, 1.0)
		return lerpf(1.0, DIST_CLOSE_MAX, t)
	return maxf(DIST_FLOOR, sqrt(DIST_REF / dist))


func _focus_pos():
	if focus_fn.is_valid():
		var f = focus_fn.call()
		if f is Vector3:
			return f
	return null


# How audible a sound is, for choosing which voice to give up: its loudness, the camera's distance with no floor (so a sound
# at 900 still ranks below one at 300), four times that for a sound within a hex and a half of the selected ship, and less
# as it nears its end. A sound with no place (a ui cue) counts as at the camera.
func _aud_of(gl: float, pos, focus, life: float) -> float:
	var a := gl * life
	if pos is Vector3:
		if cam != null:
			a *= clampf(sqrt(DIST_REF / maxf(1.0, cam.global_position.distance_to(pos))), 0.15, 1.8)
		if focus is Vector3 and (focus as Vector3).distance_to(pos) <= FOCUS_RADIUS:
			a *= FOCUS_WEIGHT
	return a


# Where a sound sits, apart from how loud it is: the camera's distance and the selected ship's nearness (an unplaced sound
# counts as at the camera). An incoming sound is dropped only when its place is worse than the voice it would replace, so a
# deliberately quieter cue (the second acid sizzle) at the same place still takes the slot of an older one.
func _place_of(pos, focus) -> float:
	return _aud_of(1.0, pos, focus, 1.0)


func _aud_voice(v: Dictionary, now: float, focus) -> float:
	if v.has("anchor"):
		return _aud_of(float(v.gl), v.pos, focus, 1.0)
	var span := maxf(0.05, float(v.end) - float(v.start))
	var life := lerpf(0.4, 1.0, clampf((float(v.end) - now) / span, 0.0, 1.0))
	return _aud_of(float(v.gl), v.pos, focus, life)


# The index of the voice in `list` that a sound of priority `pri` may take, or -1: the lowest priority first, then the least
# audible, never one that outranks it. Equal sounds give up the oldest (first) one.
func _weakest(list: Array, pri: int, now: float, focus) -> int:
	var vi := -1
	var vw := 0.0
	for i in list.size():
		if int(list[i].pri) > pri:
			continue
		var w := _aud_voice(list[i], now, focus)
		if vi < 0 or int(list[i].pri) < int(list[vi].pri) or (int(list[i].pri) == int(list[vi].pri) and w < vw):
			vi = i
			vw = w
	return vi


# Issue 2034: a sustained positional voice (a death bed, a wreck's burn, a long vent) follows the camera's distance gently
# while it plays. The factor moves at most FOLLOW_RATE a second, and stops once the voice's own fade-out begins.
func _follow_camera(now: float, elapsed: float) -> void:
	if cam == null:
		return
	for v in active + by_cue.get("engine", []):
		if not bool(v.follow) or now >= float(v.fade_at) or now < float(v.get("attack_until", 0.0)):
			continue
		var target := _near_factor(v.pos)
		var dk := move_toward(float(v.dk), target, FOLLOW_RATE * elapsed)
		if is_equal_approx(dk, float(v.dk)):
			continue
		v.dk = dk
		for i in v.players.size():
			var p = v.players[i]
			if is_instance_valid(p) and now < float(v.layer_fade_at[i]):
				p.volume_db = linear_to_db(maxf(float(v.base[i]) * dk * float(v.get("boss_stack_scale", 1.0)), 1e-5))


# Issue 4399: whether the last play() call started its voice at once. A refused, late or still waiting sound leaves it false.
var _last_play_admitted := false


# o: {pos: Vector3, gain, rate, delay, pri}
func play(name: String, o := {}) -> void:
	_last_play_admitted = false
	# The score follows the event, even when Effects are off or a voice cannot start.
	if name == "dmg_breach_vent" and float(o.get("gain", 1.0)) >= LIGHT_DAMAGE_GAIN:
		battle_accent.emit("breach")
	elif name == "shield_break":
		battle_accent.emit("shield_break")
	if silent or not on or not cues.has(name):
		return
	var cue: Dictionary = cues[name]
	var variant := FactionIds.stem(o.get("variant", ""))
	if o.has("variant") and variant != str(o["variant"]):   # R590: a game faction id names its cue variant by the stem
		o = o.duplicate()
		o["variant"] = variant
	# a faction variant may set its own voice length (its clips differ from the base cue's)
	if variant != "" and not o.has("duration") and cue.get("variants", {}).get(variant, {}).has("duration"):
		o = o.duplicate()
		o["duration"] = float(cue["variants"][variant]["duration"])
	var now := _vnow()
	var t := now + float(o.get("delay", 0.0)) + 0.004
	var gap := float(cue["gap"])
	var volley: RefCounted = o.get("muzzle_volley")
	var imp_volley: RefCounted = o.get("impact_volley")
	var gap_tag := str(o.get("gap_key", ""))
	var cool_key := name if gap_tag.is_empty() else "%s|%s" % [name, gap_tag]
	if imp_volley != null:
		# Per-target-bucket reservation state: interleaved multi-target impacts never clobber another target's
		# same-volley sync or drop contacts while voices are available.
		var lt := float(_impact_last.get(imp_volley, -99.0))
		var same_impact: bool = _impact_played.has(imp_volley) and lt == float(_impact_played.get(imp_volley, -INF))
		if not same_impact and gap > 0.0 and t < lt + gap:
			var nt := lt + gap * (1.0 + randf() * 0.6)
			if nt - now > float(cue["defer"]):
				return
			t = nt
		_impact_last[imp_volley] = t
		if not _impact_pend.has(imp_volley):
			_impact_pend[imp_volley] = []
		_impact_pend[imp_volley].append(t)
	else:
		var lt := float(last.get(cool_key, -99.0))
		if name.begins_with("dmg_"):
			var hull := _damage_slot(name, o, gap, now)
			cool_key = hull[0]
			lt = hull[1]
		# A prior shot in this volley keeps its authored timing. A different volley, including a pending
		# reservation, still gets the normal per-cue gap.
		var same_muzzle: bool = volley != null and _played_muzzle.get(cool_key) == volley and lt == float(_played.get(cool_key, -INF))
		if not same_muzzle and gap > 0.0 and t < lt + gap:
			var nt := lt + gap * (1.0 + randf() * 0.6)
			if nt - now > float(cue["defer"]):
				return
			t = nt
		last[cool_key] = t
		# Issue 2034 (Artoo, PR 2071): this is only a reservation. If the sound is then refused (a distant one with no voice to
		# take), _start hands the slot back, so it cannot block a louder sound for the same cue. Every open reservation is kept
		# by identity, so refusals in any order leave the cooldown at the newest sound that played or is still waiting.
		if not _pend.has(cool_key):
			_pend[cool_key] = []
		_pend[cool_key].append(t)
	var slot := {"t": t, "muzzle_volley": volley, "impact_volley": imp_volley, "cool_key": cool_key}
	# Reserve the stagger now, but enforce voice caps only when it is due.
	# Otherwise later ships steal delayed players before they have ever started.
	var generation := _pending_generation
	var start := t - now
	if start <= 0.01:
		_start(name, o, [], slot)
	else:
		get_tree().create_timer(start, _processes_while_paused(), false, true).timeout.connect(_start_pending.bind(generation, name, o, slot))


func _light_damage(name: String, o: Dictionary) -> bool:
	return name.begins_with("dmg_") and float(o.get("gain", 1.0)) < LIGHT_DAMAGE_GAIN


# Issue 4641 (B16A): the cooldown a ship's own damage sound waits on, as [its slot in `last`, the start it must keep its gap to].
# Each hull has its own, so one ship's breach never silences another's. The fleet as a whole starts no more of a cue inside
# one gap than the cue has voices ("max"): the next hull waits its turn instead of cutting off a failure that just began, and
# a one-voice cue (dmg_shield_burnout) stays one at a time. The light ones keep slots apart, so they never hold a failure back.
# A caller names the hull with gap_key. fx_ship.gd passes only a place, so there the nearest slot within IMPACT_VOLLEY_RADIUS
# (less than the way to the next hex) counts as the same hull. The two ends of a long capital may count as two.
func _damage_slot(name: String, o: Dictionary, gap: float, now: float) -> Array:
	var family := name + ("|light" if _light_damage(name, o) else "|full")
	var hull := str(o.get("gap_key", ""))
	var pos = o.get("pos")
	var kept: Array = []
	var starts: Array = []
	var mine := {}
	var nearest := IMPACT_VOLLEY_RADIUS
	for spot in _damage_spots.get(family, []):
		var at := float(last.get(spot.key, -INF))
		if at + gap <= now and not _pend.has(spot.key):
			last.erase(spot.key)   # its gap is over, so nothing waits on it any more
			_played.erase(spot.key)
			continue
		kept.append(spot)
		starts.append(at)
		if hull.is_empty() and str(spot.hull).is_empty() and pos is Vector3 and spot.pos is Vector3:
			var away := (pos as Vector3).distance_to(spot.pos)
			if away <= nearest:
				nearest = away
				mine = spot
		elif spot.hull == hull and (not hull.is_empty() or spot.pos == pos):
			mine = spot
	if mine.is_empty():
		_damage_serial += 1
		mine = {"key": "%s|%d" % [family, _damage_serial], "hull": hull, "pos": pos}
		kept.append(mine)
	_damage_spots[family] = kept
	var after := float(last.get(mine.key, -99.0))
	var voices := int(cues[name]["max"])
	if starts.size() >= voices:
		starts.sort()
		after = maxf(after, float(starts[-voices]))
	return [mine.key, after]


func _start_pending(generation: int, name: String, o: Dictionary, slot: Dictionary) -> void:
	if generation == _pending_generation:
		_start(name, o, [], slot)


# Issue 2034: a start never starts another one in the same call (the salvo tail is always delayed), so a start that finds
# itself two deep is a loop: it is dropped, not allowed to run until the stack overflows (volley_voice_check, CI Nov 25).
var _start_depth := 0


func _start(name: String, o: Dictionary, lay: Array, slot := {}) -> void:
	var started := false
	if _start_depth < 2:
		_start_depth += 1
		started = _start_voice(name, o, lay)
		_start_depth -= 1
	_last_play_admitted = started
	_settle_slot(name, slot, started)


# Issue 2034 (Artoo, PR 2071): open reservations per cue (not yet started or refused) and the newest time a cue really played.
var _pend := {}
var _played := {}
var _played_muzzle := {}  # cue -> volley of the newest start, if it was on the FX clock
var _impact_last := {}    # impact volley token -> time of last reservation (per-target bucket)
var _impact_pend := {}    # impact volley token -> Array of pending reservation times
var _impact_played := {}  # impact volley token -> newest start time that actually played
var _impact_volleys := {} # cue -> Array of {token, pos, t, last_start, n, max_band} for active same-target impact clusters
var _damage_spots := {}   # issue 4641: damage cue and weight -> Array of {key, hull, pos}, the hulls still inside its gap
var _damage_serial := 0


# A started sound commits its reservation. A refused one is retired by identity, and the cooldown drops back to the newest of
# what really played and what is still waiting; it is only ever lowered, never raised, so a newer reservation stays in force.
func _settle_slot(name: String, slot: Dictionary, started: bool) -> void:
	if slot.is_empty():
		return
	var imp_volley: RefCounted = slot.get("impact_volley")
	if imp_volley != null:
		var imp_pend: Array = _impact_pend.get(imp_volley, [])
		imp_pend.erase(float(slot.t))
		if imp_pend.is_empty():
			_impact_pend.erase(imp_volley)
		if started:
			if float(slot.t) >= float(_impact_played.get(imp_volley, -INF)):
				_impact_played[imp_volley] = float(slot.t)
			return
		if not _impact_last.has(imp_volley):
			return
		var imp_keep := float(_impact_played.get(imp_volley, -INF))
		for x in imp_pend:
			imp_keep = maxf(imp_keep, float(x))
		if imp_keep == -INF:
			_impact_last.erase(imp_volley)
		elif imp_keep < float(_impact_last[imp_volley]):
			_impact_last[imp_volley] = imp_keep
		return
	var cool_key := str(slot.get("cool_key", name))
	var pend: Array = _pend.get(cool_key, [])
	pend.erase(float(slot.t))
	if pend.is_empty():
		_pend.erase(cool_key)
	if started:
		if float(slot.t) >= float(_played.get(cool_key, -INF)):
			_played[cool_key] = float(slot.t)
			if slot.get("muzzle_volley") == null:
				_played_muzzle.erase(cool_key)
			else:
				_played_muzzle[cool_key] = slot.muzzle_volley
		return
	if not last.has(cool_key):
		return
	var keep := float(_played.get(cool_key, -INF))
	for x in pend:
		keep = maxf(keep, float(x))
	if keep == -INF:
		last.erase(cool_key)
	elif keep < float(last[cool_key]):
		last[cool_key] = keep


func _start_voice(name: String, o: Dictionary, lay: Array) -> bool:
	if not on or _cancelled_tags.has(o.get("tag", "")):
		return false
	var cue: Dictionary = cues[name]
	var now := _vnow()
	var t := now
	var pos = o.get("pos")
	# issue 2034: the distance factor is kept apart from the gain so a sustained voice can follow the camera while it plays
	var dk := _near_factor(pos) if pos is Vector3 else 1.0
	_reap(now)
	# issue 2034: when a cue or the whole mix is out of voices, the weakest one goes (quiet and far, nearly finished), not
	# the oldest, and a voice near the selected ship is kept. An incoming positional sound in a worse place than that one is dropped.
	var focus = _focus_pos()
	var in_place := _place_of(pos, focus)
	var list: Array = by_cue.get(name, [])
	var engine := name == "engine"
	var victim: Dictionary = {}
	var imp_volley: RefCounted = o.get("impact_volley")
	var pri := int(o["pri"] if o.has("pri") else cue["pri"])   # a weapon's bite ranks below the cue it borrows (BITE_PRI)
	if _light_damage(name, o):
		pri -= 1   # issue 4641: a small vent never takes the voice of a breach
	if list.size() >= int(cue["max"]):
		var vi := _weakest(list, pri, now, focus)
		if vi < 0:
			return false
		var same_victim_volley: bool = imp_volley != null and list[vi].get("impact_volley") == imp_volley
		if pos is Vector3 and int(list[vi].pri) == pri and not same_victim_volley and in_place < _place_of(list[vi].pos, focus):
			return false
		victim = list[vi]
	# Replacing the same cue already frees a slot. Engines have their own budget.
	elif not engine and active.size() >= max_voices:
		var vi := _weakest(active, pri, now, focus)
		if vi < 0:
			return false
		if pos is Vector3 and int(active[vi].pri) == pri and in_place < _place_of(active[vi].pos, focus):
			return false
		victim = active[vi]
	# Only accepted voices advance the take rotation. A late clip must not evict a live voice.
	if lay.is_empty():
		lay = _mixed_layers(name, cue, str(o.get("variant", "")), float(o.get("weight", 0.0)), str(o.get("body_fac", "")))
		if lay.is_empty():
			return false
	if not victim.is_empty():
		_steal(victim)
	# Only shots that pass the voice caps count toward the salvo or schedule its tail.
	var gain := float(cue["g"]) * float(o.get("gain", 1.0))
	if cue["salvo"] != null:
		var sv: Dictionary = salvo.get(cue["salvo"], {"t": 0.0, "n": 0, "tail_force": 0.0, "tail_gain": 0.0})
		sv.n = sv.n + 1 if now - sv.t < 0.45 else 1
		sv.t = now
		salvo[cue["salvo"]] = sv
		# Thin the overlap by the shots that actually started, not the weapon's rated salvo size.
		gain *= maxf(0.56, 1.0 / sqrt(1.0 + 0.2 * (sv.n - 1)))
		# The strongest rated salvo in the group supplies the tail, even if a lighter gun fires fourth.
		if sv.n <= 4:
			var wid := str(o.get("weapon_id", ""))
			var tail_force := Weight.salvo(wid) if wid != "" else float(o.get("weight", 0.0))
			var tail_gain := float(cue["tail"])
			var louder_tie := tail_force == float(sv.tail_force) and tail_gain > float(sv.tail_gain)
			if sv.n == 1 or tail_force > float(sv.tail_force) or louder_tie:
				sv.tail_force = tail_force
				sv.tail_gain = tail_gain
		if sv.n == 4 and now - tail_t > 1.1:
			tail_t = now
			play("salvo_tail", {"gain": sv.tail_gain, "delay": 0.06, "pos": pos, "weight": sv.tail_force})
	if imp_volley != null:
		var band := _mix_band(name, str(o.get("variant", "")), float(o.get("weight", 0.0)))
		var is_kill := bool(o.get("impact_kill", false))
		gain *= _impact_volley_gain(name, imp_volley, pos, now, float(cue["gap"]), band, is_kill)
	var bus := "death" if o.get("death", false) else str(cue["bus"])
	var death_excess := _death_stack_excess(name, bus, now, int(o.get("death_stack", 0)))
	var boss_stack_scale := 1.0
	if death_excess > 0:
		gain *= death_stack_scale(death_excess)
		_apply_death_headroom(death_excess, now)
	elif not legacy and DEATH_STACK_BOSS_CUES.has(name):
		var stacked_heavy := maxi(0, _active_heavy_death_count(now) - 1)
		if stacked_heavy > 0 and _bus_audible("death"):
			var boss_excess := stacked_heavy + 1
			boss_stack_scale = death_stack_scale(boss_excess)
			_apply_death_headroom(boss_excess, now)
	var top_layer := 0.0
	for L in lay:
		top_layer = maxf(top_layer, float(L.g))
	var in_gl := gain * boss_stack_scale * top_layer
	var u := randf() * 2.0 - 1.0
	var v := {"name": name, "bus": bus, "players": [], "start": t, "end": t, "pri": pri, "tag": o.get("tag", ""),
		"pos": pos if pos is Vector3 else null, "gl": in_gl, "dk": dk, "base": [], "layer_fade_at": [],
		"follow": false, "fade_at": INF, "impact_volley": imp_volley, "boss_stack_scale": boss_stack_scale}
	var dur := 0.0
	var sting_owner: Node = o.get("sting_owner")
	# A bed sets the whole voice length (issue 771), so a short looped clip can last the death picture.
	var limit := float(o.get("duration", cue.get("duration", 0.0)))
	var req_rate: float = float(o.get("rate", 1.0))
	var scale_strain: bool = name == "shield" and bool(o.get("strain_hold", false)) \
		and shield_strain_var_scale >= 0.0 and shield_strain_var_scale < 1.0 \
		and lay.size() == 2 and lay.filter(func(x: Dictionary) -> bool: return not x.has("span")).size() == 1 \
		and lay.filter(func(x: Dictionary) -> bool: return x.has("span")).size() == 1
	for L in lay:
		var rate: float = maxf(0.25, req_rate * float(L.r) * (1.0 + u * float(L.pj)))
		if scale_strain and not L.has("span"):
			rate = maxf(0.25, lerpf(req_rate, rate, shield_strain_var_scale))
		var st: AudioStream = L.st
		if bool(cue.get("loop", false)) and st is AudioStreamOggVorbis:
			# Issue 1237 (Neon F7.5): one looping copy per clip, made once, not a new copy on every death bed.
			if not _loop_copies.has(st):
				var dup: AudioStreamOggVorbis = (st as AudioStreamOggVorbis).duplicate()
				dup.loop = true
				_loop_copies[st] = dup
			st = _loop_copies[st]
		var p: Node
		if pos is Vector3:
			var p3 := AudioStreamPlayer3D.new()
			p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
			p3.attenuation_filter_db = 0.0
			p3.max_db = MAX_DB_3D
			p3.panning_strength = PANNING_STRENGTH_3D
			p3.position = pos
			p3.stream = st
			p3.pitch_scale = rate
			p3.volume_db = linear_to_db(maxf(gain * dk * float(L.g) * boss_stack_scale, 1e-5))
			p3.bus = bus
			p = p3
		else:
			var p2 := AudioStreamPlayer.new()
			p2.stream = st
			p2.pitch_scale = rate
			p2.volume_db = linear_to_db(maxf(gain * float(L.g) * boss_stack_scale, 1e-5))
			p2.bus = bus
			p = p2
		if is_instance_valid(sting_owner):
			sting_owner.add_child(p)
			p.finished.connect(p.queue_free)
		else:
			add_child(p)
		var start := t + float(L.d) - now
		var body_span := float(L.get("span", 0.0))
		var layer_fade_at := INF
		var engine_tag := engine and not str(o.get("tag", "")).is_empty()
		if o.has("anchor"):
			var level: float = p.volume_db
			var attack_s := ENGINE_ATTACK_S if engine_tag else 0.04
			p.volume_db = level - 24.0
			var fade_in := p.create_tween()
			fade_in.tween_property(p, "volume_db", level, attack_s)
			p.set_meta("_fade_tw", fade_in)
			v["attack_until"] = maxf(float(v.get("attack_until", 0.0)), t + attack_s)
		if limit > 0.0:
			var envelope := p.create_tween()
			envelope.tween_interval(maxf(0.0, limit - 0.06))
			envelope.tween_property(p, "volume_db", -80.0, 0.06)
			if L.has("end_rate"):
				p.create_tween().tween_property(p, "pitch_scale", float(L.end_rate), limit)
		elif body_span > 0.0:
			var hold := start + body_span - WeaponMix.BODY_FADE
			layer_fade_at = now + hold
			var envelope := p.create_tween()
			envelope.tween_interval(hold)
			envelope.tween_property(p, "volume_db", p.volume_db - 60.0, WeaponMix.BODY_FADE)
			envelope.tween_callback(p.stop)
		var start_offset := 0.0
		if engine:
			var loop_key := "engine:%s:%d" % [str(o.get("variant", "")), v.players.size()]
			start_offset = _loop_start_offset(st, loop_key)
			p.set_meta("loop_start_offset", start_offset)
		if start <= 0.01:
			if start_offset > 0.0:
				p.call("play", start_offset)
			else:
				p.call("play")
		elif is_instance_valid(sting_owner):
			get_tree().create_timer(start, true, false, true).timeout.connect(
				Callable(p, "play").bind(start_offset) if start_offset > 0.0 else Callable(p, "play"))
		else:
			# Voice caps can free a player before its stagger expires. A weak reference
			# avoids a freed lambda capture, which errors before its body can guard it.
			get_tree().create_timer(start, _processes_while_paused(), false, true).timeout.connect(_play_pending.bind(weakref(p), v, start_offset))
		v.players.append(p)
		v.base.append(gain * float(L.g))
		v.layer_fade_at.append(layer_fade_at)
		dur = maxf(dur, float(L.d) + (body_span if body_span > 0.0 else st.get_length() / rate))
	if limit > 0.0:
		dur = limit
		v.fade_at = t + maxf(0.0, limit - 0.06)   # the voice's own fade-out takes the level from here
	v.end = t + dur + 0.05
	v.follow = pos is Vector3 and cam != null and dur >= SUSTAIN_MIN
	if o.has("anchor"):
		v["anchor"] = o["anchor"]
		v.end = INF  # the move, not a wall-clock estimate, stops its loop
	if is_instance_valid(sting_owner):
		v["transferred"] = true
	list.append(v)
	by_cue[name] = list
	if not engine:
		active.append(v)
	if float(cue["duck"]) > 0.0:
		_ambient_duck = maxf(_ambient_duck, float(cue["duck"]))
		_ambient_duck_until = now + 0.5
	_cue_duck(name, float(o.get("gain", 1.0)), bus)
	cue_started.emit(name, o)
	return true


func _play_pending(player: WeakRef, voice: Dictionary, offset := 0.0) -> void:
	var p = player.get_ref()
	if is_instance_valid(p) and (by_cue.get(voice.name, []) as Array).has(voice):
		if offset > 0.0:
			p.call("play", offset)
		else:
			p.call("play")


static func death_stack_scale(excess: int) -> float:
	if excess <= 0:
		return 1.0
	return maxf(DEATH_STACK_FLOOR, 1.0 / sqrt(1.0 + float(excess)))


static func death_headroom_db(excess: int) -> float:
	if excess <= 0:
		return 0.0
	return maxf(DEATH_HEADROOM_MAX_DB, DEATH_HEADROOM_STEP_DB - 1.0 * float(excess - 1))


func _boss_stinger_active(now: float) -> bool:
	for cue_name in DEATH_STACK_BOSS_CUES:
		for v in by_cue.get(cue_name, []):
			if float(v.end) > now:
				return true
	return false


func _active_heavy_death_counts(now: float) -> Dictionary:
	var counts := {}
	for v in active:
		if str(v.get("bus", "")) != "death":
			continue
		if float(v.end) <= now or now - float(v.start) > DEATH_STACK_WINDOW_S:
			continue
		var vn := str(v.name)
		if DEATH_STACK_HEAVY.has(vn):
			counts[vn] = int(counts.get(vn, 0)) + 1
	return counts


func _active_heavy_death_count(now: float) -> int:
	# Each single heavy death plays at most one boom_l and one bass_drop, so the max across
	# heavy cue types bounds distinct concurrent heavy deaths without self-counting one death.
	var counts := _active_heavy_death_counts(now)
	var distinct := 0
	for k in counts:
		distinct = maxi(distinct, int(counts[k]))
	return distinct


func _death_stack_excess(name: String, bus: String, now: float, caller_stack := 0) -> int:
	if legacy or bus != "death":
		return 0
	var base := maxi(0, caller_stack) if DEATH_STACK_CUES.has(name) else 0
	if DEATH_STACK_HEAVY.has(name):
		var counts := _active_heavy_death_counts(now)
		var same_heavy := int(counts.get(name, 0))
		var other_heavy_excess := 0
		for k in counts:
			if str(k) != name:
				other_heavy_excess = maxi(other_heavy_excess, maxi(0, int(counts[k]) - 1))
		base = maxi(base, maxi(same_heavy, other_heavy_excess))
	if base <= 0:
		return 0
	return base + (1 if _boss_stinger_active(now) else 0)


func _death_headroom_now(now: float) -> float:
	if _death_headroom_db >= 0.0:
		return 0.0
	if now < _death_headroom_until:
		return _death_headroom_db
	var elapsed := now - _death_headroom_until
	if elapsed >= DEATH_HEADROOM_RELEASE_S:
		_death_headroom_db = 0.0
		_death_headroom_until = 0.0
		return 0.0
	return lerpf(_death_headroom_db, 0.0, clampf(elapsed / DEATH_HEADROOM_RELEASE_S, 0.0, 1.0))


func _trim_active_boss_stingers(excess: int, now: float) -> void:
	if silent or legacy or excess <= 0 or not _bus_audible("death"):
		return
	var want_scale := death_stack_scale(excess)
	for cue_name in DEATH_STACK_BOSS_CUES:
		for v in by_cue.get(cue_name, []):
			if float(v.end) <= now or now >= float(v.fade_at):
				continue
			var cur_scale := float(v.get("boss_stack_scale", 1.0))
			if want_scale >= cur_scale - 1e-6:
				continue
			v["boss_stack_scale"] = want_scale
			var dk := float(v.get("dk", 1.0))
			for i in v.players.size():
				var p = v.players[i]
				if is_instance_valid(p) and now < float(v.layer_fade_at[i]):
					p.volume_db = linear_to_db(maxf(float(v.base[i]) * dk * want_scale, 1e-5))


func _apply_death_headroom(excess: int, now: float) -> void:
	if silent or legacy or excess <= 0 or not _bus_audible("death"):
		return
	var target := death_headroom_db(excess)
	var cur := _death_headroom_now(now)
	_death_headroom_db = minf(cur, target)
	_death_headroom_until = maxf(_death_headroom_until, now + DEATH_HEADROOM_HOLD_S)
	_trim_active_boss_stingers(excess, now)
	_apply_mix()


func _ensure_loop_rng() -> RandomNumberGenerator:
	if _loop_rng == null:
		_loop_rng = RandomNumberGenerator.new()
		_loop_rng.seed = LOOP_RNG_SEED
	return _loop_rng


static func _can_seek_loop_stream(st: AudioStream) -> bool:
	if st == null or st.is_meta_stream():
		return false
	if st is AudioStreamMicrophone or st is AudioStreamPolyphonic:
		return false
	if st is AudioStreamOggVorbis and (st as AudioStreamOggVorbis).packet_sequence == null:
		return false
	if not st.can_be_sampled():
		return false
	var length := st.get_length()
	return is_finite(length) and length > LOOP_OFFSET_MIN_LEN_S


func _loop_start_offset(st: AudioStream, key: String, max_fraction := 1.0) -> float:
	if not _can_seek_loop_stream(st):
		return 0.0
	var length := st.get_length()
	var margin := minf(LOOP_OFFSET_END_MARGIN_S, length * 0.1)
	var span := maxf(0.0, (length - margin) * clampf(max_fraction, 0.0, 1.0))
	if span <= 0.0:
		return 0.0
	var rng := _ensure_loop_rng()
	var state: Array = _loop_phase.get(key, [])
	var base: float
	var idx: int
	if state.is_empty():
		base = rng.randf_range(0.08, 0.92)
		idx = 0
	else:
		base = float(state[0])
		idx = int(state[1])
	_loop_phase[key] = [base, idx + 1]
	var jitter := rng.randf_range(-LOOP_PHASE_JITTER, LOOP_PHASE_JITTER) if idx > 0 else 0.0
	var phase := fposmod(base + float(idx) * LOOP_PHASE_STEP + jitter, 1.0)
	return clampf(phase * span, 0.0, span)


func _process(delta: float) -> void:
	if not _late.is_empty():
		_collect_late()
	for v in by_cue.get("engine", []).duplicate():
		if not v.has("anchor"):
			continue
		var anchor: Callable = v["anchor"]
		if not anchor.is_valid():
			_steal(v)
			continue
		v.pos = anchor.call()
		for p in v.players:
			if is_instance_valid(p):
				p.global_position = v.pos
	if _processes_while_paused():
		_sync_tree_pause(get_tree().paused)
	var now := _now()
	_reap(_vnow())
	if not only.is_empty():
		var now_dipping := _dipping(now)
		if now_dipping or _was_dipping:
			_apply_mix()   # finish the last menu release even after a long frame; live battle still owns buses
		_was_dipping = now_dipping
		return
	_apply_mix()
	_follow_t += delta
	if _follow_t >= FOLLOW_STEP:
		_follow_camera(now, _follow_t)
		_follow_t = 0.0
	if now >= _ambient_duck_until:
		_ambient_duck = move_toward(_ambient_duck, 0.0, delta / MIX_RELEASE)
	_set_level("ambient", linear_to_db(BUSES["ambient"] * (1.0 - _ambient_duck)))


# R73 hook. The picture owns its clock; audio remains at normal pitch/speed.
func death_beat(enabled: bool) -> void:
	if silent:
		return
	_beat = enabled
	_apply_mix()
	# Music can be created after SFX, so connect its send when the beat is sampled.
	var music := AudioServer.get_bus_index("music")
	if music >= 0:
		AudioServer.set_bus_send(music, "music_duck")


func stop_tag(tag: String, cancel_pending := true) -> void:
	if cancel_pending:
		_cancelled_tags[tag] = true
	for v in active + by_cue.get("engine", []):
		if v.get("tag") == tag:
			if not cancel_pending:
				_steal(v)
				continue
			_stop_voice(v)


func _drop(v: Dictionary) -> void:
	var l: Array = by_cue.get(v.name, [])
	l.erase(v)
	active.erase(v)


func _stop_voice(v: Dictionary) -> void:
	_drop(v)
	for p in v.players:
		if is_instance_valid(p):
			p.stop()
			p.queue_free()


func _steal(v: Dictionary) -> void:
	_drop(v)
	var fade_s := ENGINE_RELEASE_S if v.name == "engine" and not str(v.get("tag", "")).is_empty() else (
		DEATH_BED_STEAL_FADE_S if v.name == "death_bed" else STEAL_FADE_S)
	for p in v.players:
		if is_instance_valid(p):
			if p.has_meta("_fade_tw"):
				var prev_tw: Variant = p.get_meta("_fade_tw")
				if prev_tw is Tween and (prev_tw as Tween).is_valid():
					(prev_tw as Tween).kill()
			var tw: Tween = p.create_tween()
			tw.tween_property(p, "volume_db", -60.0, fade_s)
			tw.tween_callback(p.queue_free)


func _reap(now: float) -> void:
	_reap_voices(active, now)
	_reap_voices(by_cue.get("engine", []), now)


func _reap_voices(voices: Array, now: float) -> void:
	for i in range(voices.size() - 1, -1, -1):
		var v: Dictionary = voices[i]
		if v.end < now:
			_drop(v)
			for p in v.players:
				if is_instance_valid(p):
					p.queue_free()


func stop_all(parking := false) -> void:
	_pending_generation += 1
	_late_beds.clear()
	last.clear()
	_pend.clear()
	_played.clear()
	_played_muzzle.clear()
	_impact_last.clear()
	_impact_pend.clear()
	_impact_played.clear()
	_impact_volleys.clear()
	_damage_spots.clear()
	_gun_volleys.clear()
	if not silent:
		_duck_until = 0.0
		_music_until = 0.0
		_quiet_until = 0.0
		_dips.clear()
		_ramps.clear()   # the battle is over, or a check starts clean: the next one never opens inside an old dip
	_ambient_duck = 0.0
	_ambient_duck_until = 0.0
	_death_headroom_db = 0.0
	_death_headroom_until = 0.0
	if not silent and only.is_empty():
		_set_level("ambient", linear_to_db(BUSES["ambient"]))
	death_beat(false)
	_cancelled_tags.clear()   # issue 1237 (Neon F7.5): the battle's cancelled death tags no longer pile up
	for v in active + by_cue.get("engine", []):
		if parking and v.get("transferred", false):
			# Continue leaves playback and cleanup to the next screen. Exit already called stop_sting.
			_drop(v)
		elif parking:
			_stop_voice(v)
		else:
			_steal(v)
	if parking:
		# A disabled stage cannot finish a fade. Include players already fading out of the voice lists.
		ambient_stop()
		for player in get_children():
			if not player.is_queued_for_deletion() and (player is AudioStreamPlayer or player is AudioStreamPlayer3D):
				player.stop()
				player.queue_free()
		by_cue.clear()
		salvo.clear()
		tail_t = -9.0
		rr.clear()
		_loop_phase.clear()
		_follow_t = 0.0
		_gun_frame = -1
	else:
		for player in _terrain_beds.values():
			if is_instance_valid(player):
				player.stop()
				player.queue_free()
	_terrain_beds.clear()


# ---- the game's cue helpers (sfx.js) ----

func move_engine(tag: String, anchor: Callable, fac: String, size: float, jets_only: bool, squadron := false) -> void:
	if silent or not on:
		return
	var pos: Vector3 = anchor.call()
	var gain := clampf(0.65 + size * 0.4, 0.72, 1.08)
	if jets_only:
		play("puff", {"pos": pos, "gain": gain})
		return
	var variants: Dictionary = cues.get("engine", {}).get("variants", {})
	fac = FactionIds.stem(fac)   # R590: engine variants (craft.<stem>, <stem>) and ENGINE_RATES are keyed by the stem
	var craft := "craft." + fac
	var variant := craft if squadron and variants.has(craft) else fac
	if not variants.has(variant):
		variant = ""
	play("engine", {"pos": pos, "anchor": anchor, "rate": float(ENGINE_RATES.get(fac, 1.0)), "gain": gain, "tag": tag, "variant": variant})


# Issue 1752 Gate 2: a weapon's own recorded sound is a variant of the cue its family plays, named "faction.weapon_id"
# (or the bare weapon_id for strike craft any faction flies). No such variant: the cue's base sound, as before.
func weapon_variant(name: String, fac: String, wid: String) -> String:
	var vs: Dictionary = cues.get(name, {}).get("variants", {})
	var stem := FactionIds.stem(fac)   # R590: cue variants keep the old faction ids
	if vs.has(stem + "." + wid):
		return stem + "." + wid
	if wid != "" and vs.has(wid):
		return wid
	return ""


func _muzzle(name: String, shot: Dictionary, at: float, sched: Callable) -> void:
	if sched.is_valid():
		sched.call(at, play.bind(name, shot))
	else:
		play(name, shot.merged({"delay": at}))


var _gun_frame := -1
var _gun_volleys := {}


# Battle submits every shot of a gun volley from the same position in one frame, then waits on that volley.
# Keep the token on the callbacks, even when the FX clock releases the shots across several frames.
func _gun_volley(source: Array) -> RefCounted:
	var frame := Engine.get_process_frames()
	if _gun_frame != frame:
		_gun_frame = frame
		_gun_volleys.clear()
	if not _gun_volleys.has(source):
		_gun_volleys[source] = RefCounted.new()
	return _gun_volleys[source]


func gun(k: String, sq: bool, style, pos = null, delay := 0.0, fac := "", wid := "", sched := Callable()) -> void:
	var force := Weight.fire(wid) if wid != "" else 0.0
	var shot := {"pos": pos, "weight": force, "weapon_id": wid, "body_fac": fac}
	if sched.is_valid():
		shot["muzzle_volley"] = _gun_volley([sched, pos, fac, wid, k, sq, style]) if pos is Vector3 else RefCounted.new()
	if sq:
		shot["variant"] = weapon_variant("gun_sq", fac, wid)
		_muzzle("gun_sq", shot, delay, sched)
		return
	if k == "flak":
		shot["variant"] = weapon_variant("gun_flak", fac, wid)
		_muzzle("gun_flak", shot, delay, sched)
		return
	if style == "twin":
		shot["variant"] = weapon_variant("gun_shell", fac, wid)
		_muzzle("gun_shell", shot.merged({"gain": 0.8}), delay, sched)
		_muzzle("gun_shell", shot.merged({"gain": 0.6}), delay + 0.05, sched)
		return
	var n := "gun_" + (str(style) if style != null else "shell")
	n = n if cues.has(n) else "gun_shell"
	shot["variant"] = weapon_variant(n, fac, wid)
	_muzzle(n, shot, delay, sched)


# Issue 771: the lance and the torpedo charge briefly before the shot. Guns stay dry.
const CHARGE_LEAD := {"lance_charge": 0.26, "torp_charge": 0.30}


# Issue 1211: with `sched` (a Callable(seconds, Callable), the battle's effect-clock scheduler) the shot cue lands on the
# effect's own fire time fire_at and the charge leads it by its usual lead (from now at the earliest), both on that clock,
# so hit pause and the kill beat delay them with the picture. Without it: the charge now, the shot after the fixed lead.
# Issue 1752: fac and wid pick the weapon's own variant of the shot and the charge; a charge variant may set its own
# "lead" in cues.json (a longer pull-in starts earlier so it still ends on the shot).
func _charge_lead(charge: String, cv: String) -> float:
	return float(cues.get(charge, {}).get("variants", {}).get(cv, {}).get("lead", CHARGE_LEAD.get(charge, 0.0)))


func _charged(shot: String, charge: String, pos, fire_at: float, sched: Callable, fac: String, wid: String, fires: Array) -> void:
	var has_charge := not legacy and cues.has(charge)
	var cv := weapon_variant(charge, fac, wid)
	var lead := _charge_lead(charge, cv)
	var shot_opts := {"pos": pos, "variant": weapon_variant(shot, fac, wid), "weapon_id": wid, "body_fac": fac,
		"weight": Weight.fire(wid) if wid != "" else 0.0}
	if sched.is_valid():
		shot_opts["muzzle_volley"] = RefCounted.new()
	var times := fires
	if times.is_empty():
		times = [fire_at if fire_at >= 0.0 and sched.is_valid() else lead if has_charge else 0.0]
	if has_charge:
		var charge_opts := {"pos": pos, "variant": cv}
		var charge_at := maxf(float(times.min()) - lead, 0.0)
		if sched.is_valid():
			sched.call(charge_at, play.bind(charge, charge_opts))
		else:
			play(charge, charge_opts.merged({"delay": charge_at}))
	for at in times:
		_muzzle(shot, shot_opts, float(at), sched)


func lance(ion: bool, fac: String, pos = null, fire_at := -1.0, sched := Callable(), fires := [], wid := "") -> void:
	fac = FactionIds.canon(fac)
	var shot := "lance_dark" if fac == "eclipse" else "lance_choir" if fac == "glasswrights" else "lance_ion" if ion else "lance"
	_charged(shot, "lance_charge", pos, fire_at, sched, fac, wid, fires)


# Issue 1752: the Eclipse null cannon's capacitor charge, once per volley, ending on its first shot (its cue's "lead"
# fits the picture's capacitor wind-up in fx_weapons.gd "gauss").
func gauss_charge(pos, fire_at: float, sched := Callable()) -> void:
	if legacy or not cues.has("gauss_charge"):
		return
	var lead := float(cues["gauss_charge"].get("lead", 0.25))
	if sched.is_valid():
		sched.call(maxf(fire_at - lead, 0.0), func() -> void: play("gauss_charge", {"pos": pos}))
	else:
		play("gauss_charge", {"pos": pos, "delay": maxf(fire_at - lead, 0.0)})


# Issue 4445: every faction names its torpedo cue. Meridian and Eclipse share "torp", each with its own variant there.
const TORP_BY_FACTION := {"sunward": "torp_heavy", "meridian": "torp", "hullbreakers": "torp_rocket",
	"glasswrights": "torp_star", "chorus": "torp_sac", "eclipse": "torp"}


func torp(fac: String, pos = null, fire_at := -1.0, sched := Callable(), wid := "", fires := []) -> void:
	fac = FactionIds.canon(fac)
	_charged(TORP_BY_FACTION.get(fac, "torp"), "torp_charge", pos, fire_at, sched, fac, wid if wid != "" else "torp", fires)


# The death bed: a looped low rumble held for the whole death picture. Its length comes from the death beats.
# Its tag lets a hull that rises stop it early (issue 4489).
func death_bed(seconds: float, pos = null, variant := "", tag := "") -> void:
	if legacy or seconds <= 0.0:
		return
	play("death_bed", {"pos": pos, "duration": seconds, "death": true, "variant": variant, "tag": tag})


func death_tail(pos = null, variant := "") -> void:
	play("death_tail", {"pos": pos, "death": true, "variant": variant})


# Issue 3549 (#013): rapid impacts or shield hits arriving on the same target share a volley token so they play
# immediately at visual contact with clean gain scaling and voice capping instead of 50-120 ms gap deferral.
func _impact_volley(cue_name: String, pos) -> RefCounted:
	var now := _now()
	var entries: Array = _impact_volleys.get(cue_name, [])
	var keep: Array = []
	var matched: Dictionary = {}
	for e in entries:
		if now - float(e["t"]) > IMPACT_VOLLEY_WINDOW:
			var old_tok = e.get("token")
			if old_tok != null and not _impact_pend.has(old_tok):
				_impact_last.erase(old_tok)
				_impact_played.erase(old_tok)
			continue
		keep.append(e)
		if matched.is_empty():
			var prev_pos = e.get("pos")
			if pos is Vector3 and prev_pos is Vector3:
				if (pos as Vector3).distance_to(prev_pos as Vector3) <= IMPACT_VOLLEY_RADIUS:
					matched = e
			elif pos == null and prev_pos == null:
				matched = e
	if not matched.is_empty():
		matched["t"] = now
		_impact_volleys[cue_name] = keep
		return matched["token"]
	var token := RefCounted.new()
	keep.append({"token": token, "pos": pos, "t": now, "last_start": -INF, "n": 0, "max_band": -1})
	_impact_volleys[cue_name] = keep
	return token


static func impact_volley_scale(n: int) -> float:
	return maxf(0.60, 1.0 / sqrt(1.0 + 0.2 * maxf(0.0, float(n - 1))))


func _impact_volley_gain(cue_name: String, token: RefCounted, pos, now: float, gap: float, band: int, is_kill: bool) -> float:
	var entries: Array = _impact_volleys.get(cue_name, [])
	var entry: Dictionary = {}
	for e in entries:
		if e.get("token") == token:
			entry = e
			break
	if entry.is_empty():
		entry = {"token": token, "pos": pos, "t": now, "last_start": -INF, "n": 0, "max_band": -1}
		entries.append(entry)
		_impact_volleys[cue_name] = entries
	var prev_start := float(entry.get("last_start", -INF))
	var inside_gap := gap > 0.0 and prev_start > -INF and (now - prev_start) < gap
	entry["t"] = now
	entry["last_start"] = now
	if not inside_gap:
		entry["n"] = 1
		entry["max_band"] = band
		return 1.0
	entry["n"] = int(entry.get("n", 0)) + 1
	var prev_max_band := int(entry.get("max_band", -1))
	var higher_band := prev_max_band >= 0 and band > prev_max_band
	if band > prev_max_band:
		entry["max_band"] = band
	if is_kill or higher_band:
		return 1.0
	return impact_volley_scale(int(entry["n"]))


func hit(pos = null, heavy := false) -> void:
	var tier := Weight.Severity.HEAVY if heavy else Weight.Severity.SOLID
	var cue_name := impact_cue("", "", tier)
	play(cue_name, {"pos": pos, "weight": Weight.hit(Weight.FALLBACK_FORCE, tier), "impact_volley": _impact_volley(cue_name, pos)})


# The struck material takes priority over the weapon family. Glass and tissue
# retain their contact cue on a critical, with a quieter heavy tail under it.
const HIT_BY_WEAPON := {
	"las": "hit_las", "needle": "hit_las", "lance": "hit_las", "plasma": "hit_plasma",
	"rail": "hit_rail", "gauss": "hit_rail", "ion": "hit_ion", "torp": "hit_heavy",
}
const HIT_BY_TARGET := {"chorus": "hit_wet", "glasswrights": "hit_glass", "eclipse": "hit_obsidian"}
# Issue 4747: the pitch a sound is asked for (play's "rate"). The three metal fleets share their contact clips, so each rings at
# its own pitch, split as their wreck cue in cues.json. Glass, stone and flesh have clips of their own and stay at 1.0.
const METAL_RATE := {"sunward": 0.94, "hullbreakers": 0.99, "meridian": 1.06}
# A shield break and a ram sit lower the bigger the ship, by the battle's class band (hull_table.gd fx_band).
const BREAK_RATE := {"small": 1.06, "cruiser": 0.95, "capital": 0.87}
const RAM_RATE := {"small": 1.06, "cruiser": 0.96, "capital": 0.86}
# Issue 4399 (RULEBOOK 8.3): on stone, glass and flesh the gun is still heard, tucked under the material. Shells, tracers,
# flak and craft guns have no bite (the material cues already sound like a heavy shell), and neither do the Chorus guns.
const BITE_BY_WEAPON := {
	"las": "hit_las", "needle": "hit_las", "lance": "hit_las", "plasma": "hit_plasma",
	"rail": "hit_rail", "gauss": "hit_rail", "ion": "hit_ion",
}
const BITE_GAIN := 0.5   # 6 dB under the material, like the Acid Thorn bite
const BITE_PRI := -1   # below every cue: any of them may take a voice from a bite, and a bite takes one only from another bite
const BORROWED_PRI := 0   # issue 4641: one below a critical's hit_heavy
const CRIT_BEAT := 0.12   # fx_weapons.gd CRIT_BEAT, the same beat (issue 1518: not preloaded, so the title loads no effects script; prefetch_wait_check holds the two equal)


# Issue 1752: shooter is the firing ship's faction. A Chorus shot on a metal hull (no target material cue) is acid.
func impact_cue(fam: String, target_fac: String, tier := Weight.Severity.SOLID, shooter := "") -> String:
	if HIT_BY_TARGET.has(target_fac):
		return str(HIT_BY_TARGET[target_fac])
	if Weight.has_heavy_contact(tier):
		return "hit_heavy"
	# Issue 1752: a Chorus shot on a metal hull eats in (a critical keeps hit_heavy)
	if shooter == "chorus" and cues.has("hit_acid"):
		return "hit_acid"
	if fam == "torp" and tier == Weight.Severity.GRAZE:
		return "hit"   # issue 4641: only a solid torpedo hit lands heavy, never a glance
	return str(HIT_BY_WEAPON.get(fam, "hit"))


# Issue 4399: the weapon's own bite on a non-metal hull, or "" for none. The base family cues are steel clangs, so a cue
# without its own sound for this material stays silent instead of falling back to steel.
func impact_bite(fam: String, target_fac: String) -> String:
	if not HIT_BY_TARGET.has(FactionIds.canon(target_fac)):
		return ""
	var cue := str(BITE_BY_WEAPON.get(fam, ""))
	return cue if cues.get(cue, {}).get("variants", {}).has(FactionIds.stem(target_fac)) else ""


func armor_glance(fam: String, target_fac: String, pos, sched: Callable, shooter := "", wid := "") -> void:
	var force := Weight.hit(Weight.fire(wid), Weight.Severity.GRAZE)
	var canon_target := FactionIds.canon(target_fac)
	var glance: Dictionary = cues.get("hit_glance", {})
	var route: Dictionary = glance.get("variants", {}).get(FactionIds.stem(target_fac), glance)
	var layers: Array = route.get("layers", [])
	var rate := float(METAL_RATE.get(canon_target, 1.0))
	if not layers.is_empty() and clips.has(layers[0].get("s", "")):
		play("hit_glance", {"pos": pos, "gain": 0.5, "rate": rate, "variant": target_fac, "weight": force, "body_fac": target_fac,
			"impact_volley": _impact_volley("hit_glance", pos)})
	else:
		var name := impact_cue(fam, target_fac, Weight.Severity.GRAZE, shooter)
		var variant := weapon_variant(name, shooter, wid) if name == "hit_acid" else ""
		play(name, {"pos": pos, "gain": 0.5, "rate": rate, "variant": variant, "weight": force, "body_fac": target_fac,
			"impact_volley": _impact_volley(name, pos)})
	if not HIT_BY_TARGET.has(canon_target):
		sched.call(CRIT_BEAT, func() -> void: play("patter_hull", {"pos": pos, "gain": 0.30, "weight": force}))
	else:
		# Wave 4A (#4260, #3549): non-metal grazes play dedicated hit_debris_settle aftermath on impacts bus.
		sched.call(CRIT_BEAT, func() -> void: play("hit_debris_settle", {
			"pos": pos, "gain": 0.30, "variant": target_fac, "duration": 0.45, "weight": force,
		}))


# left: the share of the target's shield pool still up after this hit (shield_only), below 0 when unknown.
func impact(fam: String, target_fac: String, pos, tier: Weight.Severity, sched: Callable, shooter := "", wid := "", shield_only := false,
		left := -1.0) -> void:
	var canon_target := FactionIds.canon(target_fac)
	var name := "shield" if shield_only else impact_cue(fam, target_fac, tier, shooter)
	var force := Weight.hit(Weight.fire(wid), tier)
	var bite := weapon_variant("hit_acid", shooter, wid)
	# Acid Thorns replace the generic acid hit. On shields, other materials and criticals, keep that response
	# and tuck the thorn bite underneath it.
	var is_kill := tier == Weight.Severity.KILL
	_last_play_admitted = true   # play() clears it; a check that replaces play() still sees the bite
	if shield_only:
		shield(pos, false, target_fac, force, left)
	elif name != "hit_acid" or bite.is_empty():
		var contact := {"pos": pos, "rate": METAL_RATE.get(canon_target, 1.0), "weight": force, "body_fac": target_fac,
			"impact_volley": _impact_volley(name, pos), "impact_kill": is_kill}
		# Issue 4641 (B18A): a solid torpedo hit borrows the critical's heavier recording, trimmed to a solid hit's level
		# (take_gain_db). It never takes a voice from a real critical: with none free it keeps the plain contact it had before,
		# at the same low rank, so with the whole mix full (max_voices) that one gives way too.
		var borrowed := name == "hit_heavy" and not Weight.has_heavy_contact(tier)
		if borrowed:
			contact["pri"] = BORROWED_PRI
		play(name, contact)
		if borrowed and not _last_play_admitted:
			play("hit", contact.merged({"impact_volley": _impact_volley("hit", pos)}, true))
	# Issue 4399: the gun's bite sits under the material, so it plays only when the material did.
	var gun_bite := impact_bite(fam, target_fac) if _last_play_admitted and not shield_only else ""
	if not gun_bite.is_empty():
		play(gun_bite, {"pos": pos, "variant": target_fac, "gain": BITE_GAIN, "pri": BITE_PRI, "weight": force, "body_fac": target_fac,
			"impact_volley": _impact_volley(gun_bite, pos), "impact_kill": is_kill})
	if not bite.is_empty():
		play("hit_acid", {"pos": pos, "variant": bite, "gain": 1.0 if name == "hit_acid" else 0.5, "weight": force, "body_fac": target_fac,
			"impact_volley": _impact_volley("hit_acid", pos), "impact_kill": is_kill})
	if shield_only:
		return
	if Weight.has_heavy_contact(tier) and HIT_BY_TARGET.has(canon_target):
		# Issue 1238 (F5.4) + Wave 4A (#4260, #3549): heavy tail plus dedicated impacts-bus debris aftermath.
		# Skip on killing blows so death_audio's own chunk_cool/wreck is the sole debris layer.
		sched.call(CRIT_BEAT, func() -> void: play("hit_heavy", {"pos": pos, "gain": 0.55, "variant": target_fac, "weight": force}))
		if not is_kill:
			sched.call(CRIT_BEAT + 0.23, func() -> void: play("hit_debris_settle", {
				"pos": pos, "gain": 0.42, "variant": target_fac, "weight": force,
			}))
	elif Weight.has_heavy_contact(tier) and shooter != "chorus" and fam in ["shell", "rail", "gauss"]:
		sched.call(CRIT_BEAT, func() -> void: play("patter_hull", {"pos": pos, "gain": 0.42, "weight": force}))


# Issue 1752 + Wave 4A (#4260, #3549): fac is the shielded ship's faction (Glasswrights prismatic barrier
# carries its crystalline shimmer follow-up inside shield_break:ithar so shield breaks never emit a hull hit cue).
# Issue 4747: a hit takes the pool's strain (left, as in impact), a break (big) the ship's class band ("" keeps the plain pitch).
func shield(pos = null, big := false, fac := "", force := 0.0, left := -1.0, band := "") -> void:
	var canon_fac := FactionIds.canon(fac)
	var cue_name := "shield_break" if big else "shield"
	var opts: Dictionary = {"pos": pos, "rate": BREAK_RATE.get(band, 1.0) if big else strain_rate(left), "variant": fac,
		"weight": force, "impact_volley": _impact_volley(cue_name, pos)}
	if not legacy and not big and left > 0.0 and cues.get("shield", {}).get("variants", {}).has(FactionIds.stem(fac)):
		opts["strain_hold"] = true
	play(cue_name, opts)
	if big and not HIT_BY_TARGET.has(canon_fac):
		play("patter_shield", {"pos": pos, "delay": CRIT_BEAT, "gain": 0.35, "weight": force})


# The field's note climbs a little with each hit as the pool empties, in steps, never a slide and never louder.
static func strain_rate(left: float) -> float:
	return 1.0 if left < 0.0 else lerpf(1.10, 0.95, clampf(left, 0.0, 1.0))


# Issue 4747: one ram clip for every ship, so the class band sets its pitch and the share of the hull it cost sets its level:
# 0.8 for a scrape, full from half the hull up.
func ram(pos, band := "small", share := 0.0) -> void:
	play("evt_ram_impact", {"pos": pos, "gain": lerpf(0.8, 1.0, clampf(share * 2.0, 0.0, 1.0)), "rate": RAM_RATE.get(band, 1.0)})


# Issue 2366: a pool below one point is down. Only the transition back online sounds, not every refill.
func shield_recovery(pos: Vector3, previous: float, current: float) -> void:
	if previous < 1.0 and current >= 1.0:
		play("shd_raise", {"pos": pos})


func boom(s := 1.0, pos = null) -> void:
	s = maxf(0.05, s)
	var n := "boom_s" if s < 0.35 else "boom_m" if s < 0.95 else "boom_l"
	var top := 0.35 if s < 0.35 else 0.95 if s < 0.95 else 1.5
	play(n, {"pos": pos, "gain": minf(1.15, 0.45 + 0.6 * s / top), "rate": 0.9 if s > 1.25 else 1.0})
	if s >= 1.1:
		play("bass_drop", {"pos": pos, "gain": minf(1.0, s / 1.5)})
	if s >= 1.0:
		play("wreck", {"pos": pos, "delay": 0.7, "gain": minf(1.0, s / 1.4)})


func explosion_pending() -> bool:
	var now := _now()
	for name in EXPLOSION_CUES:
		for k in _pend:
			var ks := str(k)
			if (ks == name or ks.begins_with(name + "|")) and not (_pend[k] as Array).is_empty():
				return true
		for voice in by_cue.get(name, []):
			if float(voice.end) > now:
				return true
	return false


func turn(kind: String) -> void:
	play("ui_your" if kind == "player" else "ui_enemy" if kind == "enemy" else "ui_round")


func sting(win: bool, owner: Node = null) -> void:
	play("sting_win" if win else "sting_loss", {"sting_owner": owner} if owner != null else {})


func stop_sting() -> void:
	# Fallback sting players can be owned by the next screen, not by this battle's SFX node.
	for cue in ["sting_win", "sting_loss"]:
		for v in (by_cue.get(cue, []) as Array).duplicate():
			_stop_voice(v)


# The indexed battle bed and the separate bridge layer share the ducked ambient bus.
func ambient_start() -> void:
	if silent:
		return
	terrain_bed("ambient_bed", true)
	_start_bridge()


func _start_bridge() -> void:
	if _amb != null:
		return
	if not clips.has("ambient"):
		if not _late.is_empty():
			_late_beds["ambient"] = {"generation": _pending_generation, "start": _start_bridge}
		return
	_amb = AudioStreamPlayer.new()
	var st: AudioStream = clips["ambient"][0]
	if st is AudioStreamOggVorbis:
		st = st.duplicate()
		(st as AudioStreamOggVorbis).loop = true
	_amb.stream = st
	_amb.bus = "ambient"
	add_child(_amb)
	_amb.volume_db = -60.0
	var bridge_offset := _loop_start_offset(st, "ambient:bridge", 0.5)
	_amb.set_meta("loop_start_offset", bridge_offset)
	if bridge_offset > 0.0:
		_amb.play(bridge_offset)
	else:
		_amb.play()
	# Issue 1752: the bridge bed (amb_bridge_bed) replaces the room tone; 0.113 matches the old 0.032 tone's level
	_amb.create_tween().tween_property(_amb, "volume_db", linear_to_db(0.113), 5.0)


# Issue 3055: a battle stage parks between battles. The room tone goes with the battle, so the next one fades it in fresh.
func ambient_stop() -> void:
	_late_beds.clear()
	if is_instance_valid(_amb):
		_amb.stop()
		_amb.queue_free()
	_amb = null


# Terrain is fixed for a battle. The beds sit under the bridge on the same ducked, muted bus.
func terrain_bed(name: String, random_offset := true) -> void:
	if silent or _terrain_beds.has(name) or not cues.has(name):
		return
	var c: Dictionary = cues[name]
	var layers := _layers(name, c)
	if layers.is_empty():
		if not _late.is_empty():
			_late_beds[name] = {"generation": _pending_generation, "start": terrain_bed.bind(name, random_offset)}
		return
	if not layers[0].st is AudioStreamOggVorbis:
		return
	var stream := (layers[0].st as AudioStreamOggVorbis).duplicate() as AudioStreamOggVorbis
	stream.loop = true
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.bus = c["bus"]
	add_child(player)
	_terrain_beds[name] = player
	player.volume_db = -60.0
	var start_offset := _loop_start_offset(stream, "terrain:" + name) if random_offset else 0.0
	player.set_meta("loop_start_offset", start_offset)
	if start_offset > 0.0:
		player.play(start_offset)
	else:
		player.play()
	player.create_tween().tween_property(player, "volume_db", linear_to_db(float(c["g"]) * float(layers[0].g)), 4.0)
