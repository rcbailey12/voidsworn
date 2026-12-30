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

	func save_settings() -> void:
		_settings_to_ui_sound()

class CountUiSfx extends Sfx:
	var mix_calls: int = 0
	func _apply_mix() -> void: mix_calls += 1; super._apply_mix()
	func step_dts(dts: Array) -> void:
		for dt: Variant in dts: Sfx._clock_held = 100.0 + float(dt); _process(0.016)
	func idle_at(dt: float) -> bool: mix_calls = 0; step_dts([dt]); return not _was_dipping and mix_calls == 0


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
	await _pause_real_controls_walk()
	await _dips()
	_menu_fade_reset()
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
func _last_ui_player(voices: Array) -> AudioStreamPlayer:
	if voices.is_empty():
		return null
	var players: Array = (voices[-1] as Dictionary)["players"] as Array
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
	var p_open: AudioStreamPlayer = _last_ui_player(ui.active)
	_check(ui_heard == [Kit.OPEN_CUE] and p_open != null and p_open.playing and not p_open.stream_paused and p_open.can_process() and p_open.bus == &"ui",
		"Pause Menu open cue plays immediately while paused")
	Kit.play("ui_click")
	var stolen_p: AudioStreamPlayer = _last_ui_player(ui.by_cue.get("ui_click", []) as Array)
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


func _find_setting_button(panel: Control, key: String) -> Button:
	for n: Node in panel.find_children("*", "Button", true, false):
		if str(n.get_meta("setting_key", "")) == key:
			return n as Button
	return null


func _find_button_text(panel: Control, label: String) -> Button:
	for n: Node in panel.find_children("*", "Button", true, false):
		if (n as Button).text == label:
			return n as Button
	return null


func _find_button_prefix(panel: Control, prefix: String) -> Button:
	for n: Node in panel.find_children("*", "Button", true, false):
		if str(n.name).begins_with(prefix):
			return n as Button
	return null


func _walk_f9_controls(notes: CanvasLayer, ui: Sfx, ui_heard: Array[String], combat_heard: Array[String],
		combat_at: float, duck_before: float, seed_val: int, steps: int, key_action: StringName, tag: String) -> void:
	var tags: Array[String] = ["Bug", "Visual", "Audio", "Feel", "UI"]
	var buttons: Array[Button] = []
	for t: String in tags:
		var b: Button = notes.call("get_tag_button", t) as Button
		if b != null:
			buttons.append(b)
	var cancel_btn: Button = notes.find_child("CancelButton", true, false) as Button
	var save_btn: Button = notes.find_child("SaveButton", true, false) as Button
	var focus_targets: Array[Button] = []
	focus_targets.append_array(buttons)
	if cancel_btn != null:
		focus_targets.append(cancel_btn)
	if save_btn != null:
		focus_targets.append(save_btn)
	var all_wired: bool = buttons.size() == 5 and cancel_btn != null and save_btn != null
	if all_wired:
		for b: Button in focus_targets:
			all_wired = all_wired and b.has_meta("kit_sound")
	_check(all_wired, "%s: F9 Notes tags, Cancel and Save buttons are wired by watch_sound" % tag)
	if not all_wired:
		return
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_val
	var steps_ok: bool = true
	var frozen_ok: bool = true
	for step_idx: int in steps:
		await _settle(0.05)
		var before_n: int = ui_heard.size()
		var kind: int = rng.randi() % 3
		var want_cue: String = "ui_click"
		if kind == 0:
			var pick_btn: Button = buttons[rng.randi() % buttons.size()]
			pick_btn.pressed.emit()
		elif kind == 1:
			var target: Button = null
			var start_idx: int = rng.randi() % focus_targets.size()
			for off: int in focus_targets.size():
				var cand: Button = focus_targets[(start_idx + off) % focus_targets.size()]
				if not cand.has_focus():
					target = cand
					break
			want_cue = Kit.HOVER_CUE
			if target != null:
				Input.action_press(key_action)
				target.grab_focus()
				Input.action_release(key_action)
		else:
			var hover_btn: Button = focus_targets[rng.randi() % focus_targets.size()]
			want_cue = Kit.HOVER_CUE
			hover_btn.mouse_entered.emit()
		var p_now: AudioStreamPlayer = _last_ui_player(ui.by_cue.get(want_cue, []) as Array)
		var cue_match: bool = ui_heard.size() == before_n + 1 and ui_heard[-1] == want_cue
		var play_ok: bool = p_now != null and p_now.playing and not p_now.stream_paused and p_now.can_process()
		if not cue_match or not play_ok:
			steps_ok = false
		if not combat_heard.is_empty() or not is_equal_approx(Sfx._now(), combat_at) or not is_equal_approx(_db("music_duck"), duck_before):
			frozen_ok = false
	_check(steps_ok, "%s: %d seeded real F9 tag presses and focus/hover moves play exactly one cue each while paused" % [tag, steps])
	_check(frozen_ok, "%s: combat clock, delayed combat shot and combat ducking stay frozen across every step" % tag)


