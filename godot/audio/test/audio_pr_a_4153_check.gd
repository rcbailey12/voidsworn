extends SceneTree
## Issue 4153 (Wave 3A, Audio PR A).
##   1. Every structured combat event, every kind it carries, fled and both sides' commands resolve through battle.gd
##      EVENT_CUES to a cue that exists and whose clips load; nothing from the removed boarding or crew systems is left.
##   2. The real battle plays those cues, and a boss fight's first round opens on the boss stinger.
##   3. An F9 pause stops the voice clock and holds the dips; both carry on from where they were.
##   4. Dips slide in and out; every death cue dips the score; the low-hull alarm reads over a light gun.
##   5. Alt-tab mutes Master and gives it back without touching a volume setting or somebody else's mute.
##   6. The yard orders press different cues.
##   7. A risen Eclipse hull stops its own death hum; a hull that stays dead keeps it (issue 4489).
##   8. Main/UiSound plays and reaps UI clicks on wall time during pause with zero resume burst, while combat SFX stays frozen (issue 4988).
## Run: godot --headless --path godot --script res://audio/test/audio_pr_a_4153_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const MainScript := preload("res://main/main.gd")
const Rules := preload("res://rules/rules.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const BattleScript := preload("res://scenes/battle/battle.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const FX := preload("res://fx/fx.gd")
const DeathAudio := preload("res://audio/death_audio.gd")

# Every value the rules put in the field that picks the sound.
const KINDS := {
	"status_apply": ["acid", "fire", "ion", "shred", "pyre", "marked"],
	"aoe_blast": ["e_spread", "arcs_warm", "ram_splash", "chain_boom", "pyre_nova", "station_fire", "ionpulse"],
	"reflect": ["mirror", "riposte"],
	"self_burn": ["burn_stays", "coolant"],
	"death_save": ["last_stand", "phylactery", "reanimate", "fold_miss"],
	"command": ["player", "enemy"],
}
const DEATH_CUES := ["pop", "hulk_vent", "boom_s", "boom_m", "boom_l"]


class TestMain extends MainScript:
	func _ready() -> void:
		pass


var fails := 0
var heard: Array = []
var s: Node


func _init() -> void:
	GUARD.arm(self, "audio_pr_a_4153_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


# Issue 4153: a dip slides in. Wait on the sound clock's own time: a timer's first step also counts the slow frame before it.
func _settle(seconds := 0.1) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	await process_frame


func _run() -> void:
	s = Sfx.new()
	root.add_child(s)
	await process_frame
	_coverage()
	await _pause()
	await _pause_settings()
	await _pause_ui_sound()
	await _dips()
	_hierarchy()
	_focus()
	_yard()
	await _rise()
	s.stop_all()
	s.free()
	await _pause_ui_only_clock()
	await _live()
	StaticCaches.clear_all()
	await create_timer(0.1).timeout
	print("audio_pr_a_4153_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


# the cue's every layer, and every variant's, names a clip set that loaded
func _sounds(cue: String) -> bool:
	if not s.cues.has(cue):
		return false
	var branches: Array = [s.cues[cue]] + s.cues[cue].get("variants", {}).values()
	var n := 0
	for b in branches:
		for layer in b.get("layers", []):
			n += 1
			if (s.clips.get(layer["s"], []) as Array).is_empty():
				return false
	return n > 0


func _coverage() -> void:
	var table: Dictionary = BattleScript.EVENT_CUES
	for t in Rules.STRUCTURED_EVENT_TYPES + ["fled", "command", "command_warning"]:
		_check(table.has(t) and (table.get(t, {}) as Dictionary).has(""), "%s has a row in EVENT_CUES, with a default" % t)
	for t in table:
		var by := str(table[t].get("by", "kind"))
		for kind in KINDS.get(t, [""]) + ["a_kind_added_later", "by"]:
			var c: Array = BattleScript.event_cue({"t": t, by: kind})
			_check(c.size() == 3 and _sounds(str(c[0])) and float(c[1]) > 0.0 and float(c[2]) > 0.0,
				"%s %s plays a cue with loaded clips (%s)" % [t, kind, str(c)])
	var want := {"heal": "shd_raise", "fled": "ui_map_fleet_jump", "command_warning": "ui_alert"}
	for t in want:
		_check(BattleScript.event_cue({"t": t})[0] == want[t], "%s plays %s" % [t, want[t]])
	_check(BattleScript.event_cue({"t": "command", "side": "enemy"})[0] == "ui_alert"
		and BattleScript.event_cue({"t": "command", "side": "player"})[0] == "ui_command_issue", "an enemy command alerts, yours confirms")
	_check(BattleScript.event_cue({"t": "move"}).is_empty() and BattleScript.event_cue({}).is_empty(), "an event outside the table is left to its picture")
	# LD-09: boarding and crew are gone from the game, so no event, cue or wired clip may name them.
	var names: Array = table.keys() + s.cues.keys()
	for k in s.cues:
		for layer in s.cues[k].get("layers", []):
			names.append(layer["s"])
	var dead: Array = names.filter(func(n): return str(n).contains("boarding") or str(n).contains("grapple") or str(n).contains("crew"))
	_check(dead.is_empty(), "no dead boarding or crew cue is wired (%s)" % str(dead))


# The reported fault: on wall time a pause longer than the voice ended it, and the dip ran out, behind the note.
func _pause() -> void:
	s.stop_all()
	s.play("death_bed", {"pos": Vector3.ZERO, "duration": 0.6, "death": true})
	s.mix_duck(-9.0, 0.4)
	s.quiet(-26.0, 0.4)
	await _settle()
	_check(s.active.size() == 1 and s.active[0].players[0].playing, "the death bed is running before the pause")
	paused = true
	var at: float = s._now()
	var music := _db("music_duck")
	_check(is_equal_approx(music, -26.0), "the near-silence is in force before the pause (%.1f dB)" % music)
	await create_timer(1.0).timeout   # longer than the bed and both dips
	_check(is_equal_approx(s._now(), at), "the voice clock stands still for a 1 s pause (moved %.4f s)" % (s._now() - at))
	s._reap(s._now())
	_check(s.active.size() == 1 and is_instance_valid(s.active[0].players[0]), "the bed outlives a pause longer than itself")
	s._apply_mix()
	await _settle(0.3)   # on wall time the release would have run by now
	s._apply_mix()
	_check(is_equal_approx(_db("music_duck"), music), "the dip holds through the pause")
	paused = false
	_check(s._now() - at < 0.05, "the clock carries on from where it stopped, with no jump (%.4f s)" % (s._now() - at))
	await _settle()
	_check(s.active.size() == 1 and _db("music_duck") <= -25.9, "the bed and the dip carry on after it")
	await create_timer(0.75).timeout
	_check(s.active.is_empty(), "the bed then ends after its own length")
	_check(is_zero_approx(_db("music_duck")) and is_equal_approx(_db("battle_sfx"), Sfx.EFFECTS_LIFT_DB), "and the mix comes back")
	# a node that joins a paused tree, and one that is freed there, must not leave the shared clock stuck
	paused = true
	var late := Sfx.new()
	root.add_child(late)
	late.free()
	paused = false
	at = s._now()
	await _settle()
	_check(s._now() > at + 0.05, "the clock runs again after a node came and went during a pause")


# A settings change during the pause reaches the menus' sound node first. It used to think the paused battle had let go.
func _pause_settings() -> void:
	s.stop_all()
	var ui := Sfx.new()
	ui.only = "ui_"
	root.add_child(ui)
	s.mix_duck(-9.0, 1.0)
	await _settle()
	paused = true
	ui.set_volume(0.5)
	_check(is_equal_approx(_db("music_duck"), -9.0), "a menu volume change while paused keeps the battle's dip (%.1f dB)" % _db("music_duck"))
	paused = false
	# a stage that is switched off has let go, so the menus' own boss chord can dip the map music
	s.stop_all(true)
	var parked_at: float = ui._now()
	s.process_mode = Node.PROCESS_MODE_DISABLED
	await _settle()
	_check(ui._now() > parked_at + 0.05, "parking a battle stage does not stop the shared clock")
	ui.play("ui_boss")
	await _settle()
	_check(is_equal_approx(_db("music_duck"), float(Sfx.CUE_DUCKS["ui_boss"][0])), "the boss chord dips the map music from the menus (%.1f dB)" % _db("music_duck"))
	# and the battle that then starts carries that dip on instead of cutting it
	s.process_mode = Node.PROCESS_MODE_INHERIT
	s.set_volume(0.8)
	_check(is_equal_approx(_db("music_duck"), float(Sfx.CUE_DUCKS["ui_boss"][0])), "a battle taking over the mix keeps the chord's dip")
	ui.stop_all()
	ui.free()


# Issue 4988: Main/UiSound plays and reaps UI clicks while paused with zero resume burst, while combat SFX stays frozen.
func _first_ui_player(voices: Array) -> AudioStreamPlayer:
	if voices.is_empty():
		return null
	var players: Array = (voices[0] as Dictionary)["players"] as Array
	return players[0] as AudioStreamPlayer if not players.is_empty() else null


func _apply_pair_mix(m: TestMain, sound_on: bool, vol: float, effects: float, tactical: float) -> void:
	m.settings["sound"] = sound_on
	m.settings["volume"] = vol
	m.settings["effects_volume"] = effects
	m.settings["tactical_volume"] = tactical
	s.set_on(sound_on)
	s.set_volume(vol)
	s.set_effects_volume(effects)
	s.set_tactical_volume(tactical)
	m._settings_to_ui_sound()


func _pause_ui_sound() -> void:
	s.stop_all()
	var prev_kit_sound: Node = Kit.sound
	var m: TestMain = TestMain.new()
	root.add_child(m)
	m._mount_ui_sound()
	_apply_pair_mix(m, true, 0.8, 1.0, 1.0)
	var ui: Sfx = m.ui_sound as Sfx
	_check(ui != null and m.get_node_or_null("UiSound") == ui and ui.only == "ui_" and Kit.sound == ui,
		"Main mounts Main/UiSound for OrdersKit with only = ui_")
	_check(ui != null and ui.process_mode == Node.PROCESS_MODE_ALWAYS and m.process_mode == Node.PROCESS_MODE_INHERIT and s.process_mode == Node.PROCESS_MODE_INHERIT,
		"pause processing is isolated to Main/UiSound while Main and combat SFX stay pausable")
	if ui == null:
		Kit.sound = prev_kit_sound
		m.free()
		return
	var ui_heard: Array[String] = []
	var combat_heard: Array[String] = []
	var on_ui: Callable = func(cue_name: String, _opts: Dictionary) -> void: ui_heard.append(cue_name)
	var on_combat: Callable = func(cue_name: String, _opts: Dictionary) -> void: combat_heard.append(cue_name)
	ui.cue_started.connect(on_ui)
	s.cue_started.connect(on_combat)
	s.play("death_bed", {"pos": Vector3.ZERO, "duration": 0.6, "death": true})
	s.mix_duck(-9.0, 0.4)
	s.quiet(-26.0, 0.4)
	await _settle()
	var combat_player: Node = ((s.active[0] as Dictionary)["players"] as Array)[0] as Node
	s.play("gun_shell", {"delay": 0.08})
	combat_heard.clear()
	ui_heard.clear()
	paused = true
	var combat_at: float = Sfx._now()
	var duck_before: float = _db("music_duck")
	_check(ui.can_process() and not m.can_process() and not s.can_process() and not combat_player.can_process(),
		"while paused, Main/UiSound processes while Main and combat SFX freeze")
	Kit.play(Kit.OPEN_CUE)
	var p_open: AudioStreamPlayer = _first_ui_player(ui.active)
	_check(ui_heard == [Kit.OPEN_CUE] and p_open != null and p_open.playing and not p_open.stream_paused and p_open.can_process() and p_open.bus == &"ui",
		"Pause Menu open cue plays immediately while paused")
	Kit.play("ui_click")
	var stolen_p: AudioStreamPlayer = _first_ui_player(ui.by_cue.get("ui_click", []) as Array)
	_check(ui_heard == [Kit.OPEN_CUE, "ui_click"] and stolen_p != null and stolen_p.playing and not stolen_p.stream_paused and stolen_p.can_process(),
		"UI click plays immediately once per click while paused")
	ui.play("ui_confirm", {"delay": 0.05})
	await _settle(0.05)
	Kit.play("ui_click")
	await _settle(0.05)
	Kit.play("ui_click")
	var steal_deadline: int = Time.get_ticks_msec() + 600
	while (is_instance_valid(stolen_p) or ui_heard.count("ui_confirm") < 1) and Time.get_ticks_msec() < steal_deadline:
		await process_frame
	_check(ui_heard.count("ui_confirm") == 1 and ui_heard.count("ui_click") == 3,
		"delayed UI confirm and rapid UI clicks each play once during pause (%s)" % str(ui_heard))
	_check(not is_instance_valid(stolen_p),
		"stolen UI voice fades and frees on wall time while still paused")
	_check(combat_heard.is_empty() and is_equal_approx(Sfx._now(), combat_at) and is_equal_approx(_db("music_duck"), duck_before),
		"UI clicks during pause do not advance combat clock, fire delayed combat shots or disturb combat ducking")
	var reap_deadline: int = Time.get_ticks_msec() + 2500
	while not ui.active.is_empty() and Time.get_ticks_msec() < reap_deadline:
		await process_frame
	await process_frame
	_check(ui.active.is_empty() and not is_instance_valid(p_open) and ui.get_child_count() == 0,
		"finished UI voices reap and free during pause before resume")
	_check(s.active.size() == 1 and is_instance_valid(combat_player) and combat_heard.is_empty()
		and is_equal_approx(Sfx._now(), combat_at) and is_equal_approx(_db("music_duck"), duck_before),
		"combat death bed, delayed combat shot and combat ducking stay frozen across the full UI pause")
	# Mute, Effects-off, Tactical-off and Master-zero compliance during pause.
	ui_heard.clear()
	_apply_pair_mix(m, false, 0.8, 1.0, 1.0)
	Kit.play("ui_click")
	_check(ui_heard.is_empty() and ui.active.is_empty() and AudioServer.is_bus_mute(AudioServer.get_bus_index("sfx")),
		"muting Sound silences UI clicks during pause")
	_apply_pair_mix(m, true, 0.8, 0.0, 1.0)
	Kit.play("ui_click")
	_check(AudioServer.is_bus_mute(AudioServer.get_bus_index("battle_sfx")) and AudioServer.is_bus_mute(AudioServer.get_bus_index("death"))
		and not AudioServer.is_bus_mute(AudioServer.get_bus_index("ui")) and ui_heard == ["ui_click"] and ui.active.size() == 1,
		"Effects volume at 0 mutes combat buses while paused UI clicks still play on ui bus")
	_apply_pair_mix(m, true, 0.8, 1.0, 0.0)
	_check(AudioServer.is_bus_mute(AudioServer.get_bus_index("ui")), "Tactical cues volume at 0 mutes ui bus during pause")
	_apply_pair_mix(m, true, 0.0, 1.0, 1.0)
	_check(AudioServer.is_bus_mute(AudioServer.get_bus_index("sfx")), "Master volume at 0 mutes sfx bus during pause")
	_apply_pair_mix(m, true, 0.8, 1.0, 1.0)
	reap_deadline = Time.get_ticks_msec() + 2500
	while not ui.active.is_empty() and Time.get_ticks_msec() < reap_deadline:
		await process_frame
	await process_frame
	var ui_count_before_resume: int = ui_heard.size()
	paused = false
	var resume_deadline: int = Time.get_ticks_msec() + 1000
	while not combat_heard.has("gun_shell") and Time.get_ticks_msec() < resume_deadline:
		await process_frame
	await _settle()
	_check(ui_heard.size() == ui_count_before_resume and ui.active.is_empty() and ui.get_child_count() == 0,
		"unpausing produces zero delayed UI click burst")
	_check(combat_heard.has("gun_shell") and Sfx._now() > combat_at + 0.05,
		"combat delayed shot and voice clock resume cleanly after unpause")
	var bed_deadline: int = Time.get_ticks_msec() + 1500
	while not (s.by_cue.get("death_bed", []) as Array).is_empty() and Time.get_ticks_msec() < bed_deadline:
		await process_frame
	_check((s.by_cue.get("death_bed", []) as Array).is_empty(),
		"combat death bed finishes after its remaining duration on resume")
	s.cue_started.disconnect(on_combat)
	ui.cue_started.disconnect(on_ui)
	ui.stop_all(true)
	s.stop_all()
	Kit.sound = prev_kit_sound
	m.free()
	await process_frame


func _pause_ui_only_clock() -> void:
	var ui: Sfx = Sfx.new()
	ui.only = "ui_"
	root.add_child(ui)
	var pausable_ui: Sfx = Sfx.new()
	pausable_ui.only = "ui_"
	pausable_ui.process_mode = Node.PROCESS_MODE_PAUSABLE
	root.add_child(pausable_ui)
	var temp_combat: Sfx = Sfx.new()
	root.add_child(temp_combat)
	_check(ui.process_mode == Node.PROCESS_MODE_ALWAYS and pausable_ui.process_mode == Node.PROCESS_MODE_PAUSABLE and temp_combat.process_mode == Node.PROCESS_MODE_INHERIT,
		"standalone ui_ Sfx defaults to PROCESS_MODE_ALWAYS without overriding explicit pausable or combat nodes")
	paused = true
	_check(ui.can_process() and not pausable_ui.can_process() and not temp_combat.can_process(),
		"explicitly pausable ui_ node and combat Sfx stay paused while default ui_ processes")
	temp_combat.free()
	pausable_ui.free()
	paused = false
	await process_frame
	var at: float = Sfx._now()
	await _settle()
	_check(Sfx._now() > at + 0.05,
		"shared clock resumes after combat Sfx is freed during pause with only UiSound alive")
	ui.free()
	await process_frame


func _dips() -> void:
	s.stop_all()
	s.death_beat(false)
	s.mix_duck(-9.0, 0.3)
	_check(_db("music_duck") > -1.0, "a dip does not jump on the frame it starts (%.1f dB)" % _db("music_duck"))
	await _settle()
	_check(is_equal_approx(_db("music_duck"), -9.0), "it is fully in within 100 ms")
	var rising := true
	var was := _db("music_duck")
	var until := Time.get_ticks_msec() + 800
	while Time.get_ticks_msec() < until:
		await process_frame
		rising = rising and _db("music_duck") >= was - 0.001
		was = _db("music_duck")
	_check(rising and is_zero_approx(was), "the release only climbs, back to 0 dB")
	# the shape itself, at fixed times, so a slow machine cannot change the answer
	Sfx._slide("check", -8.0, 10.0)
	_check(is_equal_approx(Sfx._slide("check", -8.0, 10.02), -4.0) and is_equal_approx(Sfx._slide("check", -8.0, 11.0), -8.0), "a dip is half in at 20 ms and stays")
	Sfx._slide("check", 0.0, 12.0)
	_check(is_equal_approx(Sfx._slide("check", 0.0, 12.125), -4.0), "its release is half way at 125 ms")
	Sfx._slide("check", -8.0, 12.125)
	_check(is_equal_approx(Sfx._slide("check", -8.0, 12.125), -4.0), "a new dip during the release starts from where it had got to")
	Sfx._ramps.erase("check")
	for cue in DEATH_CUES:
		s.stop_all()
		s.play(cue, {"pos": Vector3.ZERO})
		await _settle()
		_check(is_equal_approx(_db("music_duck"), float(Sfx.CUE_DUCKS[cue][0])) and is_equal_approx(_db("battle_sfx"), Sfx.EFFECTS_LIFT_DB),
			"%s dips the score (%.1f dB) and leaves the guns alone" % [cue, _db("music_duck")])
	for cue in ["evt_hull_alarm", "evt_boss_arrival"]:
		s.stop_all()
		s.play(cue)
		await _settle()
		_check(_db("music_duck") <= -8.0 and is_equal_approx(_db("battle_sfx"), Sfx.EFFECTS_LIFT_DB - 4.0) and is_zero_approx(_db("ui")),
			"%s clears the score and the battle from under itself (%.1f, %.1f dB)" % [cue, _db("music_duck"), _db("battle_sfx")])
	s.stop_all()


# Line 13 of Ryan's bar: levels follow what the sound is. Linear gains of one-layer cues on their way to the sfx bus.
func _hierarchy() -> void:
	var level := func(cue: String) -> float:
		return linear_to_db(float(s.cues[cue]["g"]) * float(s.cues[cue]["layers"][0]["g"]))
	_check(level.call("evt_hull_alarm") > level.call("ui_alert") + 6.0, "the low-hull alarm stands over the ordinary alert")
	_check(level.call("evt_boss_arrival") > level.call("ui_boss"), "the boss's arrival stands over the chord on the jump")
	var d: Dictionary = Sfx.CUE_DUCKS
	for i in range(1, DEATH_CUES.size()):
		_check(d[DEATH_CUES[i]][0] < d[DEATH_CUES[i - 1]][0], "%s dips the score deeper than %s" % [DEATH_CUES[i], DEATH_CUES[i - 1]])


func _focus() -> void:
	var before := [s.vol, s.effects_vol, s.tactical_vol, s.on, _db("sfx"), _db("battle_sfx"), _db("ui"), _db("Master")]
	var now := func() -> Array:
		return [s.vol, s.effects_vol, s.tactical_vol, s.on, _db("sfx"), _db("battle_sfx"), _db("ui"), _db("Master")]
	_check(not AudioServer.is_bus_mute(0), "Master starts open")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(AudioServer.is_bus_mute(0), "alt-tab mutes the game")
	s.set_volume(s.vol)
	_check(AudioServer.is_bus_mute(0) and now.call() == before, "the settings and every bus level are untouched while away")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(not AudioServer.is_bus_mute(0) and now.call() == before, "coming back restores the same mix")
	AudioServer.set_bus_mute(0, true)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(AudioServer.is_bus_mute(0), "a Master muted by a capture stays muted")
	AudioServer.set_bus_mute(0, false)
	var rec := AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, rec)
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(not AudioServer.is_bus_mute(0), "a run that records its sound keeps it in the background")
	root.propagate_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	AudioServer.remove_bus_effect(0, AudioServer.get_bus_effect_count(0) - 1)


func _yard() -> void:
	var ui = CampaignUI.new()
	var cues := {}
	for act in ["sellConfirm", "repair", "upgradeMk", "equip", "setFlagship"]:
		var cue := Kit.press_cue(ui.cue_role(act, "quiet"))
		_check(_sounds(cue) and cue != "ui_click", "%s presses %s" % [act, cue])
		cues[cue] = true
	_check(cues.size() == 5, "sell, repair, next Mark, refit and flagship all press different cues (%s)" % str(cues.keys()))
	ui.free()


func _hull(fx: FX, id: String, x: float) -> void:
	var hull := MeshInstance3D.new()
	hull.mesh = BoxMesh.new()
	hull.mesh.size = Vector3(8, 2, 3)
	hull.position.x = x
	fx.add_child(hull)
	fx.add_ship(id, hull, {"faction": "eclipse", "cls": "Cruiser"})


func _hums() -> Array:
	return s.active.filter(func(v): return v.name == "death_bed").map(func(v): return v.pos.x)


# Issue 4489: real FX hulls. "riser" comes back twice, once mid-death and once after its picture; "stays" never does.
func _rise() -> void:
	s.stop_all()
	var fx := FX.new()
	fx.manual = true
	root.add_child(fx)
	fx.setup({"quality": "low"})
	var ear := DeathAudio.new()
	ear.sfx = s
	ear.fx = fx
	ear.set_process(false)
	root.add_child(ear)
	var kill := func(id: String, x: float) -> void:
		fx.death(id)
		ear.watch(id, Vector3(x, 0, 0))
	var rise := func() -> void:   # what battle.gd _reassemble does
		fx.clear_wreck("riser")
		fx.remove_ship("riser")
		_hull(fx, "riser", 0.0)
		ear._process(0.0)
	# FX seconds after now, or after the hull's break-up when one is named; the cut runs on a worker, so frames pass too
	var run := func(seconds: float, id := "") -> void:
		var stop := Time.get_ticks_msec() + 20000
		var from: float = fx.now if id == "" else INF
		while fx.now < from + seconds and Time.get_ticks_msec() < stop:
			if from == INF and fx.ship(id).has_meta("death_hidden"):
				from = fx.now
			fx.step(0.05)
			ear._process(0.05)
			await process_frame
		_check(fx.now >= from + seconds, "the death ran its course on the FX clock")
	_hull(fx, "riser", 0.0)
	_hull(fx, "stays", 40.0)
	kill.call("riser", 0.0)
	kill.call("stays", 40.0)
	await run.call(2.0)
	_check(_hums() == [0.0, 40.0], "two big Eclipse deaths each hold a hum (%s)" % str(_hums()))
	rise.call()
	_check(_hums() == [40.0], "a hull that rises mid-death stops its own hum and no other (%s)" % str(_hums()))
	kill.call("riser", 0.0)
	await run.call(3.0, "riser")
	_check(_hums() == [40.0, 0.0], "the hum outlasts the break-up and the last wreck cue (%s)" % str(_hums()))
	_check(not ear.deaths.any(func(d): return d.ship != null), "a hum alone does not hold a dead hull's view open")
	fx.remove_ship("stays")
	ear._process(0.0)
	_check(_hums() == [40.0, 0.0], "a hull retired for good keeps its hum (%s)" % str(_hums()))
	rise.call()
	_check(_hums() == [40.0], "a hull that rises after its picture stops its hum (%s)" % str(_hums()))
	_check(ear.deaths.is_empty(), "no death is left on watch")
	ear.free()
	fx.free()


func _live() -> void:
	var b = BATTLE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 4153, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.speed = 0.02
	b.sfx.cue_started.connect(func(n, _o): heard.append(n))
	var p := ""
	var e := ""
	for u in b.V["units"]:
		if u["side"] == "player" and p == "":
			p = str(u["id"])
		elif u["side"] == "enemy" and e == "":
			e = str(u["id"])
	b.disp[p]["shp"] = 0.0
	var origin := {"q": int(b.VU[e]["q"]), "r": int(b.VU[e]["r"])}
	var cases: Array = [
		[{"t": "heal", "unit": e, "amount": 6.0, "source": "regen", "hp": 16.0}, "shd_raise"],
		[{"t": "shield_regen", "unit": p, "amount": 8.0, "source": "turn_regen", "shp": 8.0}, "shd_raise"],
		[{"t": "status_apply", "unit": e, "kind": "ion", "turns": 2, "value": 1.0}, "hit_ion"],
		[{"t": "status_apply", "unit": e, "kind": "acid", "turns": 2, "value": 4.0}, "acid_sizzle"],
		[{"t": "aoe_blast", "kind": "pyre_nova", "origin": origin, "faction": "sunward", "targets": []}, "boom_m"],
		[{"t": "reflect", "unit": e, "from": p, "kind": "mirror", "hull": 1.0, "hp": 15.0}, ""],
		[{"t": "self_burn", "unit": p, "source": "coolant", "hull": 1.0, "hp": 20.0}, "boom_s"],
		[{"t": "death_save", "unit": p, "kind": "last_stand", "hp": 1.0}, "shd_raise"],
		[{"t": "command", "side": "enemy", "unit": e, "id": ""}, "ui_alert"],
		[{"t": "fled", "unit": e}, "ui_map_fleet_jump"],
	]
	for c in cases:
		b._reset_batch_callouts()
		b.sfx.stop_all()
		heard.clear()
		await b._play_event(c[0])
		_check(not heard.is_empty() if c[1] == "" else heard.has(c[1]), "the battle voices %s (%s)" % [c[0]["t"], str(heard)])
	heard.clear()
	b.sfx.stop_all()
	b._voice_event({"t": "round", "round": 1})
	_check(not heard.has("evt_boss_arrival"), "an ordinary fight opens without the boss stinger")
	b.boss_fight = true
	b._voice_event({"t": "round", "round": 2})
	_check(not heard.has("evt_boss_arrival"), "a later round of a boss fight does not repeat it")
	b._voice_event({"t": "round", "round": 1})
	await _settle()
	_check(heard.has("evt_boss_arrival") and _db("music_duck") <= -9.9, "a boss fight opens on the stinger, over a dipped score (%.1f dB)" % _db("music_duck"))
	b.queue_free()
	await process_frame