# Issue 4988 R2: exercise real Pause Menu, Settings, Help and F9 Notes controls while paused (F9 over Pause and F9 alone).
func _pause_real_controls_walk() -> void:
	s.stop_all()
	var prev_kit_sound: Node = Kit.sound
	var prev_size: Vector2i = root.size
	root.size = Vector2i(1920, 1080)
	var m: TestMain = TestMain.new()
	m.settings["reduce_motion"] = true
	root.add_child(m)
	m._mount_ui_sound()
	m._mount_playtest_notes()
	_apply_pair_mix(m, true, 0.8, 1.0, 1.0)
	var ui: Sfx = m.ui_sound as Sfx
	var notes: CanvasLayer = m.playtest_notes
	_check(notes != null and notes.has_meta("kit_watch"), "Main._mount_playtest_notes attaches OrdersKit.watch_sound")
	var ui_heard: Array[String] = []
	var combat_heard: Array[String] = []
	var on_ui: Callable = func(cue_name: String, _opts: Dictionary) -> void: ui_heard.append(cue_name)
	var on_combat: Callable = func(cue_name: String, _opts: Dictionary) -> void: combat_heard.append(cue_name)
	ui.cue_started.connect(on_ui)
	s.cue_started.connect(on_combat)
	# Mode 1: Pause Menu + Settings + Help + F9 Notes opened over Pause Menu.
	s.play("death_bed", {"pos": Vector3.ZERO, "duration": 0.6, "death": true})
	s.mix_duck(-9.0, 0.4)
	s.quiet(-26.0, 0.4)
	await _settle()
	s.play("gun_shell", {"delay": 0.08})
	combat_heard.clear()
	ui_heard.clear()
	var pm: CanvasLayer = m._pause_over({"pause": true})
	var combat_at: float = Sfx._now()
	var duck_before: float = _db("music_duck")
	_check(pm != null and pm.has_meta("kit_watch") and paused and ui_heard == [Kit.OPEN_CUE],
		"real Pause Menu pauses tree, attaches watch_sound and plays open cue once")
	await _settle(0.07)
	var n_before: int = ui_heard.size()
	(pm.call("button", "Settings") as Button).pressed.emit()
	_check(ui_heard.slice(n_before) == ["ui_click", Kit.OPEN_CUE] and pm.get("settings_panel") != null,
		"real Pause Menu Settings button clicks and opens Settings drawer while paused")
	await _settle(0.07)
	var settings_panel: Control = pm.get("settings_panel") as Control
	var flash_btn: Button = _find_setting_button(settings_panel, "reduce_flashing")
	var done_btn: Button = _find_button_text(settings_panel, "Done")
	var was_flash: bool = bool(m.settings.get("reduce_flashing", false))
	n_before = ui_heard.size()
	if flash_btn != null:
		flash_btn.pressed.emit()
	_check(flash_btn != null and ui_heard.slice(n_before) == ["ui_click"] and bool(m.settings.get("reduce_flashing", false)) != was_flash,
		"real Settings toggle emits one ui_click and updates setting while paused")
	await _settle(0.07)
	n_before = ui_heard.size()
	if done_btn != null:
		done_btn.pressed.emit()
	_check(done_btn != null and ui_heard.slice(n_before) == ["ui_confirm"] and pm.get("settings_panel") == null,
		"real Settings Done button emits one ui_confirm and closes Settings while paused")
	await _settle(0.07)
	n_before = ui_heard.size()
	(pm.call("button", "HowToPlay") as Button).pressed.emit()
	await _settle(0.07)
	var help_panel: Control = pm.get("help_panel") as Control
	var topic_btn: Button = _find_button_prefix(help_panel, "Topic_") if help_panel != null else null
	var topic_before: int = ui_heard.size()
	if topic_btn != null:
		topic_btn.pressed.emit()
	_check(topic_btn != null and ui_heard.slice(topic_before) == ["ui_click"],
		"real Pause Menu Help topic tab plays ui_click via watch_sound while paused")
	pm.call("close_help")
	await _settle(0.07)
	# Open F9 Notes over Pause Menu and walk real tag presses, keyboard focus moves and pointer hovers.
	notes.call("open_note")
	await _settle(0.07)
	await _walk_f9_controls(notes, ui, ui_heard, combat_heard, combat_at, duck_before, 4988, 9, &"ui_right", "F9 over Pause")
	await _settle(0.05)
	var cancel_btn: Button = notes.find_child("CancelButton", true, false) as Button
	n_before = ui_heard.size()
	cancel_btn.pressed.emit()
	_check(not bool(notes.call("is_modal_open")) and paused and ui_heard.slice(n_before) == ["ui_click"],
		"F9 Cancel button over Pause plays one ui_click and keeps tree paused for Pause Menu")
	var drain_deadline: int = Time.get_ticks_msec() + 2500
	while not ui.active.is_empty() and Time.get_ticks_msec() < drain_deadline:
		await process_frame
	await process_frame
	n_before = ui_heard.size()
	(pm.call("button", "Resume") as Button).pressed.emit()
	var resume_deadline: int = Time.get_ticks_msec() + 1000
	while not combat_heard.has("gun_shell") and Time.get_ticks_msec() < resume_deadline:
		await process_frame
	await _settle()
	_check(not paused and ui_heard.slice(n_before) == ["ui_confirm"],
		"real Pause Menu Resume emits only its own ui_confirm with zero replay burst on unpause")
	_check(combat_heard.has("gun_shell") and Sfx._now() > combat_at + 0.05,
		"combat shot and clock resume cleanly after Pause Menu + F9 sequence")
	# Mode 2: F9 Notes opened alone (unpaused -> paused -> unpaused).
	s.stop_all()
	s.play("death_bed", {"pos": Vector3.ZERO, "duration": 0.6, "death": true})
	s.mix_duck(-9.0, 0.4)
	s.quiet(-26.0, 0.4)
	await _settle()
	s.play("gun_shell", {"delay": 0.08})
	combat_heard.clear()
	ui_heard.clear()
	notes.call("open_note")
	var combat_at2: float = Sfx._now()
	var duck_before2: float = _db("music_duck")
	_check(paused and not s.can_process() and ui.can_process(),
		"F9 Notes alone pauses tree and combat SFX while Main/UiSound stays active")
	await _settle(0.07)
	await _walk_f9_controls(notes, ui, ui_heard, combat_heard, combat_at2, duck_before2, 4989, 8, &"ui_down", "F9 alone")
	drain_deadline = Time.get_ticks_msec() + 2500
	while not ui.active.is_empty() and Time.get_ticks_msec() < drain_deadline:
		await process_frame
	await process_frame
	_check(ui.active.is_empty() and ui.get_child_count() == 0 and combat_heard.is_empty(),
		"F9 alone: all paused UI voices reap before Cancel and combat stays frozen")
	n_before = ui_heard.size()
	cancel_btn.pressed.emit()
	resume_deadline = Time.get_ticks_msec() + 1000
	while not combat_heard.has("gun_shell") and Time.get_ticks_msec() < resume_deadline:
		await process_frame
	await _settle()
	_check(not paused and ui_heard.slice(n_before) == ["ui_click"],
		"F9 alone Cancel resumes game with only its own ui_click and zero replay burst")
	_check(combat_heard.has("gun_shell") and Sfx._now() > combat_at2 + 0.05,
		"F9 alone: combat delayed shot and voice clock resume cleanly on unpause")
	s.cue_started.disconnect(on_combat)
	ui.cue_started.disconnect(on_ui)
	ui.stop_all(true)
	s.stop_all()
	Kit.sound = prev_kit_sound
	root.size = prev_size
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

func _menu_fade_reset() -> void:
	var held: float = Sfx._clock_held; var lost: float = Sfx._clock_lost; var m_bus: int = AudioServer.get_bus_index("music_duck"); var ui: CountUiSfx = CountUiSfx.new(); ui.only = "ui_"
	s.stop_all(true); s.process_mode = Node.PROCESS_MODE_DISABLED; Sfx._clock_lost = 0.0; Sfx._clock_held = 100.0; root.add_child(ui)
	_check(ui.idle_at(0.05), "fresh idle UI bank skips _apply_mix")
	Sfx._clock_held = 100.0; ui.play("ui_boss"); ui.step_dts([0.10, 2.61, 3.05])
	_check(is_zero_approx(_db("music_duck")) and ui.idle_at(4.00), "sparse 2.61 to 3.05 menu release settles once then idles")
	ui.stop_all(true); Sfx._clock_held = 100.0; ui.play("ui_boss"); ui.step_dts([0.10, 2.61, 2.735]); var mid_db: float = _db("music_duck"); ui.step_dts([3.05])
	_check(is_equal_approx(mid_db, -5.0) and is_zero_approx(_db("music_duck")) and ui.idle_at(4.00), "partial hitch 2.61 to 2.735 to 3.05 settles cleanly")
	ui.stop_all(true); Sfx._clock_held = 100.0; ui.play("ui_boss"); ui.step_dts([3.10, 3.50]); var zf_ok: bool = is_zero_approx(_db("music_duck")) and ui.idle_at(4.00)
	ui.stop_all(true); Sfx._clock_held = 100.0; ui.play("ui_boss"); Sfx._clock_held = 102.61; ui.set_volume(0.8); ui.step_dts([3.10])
	_check(zf_ok and is_zero_approx(_db("music_duck")) and ui.idle_at(4.00), "zero-frame 0.0 to 3.10 hitch and direct-arm clear menu dip")
	ui.stop_all(true); Sfx._clock_held = 100.0; ui.music_duck(-8.0, 0.5, "ui"); ui.step_dts([0.10, 0.51]); Sfx._clock_held = 100.635; ui.music_duck(-6.0, 0.4, "ui"); ui.step_dts([0.75, 1.05, 1.50])
	_check(is_zero_approx(_db("music_duck")) and ui.idle_at(2.00), "nested menu dip clears cleanly once after final release")
	ui.stop_all(true); Sfx._clock_held = 100.0; ui.play("ui_boss"); ui.step_dts([0.10, 2.61]); AudioServer.set_bus_volume_linear(m_bus, 0.0); ui.step_dts([3.05]); var zero_kept: bool = AudioServer.get_bus_volume_linear(m_bus) <= 0.0; AudioServer.set_bus_volume_linear(m_bus, 1.0)
	ui.stop_all(true); s.process_mode = Node.PROCESS_MODE_INHERIT; Sfx._clock_held = 100.0; s.mix_duck(-9.0, 1.0); Sfx._clock_held = 100.10; s._apply_mix(); ui._was_dipping = false; ui.set_volume(0.5); var armed: bool = ui._was_dipping; Sfx._clock_held = 101.05; s._apply_mix(); ui._was_dipping = true; ui.step_dts([1.50])
	_check(zero_kept and not armed and is_equal_approx(_db("music_duck"), -9.0) and not ui._was_dipping, "external zero and live battle takeover stay untouched")
	ui.stop_all(true); ui.free(); Sfx._clock_held = held; Sfx._clock_lost = lost; s.stop_all(true); s.set_volume(0.8)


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
